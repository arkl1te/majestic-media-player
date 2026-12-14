## Game audio: the hundreds of formats games keep their sound in (CRI ADX
## and HCA, Nintendo BRSTM/BCSTM/BFSTM and DSP, FMOD FSB, Wwise .wem, Sony
## ATRAC3/ATRAC9 and VAG, Xbox XMA and XWB...), decoded by vgmstream
## (libvgmstream, the decoder foobar2000's foo_input_vgmstream is built on),
## built from vendor/vgmstream by tools/vgmstream.sh and linked in.
##
## The Game Audio plugin's decoder (hostapi's Decoder): a song opened plays
## as long as vgmstream plays it, its loop played over as many times as
## Options > Game Audio says, then faded out (`setLoops`), as foobar2000's
## component plays it, as float frames; a seek is vgmstream's own, to the
## frame. The player makes the WAV stream mpv reads of it (decodestream),
## and lists a file holding several songs (an FSB, AWB or XWB bank...) as an
## entry per song, "<file>#<n>" (decoders).
##
## The procs are called from any thread: mpv's, opening a song on one and
## closing it on another, use only the C heap and vgmstream; the Library's
## probers call `probe` from theirs.

import std/[locks, os, strutils, hashes]
import hostapi
import vgmexts
when isMainModule: import std/sequtils

const
  LinkFile = currentSourcePath.parentDir / ".." / ".." / ".." / "vendor" / "vgmstream-build" / "link.txt"
  IncludeDir = currentSourcePath.parentDir / ".." / ".." / ".." / "vendor" / "vgmstream" / "src"
  Linked* = fileExists(LinkFile) and not defined(noVgmstream)
    ## vgmstream built (tools/vgmstream.sh) and linked in

type
  GameLoops* = object
    ## How a song with loop points plays: its loop `count` times, then a
    ## `fade` seconds long fade out, `delay` seconds after the last loop;
    ## `ignore`: straight through, as if it had none.
    count*, fade*, delay*: float
    ignore*: bool

var
  loopsLock: Lock
  loops = GameLoops(count: 2, fade: 10, delay: 0)

initLock loopsLock

proc setLoops*(l: GameLoops) =
  ## How songs that loop play, from the next one opened (their length too).
  withLock loopsLock: loops = l

proc currentLoops(): GameLoops =
  {.cast(gcsafe).}:
    withLock loopsLock: result = loops

proc loopsStamp(): int64 {.cdecl, gcsafe.} =
  ## The loop settings' version: what's known of a song holds while it's the same.
  let l = currentLoops()
  int64(hash((l.count, l.fade, l.delay, l.ignore)))

when Linked:
  {.passC: "-I" & quoteShell(IncludeDir).}
  {.passL: staticRead(LinkFile).strip.}
  const H = "libvgmstream.h"

  type
    Sfmt {.importc: "libvgmstream_sfmt_t", header: H, size: sizeof(cint).} = enum
      sfPcm16 = 1, sfPcm24 = 2, sfPcm32 = 3, sfFloat = 4
    VgmFormat {.importc: "libvgmstream_format_t", header: H.} = object
      channels, sample_rate: cint
      sample_format: Sfmt
      sample_size: cint
      channel_layout: uint32
      subsong_index, subsong_count, input_channels: cint
      stream_samples, loop_start, loop_end: int64
      loop_flag, play_forever: bool
      play_samples: int64
      stream_bitrate: cint
      codec_name, layout_name, meta_name: array[128, char]
      stream_name: array[256, char]
    VgmDecoder {.importc: "libvgmstream_decoder_t", header: H.} = object
      buf: pointer
      buf_samples, buf_bytes: cint
      done: bool
    Vgm {.importc: "libvgmstream_t", header: H.} = object
      format: ptr VgmFormat
      decoder: ptr VgmDecoder
    VgmConfig {.importc: "libvgmstream_config_t", header: H.} = object
      ignore_loop, ignore_fade: bool
      loop_count, fade_time, fade_delay: cdouble
      force_sfmt: Sfmt
    LibSf {.importc: "libstreamfile_t", header: H, incompleteStruct.} = object

  proc libstreamfile_open_from_stdio(name: cstring): ptr LibSf {.importc, header: H.}
  proc libstreamfile_close(sf: ptr LibSf) {.importc, header: H.}
  proc libvgmstream_create(sf: ptr LibSf, subsong: cint, cfg: ptr VgmConfig): ptr Vgm {.importc, header: H.}
  proc libvgmstream_free(l: ptr Vgm) {.importc, header: H.}
  proc libvgmstream_render(l: ptr Vgm): cint {.importc, header: H.}
  proc libvgmstream_seek(l: ptr Vgm, sample: int64) {.importc, header: H.}
  proc libvgmstream_reset(l: ptr Vgm) {.importc, header: H.}
  # Pointers: the header's const char* wouldn't take Nim's own types.
  proc libvgmstream_set_log(level: cint, cb: pointer) {.importc, header: H.}
  proc libvgmstream_get_extensions(size: ptr cint): pointer {.importc, header: H.}

  proc logLine(level: cint, s: cstring) {.cdecl.} =
    {.cast(gcsafe).}:
      try: stderr.write "[vgmstream] " & $s
      except IOError: discard

  # Its notes go to stdout otherwise; to stderr with MMP_DEBUG.
  if existsEnv("MMP_DEBUG"): libvgmstream_set_log(30, cast[pointer](logLine))
  else: libvgmstream_set_log(100, nil)

  proc openSong(path: cstring, subsong: int): ptr Vgm =
    ## The file's song (from 1; 0 the first) as it plays, float samples.
    let l = currentLoops()
    var cfg: VgmConfig
    cfg.ignore_loop = l.ignore
    cfg.loop_count = max(l.count, 1)
    cfg.fade_time = max(l.fade, 0)
    cfg.fade_delay = max(l.delay, 0)
    cfg.force_sfmt = sfFloat
    let sf = libstreamfile_open_from_stdio(path)
    if sf == nil: return nil
    result = libvgmstream_create(sf, subsong.cint, cfg.addr)
    libstreamfile_close(sf)
    if result != nil and (result.format.channels <= 0 or result.format.sample_rate <= 0):
      libvgmstream_free(result)
      result = nil

# --- the decoder's procs (decodestream), any thread, no memory of Nim's --------------

proc probe*(file: cstring, song: int32, info: ptr CDecodedInfo): bool {.cdecl, gcsafe.} =
  ## What vgmstream says of the file's song (from 1; 0 the first), as it
  ## would play now; false when it can't play it.
  when Linked:
    if file == nil or file[0] == '\0': return false
    let l = openSong(file, song.int)
    if l == nil: return false
    let f = l.format
    info.ok = true
    (info.rate, info.channels) = (f.sample_rate.int32, f.channels.int32)
    (info.song, info.songs) = (max(1'i32, f.subsong_index.int32), f.subsong_count.int32)
    if info.songs == 0: info.song = 0
    (info.samples, info.played) = (f.stream_samples, f.play_samples)
    (info.loops, info.loopStart, info.loopEnd) = (f.loop_flag, f.loop_start, f.loop_end)
    info.bitrate = f.stream_bitrate.int32
    (info.codec, info.layout, info.format, info.name) =
      (f.codec_name, f.layout_name, f.meta_name, f.stream_name)
    libvgmstream_free(l)
    true
  else: false

proc open(file: cstring, song: int32, fmt: ptr DecodedFormat): pointer {.cdecl, gcsafe.} =
  when Linked:
    let l = openSong(file, song.int)
    if l == nil: return nil
    let f = l.format
    (fmt.rate, fmt.channels, fmt.layout, fmt.frames) =
      (f.sample_rate.int32, f.channels.int32, f.channel_layout, f.play_samples)
    l
  else: nil

proc render(h: pointer, buf: ptr pointer): int64 {.cdecl, gcsafe.} =
  ## The next frames vgmstream renders: their bytes; 0 none this time; -1
  ## its end (a render failing, or nothing more to come).
  when Linked:
    let l = cast[ptr Vgm](h)
    if libvgmstream_render(l) < 0: return -1
    let d = l.decoder
    if d.buf_bytes > 0:
      buf[] = d.buf
      return d.buf_bytes.int64
    if d.done: -1 else: 0
  else: -1

proc seek(h: pointer, frame: int64, ended: bool) {.cdecl, gcsafe.} =
  when Linked:
    let l = cast[ptr Vgm](h)
    # vgmstream (API 1.1.0) stays at its end after a seek: started over first.
    if ended or l.decoder.done: libvgmstream_reset(l)
    libvgmstream_seek(l, frame)

proc close(h: pointer) {.cdecl, gcsafe.} =
  when Linked:
    if h != nil: libvgmstream_free(cast[ptr Vgm](h))

proc gameDecoder*(): Decoder =
  ## Game Audio's decoder, its extensions those gathered with a folder's
  ## files but the names other files use too (VgmNoScanExtensions).
  var scan: seq[string]
  for e in VgmExtensions:
    if e notin VgmNoScanExtensions: scan.add e
  Decoder(name: "vgmstream", kind: "Game audio", exts: @VgmExtensions, scanExts: scan,
    usualExts: @UsualExtensions, available: Linked,
    probe: probe, open: open, render: render, seek: seek, close: close, stamp: loopsStamp)

when isMainModule:
  # `nim c -r src/plugins/gameaudio/vgm.nim`: the extensions vgmstream's
  # list has that vgmexts.nim doesn't sort, and the other way around (after
  # a new pin). With FILE...: what vgmstream says of each file (of each of
  # its songs).
  when Linked:
    if paramCount() == 0:
      var n: cint
      let exts = cast[ptr UncheckedArray[cstring]](libvgmstream_get_extensions(n.addr))
      var listed: seq[string]
      for i in 0 ..< n.int:
        let e = $exts[i]
        listed.add e
        if e notin VgmExtensions and e notin VgmVideoExtensions and e notin VgmOthersExtensions:
          echo "not in vgmexts.nim: ", e
      for e in VgmExtensions:
        if e notin listed: echo "no longer vgmstream's: ", e
    proc probeOf(f: string, n: int): DecodedInfo =
      var c = CDecodedInfo(size: uint32(sizeof(CDecodedInfo)))
      if probe(f.cstring, n.int32, c.addr): result = c.toInfo
    for k in 1 .. paramCount():
      let f = paramStr(k)
      let first = probeOf(f, 0)
      for n in (if first.songs > 1: toSeq(1 .. first.songs) else: @[0]):
        let i = if n == 0: first else: probeOf(f, n)
        let d = if i.ok and i.rate > 0: i.played.float / i.rate.float else: 0.0
        echo (if n == 0: f else: f & "#" & $n), ": ", i, " ", formatFloat(d, ffDecimal, 3), " s"
  else: echo "vgmstream isn't built (tools/vgmstream.sh)"
