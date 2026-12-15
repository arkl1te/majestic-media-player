## View > Plugins...'s side of the web and of the disk. The plugin index
## (plugin-index.json in the player's repository: each plugin's id, name,
## description and GitHub repository) lists what can be installed; each
## plugin's latest release gives its version, its zip for this system and
## the checksum GitHub publishes for it, and the manifest at the release's
## tag the interface it was built for. Installing downloads that zip,
## checks it, unpacks it into the user's plugins folder (pluginload's
## userPluginDir, one folder each); removing deletes that folder. No release
## of the player comes with plugins: they're installed from here.
##
## A plugin the player has loaded (every one it found as it started) can't
## be swapped or dropped while it runs: its update is unpacked beside it as
## <id>.new/, its removal marked by an <id>.remove file, and applyStaged
## carries them out as the player starts, before it looks for plugins. A
## plugin installed for the first time is in place at once (the app loads
## it then).
##
## Everything here runs on the main thread: curl fetches, polled
## (pollCatalog, pollInstall), as the updater does. Each lookup's HTTP status
## is read from its headers: a release missing (404) isn't GitHub refusing
## because its limit on lookups was reached (60 an hour for an address,
## shared on networks behind one, and on CI's machines), which is said with
## the time it ends. MMP_PLUGIN_INDEX, MMP_GITHUB_API and MMP_GITHUB_RAW stand
## in for the index and GitHub's addresses (test kits: file:// URLs);
## MMP_GITHUB_TOKEN, a GitHub token sent with GitHub's API lookups, raises
## that limit (CI: the workflow's own).

import std/[os, osproc, json, strutils, sequtils, times]
import zippy/ziparchives
import crunchy/sha256
import pluginload

const
  IndexUrl = "https://raw.githubusercontent.com/arkl1te/majestic-media-player/main/plugin-index.json"
  GithubApi = "https://api.github.com"
  GithubRaw = "https://raw.githubusercontent.com"
  AssetSuffix = when defined(windows): "-windows-x64.zip" else: "-linux-x86_64.zip"
  SystemName = when defined(windows): "Windows" else: "Linux"

type
  Remote* = object
    ## A plugin the index lists, as its latest release has it.
    id*, name*, description*, repo*: string
    version*: string     ## the latest release's ("" not known)
    api*: string         ## the interface it was built for
    tag: string
    url: string          ## its zip for this system
    sha256: string       ## the zip's, as GitHub publishes it (lowercase hex)
    note*: string        ## why it can't be installed; "" when it can
    looking*: bool       ## its release still being looked up

  Fetch = object
    ## A curl at work, writing to `file`, its response's headers to `headers`.
    p: Process
    file, headers: string
    what: string         ## "index", "release", "manifest"
    id: string

  Catalog* = ref object
    ## What the index offers, looked up (startCatalog, pollCatalog).
    remotes*: seq[Remote]
    error*: string       ## why the index couldn't be had ("" when it could)
    fetches: seq[Fetch]
    started*: float      ## when it was asked for (epochTime)

  Installed* = object
    id*, name*: string
    staged*: bool        ## an update waiting for the next start

  Install* = ref object
    ## Plugins being downloaded and installed, one after the other.
    queue: seq[Remote]
    cur*: Remote          ## the one at work
    downloading*: bool
    p: Process
    zip: string
    loaded: seq[string]   ## the ids the player has loaded: their updates wait
    done*: seq[Installed] ## installed (in place, or staged)
    errors*: seq[string]  ## what went wrong, a line each

proc cacheDir(): string = getCacheDir("majestic-media-player") / "plugins"

proc stripV(v: string): string = v.strip.strip(trailing = false, chars = {'v', 'V'})

proc newerVersion*(a, b: string): bool =
  ## Whether version a ("0.2.0", "v0.2.0") is later than b.
  let x = a.stripV.split('.')
  let y = b.stripV.split('.')
  for i in 0 ..< max(x.len, y.len):
    let p = (if i < x.len: (try: parseInt(x[i]) except ValueError: 0) else: 0)
    let q = (if i < y.len: (try: parseInt(y[i]) except ValueError: 0) else: 0)
    if p != q: return p > q
  false

# --- fetching ---------------------------------------------------------------------

proc tokenHeader(): string =
  ## A file holding the Authorization header for MMP_GITHUB_TOKEN (readable
  ## by the user alone: curl reads it with -H @file, so the token never shows
  ## in the list of processes); "" without one.
  let token = getEnv("MMP_GITHUB_TOKEN")
  if token.len == 0: return
  result = cacheDir() / "github-token.header"
  try:
    writeFile(result, "Authorization: Bearer " & token & "\n")
    setFilePermissions(result, {fpUserRead, fpUserWrite})
  except IOError, OSError: result = ""

proc fetch(c: Catalog, what, id, url: string, api = false) =
  ## curl fetching url into a file of its own, its headers into another,
  ## polled by pollCatalog. No -f: the status is read from the headers.
  createDir(cacheDir())
  let file = cacheDir() / (what & "-" & (if id.len > 0: id else: "all") & ".json")
  let headers = file & ".headers"
  removeFile(file)
  removeFile(headers)
  var args = @["-sSL", "--max-time", "20", "-o", file, "-D", headers]
  if api:
    args.add ["-H", "Accept: application/vnd.github+json"]
    let auth = tokenHeader()
    if auth.len > 0: args.add ["-H", "@" & auth]
  args.add url
  try:
    let p = startProcess("curl", args = args, options = {poUsePath, poStdErrToStdOut, poDaemon})
    c.fetches.add Fetch(p: p, file: file, headers: headers, what: what, id: id)
  except OSError as e:
    if what == "index": c.error = "curl couldn't be run: " & e.msg
    else:
      for r in c.remotes.mitems:
        if r.id == id: (r.note, r.looking) = ("curl couldn't be run", false)

proc startCatalog*(): Catalog =
  ## Looks the index up, then each plugin's latest release (pollCatalog).
  result = Catalog(started: epochTime())
  result.fetch("index", "", getEnv("MMP_PLUGIN_INDEX", IndexUrl))

proc fetching*(c: Catalog): bool = c != nil and c.fetches.len > 0

proc remote(c: Catalog, id: string): ptr Remote =
  for r in c.remotes.mitems:
    if r.id == id: return r.addr

proc readJson(file: string): JsonNode =
  try: parseFile(file) except CatchableError: nil

type Status = object
  code: int        ## the last response's (after redirects); 0: none (a file:// URL)
  limited: bool    ## GitHub's limit on lookups reached
  reset: float     ## when that ends (seconds since 1970; 0 unknown)

proc readStatus(file: string): Status =
  ## The HTTP status of a response from its headers (curl -D: one block per
  ## response, redirects first).
  let text = try: readFile(file) except IOError: ""
  for line in text.splitLines:
    let l = line.strip
    if l.startsWith("HTTP/"):
      result = Status()
      let parts = l.splitWhitespace
      if parts.len > 1: result.code = (try: parseInt(parts[1]) except ValueError: 0)
    elif l.toLowerAscii.startsWith("x-ratelimit-remaining:"):
      result.limited = l.split(':', 1)[1].strip == "0"
    elif l.toLowerAscii.startsWith("x-ratelimit-reset:"):
      result.reset = (try: parseFloat(l.split(':', 1)[1].strip) except ValueError: 0)
  if result.code == 429: result.limited = true
  if result.code notin [403, 429]: result.limited = false

proc refusal(st: Status): string =
  ## Why a lookup was refused: GitHub's limit (and when it ends), else the status.
  if st.limited:
    "GitHub's limit on lookups was reached" &
      (if st.reset > 0: "; try again after " & fromUnix(st.reset.int64).local.format("HH:mm") else: "; try again later")
  else: "HTTP " & $st.code

proc onIndex(c: Catalog, j: JsonNode) =
  if j == nil or j{"plugins"}.kind != JArray:
    c.error = "The plugin index couldn't be read"
    return
  for e in j{"plugins"}.getElems:
    let r = Remote(id: e{"id"}.getStr, name: e{"name"}.getStr, description: e{"description"}.getStr,
      repo: e{"repo"}.getStr, looking: true)
    if r.id.len == 0 or r.repo.len == 0 or c.remote(r.id) != nil: continue
    c.remotes.add r
    c.fetch("release", r.id, getEnv("MMP_GITHUB_API", GithubApi) & "/repos/" & r.repo & "/releases/latest",
      api = true)

proc onRelease(c: Catalog, r: ptr Remote, j: JsonNode) =
  if j == nil or j{"tag_name"}.getStr.len == 0:
    (r.note, r.looking) = ("Its release couldn't be read", false)
    return
  r.tag = j{"tag_name"}.getStr
  r.version = r.tag.stripV
  for a in j{"assets"}.getElems:
    if a{"name"}.getStr.endsWith(AssetSuffix):
      r.url = a{"browser_download_url"}.getStr
      let d = a{"digest"}.getStr
      if d.startsWith("sha256:"): r.sha256 = d[7 .. ^1].toLowerAscii
  if r.url.len == 0:
    (r.note, r.looking) = ("No build for " & SystemName & " yet", false)
  elif r.sha256.len != 64:
    (r.note, r.looking) = ("Its release has no checksum to check the download against", false)
  else:
    c.fetch("manifest", r.id, getEnv("MMP_GITHUB_RAW", GithubRaw) & "/" & r.repo & "/" & r.tag & "/manifest.json")

proc onManifest(c: Catalog, r: ptr Remote, j: JsonNode) =
  r.looking = false
  if j == nil:
    r.note = "Its manifest couldn't be read"
    return
  if j{"id"}.getStr != r.id:
    r.note = "Its release is of another plugin (" & j{"id"}.getStr & ")"
    return
  if j{"name"}.getStr.len > 0: r.name = j{"name"}.getStr
  if j{"description"}.getStr.len > 0: r.description = j{"description"}.getStr
  r.api = j{"api"}.getStr
  if not apiCompatible(r.api):
    r.note = "Built for plugin interface " & r.api & "; this player's is " & ApiVersion

proc pollCatalog*(c: Catalog): bool =
  ## Takes in what's been fetched; true when anything changed.
  if c == nil: return
  var i = 0
  while i < c.fetches.len:
    let f = c.fetches[i]
    let code = f.p.peekExitCode
    if code == -1:
      inc i
      continue
    f.p.close()
    c.fetches.delete(i)
    result = true
    # curl failing (no network, a file:// URL with no file): its exit code;
    # else the response's status: 200 (or none: a file), 404, or a refusal.
    let st = if code == 0: readStatus(f.headers) else: Status()
    let ok = code == 0 and st.code in [0, 200]
    let j = if ok: readJson(f.file) else: nil
    removeFile(f.file)
    removeFile(f.headers)
    let why = if code != 0: "curl exit " & $code else: st.refusal
    case f.what
    of "index":
      if ok: c.onIndex(j)
      elif code == 0 and st.code == 404: c.error = "The plugin index wasn't found (HTTP 404)"
      elif st.limited: c.error = "The plugin index couldn't be looked up: " & why
      else: c.error = "The plugin index couldn't be reached (" & why & ")"
    of "release":
      let r = c.remote(f.id)
      if r == nil: discard
      elif ok: c.onRelease(r, j)
      elif code == 0 and st.code == 404: (r.note, r.looking) = ("No release yet", false)
      elif st.limited: (r.note, r.looking) = (why, false)
      else: (r.note, r.looking) = ("Its release couldn't be reached (" & why & ")", false)
    of "manifest":
      let r = c.remote(f.id)
      if r == nil: discard
      elif ok: c.onManifest(r, j)
      elif st.limited: (r.note, r.looking) = (why, false)
      else: (r.note, r.looking) = ("Its manifest couldn't be reached (" & why & ")", false)
  # The token's header file, once nothing needs it: no secret left on disk.
  if result and c.fetches.len == 0: removeFile(cacheDir() / "github-token.header")

proc installable*(r: Remote): bool = not r.looking and r.note.len == 0 and r.version.len > 0

proc find*(c: Catalog, id: string): Remote =
  ## The index's entry for a plugin; one with no id when it has none.
  if c == nil: return
  for r in c.remotes:
    if r.id == id: return r

# --- the user's plugins folder --------------------------------------------------------

proc pending*(id: string): string =
  ## What waits for the next start: "update", "remove" or "".
  let d = userPluginDir()
  if fileExists(d / id & ".remove"): "remove"
  elif dirExists(d / id & ".new"): "update"
  else: ""

proc inUserDir*(dir: string): bool =
  ## Whether a plugin's folder is in the user's plugins folder (the ones
  ## View > Plugins... can remove).
  dir.normalizedPath.parentDir == userPluginDir().normalizedPath

proc applyStaged*(): seq[string] =
  ## As the player starts, before it looks for plugins: removals and updates
  ## left for this start carried out, and unpacking left half done cleared.
  ## What it did or couldn't, a line each.
  let d = userPluginDir()
  if not dirExists(d): return
  var entries: seq[(PathComponent, string)]
  for kind, p in walkDir(d): entries.add (kind, p)
  for (kind, p) in entries:
    let name = p.extractFilename
    try:
      if kind == pcFile and name.endsWith(".remove"):
        let id = name[0 ..< ^7]
        removeDir(d / id)
        removeDir(d / id & ".new")
        removeFile(p)
        result.add "removed " & id
      elif kind == pcDir and name.endsWith(".tmp"):
        removeDir(p)
    except OSError as e:
      result.add "couldn't remove " & name & ": " & e.msg
  for (kind, p) in entries:
    let name = p.extractFilename
    if kind != pcDir or not name.endsWith(".new") or not dirExists(p): continue
    let id = name[0 ..< ^4]
    try:
      removeDir(d / id)
      moveDir(p, d / id)
      result.add "updated " & id
    except OSError as e:
      result.add "couldn't update " & id & ": " & e.msg

proc removePlugin*(id: string, loaded: bool): tuple[staged: bool, error: string] =
  ## Removes a plugin from the user's plugins folder: at once, or (loaded)
  ## at the next start; an update waiting for it goes too.
  let d = userPluginDir()
  try:
    removeDir(d / id & ".new")
    if loaded:
      writeFile(d / id & ".remove", "")
      result.staged = true
    else:
      removeDir(d / id)
  except IOError, OSError:
    result.error = getCurrentExceptionMsg()

# --- installing --------------------------------------------------------------------------

proc hexOf(b: array[32, uint8]): string =
  for x in b: result.add x.toHex(2).toLowerAscii

proc startDownload(j: Install) =
  ## The next one in the queue downloading; one curl can't start for, skipped.
  j.downloading = false
  while j.queue.len > 0 and not j.downloading:
    j.cur = j.queue[0]
    j.queue.delete(0)
    createDir(cacheDir())
    j.zip = cacheDir() / j.cur.id & ".zip"
    removeFile(j.zip)
    try:
      j.p = startProcess("curl", args = ["-fsSL", "--max-time", "300", "-o", j.zip, j.cur.url],
        options = {poUsePath, poStdErrToStdOut, poDaemon})
      j.downloading = true
    except OSError as e:
      j.errors.add j.cur.name & ": curl couldn't be run (" & e.msg & ")"

proc startInstall*(rs: seq[Remote], loaded: seq[string]): Install =
  ## Downloads and installs each, one after the other (pollInstall): those
  ## in `loaded` (the player runs them) staged for the next start.
  result = Install(queue: rs.filterIt(it.installable), loaded: loaded)
  result.startDownload()

proc running*(j: Install): bool = j != nil and (j.downloading or j.queue.len > 0)

proc waiting*(j: Install): seq[string] =
  ## The ids still to be downloaded, after the one at work.
  if j != nil:
    for r in j.queue: result.add r.id

proc unpack(j: Install): string =
  ## The zip downloaded, checked and put in place; why not, else "".
  let r = j.cur
  let data = try: readFile(j.zip) except IOError: return "the download couldn't be read"
  if hexOf(sha256(data)) != r.sha256:
    return "the download doesn't match its checksum: not installed"
  let d = userPluginDir()
  let tmp = d / r.id & ".tmp"
  try:
    createDir(d)
    removeDir(tmp)
    extractAll(j.zip, tmp)
  except CatchableError as e:
    removeDir(tmp)
    return "the download couldn't be unpacked (" & e.msg & ")"
  # The zip holds the plugin's folder, <id>/: its manifest, its library.
  let src = tmp / r.id
  let m = try: parseFile(src / "manifest.json") except CatchableError: nil
  if m == nil or m{"id"}.getStr != r.id or not apiCompatible(m{"api"}.getStr):
    removeDir(tmp)
    return "the download isn't a plugin this player can load"
  try:
    removeFile(d / r.id & ".remove")
    if r.id in j.loaded:
      removeDir(d / r.id & ".new")
      moveDir(src, d / r.id & ".new")
      j.done.add Installed(id: r.id, name: r.name, staged: true)
    else:
      removeDir(d / r.id)
      moveDir(src, d / r.id)
      j.done.add Installed(id: r.id, name: r.name)
  except OSError as e:
    result = "it couldn't be put in place (" & e.msg & ")"
  removeDir(tmp)

proc pollInstall*(j: Install): bool =
  ## Goes on with the downloads; true when anything changed.
  if j == nil or not j.downloading: return
  let code = j.p.peekExitCode
  if code == -1: return
  j.p.close()
  j.downloading = false
  result = true
  if code != 0:
    j.errors.add j.cur.name & ": the download failed (curl exit " & $code & ")"
  else:
    let why = j.unpack()
    if why.len > 0: j.errors.add j.cur.name & ": " & why
  removeFile(j.zip)
  j.startDownload()
