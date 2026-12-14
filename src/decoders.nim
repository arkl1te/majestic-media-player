## Decoders: plugins playing formats the player can't (Game Audio's
## vgmstream), each registered with its extensions (hostapi's Decoder) as
## the plugins load, before the Library's probers and mpv's streams start;
## read from any thread from then on. A decoder turned off with its plugin
## (setOn) is as if it weren't there: its files go to FFmpeg, and folders
## gather none of them.
##
## A file holding several songs (an FSB, AWB or XWB bank...) becomes an
## entry per song, "<file>#<n>" (withSongs); entryFile is the file on disk
## behind one. What a decoder says of a song is kept on the app's thread
## (info) until the file or the decoder's settings change.
##
## The stream mpv opens, and the one the waveform, ReplayGain and loop
## clips read, are decodestream's.

import std/[atomics, os, strutils, tables, times]
import hostapi
from crashlog import pluginEnter, pluginLeave
export DecodedInfo, DecodedFormat, Decoder

const MaxDecoders* = 8

type
  Hot* = object
    ## A decoder's procs for the streams, apart from its strings: read from
    ## threads that aren't Nim's (mpv's) without touching Nim's memory.
    open*: proc (file: cstring, song: int32, fmt: ptr DecodedFormat): pointer {.cdecl, gcsafe.}
    render*: proc (h: pointer, buf: ptr pointer): int64 {.cdecl, gcsafe.}
    seek*: proc (h: pointer, frame: int64, ended: bool) {.cdecl, gcsafe.}
    close*: proc (h: pointer) {.cdecl, gcsafe.}
    id*: cstring              ## its plugin's (registry's, never changed): for crashlog

var
  registry: seq[tuple[id: string, d: Decoder]]
  hot: array[MaxDecoders, Hot]
  byExt: Table[string, int]     ## an extension's decoder (the first registered)
  scanned: Table[string, int]   ## an extension gathered with a folder's files: its decoder
  off: array[MaxDecoders, Atomic[bool]]  ## turned off with its plugin; on until set

proc register*(id: string, d: Decoder) =
  ## A plugin's decoder (loadPlugins), before the Library and mpv start.
  if registry.len >= MaxDecoders or d.probe == nil: return
  let i = registry.len
  registry.add (id, d)
  hot[i] = Hot(open: d.open, render: d.render, seek: d.seek, close: d.close,
    id: registry[i].id.cstring)
  for e in d.exts:
    if e notin byExt: byExt[e] = i
  for e in d.scanExts:
    if e notin scanned: scanned[e] = i

proc indexOf(id: string): int =
  for i, r in registry:
    if r.id == id: return i
  -1

proc setOn*(id: string, on: bool) =
  ## Its plugin turned on or off (View > Plugins..., and as the player starts).
  let i = indexOf(id)
  if i >= 0: off[i].store(not on, moRelaxed)

proc on(i: int): bool {.gcsafe.} = not off[i].load(moRelaxed)

proc isOn*(id: string): bool =
  let i = indexOf(id)
  i >= 0 and i.on

proc available*(id: string): bool =
  ## Its decoder is built in (Game Audio: vgmstream linked).
  let i = indexOf(id)
  i >= 0 and registry[i].d.available

proc hotOf*(i: int): ptr Hot {.gcsafe.} =
  {.cast(gcsafe).}: hot[i].addr

proc extOf(path: string): string = path.splitFile.ext.toLowerAscii.strip(chars = {'.'})

proc decoderOf*(path: string): int {.gcsafe.} =
  ## The decoder (turned on) that plays the file, going by its extension (a
  ## file, not a link); -1 for none.
  if path.contains("://"): return -1
  {.cast(gcsafe).}:
    let i = byExt.getOrDefault(path.extOf, -1)
    if i >= 0 and i.on: i else: -1

proc decodes*(path: string): bool {.gcsafe.} = path.decoderOf >= 0

proc anyDecoderOf*(path: string): int {.gcsafe.} =
  ## decoderOf, turned off or not: a file playing as it opened goes on being
  ## read (its waveform, loop clips) after its plugin is turned off.
  if path.contains("://"): return -1
  {.cast(gcsafe).}: byExt.getOrDefault(path.extOf, -1)

proc knownExt*(ext: string): bool =
  ## Some decoder's, turned on or off (files whose tags are kept in a .m2c).
  ext in byExt

proc kindOf*(ext: string): string =
  ## Its decoder's kind of files ("Game audio"), turned on or off; "" for none.
  let i = byExt.getOrDefault(ext, -1)
  if i >= 0: registry[i].d.kind else: ""

proc scans*(ext: string): bool {.gcsafe.} =
  ## Gathered with a folder's files, through a decoder turned on.
  {.cast(gcsafe).}:
    let i = scanned.getOrDefault(ext, -1)
    i >= 0 and i.on

proc scanExtensions*(): seq[string] =
  ## Those a folder's files are gathered with, of the decoders turned on.
  for i, r in registry:
    if i.on: result.add r.d.scanExts

proc filters*(): seq[(string, seq[string])] =
  ## Open File's filters of the decoders turned on: their kind, their extensions.
  for i, r in registry:
    if i.on: result.add (r.d.kind, r.d.exts)

proc types*(id: string): tuple[all, usual: seq[string]] =
  ## A plugin's types for Options > Formats (assoc): those gathered, and those
  ## offered without Show all types.
  let i = indexOf(id)
  if i >= 0: (registry[i].d.scanExts, registry[i].d.usualExts) else: (@[], @[])

proc nameOf*(i: int): string = registry[i].d.name

proc idOf*(i: int): string = registry[i].id

# --- songs -------------------------------------------------------------------------

proc splitEntry*(s: string): tuple[file: string, song: int] {.gcsafe.} =
  ## "<file>#<n>" apart, the file one a decoder plays; ("", 0) for anything
  ## else, the file itself included.
  let h = s.rfind('#')
  if h <= 0 or h == s.high or not s[h + 1 .. ^1].allCharsInSet(Digits) or
     not s[0 ..< h].decodes:
    return ("", 0)
  try: (s[0 ..< h], s[h + 1 .. ^1].parseInt)
  except ValueError: ("", 0)

proc isSongEntry*(s: string): bool = s.splitEntry.file.len > 0

proc songEntry*(file: string, n: int): string = file & "#" & $n

proc entryFile*(s: string): string {.gcsafe.} =
  ## The file on disk behind a song's entry; anything else as it is.
  let (f, _) = s.splitEntry
  if f.len > 0: f else: s

proc probe*(entry: string): DecodedInfo {.gcsafe.} =
  ## What its decoder says of a file or a song's entry, as it would play now
  ## (any thread); ok false when there's none, or it can't play it.
  let (f, n) = entry.splitEntry
  let file = if f.len > 0: f else: entry
  let i = file.decoderOf
  if i < 0 or file.len == 0: return
  var c = CDecodedInfo(size: uint32(sizeof(CDecodedInfo)))
  {.cast(gcsafe).}:
    let was = pluginEnter(registry[i].id.cstring, file.cstring)  # a crash: its plugin's
    let ok = registry[i].d.probe(file.cstring, int32(n), c.addr)
    pluginLeave(was)
    if ok: result = c.toInfo

proc duration*(i: DecodedInfo): float =
  ## Seconds it plays for, loops and fade included; 0 unknown.
  if i.ok and i.rate > 0: i.played.float / i.rate.float else: 0.0

# --- the app's thread: what's known of songs ---------------------------------------

var
  cache: Table[string, tuple[stamp: float, settings: int, info: DecodedInfo]]

proc stampOf(file: string): float =
  try: getLastModificationTime(file).toUnixFloat
  except OSError: -1

proc settingsOf(entry: string): int =
  let i = entry.entryFile.decoderOf
  if i >= 0 and registry[i].d.stamp != nil: int(registry[i].d.stamp()) else: 0

proc info*(entry: string): DecodedInfo =
  ## probe, kept until the file or its decoder's settings change (the app's
  ## thread only).
  let stamp = entry.entryFile.stampOf
  let settings = entry.settingsOf
  if stamp < 0: return
  let c = cache.getOrDefault(entry, (-1.0, 0, DecodedInfo()))
  if c.stamp == stamp and c.settings == settings: return c.info
  result = probe(entry)
  if cache.len > 4096: cache.clear()
  cache[entry] = (stamp, settings, result)

proc songTitle*(entry: string): string =
  ## A song's entry's name: the song's own, else "<file name> #<n>"; "" for
  ## anything but an entry.
  let (f, n) = entry.splitEntry
  if f.len == 0: return ""
  let i = entry.info
  if i.name.len > 0: i.name else: f.splitFile.name & " #" & $n

proc withSongs*(files: seq[string]): seq[string] =
  ## Files as given, but one a decoder plays with several songs in it
  ## becomes an entry per song.
  for f in files:
    if not f.decodes or f.isSongEntry or not fileExists(f):
      result.add f
      continue
    let i = f.info
    if i.ok and i.songs > 1:
      for n in 1 .. i.songs: result.add songEntry(f, n)
    else: result.add f

proc songExists*(entry: string): bool =
  ## A song's entry whose file is there, with that many songs in it.
  let (f, n) = entry.splitEntry
  f.len > 0 and fileExists(f) and n >= 1 and n <= max(1, f.info.songs)
