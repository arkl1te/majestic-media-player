## A plugin library (mmp_plugin.h) loaded: the player's hostapi Host made
## an MmpHost for it, its MmpPlugin made a hostapi Plugin for the player, so
## the rest of the player can't tell it from one built in. Loaded once, never
## unloaded (a thread of its own, or mpv's, may be inside it).
##
## Everything here runs on the main thread but the decoder's procs, which
## go straight from the library to the decoder registry, untouched.

import std/[json, tables, strutils, os, algorithm, monotimes, times, sequtils]
when not defined(windows): import std/dynlib
import hostapi, mmpabi
import crashlog

type
  Loaded = ref object
    ## A library loaded, kept for good (GC_ref): its MmpHost's ctx.
    lib: pointer
    host: Host
    table: MmpHost
    plugin: ptr MmpPlugin
    id: string
    answer: string                       ## the last answer to a verb, till the next
    jobs: Table[int, ReplayGainJob]      ## its ReplayGain analyses, by id
    nextJob: int

var loaded: seq[Loaded]

const SlowHook = 0.05  ## seconds a hook may take before the Run Log says so

# --- the library itself ---------------------------------------------------------------

when defined(windows):
  # LoadLibraryExW: a path in any script (dynlib's LoadLibraryA takes the
  # ANSI code page's alone), and the library's own folder searched for the
  # DLLs it needs (Game Audio's codecs), then the usual places.
  proc LoadLibraryExW(name: WideCString, file: pointer, flags: uint32): pointer {.
    stdcall, importc, dynlib: "kernel32".}
  proc GetProcAddress(module: pointer, name: cstring): pointer {.stdcall, importc, dynlib: "kernel32".}
  proc GetLastError(): uint32 {.stdcall, importc, dynlib: "kernel32".}
  const
    LoadLibrarySearchDllLoadDir = 0x100'u32
    LoadLibrarySearchDefaultDirs = 0x1000'u32

  proc openLibrary(path: string): tuple[lib: pointer, error: string] =
    let lib = LoadLibraryExW(newWideCString(path.absolutePath), nil,
      LoadLibrarySearchDllLoadDir or LoadLibrarySearchDefaultDirs)
    if lib == nil: (nil, "Windows error " & $GetLastError()) else: (lib, "")

  proc symbol(lib: pointer, name: string): pointer = GetProcAddress(lib, name.cstring)
else:
  # dlopen: its symbols kept to itself (RTLD_LOCAL), all resolved at once.
  proc openLibrary(path: string): tuple[lib: pointer, error: string] =
    let lib = loadLib(path)
    if lib == nil: (nil, "") else: (cast[pointer](lib), "")

  proc symbol(lib: pointer, name: string): pointer = cast[LibHandle](lib).symAddr(name)

proc pluginCall(l: Loaded, hook: string, args: JsonNode = nil): JsonNode =
  ## One of the plugin's hooks; null for none. A crash in it is the plugin's
  ## (crashlog); one slower than SlowHook is said in the Run Log.
  let a = if args == nil: "{}" else: $args
  let t0 = getMonoTime()
  let was = pluginEnter(l.id.cstring, hook.cstring)
  let r = l.plugin.call(hook.cstring, a.cstring)
  pluginLeave(was)
  let took = (getMonoTime() - t0).inMilliseconds
  if took.float >= SlowHook * 1000 and hook != "describe" and l.host != nil and l.host.log != nil:
    l.host.log(hook & " took " & $took & " ms (the player waits for it)")
  if r == nil: return newJNull()
  try: parseJson($r)
  except CatchableError: newJNull()

proc verb(l: Loaded, name: string, a: JsonNode): JsonNode =
  ## One of the player's verbs, for the plugin.
  let h = l.host
  result = newJNull()
  case name
  of "osd": h.osd(a{"text"}.getStr, a{"secs"}.getFloat(1.5))
  of "osdErrorSecs": result = %h.osdErrorSecs
  of "log": h.log(a{"text"}.getStr)
  of "openExternally": h.openExternally(a{"target"}.getStr)
  of "player": result = %h.player()
  of "place": result = %h.place()
  of "playlistLocked": result = %h.playlistLocked()
  of "editLocked": result = %h.editLocked()
  of "entries": result = %h.entries(a{"tab"}.getInt)
  of "playlistCount": result = %h.playlistCount()
  of "addToDefault": h.addToDefault(a{"path"}.getStr, a{"undoLabel"}.getStr, a{"play"}.getBool)
  of "clearDefault": h.clearDefault(a{"undoLabel"}.getStr)
  of "fileMoved": h.fileMoved(a{"was"}.getStr, a{"path"}.getStr)
  of "savePlaylists": h.savePlaylists()
  of "tagsChanged": h.tagsChanged(a{"path"}.getStr)
  of "askDelete": h.askDelete(a{"paths"}.to(seq[string]))
  of "readTags": result = %h.readTags(a{"path"}.getStr)
  of "writeTags":
    result = %h.writeTags(a{"path"}.getStr, a{"tags"}.to(Table[string, seq[string]]),
      a{"cleared"}.to(seq[string]))
  of "tagsPath": result = %h.tagsPath(a{"path"}.getStr)
  of "moduleTags":
    let (artist, date) = h.moduleTags(a{"path"}.getStr)
    result = %*{"artist": artist, "date": date}
  of "libraryListing": result = %h.libraryListing(a{"folder"}.getStr)
  of "addLibrary":
    result = %h.addLibrary(a{"name"}.getStr, a{"paths"}.to(seq[string]), a{"flat"}.getBool)
  of "removeLibrary": h.removeLibrary(a{"name"}.getStr)
  of "walkAgain": h.walkAgain(a{"path"}.getStr)
  of "replayGainMissing": result = %h.replayGainMissing(a{"path"}.getStr)
  of "analyzeReplayGain":
    inc l.nextJob
    let id = l.nextJob
    l.jobs[id] = h.analyzeReplayGain(a{"path"}.getStr,
      proc () = discard l.pluginCall("replayGainStarted", %*{"job": id}),
      proc () =
        l.jobs.del id
        discard l.pluginCall("replayGainDone", %*{"job": id}))
    result = %id
  of "cancelReplayGain":
    let id = a{"job"}.getInt
    if id in l.jobs:
      h.cancelReplayGain(l.jobs[id])
      l.jobs.del id
  of "setting": result = h.setting(a{"key"}.getStr)
  of "setSetting": h.setSetting(a{"key"}.getStr, a{"value"})
  of "legacySetting": result = h.legacySetting(a{"key"}.getStr)
  of "timer":
    let box = new int  # its id, once the player gave it
    box[] = h.timer(a{"after"}.getFloat, proc () =
      discard l.pluginCall("timer", %*{"id": box[]}))
    result = %box[]
  of "cancelTimer": h.cancelTimer(a{"id"}.getInt)
  of "isOn": result = %h.isOn()
  of "pluginsOn": result = %h.pluginsOn()
  else: return nil
  if result == nil: result = newJNull()

proc hostCall(ctx: pointer, verbName, args: cstring): cstring {.cdecl, gcsafe.} =
  {.cast(gcsafe).}:
    let l = cast[Loaded](ctx)
    try:
      let a = if args == nil or args[0] == '\0': newJObject() else: parseJson($args)
      let r = l.verb($verbName, a)
      if r == nil: return nil  # a verb it doesn't know
      l.answer = $r
    except Exception as e:
      try: stderr.writeLine "plugins: ", l.id, " asked ", $verbName, ": ", e.msg
      except IOError: discard
      l.answer = "null"
    l.answer.cstring

# --- its menus ------------------------------------------------------------------------

proc menuAction(l: Loaded, id: int): proc () =
  ## A closure of its own for each id: closures made in a loop would share
  ## the loop's variable, every item running the last one's action.
  if id == 0: return nil
  result = proc () = discard l.pluginCall("menuAction", %*{"id": id})

proc commandRun(l: Loaded, id: string): proc () =
  result = proc () = discard l.pluginCall("runCommand", %*{"id": id})

proc addMenu(l: Loaded, m: PluginMenu, items: JsonNode) =
  ## The plugin's menu (as the interface has it) as a hostapi one: its
  ## actions go back to the plugin by id.
  if items == nil or items.kind != JArray: return
  for it in items:
    let label = it{"label"}.getStr
    let enabled = it{"enabled"}.getBool(true)
    let act = l.menuAction(it{"action"}.getInt(0))
    case it{"kind"}.getStr
    of "item": m.item(label, enabled, act)
    of "check": m.check(label, it{"checked"}.getBool, enabled, act)
    of "sep": m.sep()
    of "sub": l.addMenu(m.sub(label, enabled), it{"children"})
    else: discard

# --- loading ----------------------------------------------------------------------

const ApiVersion* = $ApiMajor & "." & $ApiMinor
  ## This player's plugin interface, as manifests name it ("0.1")

proc apiCompatible*(api: string): bool =
  ## Whether a plugin built for interface `api` ("major.minor") loads here.
  let v = api.split('.')
  if v.len != 2: return false
  let (major, minor) = try: (parseInt(v[0]), parseInt(v[1])) except ValueError: return false
  major >= 0 and minor >= 0 and compatible(major.uint32, minor.uint32)

# --- which players load which plugins ------------------------------------------------

const
  PlayerVersion = staticRead("../VERSION").strip
  SdkFiles = ["mmp_plugin.h", "mmpabi.nim", "hostapi.nim", "mmpsdk.nim", "exports.map"]
    ## the plugin interface: what a plugin is built with (sdk/)
  ApiPlayers = [
    # (interface, the first player release with it, sdk/'s fingerprint there)
    ("0.1", "0.28.0", "42466f43bf96be20"),
  ]
    ## Each plugin interface and the first player release offering it: which
    ## players a plugin built for one loads in (View > Plugins...' Required).
    ## The build stops when sdk/ no longer matches the current interface's
    ## fingerprint: a change that breaks plugins built before it takes an
    ## interface bump (ApiMinor, MMP_API_MINOR) and a line here naming the
    ## release it goes out in; one that doesn't, the new fingerprint in place
    ## of the old.

proc sdkFingerprint(): string {.compileTime.} =
  ## FNV-1a (64 bits) of every sdk/ file, line endings as LF (a Windows
  ## checkout's CRLF changes nothing).
  var h = 0xcbf29ce484222325'u64
  for f in SdkFiles:
    for c in (f & "\0" & staticRead("../sdk/" & f).replace("\r\n", "\n") & "\0"):
      h = (h xor c.uint64) * 0x100000001b3'u64
  h.toHex.toLowerAscii

proc apiParts(api: string): (int, int) =
  ## "major.minor" as numbers; (-1, -1) when it isn't one.
  let v = api.split('.')
  if v.len != 2: return (-1, -1)
  try: (parseInt(v[0]), parseInt(v[1])) except ValueError: (-1, -1)

proc versionLater(a, b: string): bool =
  ## Whether release a ("0.29.0") came after b.
  let (x, y) = (a.split('.'), b.split('.'))
  for i in 0 ..< max(x.len, y.len):
    let p = (if i < x.len: (try: parseInt(x[i]) except ValueError: -1) else: 0)
    let q = (if i < y.len: (try: parseInt(y[i]) except ValueError: -1) else: 0)
    if p != q: return p > q

proc loads(player, plugin: (int, int)): bool =
  ## Whether a player with interface `player` loads a plugin built for
  ## `plugin` (mmpabi.compatible, for any player).
  player[0] == plugin[0] and plugin[1] >= 0 and
    (if plugin[0] == 0: plugin[1] == player[1] else: plugin[1] <= player[1])

static:
  const fp = sdkFingerprint()
  var line = -1
  for i, (api, player, _) in ApiPlayers:
    if api == ApiVersion: line = i
    if i > 0:
      doAssert apiParts(api) > apiParts(ApiPlayers[i - 1][0]),
        "ApiPlayers: interfaces in the order they came"
      doAssert versionLater(player, ApiPlayers[i - 1][1]),
        "ApiPlayers: " & player & " already has interface " & ApiPlayers[i - 1][0] &
        ": a release offers one interface (replace the line of one that never went out)"
  if line != ApiPlayers.high:
    raise newException(AssertionDefect, "ApiPlayers (src/pluginload.nim) has no line for interface " &
      ApiVersion & " last: add (\"" & ApiVersion & "\", <the release it goes out in>, \"" & fp & "\")")
  if ApiPlayers[line][2] != fp:
    raise newException(AssertionDefect, "sdk/ changed since interface " & ApiVersion &
      " was recorded (fingerprint " & ApiPlayers[line][2] & ", now " & fp & "): if plugins built " &
      "before the change no longer work with the player, bump the interface (sdk/mmpabi.nim's " &
      "ApiMinor, mmp_plugin.h's MMP_API_MINOR) and add its line to ApiPlayers (src/pluginload.nim); " &
      "if they still do, put " & fp & " in interface " & ApiVersion & "'s line")

proc playersIn(lines: openArray[(string, string, string)], api: string):
    tuple[first, before: string, later: bool] =
  ## playersFor's, from `lines` (ApiPlayers' kind).
  let want = apiParts(api)
  if want[0] < 0: return
  for (a, p, _) in lines:
    if result.first.len == 0:
      if loads(apiParts(a), want): result.first = p
    elif not loads(apiParts(a), want):
      result.before = p
      break
  if result.first.len == 0 and want > apiParts(lines[^1][0]): result.later = true

proc playersFor*(api: string): tuple[first, before: string, later: bool] =
  ## The player releases a plugin built for interface `api` loads in: from
  ## `first` on, up to (not including) `before` ("": up to this one at
  ## least); `later` (first ""): only players after this one, its interface
  ## newer than this player's; first and later both unset: none.
  playersIn(ApiPlayers, api)

proc thisPlayer*(): string = PlayerVersion

proc userPluginDir*(): string =
  ## The user's plugins folder: where View > Plugins... installs them
  ## (pluginmgr), one folder each (<id>/), and stages what waits for a restart.
  getDataDir() / "majestic-media-player" / "plugins"

proc pluginDirs*(): seq[string] =
  ## Where plugins are looked for, first found first: MMP_PLUGINS (test kits);
  ## beside the player (plugins/<id>/: a source tree's, the plugins being
  ## worked on), make install's (<prefix>/share/... beside <prefix>/bin: a
  ## source install's); the user's plugins folder (View > Plugins... installs
  ## there). No release comes with plugins: they're installed from the index.
  var dirs: seq[string]
  for d in getEnv("MMP_PLUGINS").split(PathSep):
    if d.len > 0: dirs.add d
  let app = getAppDir()
  dirs.add app / "plugins"
  when not defined(windows):
    if app.extractFilename == "bin":
      dirs.add app.parentDir / "share" / "majestic-media-player" / "plugins"
  dirs.add userPluginDir()
  for d in dirs:  # ~/.local/bin's share is the user's folder, say: once
    let d = d.normalizedPath
    if d notin result: result.add d

proc isStaged*(name: string): bool =
  ## A folder the plugins folder holds for a while, not a plugin: an update
  ## waiting for the next start (<id>.new), one being unpacked (<id>.tmp).
  name.endsWith(".new") or name.endsWith(".tmp")

type
  Manifest* = object
    ## A plugin as its folder's manifest.json says (plugins/<id>/), found
    ## where the player looks (discoverPlugins).
    id*, name*, description*, adds*, version*: string
    api*: string               ## the interface it needs, "major.minor"
    onByDefault*: bool
    order*: int                ## where it's listed (lower first), and asked first (Next, links)
    library*: string           ## its library for this system, the full path
    dir*: string               ## its folder

  Found* = object
    ## A plugin folder found where the player looks: its manifest, and
    ## whether the player can use it (`why` not).
    m*: Manifest
    ok*: bool
    why*: string

const OsKey = when defined(windows): "windows" else: "linux"

proc readManifest(dir: string): tuple[ok: bool, m: Manifest, why: string] =
  let path = dir / "manifest.json"
  if not fileExists(path): return
  let j = try: parseFile(path) except CatchableError as e: return (false, Manifest(), e.msg)
  var m = Manifest(id: j{"id"}.getStr, name: j{"name"}.getStr, description: j{"description"}.getStr,
    adds: j{"adds"}.getStr, version: j{"version"}.getStr, api: j{"api"}.getStr,
    onByDefault: j{"onByDefault"}.getBool(true), order: j{"order"}.getInt(100))
  m.dir = dir
  if m.id.len == 0 or m.name.len == 0: return (false, m, "no id or name in " & path)
  let lib = j{"library", OsKey}.getStr
  if lib.len == 0: return (false, m, "no library for " & OsKey)
  m.library = dir / lib
  if not fileExists(m.library): return (false, m, "not built (" & m.library & ")")
  if not apiCompatible(m.api):
    return (false, m, "built for interface " & m.api & ", this player's is " & ApiVersion)
  (true, m, "")

proc findAllPlugins*(): seq[Found] =
  ## Every plugin folder where the player looks: for an id, the first it can
  ## use (pluginDirs' order); one it can't (no library for this system,
  ## another interface) only when no folder has one it can, `why` saying so.
  var usable, unusable: seq[Found]
  for d in pluginDirs():
    if not dirExists(d): continue
    var subs: seq[string]
    for kind, sub in walkDir(d):
      if kind in {pcDir, pcLinkToDir} and not sub.extractFilename.isStaged: subs.add sub
    subs.sort()  # the same order every time
    for sub in subs:
      let (ok, m, why) = readManifest(sub)
      if m.id.len == 0 and why.len == 0: continue  # not a plugin folder
      if ok:
        if not usable.anyIt(it.m.id == m.id): usable.add Found(m: m, ok: true)
      elif m.id.len > 0 and not unusable.anyIt(it.m.id == m.id):
        unusable.add Found(m: m, why: why)
      elif m.id.len == 0:
        stderr.writeLine "plugins: ", sub, ": ", why
  result = usable
  for f in unusable:
    if not usable.anyIt(it.m.id == f.m.id): result.add f
  result.sort(proc (a, b: Found): int = cmp((a.m.order, a.m.name), (b.m.order, b.m.name)))

proc discoverPlugins*(): seq[Manifest] =
  ## Every plugin the player can use, the first found for an id (pluginDirs'
  ## order), in `order` then name. One it can't use (no library for this
  ## system, another interface) is left out, said so on stderr.
  for f in findAllPlugins():
    if f.ok: result.add f.m
    else: stderr.writeLine "plugins: ", f.m.dir, ": ", f.why

proc loadPlugin*(path: string, host: Host): tuple[plugin: Plugin, error: string] =
  ## The library at path made a Plugin, host its Host; error says why not.
  let (lib, why) = openLibrary(path)
  if lib == nil: return (Plugin(), "can't be loaded" & (if why.len > 0: " (" & why & ")" else: "") & ": " & path)
  let init = cast[MmpInit](lib.symbol(InitSymbol))
  if init == nil: return (Plugin(), "isn't a plugin (no " & InitSymbol & "): " & path)
  let l = Loaded(lib: lib, host: host)
  GC_ref(l)  # for good: its MmpHost points at it
  l.table = MmpHost(size: uint32(sizeof(MmpHost)), apiMajor: ApiMajor, apiMinor: ApiMinor,
    ctx: cast[pointer](l), call: hostCall)
  l.plugin = init(l.table.addr)
  if l.plugin == nil:
    return (Plugin(), "refused this player (built for another interface): " & path)
  if l.plugin.size < uint32(sizeof(MmpPlugin)) or not compatible(l.plugin.apiMajor, l.plugin.apiMinor):
    return (Plugin(), "built for interface " & $l.plugin.apiMajor & "." & $l.plugin.apiMinor &
      ", this player's is " & $ApiMajor & "." & $ApiMinor & ": " & path)
  loaded.add l
  let d = l.pluginCall("describe")
  l.id = d{"id"}.getStr
  var p = Plugin(id: l.id)
  let hooks = d{"hooks"}.to(seq[string])
  # Each hook the plugin has, through its call; those it hasn't stay nil.
  for h in hooks:
    case h
    of "runMenu": p.runMenu = proc (m: PluginMenu) = l.addMenu(m, l.pluginCall("runMenu"))
    of "videoMenu": p.videoMenu = proc (m: PluginMenu) = l.addMenu(m, l.pluginCall("videoMenu"))
    of "playlistMenu": p.playlistMenu = proc (m: PluginMenu, paths: seq[string]) =
      l.addMenu(m, l.pluginCall("playlistMenu", %*{"paths": paths}))
    of "next": p.next = proc (reason: NextReason, path: string): bool =
      l.pluginCall("next", %*{"reason": $reason, "path": path}).getBool
    of "takeLinks": p.takeLinks = proc (links: seq[string]): seq[string] =
      let r = l.pluginCall("takeLinks", %*{"links": links})
      if r.kind == JArray: r.to(seq[string]) else: links
    of "owns": p.owns = proc (path: string): bool = l.pluginCall("owns", %*{"path": path}).getBool
    of "deleteOwned": p.deleteOwned = proc (path: string) =
      discard l.pluginCall("deleteOwned", %*{"path": path})
    of "deleteNote": p.deleteNote = proc (owned, total: int): string =
      l.pluginCall("deleteNote", %*{"owned": owned, "total": total}).getStr
    of "locate": p.locate = proc (path: string): bool = l.pluginCall("locate", %*{"path": path}).getBool
    of "playbackChanged": p.playbackChanged = proc () = discard l.pluginCall("playbackChanged")
    of "settingsChanged": p.settingsChanged = proc () = discard l.pluginCall("settingsChanged")
    of "scriptStep": p.scriptStep = proc (cmd: string, args: seq[string]): bool =
      l.pluginCall("scriptStep", %*{"cmd": cmd, "args": args}).getBool
    of "tick": p.tick = proc () = discard l.pluginCall("tick")
    of "turnedOn": p.turnedOn = proc () = discard l.pluginCall("turnedOn")
    of "turnedOff": p.turnedOff = proc () = discard l.pluginCall("turnedOff")
    else: discard
  # Its decoder: the procs as the library has them, the facts as it says.
  let dj = d{"decoder"}
  if l.plugin.decoder != nil and dj != nil and dj.kind == JObject:
    let c = l.plugin.decoder
    p.decoder = Decoder(name: dj{"name"}.getStr, kind: dj{"kind"}.getStr,
      exts: dj{"exts"}.to(seq[string]), scanExts: dj{"scanExts"}.to(seq[string]),
      usualExts: dj{"usualExts"}.to(seq[string]), available: dj{"available"}.getBool,
      probe: c.probe, open: c.open, render: c.render, seek: c.seek, close: c.close, stamp: c.stamp)
  let oj = d{"options"}
  if oj != nil and oj.kind == JObject:
    p.options = PluginOptions(title: oj{"title"}.getStr, under: oj{"under"}.getStr,
      after: oj{"after"}.getStr, items: proc (): seq[OptionItem] =
        let r = l.pluginCall("optionItems")
        if r.kind == JArray: r.to(seq[OptionItem]) else: @[])
  for c in d{"commands"}:
    let id = c{"id"}.getStr
    p.commands.add PluginCommand(id: id, label: c{"label"}.getStr, hint: c{"hint"}.getStr,
      run: l.commandRun(id))
  (p, "")
