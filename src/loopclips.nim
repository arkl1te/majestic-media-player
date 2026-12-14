## Edit Loop's and Edit Bookmark's sound: a stretch around each loop mark and
## the bookmark being edited (a slot each: A, B, the bookmark; Slots),
## decoded on a thread of its own from the same sources as the seek bar's
## waveform (waveform): ffmpeg's float WAV from the stretch's start, or a MIDI
## file's or game audio's render, read from its start. Asking a slot again
## makes what it decodes stale (its ffmpeg killed, a render stopped at its
## next read).
##
## What's worked out of them on the main thread:
## - zero crossings, as Audacity finds them (Select > At Zero Crossings,
##   au3/src/menus/SelectMenus.cpp NearestZeroCrossing): a sample scores its
##   size, plus 0.4 when it has the sign of the one before (no crossing) and
##   0.1 when the sound goes down through 0 there (up is preferred), summed
##   over the channels; one scoring 0.2 or less is a crossing. Audacity takes
##   the best one within 5 ms of the time; here it's the first one after it,
##   or before it, within CrossReach.
## - the audio similitude of the two marks: how seamless the loop sounds. The
##   seam is put together as it's played, B's sound up to it and A's after,
##   jumped straight or crossfaded (similitude's `fade`), in short-time
##   spectra (Hann windows of ~20 ms, a quarter apart) in Bark bands, each
##   band's energy spread to the others as hearing masks them (Schroeder's
##   spreading function) and raised to the power 0.3 (as loudness grows).
##   How much the sound changes from just before the seam, through it, to
##   just after it (summed over the bands and the windows) is set against how
##   much the sound heard changes anyway: unbroken at B up to the seam's
##   middle window, then at A, there and averaged over 8 shifts into the
##   sound heard (B's earlier, A's later: noise changes at random). What the
##   seam changes beyond that, against the sound's loudness, is what it
##   lacks of 100%. A click, a step in loudness or tone, or a crossfade
##   swelling or cancelling the sound lowers it; sound that changes anyway
##   (noise, rustling) hides a seam as it does in play. Two silences are
##   100%, an exact repeat jumped straight too.

import std/[osproc, streams, locks, strutils, math, algorithm, sequtils]
import waveform, midistream
from decodestream import nil

const
  CrossReach* = 0.5  ## seconds a zero crossing is looked for in, either way
  SimHalf* = 0.2     ## seconds of sound either side of each mark the
                     ## similitude needs, at most (simReach, a fade up to 80 ms)
  SimShifts = 8      ## windows the sound heard is also measured shifted by
  ClipHalf* = 1.0    ## seconds decoded either side of a mark
  Slots* = 3         ## loop mark A, loop mark B, the bookmark edited

type
  Clip* = object
    key*: string           ## the source decoded (sourceKey); "" = none
    t0*, t1*: float        ## the stretch asked for, seek bar seconds
    rate*, chans*: int
    first*: float          ## the seek bar time of its first frame
    data*: seq[float32]    ## the frames, their channels interleaved
    error*: string         ## why nothing was decoded; "" when something was

  Job = object
    src: WaveSource
    key: string
    t0, t1: float
    fromStart: bool        ## decoded from the start, not sought

  Shared = object
    lock: Lock
    cond: Cond
    jobs: array[Slots, Job]
    pending: array[Slots, bool]
    gen: array[Slots, int] ## each slot's latest request
    done: array[Slots, bool]  ## its clip is in `clips`, for poll
    clips: array[Slots, Clip]
    ffmpeg: Process        ## decoding for slot `running`
    running: int

var
  sh: Shared
  worker: Thread[void]
  inited: bool

proc sourceKey*(s: WaveSource): string =
  ## Tells sources apart: a clip of another file, track or stretch is no use.
  if s.file.len == 0: return ""
  s.file & "|" & $s.stream & "|" & $s.start & "|" & s.font & "|" & $s.game

proc frames*(c: Clip): int = c.data.len div max(c.chans, 1)

proc covers*(c: Clip, key: string, t0, t1: float): bool =
  ## Whether c was asked for with t0..t1 in it (what it has of that may end
  ## sooner, at the sound's end).
  c.key.len > 0 and c.key == key and c.t0 <= t0 + 1e-9 and c.t1 >= t1 - 1e-9

proc stale(slot: int): bool =
  withLock sh.lock: result = sh.pending[slot]

proc decode(job: Job, slot: int): Clip =
  result = Clip(key: job.key, t0: job.t0, t1: job.t1)
  var (rate, chans) = (0, 0)
  var r: Reader
  var p: Process
  var skip = 0.0  # seconds read and dropped before the stretch
  if job.src.game or job.src.font.len > 0:
    var rd: pointer
    {.cast(gcsafe).}:
      rd = if job.src.game: decodestream.renderOpen(job.src.file) else: renderOpen(job.src.file, job.src.font)
    if rd == nil:
      result.error = "can't render it"
      return
    r = Reader(render: rd, game: job.src.game)
    skip = job.t0
  else:
    var args = @["-v", "fatal", "-nostdin"]
    let at = job.src.start + job.t0
    if not job.fromStart and at > 0: args.add ["-ss", formatFloat(at, ffDecimal, 6)]
    args.add ["-i", job.src.file]
    if job.fromStart and at > 0: args.add ["-ss", formatFloat(at, ffDecimal, 6)]
    args.add ["-t", formatFloat(job.t1 - job.t0, ffDecimal, 6),
              "-map", "0:a:" & $job.src.stream, "-vn", "-sn", "-dn",
              "-c:a", "pcm_f32le", "-f", "wav", "-"]
    try: p = startProcess("ffmpeg", args = args, options = {poUsePath, poDaemon})
    except OSError:
      result.error = "ffmpeg can't be run"
      return
    var stale = false
    withLock sh.lock:
      if sh.pending[slot]: stale = true
      else: sh.ffmpeg = p
    if stale:
      try: p.kill() except OSError: discard
    r = Reader(o: p.outputStream)
  result.error = r.wavHeader(rate, chans)
  if result.error.len == 0:
    (result.rate, result.chans) = (rate, chans)
    # ffmpeg's seek keeps the samples from the first one at or after it.
    result.first = if r.render == nil:
                     ceil((job.src.start + job.t0) * rate.float - 1e-6) / rate.float - job.src.start
                   else: job.t0
    var toSkip = int(round(skip * rate.float)) * chans * 4
    let want = int(ceil((job.t1 - job.t0) * rate.float)) * chans
    var buf = newSeq[float32](4096 * chans)
    while result.data.len < want:
      let n = r.readFull(buf[0].addr, buf.len * 4) div 4
      if n <= 0 or (r.render != nil and stale(slot)): break
      var from0 = 0
      if toSkip > 0:
        from0 = min(n, toSkip div 4)
        toSkip -= from0 * 4
      for i in from0 ..< n:
        if result.data.len >= want: break
        result.data.add buf[i]
    result.data.setLen result.data.len div chans * chans
    if result.data.len == 0: result.error = "no sound decoded"
  if r.render != nil:
    {.cast(gcsafe).}:
      if r.game: decodestream.renderClose(r.render) else: renderClose(r.render)
  if p != nil:
    withLock sh.lock:
      if sh.ffmpeg == p: sh.ffmpeg = nil
    try: p.kill() except OSError: discard  # at the stretch's end it may still be decoding
    discard p.waitForExit()
    p.close()

proc workLoop() {.thread.} =
  {.cast(gcsafe).}:
    while true:
      var job: Job
      var (slot, gen) = (0, 0)
      withLock sh.lock:
        while not sh.pending.anyIt(it): wait(sh.cond, sh.lock)
        slot = sh.pending.find(true)
        sh.pending[slot] = false
        (job, gen) = (sh.jobs[slot], sh.gen[slot])
        sh.running = slot
      let clip = decode(job, slot)
      withLock sh.lock:
        sh.running = -1
        if sh.gen[slot] == gen:
          sh.clips[slot] = clip
          sh.done[slot] = true

proc request*(slot: int, src: WaveSource, t0, t1: float, fromStart = false) =
  ## Has slot decode t0..t1 (seek bar seconds) of src, in place of what it
  ## decodes. fromStart: decoded from the start of the file rather than
  ## sought, for sound ffmpeg doesn't seek in exactly.
  if not inited:
    initLock sh.lock
    initCond sh.cond
    sh.running = -1
    createThread(worker, workLoop)
    inited = true
  if src.font.len > 0: discard midistream.available()  # FluidSynth's globals, set before the thread uses them
  withLock sh.lock:
    inc sh.gen[slot]
    sh.jobs[slot] = Job(src: src, key: src.sourceKey, t0: t0, t1: t1, fromStart: fromStart)
    sh.pending[slot] = true
    sh.done[slot] = false
    if sh.running == slot and sh.ffmpeg != nil:
      try: sh.ffmpeg.kill() except OSError: discard
    signal(sh.cond)

proc poll*(slot: int, clip: var Clip): bool =
  ## Takes slot's clip once decoded; true then.
  if not inited: return
  withLock sh.lock:
    if sh.done[slot]:
      sh.done[slot] = false
      clip = move sh.clips[slot]
      result = true

proc cancel*(slots: set[0 .. Slots - 1] = {0 .. Slots - 1}) =
  ## Stops decoding for slots: what's asked is dropped, what runs killed.
  if not inited: return
  withLock sh.lock:
    for s in slots:
      inc sh.gen[s]
      sh.pending[s] = false
      sh.done[s] = false
    if sh.running >= 0 and sh.running in slots and sh.ffmpeg != nil:
      try: sh.ffmpeg.kill() except OSError: discard

proc frameAt(c: Clip, t: float): int =
  ## The frame nearest time t (it may be outside c).
  int(round((t - c.first) * c.rate.float))

proc isCrossing(c: Clip, i: int, mixed: bool): bool =
  ## Whether frame i is a zero crossing (see the top); mixed: of the
  ## channels' mix.
  if i < 1 or i >= c.frames: return
  let ch = c.chans
  proc score(x, prev: float32): float32 =
    result = abs(x)
    if prev * x > 0: result += 0.4    # the same sign: no crossing
    elif prev > 0: result += 0.1      # going down through 0
  var s = 0'f32
  if mixed:
    var (x, prev) = (0'f32, 0'f32)
    for j in 0 ..< ch:
      x += c.data[i * ch + j]
      prev += c.data[(i - 1) * ch + j]
    s = score(x / ch.float32, prev / ch.float32)
  else:
    for j in 0 ..< ch: s += score(c.data[i * ch + j], c.data[(i - 1) * ch + j])
  s <= 0.2

proc scan(c: Clip, k, start, dir: int, mixed: bool): int =
  ## The first zero crossing from frame start on, stepping by dir, within
  ## CrossReach of frame k; -1 when none.
  let reach = int(CrossReach * c.rate.float)
  var i = start
  while i >= 1 and i < c.frames and abs(i - k) <= reach:
    if c.isCrossing(i, mixed): return i
    i += dir
  -1

proc mixes(c: Clip): seq[bool] =
  ## All channels crossing together first; sound whose channels never do
  ## then has the crossings of their mix.
  if c.chans == 1: @[false] else: @[false, true]

proc crossing*(c: Clip, t: float, forward: bool): float =
  ## The first zero crossing after time t (before it, unless forward),
  ## within CrossReach and c; NaN when there's none.
  if c.frames < 2 or c.rate <= 0: return NaN
  let k = c.frameAt(t)
  let dir = if forward: 1 else: -1
  for mixed in c.mixes:
    let i = c.scan(k, k + dir, dir, mixed)
    if i >= 0: return c.first + i.float / c.rate.float
  NaN

proc crossingNear*(c: Clip, t: float): float =
  ## The zero crossing nearest time t (t's own frame, when it is one), the
  ## later one of two as near; within CrossReach and c, else NaN.
  if c.frames < 2 or c.rate <= 0: return NaN
  let k = c.frameAt(t)
  for mixed in c.mixes:
    let (f, b) = (c.scan(k, k, 1, mixed), c.scan(k, k - 1, -1, mixed))
    let i = if f < 0: b elif b < 0: f elif k - b < f - k: b else: f
    if i >= 0: return c.first + i.float / c.rate.float
  NaN

proc simReach*(fade: float): float =
  ## Seconds of sound either side of each mark similitude looks at, with a
  ## crossfade `fade` seconds long: its windows (2 x ~20 ms, ~28 ms at most)
  ## past the fade's half, and SimShifts quarter windows further.
  0.06 + SimShifts.float * 0.0071 + fade / 2

proc fft(re, im: var seq[float], cosT, sinT: seq[float]) =
  ## In place, radix 2 (the length a power of 2); cosT and sinT: cos and
  ## sin of -2πk/n for k below n/2.
  let n = re.len
  var j = 0
  for i in 1 ..< n:
    var bit = n shr 1
    while (j and bit) != 0:
      j = j xor bit
      bit = bit shr 1
    j = j or bit
    if i < j:
      swap(re[i], re[j])
      swap(im[i], im[j])
  var len = 2
  while len <= n:
    let half = len div 2
    let step = n div len
    for i in countup(0, n - 1, len):
      for k in 0 ..< half:
        let (wr, wi) = (cosT[k * step], sinT[k * step])
        let (a, b) = (i + k, i + k + half)
        let tr = re[b] * wr - im[b] * wi
        let ti = re[b] * wi + im[b] * wr
        re[b] = re[a] - tr
        im[b] = im[a] - ti
        re[a] += tr
        im[a] += ti
    len = len shl 1

const BarkEdges = [0.0, 100, 200, 300, 400, 510, 630, 770, 920, 1080, 1270, 1480,
  1720, 2000, 2320, 2700, 3150, 3700, 4400, 5300, 6400, 7700, 9500, 12000, 15500, 20500]

proc similitude*(ca: Clip, ta: float, cb: Clip, tb: float, fade = 0.0): float =
  ## How seamless the loop from ta (in ca) to tb (in cb) sounds, 0 to 1 (see
  ## the top): its seam jumped straight from tb to ta (fade 0, as the loop
  ## sound plays it), or crossfaded over `fade` seconds centred on the marks,
  ## a quarter sine each way (as Player.setTurnFades). Sound before the
  ## file's start or past its end counts as silence. NaN when they can't be
  ## compared.
  if ca.rate <= 0 or ca.rate != cb.rate or ca.chans != cb.chans or
     ca.frames == 0 or cb.frames == 0: return NaN
  let (rate, ch) = (ca.rate, ca.chans)
  let L = 1 shl int(round(log2(0.02 * rate.float)))  # ~20 ms
  let H = L div 4
  let F = int(round(fade * rate.float))
  # Bark bands of the FFT's bins, the empty ones left out.
  var bands: seq[(int, int)]  # first bin, bins
  var edges: seq[float]
  for e in BarkEdges:
    if e < rate.float / 2: edges.add e
  edges.add rate.float / 2
  for e in 0 ..< edges.len - 1:
    var (first, n) = (-1, 0)
    for k in 0 .. L div 2:
      let f = k.float * rate.float / L.float
      if f >= edges[e] and f < edges[e + 1]:
        if first < 0: first = k
        inc n
    if n > 0: bands.add (first, n)
  let nb = bands.len
  var spread = newSeq[float](nb * nb)  # [maskee * nb + masker]
  for i in 0 ..< nb:
    for j in 0 ..< nb:
      let dz = float(i - j) + 0.474
      spread[i * nb + j] = pow(10.0, (15.81 + 7.5 * dz - 17.5 * sqrt(1 + dz * dz)) / 10)
  var win = newSeq[float](L)
  var wsum = 0.0
  for i in 0 ..< L:
    win[i] = 0.5 - 0.5 * cos(2 * PI * i.float / float(L - 1))
    wsum += win[i] * win[i]
  # Windows a quarter apart, centred on the seam: J either side reach past
  # it (and its fade), then 2 more, the first and last 3 averaged as the
  # sound before it and after it.
  let J = int(ceil((L / 2 + F / 2) / H.float)) + 1
  let nf = 2 * J + 5
  let (ia, ib) = (ca.frameAt(ta), cb.frameAt(tb))
  proc sample(c: Clip, i, j: int): float =
    if i < 0 or i >= c.frames: 0.0 else: c.data[i * ch + j].float
  proc gains(n: int): (float, float) =  # (B's, A's) at n frames from the seam
    if F == 0: (if n < 0: (1.0, 0.0) else: (0.0, 1.0))
    else:
      let u = clamp((n.float + F / 2) / F.float, 0.0, 1.0)
      (cos(PI / 2 * u), sin(PI / 2 * u))
  var re, im = newSeq[float](L)
  var cosT, sinT = newSeq[float](L div 2)
  for k in 0 ..< L div 2:
    (cosT[k], sinT[k]) = (cos(-2 * PI * k.float / L.float), sin(-2 * PI * k.float / L.float))
  proc spectra(kind, first, count: int): seq[float] =
    ## Band energies, spread, of `count` windows from window `first` on
    ## (0 is the first of the seam's): kind 0 the seam as heard, 1 the sound
    ## at A, 2 at B.
    result = newSeq[float](count * nb)
    var e = newSeq[float](nb)
    var power = newSeq[float](L div 2 + 1)
    for f in 0 ..< count:
      let c0 = (first + f - J - 2) * H - L div 2  # its first frame from the mark
      for k in 0 .. L div 2: power[k] = 0
      for j in 0 ..< ch:
        for i in 0 ..< L:
          let n = c0 + i
          let x = case kind
            of 1: ca.sample(ia + n, j)
            of 2: cb.sample(ib + n, j)
            else:
              let (gb, ga) = gains(n)
              (if gb > 0: gb * cb.sample(ib + n, j) else: 0.0) +
                (if ga > 0: ga * ca.sample(ia + n, j) else: 0.0)
          re[i] = x * win[i]
          im[i] = 0
        fft(re, im, cosT, sinT)
        for k in 0 .. L div 2: power[k] += re[k] * re[k] + im[k] * im[k]
      for b, (first, n) in bands:
        var s = 0.0
        for k in first ..< first + n: s += power[k]
        e[b] = s / n.float / wsum
      for i in 0 ..< nb:
        var s = 0.0
        for j in 0 ..< nb: s += e[j] * spread[i * nb + j]
        result[f * nb + i] = s
  # The sound at A from SimShifts windows later on, at B from as many
  # earlier: where it's heard.
  let heard = spectra(0, 0, nf)
  let atA = spectra(1, 0, nf + SimShifts)
  let atB = spectra(2, -SimShifts, nf + SimShifts)
  var top = heard.max
  for f in 0 ..< nf:
    for b in 0 ..< nb:
      top = max(top, max(atA[f * nb + b], atB[(SimShifts + f) * nb + b]))
  let floor = max(1e-10, top * 1e-5)
  proc change(s: seq[float], start, part: int): float =
    ## How much the sound changes over the nf windows from window `start`
    ## on: from before the seam (the first 3 averaged), through each one
    ## across it, to after it (the last 3), as far as the middle window
    ## (part 0), from there (1), or all the way (2).
    var steps: seq[seq[float]]
    var before, after = newSeq[float](nb)
    let v = (proc (f, b: int): float = pow(s[(start + f) * nb + b] + floor, 0.3))
    for b in 0 ..< nb:
      for f in 0 ..< 3:
        before[b] += v(f, b) / 3
        after[b] += v(nf - 1 - f, b) / 3
    steps.add before
    for f in 3 ..< nf - 3: steps.add (0 ..< nb).mapIt(v(f, it))
    steps.add after
    let (k0, k1) = case part
                   of 0: (1, J)
                   of 1: (J + 1, 2 * J)
                   else: (1, 2 * J)
    for k in k0 .. k1:
      for b in 0 ..< nb: result += abs(steps[k][b] - steps[k - 1][b])
  # How much the sound heard changes anyway: at B up to the middle, then at
  # A, at the marks and averaged over the shifts towards where it's heard
  # (noise changes randomly; the marks' own: an exact repeat is 100%).
  var natural = newSeq[float](SimShifts + 1)
  for k in 0 .. SimShifts:
    natural[k] = change(atB, SimShifts - k, 0) + change(atA, k, 1)
  let expected = max(natural[0], natural.sum / natural.len.float)
  # The heard sound's loudness (above the floor), before and after.
  var loud = 0.0
  for b in 0 ..< nb:
    for f in 0 ..< 3:
      loud += (pow(heard[f * nb + b] + floor, 0.3) +
               pow(heard[(nf - 1 - f) * nb + b] + floor, 0.3)) / 6
  loud -= nb.float * pow(floor, 0.3)
  let excess = max(0.0, change(heard, 0, 2) - expected)
  if loud <= 1e-6: return (if excess <= 1e-6: 1.0 else: 0.0)
  max(0.0, 1 - excess / loud)

# --- keyframes ------------------------------------------------------------------
# Snap to > I-frames and Edit Loop's I-Frame: the times of a video stream's
# frames and of its keyframes, listed by ffprobe from the file's packets
# (nothing decoded) on a thread of their own: a large file takes a while to
# read through. On mpv's timeline, which starts at the file's start time.

type
  KeyShared = object
    lock: Lock
    cond: Cond
    file: string
    stream: int
    pending: bool
    gen: int
    done: bool
    times: seq[float]      ## the keyframes'
    frames: seq[float]     ## every frame's, keyframes too
    error: string
    probe: Process

var
  ks: KeyShared
  keyWorker: Thread[void]
  keyInited: bool

proc rintEven(v: float): float =
  ## llrint's rounding: to the nearest, halves to the even one.
  result = round(v)
  if abs(v - trunc(v)) == 0.5: result = 2 * round(v / 2)

proc probeKeys(file: string, stream: int, gen: int): (seq[float], seq[float], string) =
  ## The stream's keyframes' and frames' times as mpv has them when it picks
  ## the frame to show at an exact seek (keyframeAt): the packet's time in
  ## the stream's time base (its own Matroska demuxer: nanoseconds / 1e9),
  ## through its decoder's time base and back (common/av_common.c
  ## mp_get_codec_timebase, mp_pts_to_av, mp_pts_from_av: Matroska
  ## microseconds, else the stream's, made finer than 1 ms), then less the
  ## file's start time: to the last bit, so a mark exactly 5 ms after a frame
  ## compares as it does there (found by probing mpv a bit either side).
  var p: Process
  try:
    p = startProcess("ffprobe", args = ["-v", "error", "-select_streams", "v:" & $stream,
      "-show_entries", "packet=pts,flags:stream=time_base:format=start_time,format_name",
      "-of", "compact=p=0", file], options = {poUsePath, poDaemon})
  except OSError: return (@[], @[], "ffprobe can't be run")
  var stale = false
  withLock ks.lock:
    if ks.gen == gen: ks.probe = p
    else: stale = true
  if stale:
    try: p.kill() except OSError: discard
  var ticks: seq[(int64, bool)]  # each packet's pts, a keyframe's
  var (tbNum, tbDen) = (0'i64, 0'i64)
  var start = 0.0
  var mkv = false
  var line = ""
  let o = p.outputStream
  while o.readLine(line):
    for field in line.split('|'):
      let eq = field.find('=')
      if eq < 0: continue
      let (k, v) = (field[0 ..< eq], field[eq + 1 .. ^1])
      try:
        case k
        of "pts": ticks.add (parseBiggestInt(v).int64, line.contains("flags=K"))
        of "time_base":
          let sl = v.find('/')
          if sl > 0: (tbNum, tbDen) = (parseBiggestInt(v[0 ..< sl]).int64,
                                       parseBiggestInt(v[sl + 1 .. ^1]).int64)
        of "start_time": start = parseFloat(v)
        of "format_name": mkv = v.startsWith("matroska")
        else: discard
      except ValueError: discard  # N/A
  withLock ks.lock:
    if ks.probe == p: ks.probe = nil
  discard p.waitForExit()
  p.close()
  if tbNum <= 0 or tbDen <= 0: return (@[], @[], "no time base")
  # The decoder's time base.
  var (dNum, dDen) = (1'i64, 1_000_000'i64)  # AV_TIME_BASE_Q
  if not mkv:
    (dNum, dDen) = (tbNum, tbDen)
    if dNum.float / dDen.float > 0.001:
      dDen *= (dNum * 1000 + dDen - 1) div dDen
    let g = gcd(dNum, dDen)
    (dNum, dDen) = (dNum div g, dDen div g)
  let q = dNum.float / dDen.float
  var times, frames: seq[float]
  for (tk, key) in ticks:
    let raw = if mkv: float(tk * (tbNum * 1_000_000_000 div tbDen)) / 1e9  # its timecode scale
              else: tk.float * (tbNum.float / tbDen.float)
    let t = rintEven(raw / q) * q + -start
    frames.add t
    if key: times.add t
  times.sort()
  frames.sort()
  (times, frames, if times.len == 0: "no keyframes found" else: "")

proc keyLoop() {.thread.} =
  {.cast(gcsafe).}:
    while true:
      var (file, stream, gen) = ("", 0, 0)
      withLock ks.lock:
        while not ks.pending: wait(ks.cond, ks.lock)
        ks.pending = false
        (file, stream, gen) = (ks.file, ks.stream, ks.gen)
      let (times, frames, err) = probeKeys(file, stream, gen)
      withLock ks.lock:
        if ks.gen == gen:
          (ks.times, ks.frames, ks.error, ks.done) = (times, frames, err, true)

proc requestKeyframes*(file: string, stream: int) =
  ## Lists the keyframes of the file's video stream `stream` (counting video
  ## streams only), in place of what's being listed.
  if not keyInited:
    initLock ks.lock
    initCond ks.cond
    createThread(keyWorker, keyLoop)
    keyInited = true
  withLock ks.lock:
    inc ks.gen
    (ks.file, ks.stream, ks.pending, ks.done) = (file, stream, true, false)
    if ks.probe != nil:
      try: ks.probe.kill() except OSError: discard
    signal(ks.cond)

proc pollKeyframes*(times, frames: var seq[float], error: var string): bool =
  ## Takes the keyframes and all the frames once listed (error: why no
  ## keyframes were); true then.
  if not keyInited: return
  withLock ks.lock:
    if ks.done:
      ks.done = false
      times = move ks.times
      frames = move ks.frames
      error = ks.error
      result = true

proc keyframeAt*(times, frames: seq[float], t: float): bool =
  ## Whether the picture mpv shows at time t is a keyframe's (times among
  ## frames, both as listed): the first frame at or after t less 5 ms, as its
  ## exact seeks drop the frames before that (player/video.c, hrseek_pts
  ## - .005; checked to the millisecond either side).
  let i = frames.lowerBound(t - 0.005)
  if i >= frames.len: return false
  let k = times.lowerBound(frames[i])
  k < times.len and times[k] == frames[i]

proc cancelKeyframes*() =
  if not keyInited: return
  withLock ks.lock:
    inc ks.gen
    ks.pending = false
    ks.done = false
    if ks.probe != nil:
      try: ks.probe.kill() except OSError: discard
