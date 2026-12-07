## XDG side of assoc.nim (included there): associations live in the
## mimeapps.list in the user's config directory, per MIME type, so extensions
## sharing one (mp4, m4v, f4v) move together.

import std/[strutils, tables, sequtils, osproc, strformat]

const DesktopId* = "majestic-media-player.desktop"

const
  DefaultSection = "[Default Applications]"
  AddedSection = "[Added Associations]"

proc mimeappsPath(): string = getConfigDir() / "mimeapps.list"

# Types the MIME database lacks (game audio's, most of them) can't be anyone's
# default: with Show all types, they get the player's own, audio/x-majestic-<ext>,
# put in the user's MIME database (a package of the player's) while associated.
const OwnMimeMark = "/x-majestic-"

proc isOwnMime(m: string): bool = OwnMimeMark in m

proc ownMime(ext: string, video: bool): string =
  (if video: "video" else: "audio") & OwnMimeMark & ext

proc mimeHome(): string = getEnv("XDG_DATA_HOME", getHomeDir() / ".local/share") / "mime"

proc ownPackagePath(): string = mimeHome() / "packages" / "majestic-media-player.xml"

proc readOwnTypes(): seq[tuple[mime, ext: string]] =
  ## The types in the player's package, one per line as writeOwnTypes puts them.
  let path = ownPackagePath()
  if not fileExists(path): return
  try:
    for l in readFile(path).splitLines:
      let a = l.find("type=\"")
      let b = l.find("pattern=\"*.")
      if a < 0 or b < 0: continue
      let (ae, be) = (l.find('"', a + 6), l.find('"', b + 11))
      if ae > 0 and be > 0: result.add (l[a + 6 ..< ae], l[b + 11 ..< be])
  except IOError: discard

proc writeOwnTypes(types: seq[tuple[mime, ext: string]]): string =
  ## Rewrites the player's package (removed when empty) and rebuilds the
  ## user's MIME database from it. Returns an error, or "".
  let path = ownPackagePath()
  try:
    if types.len == 0:
      if fileExists(path): removeFile(path)
    else:
      var x = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n" &
        "<!-- Majestic Media Player's own types, for files the MIME database has none for, " &
        "made default in Options > Formats (Show all types). -->\n" &
        "<mime-info xmlns=\"http://www.freedesktop.org/standards/shared-mime-info\">\n"
      for (mime, ext) in types:
        let kind = mime.split('/')[0]
        x.add &"  <mime-type type=\"{mime}\"><comment>{ext.toUpperAscii} {kind}</comment>" &
          &"<generic-icon name=\"{kind}-x-generic\"/><glob pattern=\"*.{ext}\"/></mime-type>\n"
      x.add "</mime-info>\n"
      createDir(path.parentDir)
      writeFile(path & ".majestic-tmp", x)
      moveFile(path & ".majestic-tmp", path)
  except CatchableError as e:
    return e.msg
  try:
    let (output, code) = execCmdEx(quoteShellCommand(["update-mime-database", mimeHome()]))
    if code != 0: return "update-mime-database failed: " & output.strip
  except OSError:
    return "update-mime-database (shared-mime-info) is missing"

proc dataDirs(): seq[string] =
  result.add getEnv("XDG_DATA_HOME", getHomeDir() / ".local/share")
  for d in getEnv("XDG_DATA_DIRS", "/usr/local/share:/usr/share").split(':'):
    if d.len > 0: result.add d

proc extensionMimes(): Table[string, seq[string]] =
  ## ext -> MIME types, from shared-mime-info's globs2 ("weight:type:glob").
  ## Text types are skipped (*.ts is also Qt Linguist, *.dts device trees).
  for dir in dataDirs():
    let path = dir / "mime" / "globs2"
    if not fileExists(path): continue
    for line in lines(path):
      if line.startsWith("#"): continue
      let parts = line.split(':')
      if parts.len < 3 or not parts[2].startsWith("*."): continue
      let (mime, ext) = (parts[1], parts[2][2 .. ^1].toLowerAscii)
      if mime.startsWith("text/"): continue
      let known = result.getOrDefault(ext)
      if mime notin known: result.mgetOrPut(ext, @[]).add mime

proc readLines(path: string): seq[string] =
  if fileExists(path):
    try: result = readFile(path).splitLines
    except IOError: discard
  while result.len > 0 and result[^1].len == 0: result.setLen(result.len - 1)

proc sectionRange(lines: seq[string], section: string): (int, int) =
  ## Index of the section header and one past its last line; (-1, -1) if absent.
  for i, l in lines:
    if l.strip == section:
      var j = i + 1
      while j < lines.len and not lines[j].strip.startsWith("["): inc j
      return (i, j)
  (-1, -1)

proc entries(lines: seq[string], section, key: string): seq[string] =
  let (a, b) = lines.sectionRange(section)
  for i in a + 1 ..< b:
    let l = lines[i]
    let eq = l.find('=')
    if eq > 0 and l[0 ..< eq].strip == key:
      for e in l[eq + 1 .. ^1].split(';'):
        if e.strip.len > 0: result.add e.strip

proc setEntries(lines: var seq[string], section, key: string, values: seq[string]) =
  ## Replaces key's value list; an empty list removes the key.
  var (a, b) = lines.sectionRange(section)
  if a < 0:
    if values.len == 0: return
    if lines.len > 0: lines.add ""
    lines.add section
    (a, b) = (lines.high, lines.len)
  for i in a + 1 ..< b:
    let eq = lines[i].find('=')
    if eq > 0 and lines[i][0 ..< eq].strip == key:
      if values.len == 0: lines.delete(i)
      else: lines[i] = key & "=" & values.join(";") & ";"
      return
  if values.len > 0:
    # After the section's last entry, before any blank lines that separate it.
    var at = b
    while at > a + 1 and lines[at - 1].strip.len == 0: dec at
    lines.insert(key & "=" & values.join(";") & ";", at)

proc updateRegistration*() =
  ## Nothing to bring up to date: the .desktop entry already takes many files.
  discard

proc loadAssocItems*(all = false, builtIn = false): seq[AssocItem] =
  ## `all`: every type the player opens (Show all types), not only the usual,
  ## those the MIME database lacks given the player's own; without it, those
  ## are left out (nothing to associate). A type of a plugin turned off only
  ## while it opens here. `builtIn`: no plugin's types (assocExtensions).
  let mimes = extensionMimes()
  let lines = readLines(mimeappsPath())
  for (ext, video, extra, keptBy) in assocExtensions(all, builtIn):
    var m = mimes.getOrDefault(ext)
    # *.mod is also application/x-object (compiled objects): only the
    # music types, so associating a module doesn't take .o files along.
    # The other types Show all adds alike: only media types.
    if ext in AssocTrackerExtensions: m.keepItIf(it.startsWith("audio/"))
    elif extra: m.keepItIf(it.startsWith("audio/") or it.startsWith("video/"))
    let own = m.anyIt(it.isOwnMime)
    var it = AssocItem(ext: ext, mimes: m, video: video, extra: extra, own: own, keptBy: keptBy)
    if m.len == 0:
      # A plugin's turned off: without a MIME type, its own isn't there,
      # so it doesn't open here.
      if not all or keptBy.len > 0: continue
      (it.mimes, it.own) = (@[ownMime(ext, video)], true)
    it.current = true
    for m in it.mimes:
      let d = lines.entries(DefaultSection, m)
      if d.len == 0 or d[0] != DesktopId: it.current = false
    if keptBy.len > 0 and not it.current: continue
    it.checked = it.current
    result.add it
  result.sort(proc (x, y: AssocItem): int = cmp(x.ext, y.ext))

proc applyAssociations*(items: var seq[AssocItem]): string =
  ## Writes the checked state to mimeapps.list. Checked types get the player
  ## first in their default list; unchecked ones lose it, so the previous
  ## default (kept after it) takes over again. Returns an error, or "".
  let path = mimeappsPath()
  var lines = readLines(path)
  # An AppImage has no launcher entry for the defaults to name until it makes one.
  for it in items:
    if it.checked and not it.current:
      let err = integrate()
      if err.len > 0: return err
      break
  # The player's own types: registered while checked, gone when not.
  let before = readOwnTypes()
  var own = before
  for it in items:
    if not it.own: continue
    for m in it.mimes:
      if m.isOwnMime:
        own.keepItIf(it.mime != m)
        if it.checked: own.add (m, it.ext)
  own.sort(proc (x, y: tuple[mime, ext: string]): int = cmp(x.mime, y.mime))
  if own != before:
    let err = writeOwnTypes(own)
    if err.len > 0: return err
  for it in items:
    if it.checked == it.current: continue
    for m in it.mimes:
      var d = lines.entries(DefaultSection, m)
      let i = d.find(DesktopId)
      if i >= 0: d.delete(i)
      if it.checked:
        d.insert(DesktopId, 0)
        var added = lines.entries(AddedSection, m)
        if DesktopId notin added:
          added.insert(DesktopId, 0)
          lines.setEntries(AddedSection, m, added)
      elif m.isOwnMime:
        # The type itself is gone: nothing of it is left behind.
        var added = lines.entries(AddedSection, m)
        added.keepItIf(it != DesktopId)
        lines.setEntries(AddedSection, m, added)
      lines.setEntries(DefaultSection, m, d)
  try:
    createDir(path.parentDir)
    let tmp = path & ".majestic-tmp"
    writeFile(tmp, lines.join("\n") & "\n")
    moveFile(tmp, path)
  except CatchableError as e:
    return e.msg
  for it in items.mitems: it.current = it.checked

proc userOverrides*(items: seq[AssocItem]): seq[string] =
  ## Nothing outranks mimeapps.list's defaults (see the Windows version).
  discard
