## A plugin library (mmp_plugin.h) loaded: the player's hostapi Host made
## an MmpHost for it, its MmpPlugin made a hostapi Plugin for the player, so
## the rest of the player can't tell it from one built in. Loaded once, never
## unloaded (a thread of its own, or mpv's, may be inside it).
##
## Everything here runs on the main thread but the decoder's procs, which
## go straight from the library to the decoder registry, untouched.

import std/[json, tables, strutils, os, algorithm, monotimes, times]
when not defined(windows): import std/dynlib, appimage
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

proc pluginDirs*(): seq[string] =
  ## Where plugins are looked for, first found first: MMP_PLUGINS (test kits);
  ## the installation's own: beside the player (plugins/<id>/), make install's
  ## (<prefix>/share/... beside <prefix>/bin), the AppImage's (its APPDIR's
  ## share/...: where its program runs from depends on its loader); the
  ## user's data folder.
  var dirs: seq[string]
  for d in getEnv("MMP_PLUGINS").split(PathSep):
    if d.len > 0: dirs.add d
  let app = getAppDir()
  dirs.add app / "plugins"
  when not defined(windows):
    const Shared = "share" / "majestic-media-player" / "plugins"
    if app.extractFilename == "bin": dirs.add app.parentDir / Shared
    if appImageFile.len > 0: dirs.add getEnv("APPDIR") / Shared
  dirs.add getDataDir() / "majestic-media-player" / "plugins"
  for d in dirs:  # ~/.local/bin's share is the data folder, say: once
    let d = d.normalizedPath
    if d notin result: result.add d

type
  Manifest* = object
    ## A plugin as its folder's manifest.json says (plugins/<id>/), found
    ## where the player looks (discoverPlugins).
    id*, name*, description*, adds*, version*: string
    api*: string               ## the interface it needs, "major.minor"
    onByDefault*: bool
    order*: int                ## where it's listed (lower first), and asked first (Next, links)
    library*: string           ## its library for this system, the full path

const OsKey = when defined(windows): "windows" else: "linux"

proc readManifest(dir: string): tuple[ok: bool, m: Manifest, why: string] =
  let path = dir / "manifest.json"
  if not fileExists(path): return
  let j = try: parseFile(path) except CatchableError as e: return (false, Manifest(), e.msg)
  var m = Manifest(id: j{"id"}.getStr, name: j{"name"}.getStr, description: j{"description"}.getStr,
    adds: j{"adds"}.getStr, version: j{"version"}.getStr, api: j{"api"}.getStr,
    onByDefault: j{"onByDefault"}.getBool(true), order: j{"order"}.getInt(100))
  if m.id.len == 0 or m.name.len == 0: return (false, m, "no id or name in " & path)
  let lib = j{"library", OsKey}.getStr
  if lib.len == 0: return (false, m, "no library for " & OsKey)
  m.library = dir / lib
  if not fileExists(m.library): return (false, m, "not built (" & m.library & ")")
  let v = m.api.split('.')
  let (major, minor) = try: (parseInt(v[0]).uint32, parseInt(v[1]).uint32)
                       except CatchableError: return (false, m, "no interface version")
  if not compatible(major, minor):
    return (false, m, "built for interface " & m.api & ", this player's is " & $ApiMajor & "." & $ApiMinor)
  (true, m, "")

proc discoverPlugins*(): seq[Manifest] =
  ## Every plugin whose manifest the player finds where it looks, the first
  ## found for an id (pluginDirs' order), in `order` then name. One it can't
  ## use (no library for this system, another interface) is left out, said
  ## so on stderr.
  var seen: seq[string]
  for d in pluginDirs():
    if not dirExists(d): continue
    for kind, sub in walkDir(d):
      if kind notin {pcDir, pcLinkToDir}: continue
      let (ok, m, why) = readManifest(sub)
      if m.id.len > 0 and m.id in seen: continue
      if not ok:
        if why.len > 0: stderr.writeLine "plugins: ", sub, ": ", why
        continue
      seen.add m.id
      result.add m
  result.sort(proc (a, b: Manifest): int = cmp((a.order, a.name), (b.order, b.name)))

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
