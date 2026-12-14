## File associations: makes the player the default application for media
## types, through the XDG mimeapps.list on Linux and the registry on Windows.

import std/[os, algorithm]
import config
import appimage

type
  AssocItem* = object
    ext*: string
    mimes*: seq[string]       ## empty: the MIME database doesn't know the type
    video*: bool
    extra*: bool              ## listed only with Show all types (not Select all's)
    own*: bool                ## Linux: its MIME type is the player's own, made for a
                              ## type the database lacks (registered while associated)
    keptBy*: string           ## a type of this plugin, turned off: listed only while it
                              ## opens here, to be unticked (as a Custom library keeps its types)
    checked*: bool            ## wanted state, applied by applyAssociations
    current*: bool            ## state in the system when loaded

  PluginTypes* = object
    ## The file types a plugin adds to Options > Formats while it's turned on
    ## (decoders.types, handed over by plugins.followPlugins).
    all*: seq[string]         ## every one it opens: listed with Show all types
    usual*: seq[string]       ## the common ones of those, listed without it too on
                              ## Windows (on Linux the MIME database knows almost none
                              ## of a plugin's types, some only as another format's)
    video*: bool              ## video types, else audio

var plugged: seq[tuple[name: string, types: PluginTypes, on: bool]]
  ## Every plugin's types and whether it's on (setPluginTypes; the app's thread).

proc setPluginTypes*(plugins: seq[tuple[name: string, types: PluginTypes, on: bool]]) =
  ## The plugins' types, each plugin's name and whether it's on: as the
  ## player starts and as one is turned on or off.
  plugged = plugins

proc assocExtensions*(all: bool, builtIn = false): seq[tuple[ext: string, video, extra: bool, keptBy: string]] =
  ## The types Options > Formats lists: video and audio files and the common
  ## tracker modules (on Windows, the common types of the plugins turned on
  ## too); with `all`, every type the player opens (the plugins' included).
  ## Then a plugin's turned off, with keptBy: listed only while associated.
  ## `builtIn` (Built-in only): the player's own types alone, no plugin's.
  var lists = @[(@VideoExtensions, true, false), (@AudioExtensions, false, false),
                (@AssocTrackerExtensions, false, false)]
  when defined(windows):
    for p in plugged:
      if p.on and not builtIn: lists.add (p.types.usual, p.types.video, false)
  if all:
    lists.add (@TrackerExtensions, false, true)
    lists.add (@MidiExtensions, false, true)
    for p in plugged:
      if p.on and not builtIn: lists.add (p.types.all, p.types.video, true)
  var seen: seq[string]
  for (exts, video, extra) in lists:
    for ext in exts:
      if ext notin seen:
        seen.add ext
        result.add (ext, video, extra, "")
  if builtIn: return
  for p in plugged:
    if p.on: continue
    for ext in p.types.usual & p.types.all:
      if ext notin seen:
        seen.add ext
        result.add (ext, p.types.video, true, p.name)

proc setChecked*(items: var seq[AssocItem], i: int, on: bool) =
  ## Checks or unchecks item i together with every item sharing a MIME type.
  var mimes = items[i].mimes
  var changed = true
  while changed:  # follow chains like ogv -> video/ogg -> ogg -> audio/ogg -> opus
    changed = false
    for it in items:
      var shares = false
      for m in it.mimes:
        if m in mimes: shares = true
      if shares:
        for m in it.mimes:
          if m notin mimes:
            mimes.add m
            changed = true
  for it in items.mitems:
    if it.mimes.len == 0: continue
    for m in it.mimes:
      if m in mimes:
        it.checked = on
        break
  items[i].checked = on and items[i].mimes.len > 0

proc pending*(items: seq[AssocItem]): bool =
  for it in items:
    if it.checked != it.current: return true

when defined(windows):
  include assoc_win32
else:
  include assoc_xdg
