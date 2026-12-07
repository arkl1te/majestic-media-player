## Game audio: the hundreds of formats games keep their sound in (CRI ADX
## and HCA, Nintendo BRSTM/BCSTM/BFSTM and DSP, FMOD FSB, Wwise .wem, Sony
## ATRAC3/ATRAC9 and VAG, Xbox XMA and XWB...), decoded by vgmstream
## (libvgmstream, the decoder foobar2000's foo_input_vgmstream is built on),
## built from vendor/vgmstream by tools/vgmstream.sh and linked in.
##
## mpv opens `mmpvgm://N` (`prepare`), a float WAV stream decoded as it's
## read: as long as vgmstream plays the file, its loop played over as many
## times as Options > Game Audio says, then faded out (`setLoops`), as
## foobar2000's component plays it. A seek is vgmstream's own, to the
## sample.
##
## A file holding several songs (subsongs: an FSB, AWB or XWB bank...)
## becomes a playlist entry per song, "<file>#<n>" (`withSubsongs`), as
## foobar2000 lists them; `vgmFile` is the file on disk behind one.
##
## It's a plugin, turned off in View > Plugins... (gameAudioOn, vgmexts):
## then `isVgmPath` is false for every path, and all of the above with it.
##
## mpv calls in from its own threads, opening a stream on one and closing
## it on another: a stream uses only the C heap and vgmstream. The library's
## probers call `probe` from theirs.

import std/[locks, os, strutils, tables, times]
import mpv, vgmexts

const
  Protocol = "mmpvgm"
  Slots = 16                    ## the open file, the next one, standbys...
  LinkFile = currentSourcePath.parentDir / ".." / "vendor" / "vgmstream-build" / "link.txt"
  IncludeDir = currentSourcePath.parentDir / ".." / "vendor" / "vgmstream" / "src"
  Linked* = fileExists(LinkFile) and not defined(noVgmstream)
    ## vgmstream built (tools/vgmstream.sh) and linked in
  HeaderMax = 68                ## a WAVE_FORMAT_EXTENSIBLE header's bytes
  SilenceBytes = 4096           ## past vgmstream's end, until the stream's
  MaxEmpty = 64                 ## empty renders in a row taken as its end

type
  GameLoops* = object
    ## How a song with loop points plays: its loop `count` times, then a
    ## `fade` seconds long fade out, `delay` seconds after the last loop;
    ## `ignore`: straight through, as if it had none.
    count*, fade*, delay*: float
    ignore*: bool

  VgmInfo* = object
    ok*: bool                   ## vgmstream plays it
    rate*, channels*: int
    subsong*, subsongs*: int    ## the one opened (from 1) and how many; 0: none
    samples*: int64             ## the file's own length, in samples
    played*: int64              ## the samples played, loops and fade included
    loops*: bool                ## it has loop points
    loopStart*, loopEnd*: int64
    bitrate*: int               ## bits a second, 0 unknown
    codec*, layout*, meta*, name*: string  ## vgmstream's names; name: the song's own

  Slot = object
    id: int
    path: array[4096, char]
    subsong: int

var
  loopsLock: Lock
  loops = GameLoops(count: 2, fade: 10, delay: 0)
  slotLock: Lock
  slots: array[Slots, Slot]
  nextId = 1

initLock loopsLock
initLock slotLock

proc setLoops*(l: GameLoops) =
  ## How songs that loop play, from the next one opened (their length too).
  withLock loopsLock: loops = l

proc currentLoops(): GameLoops =
  {.cast(gcsafe).}:
    withLock loopsLock: result = loops

proc extOf(path: string): string = path.splitFile.ext.toLowerAscii.strip(chars = {'.'})

proc isVgmPath*(path: string): bool =
  ## A file vgmstream may play, going by its extension (not a link); none
  ## while the Game Audio plugin is off (gameAudioOn), so nothing here is
  ## used then: such files go to FFmpeg, a subsong's entry is no entry.
  gameAudioOn() and not path.contains("://") and path.extOf in VgmExtensions

proc splitEntry*(s: string): tuple[file: string, subsong: int] =
  ## "<file>#<n>" apart, the file one vgmstream may play; ("", 0) for
  ## anything else, the file itself included.
  let h = s.rfind('#')
  if h <= 0 or h == s.high or not s[h + 1 .. ^1].allCharsInSet(Digits) or
     not s[0 ..< h].isVgmPath:
    return ("", 0)
  try: (s[0 ..< h], s[h + 1 .. ^1].parseInt)
  except ValueError: ("", 0)

proc isSubsongEntry*(s: string): bool = s.splitEntry.file.len > 0

proc subsongEntry*(file: string, n: int): string = file & "#" & $n

proc vgmFile*(s: string): string =
  ## The file on disk behind a subsong's entry; anything else as it is.
  let (f, _) = s.splitEntry
  if f.len > 0: f else: s

proc cstr(a: openArray[char]): string =
  for c in a:
    if c == '\0': break
    result.add c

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

proc available*(): bool = Linked

proc probe*(path: string, subsong = 0): VgmInfo {.gcsafe.} =
  ## What vgmstream says of the file's song (from 1; 0 the first), as it
  ## would play now; ok false when it can't play it.
  when Linked:
    if path.len == 0: return
    let l = openSong(path.cstring, subsong)
    if l == nil: return
    let f = l.format
    result = VgmInfo(ok: true, rate: f.sample_rate, channels: f.channels,
      subsong: max(1, f.subsong_index.int), subsongs: f.subsong_count,
      samples: f.stream_samples, played: f.play_samples, loops: f.loop_flag,
      loopStart: f.loop_start, loopEnd: f.loop_end, bitrate: f.stream_bitrate,
      codec: cstr(f.codec_name), layout: cstr(f.layout_name), meta: cstr(f.meta_name),
      name: cstr(f.stream_name))
    if result.subsongs == 0: result.subsong = 0
    libvgmstream_free(l)
  else: discard

proc duration*(i: VgmInfo): float =
  ## Seconds it plays for, loops and fade included; 0 unknown.
  if i.ok and i.rate > 0: i.played.float / i.rate.float else: 0.0

proc probeEntry*(entry: string): VgmInfo {.gcsafe.} =
  ## probe of a file or a subsong's entry.
  let (f, n) = entry.splitEntry
  if f.len > 0: probe(f, n) else: probe(entry)

# --- the app's thread: cached facts ------------------------------------------

var
  cache: Table[string, tuple[stamp: float, loops: GameLoops, info: VgmInfo]]

proc stampOf(file: string): float =
  try: getLastModificationTime(file).toUnixFloat
  except OSError: -1

proc info*(entry: string): VgmInfo =
  ## probeEntry, kept until the file or the loop settings change (the app's
  ## thread only).
  let stamp = entry.vgmFile.stampOf
  let l = currentLoops()
  if stamp < 0: return
  let c = cache.getOrDefault(entry, (-1.0, GameLoops(), VgmInfo()))
  if c.stamp == stamp and c.loops == l: return c.info
  result = probeEntry(entry)
  if cache.len > 4096: cache.clear()
  cache[entry] = (stamp, l, result)

proc subsongTitle*(entry: string): string =
  ## A subsong entry's name: the song's own, else "<file name> #<n>"; ""
  ## for anything but an entry.
  let (f, n) = entry.splitEntry
  if f.len == 0: return ""
  let i = entry.info
  if i.name.len > 0: i.name else: f.splitFile.name & " #" & $n

proc withSubsongs*(files: seq[string]): seq[string] =
  ## Files as given, but one vgmstream plays with several songs in it
  ## becomes an entry per song.
  for f in files:
    if not f.isVgmPath or f.isSubsongEntry or not fileExists(f):
      result.add f
      continue
    let i = f.info
    if i.ok and i.subsongs > 1:
      for n in 1 .. i.subsongs: result.add subsongEntry(f, n)
    else: result.add f

proc entryExists*(entry: string): bool =
  ## A subsong's entry whose file is there, with that many songs in it.
  let (f, n) = entry.splitEntry
  f.len > 0 and fileExists(f) and n >= 1 and n <= max(1, f.info.subsongs)

proc prepare*(entry: string): string =
  ## The stream mpv can open for a file or subsong entry; "" when vgmstream
  ## can't play it (mpv then opens the file itself).
  when Linked:
    let (f, n) = entry.splitEntry
    let file = if f.len > 0: f else: entry
    if file.len >= Slot.path.len or not entry.info.ok: return ""
    withLock slotLock:
      # Asked again (the next file queued, looked at every so often): the
      # same stream, its slot kept.
      for sl in slots:
        if sl.id > 0 and sl.subsong == n and cstr(sl.path) == file:
          return Protocol & "://" & $sl.id
      let id = nextId
      inc nextId
      let s = slots[id mod Slots].addr
      s[] = Slot(id: id, subsong: n)
      copyMem(s.path[0].addr, file.cstring, file.len)
      result = Protocol & "://" & $id
  else: ""

# --- the stream ----------------------------------------------------------------

when Linked:
  type
    VgmStream = object
      l: ptr Vgm
      header: array[HeaderMax, byte]
      headerLen: int64
      frameBytes: int64
      total: int64              ## bytes, header included
      pos: int64                ## where mpv reads next
      next: int64               ## the byte after the last one rendered
      buf: ptr UncheckedArray[byte]  ## the render's (vgmstream's own buffer)
      bufStart, bufLen: int64
      ended: bool               ## vgmstream played its last: silence to the end

  var silence: array[SilenceBytes, byte]

  proc put32(h: var array[HeaderMax, byte], at: int, v: uint32) =
    for i in 0 .. 3: h[at + i] = byte((v shr (8 * i)) and 0xff)

  proc put16(h: var array[HeaderMax, byte], at: int, v: uint16) =
    for i in 0 .. 1: h[at + i] = byte((v shr (8 * i)) and 0xff)

  proc writeHeader(s: ptr VgmStream, rate, channels: int, layout: uint32, dataBytes: uint32) =
    ## A float WAV's header; past stereo (or with a channel layout),
    ## WAVE_FORMAT_EXTENSIBLE, saying which speaker each channel is for.
    let ext = channels > 2 or layout != 0
    # None given: the usual speakers for that many channels, as foobar2000
    # takes them (4: two stereo pairs, front and back, as games layer them;
    # FFmpeg's own guess, front, center and back center, would fold the
    # second pair into the middle).
    let layout =
      if layout != 0: layout
      else:
        case channels
        of 3: 0x7'u32        # FL FR FC
        of 4: 0x33'u32       # FL FR BL BR
        of 5: 0x37'u32       # FL FR FC BL BR
        of 6: 0x3F'u32       # 5.1
        of 8: 0x63F'u32      # 7.1
        else: 0'u32
    let fmtLen = if ext: 40 else: 16
    s.headerLen = 12 + 8 + fmtLen + 8
    for i, c in "RIFF": s.header[i] = byte(c)
    s.header.put32(4, uint32(s.headerLen - 8) + dataBytes)
    for i, c in "WAVEfmt ": s.header[8 + i] = byte(c)
    s.header.put32(16, fmtLen.uint32)
    s.header.put16(20, if ext: 0xFFFE'u16 else: 3)   # extensible / IEEE float
    s.header.put16(22, channels.uint16)
    s.header.put32(24, rate.uint32)
    s.header.put32(28, uint32(rate * channels * 4))
    s.header.put16(32, uint16(channels * 4))
    s.header.put16(34, 32)
    var at = 36
    if ext:
      s.header.put16(36, 22)                          # extension size
      s.header.put16(38, 32)                          # valid bits
      s.header.put32(40, layout)                      # channel mask (0: unknown)
      # KSDATAFORMAT_SUBTYPE_IEEE_FLOAT
      const Guid = [0x03'u8, 0, 0, 0, 0, 0, 0x10, 0, 0x80, 0, 0, 0xaa, 0, 0x38, 0x9b, 0x71]
      for i, b in Guid: s.header[44 + i] = b
      at = 60
    for i, c in "data": s.header[at + i] = byte(c)
    s.header.put32(at + 4, dataBytes)

  proc reposition(s: ptr VgmStream, at: int64) =
    ## vgmstream to the frame holding byte `at`.
    let frame = (at - s.headerLen) div s.frameBytes
    # vgmstream (API 1.1.0) stays at its end after a seek: started over first.
    if s.ended or s.l.decoder.done: libvgmstream_reset(s.l)
    libvgmstream_seek(s.l, frame)
    s.ended = false
    s.next = s.headerLen + frame * s.frameBytes
    s.bufLen = 0

  proc render(s: ptr VgmStream) =
    ## The next stretch into buf: vgmstream's, else silence.
    var empty = 0
    while not s.ended:
      if libvgmstream_render(s.l) < 0:
        s.ended = true
        break
      let d = s.l.decoder
      if d.buf_bytes > 0:
        s.buf = cast[ptr UncheckedArray[byte]](d.buf)
        s.bufStart = s.next
        s.bufLen = d.buf_bytes.int64
        s.next += s.bufLen
        return
      inc empty
      if d.done or empty >= MaxEmpty: s.ended = true
    # Short of what it said it would play: silence up to the stream's end.
    s.buf = cast[ptr UncheckedArray[byte]](silence[0].addr)
    s.bufStart = s.next
    s.bufLen = SilenceBytes div s.frameBytes * s.frameBytes
    s.next += s.bufLen

  proc readCb(cookie: pointer, buf: ptr UncheckedArray[byte], nbytes: uint64): int64 {.cdecl.} =
    let s = cast[ptr VgmStream](cookie)
    var done = 0'i64
    let want = nbytes.int64
    while done < want and s.pos < s.total:
      if s.pos < s.headerLen:
        let k = min(want - done, s.headerLen - s.pos)
        copyMem(buf[done].addr, s.header[s.pos].addr, k)
        s.pos += k
        done += k
        continue
      if s.pos >= s.bufStart and s.pos < s.bufStart + s.bufLen:
        let k = min(min(want - done, s.bufStart + s.bufLen - s.pos), s.total - s.pos)
        copyMem(buf[done].addr, s.buf[s.pos - s.bufStart].addr, k)
        s.pos += k
        done += k
        continue
      # Not just ahead (a seek, or back): vgmstream's own seek.
      if s.pos < s.next or s.pos >= s.next + 65536: s.reposition(s.pos)
      s.render()
    done

  proc seekCb(cookie: pointer, offset: int64): int64 {.cdecl.} =
    let s = cast[ptr VgmStream](cookie)
    if offset < 0 or offset > s.total: return MpvErrorGeneric
    s.pos = offset
    offset

  proc sizeCb(cookie: pointer): int64 {.cdecl.} =
    cast[ptr VgmStream](cookie).total

  proc closeCb(cookie: pointer) {.cdecl.} =
    let s = cast[ptr VgmStream](cookie)
    libvgmstream_free(s.l)
    streamFree(s)

  proc streamOf(l: ptr Vgm): ptr VgmStream =
    ## A WAV stream of what vgmstream plays; nil when it plays nothing.
    let f = l.format
    let frameBytes = int64(f.channels) * 4
    # WAV sizes are 32-bit: a longer song ends there (~3 hours of stereo at 48 kHz).
    let dataBytes = min(max(0'i64, f.play_samples) * frameBytes,
                        (high(uint32).int64 - HeaderMax) div frameBytes * frameBytes)
    if dataBytes <= 0: return nil
    result = streamCreate(VgmStream)
    if result == nil: return
    result.l = l
    result.frameBytes = frameBytes
    result.writeHeader(f.sample_rate, f.channels, f.channel_layout, dataBytes.uint32)
    result.total = result.headerLen + dataBytes
    result.next = result.headerLen
    result.bufStart = 0

  proc openCb(userData: pointer, uri: cstring, info: ptr MpvStreamCbInfo): cint {.cdecl.} =
    # The id after "mmpvgm://", parsed without allocating.
    const Skip = Protocol.len + 3
    var id = 0
    var i = Skip
    while uri[i] in {'0' .. '9'}:
      id = id * 10 + (ord(uri[i]) - ord('0'))
      inc i
    var path: array[4096, char]
    var subsong = 0
    var found = false
    {.cast(gcsafe).}:
      withLock slotLock:
        let sl = slots[id mod Slots].addr
        if sl.id == id:
          path = sl.path
          subsong = sl.subsong
          found = true
    if not found: return MpvErrorLoadingFailed
    let l = openSong(cast[cstring](path[0].addr), subsong)
    if l == nil: return MpvErrorLoadingFailed
    let s = streamOf(l)
    if s == nil:
      libvgmstream_free(l)
      return MpvErrorLoadingFailed
    info.cookie = s
    info.readFn = readCb
    info.seekFn = seekCb
    info.sizeFn = sizeCb
    info.closeFn = closeCb
    info.cancelFn = nil
    0

# The waveform and the ReplayGain analysis read a song as it plays: the
# same WAV stream, read here from its start (on a thread of their own).

proc renderOpen*(entry: string): pointer =
  ## The file or subsong entry as mpv would play it, to read with
  ## `renderRead`; nil when vgmstream can't play it.
  when Linked:
    let (f, n) = entry.splitEntry
    let file = if f.len > 0: f else: entry
    let l = openSong(file.cstring, n)
    if l == nil: return nil
    result = streamOf(l)
    if result == nil: libvgmstream_free(l)
  else: nil

proc renderRead*(r: pointer, dst: pointer, n: int): int =
  ## Up to n of the stream's next bytes into dst (a float WAV); 0 at its end.
  when Linked: readCb(r, cast[ptr UncheckedArray[byte]](dst), n.uint64).int
  else: 0

proc renderClose*(r: pointer) =
  when Linked:
    if r != nil: closeCb(r)

proc register*(h: MpvHandle) =
  ## Lets the player open prepared vgmstream streams.
  when Linked: discard mpv_stream_cb_add_ro(h, Protocol, nil, openCb)

when isMainModule:
  # `nim c -r src/vgm.nim`: the extensions vgmstream's list has that
  # vgmexts.nim doesn't sort, and the other way around (after a new pin).
  # `nim c -r src/vgm.nim FILE...`: what vgmstream says of each file.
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
    for k in 1 .. paramCount():
      for e in @[paramStr(k)].withSubsongs:
        let i = e.probeEntry
        echo e, ": ", i, " ", formatFloat(i.duration, ffDecimal, 3), " s"
  else: echo "vgmstream isn't built (tools/vgmstream.sh)"
