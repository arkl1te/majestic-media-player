## A decoder's song as a float WAV stream (decoders): what mpv opens,
## `mmpplug://<plugin>/<n>` (`prepare`), decoded as it's read, a seek the
## decoder's own, to the frame; and the same stream read from its start by
## the waveform, ReplayGain and loop clips (`renderOpen`).
##
## mpv calls in from its own threads, opening a stream on one and closing it
## on another: a stream uses only the C heap and its decoder (Hot), never
## Nim's own memory.

import std/[locks, strutils]
import mpv, decoders
from crashlog import pluginEnter, pluginLeave

const
  Protocol = "mmpplug"
  Slots = 16                    ## the open file, the next one, standbys...
  HeaderMax = 68                ## a WAVE_FORMAT_EXTENSIBLE header's bytes
  SilenceBytes = 4096           ## past the decoder's end, until the stream's
  MaxEmpty = 64                 ## empty renders in a row taken as its end

type
  Slot = object
    id: int
    decoder: int
    path: array[4096, char]
    song: int

  DecodedStream = object
    dec: ptr Hot
    h: pointer                  ## the decoder's
    header: array[HeaderMax, byte]
    headerLen: int64
    frameBytes: int64
    total: int64                ## bytes, header included
    pos: int64                  ## where mpv reads next
    next: int64                 ## the byte after the last one rendered
    buf: ptr UncheckedArray[byte]  ## the render's (the decoder's own buffer)
    bufStart, bufLen: int64
    ended: bool                 ## the decoder played its last: silence to the end

var
  slotLock: Lock
  slots: array[Slots, Slot]
  nextId = 1
  silence: array[SilenceBytes, byte]

initLock slotLock

proc cstr(a: openArray[char]): string =
  for c in a:
    if c == '\0': break
    result.add c

proc isDecodedStream*(source: string): bool =
  ## mpv's source is a decoder's stream (prepare).
  source.startsWith(Protocol & "://")

proc prepare*(entry: string): string =
  ## The stream mpv can open for a file or song's entry; "" when no decoder
  ## plays it (mpv then opens the file itself).
  let (f, n) = entry.splitEntry
  let file = if f.len > 0: f else: entry
  let i = file.decoderOf
  if i < 0 or file.len >= Slot.path.len or not entry.info.ok: return ""
  withLock slotLock:
    # Asked again (the next file queued, looked at every so often): the
    # same stream, its slot kept.
    for sl in slots:
      if sl.id > 0 and sl.decoder == i and sl.song == n and cstr(sl.path) == file:
        return Protocol & "://" & idOf(i) & "/" & $sl.id
    let id = nextId
    inc nextId
    let s = slots[id mod Slots].addr
    s[] = Slot(id: id, decoder: i, song: n)
    copyMem(s.path[0].addr, file.cstring, file.len)
    result = Protocol & "://" & idOf(i) & "/" & $id

# --- the stream --------------------------------------------------------------------

proc put32(h: var array[HeaderMax, byte], at: int, v: uint32) =
  for i in 0 .. 3: h[at + i] = byte((v shr (8 * i)) and 0xff)

proc put16(h: var array[HeaderMax, byte], at: int, v: uint16) =
  for i in 0 .. 1: h[at + i] = byte((v shr (8 * i)) and 0xff)

proc writeHeader(s: ptr DecodedStream, rate, channels: int, layout: uint32, dataBytes: uint32) =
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

proc reposition(s: ptr DecodedStream, at: int64) =
  ## The decoder to the frame holding byte `at`.
  let frame = (at - s.headerLen) div s.frameBytes
  s.dec.seek(s.h, frame, s.ended)
  s.ended = false
  s.next = s.headerLen + frame * s.frameBytes
  s.bufLen = 0

proc render(s: ptr DecodedStream) =
  ## The next stretch into buf: the decoder's, else silence.
  var empty = 0
  while not s.ended:
    var p: pointer
    let n = s.dec.render(s.h, p.addr)
    if n < 0:
      s.ended = true
      break
    if n > 0:
      s.buf = cast[ptr UncheckedArray[byte]](p)
      s.bufStart = s.next
      s.bufLen = n.int64
      s.next += s.bufLen
      return
    inc empty
    if empty >= MaxEmpty: s.ended = true
  # Short of what it said it would play: silence up to the stream's end.
  s.buf = cast[ptr UncheckedArray[byte]](silence[0].addr)
  s.bufStart = s.next
  s.bufLen = SilenceBytes div s.frameBytes * s.frameBytes
  s.next += s.bufLen

proc readCb(cookie: pointer, buf: ptr UncheckedArray[byte], nbytes: uint64): int64 {.cdecl.} =
  let s = cast[ptr DecodedStream](cookie)
  let was = pluginEnter(s.dec.id, "reading a stream")  # a crash: its plugin's
  defer: pluginLeave(was)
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
    # Not just ahead (a seek, or back): the decoder's own seek.
    if s.pos < s.next or s.pos >= s.next + 65536: s.reposition(s.pos)
    s.render()
  done

proc seekCb(cookie: pointer, offset: int64): int64 {.cdecl.} =
  let s = cast[ptr DecodedStream](cookie)
  if offset < 0 or offset > s.total: return MpvErrorGeneric
  s.pos = offset
  offset

proc sizeCb(cookie: pointer): int64 {.cdecl.} =
  cast[ptr DecodedStream](cookie).total

proc closeCb(cookie: pointer) {.cdecl.} =
  let s = cast[ptr DecodedStream](cookie)
  let was = pluginEnter(s.dec.id, "closing a stream")
  s.dec.close(s.h)
  pluginLeave(was)
  streamFree(s)

proc streamOf(i: int, file: cstring, song: int): ptr DecodedStream =
  ## A WAV stream of what the decoder plays; nil when it plays nothing.
  let dec = hotOf(i)
  var f = DecodedFormat(size: uint32(sizeof(DecodedFormat)))
  let was = pluginEnter(dec.id, file)  # a crash: its plugin's, opening file
  let h = dec.open(file, int32(song), f.addr)
  pluginLeave(was)
  if h == nil: return nil
  let frameBytes = int64(f.channels) * 4
  # WAV sizes are 32-bit: a longer song ends there (~3 hours of stereo at 48 kHz).
  let dataBytes = min(max(0'i64, f.frames) * frameBytes,
                      (high(uint32).int64 - HeaderMax) div frameBytes * frameBytes)
  if dataBytes <= 0:
    dec.close(h)
    return nil
  result = streamCreate(DecodedStream)
  if result == nil:
    dec.close(h)
    return
  result.dec = dec
  result.h = h
  result.frameBytes = frameBytes
  result.writeHeader(f.rate, f.channels, f.layout, dataBytes.uint32)
  result.total = result.headerLen + dataBytes
  result.next = result.headerLen
  result.bufStart = 0

proc openCb(userData: pointer, uri: cstring, info: ptr MpvStreamCbInfo): cint {.cdecl.} =
  # The slot's id, after the last '/' of "mmpplug://<plugin>/<n>", parsed
  # without allocating.
  var i = Protocol.len + 3
  var last = -1
  while uri[i] != '\0':
    if uri[i] == '/': last = i
    inc i
  if last < 0: return MpvErrorLoadingFailed
  var id = 0
  i = last + 1
  while uri[i] in {'0' .. '9'}:
    id = id * 10 + (ord(uri[i]) - ord('0'))
    inc i
  var path: array[4096, char]
  var song, decoder = 0
  var found = false
  {.cast(gcsafe).}:
    withLock slotLock:
      let sl = slots[id mod Slots].addr
      if sl.id == id:
        path = sl.path
        song = sl.song
        decoder = sl.decoder
        found = true
  if not found: return MpvErrorLoadingFailed
  let s = streamOf(decoder, cast[cstring](path[0].addr), song)
  if s == nil: return MpvErrorLoadingFailed
  info.cookie = s
  info.readFn = readCb
  info.seekFn = seekCb
  info.sizeFn = sizeCb
  info.closeFn = closeCb
  info.cancelFn = nil
  0

proc register*(h: MpvHandle) =
  ## Lets the player open prepared decoder streams.
  discard mpv_stream_cb_add_ro(h, Protocol, nil, openCb)

# --- read from its start -------------------------------------------------------------
# The waveform, the ReplayGain analysis and loop clips read a song as it
# plays: the same WAV stream, read here from its start (on a thread of
# their own).

proc renderOpen*(entry: string): pointer =
  ## The file or song's entry as mpv would play it, to read with
  ## `renderRead`; nil when no decoder plays it.
  let (f, n) = entry.splitEntry
  let file = if f.len > 0: f else: entry
  let i = file.anyDecoderOf
  if i < 0: return nil
  streamOf(i, file.cstring, n)

proc renderRead*(r: pointer, dst: pointer, n: int): int =
  ## Up to n of the stream's next bytes into dst (a float WAV); 0 at its end.
  readCb(r, cast[ptr UncheckedArray[byte]](dst), n.uint64).int

proc renderClose*(r: pointer) =
  if r != nil: closeCb(r)
