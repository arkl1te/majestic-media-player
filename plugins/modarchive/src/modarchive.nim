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
## A module's page (index.php?request=view_by_moduleid&query=<id>) has what
## the archive knows of it: its title (the <h1>), its artists (Registered
## Artist(s), members of the site; many modules have none), its genre
## ("n/a" for none) and the day it was uploaded ("downloaded N times since
## Fri 15th Nov 2002"). They go in the module's .m2c (m2c), with the id
## (IdField) and that day (UploadedField), as it's fetched.
##
## A module played is kept as <cache>/modarchive/<year uploaded>/<file
## name> ("name (2).xm" should that name be taken), its .m2c in the folder's
## m2c: the id in it is what ties a playlist entry back to its page on the
## site (moduleIdOf). One fetched ahead waits in <cache>/modarchive-ahead/
## until it goes in a playlist to play (settle): the kept folder holds only
## songs played, which the ModArchive library lists. Older versions kept
## each in a folder named by its id (<cache>/modarchive/<id>/<file name>,
## no id in its .m2c): those move to the folders of years as their pages
## are read (oldKept, migrate).

import std/[os, osproc, strutils, strformat, sequtils, algorithm, sets, tables, times, uri]
from std/unicode import Rune, `$`
import zippy/ziparchives
import hostapi

var host: Host  ## the player: the songs' tags go through it (useHost)

proc useHost*(h: Host) = host = h

proc readSide(path: string): TagFile = host.readTags(path)

proc writeSide(path: string, tags: Table[string, seq[string]], cleared: seq[string]): string =
  host.writeTags(path, tags, cleared)

proc sidePath(path: string): string = host.tagsPath(path)

proc moduleTags(path: string): tuple[artist, date: string] = host.moduleTags(path)

proc sideDir(): string =
  ## The name of the folder the player keeps .m2c files in, beside the files.
  host.tagsPath("/x/file").parentDir.extractFilename

const
  Site* = "https://modarchive.org/"
  RandomPage = Site & "index.php?request=view_player&query=random"
  PlayerZip = Site & "jsplayer.php?moduleid="
  RawDownload = "https://api.modarchive.org/downloads.php?moduleid="
  ModulePage = Site & "index.php?request=view_by_moduleid&query="
  IdField* = "MODARCHIVE_ID"              ## the module's id in the archive, in its .m2c
  UploadedField* = "MODARCHIVE_UPLOADED"  ## the day it was uploaded there, YYYY-MM-DD
  UnknownYear = "Unknown Year"            ## the folder of those whose page gave no day
  KeptBytes* = 256 * 1024 * 1024  ## the cache's modules, at most (prune)
  BlacklistTries = 20  ## blacklisted songs in a row a random fetch passes over before failing

type
  Module* = object
    id*: int           ## the archive's; 0 for none
    file*: string      ## its file name, as the archive has it
    title*: string     ## the song's title, as the archive has it
    path*: string      ## where it's kept

  ModuleInfo* = object
    ## What the module's page says of it.
    found*: bool       ## the page was the module's
    title*, genre*: string
    artists*: seq[string]
    uploaded*: string  ## YYYY-MM-DD, "" when the page doesn't say

  Stage = enum
    stPage,            ## the random player page
    stInfo,            ## the module's page
    stZip,             ## jsplayer.php, as the online player downloads it
    stRaw,             ## downloads.php, when that failed
    stUnzip            ## the zip read on the worker thread

  FetchJob* = ref object
    ## A random module being found and downloaded (poll).
    stage: Stage
    p: Process         ## the curl running, nil when none
    page: string       ## where the player page (then the module's) goes
    info: ModuleInfo
    module*: Module
    error*: string     ## why it failed, once finished
    done*: bool
    reported: bool     ## poll has said it finished
    random: bool       ## fetchRandom's: a blacklisted module is passed over
    skipped: int       ## blacklisted modules the random page gave, in a row

proc cacheRoot*(): string =
  getCacheDir("majestic-media-player") / "modarchive"

proc aheadRoot*(): string =
  ## Where modules fetched ahead wait until they play (settle).
  getCacheDir("majestic-media-player") / "modarchive-ahead"

# --- which module a file is ------------------------------------------------------
# Every module kept, by path, its id read from its .m2c once (or, kept as
# older versions did, from its folder's name): moduleIdOf is asked of every
# playlist entry.

var known: Table[string, int]  ## path -> id
var knownRead = false

proc isOldDir(dir: string): bool =
  ## A folder as older versions made them: the module's id for a name.
  let n = dir.extractFilename
  n.len in 1 .. 9 and n.allCharsInSet(Digits)

proc sideId(path: string): int =
  ## The id in the module's .m2c, else 0.
  let vs = readSide(path).tags.getOrDefault(IdField)
  if vs.len > 0:
    try: result = max(0, parseInt(vs[0].strip)) except ValueError: discard

proc idOnDisk(path: string): int =
  result = sideId(path)
  if result == 0 and path.parentDir.isOldDir:
    try: result = parseInt(path.parentDir.extractFilename) except ValueError: discard

proc modulesIn(dir: string): seq[string] =
  ## The modules a folder of the cache holds (not their .m2c, nor a download
  ## under way).
  for kind, f in walkDir(dir):
    if kind == pcFile and not f.endsWith(".part") and not f.endsWith(".unzip") and
       not f.endsWith(".html"): result.add f

proc readKnown() =
  if knownRead: return
  knownRead = true
  for root in [cacheRoot(), aheadRoot()]:
    if not dirExists(root): continue
    if root == aheadRoot():
      for f in modulesIn(root):
        let id = idOnDisk(f)
        if id > 0: known[f] = id
    for kind, dir in walkDir(root):
      if kind != pcDir or dir.extractFilename == sideDir(): continue
      for f in modulesIn(dir):
        let id = idOnDisk(f)
        if id > 0: known[f] = id

proc inCache(path: string): bool =
  if path.len == 0 or path.contains("://"): return false
  let dir = path.parentDir
  dir == aheadRoot() or dir.parentDir in [cacheRoot(), aheadRoot()]

proc moduleIdOf*(path: string): int =
  ## The archive's id of a module kept in the cache, else 0.
  if not path.inCache: return 0
  readKnown()
  result = known.getOrDefault(path)
  if result == 0 and fileExists(path):  # come since (another player's)
    result = idOnDisk(path)
    if result > 0: known[path] = result

proc keptAt(id: int): string =
  ## Where module `id` is kept (played, or fetched ahead), "" when it isn't.
  readKnown()
  for path, i in known:
    if i == id and fileExists(path) and getFileSize(path) > 0:
      if path.parentDir.parentDir == cacheRoot(): return path
      result = path

proc oldKept*(): seq[tuple[id: int, path: string]] =
  ## The modules kept as older versions kept them (in a folder named by the
  ## id, no id in their .m2c), played and fetched ahead.
  for root in [cacheRoot(), aheadRoot()]:
    if not dirExists(root): continue
    for kind, dir in walkDir(root):
      if kind != pcDir or not dir.isOldDir: continue
      for f in modulesIn(dir):
        if sideId(f) == 0: result.add (parseInt(dir.extractFilename), f)

proc pageUrl*(id: int): string =
  ## The module's page on the site.
  ModulePage & $id

proc running*(j: FetchJob): bool = j != nil and not j.done

# --- unzipping, on a thread of its own ---------------------------------------
# A module zipped can be several MB: inflated off the main thread, which
# draws the window.

var unzipRequests: Channel[(string, string)]   ## zip, file to write
var unzipResults: Channel[(string, string)]    ## file written, error ("" for none)
var unzipWorker: Thread[void]
var unzipDone: Table[string, string]
  ## Unzips finished, by file written: error ("" for none), till its job
  ## polls (two jobs can unzip at once: neither takes the other's).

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
  var s = s
  # Numbered ones (&#233;, &#x263a;) as the characters.
  var i = s.find("&#")
  while i >= 0:
    let j = s.find(';', i)
    if j < 0 or j - i > 10: break
    let hex = j > i + 2 and s[i + 2] in {'x', 'X'}
    let n = try: (if hex: parseHexInt(s[i + 3 ..< j]) else: parseInt(s[i + 2 ..< j]))
            except ValueError: -1
    if n in 32 .. 0x10FFFF:
      let r = $Rune(n)
      s = s[0 ..< i] & r & s[j + 1 .. ^1]
      i = s.find("&#", i + r.len)
    else: i = s.find("&#", j)
  s.multiReplace(("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""),
    ("&nbsp;", " "))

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

const Months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]

proc parseModulePage*(html: string, id: int): ModuleInfo =
  ## What module `id`'s page says of it; found false when it isn't its page.
  if ("Mod Archive ID: " & $id & "<") notin html: return
  result.found = true
  result.title = unescapeHtml(html.between("<h1>", "<span class=\"module-sub-header\">")).strip
  let genre = unescapeHtml(html.between("<li class=\"stats\">Genre: ", "</li>")).strip
  if genre.len > 0 and genre.toLowerAscii != "n/a": result.genre = genre
  # Registered Artist(s): a link to each one's member page, up to the list's end.
  let at = html.find("Registered Artist(s):")
  if at >= 0:
    var stop = html.find("</ul>", at)
    if stop < 0: stop = html.len
    var k = at
    while true:
      k = html.find("href=\"member.php?", k)
      if k < 0 or k >= stop: break
      let a = html.find('>', k)
      let b = if a < 0: -1 else: html.find("</a>", a)
      if b < 0 or b > stop: break
      let name = unescapeHtml(html[a + 1 ..< b]).strip
      if name.len > 0 and name notin result.artists: result.artists.add name
      k = b
  # "downloaded N times since Fri 15th Nov 2002 :D"
  let since = html.between("times since ", "<").splitWhitespace
  if since.len >= 4:
    let day = try: parseInt(since[1].strip(leading = false, chars = Letters)) except ValueError: 0
    let month = Months.find(since[2].toLowerAscii[0 ..< min(3, since[2].len)]) + 1
    let year = try: parseInt(since[3]) except ValueError: 0
    if day in 1 .. 31 and month > 0 and year in 1970 .. 2999:
      result.uploaded = &"{year:04}-{month:02}-{day:02}"

# --- keeping -----------------------------------------------------------------------

proc squash(s: string): string =
  ## Letters and digits alone, lowercase: "Heart Break!" as "heartbreak".
  for c in s.toLowerAscii:
    if c in {'a' .. 'z', '0' .. '9'}: result.add c

proc fileArtist(path, title: string): string =
  ## The artist the archive's file name gives, "artist_-_title.ext" (its
  ## usual naming), when what follows "_-_" is the song's title on the
  ## site; "" otherwise. A " (2)" freeName added is passed over.
  var stem = path.splitFile.name
  if stem.endsWith(")"):
    let o = stem.rfind(" (")
    if o > 0 and stem[o + 2 ..< stem.high].allCharsInSet(Digits): stem = stem[0 ..< o]
  let i = stem.find("_-_")
  if i <= 0 or title.squash.len == 0 or stem[i + 3 .. ^1].squash != title.squash: return
  stem[0 ..< i].replace('_', ' ').strip

proc ownTags(path: string, info: ModuleInfo): tuple[artists: seq[string], date: string] =
  ## The song's Artist and Date. Artist: the archive's registered artists
  ## (its pages name no other), else the one the module itself holds, else
  ## the one its file name gives (fileArtist). Date: the one the module
  ## holds, else the day it was uploaded. Empty for none.
  let own = moduleTags(path)
  result.artists = info.artists
  if result.artists.len == 0 and own.artist.len > 0: result.artists = @[own.artist]
  if result.artists.len == 0:
    let a = fileArtist(path, info.title)
    if a.len > 0: result.artists = @[a]
  result.date = if own.date.len > 0: own.date else: info.uploaded

proc keepInfo(path: string, id: int, info: ModuleInfo) =
  ## The module's id and what its page says, into its .m2c; a field there
  ## already (edited in Properties, or cleared) stays as it is.
  let side = readSide(path)
  var tags = side.tags
  template put(k: string, vs: seq[string]) =
    if vs.len > 0 and k notin tags and k notin side.cleared: tags[k] = vs
  tags[IdField] = @[$id]
  if info.uploaded.len > 0: tags[UploadedField] = @[info.uploaded]
  if info.title.len > 0: put("TITLE", @[info.title])
  let own = ownTags(path, info)
  put("ARTIST", own.artists)
  if info.genre.len > 0: put("GENRE", @[info.genre])
  if own.date.len > 0: put("DATE", @[own.date])
  discard writeSide(path, tags, side.cleared)
  known[path] = id

var reserved: HashSet[string]
  ## Files jobs are downloading to: freeName passes over them. Two jobs
  ## naming theirs in the same pass (a link's module and a random one with
  ## the same file name) would download into one .part, one curl rewriting
  ## it while the other job's unzip has it mapped: a crash (SIGBUS).

proc freeName(dir, file: string): string =
  ## Where `file` goes in dir: "name (2).ext"... should its name be taken.
  let (_, stem, ext) = file.splitFile
  result = dir / file
  var n = 2
  while result in reserved or fileExists(result) or fileExists(result & ".part") or
        fileExists(result & ".unzip") or fileExists(result.sidePath):
    result = dir / (stem & " (" & $n & ")" & ext)
    inc n

proc dropEmpty(dir: string) =
  ## A folder of the cache with no module left goes (its m2c folder, a
  ## download left over).
  if dir in [cacheRoot(), aheadRoot()] or not dirExists(dir): return
  if modulesIn(dir).len == 0:
    try: removeDir(dir) except OSError: discard

proc yearOf(path: string): string =
  ## The folder of the module's year, as its .m2c has the day it was uploaded.
  let vs = readSide(path).tags.getOrDefault(UploadedField)
  if vs.len > 0 and vs[0].len >= 4 and vs[0][0 ..< 4].allCharsInSet(Digits): vs[0][0 ..< 4]
  else: UnknownYear

proc moveKept(path, dir: string): string =
  ## The module moved into dir (its .m2c with it), under a free name: its new
  ## path, or path should it not move.
  let dest = freeName(dir, path.extractFilename)
  try:
    createDir(dir)
    moveFile(path, dest)
  except OSError: return path
  let side = path.sidePath
  if fileExists(side):
    try:
      createDir(dest.sidePath.parentDir)
      moveFile(side, dest.sidePath)
    except OSError: discard
  let id = if path in known: known[path] else: sideId(dest)
  known.del path
  if id > 0: known[dest] = id
  dest

proc refreshInfo*(path: string, id: int, info: ModuleInfo, move: bool): tuple[path, error: string] =
  ## Refresh Tags from ModArchive: what the module's page says goes over
  ## its .m2c's title, artists, genre, day uploaded and Date (ownTags), a
  ## field the page has none for staying as it is; the rest (ReplayGain...)
  ## stays. With `move`, a kept song whose year changed moves to its folder
  ## (moveKept). Its path then, and "" or why its .m2c couldn't be written.
  let side = readSide(path)
  var tags = side.tags
  var cleared = side.cleared
  template put(k: string, vs: seq[string]) =
    if vs.len > 0:
      tags[k] = vs
      cleared.keepItIf(it != k)
  tags[IdField] = @[$id]
  put(UploadedField, (if info.uploaded.len > 0: @[info.uploaded] else: @[]))
  put("TITLE", (if info.title.len > 0: @[info.title] else: @[]))
  let own = ownTags(path, info)
  put("ARTIST", own.artists)
  put("GENRE", (if info.genre.len > 0: @[info.genre] else: @[]))
  put("DATE", (if own.date.len > 0: @[own.date] else: @[]))
  result.path = path
  result.error = writeSide(path, tags, cleared)
  known[path] = id
  if result.error.len == 0 and move and path.parentDir.parentDir == cacheRoot() and
     path.parentDir.extractFilename != yearOf(path):
    let dir = path.parentDir
    result.path = moveKept(path, cacheRoot() / yearOf(path))
    if result.path != path: dropEmpty(dir)

# --- the blacklist -----------------------------------------------------------------
# Remove and remember: the songs deleted while it's on are written in a text
# file of the config folder, one line each (the module's id first, its title
# and file name after it, as a note), never picked at random again. The user
# may edit it (See blacklist): it's read again whenever it changes.

const BlacklistHeader = """
# ModArchive Music's blacklist: songs deleted with Remove and remember on.
# They're never picked at random again (a link to one still plays it).
# One song a line: the module's id first, the rest is only a note.
# Delete a line to let that song come again.
"""

var blacklistIds: HashSet[int]
var blacklistTime: Time  ## the file's when last read

proc blacklistPath*(): string =
  getConfigDir() / "majestic-media-player" / "modarchive-blacklist.txt"

proc readBlacklist() =
  let path = blacklistPath()
  let t = try: getLastModificationTime(path) except OSError: Time()
  if t == blacklistTime: return
  blacklistTime = t
  blacklistIds.clear()
  if t == Time(): return
  try:
    for line in lines(path):
      let s = line.strip
      var n = 0
      while n < s.len and s[n] in Digits: inc n
      if n in 1 .. 9: blacklistIds.incl parseInt(s[0 ..< n])
  except IOError: discard

proc blacklisted*(id: int): bool =
  readBlacklist()
  id in blacklistIds

proc ensureBlacklist*(): string =
  ## The blacklist's path, the file made (its header alone) should it not be there.
  result = blacklistPath()
  if not fileExists(result):
    try:
      createDir(result.parentDir)
      writeFile(result, BlacklistHeader)
    except IOError, OSError: discard

proc addToBlacklist(id: int, note: string) =
  if id <= 0 or blacklisted(id): return
  let path = ensureBlacklist()
  try:
    let f = open(path, fmAppend)
    defer: f.close()
    f.writeLine($id & (if note.len > 0: "  " & note else: ""))
  except IOError: return
  blacklistIds.incl id

proc forget*(path: string, remember = false) =
  ## A module kept goes, its .m2c with it. With `remember` (Remove and
  ## remember), it goes in the blacklist once it's gone.
  var id = 0
  var note = ""
  if remember:
    id = moduleIdOf(path)
    let title = readSide(path).tags.getOrDefault("TITLE")
    note = (if title.len > 0 and title[0].len > 0: title[0] & " " else: "") &
      "(" & path.extractFilename & ")"
  known.del path
  discard tryRemoveFile(path)
  discard tryRemoveFile(path.sidePath)
  let side = path.sidePath.parentDir
  try:
    if dirExists(side) and toSeq(walkDir(side)).len == 0: removeDir(side)
  except OSError: discard
  dropEmpty(path.parentDir)
  if remember and not fileExists(path): addToBlacklist(id, note)

# --- fetching ------------------------------------------------------------------

proc startCurl(url, dest: string): Process =
  ## curl downloading url into dest; nil when it can't be run.
  try:
    createDir(dest.parentDir)
    startProcess("curl", args = ["-fsSL", "--max-time", "60", "-o", dest, url],
      options = {poUsePath, poStdErrToStdOut, poDaemon})
  except OSError: nil

proc curl(j: FetchJob, url, dest: string) =
  j.p = startCurl(url, dest)
  if j.p == nil:
    j.error = "curl couldn't be run"
    j.done = true

proc fetchRandom*(): FetchJob =
  ## Finds a random module and downloads it (poll).
  result = FetchJob(stage: stPage, random: true,
    page: aheadRoot() / "random-" & $getCurrentProcessId() & ".html")
  result.curl(RandomPage, result.page)

proc fetchModule*(id: int): FetchJob =
  ## Downloads module `id` (poll), its name read from its player page.
  result = FetchJob(stage: stPage,
    page: aheadRoot() / "page-" & $getCurrentProcessId() & "-" & $id & ".html")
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
  reserved.excl j.module.path

proc placed(j: FetchJob) =
  ## The module downloaded: its id and its page's word on it go in its .m2c.
  keepInfo(j.module.path, j.module.id, j.info)
  j.finish()

proc poll*(j: FetchJob): bool =
  ## True once, when it has finished: the module downloaded (module.path),
  ## or failed (error).
  if j == nil or j.reported: return false
  if j.done:  # failed as it started (curl not there), or a step ago
    j.reported = true
    return true
  if j.stage == stUnzip:
    # Each unzip's result kept till its own job polls (a cancelled job's
    # stays unread).
    while true:
      let (ok, got) = unzipResults.tryRecv()
      if not ok: break
      unzipDone[got[0]] = got[1]
    if j.module.path notin unzipDone: return false
    let err = unzipDone[j.module.path]
    unzipDone.del j.module.path
    discard tryRemoveFile(j.partFile)
    if err.len > 0: j.finish(err)
    elif getFileSize(j.module.path) == 0:
      discard tryRemoveFile(j.module.path)
      j.finish("the module came empty")
    else: j.placed()
    j.reported = true
    return true
  if j.p == nil or j.p.running: return false
  let code = j.p.peekExitCode
  j.p.close()
  j.p = nil
  case j.stage
  of stPage, stInfo:
    var html = ""
    if code == 0:
      try: html = readFile(j.page) except IOError: discard
    discard tryRemoveFile(j.page)
    if code != 0:
      j.finish("couldn't reach modarchive.org (curl exit " & $code & ")")
    elif j.stage == stPage:
      let m = parsePlayerPage(html)
      if m.id == 0:
        j.finish("modarchive.org's random page named no module")
        return true
      if j.random and blacklisted(m.id):
        # On the blacklist (Remove and remember): another random one.
        inc j.skipped
        if j.skipped >= BlacklistTries:
          j.finish(&"the random page gave {BlacklistTries} blacklisted songs in a row")
          return true
        j.curl(RandomPage, j.page)
        return false  # a curl that couldn't run: reported on the next poll
      j.module = m
      # Played before, or fetched ahead before: where it's kept.
      let kept = keptAt(m.id)
      if kept.len > 0:
        j.module.path = kept
        let title = readSide(kept).tags.getOrDefault("TITLE")
        if title.len > 0: j.module.title = title[0]
        j.finish()
        return true
      j.stage = stInfo
      j.page = aheadRoot() / "info-" & $getCurrentProcessId() & "-" & $m.id & ".html"
      j.curl(ModulePage & $m.id, j.page)
    else:
      # Its page read (a page that isn't its own leaves it without): the module.
      j.info = parseModulePage(html, j.module.id)
      if j.info.title.len > 0: j.module.title = j.info.title
      j.module.path = freeName(aheadRoot(), j.module.file)
      # Its name taken at once: by this player's other jobs (reserved), and
      # by another player's sharing the cache (the .part there before curl
      # writes it).
      reserved.incl j.module.path
      try: writeFile(j.partFile, "") except IOError: discard
      j.stage = stZip
      j.curl(PlayerZip & $j.module.id, j.partFile)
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
        j.placed()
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
  if j.stage in {stPage, stInfo}: discard tryRemoveFile(j.page)
  elif j.stage != stUnzip:
    discard tryRemoveFile(j.partFile)
    reserved.excl j.module.path  # an unzip under way keeps its name till restart
  j.done = true
  j.error = "cancelled"

proc settle*(m: var Module) =
  ## A module fetched ahead, about to play, goes where played ones are kept:
  ## the folder of the year it was uploaded (its .m2c with it). Should it
  ## not move, it plays from where it is.
  if m.id == 0 or m.path.parentDir != aheadRoot(): return
  m.path = moveKept(m.path, cacheRoot() / yearOf(m.path))

# --- moving the modules older versions kept ------------------------------------------

type
  InfoJob* = ref object
    ## A kept module's page being read (poll), for migrate.
    id*: int
    path*: string      ## the module
    info*: ModuleInfo
    p: Process
    page: string
    failed*: bool      ## the page couldn't be had
    reported: bool

proc fetchInfo*(id: int, path: string): InfoJob =
  ## Reads module `id`'s page (poll).
  result = InfoJob(id: id, path: path,
    page: aheadRoot() / "info-" & $getCurrentProcessId() & "-" & $id & ".html")
  result.p = startCurl(ModulePage & $id, result.page)
  result.failed = result.p == nil

proc poll*(j: InfoJob): bool =
  ## True once, when it has finished (failed, or info read).
  if j == nil or j.reported: return false
  if j.p != nil:
    if j.p.running: return false
    let code = j.p.peekExitCode
    j.p.close()
    j.p = nil
    if code == 0:
      try: j.info = parseModulePage(readFile(j.page), j.id)
      except IOError: j.failed = true
    else: j.failed = true
    discard tryRemoveFile(j.page)
  j.reported = true
  true

proc cancel*(j: InfoJob) =
  if j == nil or j.reported: return
  if j.p != nil:
    try: j.p.terminate(); j.p.close()
    except OSError: discard
    j.p = nil
  discard tryRemoveFile(j.page)
  j.reported = true

proc migrate*(path: string, id: int, info: ModuleInfo): string =
  ## A module kept as older versions kept it, its page read: the id and the
  ## page's word on it go in its .m2c, and it moves to the folder of its
  ## year (cacheRoot()'s: played, or in a playlist). Its new path.
  let dir = path.parentDir
  keepInfo(path, id, info)
  result = moveKept(path, cacheRoot() / yearOf(path))
  if result != path: dropEmpty(dir)

proc prune*(keep: HashSet[string], keepPlayed: bool, limit = KeptBytes) =
  ## The modules beyond `limit` bytes go, the oldest first, but for those in
  ## `keep` (in a playlist, waiting to) and, keepPlayed, every one played
  ## (the ModArchive library lists them).
  var files: seq[tuple[at: Time, path: string, size: int64, kept: bool]]
  var total = 0'i64
  for root in [cacheRoot(), aheadRoot()]:
    if not dirExists(root): continue
    var dirs = @[root]
    for kind, dir in walkDir(root):
      if kind == pcDir and dir.extractFilename != sideDir(): dirs.add dir
    for dir in dirs:
      for f in modulesIn(dir):
        var size = try: getFileSize(f) except OSError: 0'i64
        if fileExists(f.sidePath):
          size += (try: getFileSize(f.sidePath) except OSError: 0'i64)
        total += size
        let at = try: getLastModificationTime(f) except OSError: Time()
        files.add (at, f, size, f in keep or (keepPlayed and root == cacheRoot()))
  if total <= limit: return
  files.sort(proc (x, y: auto): int = cmp(x.at, y.at))
  for f in files:
    if total <= limit: break
    if f.kept: continue
    forget(f.path)
    total -= f.size
