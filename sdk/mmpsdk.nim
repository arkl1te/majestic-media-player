## (sdk/) A plugin library's side of the interface (mmp_plugin.h): the
## player's MmpHost made a hostapi Host, the plugin's hostapi Plugin made an
## MmpPlugin. Plugin code stays as it is in the player (hostapi alone); its
## library's main module ends with
##
##     exportPlugin(newMyPlugin)  # proc (host: Host): Plugin
##
## Build it with `--app:lib --noMain -d:useMalloc -d:noSignalHandler`, and
## the visibility flags of the SDK's build template (only mmp_plugin_init
## exported).
##
## Everything here runs on the player's main thread (`call` both ways);
## exceptions stop at the boundary, written to stderr.

import std/[json, tables, strutils, sequtils, os]
import hostapi, mmpabi
export hostapi

type
  Sdk = object
    host: ptr MmpHost
    plugin: Plugin
    table: MmpPlugin
    decoder: MmpDecoderProcs
    answer: string                         ## the last call's, kept till the next
    actions: Table[int, proc ()]           ## menu items' actions, by id
    nextAction: int
    timers: Table[int, proc ()]            ## by the player's timer id
    jobs: Table[int, tuple[job: ReplayGainJob, started, done: proc ()]]

var sdk: Sdk

# --- the player, as a Host ----------------------------------------------------------

proc hostCall(verb: string, args: JsonNode = nil): JsonNode =
  ## One of the player's verbs; null for none, or one it doesn't know.
  let a = if args == nil: "{}" else: $args
  let r = sdk.host.call(sdk.host.ctx, verb.cstring, a.cstring)
  if r == nil: return newJNull()
  try: parseJson($r)
  except CatchableError: newJNull()

proc orNil(j: JsonNode): JsonNode = (if j == nil or j.kind == JNull: nil else: j)

proc newHostOverC(): Host =
  Host(
    osd: proc (text: string, secs: float) = discard hostCall("osd", %*{"text": text, "secs": secs}),
    osdErrorSecs: hostCall("osdErrorSecs").getFloat(8.0),
    log: proc (text: string) = discard hostCall("log", %*{"text": text}),
    openExternally: proc (target: string) = discard hostCall("openExternally", %*{"target": target}),
    player: proc (): PlayerState = hostCall("player").to(PlayerState),
    place: proc (): PlayingPlace = hostCall("place").to(PlayingPlace),
    playlistLocked: proc (): bool = hostCall("playlistLocked").getBool,
    editLocked: proc (): bool = hostCall("editLocked").getBool,
    entries: proc (tab: int): seq[string] = hostCall("entries", %*{"tab": tab}).to(seq[string]),
    playlistCount: proc (): int = hostCall("playlistCount").getInt,
    addToDefault: proc (path, undoLabel: string, play: bool) =
      discard hostCall("addToDefault", %*{"path": path, "undoLabel": undoLabel, "play": play}),
    clearDefault: proc (undoLabel: string) = discard hostCall("clearDefault", %*{"undoLabel": undoLabel}),
    fileMoved: proc (was, path: string) = discard hostCall("fileMoved", %*{"was": was, "path": path}),
    savePlaylists: proc () = discard hostCall("savePlaylists"),
    tagsChanged: proc (path: string) = discard hostCall("tagsChanged", %*{"path": path}),
    askDelete: proc (paths: seq[string]) = discard hostCall("askDelete", %*{"paths": paths}),
    readTags: proc (path: string): TagFile = hostCall("readTags", %*{"path": path}).to(TagFile),
    writeTags: proc (path: string, tags: Table[string, seq[string]], cleared: seq[string]): string =
      hostCall("writeTags", %*{"path": path, "tags": tags, "cleared": cleared}).getStr,
    tagsPath: proc (path: string): string = hostCall("tagsPath", %*{"path": path}).getStr,
    moduleTags: proc (path: string): tuple[artist, date: string] =
      let j = hostCall("moduleTags", %*{"path": path})
      (j{"artist"}.getStr, j{"date"}.getStr),
    libraryListing: proc (folder: string): string = hostCall("libraryListing", %*{"folder": folder}).getStr,
    addLibrary: proc (name: string, paths: seq[string], flat: bool): string =
      hostCall("addLibrary", %*{"name": name, "paths": paths, "flat": flat}).getStr,
    removeLibrary: proc (name: string) = discard hostCall("removeLibrary", %*{"name": name}),
    walkAgain: proc (path: string) = discard hostCall("walkAgain", %*{"path": path}),
    replayGainMissing: proc (path: string): bool = hostCall("replayGainMissing", %*{"path": path}).getBool,
    analyzeReplayGain: proc (path: string, started, done: proc ()): ReplayGainJob =
      result = ReplayGainJob()
      let id = hostCall("analyzeReplayGain", %*{"path": path}).getInt
      sdk.jobs[id] = (result, started, done),
    cancelReplayGain: proc (job: ReplayGainJob) =
      for id, x in sdk.jobs:
        if x.job == job:
          discard hostCall("cancelReplayGain", %*{"job": id})
          sdk.jobs.del id
          job.done = true
          return,
    setting: proc (key: string): JsonNode = hostCall("setting", %*{"key": key}).orNil,
    setSetting: proc (key: string, value: JsonNode) =
      discard hostCall("setSetting", %*{"key": key, "value": (if value == nil: newJNull() else: value)}),
    legacySetting: proc (key: string): JsonNode = hostCall("legacySetting", %*{"key": key}).orNil,
    timer: proc (after: float, cb: proc ()): int =
      result = hostCall("timer", %*{"after": after}).getInt
      sdk.timers[result] = cb,
    cancelTimer: proc (id: int) =
      sdk.timers.del id
      discard hostCall("cancelTimer", %*{"id": id}),
    isOn: proc (): bool = hostCall("isOn").getBool,
    pluginsOn: proc (): seq[string] = hostCall("pluginsOn").to(seq[string]))

# --- the plugin's hooks, for the player ---------------------------------------------

proc menuJson(m: PluginMenu): JsonNode =
  ## A menu's items as the interface has them, their actions kept by id.
  result = newJArray()
  for c in m.children:
    var it = %*{"kind": (case c.kind
                         of pmItem: "item"
                         of pmCheck: "check"
                         of pmSeparator: "sep"
                         of pmSub: "sub"),
                "label": c.label, "enabled": c.enabled, "checked": c.checked}
    if c.action != nil:
      inc sdk.nextAction
      sdk.actions[sdk.nextAction] = c.action
      it["action"] = %sdk.nextAction
    if c.kind == pmSub: it["children"] = c.menuJson
    result.add it
  # Menus are made again and again (every frame, some): the oldest actions go.
  if sdk.actions.len > 4096:
    for id in toSeq(sdk.actions.keys):
      if id < sdk.nextAction - 2048: sdk.actions.del id

proc built(fill: proc (m: PluginMenu)): JsonNode =
  let m = newPluginMenu()
  fill(m)
  m.menuJson

proc optionJson(it: OptionItem): JsonNode =
  ## A row of its Options page (its nil values null).
  proc orNull(j: JsonNode): JsonNode = (if j == nil: newJNull() else: j)
  %*{"kind": $it.kind, "label": it.label, "key": it.key, "value": it.value.orNull,
    "default": it.default.orNull, "step": it.step, "lo": it.lo, "hi": it.hi, "decimals": it.decimals}

proc hookNames(p: Plugin): seq[string] =
  ## The hooks it has (nil ones the player leaves alone).
  template has(name: string, field: untyped) =
    if p.field != nil: result.add name
  has("runMenu", runMenu); has("videoMenu", videoMenu); has("playlistMenu", playlistMenu)
  has("next", next); has("takeLinks", takeLinks); has("owns", owns)
  has("deleteOwned", deleteOwned); has("deleteNote", deleteNote); has("locate", locate)
  has("playbackChanged", playbackChanged); has("settingsChanged", settingsChanged)
  has("scriptStep", scriptStep); has("tick", tick); has("turnedOn", turnedOn)
  has("turnedOff", turnedOff)

proc describe(p: Plugin): JsonNode =
  result = %*{"id": p.id, "hooks": p.hookNames, "decoder": nil, "options": nil, "commands": []}
  if p.decoder.probe != nil:
    let d = p.decoder
    result["decoder"] = %*{"name": d.name, "kind": d.kind, "exts": d.exts, "scanExts": d.scanExts,
      "usualExts": d.usualExts, "available": d.available}
  if p.options.items != nil:
    result["options"] = %*{"title": p.options.title, "under": p.options.under, "after": p.options.after}
  for c in p.commands:
    result["commands"].add %*{"id": c.id, "label": c.label, "hint": c.hint}

proc dispatch(hook: string, a: JsonNode): JsonNode =
  let p = sdk.plugin
  result = newJNull()
  case hook
  of "describe": result = p.describe
  of "runMenu": result = built(proc (m: PluginMenu) = p.runMenu(m))
  of "videoMenu": result = built(proc (m: PluginMenu) = p.videoMenu(m))
  of "playlistMenu":
    let paths = a{"paths"}.to(seq[string])
    result = built(proc (m: PluginMenu) = p.playlistMenu(m, paths))
  of "menuAction":
    let act = sdk.actions.getOrDefault(a{"id"}.getInt)
    if act != nil: act()
  of "optionItems":
    result = newJArray()
    for it in p.options.items(): result.add it.optionJson
  of "runCommand":
    for c in p.commands:
      if c.id == a{"id"}.getStr and c.run != nil: c.run()
  of "next": result = %p.next(parseEnum[NextReason](a{"reason"}.getStr), a{"path"}.getStr)
  of "takeLinks": result = %p.takeLinks(a{"links"}.to(seq[string]))
  of "owns": result = %p.owns(a{"path"}.getStr)
  of "deleteOwned": p.deleteOwned(a{"path"}.getStr)
  of "deleteNote": result = %p.deleteNote(a{"owned"}.getInt, a{"total"}.getInt)
  of "locate": result = %p.locate(a{"path"}.getStr)
  of "playbackChanged": p.playbackChanged()
  of "settingsChanged": p.settingsChanged()
  of "scriptStep": result = %p.scriptStep(a{"cmd"}.getStr, a{"args"}.to(seq[string]))
  of "tick": p.tick()
  of "turnedOn": p.turnedOn()
  of "turnedOff":
    sdk.timers.clear()  # the player took them away
    p.turnedOff()
  of "timer":
    let id = a{"id"}.getInt
    let cb = sdk.timers.getOrDefault(id)
    sdk.timers.del id
    if cb != nil: cb()
  of "replayGainStarted", "replayGainDone":
    let id = a{"job"}.getInt
    if id in sdk.jobs:
      let x = sdk.jobs[id]
      if hook == "replayGainStarted":
        x.job.started = true
        if x.started != nil: x.started()
      else:
        x.job.done = true
        sdk.jobs.del id
        if x.done != nil: x.done()
  else: discard

proc pluginCall(hook, args: cstring): cstring {.cdecl, gcsafe.} =
  {.cast(gcsafe).}:
    try:
      let a = if args == nil or args[0] == '\0': newJObject() else: parseJson($args)
      sdk.answer = $dispatch($hook, a)
    except Exception as e:
      # To the Run Log (stderr too): the player goes on, without the answer.
      try: stderr.writeLine "[plugin ", sdk.plugin.id, "] ", $hook, ": ", e.msg
      except IOError: discard
      try: discard hostCall("log", %*{"text": $hook & " failed: " & e.msg})
      except Exception: discard
      sdk.answer = "null"
    sdk.answer.cstring

proc initPlugin*(host: ptr MmpHost, make: proc (h: Host): Plugin): ptr MmpPlugin =
  ## mmp_plugin_init's work (exportPlugin), after NimMain: nil when the
  ## player's interface isn't the one this was built for.
  if host == nil or not compatible(host.apiMajor, host.apiMinor): return nil
  sdk.host = host
  try: sdk.plugin = make(newHostOverC())
  except Exception as e:
    try: stderr.writeLine "[plugin] couldn't start: ", e.msg
    except IOError: discard
    return nil
  sdk.table = MmpPlugin(size: uint32(sizeof(MmpPlugin)), apiMajor: ApiMajor, apiMinor: ApiMinor,
    call: pluginCall)
  let d = sdk.plugin.decoder
  if d.probe != nil:
    sdk.decoder = MmpDecoderProcs(size: uint32(sizeof(MmpDecoderProcs)), probe: d.probe,
      open: d.open, render: d.render, seek: d.seek, close: d.close, stamp: d.stamp)
    sdk.table.decoder = sdk.decoder.addr
  sdk.table.addr

proc checkManifest*(source: string) {.compileTime.} =
  ## The build stopped when the plugin's manifest.json (beside `source`, the
  ## file calling exportPlugin, or a folder up) names another interface than
  ## this SDK's: the player would install it, then fail to load it.
  let api = $ApiMajor & "." & $ApiMinor
  for d in [source.parentDir, source.parentDir.parentDir]:
    let path = d / "manifest.json"
    if not fileExists(path): continue
    let named = try: parseJson(staticRead(path)){"api"}.getStr except CatchableError: "(unreadable)"
    if named != api:
      raise newException(AssertionDefect, path & " names plugin interface " & named &
        ", this SDK's is " & api & ": set its \"api\" to \"" & api & "\"")
    return

template exportPlugin*(make: proc (h: Host): Plugin) =
  ## The library's entry point, mmp_plugin_init, making the plugin with `make`.
  ## The plugin's manifest has to name this SDK's interface (checkManifest).
  static: checkManifest(instantiationInfo(-1, true).filename)
  # NimMain's prototype written out as Nim defines it in a library (exported:
  # N_LIB_EXPORT), later in the same C file: MSVC wants the same linkage, and
  # Nim 2.2.12 writes no prototype of an importc NimMain. On Linux the version
  # script still hides it.
  {.emit: "/*VARSECTION*/ N_LIB_EXPORT N_CDECL(void, NimMain)(void);".}
  proc NimMain() {.importc, nodecl.}
  proc mmp_plugin_init(host: ptr MmpHost): ptr MmpPlugin {.exportc, dynlib, cdecl.} =
    NimMain()
    initPlugin(host, make)
