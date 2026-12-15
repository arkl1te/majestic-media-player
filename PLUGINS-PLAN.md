# Plan B: runtime-loaded plugins in their own repositories

Planning notes from the Claude Code session of 2026-12-07, written down to carry the work on in a
new session. Nothing here is implemented yet. Line numbers are hints only: other sessions edit
`src/majestic.nim` at the same time, so look procs up by name.

---

## 0. Ground rules for whoever picks this up

- **Every git modification is the user's**: commits, branches, tags, pushes, `git filter-repo`,
  creating repos (`gh repo create` included), GitHub releases, CI and repo settings. Claude edits
  files only (in this tree, and in plugin repo working trees once the user has created them) and
  hands git steps over as ready-to-paste commands, then stops. Read-only git (`status`, `diff`,
  `log`, `show`, `ls-remote`) is fine.
- At each handoff: the tree builds, and Claude lists the files it touched (other sessions edit the
  tree too, so the user stages by file). Never `git stash`.
- Pins that need a hash or tag (`deps.lock`, `plugins.lock`) are filled in after the user gives it.
- Existing project rules still hold: `make install` after fixes (the user runs `~/.local/bin`),
  tests silent (muted / null sink), nested KWin under `dbus-run-session`, Options pages never
  scroll, contextual menu items purple on top with a separator under, README lists released
  features only, version bump only once the current version has a tag, licenses for releases come
  from committed `assets/licenses`.

## 1. Goal and decisions taken

- Goal: fully-fledged plugin support, each plugin's code in its own repository.
- **Chosen: Plan B**, plugins as shared libraries (`.so` / `.dll`) loaded at runtime through a
  small versioned C interface, with a Nim SDK hiding that interface.
- Rejected:
  - **Plan A**, separate repos but still compiled into the player: no real plugin support (nobody
    adds a plugin without rebuilding the player; every plugin change means a player build).
  - **Plan C**, out-of-process plugins over JSON-RPC on stdin/stdout: crash isolation and any
    language, but decoders suffer (a round trip per seek, audio through pipes during waveform and
    ReplayGain scans). It may come back later as a third plugin kind for network or service
    plugins.
- Plugin repos live **nested inside this tree**, in `plugins/<id>/`, the `plugins/` folder
  ignored by this repo (section 7). The user wants this for lifting player limits on the fly.
- **The SDK stays in the player repo** (`sdk/`, tracked), not in a repo of its own: the interface
  and the player's side of it change together, in one commit. Plugin repos' CI fetch only `sdk/`
  at a pinned tag (sparse checkout).
- Plugins start their own versions at **0.1.0**. Versioning in section 6.

## 2. Where things stand (2026-12-07)

Two plugins, both compiled in, turned on or off by id:

- `src/plugins.nim`: the `Plugins` list (`PluginInfo`: id, name, description, adds, onByDefault,
  types), `pluginOn` / `setPluginOn` (config `plugins: Table[string, bool]`), `followPlugins`
  (hands each plugin's file types to `assoc.setPluginTypes`), and the View > Plugins... window
  (`draw`, cards with a checkbox each).
- `src/majestic.nim`:
  - `PluginHooks` (type section, ~line 176): `id`, `runMenu`, `videoMenu`, `playlistMenu`,
    `next(ended)`, `takeLinks`, `tick`, `turnedOn`, `turnedOff`, each optional.
  - `loadPlugins` creates each plugin by name in a `case`; `togglePlugin`, `pluginsOn`,
    `pluginsNext` (first plugin saying yes takes Next / the playlist's end), `pluginsTakeLinks`
    (each plugin sees the links the previous one left), `tickPlugins`, `showPlugins`,
    `renderPlugins`.
  - Script steps: `plugtoggle <id>`, `plugdump`, `vgmdump`.
- **ModArchive Music** (`modarchive`, a feature plugin): `src/modarchive.nim` (fetching through
  the `curl` executable, page parsing, cache, prune) plus ~78 `modArc*` references in
  majestic.nim: `ModArc` state, `modArcPlugin`, `modArcTick`, `modArcRefreshTick`,
  `modArcDeliver`, `modArcPlay`, `modArcFresh`, `modArcMeasure(s)`, `modArcMigrate`,
  `modArcSetLibrary`, `modArcTakeLinks`, `songPagesItem`... It uses playlists (Default playlist),
  the Library (its own library), the OSD, ReplayGain analysis, dropped links, Next, and its cache
  folders `<cache>/modarchive` and `<cache>/modarchive-ahead`. Config fields: `modArcReplayGain`,
  `modArcKeepDefault`, `modArcRadio`. Kit: `tmp/modarch/`.
- **Game Audio** (`gameaudio`, a decoder plugin): `src/vgm.nim`, `src/vgmexts.nim`, vgmstream
  vendored and built by `tools/vgmstream.sh` (`deps.lock` pins vgmstream r2168; Makefile needs
  cmake, mpg123, libvorbis, speex; Windows ships vgmstream's codec DLLs, `tools/windows.sh`
  `VGM_DLLS`; AppImage copies `vgmstream.txt` and `CELT.txt` licenses). Its hooks are only
  `turnedOn` / `turnedOff` (`gameAudioPlugin` sets `gameAudioOn` and has the Library walk again).
  It reaches into about ten modules:
  - `player.nim`: `vgm.register(h)` registers the `mmpvgm://` stream with mpv; `vgm.info`.
  - `library.nim`: `probeFile` calls `vgm.probe(path)` on prober threads (up to 3,
    `MaxProbers`), tags from the .m2c sidecar.
  - `waveform.nim`, `rgscan.nim`, `loopclips.nim`: `vgm.renderOpen/renderRead/renderClose`.
  - `mediainfo.nim`: Properties ("Decoded by vgmstream").
  - `m2c.nim`: `vgmFile` (song-in-a-bank entries `<file>#<n>`).
  - `options.nim`: the Options > Game Audio page (`opGameAudio`, shown only while on).
  - `config.nim`: `gameAudioOn()` switches `mediaExtensions` / `GameAudioExtensions`; settings
    `gameLoopCount`, `gameFadeSeconds`, `gameFadeDelay`.
  - `assoc` / `plugins.nim`: `PluginTypes` (`all`, `usual` = `AssocGameAudioExtensions`).
  - `majestic.nim`: `withSubsongs` expands banks into one entry per song.
  Kit: `tmp/vgm/`.
- Main loop (`step()` inside the main proc, ~line 23483; outer loop ~line 23725): one pass is
  `pollEvents()` then `step()` (instance server, peers, five menu windows, mpv events, gapless,
  EOF, `tickPlugins`, `trashTick`, ...); `if not step(): sleep(1)`. So `tick` runs once per pass:
  several hundred to ~1000 times a second, idle included.

## 3. Architecture

### 3.1 Plugin kinds and extension points

One interface, two kinds of extension point a plugin may fill:

- **Feature hooks** (today's `PluginHooks`, extended): Run submenu, contextual items on the
  video's and the playlist's menus, Next and the playing playlist's end, dropped links, turned
  on / off, commands bindable in Options > Keys (global keys included), test-script steps.
- **Decoder**: `probe`, `subsongs`, `open` / `read` / `seek` / `close` returning audio samples,
  `info` (for Properties), and its extensions (from the manifest). The player registers **one**
  generic stream with mpv, `mmpplug://<id>/...`, replacing `mmpvgm://`, and waveform, ReplayGain,
  loop clips, mediainfo and the Library go through a decoder registry instead of importing `vgm`.
  Later candidates for the same interface (built-ins now): tracker (libopenmpt), MIDI
  (FluidSynth), Westwood .aud.

### 3.2 C interface (`sdk/`, `mmp_plugin.h`)

- The plugin exports one symbol: `mmp_plugin_init(hostApi*, apiVersion)`, returning its callback
  tables.
- **Additions only**: function tables and structs grow at the end only; every struct carries its
  own size, so an older plugin works with a newer player.
- **Ownership**: only C strings and caller-owned buffers cross the boundary. A decoder writes
  straight into the buffer the player passes in (no extra copy of the audio).
- **Errors**: every exported function is wrapped (by the SDK) in try/except; errors go to the Run
  Log, never across the boundary.

### 3.3 Player API (`hostapi.nim`, exposed through the C table)

Verbs and copies, never live structures (every function exposed is a promise to keep it):

- playlist add / replace, open a file, OSD message (and later `osdTimed`), Run Log line,
  add / remove a Library, queue ReplayGain analysis, the plugin's own settings, its cache folder;
- `post(cb)`: hands work from a plugin thread to the main thread, and **wakes the main loop**;
- timers: `timer(after, cb)`, `at(timePos, cb)` (re-armed by the player on seeks and speed
  changes);
- events: `fileLoaded(entry, playlist)`, playback state, playlist changed, EOF,
  `replayGainDone(path)`...;
- later, a player-provided HTTP function, so plugins don't each depend on `curl` or their own
  HTTP stack;
- new functions start in an **unstable** section only official plugins use, and move to stable
  once their shape has settled.

### 3.4 Events instead of `tick`

`tick` = the `PluginHooks.tick` callback, called on every main-loop pass. Its cost multiplies:
per call x ~1000 passes a second x number of plugins, on the main thread between input and
drawing, under the 50 ms hook warning, and it can block (a `stat` on a dead share). Today it's
harmless (ModArchive's tick costs microseconds; Game Audio has none), so this is about keeping the
cost flat as plugins are added, not about a speed-up now.

ModArchive's tick maps entirely onto events, timers and `post`:

| Today, checked in `tick` | Under Plan B |
|---|---|
| Did the curl download finish? | download in the plugin's thread, `post(cb)` with the result |
| Time to retry (`retryAt`)? | `timer(after = 5 s, cb)` |
| Within 10 s of the end (`ModArcAhead`)? | `at(timePos = duration - 10 s, cb)` |
| One of its songs playing again (radio resume)? | `fileLoaded(entry, playlist)` event |
| Analysis queued / done | `replayGainDone(path)` event |
| Migration, page refresh steps | `post` / timers |

`tick` stays as a last resort: off unless the manifest asks for it, its average cost shown per
plugin in the Plugins window, the SDK docs pointing to events first. The player does one cheap
check per pass (timers due? anything posted?) whatever the number of plugins.

### 3.5 Menus, options, keys, script steps

- Menus are described as data; the player keeps the description and rebuilds it only when the
  plugin bumps a change counter (the last context menu is rebuilt **every frame**, so plugin items
  must not be re-sent per frame).
- Items on the video's and playlist's menus are marked contextual automatically (purple, on top,
  separator under).
- Options pages come from a schema (checkbox, choice, number, text, path, list), drawn by the
  player, laid out to fit without scrolling (split by topic if needed). Options > Game Audio is the
  first one.
- Commands registered as `plugin-<id>-<command>` in Options > Keys (global keys too).
- Test-script steps registered by plugins (`plugdump`, `vgmdump` move into them).

### 3.6 Manifest and install layout

`<plugins dir>/<id>/`: `manifest.json`, the library, `licenses/`.

Manifest: id, name, description, adds, version, interface version needed, platforms, entry file
per OS, file types (`all`, `usual`), on by default, needs `tick` (default no), license, repo URL.

Plugin folders searched:

- `<binary dir>/plugins/<id>/` (dev: the nested repos themselves; bundled copies next to a
  release binary or inside the AppImage);
- the user data dir: `~/.local/share/majestic-media-player/plugins/`, `%APPDATA%` on Windows.

A copy in the user folder beats the bundled one only when it's newer and compatible.

### 3.7 Loading, turning on and off

- Read the manifest; a plugin built for an incompatible interface version is not loaded and shows
  as incompatible.
- Decoder plugins load lazily, on the first matching file (extensions are in the manifest),
  guarded so concurrent probers load once (a few ms, once).
- Turning a plugin on loads it at once (a few ms). Turning it off stops all calls at once; the
  library stays loaded until restart (unloading while a prober or plugin thread is inside it
  crashes). Updating or removing a plugin needs a restart.
- Linux: `dlopen(RTLD_LOCAL)`. Windows: `LoadLibraryExW` (wide paths, CJK user names) with the
  plugin's folder as the search path for its dependent DLLs (Game Audio's vgmstream codec DLLs).

### 3.8 Safety

- Hook timing: a hook over ~50 ms gets a Run Log line ("ModArchive Music: tick took 300 ms");
  optionally a plugin that keeps doing it is turned off, with a message.
- `crash.log` names the plugin a crash happened in, and the file being probed if any. On the next
  start, skip that file or start the plugin turned off, saying why (today a file that crashes
  vgmstream can crash the player on every scan).
- Install from file shows the source repo and asks for confirmation; updates are never silent;
  release checksums checked.

## 4. Threading and performance

- A call into a plugin library is an indirect call, same cost as today's closure hooks
  (nanoseconds). No cross-library inlining: irrelevant since decoders work in chunks. try/except
  wrapping is close to free when nothing is thrown. Extension lookups are a set built from
  manifests (same cost as `isVgmPath`).
- Startup: a few ms per plugin library (vgmstream's is the largest), less with lazy decoders.
  Memory: ~1-3 MB more per Nim plugin (own allocator).
- **Threading contract**: decoder calls may come from any thread, several at once, never from the
  main thread. Feature hooks run on the main thread only. `post(cb)` wakes the loop.
- **Library scanning with Game Audio** stays as fast as today: walkers match by manifest
  extensions (no per-file "is this yours?" call), the 3 prober threads call the plugin's `probe`
  through a function pointer and get the same small record (duration, bitrate, song count); .m2c
  tags stay in the player. Must hold:
  1. `probe` callable from any thread concurrently (never routed through the main thread or one
     lock); vgmstream uses a handle per call, so it already does.
  2. No per-file ownership query from walkers.
  3. Plugins built with `--mm:orc -d:useMalloc`, so a Nim library allocates safely on the player's
     threads.
  4. Lazy load once-guarded.
  5. No unload while probes may run.
- Dead network share (the hangfs case): a stuck `probe` blocks its prober thread exactly as today;
  the stuck-prober handling starts another (up to 3). Optional later: the player hands vgmstream
  its file reading through callbacks, to abandon reads on exit.

## 5. Plugins competing for the same thing

Not an interface problem; settled by player-side rules:

- Next and the playlist's end, dropped links: the order in the Plugins window decides precedence
  (today: list order, first yes wins / links chained), and the user can reorder.
- Two decoders for one extension: the Plugins window or Options > Formats shows the conflict and
  lets the user choose; fallback to the next decoder when the first can't open a file.
- Key bindings: Options > Keys already shows conflicts.
- Symbol clashes between native libraries: prevented by hidden symbols (section 9.2).

## 6. Versioning

Three separate numbers; none forces another:

| Number | Versions | Example |
|---|---|---|
| Player | Majestic, the app | 0.28.0 |
| Each plugin | its own releases | ModArchive 0.1.0, Game Audio 0.1.0 |
| Interface | the contract, in `sdk/` | API 0.1 |

- The player checks only the interface version a plugin's manifest names, never the plugin's own
  version.
- Majestic stays 0.x until the user decides on 1.0, independent of plugin versions, and the other
  way round.
- SemVer item 4: "Major version zero (0.y.z) is for initial development. Anything MAY change at any
  time." So under interface 0.x, break freely. Convention (Cargo, npm `^`): under 0, a minor bump
  is breaking, a patch is compatible; the player accepts only plugins built for exactly its
  interface `0.y`.
- After interface 1.0: "breaking" = breaking an already-released compiled plugin (removing or
  changing a function, reordering struct fields: major). Adding a function or a field at the end:
  minor. Renaming in the Nim wrapper with the C layout unchanged: not breaking, SDK changelog note.
  Prefer adding (`osdTimed` next to `osd`, old one deprecated); collect removals into a rare major
  bump.
- Change the interface number **in the same edit as the break** (it's what the loader checks).
  Add the new interface to `ApiPlayers` (`src/pluginload.nim`) with the player release it goes out
  in and the fingerprint the build prints: View > Plugins...' Required column reads it. The build
  stops on any `sdk/` change until that line, or the current one's fingerprint, says what it was.
  Several breaks between two player releases = one bump. This is separate from the "bump the
  player's version only after a tag" rule, which stays.
- While the interface is 0.x, a later player that breaks it makes released plugins incompatible
  until rebuilt and re-released (e.g. 1.0.1 "built for API 0.5", no other change). Bundling through
  `plugins.lock` hides it from users; only separately installed copies notice.
- A plugin with nothing left to add: no new version needed (SemVer bumps only on change). It may go
  1.0 while Majestic is 0.x; 1.0 for a plugin promises its own surface: id, settings, command ids,
  what it writes (ModArchive's .m2c fields, cache folders).
- **Interface 1.0**: when the plugins have nothing left to add (the interface then has what they
  need), or when people other than the user write plugins. From then on finished plugins stop
  needing rebuild releases.

## 7. Folder layout and development workflow

```
~/Projects/majestic-media-player/         <- player repo
├── sdk/                                  <- tracked here
├── plugins/                              <- in .gitignore (after the split)
│   ├── modarchive/                       <- its own repo (folder named by plugin id)
│   │   ├── manifest.json
│   │   ├── src/...
│   │   └── modarchive.so                 <- built here, ignored by its own repo
│   └── gameaudio/                        <- its own repo
└── majestic-media-player                 <- the built binary
```

- The player looks in `<binary dir>/plugins/<id>/`, and each plugin builds next to its manifest,
  so `make run` loads the plugins being edited with no copying. `make install` copies them to
  `~/.local/share/majestic-media-player/plugins/` (write to a temporary file and rename, see 9.2).
- `make` builds the player and every plugin folder present; `make plugins` only the plugins. Each
  plugin has its own make rule depending on its own sources (the player's Makefile doesn't track
  `vendor/`, and wouldn't track plugin sources either).
- A fresh clone has no `plugins/`: release builds and CI use the releases pinned in
  `plugins.lock`. **A local folder always wins over the pin**; the build prints each plugin's
  source, commit and whether it has uncommitted changes, and warns when the local folder is behind
  the pin (so neither uncommitted nor stale plugin code ships or gets tested by accident).
- Nested-repo cautions:
  - `git clean -fdx` in the player repo deletes `plugins/` (uncommitted plugin work included):
    use `git clean -fd`.
  - VS Code search and ripgrep (Claude's search tool) skip ignored folders by default: search
    `plugins/` by explicit path; in VS Code use a multi-root workspace or turn off "Use Ignore
    Files". Check that Source Control lists each plugin as its own repo.
  - Split order (Phase 3): commit removing `plugins/` from the player, then commit the
    `.gitignore` entry, then clone the split repos into `plugins/<id>/`; cloning before the ignore
    exists would let `git add -A` pick them up as embedded repos.
- A separate `~/Projects/majestic-media-player-plugins/` would only help third parties building
  against released players without the player's source; plugin repos fetching only `sdk/` cover
  that anyway.

## 8. Phases

Each phase ends with a buildable tree, the list of touched files, and the user's commit(s).

### Phase 1: separate the plugins inside this repo (still compiled in)

Claude, in three steps, each leaving the player buildable and checked:

1. **`hostapi.nim` + ModArchive out of majestic.nim**
   - [x] Baseline suite (`tmp/plugbase/`, see "Baseline kit" below) recorded on the committed
     build (9e78c1a).
   - [x] `hostapi.nim`: the only thing plugins may call (section 3.3).
   - [x] Move all `modArc*` code and the `ModArc` state into `src/plugins/modarchive/plugin.nim`,
     calling only `hostapi`; `modarchive.nim` moves next to it.
   - [x] Hooks added for what the player checked for ModArchive directly (features added after
     12-07): `next(reason, path)` with `nrDeleted` (the song playing deleted with Play on plays a
     random one), `owns` / `deleteOwned` / `deleteNote` (its songs deleted for good, the
     confirmation's text), `locate` (the Library's cursor on a playing song), `scriptStep`
     (`plugdump`, `modarcready`), `playbackChanged`. The file hooks are called with the plugin
     on or off, as before.
   - [x] Events and timers instead of `tick` (moved here from step 3): `pulse` (the old tick body)
     runs from a one-shot timer while something's going on, 0.01 s during downloads, else 0.25 s,
     and at once on `playbackChanged` or a menu item.
   - [x] Move `modArcRadio`, `modArcReplayGain`, `modArcKeepDefault`, `modArcRemember` into the
     plugin's own settings (`Config.pluginSettings["modarchive"]`), read once from the old config
     keys (`legacySetting`).
   - [x] Keep cache paths unchanged (`<cache>/modarchive`, `modarchive-ahead`), and the blacklist
     (`<config>/modarchive-blacklist.txt`).

   Differences from section 3.4, decided in step 1: curl downloads stay subprocesses polled by the
   pulse while they run (moving them to a thread + `post` needs care with refs across threads, a
   past crash cause); `post` waits until something needs it (Phase 2 SDK helpers or the
   event-driven loop). The menus are already data (`PluginMenu`, turned into the player's by
   `addPluginMenu`), without the change counter yet (Phase 2).

   Found while recording the baseline, fixed after step 1 (its own commit): a dropped link naming
   the module the random fetch is also getting ran two jobs on one `.part` file; one curl
   rewrote it while the other job's unzip thread had it memory-mapped: SIGBUS in
   `openZipArchive`. Names in use are now reserved (`reserved`, and a placeholder `.part` for
   other players sharing the cache), and each unzip's result waits for its own job (`unzipDone`;
   a job polling first used to throw the other's away). Repro: `tmp/plugbase/scenarios.sh
   ma_collide` (base-bin crashes there). Left as it was: that random job still downloads the
   same module again ("name (2).ext"), the song coming twice.
2. **`decoders.nim` + Game Audio behind it**
   - [x] Registry `src/decoders.nim` (no mpv): `register`, on/off per plugin (atomic, any
     thread), `decoderOf` / `decodes`, extensions and kinds, `<file>#<n>` song entries
     (`splitEntry`, `entryFile`, `withSongs`, `songExists`, `songTitle`), `probe` (any thread),
     `info` (cached on the app's thread; the decoder's `stamp` follows its settings).
   - [x] `src/decodestream.nim`: the float WAV stream (moved from vgm.nim unchanged), mpv's
     `mmpplug://<plugin>/<n>` and `renderOpen/Read/Close` for the waveform, ReplayGain and loop
     clips. The decoder gives `open` (format), `render` (its own buffer: one copy into mpv's, as
     before), `seek(frame, ended)`, `close` (`Hot`: proc pointers alone, read on mpv's threads).
   - [x] Game Audio in `src/plugins/gameaudio/` (`vgm.nim` binds vgmstream, `vgmexts.nim`,
     `plugin.nim`); `Plugin.decoder`; `loadPlugins` registers it and sets it on or off;
     `togglePlugin` does it for any decoder and has the Library walk again.
   - [x] Every direct `vgm` import replaced (player, library, waveform, rgscan, loopclips,
     mediainfo, m2c, options, config, libtypes, plugins, majestic).
   - [x] `mmpplug://` replaces `mmpvgm://`: `source` only goes to mpv's `loadfile`, never saved;
     the user's config and cache hold no `mmpvgm://` (checked 2026-12-13).
   - [x] `gameAudioOn()` / `GameAudioExtensions` / `PluginInfo.types` replaced by the registry
     (`decodedExtensions`, `scans`, `filters`, `decoders.types`); `UsualExtensions` moved into
     `vgmexts.nim`.
   - [x] Songs in a bank through the decoder's `songs` (`withSongs`).

   Stopgap until step 3: Options > Game Audio's settings (`gameLoopCount`, `gameFadeSeconds`,
   `gameFadeDelay`, `gameIgnoreLoops`) stay the player's; `syncSettings` calls the plugin's
   exported `setLoops`, and options.nim asks `decoders.isOn("gameaudio")` /
   `available("gameaudio")`. The `vgmdump` step stays in majestic.nim.

   Checked: `tmp/plugbase/bytes` (old vgm.nim from HEAD against the new stack: 32 whole streams
   and 384 seeks under four loop settings, byte-identical, a bank with distinct songs too;
   reading speed equal); the suite (28 checks, Properties screenshots and new `ga_seek`,
   `ga_bank3` included) matches; timings equal when runs alternate; `nim check --os:windows`.
3. **Shared pieces**
   - [x] Options pages from a schema (hostapi's `PluginOptions`, `OptionItem`: group, hint,
     check, radio, number), drawn by options.nim's `pluginPage` with the pages' own rows, in
     plugin slots of `OptionsPage` (`opPlugin1`..`opPlugin4`) placed by `tree` after the page
     they name; values in `Config.pluginSettings[id]`, copy-on-write so Cancel restores them;
     `settingsChanged` as they change (live and on Cancel). Options > Game Audio is the first:
     pixel-identical, fits (297 of 574 px).
   - [x] Game Audio's settings are the plugin's (`loopCount`, `fadeSeconds`, `fadeDelay`,
     `ignoreLoops`), carried over once from the config's `game*` keys; the step 2 stopgap
     (`syncSettings` calling `setLoops`) is gone.
   - [x] Plugin menu items on video / playlist / Library menus marked contextual: already the
     player's doing (markContextual after the plugins' items), nothing for plugins to do.
   - [x] Plugin commands (hostapi's `PluginCommand`, `Plugin.commands`) in slots of `KeyAction`
     (`kaPlugin1`..`kaPlugin16`, group Plugins): id `plugin-<plugin>-<command>` (dashes, not
     the dots planned: global key ids go in KDE's settings file), no default key; in Options >
     Keys (search too), keys and added keys, global keys, the palette, the status bar hints
     and the F1 window; a plugin turned off: gone, keys inert but kept. The user's call
     (2026-12-14): plugins may offer commands; ModArchive Music offers none. Tested with a
     test-only plugin (`-d:mmpTestPlugin`, `src/plugins/testplug/`).
   - [x] Plugin-registered test-script steps: `plugdump`, `modarcready` (step 1), `vgmdump`
     (Game Audio's; `PlayerState` gained source, channels, rate, title, entryTitle).
   - [ ] `post`, when something needs it (events and timers came in step 1).

   Checked (commands): the test build binds, runs, lists, hides and keeps its command's
   keys (`tp_*` scenarios, `f1dump`), holds it as an X11 global key and lets go of it as the
   plugin turns off (`tmp/plugbase/gk`); the normal build's Options > Keys, search, F1 window,
   status bar hints and palette match the baseline (48 checks).
   Checked: 36 suite checks match the baseline (new: `ga_optpage`, `ga_optoff` screenshots,
   `ga_loops3` / `ga_noloop` migrated settings); `tmp/plugbase/unit/cow.nim` (Cancel restores
   plugin settings); timings equal when runs alternate; `nim check --os:windows`.

Baseline kit (`tmp/plugbase/`): `start.sh` / `stop.sh` (nested KWin, private D-Bus),
`scenarios.sh [filter]` (BIN=..., OUT=out/<name>), `compare.py out/base out/<name>`,
`timings.py out/<name>...`. Isolated and silent; a fake `curl` serves saved modarchive.org pages and
two modules (45100, 99001) offline; 2,000 game audio files and a 10-minute ADX for timings.
Each test player gets one library of an empty folder unless its CFG names some (no libraries at
all makes the player fall back to ~/Music and ~/Videos). Timings, median of 3 (2026-12-13):
baseline 9e78c1a: Library scan 0.172 s, waveform 0.394 s from launch, ReplayGain 0.312 s; after
step 1: 0.174 s, 0.392 s, 0.314 s. Step 1: all 16 scenarios match the baseline (`compare.py`).

Checks (after each step as relevant):

- [ ] `tmp/modarch` and `tmp/vgm` kits pass.
- [ ] Library scan of a game audio folder: same results, same time as before.
- [ ] Waveform, ReplayGain, Edit Loop, Properties, Options > Formats behave as before.
- [ ] Turning each plugin off and on behaves as before.

User: commit after each step, or once at the end.

### Phase 2: C interface, SDK, loader (plugins become .so / .dll)

Done in sub-steps, each verified against the baseline and committed by the user:

- [x] **2.1 Interface, SDK, loader; Game Audio a library** (2026-12-14):
  - ModArchive's tags (.m2c) and module fields through the Host (`readTags`, `writeTags`,
    `tagsPath`, `moduleTags`): plugins import nothing of the player's but the SDK.
  - `sdk/`: `hostapi.nim` (moved from src/), `mmp_plugin.h` (interface 0.1), `mmpabi.nim`,
    `mmpsdk.nim` (`exportPlugin`), `exports.map`. Decision: everything but decoding goes
    through one `call(name, JSON) -> JSON` each way (fields and names only get added: the
    additions-only rule for free); the decoder stays C function pointers with C structs
    (`CDecodedInfo` with char arrays), the same pointers built in or loaded, nothing between.
  - `src/pluginload.nim`: loads a library (local, never unloaded), checks the interface,
    answers its verbs, makes its hooks a `Plugin`. Looked for in `MMP_PLUGINS`, beside the
    binary (`plugins/<id>/`), the user's data folder (`make install` puts them there).
  - Game Audio and the test plugin moved to `plugins/<id>/src/`, built as `plugins/<id>/<id>.so`
    (`make plugins`; `--app:lib --noMain -d:useMalloc -d:noSignalHandler`, hidden symbols,
    `mmp_plugin_init` alone exported). vgmstream links into the plugin (the player's binary
    10.8 MB, was 14.4). ModArchive Music still built in.
  - Lazy decoder loading dropped: Game Audio loads in ~0.5 ms beside mpv's libraries.
  - Checked: streams byte-identical through the library (`tmp/plugbase/bytes/newlib`: 44 whole,
    528 seeks, settings changed through the SDK); 48 suite checks match; timings equal; the test
    plugin's command (keys, palette, F1, global keys on X11) through its library; the installed
    player finds the plugin in the data folder; `nim check --os:windows` for both.
- [x] **2.2 ModArchive Music a library** (2026-12-14): `plugins/modarchive/src/`, every
  library's main module `plugins/<id>/src/lib.nim`; the player builds no plugin in any more.
  Found by the suite and fixed: the loader made menu actions and commands as closures in a
  loop, all sharing the loop's id (every item ran the last one's action); one helper proc per
  closure now. The test plugin has two commands since, to catch that.
- [x] **2.3 Manifests** (2026-12-14): `plugins/<id>/manifest.json` (id, name, description, adds,
  version, api, onByDefault, order, library per OS); `pluginload.discoverPlugins` finds them
  where the player looks (the first for an id), leaves out one without its library or built
  for another interface (said on stderr, before any loading); `plugins.Plugins` is what's
  found, in `order` (ModArchive Music 10, Game Audio 20: the Plugins window as before).
  `-d:mmpTestPlugin` gone: the test plugin is listed wherever its library and manifest are.
  `make install` copies the manifests.
- [x] **2.4 Safety** (2026-12-14): every hook timed (50 ms or more: a Run Log note under
  Plugins); a plugin's exceptions to the Run Log (`Host.log`, verb `log`); every call into a
  plugin marks its thread (hooks, probes, stream open/read/close, any thread), so crash.log
  names the plugin and what it was doing (a hook, a file), and the next start has that plugin
  off, saying why (screen, Run Log). Start-off chosen over skipping the file: it holds for any
  crash. Not marked: a crash on a thread of the plugin's own. `make asan` (player and plugins
  with AddressSanitizer). Checked with the test plugin's slow, failing and crashing commands and
  a decoder whose probe crashes (main thread and a Library prober).
- [x] 2.5 Windows: `LoadLibraryExW`, the plugin folder for its DLLs (vgmstream's codecs), the laptop.
  Done (2026-12-14): `pluginload.openLibrary` (LoadLibraryExW with
  LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | DEFAULT_DIRS, GetProcAddress), `tools/windows.sh` builds the
  plugin DLLs and stages `plugins\<id>\`. On the laptop (`tmp/winplug`: sync.sh, build.sh
  there, run.sh): both plugins load from the folder beside the exe, and from a Japanese-named
  folder alone (`MMP_PLUGINS`, a bare copy); none from nowhere; an ADX plays through
  `mmpplug://gameaudio/1` both ways (the codec DLLs found in the plugin's folder). Fixed on
  the way: `exportPlugin` writes `NimMain`'s prototype itself (MSVC; Nim 2.2.12 writes none);
  a Nim cache per plugin (every main module is `lib.nim`); vgmstream on Windows had never built
  (no FFmpeg without `FFMPEG_PATH`, `/MD` against Nim's static C runtime): both fixed in
  `tools/vgmstream.sh`. Windows CI fails before any of it: the pinned libmpv download is gone
  (404): it needs a new pin.
- [x] 2.6 Releases: the AppImage and the Windows zip bundle the plugins (CI builds them).
  Code ready (2026-12-14), CI to confirm once pushed: the Windows zip has them since 2.5
  (`stage`); `tools/appimage.sh` installs them under `/usr/share/majestic-media-player/plugins`
  for quick-sharun (their libraries named, for what they link) and copies their folders to the
  AppDir's `share/`; `pluginDirs` also looks in make install's `<prefix>/share/...` beside
  `<prefix>/bin` (a `PREFIX=/usr/local` install's plugins were never found) and an AppImage's
  `$APPDIR/share/...`; the updater brings the release's plugins (Windows `plugins\<id>\`, a
  source build's beside the binary). Checked locally: a binary in a prefix, in an AppDir
  laid out as quick-sharun's (APPDIR, APPIMAGE), in neither, and with a foreign APPDIR;
  `replacePlugins` (`tmp/plugbase/unit/upd`). CI's AppImage test plays an ADX through Game
  Audio with both plugins on. The AppImage's license check failed already at a812c2f (cmake, likely its
  `share/mime` file, read since the MIME work of fb85a34): `assets/licenses/appimage` rewritten.
  CI at 8388cd1: the AppImage loads both plugins on Ubuntu 22.04 and 24.04, Debian 12 and
  Fedora; but its ADX hadn't started (no sound device there: duration 0), so the test now sets
  mpv's null audio output and checks the stream plays (3 s, 2 channels at 44.1 kHz, time
  going on). libmpv repinned (shinchiro deleted 20261005): 20261210, its licenses collected again
  (`tmp/libmpvlic`), mirrored in this repository's prerelease `libmpv-20261210`; built and run on
  the laptop with it (plugins, game audio, a video). CI at 3af9cb6: both runs pass, the
  AppImage's ADX plays on all four systems; but the Windows runner moved to Visual Studio 2026
  and vgmstream, configured for "Visual Studio 17 2022", silently built without it. Now cmake
  picks the newest Visual Studio (2022 on the laptop: built and run again), and
  `MMP_REQUIRE_VGMSTREAM` (both workflows) makes such a failure stop CI. Done: CI at d96d306
  built vgmstream on Visual Studio 2026; the Windows zip holds both plugin folders complete.

Until 2.6, a release built by CI has no Game Audio (the library isn't bundled yet): no release
before then.


Claude:

- [ ] `sdk/mmp_plugin.h`: interface version, `mmp_plugin_init(hostApi*, version)`, callback
  tables; additions-only structs with a size field; interface starts at **0.1**.
- [ ] Ownership and threading rules (sections 3.2, 4).
- [ ] Nim SDK (`sdk/`): `--noMain` + automatic `NimMain`, `--mm:orc -d:useMalloc`, try/except
  wrappers reporting to the Run Log, background-task helpers built on `post`.
- [ ] SDK build template: `-fvisibility=hidden`, version script exporting only
  `mmp_plugin_init`; a sanitizer (ASan) build target for plugin work.
- [ ] Loader (`dynlib`): manifest parse, interface version check, lazy decoder load with a
  once-guard, no unload before restart, menu description cache with change counter.
- [ ] Hook timing to the Run Log; crash attribution in `crash.log`; skip-file / start-off on the
  next start.
- [ ] Plugin folders (section 3.6) incl. bundled copies next to the binary / in the AppImage.
- [ ] Build both plugins in-tree as libraries: `plugins/modarchive/`, `plugins/gameaudio/`, each
  with manifest and make rule (still tracked by the player repo in this phase).
- [ ] `make install` installs plugins too (temp file + rename).
- [ ] Windows: `LoadLibraryExW` with the plugin folder for dependent DLLs (vgmstream codec DLLs
  move from `tools/windows.sh` into the Game Audio plugin's folder).
- [ ] **Released-binaries load test**: the player loads the last released plugin binaries (not
  the local folders); catches in-place interface breaks the in-tree build hides.

Checks:

- [ ] Phase 1 checks again.
- [ ] Before/after timings: one Library scan, one waveform render, one ReplayGain analysis.
- [ ] Concurrent probes work; turning Game Audio off mid-scan doesn't crash.
- [ ] Windows build works and runs on the laptop (`windows-laptop-ssh` memory, `tmp/windbl`).
- [ ] AppImage finds its bundled plugins.

User: commit (in one go, or interface + SDK / loader / plugin builds).

### Phase 3: separate repos

Decided (2026-12-15): repositories `arkl1te/majestic-gameaudio` and `arkl1te/majestic-modarchive`
(public, like the player), ISC like the player; a plugin's license files live in its own
repository (`licenses/`) and ship in its folder, not copied into the player's `assets/licenses`.
`tmp/split/split.sh` + `tmp/split/README.txt` (the user's steps) are ready.

Claude prepares:

- [x] `tmp/split/split.sh`: `git filter-repo` commands, one fresh clone per plugin repo, run in
  `tmp/` so this repo is never touched; each keeps only its paths, with their history (Game Audio:
  `vgm.nim`, `vgmexts.nim`, `tools/vgmstream.sh`, its patches, its licenses, the vgmstream
  `deps.lock` line; ModArchive: `modarchive.nim` and its plugin folder).
- [x] Each repo's README, LICENSE, CI workflow, build script, ready to add.
  Done 2026-12-15: split run and pushed by the user (9 commits each). In each clone
  (`tmp/split/out/<repo>`): `build.sh` (deps.lock: the player's `sdk/` at a pinned commit,
  sparse, or the player tree's own when nested in `plugins/<id>`; zippy / vgmstream;
  `--skipParentCfg`; `dist` makes the release zip with `licenses/`), CI (Arch + Windows,
  release on `v*`), README, LICENSE (ISC), `.gitignore`; Game Audio's vgm.nim finds vgmstream
  in its own `vendor/`. Built standalone on Linux and Windows (laptop); the player loads
  both from their zips on both; ModArchive scenarios match the baseline.

User:

1. Read `tmp/split/split.sh`, run it.
2. Create the GitHub repos, push.

Claude then:

- [x] Plugin repos' working trees: CI workflows and build files (see above). Changed from the
  first plan: CI builds on Arch and on Windows with MSVC (as the player does, not mingw); `sdk/`
  is pinned by commit (the player has no tag with it yet). Their Windows CI first failed on CRLF
  (`deps.lock` read with `\r`): `.gitattributes` keeps `*.sh` and `*.lock` LF, as the player's.
- [x] Player tree, prepared 2026-12-15 (uncommitted): `.gitignore` (`/plugins/*` but
  `plugins/testplug/`), `plugins.lock` (commit pins), `tools/plugins.sh` (fetch, status, build,
  dist), Makefile (plugins built by their `build.sh`, the list read after the fetch; testplug by
  the player's flags), `tools/build.sh` (no vgmstream), `tools/vgmstream.sh`, `deps.lock`'s
  vgmstream line, `assets/licenses/vgmstream.txt` and `CELT.txt` gone (Game Audio's now),
  `tools/windows.sh` / `tools/appimage.sh` (each plugin's release folder, licenses in it),
  license READMEs, TECHNICAL.md. Changed from the first plan: release builds build each plugin
  from its pinned commit with the release's own toolchain, rather than downloading the plugins'
  prebuilt zips: a Linux `.so` built elsewhere links other sonames of FFmpeg and the rest than
  the AppImage bundles, and the Windows build already has MSVC and vgmstream's codec DLLs.
  The plugins' own release zips are for installing a plugin on its own (Phase 4).
  Checked in a copy of the tree without the two plugin folders (`tmp/p3test`): `make` clones
  both at their pins and builds them, a second `make` builds nothing, `make install` lays them
  out, `status` warns as it should; the player built there plays game audio through them and
  ModArchive's scenarios match the baseline (but the test plugin, built beside it, listed on).

User:

1. Commit the removal of `plugins/`, then commit `plugins/` in `.gitignore`, then clone the split
   repos into `plugins/<id>/` (this order).
2. Commit and push the plugin repos, check CI, tag and publish the first plugin releases (0.1.0).
3. Give Claude the tags; Claude fills `plugins.lock`, builds a release the way CI does, checks the
   bundled plugins load.
4. Commit the player repo.

Checks:

- [ ] A clean build of the player with no plugin repos checked out works and runs without them.
- [ ] A release build bundles the pinned plugins, and they load.

Open decision (licenses of bundled plugins): copy them into `assets/licenses` for the user to
commit, or have the release build use cached, pinned plugin zips (the rule says release licenses
come from committed `assets/licenses`, never fetched per build).

### Phase 4: Plugins window as a manager

Decided 2026-12-15 (the user): **no plugin ships with the player**; every plugin is installed
from View > Plugins..., a manager reading an index of plugins, each in its own repository, and
downloading and installing from there. The window: a table like Visualizers..., checkboxes for
batch actions (Install, Enable/Disable, Remove), always grouped Active, Installed (disabled),
Available. Index in the player repo (`plugin-index.json`, read from main); installs confirmed per
batch, naming each plugin's repository; checksums from GitHub's release digests. This undoes the
bundling of 2.6 and Phase 3 (`plugins.lock`, the release builds' plugin folders, the updater
copying plugins): gone.

Done 2026-12-15 (uncommitted until the user commits): `src/pluginmgr.nim` (index, releases,
install, remove, staged `<id>.new` / `<id>.remove` applied at start), the window
(`plugins.nim`), wiring (majestic.nim: rows, actions, a new plugin loaded at once, Restart Now),
`plugin-index.json`, `pluginload` (`userPluginDir`, `findAllPlugins` with why, staged folders
skipped), releases without plugins (AppImage keeps Game Audio's system libraries), CI test:
install Game Audio from the real index and play an ADX. Checked: unit test
(`tmp/plugbase/unit/pm`), Linux nested KWin end to end (`tmp/plugbase/pmsrv/run-pm.sh`: install,
toggle, play, remove staged, restart, update staged, restart), Windows on the laptop
(`tmp/winplug/pmtest.ps1`, DLL in use: staged), baseline suite.

Left:
- The plugins' first releases (`v0.1.0` tags: their CI publishes the zips the manager installs);
  until then the index lists them as "No release yet", and the player's Linux CI test fails.
- Linux drift, solved 2026-12-15 the foobar2000 way (its vgmstream component carries its codec
  DLLs): Game Audio's Linux library builds every codec into itself from pinned sources
  (vgmstream's static mode, `patches/vgmstream.patch`: PIC, FFmpeg LGPL without `--enable-gpl`,
  Xiph's GitHub mirrors) on Ubuntu 22.04 (glibc 2.35), needing only the C library. Checked:
  built in `tmp/u2204` (rootless Ubuntu 22.04), FFmpeg reports LGPL 2.1+, decoded output
  identical to the system-linked build but Vorbis (float rounding, -132 dBFS), plays in the
  AppImage. The AppImage no longer carries Game Audio's libraries. Needs committing in
  majestic-gameaudio before its v0.1.0 tag.
- From the first list below: license per plugin, Install from file..., Open plugins folder,
  update checks without opening the window, plugin order and decoder conflicts, SDK docs.

Claude:

- [ ] Per plugin: version, status (loaded, incompatible, error, turned off after a crash),
  license, average `tick` cost if it uses one.
- [ ] Install from file... (zip, with source repo shown and confirmation), Uninstall (asking
  whether to keep its settings and cache), Open plugins folder.
- [ ] Update checks against each plugin's GitHub releases, reusing `src/updater.nim`; never
  offer a release the installed player can't load; never install silently; checksums.
- [ ] A notice when a change needs a restart. On Windows updates go to `<id>.new/` and are swapped
  in at the next start (a loaded DLL can't be replaced).
- [ ] Plugin order (precedence for Next and links) and decoder conflict choice (section 5).
- [ ] Developer docs in `sdk/`: manifest, threading rules, events first, example plugin,
  dependencies on the player's build baseline, licensing note (player ISC, release build includes
  GPL-3.0 libmpv parts).

User: commit the player; plugin releases (tag, publish) from then on are the user's, and the
player's update check reads them.

### What the user notices

Phases 1-3: nothing should change (that's the main test); new on disk: a plugins folder and the
plugins' own settings. Phase 4: the Plugins window gains version, status, install, uninstall and
update controls.

## 9. Long-run pitfalls, each with its fix

No dead ends: every item has a standard fix. The ones in **bold** are cheap now and tedious later,
so they belong in Phase 2 itself.

### 9.1 The interface

- **In-place changes breaking released plugins** (the nested layout makes casual changes easy):
  additions only, size field, version numbers, released-binaries load test.
- API growing into the whole app: verbs and copies only; unstable section first.
- **`tick` piling up**: events, timers, `post` (section 3.4).

### 9.2 Native libraries

- **Symbol clashes** (a plugin's own mpg123 / vorbis / FFmpeg pieces vs the ones libmpv loads):
  `-fvisibility=hidden`, version script exporting only `mmp_plugin_init`, `RTLD_LOCAL`, all set by
  the SDK's build template.
- Shared heap with `-d:useMalloc`: plugin memory bugs can surface in player code (attribution may
  blame the wrong side): ASan target.
- Overwriting a loaded library with `cp` can crash the running player (the user runs the installed
  binary): temp file + rename (`install(1)` or explicit rename); Windows: `<id>.new/` swap.
- Windows: wide-path loading, dependent DLL search path, antivirus flagging unsigned downloaded
  DLLs now and then.
- Toolchain drift (AppImage glibc baseline, mingw runtime, Nim versions): each plugin repo pins
  its Nim and builds on the player's baseline image; the SDK docs list those dependencies.
- External tools (ModArchive runs `curl`): player-provided HTTP later.

### 9.3 Versions and nested folders

- Stale local folder winning over the pin: build prints source/commit/dirty, warns when behind.
- Player / plugin / interface versions: manifest names the interface version needed; update check
  respects it; user copy beats bundled only when newer and compatible.
- Changelogs and READMEs assume one repo (`make-changelog` skill, README rules): the player's
  release notes list bundled plugin version changes from `plugins.lock`; each plugin repo has its
  own changelog; version-bump-after-tag applies per repo.

### 9.4 Data that outlives versions

- **Ids are permanent** (config on/off and settings, cache paths, `plugin-<id>-<command>` key and
  global-key bindings, script steps); display names may change.
- **Nothing stored as `mmpplug://`**: playlists, history, queue store plain paths and
  `<file>#<n>`.
- A plugin gone or off: its playlist and Library entries show as "needs plugin X", not missing.
- Settings records carry a version; the plugin migrates on load; the player never drops keys it
  doesn't recognise.
- Uninstall asks whether to keep settings and cache.

### 9.5 Trust

- Native plugins run with full user rights: source repo shown and confirmation at install, no
  silent updates, checksums. Licensing note in the SDK docs.

### 9.6 Tests and Claude's memory

- Plugin kits (`tmp/vgm`, `tmp/modarch`) move into their plugin repos (`tests/`), run against a
  pinned player release, still silent.
- At the split, update the memory notes that point at `src/vgm.nim`, `src/modarchive.nim` and
  their kits (vgmstream-tests, westwood/m2c-related, modarchive kit mentions).

## 10. Separate follow-up: event-driven main loop

Not part of Plan B, but Plan B's `post` and timer queue are its building blocks, so do it after
Phase 2.

- Measured 2026-12-07 on the user's running player (installed binary, playing "Fortification"):
  main thread ~15% of a core, ~4,300 wakeups/s averaged over 2.5 h (40.4 M voluntary context
  switches in 9,315 s), mostly in the `sleep(1)` of the idle loop.
- Fix:
  1. One wake signal (eventfd on Linux, an Event handle on Windows) plus a timer queue; the loop
     waits until the nearest timer. Wake sources: window input (X connection fd /
     `MsgWaitForMultipleObjectsEx`; windy may need a small patch in `patches/`), mpv
     `mpv_set_wakeup_callback` on every handle (main, standby, bridge) plus frame / preview / OSD
     ready flags, background threads through `post`, instance server and sync peer sockets, timers
     (`dirtyUntil`, OSD timeouts, 1 s cursor hide, 3 s Ctrl+2 reset, retries).
  2. Safety net: a ceiling of 50-100 ms on the wait, so a forgotten source is at worst ~100 ms
     late, never "stuck until the mouse moves"; idle wakeups ~10-20/s.
  3. Debug builds run every old poll each pass too and log `missed wake: <source>` when a poll
     finds work no wake announced.
- Migration: `sleep(1)` -> `wait(timeout)` at 1 ms (same behaviour), then raise the ceiling
  5 -> 20 -> 100 ms as sources get wired, measuring wakeups/s (voluntary context switches in
  `/proc/<pid>/task/<tid>/status`) after each step; each step revertible. Video and vsync pacing
  unchanged (mpv's frame callback is a wake source; the UI redraw cap stays; the NVIDIA vsync-off
  workaround near the window creation stays).

## 11. Open items

- Bundled plugins' licenses (Phase 3): decided 2026-12-15, each plugin's own `licenses/`, shipped
  in its folder.
- Whether to keep `tick` at all for third parties (current plan: opt-in via manifest).
- An unexplained thread of the user's running player at ~79% of a core (a Nim-created thread
  named `majestic-media-`, few context switches, i.e. busy-running) seen 2026-12-07 while playing
  "Fortification". Unknown whether a visualizer was open; the user hasn't answered yet. If not,
  sample it with `tmp/black/ipsample <tid> <seconds>` (perf, no ptrace).

## 12. Where to start

Phase 1, step 1: `hostapi.nim` and moving ModArchive Music out of majestic.nim.
