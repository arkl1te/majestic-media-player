## ModArchive Music (id modarchive): random modules from modarchive.org
## (modarchive), each fetched into the cache and put at the end of the Default
## playlist: at once when Play is turned on, then one ahead while a song plays
## (fetched as it starts, added as it's about to end, for the playlist to go on
## to it), or as Next is pressed on the last.
##
## It asks the player for everything through hostapi alone. It isn't called
## every iteration: `pulse` (what it does as time goes) runs from a timer while
## something's going on (Play on, a page or a module being fetched, songs to
## move or refresh), every 0.01 s while a download runs, else every 0.25 s,
## and at once as playback changes or one of its items is picked.

import std/[os, strutils, strformat, sequtils, sets, times, json]
import hostapi
import modarchive

const
  Ahead = 10.0       ## seconds before a song's end that the next one goes in the playlist
  BusyPulse = 0.01   ## a download running: how often it's checked (each of its steps waits that long)
  IdlePulse = 0.25   ## otherwise, while something's going on

type
  ModArc = ref object
    host: Host
    playing: bool                     ## Run > ModArchive Music > Play is on
    job: FetchJob                     ## a random module being fetched
    pick: FetchJob                    ## a module a link named, to play once fetched
    ready: Module                     ## fetched ahead, in no playlist yet (id 0: none)
    want: bool                        ## one is to play as soon as it's fetched
    failures: int                     ## fetches failed in a row
    retryAt: float                    ## no fetch before then, after a failure
    measuring: seq[tuple[module: Module, pick: bool]]  ## fetched, their ReplayGain to
                                      ## analyze first (Analyze and Apply ReplayGain); pick:
                                      ## a link's, to play then, else to be `ready`
    rg: ReplayGainJob                 ## the analysis of measuring[0], once asked for
    old: seq[tuple[id: int, path: string]]  ## songs kept as older versions kept them, to move
    oldRead: bool                     ## those looked for (once a run)
    info: InfoJob                     ## the page of one of them being read
    infoAt: float                     ## the next page read no sooner (a second apart)
    infoFails: int                    ## pages that couldn't be had, in a row
    moved: int                        ## songs moved since the playlists were last saved
    refreshing: seq[tuple[id: int, path: string]]  ## Refresh Tags from ModArchive: songs whose
                                      ## page is still to be read, the first being read
    refreshJob: InfoJob               ## that page
    refreshAt: float                  ## the next page read no sooner (a second apart)
    refreshed: tuple[done, failed, total: int]  ## of the songs asked for since the list was empty
    timer: int                        ## the pulse's timer; 0 for none

proc now(): float = epochTime()

proc countLabel(n: int, what: string): string =
  if n == 1: "1 " & what else: $n & " " & what & "s"

proc normPath(p: string): string =
  result = p.strip.expandTilde
  if result.len == 0: return
  if not result.isAbsolute: result = getCurrentDir() / result
  result = result.normalizedPath

# --- settings ----------------------------------------------------------------------
# Kept as the plugin's own in the config; older versions kept them as keys of
# the config itself (modArc...), read once as the plugin first starts.

const Settings = [
  ("replayGain", "modArcReplayGain", false),  ## each new song's ReplayGain analyzed first
  ("keepDefault", "modArcKeepDefault", true), ## off: starting empties the Default playlist
  ("remember", "modArcRemember", false),      ## its songs deleted go in the blacklist
  ("radio", "modArcRadio", false)]            ## Play as last turned on or off

proc migrateSettings(h: Host) =
  if h.setting("radio") != nil: return
  for (key, old, default) in Settings:
    let v = h.legacySetting(old)
    h.setBool(key, if v != nil and v.kind == JBool: v.getBool else: default)

proc get(m: ModArc, key: string): bool =
  for (k, _, default) in Settings:
    if k == key: return m.host.boolSetting(key, default)

proc put(m: ModArc, key: string, value: bool) = m.host.setBool(key, value)

proc osd(m: ModArc, text: string, secs = 1.5) = m.host.osd(text, secs)

proc osdError(m: ModArc, text: string) = m.host.osd(text, m.host.osdErrorSecs)

# --- the pulse's timer -------------------------------------------------------------

proc pulse(m: ModArc)  # below

proc busy(m: ModArc): bool =
  ## A download under way: checked often.
  running(m.job) or running(m.pick) or m.info != nil or m.refreshJob != nil

proc active(m: ModArc): bool =
  m.busy or m.playing or not m.oldRead or m.old.len > 0 or m.moved > 0 or
    m.refreshing.len > 0 or m.measuring.len > 0 or m.job != nil or m.pick != nil

proc schedule(m: ModArc, soon = false) =
  ## The next pulse: at once when `soon`, else as `busy` says, and none when
  ## nothing's going on.
  if m.timer != 0:
    if not soon: return
    m.host.cancelTimer(m.timer)
    m.timer = 0
  if not soon and not m.active: return
  let after = if soon: 0.0 elif m.busy: BusyPulse else: IdlePulse
  m.timer = m.host.timer(after, proc () =
    m.timer = 0
    m.pulse()
    m.schedule())

proc wake(m: ModArc) = m.schedule(soon = true)

# --- songs -------------------------------------------------------------------------

proc last(m: ModArc): bool =
  ## A module from the archive plays, the last entry of the Default playlist
  ## (the playlist would end with it), nothing queued after it.
  let pl = m.host.place()
  if not pl.inDefault or pl.queued > 0: return
  moduleIdOf(m.host.player().entry) > 0 and pl.index == pl.count - 1

proc kept(m: ModArc): HashSet[string] =
  ## The modules the cache keeps: those in a playlist, and the one fetched ahead.
  for i in 0 ..< m.host.playlistCount():
    for e in m.host.entries(i):
      if moduleIdOf(e) > 0: result.incl e
  if m.ready.id != 0: result.incl m.ready.path
  for x in m.measuring: result.incl x.module.path

proc library(m: ModArc): string =
  ## The ModArchive library (Keep Played Songs in a Library): the one
  ## listing the played modules' folder alone; "" for none.
  m.host.libraryListing(cacheRoot().normPath)

proc add(m: ModArc, module: Module, play: bool) =
  ## A module goes at the end of the Default playlist, and plays when `play`:
  ## kept with those played from now on (settle), and so in the ModArchive
  ## library, if there's one.
  if m.host.editLocked(): return
  var module = module
  let was = module.path
  settle(module)
  if module.path != was and m.library.len > 0: m.host.walkAgain(cacheRoot())
  m.host.addToDefault(module.path, "ModArchive: add", play)
  if play and module.title.len > 0: m.osd("ModArchive: " & module.title, 3)

proc deliver(m: ModArc, play: bool) =
  ## The module fetched ahead goes at the end of the Default playlist, and
  ## plays when `play`.
  if m.ready.id == 0 or m.host.editLocked(): return
  let module = m.ready
  m.ready = Module()
  m.add(module, play)

proc measures(m: ModArc, module: Module): bool =
  ## Analyze and Apply ReplayGain is on, and the song has no values yet (in
  ## its .m2c: modules keep no tags).
  m.get("replayGain") and m.host.replayGainMissing(module.path)

proc measure(m: ModArc) =
  ## The songs fetched whose ReplayGain is analyzed and applied before they
  ## play: one at a time, as Analyze and Apply as Track does, after any
  ## analysis of the user's. Done (or failed, or cancelled), a song becomes
  ## the one fetched ahead, or plays (a link's).
  if m.measuring.len == 0 or m.rg != nil: return
  let pick = m.measuring[0].pick
  m.rg = m.host.analyzeReplayGain(m.measuring[0].module.path, nil, proc () =
    m.rg = nil
    if m.measuring.len == 0: return
    let (module, pick) = m.measuring[0]
    m.measuring.delete(0)
    if pick: m.add(module, play = true) else: m.ready = module
    m.wake())
  if pick or m.want: m.osd("ModArchive: analyzing ReplayGain...", 3)

proc moved(m: ModArc, was, path: string) =
  ## A song kept moved (migrate, refreshInfo): the playlists' entries, the
  ## queue's and the Library follow it.
  m.host.fileMoved(was, path)
  inc m.moved

proc migrate(m: ModArc) =
  ## The songs older versions kept (a folder named by each one's id, no tags
  ## of their own): one at a time, a second apart, each one's page read for
  ## its id, artist... (its .m2c) and the year it was uploaded, where it
  ## moves (modarchive.migrate). One fetched ahead, unplayed, goes. The song
  ## playing waits for another to play.
  if not m.oldRead:
    m.oldRead = true
    let keep = m.kept
    for (id, path) in oldKept():
      if path.parentDir.parentDir == aheadRoot() and path notin keep:
        forget(path)
      else: m.old.add (id, path)
  let playing = m.host.player().path
  if m.info != nil:
    if not poll(m.info): return
    let j = m.info
    m.info = nil
    m.infoAt = now() + 1.0
    if j.failed:
      # Unreachable: tried again on the next run.
      inc m.infoFails
      if m.infoFails >= 3: m.old.setLen 0
    elif j.path == playing: m.old.add (j.id, j.path)
    else:
      m.infoFails = 0
      let path = modarchive.migrate(j.path, j.id, j.info)
      if path != j.path: m.moved(j.path, path)
  if m.moved > 0 and (m.old.len == 0 or m.moved >= 20):
    m.moved = 0
    m.host.savePlaylists()
    if m.library.len > 0: m.host.walkAgain(cacheRoot())
  if m.info != nil or m.old.len == 0 or now() < m.infoAt: return
  for i, (id, path) in m.old:
    if path == playing: continue
    m.old.delete(i)
    if fileExists(path): m.info = fetchInfo(id, path)
    return

proc refresh(m: ModArc, paths: seq[string]) =
  ## Refresh Tags from ModArchive: each song's page read again, a second
  ## apart (refreshPulse), what it says going over the song's tags
  ## (modarchive.refreshInfo).
  if m.refreshing.len == 0: m.refreshed = (0, 0, 0)
  var n = 0
  for p in paths:
    let id = moduleIdOf(p)
    if id == 0 or m.refreshing.anyIt(it.path == p): continue
    m.refreshing.add (id, p)
    inc n
  if n == 0: return
  m.refreshed.total += n
  m.osd("ModArchive: refreshing the tags of " & (if n == 1: paths[0].extractFilename
    else: countLabel(n, "song")) & "...", 3)
  m.wake()

proc refreshPulse(m: ModArc) =
  if m.refreshJob != nil:
    if not poll(m.refreshJob): return
    let j = m.refreshJob
    m.refreshJob = nil
    m.refreshAt = now() + 1.0
    if m.refreshing.len > 0 and m.refreshing[0].path == j.path: m.refreshing.delete(0)
    if j.failed or not j.info.found: inc m.refreshed.failed
    else:
      # The song playing keeps its folder (Windows: mpv has it open).
      let (path, error) = refreshInfo(j.path, j.id, j.info, move = j.path != m.host.player().path)
      if error.len > 0: inc m.refreshed.failed
      else:
        inc m.refreshed.done
        if path != j.path: m.moved(j.path, path)  # saved by migrate
        m.host.tagsChanged(path)
    let r = m.refreshed
    if m.refreshing.len > 0:
      m.osd(&"ModArchive: refreshing tags ({r.done + r.failed + 1}/{r.total})...", 3)
    elif r.failed == 0:
      m.osd("ModArchive: refreshed the tags of " &
        (if r.total == 1: j.path.extractFilename else: countLabel(r.total, "song")), 3)
    else:
      m.osdError(&"ModArchive: refreshed the tags of {r.done} of {countLabel(r.total, \"song\")}; " &
        (if r.failed == 1: "a page" else: $r.failed & " pages") & " couldn't be read")
    return
  if m.refreshing.len == 0 or now() < m.refreshAt: return
  let (id, path) = m.refreshing[0]
  m.refreshJob = fetchInfo(id, path)

proc pulse(m: ModArc) =
  m.refreshPulse()
  # A module a link named: it plays as it comes (its ReplayGain analyzed
  # first, when asked to).
  if poll(m.pick):
    let j = m.pick
    m.pick = nil
    if j.error.len == 0:
      if m.measures(j.module): m.measuring.add (j.module, true)
      else: m.add(j.module, play = true)
      prune(m.kept, m.library.len > 0)
    else: m.osdError("ModArchive: " & j.error)
  if poll(m.job):
    let j = m.job
    m.job = nil
    if j.error.len == 0:
      if m.measures(j.module): m.measuring.add (j.module, false)
      else: m.ready = j.module
      m.failures = 0
      prune(m.kept, m.library.len > 0)
    elif m.playing:
      inc m.failures
      m.retryAt = now() + min(60.0, 5.0 * m.failures.float)
      if m.failures >= 5:
        m.playing = false
        m.want = false
        m.osdError("ModArchive: " & j.error & "; gave up")
      elif m.want: m.osdError("ModArchive: " & j.error & "; trying again...")
  m.measure()
  m.migrate()
  # Left on (radio) and one of its songs plays again from the Default
  # playlist (Play after a restart, or picked there): it goes on as it was,
  # the next song fetched ahead, none played now.
  let p = m.host.player()
  if not m.playing and m.get("radio") and p.playing and not m.host.editLocked() and
     m.host.place().inDefault and moduleIdOf(p.entry) > 0:
    (m.playing, m.failures, m.retryAt) = (true, 0, 0.0)
    m.osd("ModArchive: radio resumed")
  if not m.playing: return
  if m.ready.id == 0:
    if m.job == nil and not m.measuring.anyIt(not it.pick) and now() >= m.retryAt:
      m.job = fetchRandom()
    return
  if m.want:
    m.want = false
    m.deliver(play = true)
  elif m.last and not p.fileLoops:
    # About to end: the next one goes in, the playlist goes on to it.
    if p.loaded and not p.stopped and p.duration > 0 and
       (p.duration - p.timePos) / max(p.speed, 0.01) < Ahead:
      m.deliver(play = false)

proc randomNow(m: ModArc) =
  ## A random song plays now: the one fetched ahead, else the next fetched.
  if m.ready.id != 0: m.deliver(play = true)
  else:
    m.want = true
    m.retryAt = 0
    m.osd("ModArchive: finding a random song...", 3)
  m.wake()

proc fresh(m: ModArc) =
  ## Keep the Default Playlist off: the Default playlist empties (one undo
  ## step) before the plugin starts in it. What plays goes on until its
  ## first song comes.
  if m.get("keepDefault"): return
  if m.host.entries(m.host.place().defaultTab).len == 0: return
  m.host.clearDefault("ModArchive: clear")

proc play(m: ModArc, on: bool, random = true, remember = true) =
  ## Run > ModArchive Music > Play: on, a random song plays at once (unless
  ## not `random`: a link's module is to play instead). Remembered (radio)
  ## unless the plugin itself is being turned off.
  if on and m.host.editLocked():
    m.osd("The playlist follows the synchronized group's master")
    return
  m.playing = on
  if remember and m.get("radio") != on: m.put("radio", on)
  m.failures = 0
  m.retryAt = 0
  if on:
    if random:
      m.fresh()
      m.randomNow()
  else:
    m.want = false
    cancel(m.job)
    cancel(m.pick)
    m.job = nil
    m.pick = nil
    # Songs waiting on their ReplayGain go too (kept in the cache).
    if m.rg != nil: m.host.cancelReplayGain(m.rg)
    m.rg = nil
    m.measuring.setLen 0
    m.osd("ModArchive: off")
  m.wake()

proc takeLinks(m: ModArc, links: seq[string]): seq[string] =
  ## Links to modarchive.org opened, added or dropped: Play on, and the
  ## module one names plays (fetched first), else a random one; the others
  ## are left.
  var ids: seq[int]
  for l in links:
    let id = linkModuleId(l)
    if id < 0: result.add l
    else: ids.add id
  if ids.len == 0: return
  if m.host.editLocked():
    m.osd("The playlist follows the synchronized group's master")
    return
  m.fresh()
  let named = ids.filterIt(it > 0)
  if named.len > 0:
    # The first module named; a random one waiting to play gives way to it.
    if not m.playing: m.play(true, random = false)
    m.want = false
    cancel(m.pick)
    m.pick = fetchModule(named[0])
    m.osd("ModArchive: fetching module " & $named[0] & "...", 3)
    m.wake()
  elif not m.playing: m.play(true)
  else: m.randomNow()  # on already: the next random song, now

proc next(m: ModArc, reason: NextReason, path: string): bool =
  ## Next on the last song (or its end, should the next one not have come
  ## in time), or the song playing deleted: the next random one, at once
  ## when fetched ahead.
  if not m.playing: return false
  case reason
  of nrDeleted:
    if moduleIdOf(path) == 0: return false
  of nrNext, nrEnded:
    if not m.last: return false
  m.randomNow()
  true

proc openSongPages(m: ModArc, paths: seq[string]) =
  ## Open Song in Browser: the archive's page of each module (10 at most).
  var n = 0
  for path in paths:
    let id = moduleIdOf(path)
    if id == 0: continue
    m.host.openExternally(pageUrl(id))
    inc n
    if n == 10: break

proc remembers(m: ModArc): bool =
  ## Remove and remember is on: the plugin's songs deleted go in its blacklist.
  m.get("remember") and m.host.isOn()

proc songsMenu(m: ModArc, menu: PluginMenu, paths: seq[string]) =
  ## The plugin's submenu about the songs among paths: their pages, their
  ## tags read from there again, their deletion and the blacklist.
  let songs = paths.filterIt(moduleIdOf(it) > 0)
  if songs.len == 0: return
  let many = if songs.len > 1: &" ({songs.len} songs)" else: ""
  let s = menu.sub("ModArchive plugin")
  s.item("Open Song in Browser" & (if songs.len > 1: &" ({min(songs.len, 10)} songs)" else: ""),
    action = proc () = m.openSongPages(songs))
  s.item("Refresh Tags from ModArchive" & many, action = proc () = m.refresh(songs))
  s.sep()
  s.item("Delete file" & many, enabled = not m.host.playlistLocked(),
    action = proc () = m.host.askDelete(songs))
  # Songs deleted go in the blacklist, never picked at random again.
  s.check("Remove and remember", checked = m.get("remember"), action = proc () =
    m.put("remember", not m.get("remember"))
    m.osd("ModArchive: " & (if m.get("remember"): "songs deleted go in the blacklist"
      else: "songs deleted aren't remembered")))
  # The blacklist in the default text editor (made first, its header alone,
  # should it not be there).
  s.item("See blacklist", action = proc () = m.host.openExternally(ensureBlacklist()))

proc setLibrary(m: ModArc, on: bool) =
  ## Keep Played Songs in a Library: the ModArchive library made, listing
  ## the songs played (their folder), scanned at once; off, it goes (the
  ## songs stay in the cache, pruned as the rest).
  let name = m.library
  if on and name.len == 0:
    let root = cacheRoot()
    try: createDir(root) except OSError: discard
    # Each song is in a folder of its own: listed flat, not a header per song.
    let made = m.host.addLibrary("ModArchive", @[root], flat = true)
    m.osd("ModArchive: the songs played are in the " & made & " library", 3)
  elif not on and name.len > 0:
    m.host.removeLibrary(name)
    m.osd("ModArchive: removed the " & name & " library", 3)

proc runMenu(m: ModArc, menu: PluginMenu) =
  menu.check("Play", checked = m.playing, action = proc () = m.play(not m.playing))
  menu.sep()
  # Each new song's ReplayGain analyzed and applied before it plays.
  menu.check("Analyze and Apply ReplayGain", checked = m.get("replayGain"), action = proc () =
    m.put("replayGain", not m.get("replayGain"))
    m.osd("ModArchive: ReplayGain analysis " & (if m.get("replayGain"): "on" else: "off")))
  # The songs played, kept (not pruned) and listed in a library of their own.
  menu.check("Keep Played Songs in a Library", checked = m.library.len > 0, action = proc () =
    m.setLibrary(m.library.len == 0))
  # Off: Play turned on, or a link dropped, empties the Default playlist first.
  menu.check("Keep the Default Playlist", checked = m.get("keepDefault"), action = proc () =
    m.put("keepDefault", not m.get("keepDefault"))
    m.osd("ModArchive: " & (if m.get("keepDefault"): "keeps the Default playlist"
      else: "empties the Default playlist as it starts")))

proc turnedOff(m: ModArc) =
  if m.playing: m.play(false, remember = false)
  # Left to move on a run with it on.
  cancel(m.info)
  m.info = nil
  cancel(m.refreshJob)
  m.refreshJob = nil
  m.refreshing.setLen 0
  if m.moved > 0: m.host.savePlaylists()
  m.old.setLen 0
  (m.oldRead, m.moved) = (false, 0)
  m.timer = 0  # the player took its timers away

proc deleteNote(m: ModArc, owned, total: int): string =
  ## What the delete confirmation says of the songs among the files.
  let one = total == 1
  result = if one: "ModArchive Music downloaded it: it's deleted for good."
    elif owned == total: "ModArchive Music downloaded them: they're deleted for good."
    else: countLabel(owned, "song") & " of them, downloaded by ModArchive Music, " &
      (if owned == 1: "is" else: "are") & " deleted for good."
  if m.remembers:
    result.add " " & (if owned == 1: "Remove and remember puts it in the blacklist: it's never picked at random again."
      else: "Remove and remember puts them in the blacklist: they're never picked at random again.")

proc scriptStep(m: ModArc, cmd: string, args: seq[string]): bool =
  case cmd
  of "plugdump":  # the plugins turned on, ModArchive Music's state and the Default playlist
    let pl = m.host.place()
    let p = m.host.player()
    stderr.writeLine "plugins on=", $m.host.pluginsOn(), " modarc playing=", m.playing,
      " want=", m.want, " fetching=", running(m.job), " pick=", running(m.pick), " ready=", m.ready.id, ":", m.ready.file,
      " failures=", m.failures, " measuring=", $m.measuring.mapIt(it.module.file & (if it.pick: "(pick)" else: "")),
      " rg=", (if m.rg == nil or not m.rg.started: "-" elif m.rg.done: "done" else: "running"), " rgOn=", m.get("replayGain"),
      " default=", $m.host.entries(pl.defaultTab).mapIt(it.extractFilename),
      " playingTab=", pl.tab, " scratch=", pl.defaultTab, " entry=", p.entry.extractFilename,
      " t=", p.timePos.formatFloat(ffDecimal, 1), "/", p.duration.formatFloat(ffDecimal, 1)
    true
  of "modarcready":  # id path: Play on (nothing fetched now), that song fetched ahead
    m.playing = true
    if args.len > 1:
      m.ready = Module(id: parseInt(args[0]), path: args[1], file: args[1].extractFilename)
    m.wake()
    true
  else: false

proc newModArchivePlugin*(host: Host): Plugin =
  useHost(host)
  let m = ModArc(host: host)
  migrateSettings(host)
  if host.isOn(): m.wake()
  Plugin(id: "modarchive",
    runMenu: proc (menu: PluginMenu) = m.runMenu(menu),
    videoMenu: proc (menu: PluginMenu) =
      let p = m.host.player()
      if p.loaded: m.songsMenu(menu, @[p.path]),
    playlistMenu: proc (menu: PluginMenu, paths: seq[string]) = m.songsMenu(menu, paths),
    next: proc (reason: NextReason, path: string): bool = m.next(reason, path),
    takeLinks: proc (links: seq[string]): seq[string] = m.takeLinks(links),
    owns: proc (path: string): bool = moduleIdOf(path) > 0,
    deleteOwned: proc (path: string) = forget(path, remember = m.remembers),
    deleteNote: proc (owned, total: int): string = m.deleteNote(owned, total),
    locate: proc (path: string): bool = moduleIdOf(path) > 0,
    playbackChanged: proc () = m.wake(),
    scriptStep: proc (cmd: string, args: seq[string]): bool = m.scriptStep(cmd, args),
    turnedOn: proc () = m.wake(),
    turnedOff: proc () = m.turnedOff())
