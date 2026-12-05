## The ModArchive Music plugin's side of the web: random music modules from
## modarchive.org, fetched as the site's own player fetches them, into the
## cache, where the playlist plays them as any module on disk.
##
## How the site's player (index.php?request=view_player&query=<id>) plays a
## module: the page loads libopenmpt (chiptune2.js), which downloads
## jsplayer.php?moduleid=<id> (on modarchive.org itself) and plays it from
## memory. What that serves is the module zipped (a few come as they are).
## query=random gives the player page of a random module: its id is in that
## jsplayer.php link, its file name in the page's <span id="modfilename">,
## its title in the <h1> before it. The page's Download link,
## api.modarchive.org/downloads.php?moduleid=<id>, serves the module itself,
## unzipped and larger: tried when jsplayer.php fails.
##
## The site turns away (403) a User-Agent that says it's a browser; curl's
## own goes through.
##
## A module is kept as <cache>/modarchive/<id>/<file name>: the folder's name
## is what ties a playlist entry back to its page on the site (moduleIdOf).

import std/[os, osproc, strutils, algorithm, sets, times, uri]
import zippy/ziparchives

const
  Site* = "https://modarchive.org/"
  RandomPage = Site & "index.php?request=view_player&query=random"
  PlayerZip = Site & "jsplayer.php?moduleid="
  RawDownload = "https://api.modarchive.org/downloads.php?moduleid="
  KeptBytes* = 256 * 1024 * 1024  ## the cache's modules, at most (prune)

type
  Module* = object
    id*: int           ## the archive's; 0 for none
    file*: string      ## its file name, as the archive has it
    title*: string     ## the song's title, as the player page shows it
    path*: string      ## where it's kept

  Stage = enum
    stPage,            ## the random player page
    stZip,             ## jsplayer.php, as the online player downloads it
    stRaw,             ## downloads.php, when that failed
    stUnzip            ## the zip read on the worker thread

  FetchJob* = ref object
    ## A random module being found and downloaded (poll).
    stage: Stage
    p: Process         ## the curl running, nil when none
    page: string       ## where the player page goes
    module*: Module
    error*: string     ## why it failed, once finished
    done*: bool
    reported: bool     ## poll has said it finished

proc cacheRoot*(): string =
  getCacheDir("majestic-media-player") / "modarchive"

proc moduleIdOf*(path: string): int =
  ## The archive's id of a module kept in the cache, else 0.
  if path.len == 0 or path.contains("://"): return 0
  let dir = path.parentDir
  if dir.parentDir != cacheRoot(): return 0
  try: max(0, parseInt(dir.extractFilename)) except ValueError: 0

proc pageUrl*(id: int): string =
  ## The module's page on the site.
  Site & "index.php?request=view_by_moduleid&query=" & $id

proc running*(j: FetchJob): bool = j != nil and not j.done

# --- unzipping, on a thread of its own ---------------------------------------
# A module zipped can be several MB: inflated off the main thread, which
# draws the window.

var unzipRequests: Channel[(string, string)]   ## zip, file to write
var unzipResults: Channel[(string, string)]    ## file written, error ("" for none)
var unzipWorker: Thread[void]

proc unzipLoop() {.thread.} =
  while true:
    let (zip, dest) = unzipRequests.recv()
    var err = ""
    try:
      let r = openZipArchive(zip)
      try:
        var name = ""
        for f in r.walkFiles:
          name = f
          break
        if name.len == 0: err = "the download holds no file"
        else:
          writeFile(dest & ".unzip", r.extractFile(name))
          moveFile(dest & ".unzip", dest)
      finally: r.close()
    except CatchableError as e:
      err = "couldn't unzip it: " & e.msg
    unzipResults.send((dest, err))

proc requestUnzip(zip, dest: string) =
  if not unzipWorker.running:
    unzipRequests.open()
    unzipResults.open()
    createThread(unzipWorker, unzipLoop)
  unzipRequests.send((zip, dest))

# --- the page ----------------------------------------------------------------

proc unescapeHtml(s: string): string =
  s.multiReplace(("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""),
    ("&#039;", "'"), ("&#39;", "'"), ("&nbsp;", " "))

proc between(s, before, after: string): string =
  let i = s.find(before)
  if i < 0: return
  let j = s.find(after, i + before.len)
  if j < 0: return
  s[i + before.len ..< j]

proc safeName(s: string): string =
  ## A file name as the archive gives it, fit for a file of its own.
  for c in s:
    result.add(if c in {'/', '\\', ':', '*', '?', '"', '<', '>', '|'} or c < ' ': '_' else: c)
  result = result.strip(chars = {' ', '.'})

proc parsePlayerPage*(html: string): Module =
  ## The module a player page plays: id 0 when the page names none.
  let link = html.find("jsplayer.php?moduleid=")
  if link < 0: return
  var i = link + "jsplayer.php?moduleid=".len
  var digits = ""
  while i < html.len and html[i] in Digits:
    digits.add html[i]
    inc i
  if digits.len == 0 or digits.len > 9: return
  result.id = parseInt(digits)
  result.file = safeName(unescapeHtml(html.between("<span id=\"modfilename\">", "</span>")))
  if result.file.len == 0: result.file = $result.id & ".mod"
  result.title = unescapeHtml(html.between("<h1>Playing ", " / <span")).strip

# --- fetching ------------------------------------------------------------------

proc curl(j: FetchJob, url, dest: string) =
  try:
    createDir(dest.parentDir)
    j.p = startProcess("curl", args = ["-fsSL", "--max-time", "60", "-o", dest, url],
      options = {poUsePath, poStdErrToStdOut, poDaemon})
  except OSError:
    j.p = nil
    j.error = "curl couldn't be run"
    j.done = true

proc fetchRandom*(): FetchJob =
  ## Finds a random module and downloads it (poll).
  result = FetchJob(stage: stPage,
    page: cacheRoot() / "random-" & $getCurrentProcessId() & ".html")
  result.curl(RandomPage, result.page)

proc fetchModule*(id: int): FetchJob =
  ## Downloads module `id` (poll), its name read from its player page.
  result = FetchJob(stage: stPage,
    page: cacheRoot() / "page-" & $getCurrentProcessId() & "-" & $id & ".html")
  result.curl(Site & "index.php?request=view_player&query=" & $id, result.page)

proc linkModuleId*(link: string): int =
  ## A link to modarchive.org: the module it names (its page, its player,
  ## its download, module.php?<id>), 0 for none (the site itself, a search...).
  ## -1 when it isn't a link to the site.
  let u = try: parseUri(link.strip) except UriParseError: return -1
  if u.scheme.toLowerAscii notin ["http", "https"]: return -1
  let host = u.hostname.toLowerAscii
  if host != "modarchive.org" and not host.endsWith(".modarchive.org"): return -1
  proc number(s: string): int =
    if s.len in 1 .. 9 and s.allCharsInSet(Digits): parseInt(s) else: 0
  if u.path.endsWith("module.php"):
    result = number(u.query)  # module.php?45100
    if result > 0: return
  var request = ""
  var query = 0
  for (k, v) in u.query.decodeQuery:
    case k
    of "moduleid": result = number(v)
    of "request": request = v
    of "query": query = number(v)
    else: discard
  if result == 0 and request in ["view_by_moduleid", "view_player"]: result = query

proc partFile(j: FetchJob): string = j.module.path & ".part"

proc finish(j: FetchJob, error = "") =
  j.p = nil
  j.error = error
  j.done = true
  if error.len > 0: discard tryRemoveFile(j.partFile)

proc poll*(j: FetchJob): bool =
  ## True once, when it has finished: the module downloaded (module.path),
  ## or failed (error).
  if j == nil or j.reported: return false
  if j.done:  # failed as it started (curl not there), or a step ago
    j.reported = true
    return true
  if j.stage == stUnzip:
    # A cancelled job's unzip may finish first: its result is passed over.
    var r: (string, string)
    while true:
      let (ok, got) = unzipResults.tryRecv()
      if not ok: return false
      if got[0] == j.module.path:
        r = got
        break
    discard tryRemoveFile(j.partFile)
    if r[1].len > 0: j.finish(r[1])
    elif getFileSize(j.module.path) == 0:
      discard tryRemoveFile(j.module.path)
      j.finish("the module came empty")
    else: j.finish()
    j.reported = true
    return true
  if j.p == nil or j.p.running: return false
  let code = j.p.peekExitCode
  j.p.close()
  j.p = nil
  case j.stage
  of stPage:
    var html = ""
    if code == 0:
      try: html = readFile(j.page) except IOError: discard
    discard tryRemoveFile(j.page)
    if code != 0:
      j.finish("couldn't reach modarchive.org (curl exit " & $code & ")")
      return true
    let m = parsePlayerPage(html)
    if m.id == 0:
      j.finish("modarchive.org's random page named no module")
      return true
    j.module = m
    j.module.path = cacheRoot() / $m.id / m.file
    if fileExists(j.module.path) and getFileSize(j.module.path) > 0:
      j.finish()  # fetched before
      return true
    j.stage = stZip
    j.curl(PlayerZip & $m.id, j.partFile)
  of stZip, stRaw:
    var head = ""
    if code == 0:
      try:
        let f = open(j.partFile)
        defer: f.close()
        head = newString(4)
        head.setLen(f.readBuffer(head[0].addr, 4))
      except IOError: discard
    if code != 0 or head.len == 0:
      discard tryRemoveFile(j.partFile)
      if j.stage == stZip:
        j.stage = stRaw
        j.curl(RawDownload & $j.module.id, j.partFile)
      else: j.finish("couldn't download module " & $j.module.id & " (curl exit " & $code & ")")
    elif head == "PK\x03\x04":
      j.stage = stUnzip
      requestUnzip(j.partFile, j.module.path)
    else:
      try:
        moveFile(j.partFile, j.module.path)
        j.finish()
      except OSError as e:
        j.finish("couldn't keep it: " & e.msg)
  of stUnzip: discard
  if j.done: j.reported = true
  j.done

proc cancel*(j: FetchJob) =
  ## Stops it, leaving nothing behind (an unzip under way finishes, unused).
  if j == nil or j.done: return
  if j.p != nil:
    try: j.p.terminate(); j.p.close()
    except OSError: discard
  j.p = nil
  if j.stage == stPage: discard tryRemoveFile(j.page)
  elif j.stage != stUnzip: discard tryRemoveFile(j.partFile)
  j.done = true
  j.error = "cancelled"

proc prune*(keep: HashSet[string], limit = KeptBytes) =
  ## The modules kept beyond `limit` bytes go, the oldest first, but for
  ## those in `keep` (in a playlist).
  let root = cacheRoot()
  if not dirExists(root): return
  var dirs: seq[tuple[at: Time, dir: string, size: int64, kept: bool]]
  var total = 0'i64
  for kind, dir in walkDir(root):
    if kind != pcDir: continue
    var size = 0'i64
    var kept = false
    for f in walkFiles(dir / "*"):
      size += getFileSize(f)
      if f in keep: kept = true
    total += size
    let at = try: getLastModificationTime(dir) except OSError: Time()
    dirs.add (at, dir, size, kept)
  if total <= limit: return
  dirs.sort(proc (x, y: auto): int = cmp(x.at, y.at))
  for d in dirs:
    if total <= limit: break
    if d.kept: continue
    try:
      removeDir(d.dir)
      total -= d.size
    except OSError: discard
