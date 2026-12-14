## Options window: a tree of pages on the left (drawn like a classic Windows
## tree view) and the selected page on the right. Edits apply to the config
## live; the caller snapshots it beforehand so Cancel can undo them.

import std/[os, strutils, sequtils, strformat, math, tables, times, algorithm, json]
import silky, vmath, bumpy, chroma, pixie
import ui, theme, config, assoc, keymap, websave, mediainfo, screenpick, fontlist, gpumem, library
import globalkeys, plugins, hostapi
from decoders import nil

type
  OptionsPage* = enum
    opPlayer = "Player"
    opInterface = "Interface"
    opPlaylists = "Playlists"
    opFormats = "Formats"
    opPaths = "Paths"
    opKeys = "Keys"
    opPlayback = "Playback"
    opOnline = "Online"
    opWeb = "Media Cache"
    opAudioFiles = "Audio Files"
    opCovers = "Covers"
    opVisualizer = "Visualizer"
    opReplayGain = "ReplayGain"
    opSubtitles = "Subtitles"
    opSubStyle = "Default"
    opLibraries = "Libraries"
    opMisc = "Miscellaneous"
    opSystem = "System"
    opPlugin1, opPlugin2, opPlugin3, opPlugin4  ## the plugins' pages (pluginPages)

  OptionsAction* = enum
    oaNone, oaOk, oaCancel

  PathRequest* = enum
    ## Paths page buttons the caller carries out (file dialogs, file manager).
    prNone, prBrowseScreenshots, prBrowseOpen, prShowSettings,
    prBrowseWeb, prOpenWebDir, prClearWeb, prDeleteWeb, prBrowseMkvpropedit, prBrowseYtdlp,
    prBrowseSoundFont, prDesktopKeys,
    prLibAddFolder, prLibAddFiles, prLibChange, prLibCustom, prLibContext, prWebContext

  ItemMove* = enum
    ## Options > Libraries: where a folder or file of the list goes.
    imTop, imUp, imDown, imBottom

  PathInfo* = tuple
    ## What the caller knows of a library path: whether it was found, and
    ## whether it's a file.
    state: RootState
    isFile: bool

  WebInfo* = object
    ## Playback > Media Cache: the cached links, filled in by the caller.
    dir*: string
    used*, free*, total*: int64  ## bytes the folder takes, left on its disk, the disk's size (-1: unknown)
    items*: seq[WebItem]

  OptionsDialog* = ref object
    page*: OptionsPage
    expanded: set[OptionsPage]  ## tree nodes showing their children
    fit*: array[OptionsPage, tuple[content, room: float32]]  ## each page's height as last
                                ## drawn and the height it has (pages never scroll: content <= room)
    overflowed: set[OptionsPage]  ## pages already reported taller than their room
    assoc: seq[AssocItem]
    assocLoaded: bool
    assocAll: bool              ## assoc lists every type (Show all types)
    assocBuiltIn: bool          ## assoc lists no plugin's types (Built-in only)
    search: string
    listScroll: float32
    listGrab: (float32, float32)  ## Formats list: pointer y and scroll as its thumb drag began
    listCursor: int             ## Formats list row moved with the keyboard
    status: string              ## Formats page: outcome of the last Apply
    assocApplied*: bool         ## associations were written; the caller clears it
    request*: PathRequest       ## Paths page button pressed; the caller clears it
    keySearch: string
    keyScroll: float32
    keySel: KeyAction           ## Keys page: selected command (when selAdded < 0)
    selAdded: int = -1          ## the added key selected (cfg.addedKeys' index), -1 for a command
    capturing: bool             ## Keys page: waiting for the selected row's new key
    capSlot: int                ## which of the command's keys that replaces; -1 adds one
    capAfter: int = -1          ## the added key to wait for a key for, from the next frame
    keyTaken: bool              ## a key went to the capture this frame
    keyNote: string             ## Keys page: outcome of the last change
    noteFor: KeyAction          ## the command keyNote is about; shown while it's selected
    noteAdded: int = -1         ## or the added key it's about
    cmdEdit: int = -1           ## the added key whose command is being picked (typed in its cell)
    cmdQuery: string            ## what's typed there
    cmdHi: int                  ## the command lit in the list under it
    cmdTop: int                 ## the list's first row shown
    cmdAt: Rect                 ## the cell, where the list hangs
    keyReveal: bool             ## scroll the selected command into view
    web*: WebInfo               ## Media Cache page; the caller refreshes it
    webPicked*: seq[string]     ## Media Cache page: links checked in the list
    webScroll: float32
    webCtx*: seq[string]        ## Media Cache page: the links its context menu acts on,
                                ## the one right-clicked first (prWebContext)
    confirmClear: bool          ## Media Cache page: Clear pressed once, asking again
    picker: string              ## Subtitles page: color row whose picker is open
    pickAt: Rect                ## that row's swatch, where the picker hangs
    pickH, pickS, pickV: float  ## the picker's color, 0..1 (hue kept while it's gray)
    pickFrom: string            ## the color it opened with (Esc goes back to it)
    pickHex: string             ## the picked color, for the row to take
    pickNew: bool               ## pickHex changed since the row last took it
    pickClose: bool             ## close once the row took pickHex
    pickDrag: int               ## 1: dragging in the square, 2: on the hue bar
    screenPicking: bool         ## the desktop is letting the user pick a color on screen
    screenNote: string          ## why picking on screen failed; "" while it may work
    fonts: seq[string]          ## Subtitles > Default: the installed font families
    fontsLoaded: bool
    fontOpen: bool              ## the Font row's list is showing
    fontQuery: string           ## what the list is narrowed to ("" = every font)
    fontHi: int                 ## the list's highlighted row, -1 when none
    fontTop: int                ## its first visible row
    fontAt: Rect                ## the Font field and its arrow, where the list hangs
    groupOpen: bool             ## Playlists: the Grouping pattern's list of kept patterns is showing
    groupHi: int                ## its highlighted row
    groupAt: Rect               ## the field and its arrow, where the list hangs
    find*: string               ## the search bar above both columns; "" when not searching
    libSel*: int                ## Libraries: the library selected
    libItem*: int               ## its folder or file selected, -1 when none
    libScroll, libItemScroll: float32
    libRenaming: bool           ## the selected library's name is being typed
    libRenameText: string
    libRenameNote: string       ## why the typed name can't be used
    libReveal: bool             ## scroll the selected folder or file into view
    ctxPos*: Vec2               ## where a context menu was asked for (prLibContext, prWebContext)
    pathInfo*: proc (path: string): PathInfo  ## set by the caller
    globalInfo*: proc (act: KeyAction, k: KeyCombo): tuple[known: bool,
      state: GlobalKeyState, trigger: string]  ## how a global key fares; set by the caller
    canConfigureGlobal*: bool   ## the desktop can show its settings for global keys
    pluginOn*: proc (id: string): bool  ## a plugin is turned on (its page shown); set by the caller
    findScroll: float32         ## the search results' scroll

  Pane = object
    ## Layout cursor for a page.
    x, y, w: float32
    started: bool               ## a group header was placed already
    find: seq[string]           ## search words, lower case; empty when not searching
    page: OptionsPage           ## while searching: the page being gone through,
    title: string               ## its group being gone through,
    header: bool                ## whether that group's header was drawn,
    shown: bool                 ## whether the last row was
    jump: bool                  ## a result was clicked: open jumpTo, leaving the search
    jumpTo: OptionsPage
    hits: array[OptionsPage, int]  ## while searching: the rows each page matched

const
  BuiltTree = [(opPlayer, 0), (opInterface, 1), (opPlaylists, 1), (opFormats, 1), (opPaths, 1), (opKeys, 1), (opPlayback, 0),
               (opOnline, 1), (opWeb, 1), (opAudioFiles, 1), (opCovers, 1),
               (opVisualizer, 1), (opReplayGain, 1), (opSubtitles, 0),
               (opSubStyle, 1), (opLibraries, 0), (opMisc, 0), (opSystem, 0)]
    ## The player's own pages; the plugins' go in where they say (tree).
  Parents = {opPlayer, opPlayback, opSubtitles}
  TreeWidth = 180'f32
  TreeRow = 22'f32
  TreeIndent = 16'f32
  Row = 28'f32                  ## height of one option line
  LabelW = 210'f32              ## label column for numbers and text inputs

proc newOptionsDialog*(): OptionsDialog = OptionsDialog(expanded: Parents)

# --- the plugins' pages ----------------------------------------------------------
# A plugin's page (hostapi's PluginOptions) takes a slot of OptionsPage, its
# rows drawn by pluginPage from the plugin's items, its values the plugin's
# settings (Config.pluginSettings).

type PluginPage = object
  id: string                  ## the plugin's; "" for a slot not taken
  options: PluginOptions
  under, after: OptionsPage   ## where it goes in the tree; after == under: first

var pluginPages: array[opPlugin1 .. opPlugin4, PluginPage]

proc pageNamed(title: string): (bool, OptionsPage) =
  for (q, _) in BuiltTree:
    if $q == title: return (true, q)

proc setPluginPage*(id: string, o: PluginOptions) =
  ## A plugin's page, in the next free slot, as the plugins load.
  if o.items == nil: return
  let (hasUnder, under) = pageNamed(o.under)
  if not hasUnder: return
  let (hasAfter, after) = pageNamed(o.after)
  for slot in opPlugin1 .. opPlugin4:
    if pluginPages[slot].id.len == 0:
      pluginPages[slot] = PluginPage(id: id, options: o, under: under,
        after: if hasAfter: after else: under)
      return

proc title*(p: OptionsPage): string =
  ## Its name in the tree: a plugin's page's its own.
  if p in opPlugin1 .. opPlugin4: pluginPages[p].options.title else: $p

proc tree(): seq[(OptionsPage, int)] =
  ## The tree's pages in order, at their level: the plugins' after the page
  ## they follow (or first under the one they hang under).
  for (q, level) in BuiltTree:
    result.add (q, level)
    for slot in opPlugin1 .. opPlugin4:
      if pluginPages[slot].id.len > 0 and pluginPages[slot].after == q: result.add (slot, 1)

proc pagesInOrder*(): seq[OptionsPage] =
  ## Every page in the tree's order, the plugins' among them (on or off).
  for (q, _) in tree(): result.add q

proc parentOf(p: OptionsPage): OptionsPage =
  ## The tree node p hangs off; p itself for a top-level node.
  result = p
  for (q, level) in tree():
    if q == p: return
    if level == 0: result = q

proc opened*(d: OptionsDialog, ui: Ui) =
  ## The window is being shown: re-read associations, start at the top.
  d.assocLoaded = false
  d.status = ""
  d.keyNote = ""
  d.capturing = false
  d.cmdEdit = -1
  d.capAfter = -1
  d.confirmClear = false
  d.picker = ""
  d.fontOpen = false
  d.groupOpen = false
  d.find = ""
  ui.navId = "o-tree"
  ui.navVisible = false

proc searching*(d: OptionsDialog): bool =
  ## Whether the search bar holds something (Esc empties it first).
  d.find.len > 0

proc selectPage*(d: OptionsDialog, ui: Ui, p: OptionsPage) =
  if p == d.page: return
  d.page = p
  d.capturing = false
  d.cmdEdit = -1
  d.capAfter = -1
  d.confirmClear = false
  d.fontOpen = false
  d.groupOpen = false
  ui.focusId = ""
  d.expanded.incl p.parentOf

# --- tree ---------------------------------------------------------------------

proc shown(d: OptionsDialog, p: OptionsPage): bool =
  ## Whether the page is there: a plugin's only while it's on.
  p notin opPlugin1 .. opPlugin4 or
    pluginPages[p].id.len > 0 and d.pluginOn != nil and d.pluginOn(pluginPages[p].id)

proc visibleRows(d: OptionsDialog): seq[(OptionsPage, int)] =
  for (p, level) in tree():
    if d.shown(p) and (level == 0 or p.parentOf in d.expanded): result.add (p, level)

proc dotsH(ui: Ui, x1, x2, y: float32) =
  var x = x1.round
  while x < x2:
    ui.rect(rect(x, y.round, 1, 1), colTextDisabled)
    x += 2

proc dotsV(ui: Ui, x, y1, y2: float32) =
  var y = y1.round
  while y < y2:
    ui.rect(rect(x.round, y, 1, 1), colTextDisabled)
    y += 2

proc pageChanged(p: OptionsPage, c, before: Config): bool =
  ## Whether a setting of page p differs from when the window opened.
  template differs(field: untyped): bool = c.field != before.field
  case p
  of opPlayer: differs(autoFitWindow) or differs(openMode) or
    differs(rememberTime) or differs(rememberTimeLimit) or differs(rememberTimeSeconds) or
    differs(rememberTransform) or differs(rememberWindowPos) or differs(rememberWindowSize)
  of opInterface: differs(osdScale) or differs(osdScaleByWindow) or differs(osdTimestamp) or
    differs(showFrames) or differs(showMillis) or differs(showRemaining) or
    differs(titleFullPath) or differs(titleUseMediaTitle) or differs(uiScale)
  of opPlaylists: differs(rememberPlaylist) or differs(playlistGroups) or differs(playlistGroupPattern) or
    differs(playlistGroupPatterns)
  of opFormats: differs(assocShowAll) or differs(assocBuiltInOnly)  # associations apply at once
  of opPaths: differs(mkvpropedit) or differs(openDir) or differs(screenshotDir) or
    differs(screenshotNoAsk) or differs(ytdlp)
  of opKeys: differs(keys) or differs(addedKeys)
  of opPlayback: differs(audioLangs) or differs(bookmarksAsChapters) or
    differs(keepDisplayOn) or differs(rateStep) or differs(seekPreview) or
    differs(sampleStep) or differs(seekStep) or differs(snapWithShift) or differs(subLangs) or differs(volumeStep)
  of opOnline: differs(signInCookies) or differs(streamMaxFps30) or
    differs(streamMaxHeight) or differs(streamOnSave) or differs(streamQuality) or
    differs(streamSmallAudio)
  of opWeb: differs(webCount) or differs(webCountOn) or differs(webDir) or
    differs(webKeepHours) or differs(webKeepOn) or differs(webSizeGB) or differs(webSizeOn)
  of opAudioFiles: differs(showTrackerChart) or differs(shortAudioDelay) or differs(shortAudioMs) or
    differs(soundFont)
  of opCovers: differs(coverNames) or differs(showCover) or differs(showFileCover)
  of opVisualizer: differs(showVisualizer) or differs(avsBeatThreshold) or differs(avsBeatSensitivity)
  of opReplayGain: differs(replayGain) or differs(replayGainFallback) or
    differs(replayGainNoClip) or differs(replayGainPreamp)
  of opSubtitles: differs(subDelay) or differs(subDelayStep) or differs(subPaths)
  of opSubStyle: differs(subBold) or differs(subColor) or differs(subFont) or
    differs(subItalic) or differs(subLineSpacing) or differs(subOpacity) or
    differs(subOutlineColor) or differs(subOutlineOpacity) or differs(subOutlineSize) or
    differs(subShadowColor) or differs(subShadowOffset) or differs(subShadowOpacity) or
    differs(subSize) or differs(subSpacing) or differs(subStyleAss)
  of opLibraries: not sameScan(c.libraries, before.libraries) or differs(libraryAskTrash)
  of opMisc: differs(panStep) or differs(rotateStep) or differs(sizeStep)
  of opSystem: differs(loopFramesMB) or differs(renderMode)
  of opPlugin1 .. opPlugin4:
    let id = pluginPages[p].id
    id.len > 0 and c.pluginSettingsText(id) != before.pluginSettingsText(id)

proc drawTree(d: OptionsDialog, ui: Ui, r: Rect, keys: bool, changed, clashing: set[OptionsPage],
              hits: array[OptionsPage, int]) =
  ## While searching the tree is greyed out but for the pages the results
  ## come from, tinted with their count; clicking a page leaves the search
  ## for it. Pages with unsaved changes get a *, those with clashing keys are
  ## yellow; a collapsed node stands for its children.
  let dim = d.find.strip.len > 0
  ui.rect(r, colBackground)
  ui.border(r, colBorder)
  let rows = d.visibleRows
  let focused = not dim and ui.tabStop("o-tree", r)
  let top = r.y + 6
  let x0 = r.x + 14             # root connector column, expanders sit on it
  proc rowY(i: int): float32 = top + i.float32 * TreeRow
  proc mid(i: int): float32 = rowY(i) + TreeRow / 2

  # Connectors: roots share one column; children hang off their parent.
  var firstRoot, lastRoot = -1
  for i, (p, level) in rows:
    if level == 0:
      if firstRoot < 0: firstRoot = i
      lastRoot = i
  ui.dotsV(x0, mid(firstRoot), mid(lastRoot) + 1)
  for i, (p, level) in rows:
    let cy = mid(i)
    if level == 0:
      if p notin Parents: ui.dotsH(x0, x0 + 10, cy)
    else:
      let xc = x0 + TreeIndent
      # The first child hangs below its parent's label, the next ones off the
      # sibling above.
      ui.dotsV(xc, mid(i - 1) + (if rows[i - 1][1] == level: 0'f32 else: 6), cy + 1)
      ui.dotsH(xc, xc + 10, cy)

  for i, (p, level) in rows:
    let y = rowY(i)
    let cy = mid(i)
    proc toggle(d: OptionsDialog) =
      if p in d.expanded:
        d.expanded.excl p
        if d.page.parentOf == p: d.selectPage(ui, p)
      else: d.expanded.incl p
    if p in Parents:
      let ex = rect(x0 - 7, cy - 7, 15, 15)
      ui.rect(ex, colBackground)
      ui.icon(if p in d.expanded: "expand16" else: "arrow16", vec2(x0 + 0.5, cy),
        if ui.hover(ex): colText else: colTextDim)
      if ui.hover(ex) and ui.pressed():
        ui.consumeClick()
        d.toggle()
    let lx = x0 + level.float32 * TreeIndent + 12
    proc marked(pages: set[OptionsPage]): bool =
      ## p, or a child the collapsed p hides.
      p in pages or p in Parents and p notin d.expanded and
        tree().anyIt(it[0].parentOf == p and it[0] in pages)
    let name = p.title & (if marked(changed): "*" else: "")
    let label = rect(lx, y + 2, ui.textSize(name).x + 10, TreeRow - 4)
    let rowR = rect(lx, y, r.x + r.w - lx - 4, TreeRow)
    let sel = d.page == p and not dim
    let hov = ui.hover(rowR)
    # Search results from p, or from the children a collapsed p hides.
    var found = hits[p]
    if p in Parents and p notin d.expanded:
      for (q, _) in tree():
        if q != p and q.parentOf == p: found += hits[q]
    let hit = dim and found > 0
    if hit:
      let tag = $found
      let tw = ui.textSize(tag, FontSmall).x
      let band = rect(label.x, label.y, rowR.x + rowR.w - label.x, label.h)
      ui.rect(band, if hov: colAccentDim else: colFindHit)
      ui.textIn(tag, rect(band.x + band.w - tw - 6, band.y, tw, band.h), colAccent, FontSmall)
      if hov: ui.tip(rowR, &"{found} result(s) from {p.title}. Click to open it.")
    elif sel: ui.rect(label, colAccent)
    elif hov: ui.rect(label, colHover)
    if sel and focused: ui.focusRing(rect(label.x + 2, label.y + 2, label.w - 4, label.h - 4))
    ui.textIn(name, rect(label.x + 5, label.y, label.w, label.h),
      if sel: colOnAccent elif marked(clashing): colWarning
      elif hit: colText elif dim: colTextDisabled else: colText)
    if hov and ui.pressed():
      ui.consumeClick()
      if dim: d.find = ""
      ui.navId = "o-tree"
      d.selectPage(ui, p)
    if hov and p in Parents and ui.window.buttonPressed[DoubleClick]: d.toggle()

  # Keyboard: Up/Down move, Left collapses (or goes to the parent), Right expands.
  if dim or not keys or ui.navId notin ["", "o-tree"]: return
  let w = ui.window
  var cur = 0
  for i, (p, _) in rows:
    if p == d.page: cur = i
  if w.buttonPressed[KeyUp] and cur > 0: d.selectPage(ui, rows[cur - 1][0])
  elif w.buttonPressed[KeyDown] and cur < rows.high: d.selectPage(ui, rows[cur + 1][0])
  elif w.buttonPressed[KeyLeft]:
    if d.page.parentOf != d.page: d.selectPage(ui, d.page.parentOf)
    elif d.page in Parents: d.expanded.excl d.page
  elif w.buttonPressed[KeyRight] and d.page in Parents:
    d.expanded.incl d.page

# --- page building blocks -----------------------------------------------------

proc crumb(p: OptionsPage): string =
  ## Where a page sits in the tree, e.g. Player->Interface.
  if p.parentOf == p: p.title else: p.parentOf.title & "->" & p.title

proc group(ui: Ui, p: var Pane, title: string) =
  if p.find.len > 0:            # its header waits for a matching row
    p.title = title
    p.header = false
    p.shown = false
    return
  if p.started: p.y += 6 + 7    # plus half an em of the 13 px header font, whole pixels
  p.started = true
  ui.groupHeader(vec2(p.x, p.y), p.w, title)
  p.y += 26

proc show(ui: Ui, p: var Pane, texts: varargs[string]): bool =
  ## Whether a row goes on the page. While searching, only the rows whose
  ## page name, group title, label or values hold every word of the search,
  ## under their group's header naming where they come from; a click on it
  ## opens that page.
  if p.find.len == 0: return true
  let hay = (p.page.title & " " & p.title & " " & texts.join(" ")).toLowerAscii
  p.shown = p.find.allIt(it in hay)
  if p.shown: inc p.hits[p.page]
  if not p.shown or p.header: return p.shown
  p.header = true
  if p.started: p.y += 6 + 7
  p.started = true
  let title = p.page.crumb & "->" & p.title
  let hr = rect(p.x, p.y, ui.textSize(title, FontSmall).x + 2, 20)
  let hov = ui.hover(hr)
  ui.textIn(title, hr, if hov: colAccent else: colTextDim, FontSmall)
  ui.rect(rect(hr.x + hr.w + 8, p.y + 10, max(0'f32, p.w - hr.w - 8), 1), colBorder)
  if hov:
    ui.tip(hr, "Open " & p.page.title)
    if ui.pressed():
      ui.consumeClick()
      p.jump = true
      p.jumpTo = p.page
  p.y += 26
  true

proc follows(p: Pane): bool =
  ## Whether a hint or note goes on the page: while searching, only under
  ## the row it explains.
  p.find.len == 0 or p.shown

proc gap(p: var Pane) =
  if p.follows: p.y += 10

proc checkRow(ui: Ui, p: var Pane, id, label: string, value: var bool) =
  if not ui.show(p, label): return
  discard ui.checkbox(id, vec2(p.x + 8, p.y + 2), label, value)
  p.y += Row

proc radioRow[T](ui: Ui, p: var Pane, id, label: string, value: var T, option: T) =
  if not ui.show(p, label): return
  if ui.radioButton(id, vec2(p.x + 8, p.y + 2), label, value == option):
    value = option
  p.y += Row

proc numberRow(ui: Ui, p: var Pane, id, label: string, value: var float,
            step, lo, hi: float, decimals = 0) =
  if not ui.show(p, label, formatFloat(value, ffDecimal, decimals).strip(leading = false, chars = {'.'})):
    return
  ui.textIn(label, rect(p.x + 8, p.y, LabelW, 26), colText)
  discard ui.numberField(id, rect(p.x + 8 + LabelW, p.y, 150, 26), value,
    step, lo, hi, decimals)
  p.y += Row + 4

proc textRow(ui: Ui, p: var Pane, id, label: string, value: var string, placeholder: string) =
  if not ui.show(p, label, value): return
  ui.textIn(label, rect(p.x + 8, p.y, LabelW, 26), colText)
  discard ui.textField(id, rect(p.x + 8 + LabelW, p.y, max(120'f32, p.w - LabelW - 8), 26),
    value, placeholder)
  p.y += Row + 4

proc button(ui: Ui, id, label: string, r: Rect, enabled: bool): bool =
  ## A text button, greyed out and inert when not enabled.
  if enabled: return ui.textButton(id, r, label)
  ui.rect(r, colPanelRaised)
  ui.border(r, colBorder)
  ui.textIn(label, r, colTextDisabled, h = CenterAlign)

proc toggleNumberRow(ui: Ui, p: var Pane, id, label: string, on: var bool,
                     value: var int, step, lo, hi: int, indent = 0'f32) =
  ## A checkbox turning a limit on, its number beside it; indent moves the
  ## checkbox under the option it belongs to, the number staying in line.
  if not ui.show(p, label, $value): return
  discard ui.checkbox(id, vec2(p.x + 8 + indent, p.y + 2), label, on)
  var v = value.float
  let fx = max(p.x + 8 + LabelW, p.x + 8 + indent + 24 + ui.textSize(label).x + 12)
  discard ui.numberField(id & "-n", rect(fx, p.y, 150, 26), v,
    step.float, lo.float, hi.float)
  value = clamp(int(round(v)), lo, hi)
  p.y += Row + 4

proc hint(ui: Ui, p: var Pane, s: string, indent = 0'f32) =
  if not p.follows: return
  ui.textIn(s, rect(p.x + 8 + indent, p.y - 2, p.w - 8 - indent, 18), colTextDim, FontSmall)
  p.y += 20

proc folderRow(ui: Ui, p: var Pane, id, label: string, value: var string,
               placeholder: string): bool =
  ## A folder text input with a Browse... button; true when it was pressed.
  if not ui.show(p, label, value): return
  const bw = 96'f32
  ui.textIn(label, rect(p.x + 8, p.y, LabelW, 26), colText)
  let fw = max(120'f32, p.w - LabelW - 8 - bw - 8)
  discard ui.textField(id, rect(p.x + 8 + LabelW, p.y, fw, 26), value, placeholder)
  result = ui.textButton(id & "-browse", rect(p.x + 16 + LabelW + fw, p.y, bw, 26),
    "Browse...")
  p.y += Row + 4

proc folderNote(ui: Ui, p: var Pane, value: string) =
  ## Warns when a typed folder does not exist.
  if not p.follows: return
  let d = value.expandPath
  if d.len > 0 and not dirExists(d):
    ui.textIn("This folder does not exist.", rect(p.x + 8 + LabelW, p.y - 2, p.w - LabelW - 8, 18),
      colAccent, FontSmall)
    p.y += 20

proc fileNote(ui: Ui, p: var Pane, value: string) =
  ## Warns when a typed program does not exist.
  if not p.follows: return
  let f = value.expandPath
  if f.len > 0 and not fileExists(f):
    ui.textIn("This file does not exist.", rect(p.x + 8 + LabelW, p.y - 2, p.w - LabelW - 8, 18),
      colAccent, FontSmall)
    p.y += 20

# --- pages ----------------------------------------------------------------------

proc resultRow(ui: Ui, p: var Pane, label, value: string, valueW = 0'f32): bool =
  ## A search result standing for an entry of a page's list (a format, a
  ## command, a cached link): its name and value; true when clicked, which
  ## opens the page.
  let r = rect(p.x + 8, p.y, p.w - 8, 24)
  let vw = if valueW > 0: valueW else: r.w - LabelW
  let hov = ui.hover(r)
  if hov:
    ui.rect(r, colHover)
    ui.tip(r, "Open " & p.page.title)
  ui.textIn(ui.ellipsize(label, r.w - vw - 16), rect(r.x + 8, r.y, r.w - vw - 16, r.h), colText)
  ui.textIn(ui.ellipsize(value, vw - 8, FontSmall), rect(r.x + r.w - vw, r.y, vw - 8, r.h),
    colTextDim, FontSmall)
  if hov and ui.pressed():
    ui.consumeClick()
    p.jump = true
    p.jumpTo = p.page
    result = true
  p.y += 24

proc playerPage(ui: Ui, c: var Config, p: var Pane) =
  ui.group(p, "Open options")
  ui.radioRow(p, "o-same", "Same player for each media file", c.openMode, omSamePlayer)
  ui.radioRow(p, "o-new", "New player for each media file", c.openMode, omNewPlayer)
  p.gap
  ui.checkRow(p, "o-fit", "Resize window to fit video on open", c.autoFitWindow)
  ui.checkRow(p, "o-rtime", "Remember time (continue where the file was left off)", c.rememberTime)
  ui.toggleNumberRow(p, "o-rtimemin", "Only files over (seconds)", c.rememberTimeLimit,
    c.rememberTimeSeconds, 10, 1, 36000, indent = 24)
  ui.hint(p, "Shorter ones, like songs skimmed through, always start from the beginning.",
    indent = 24)
  ui.checkRow(p, "o-rpos", "Remember window position", c.rememberWindowPos)
  ui.checkRow(p, "o-rsize", "Remember window size", c.rememberWindowSize)
  ui.checkRow(p, "o-rxf", "Remember last pan, rotation and zoom", c.rememberTransform)

proc interfacePage(ui: Ui, c: var Config, p: var Pane) =
  ui.group(p, "Interface")
  ui.numberRow(p, "o-scale", "UI scaling (percent)", c.uiScale, 25, 50, 300)
  ui.hint(p, "Size of text, menus and controls in every window.")
  ui.group(p, "OSD")
  let osd = "x" & formatFloat(c.osdScale, ffDecimal, 2)
  if ui.show(p, "OSD scaling", osd):
    ui.textIn("OSD scaling", rect(p.x + 8, p.y, LabelW, 26), colText)
    let sw = clamp(p.w - LabelW - 8 - 70, 120'f32, 300'f32)
    discard ui.slider("o-osdscale", rect(p.x + 8 + LabelW, p.y, sw, 26), c.osdScale,
      OsdScaleMin, OsdScaleMax, 0.05)
    ui.textIn(osd, rect(p.x + 8 + LabelW + sw + 14, p.y, 60, 26), colText)
    p.y += Row + 4
  ui.checkRow(p, "o-osdwin", "Scale with window size", c.osdScaleByWindow)
  ui.hint(p, if c.osdScaleByWindow: "OSD text grows and shrinks with the video frame."
             else: "OSD text keeps the same size whatever the window's size.")
  ui.group(p, "Timestamps")
  ui.checkRow(p, "o-osdtime", "Show timestamp in OSD", c.osdTimestamp)
  ui.checkRow(p, "o-millis", "Show milliseconds", c.showMillis)
  ui.checkRow(p, "o-remain", "Show remaining time", c.showRemaining)
  ui.checkRow(p, "o-frames", "Show frames", c.showFrames)
  ui.group(p, "Title bar")
  ui.radioRow(p, "o-tname", "File name only", c.titleFullPath, false)
  ui.radioRow(p, "o-tpath", "Display full path", c.titleFullPath, true)
  ui.checkRow(p, "o-ttitle", "Replace file name with title", c.titleUseMediaTitle)

const
  GroupFocus = "o-plgroup"
  GroupRows = 8                 ## kept patterns the list shows at once
  GroupRowH = 26'f32

proc groupListRect(d: OptionsDialog, ui: Ui, n: int): Rect =
  ## Below the field, or above it when the window ends first.
  let h = max(1, min(n, GroupRows)).float32 * GroupRowH + 2
  let a = d.groupAt
  let y = if a.y + a.h + 2 + h <= ui.size.y - 4: a.y + a.h + 2 else: max(4'f32, a.y - 2 - h)
  rect(a.x, y, a.w, h)

proc openGroups(d: OptionsDialog, ui: Ui, c: Config) =
  ## Shows the kept patterns, the one in the field highlighted; typing in
  ## the field, Up / Down, Enter and Esc reach it.
  d.groupOpen = true
  d.groupHi = max(0, c.playlistGroupPatterns.find(c.playlistGroupPattern.strip))
  ui.focusId = GroupFocus
  ui.focusFresh = true
  ui.navId = GroupFocus

proc groupInput(d: OptionsDialog, ui: Ui, c: var Config) =
  ## Before anything else is drawn: the open list takes the mouse over it,
  ## the arrows, Enter and Esc.
  if not d.groupOpen: return
  let w = ui.window
  let ps = c.playlistGroupPatterns
  if ps.len == 0:
    d.groupOpen = false
    return
  let n = min(ps.len, GroupRows)
  let r = d.groupListRect(ui, n)
  let mouse = ui.mouse
  if mouse.inside(r):
    if w.buttonPressed[MouseLeft]:
      let i = int((mouse.y - r.y - 1) / GroupRowH)
      if i in 0 ..< n:
        c.playlistGroupPattern = ps[i]
        d.groupOpen = false
    ui.captured = true          # nothing under the list reacts
  elif w.buttonPressed[MouseLeft] and not mouse.inside(d.groupAt):
    d.groupOpen = false
  if w.buttonPressed[KeyDown]: d.groupHi = min(d.groupHi + 1, n - 1)
  elif w.buttonPressed[KeyUp]: d.groupHi = max(d.groupHi - 1, 0)
  if w.buttonPressed[KeyEnter] or w.buttonPressed[NumpadEnter]:
    if d.groupHi in 0 ..< n: c.playlistGroupPattern = ps[d.groupHi]
    d.groupOpen = false
  elif w.buttonPressed[KeyEscape]:
    d.groupOpen = false

proc drawGroups(d: OptionsDialog, ui: Ui, c: Config) =
  if not d.groupOpen: return
  let ps = c.playlistGroupPatterns
  let n = min(ps.len, GroupRows)
  let r = d.groupListRect(ui, n)
  ui.sk.pushLayer(PopupsLayer)
  defer: ui.sk.popLayer()
  ui.rect(rect(r.x + 3, r.y + 3, r.w, r.h), rgbx(0, 0, 0, 90))  # shadow
  ui.rect(r, colPopup)
  ui.border(r, colBorder)
  ui.sk.pushClipRect(r)
  defer: ui.sk.popClipRect()
  let mouse = ui.mouse
  let cur = c.playlistGroupPattern.strip
  for i in 0 ..< n:
    let rr = rect(r.x + 1, r.y + 1 + i.float32 * GroupRowH, r.w - 2, GroupRowH)
    let hi = i == d.groupHi
    if hi: ui.rect(rr, colAccent)
    elif mouse.inside(rr): ui.rect(rr, colHover)
    let col = if hi: colOnAccent elif ps[i] == cur: colAccent else: colText
    ui.textIn(ui.ellipsize(ps[i], rr.w - 20), rect(rr.x + 8, rr.y, rr.w - 16, rr.h), col)

proc groupRow(d: OptionsDialog, ui: Ui, p: var Pane, c: var Config) =
  ## The grouping pattern, typed or picked from the ones kept (OK keeps a
  ## new one, each of them an item of the playlist header's Groups menu);
  ## the trash button forgets the one in the field.
  const label = "Grouping pattern"
  if not ui.show(p, label, c.playlistGroupPattern): return
  ui.textIn(label, rect(p.x + 8, p.y, LabelW, 26), colText)
  let fw = max(120'f32, p.w - LabelW - 8) - 26 - 32
  let field = rect(p.x + 8 + LabelW, p.y, fw, 26)
  let arrow = rect(field.x + fw, p.y, 26, 26)
  let bin = rect(arrow.x + arrow.w + 6, p.y + 1, 26, 24)
  d.groupAt = rect(field.x, field.y, fw + 26, 26)  # follows the page
  let has = c.playlistGroupPatterns.len > 0
  let focused = ui.focusId == GroupFocus
  discard ui.textField(GroupFocus, field, c.playlistGroupPattern, DefaultGroupPattern)
  let wasOpen = d.groupOpen
  if focused and has and not d.groupOpen and ui.window.buttonPressed[KeyDown]:
    d.openGroups(ui, c)
  if d.groupOpen and ui.focusId != GroupFocus and
      not ui.mouse.inside(d.groupListRect(ui, min(c.playlistGroupPatterns.len, GroupRows))):
    d.groupOpen = false         # Tab or a click left the field
  let hov = has and ui.hover(arrow)
  ui.rect(arrow, if hov and ui.down(): colPressed elif hov: colHover else: colPanelRaised)
  ui.border(arrow, if hov or d.groupOpen: colAccent else: colBorder)
  ui.icon("expand16", arrow.xy + arrow.wh / 2,
    if not has: colTextDisabled elif hov: colText else: colTextDim)
  ui.tip(arrow, if has: "Grouping patterns kept" else: "No grouping patterns kept")
  if hov and ui.pressed():
    ui.consumeClick()
    if wasOpen: d.groupOpen = false
    else: d.openGroups(ui, c)
  let at = c.playlistGroupPatterns.find(c.playlistGroupPattern.strip)
  if ui.iconButton("o-plgroup-del", bin, "trash20", "Remove this grouping pattern",
      enabled = at >= 0, toggled = true, toggledCol = colError):
    # The field takes the next one kept (the one before, at the end).
    c.playlistGroupPatterns.delete at
    let ps = c.playlistGroupPatterns
    c.playlistGroupPattern = if ps.len == 0: "" else: ps[min(at, ps.high)]
    d.groupOpen = false
  p.y += Row + 4

proc playlistsPage(d: OptionsDialog, ui: Ui, c: var Config, p: var Pane) =
  ui.group(p, "Playlists")
  ui.checkRow(p, "o-rpl", "Remember playlist", c.rememberPlaylist)
  ui.hint(p, "The Default playlist and the file playing. Playlists of your own are always kept.")
  ui.group(p, "Groups")
  ui.checkRow(p, "o-plgroups", "Show groups", c.playlistGroups)
  ui.hint(p, "A header over each run of entries whose grouping pattern reads the same.")
  d.groupRow(ui, p, c)
  ui.hint(p, "Fields like %artist%, %album%, %year%, %title%, %directoryname%; functions like $left.")
  ui.hint(p, "[...] is left out when a field in it is missing; elsewhere a missing field reads ?.")

proc loadAssoc(d: OptionsDialog, c: Config) =
  ## As Show all types and Built-in only say. Switching one keeps the ticks
  ## not applied yet (of the types still listed).
  let (all, builtIn) = (c.assocShowAll, c.assocBuiltInOnly)
  if not d.assocLoaded:
    d.assoc = loadAssocItems(all, builtIn)
    (d.assocLoaded, d.assocAll, d.assocBuiltIn) = (true, all, builtIn)
    d.listScroll = 0
  elif d.assocAll != all or d.assocBuiltIn != builtIn:
    var ticked = initTable[string, bool]()
    for it in d.assoc:
      if it.checked != it.current: ticked[it.ext] = it.checked
    d.assoc = loadAssocItems(all, builtIn)
    (d.assocAll, d.assocBuiltIn) = (all, builtIn)
    for i, it in d.assoc:
      if it.ext in ticked: d.assoc.setChecked(i, ticked[it.ext])
    d.listScroll = 0

proc mimeText(it: AssocItem): string =
  ## The Formats list's MIME column.
  result =
    if it.mimes.len == 0: "not in the MIME database"
    elif it.own: it.mimes.join(", ") & " (Majestic's own)"
    else: it.mimes.join(", ")
  if it.keptBy.len > 0: result.add " (" & it.keptBy & " is off)"

proc formatsResults(d: OptionsDialog, ui: Ui, c: Config, p: var Pane) =
  ## Formats while searching: the matching formats; a click shows it in the list.
  d.loadAssoc(c)
  ui.group(p, "File association")
  for it in d.assoc:
    let kind = if it.video: "Video" else: "Audio"
    let mimes = it.mimeText
    if ui.show(p, "." & it.ext, kind, mimes) and
       ui.resultRow(p, "." & it.ext, kind & (if it.checked: ", opens here" else: "") & "  " & mimes):
      d.search = it.ext
      d.listCursor = 0

proc formatsPage(d: OptionsDialog, ui: Ui, c: var Config, p: var Pane, bottom: float32) =
  ui.group(p, "File association")
  const allW = 140'f32
  const builtW = 124'f32
  discard ui.textField("o-search", rect(p.x + 8, p.y, p.w - 16 - allW - builtW, 26), d.search,
    "Search extensions or MIME types")
  let builtPos = vec2(p.x + p.w - allW - builtW, p.y + 2)
  discard ui.checkbox("o-assocbuiltin", builtPos, "Built-in only", c.assocBuiltInOnly)
  var adders: seq[string]  # the plugins that add types, on or off
  for pg in Plugins:
    if decoders.types(pg.id).all.len > 0: adders.add pg.name & "'s"
  ui.tip(rect(builtPos.x, builtPos.y, builtW, 22),
    "Only the types the player opens by itself, none a plugin adds" &
    (if adders.len > 0: " (" & adders.join(", ") & ")." else: "."))
  let allPos = vec2(p.x + p.w - allW, p.y + 2)
  discard ui.checkbox("o-assocall", allPos, "Show all types", c.assocShowAll)
  var kinds = @["MIDI", "every tracker module"]  # and the plugins' turned on
  if not c.assocBuiltInOnly:
    for pg in Plugins:
      if decoders.types(pg.id).all.len > 0 and c.pluginOn(pg.id): kinds.add pg.name & "'s"
  ui.tip(rect(allPos.x, allPos.y, allW, 22),
    "Every type the player opens: " & kinds[0 .. ^2].join(", ") & " and " & kinds[^1] & " too." &
    (when defined(windows): "" else:
      " One without a MIME type gets Majestic's own while associated."))
  d.loadAssoc(c)
  p.y += 34

  let footer = 8'f32 + 34 + 18  # buttons and the status line below the list
  let list = rect(p.x + 8, p.y, p.w - 8, max(120'f32, bottom - p.y - footer))
  ui.rect(list, colBackground)
  ui.border(list, colBorder)
  let needle = d.search.strip.toLowerAscii.strip(chars = {'.', '*'})
  var shown: seq[int]
  for i, it in d.assoc:
    if needle.len == 0 or needle in it.ext or needle in it.mimes.join(" "):
      shown.add i
  const rowH = 24'f32
  const barW = 10'f32           ## the scroll bar, while the rows don't all fit
  var inner = rect(list.x + 1, list.y + 1, list.w - 2, list.h - 2)
  let maxScroll = max(0'f32, shown.len.float32 * rowH - inner.h)
  if maxScroll > 0: inner.w -= barW
  let listFocused = ui.tabStop("o-assoc-list", list)
  d.listCursor = clamp(d.listCursor, 0, max(0, shown.high))
  if listFocused and ui.focusId.len == 0 and shown.len > 0:
    # Up/Down/PageUp/PageDown/Home/End move the cursor row, Space toggles it.
    let w = ui.window
    let page = max(1, int(inner.h / rowH) - 1)
    var c = d.listCursor
    if w.buttonPressed[KeyUp]: dec c
    if w.buttonPressed[KeyDown]: inc c
    if w.buttonPressed[KeyPageUp]: c -= page
    if w.buttonPressed[KeyPageDown]: c += page
    if w.buttonPressed[KeyHome]: c = 0
    if w.buttonPressed[KeyEnd]: c = shown.high
    c = clamp(c, 0, shown.high)
    if c != d.listCursor:
      d.listCursor = c
      ui.navVisible = true
      let top = c.float32 * rowH
      if top < d.listScroll: d.listScroll = top
      if top + rowH > d.listScroll + inner.h: d.listScroll = top + rowH - inner.h
    if w.buttonPressed[KeySpace] and d.assoc[shown[c]].mimes.len > 0:
      d.assoc.setChecked(shown[c], not d.assoc[shown[c]].checked)
      ui.navVisible = true
  if ui.hover(list) and ui.scroll() != 0:  # the scroll bar too
    d.listScroll += ui.scroll() * rowH / 3
    ui.scrollConsumed = true
  d.listScroll = clamp(d.listScroll, 0, maxScroll)
  ui.scrollBar("o-assoc-bar", rect(inner.x + inner.w, inner.y, barW, inner.h), maxScroll,
    d.listScroll, d.listGrab)  # nothing when they all fit
  let outerClip = ui.hitClip
  ui.hitClip = inner
  ui.sk.pushClipRect(inner)
  for n, i in shown:
    let it = d.assoc[i]
    let row = rect(inner.x, inner.y + n.float32 * rowH - d.listScroll, inner.w, rowH)
    if row.y + rowH < inner.y or row.y > inner.y + inner.h: continue
    let ok = it.mimes.len > 0
    let hov = ok and ui.hover(row)
    if hov: ui.rect(row, colHover)
    if listFocused and ui.navVisible and n == d.listCursor: ui.border(row, colAccent)
    let box = rect(row.x + 8, row.y + 4, 16, 16)
    ui.rect(box, if it.checked: colAccent else: colPanelRaised)
    ui.border(box, if hov: colAccent else: colBorder)
    if it.checked: ui.icon("check16", box.xy + box.wh / 2, colOnAccent)
    let changed = it.checked != it.current
    ui.textIn((if changed: "• " else: "") & "." & it.ext,
      rect(row.x + 32, row.y, 80, rowH), if not ok: colTextDisabled
                                           elif changed: colAccent else: colText)
    ui.textIn(if it.video: "Video" else: "Audio", rect(row.x + 112, row.y, 60, rowH),
      colTextDim, FontSmall)
    let mimes = it.mimeText
    ui.textIn(ui.ellipsize(mimes, row.w - 186, FontSmall),
      rect(row.x + 176, row.y, row.w - 180, rowH),
      if ok: colTextDim else: colTextDisabled, FontSmall)
    if hov and ui.pressed():
      ui.pressId = "o-assoc" & $i
      ui.navId = "o-assoc-list"
      d.listCursor = n
      ui.consumeClick()
    if hov and ui.window.buttonReleased[MouseLeft] and ui.pressId == "o-assoc" & $i:
      d.assoc.setChecked(i, not it.checked)
  if shown.len == 0:
    ui.textIn("No matching formats", inner, colTextDim, FontSmall, h = CenterAlign)
  ui.sk.popClipRect()
  ui.hitClip = outerClip
  p.y = list.y + list.h + 8

  let bw = 140'f32
  if ui.textButton("o-allvideo", rect(p.x + 8, p.y, bw, 28), "Select all video"):
    for i, it in d.assoc:
      if it.video and not it.extra and it.mimes.len > 0: d.assoc.setChecked(i, true)
  if ui.textButton("o-allaudio", rect(p.x + 16 + bw, p.y, bw, 28), "Select all audio"):
    for i, it in d.assoc:
      if not it.video and not it.extra and it.mimes.len > 0: d.assoc.setChecked(i, true)
  var waiting = 0
  for it in d.assoc:
    if it.checked != it.current: inc waiting
  let applyR = rect(p.x + p.w - 160, p.y, 160, 28)
  if waiting > 0:
    if ui.textButton("o-apply", applyR, "Apply associations", primary = true):
      let err = d.assoc.applyAssociations()
      let kept = d.assoc.userOverrides()
      d.status =
        if err.len > 0: "Could not save associations: " & err
        elif kept.len > 0:
          "Applied. Windows keeps your own default app for ." & kept.join(", .") &
            "; change it in Settings > Default apps."
        else: "Associations applied."
      if err.len == 0: d.assocApplied = true
  else:
    ui.rect(applyR, colPanelRaised)
    ui.border(applyR, colBorder)
    ui.textIn("Apply associations", applyR, colTextDisabled, h = CenterAlign)
  p.y += 34
  let note =
    if waiting > 0: &"{waiting} format(s) changed, not applied yet"
    else: d.status
  ui.textIn(ui.ellipsize(note, p.w - 8, FontSmall), rect(p.x + 8, p.y, p.w - 8, 18),
    if waiting > 0: colAccent else: colTextDim, FontSmall)
  p.y += 18

proc pathsPage(d: OptionsDialog, ui: Ui, c: var Config, p: var Pane) =
  ui.group(p, "Screenshots")
  if ui.folderRow(p, "o-shotdir", "Folder", c.screenshotDir, defaultScreenshotDir()):
    d.request = prBrowseScreenshots
  ui.folderNote(p, c.screenshotDir)
  ui.checkRow(p, "o-shotask", "Save without asking for a file name", c.screenshotNoAsk)
  ui.hint(p, "Alt+I saves a PNG named after the file and the time straight into the folder.")
  ui.group(p, "Open dialogs")
  if ui.folderRow(p, "o-opendir", "Start in", c.openDir,
      "Folder of the playing file"):
    d.request = prBrowseOpen
  ui.folderNote(p, c.openDir)
  ui.hint(p, "Empty: the playing file's folder, else the last folder a file was opened from.")
  ui.group(p, "Programs")
  if ui.folderRow(p, "o-mkvpe", "mkvpropedit", c.mkvpropedit, "Found automatically"):
    d.request = prBrowseMkvpropedit
  ui.fileNote(p, c.mkvpropedit)
  if ui.folderRow(p, "o-ytdlp", "yt-dlp", c.ytdlp, "Found automatically"):
    d.request = prBrowseYtdlp
  ui.fileNote(p, c.ytdlp)
  ui.hint(p, "mkvpropedit embeds bookmarks as chapters; yt-dlp opens and saves online videos.")
  ui.hint(p, "Empty: the one the player installed, else the one on PATH.")
  ui.group(p, "Settings")
  if ui.show(p, "Settings folder", configDir()):
    ui.textIn("Settings folder", rect(p.x + 8, p.y, LabelW, 26), colText)
    const bw = 96'f32
    let tw = max(120'f32, p.w - LabelW - 8 - bw - 8)
    ui.textIn(ui.ellipsize(configDir(), tw), rect(p.x + 8 + LabelW, p.y, tw, 26), colTextDim)
    if ui.textButton("o-cfgdir", rect(p.x + 16 + LabelW + tw, p.y, bw, 26), "Open"):
      d.request = prShowSettings
    p.y += Row + 4
  ui.hint(p, "Settings, remembered positions, bookmarks and Run commands are kept here.")

const
  KeyCapture = "o-keycap"     ## focusId while waiting for a key
  CmdFocus = "o-keycmd"       ## focusId while an added key's command is typed in its cell
  CmdRowH = 22'f32            ## a row of the command list under that cell
  CmdRows = 12                ## rows the list shows at once

proc startCapture*(d: OptionsDialog, ui: Ui, act: KeyAction, slot = -1) =
  ## Waits for a new key for the command, in place of its key number slot
  ## (-1: as another one).
  d.keySel = act
  d.selAdded = -1
  d.capturing = true
  d.capSlot = slot
  d.keyReveal = true
  ui.focusId = KeyCapture       # the window's own keys (Esc, Enter, Tab) stand back
  ui.navId = "o-keys-list"

proc startAddedCapture(d: OptionsDialog, ui: Ui, i: int) =
  ## Waits for added key i's key.
  d.selAdded = i
  d.capturing = true
  d.keyReveal = true
  ui.focusId = KeyCapture
  ui.navId = "o-keys-list"

proc stopCapture(d: OptionsDialog, ui: Ui) =
  d.capturing = false
  if ui.focusId == KeyCapture: ui.focusId = ""

proc assignKeys*(d: OptionsDialog, c: var Config, act: KeyAction, ks: seq[KeyCombo]) =
  ## Gives act the keys ks as its own. A key another command has stays there
  ## too: OK waits for one of them to give it up.
  c.setCombos(act, ks)
  d.noteFor = act
  d.noteAdded = -1
  let own = c.builtinCombos(act)
  d.keyNote =
    if own.len == 0: act.about.label & ": no key"
    else: act.about.label & ": " & own.mapIt($it).join(" / ")

proc setKey(d: OptionsDialog, c: var Config, act: KeyAction, k: KeyCombo, slot = -1) =
  ## k in place of act's own key number slot, else as another one.
  var ks = c.builtinCombos(act)
  if slot in 0 .. ks.high: ks[slot] = k
  else: ks.add k
  d.assignKeys(c, act, ks.deduplicate)

proc addedLabel(c: Config, i: int): string =
  ## Added key i's command, as the list names it.
  let (ok, act) = findAction(c.addedKeys[i].action)
  if ok: act.about.label else: "No command"

proc sameKeys(desktop: string, k: KeyCombo): bool =
  ## The desktop's name for a key (Qt's "Ctrl+Num+5" on KDE) is k's, in any
  ## order of the modifiers.
  proc parts(s: string): seq[string] =
    result = s.toLowerAscii.replace("numpad ", "num+").replace(" ", "").split('+')
    result.sort()
  parts(desktop) == parts($k)

proc globalStatus(d: OptionsDialog, c: Config, i: int): tuple[warn: bool, text: string] =
  ## How added key i fares as a global key, for the note and the tip.
  let x = c.addedKeys[i]
  if not x.global: return
  let (ok, act) = findAction(x.action)
  let k = parseCombo(x.key)
  if not ok or k.key == ButtonUnknown: return (false, "Global once it has a command and a key.")
  let info = if d.globalInfo != nil: d.globalInfo(act, k) else: (false, gkWaiting, "")
  if not info.known: return (false, "Global from OK on: works while other programs have the keyboard.")
  case info.state
  of gkActive:
    if info.trigger.len > 0 and not sameKeys(info.trigger, k):
      (false, "Global: the desktop gave it the key " & info.trigger & " instead.")
    else: (false, "Global: works while other programs have the keyboard.")
  of gkWaiting: (false, "Global: waiting for the desktop to confirm " & $k & ".")
  of gkOtherPlayer: (false, "Global: another running player has the global keys.")
  of gkUnsupported: (true, "Global: " & $k & " can't be global on this desktop.")
  of gkTaken: (true, "Global: another program has " & $k & ".")
  of gkDeclined:
    (true, "Global: the desktop gave " & $k & " no key" &
      (if d.canConfigureGlobal: "; Desktop keys... sets one." else: "."))

proc toggleGlobal(d: OptionsDialog, c: var Config, i: int) =
  c.addedKeys[i].global = not c.addedKeys[i].global
  d.selAdded = i
  d.noteAdded = i
  let x = c.addedKeys[i]
  d.keyNote =
    if not x.global: c.addedLabel(i) & ": works only in the player"
    elif not findAction(x.action).ok or parseCombo(x.key).key == ButtonUnknown:
      c.addedLabel(i) & ": global once it has a command and a key"
    else: c.addedLabel(i) & ": global from OK on"

proc removeAdded(d: OptionsDialog, c: var Config, i: int) =
  ## Added key i goes; the one after it (else before it) is selected.
  c.addedKeys.delete(i)
  d.keyNote = ""
  d.noteAdded = -1
  d.selAdded = if c.addedKeys.len == 0: -1 else: min(i, c.addedKeys.high)
  d.keyReveal = true

proc addedMatches(d: OptionsDialog, c: Config, i: int): bool =
  ## Added key i is found by the list's search: its command, group, key, or
  ## the words added and global.
  let x = c.addedKeys[i]
  let (ok, act) = findAction(x.action)
  let hay = ("added " & (if ok: act.about.label & " " & $act.about.group else: "") &
    " " & x.key & (if x.global: " global" else: "")).toLowerAscii
  strutils.splitWhitespace(d.keySearch.toLowerAscii).allIt(it in hay)

proc cmdMatches(d: OptionsDialog, c: Config): seq[KeyAction] =
  ## The commands what's typed in the cell finds, best first; with nothing
  ## typed every one, in the list's order.
  let q = d.cmdQuery.strip
  if q.len == 0:
    for g in KeyGroup:
      for a in commands():
        if a.about.group == g: result.add a
    return
  var scored: seq[(int, int, KeyAction)]
  for a in commands():
    let sc = searchScore(a.about.label, $a.about.group & " " & c.keysText(a), q)
    if sc >= 0: scored.add (-sc, scored.len, a)
  scored.sort()
  result = scored.mapIt(it[2])

proc showCmdHi(d: OptionsDialog, n: int) =
  ## Scrolls the command list so its lit row is in it.
  if d.cmdHi >= 0:
    if d.cmdHi < d.cmdTop: d.cmdTop = d.cmdHi
    elif d.cmdHi >= d.cmdTop + CmdRows: d.cmdTop = d.cmdHi - CmdRows + 1
  d.cmdTop = clamp(d.cmdTop, 0, max(0, n - CmdRows))

proc cmdListRect(d: OptionsDialog, ui: Ui, n: int): Rect =
  ## Under the cell, or over it when the window ends first.
  let h = max(1, min(n, CmdRows)).float32 * CmdRowH + 2
  let a = d.cmdAt
  let y = if a.y + a.h + 2 + h <= ui.size.y - 4: a.y + a.h + 2 else: max(4'f32, a.y - 2 - h)
  rect(a.x, y, max(a.w, 320'f32), h)

proc openCmd(d: OptionsDialog, ui: Ui, c: Config, i: int) =
  ## Starts picking added key i's command: typed in its cell, from the list
  ## under it, which starts at its command (or the one selected before).
  d.stopCapture(ui)
  d.cmdEdit = i
  d.selAdded = i
  d.cmdQuery = ""
  let m = d.cmdMatches(c)
  let (ok, act) = findAction(c.addedKeys[i].action)
  d.cmdHi = max(0, m.find(if ok: act else: d.keySel))
  d.cmdTop = d.cmdHi - CmdRows div 2
  d.showCmdHi(m.len)
  ui.focusId = CmdFocus
  ui.navId = "o-keys-list"
  d.keyReveal = true

proc endCmd(d: OptionsDialog, ui: Ui) =
  ## Stops picking the command, keeping the one it had.
  d.cmdEdit = -1
  if ui.focusId == CmdFocus: ui.focusId = ""

proc pickCmd(d: OptionsDialog, ui: Ui, c: var Config, act: KeyAction) =
  ## The command picked for the added key; then its key, unless it has one.
  let i = d.cmdEdit
  d.endCmd(ui)
  if i notin 0 ..< c.addedKeys.len: return
  c.addedKeys[i].action = $act
  d.noteAdded = i
  d.keyNote = act.about.label & (if c.addedKeys[i].key.len > 0: ": " & c.addedKeys[i].key else: "")
  if parseCombo(c.addedKeys[i].key).key == ButtonUnknown: d.capAfter = i

proc addRow(d: OptionsDialog, ui: Ui, c: var Config) =
  ## Add: an empty added key, its command picked first, then its key.
  if d.cmdEdit >= 0: d.endCmd(ui)
  c.addedKeys.add AddedKey()
  d.keySearch = ""              # so that it shows
  d.openCmd(ui, c, c.addedKeys.high)

proc cmdInput(d: OptionsDialog, ui: Ui, c: var Config) =
  ## Before anything else is drawn: the command list under an added key's
  ## cell takes the mouse over it and the arrows (Enter, Tab and Esc are the
  ## cell's: keysPage).
  if d.cmdEdit < 0 or d.page != opKeys or d.find.len > 0: return
  let w = ui.window
  let m = d.cmdMatches(c)
  let r = d.cmdListRect(ui, m.len)
  let mouse = ui.mouse
  if mouse.inside(r):
    if ui.scroll() != 0:
      d.cmdTop += (if ui.scroll() < 0: -3 else: 3)
      d.cmdTop = clamp(d.cmdTop, 0, max(0, m.len - CmdRows))
      ui.scrollConsumed = true
    if w.buttonPressed[MouseLeft]:
      let i = d.cmdTop + int((mouse.y - r.y - 1) / CmdRowH)
      if i in 0 ..< m.len: d.pickCmd(ui, c, m[i])
    ui.captured = true          # nothing under the list reacts
  if m.len == 0: return
  if w.buttonPressed[KeyDown]: d.cmdHi = min(d.cmdHi + 1, m.high)
  elif w.buttonPressed[KeyUp]: d.cmdHi = max(d.cmdHi - 1, 0)
  elif w.buttonPressed[KeyPageDown]: d.cmdHi = min(d.cmdHi + CmdRows, m.high)
  elif w.buttonPressed[KeyPageUp]: d.cmdHi = max(d.cmdHi - CmdRows, 0)
  else: return
  d.showCmdHi(m.len)

proc drawCmds(d: OptionsDialog, ui: Ui, c: Config) =
  if d.cmdEdit < 0 or d.page != opKeys or d.find.len > 0: return
  let m = d.cmdMatches(c)
  let r = d.cmdListRect(ui, m.len)
  ui.sk.pushLayer(PopupsLayer)
  defer: ui.sk.popLayer()
  ui.rect(rect(r.x + 3, r.y + 3, r.w, r.h), rgbx(0, 0, 0, 90))  # shadow
  ui.rect(r, colPopup)
  ui.border(r, colBorder)
  ui.sk.pushClipRect(r)
  defer: ui.sk.popClipRect()
  if m.len == 0:
    ui.textIn("No matching commands", rect(r.x + 8, r.y + 1, r.w - 16, CmdRowH), colTextDim)
    return
  let mouse = ui.mouse
  for row in 0 ..< min(CmdRows, m.len - d.cmdTop):
    let i = d.cmdTop + row
    let rr = rect(r.x + 1, r.y + 1 + row.float32 * CmdRowH, r.w - 2, CmdRowH)
    let hi = i == d.cmdHi
    if hi: ui.rect(rr, colAccent)
    elif mouse.inside(rr): ui.rect(rr, colHover)
    # Its group on the right, dim.
    let g = $m[i].about.group
    let gw = ui.textSize(g, FontSmall).x
    ui.textIn(g, rect(rr.x + rr.w - gw - 14, rr.y, gw + 4, rr.h),
      if hi: colOnAccent else: colTextDim, FontSmall)
    ui.textIn(ui.ellipsize(m[i].about.label, rr.w - gw - 36),
      rect(rr.x + 8, rr.y, rr.w - gw - 28, rr.h), if hi: colOnAccent else: colText)
  if m.len > CmdRows:
    let th = max(16'f32, r.h * CmdRows / m.len.float32)
    let ty = r.y + (r.h - th) * (d.cmdTop.float32 / float32(m.len - CmdRows))
    ui.rect(rect(r.x + r.w - 5, ty, 3, th), colTrack)

proc keysResults(d: OptionsDialog, ui: Ui, c: Config, p: var Pane) =
  ## Keys while searching: the matching commands under their groups; a click
  ## selects it in the list.
  for g in KeyGroup:
    ui.group(p, $g)
    for act in commands():
      if act.about.group != g: continue
      let key = c.keysText(act)
      if ui.show(p, act.about.label, key) and
         ui.resultRow(p, act.about.label, if key.len > 0: key else: "None", 190):
        d.keySearch = ""
        d.keySel = act
        d.selAdded = -1
        d.keyReveal = true

proc keysPage(d: OptionsDialog, ui: Ui, c: var Config, p: var Pane, bottom: float32) =
  ## The commands' own keys under their groups, and over them the keys added
  ## with Add: a command picked in the row's cell, a key pressed in it, and
  ## whether it's global. Only added keys can be global.
  let w = ui.window
  d.keyTaken = false
  # Another player's keys may have come in meanwhile (reloadKeys).
  if d.selAdded >= c.addedKeys.len: d.selAdded = -1
  if d.cmdEdit >= c.addedKeys.len: d.endCmd(ui)
  if d.capAfter >= c.addedKeys.len: d.capAfter = -1
  # An added key left with neither command nor key (Add, then Esc) goes.
  if d.cmdEdit < 0 and not d.capturing and d.capAfter < 0:
    for i in countdown(c.addedKeys.high, 0):
      if c.addedKeys[i] == AddedKey(): d.removeAdded(c, i)
  let wasCapturing = d.capturing
  if d.capturing:
    # The next key pressed, with the modifiers held, goes to the row.
    # Escape or a click cancels.
    let key = w.pressedKey
    if w.buttonPressed[KeyEscape] or w.buttonPressed[MouseLeft] or
       w.buttonPressed[MouseRight] or ui.focusId != KeyCapture:
      d.stopCapture(ui)
      d.keyTaken = w.buttonPressed[KeyEscape]
    elif key != ButtonUnknown:
      let k = KeyCombo(mods: w.heldMods, key: key)
      if d.selAdded >= 0:
        let i = d.selAdded
        c.addedKeys[i].key = $k
        d.noteAdded = i
        d.keyNote = c.addedLabel(i) & ": " & $k
      else: d.setKey(c, d.keySel, k, d.capSlot)
      d.stopCapture(ui)
      d.keyTaken = true
  # A command just picked from the list: its key next (here, so that the
  # click that picked it doesn't cancel that).
  if d.capAfter >= 0:
    d.startAddedCapture(ui, d.capAfter)
    d.capAfter = -1

  ui.group(p, "Keyboard shortcuts")
  discard ui.textField("o-keysearch", rect(p.x + 8, p.y, p.w - 8, 26), d.keySearch,
    "Search commands or keys")
  p.y += 34

  # Rows: the added keys under their header, then a header per group and
  # its commands, those matching the search.
  type
    RowKind = enum rkHeader, rkAddedHeader, rkCmd, rkAdded
    KeyRow = tuple[kind: RowKind, group: KeyGroup, act: KeyAction, i: int]
  proc buildRows(d: OptionsDialog, c: Config): tuple[rows: seq[KeyRow], sels: seq[int]] =
    ## The rows, and the indexes of those that can be selected.
    for i in 0 ..< c.addedKeys.len:
      if i != d.cmdEdit and not d.addedMatches(c, i): continue
      if result.rows.len == 0: result.rows.add (rkAddedHeader, KeyGroup.low, KeyAction.low, -1)
      result.sels.add result.rows.len
      result.rows.add (rkAdded, KeyGroup.low, KeyAction.low, i)
    for g in KeyGroup:
      var first = true
      for act in commands():
        if act.about.group != g or not c.matchesSearch(act, d.keySearch): continue
        if first:
          result.rows.add (rkHeader, g, act, -1)
          first = false
        result.sels.add result.rows.len
        result.rows.add (rkCmd, g, act, -1)
  var (rows, sels) = d.buildRows(c)

  let footer = 8'f32 + 34 + 18  # buttons and the status line below the list
  let list = rect(p.x + 8, p.y, p.w - 8, max(120'f32, bottom - p.y - footer))
  ui.rect(list, colBackground)
  ui.border(list, colBorder)
  const rowH = 24'f32
  const keyW = 220'f32
  const globalW = 48'f32        # the Global column, left of the keys
  const headH = 22'f32          # the column names, over the rows
  # The column names: the command, Global (added keys only), the key.
  block:
    let h = rect(list.x + 1, list.y + 1, list.w - 2, headH)
    ui.rect(h, colPanel)
    ui.rect(rect(h.x, h.y + h.h - 1, h.w, 1), colBorder)
    ui.textIn("Command", rect(h.x + 20, h.y, h.w - keyW - 28 - globalW, h.h), colTextDim, FontSmall)
    let gr = rect(h.x + h.w - keyW - 6 - globalW, h.y, globalW, h.h)
    ui.textIn("Global", gr, colTextDim, FontSmall, h = CenterAlign)
    if ui.hover(gr): ui.tip(gr, "Added keys can be global: working while other programs have the keyboard")
    ui.textIn("Key", rect(h.x + h.w - keyW - 6 + 8, h.y, keyW - 16, h.h), colTextDim, FontSmall)
  let inner = rect(list.x + 1, list.y + 1 + headH, list.w - 2, list.h - 2 - headH)
  let listFocused = ui.tabStop("o-keys-list", list)
  proc isSel(d: OptionsDialog, row: KeyRow): bool =
    (row.kind == rkAdded and row.i == d.selAdded) or
      (row.kind == rkCmd and d.selAdded < 0 and row.act == d.keySel)
  proc selected(d: OptionsDialog, rows: seq[KeyRow], sels: seq[int]): int =
    ## The selected row's position in sels, -1 for none shown.
    result = -1
    for n, ri in sels:
      if d.isSel(rows[ri]): return n
  var cur = d.selected(rows, sels)
  proc select(d: OptionsDialog, row: KeyRow) =
    if row.kind == rkAdded: d.selAdded = row.i
    else:
      d.selAdded = -1
      d.keySel = row.act
  proc reveal(d: OptionsDialog, i: int) =
    let top = i.float32 * rowH
    if top < d.keyScroll: d.keyScroll = top
    if top + rowH > d.keyScroll + inner.h: d.keyScroll = top + rowH - inner.h
  # Not in the frame a key went to a row: that key isn't the list's too
  # (Delete would remove the row it was just given to).
  if listFocused and ui.focusId.len == 0 and not wasCapturing and not d.keyTaken:
    # Up/Down/PageUp/PageDown/Home/End move the selection; Enter or Space
    # asks for a key, Delete or Backspace removes it; Insert adds a key; on
    # an added one F2 picks its command, G makes it global.
    let page = max(1, int(inner.h / rowH) - 1)
    var n = max(cur, 0)
    if w.buttonPressed[KeyUp]: dec n
    if w.buttonPressed[KeyDown]: inc n
    if w.buttonPressed[KeyPageUp]: n -= page
    if w.buttonPressed[KeyPageDown]: n += page
    if w.buttonPressed[KeyHome]: n = 0
    if w.buttonPressed[KeyEnd]: n = sels.high
    n = clamp(n, 0, max(sels.high, 0))
    if sels.len > 0 and n != cur:
      cur = n
      d.select(rows[sels[n]])
      ui.navVisible = true
      # Bring the header into view with the first row.
      d.reveal(if n == 0: 0 else: sels[n])
    let enter = w.buttonPressed[KeyEnter] or w.buttonPressed[NumpadEnter] or w.buttonPressed[KeySpace]
    let delete = w.buttonPressed[KeyDelete] or w.buttonPressed[KeyBackspace]
    if w.heldMods != {}: discard  # Shift+Delete and the like are no list keys
    elif w.buttonPressed[KeyInsert]:
      d.addRow(ui, c)
    elif cur >= 0 and d.selAdded >= 0:
      let i = d.selAdded
      if enter:
        ui.enterUsed = true
        d.startAddedCapture(ui, i)
      elif w.buttonPressed[KeyF2]: d.openCmd(ui, c, i)
      elif delete: d.removeAdded(c, i)
      elif w.buttonPressed[KeyG]: d.toggleGlobal(c, i)
    elif cur >= 0:
      if enter:
        ui.enterUsed = true
        d.startCapture(ui, d.keySel, if c.builtinCombos(d.keySel).len > 0: 0 else: -1)
      elif delete:
        d.assignKeys(c, d.keySel, @[])
  # Those keys may have added or removed a row: drawn as they are now.
  (rows, sels) = d.buildRows(c)
  cur = d.selected(rows, sels)
  let clashes = c.keyClashes
  if d.keyReveal and cur >= 0:
    d.keyReveal = false
    d.reveal(sels[cur])
  let maxScroll = max(0'f32, rows.len.float32 * rowH - inner.h)
  if ui.hover(inner) and ui.scroll() != 0:
    d.keyScroll += ui.scroll() * rowH / 3
    ui.scrollConsumed = true
  d.keyScroll = clamp(d.keyScroll, 0, maxScroll)

  let outerClip = ui.hitClip
  ui.hitClip = inner
  ui.sk.pushClipRect(inner)
  var cmdDrawn = false
  for ri, row in rows:
    let r = rect(inner.x, inner.y + ri.float32 * rowH - d.keyScroll, inner.w, rowH)
    if r.y + rowH < inner.y or r.y > inner.y + inner.h: continue
    let gr = rect(r.x + r.w - keyW - 6 - globalW, r.y, globalW, rowH)
    case row.kind
    of rkHeader, rkAddedHeader:
      let added = row.kind == rkAddedHeader
      ui.textIn(if added: "Added keys" else: $row.group, rect(r.x + 8, r.y, r.w - 16, rowH),
        colAccent, FontSmall)
      ui.rect(rect(r.x + 8, r.y + rowH - 3, r.w - 16, 1), colBorder)
      continue
    of rkCmd, rkAdded: discard
    let added = row.kind == rkAdded
    let sel = d.isSel(row) and cur >= 0
    let capturing = sel and d.capturing
    let editing = added and row.i == d.cmdEdit
    let clash = if added: c.addedClash(row.i) else: row.act in clashes
    let hov = ui.hover(r)
    # Yellow doesn't read on the accent color.
    let accent = sel and (listFocused or capturing or editing) and not clash
    if sel: ui.rect(r, if accent: colAccent else: colPanelRaised)
    elif hov: ui.rect(r, colHover)
    let fg = if clash: colWarning elif accent: colOnAccent else: colText
    let kr = rect(r.x + r.w - keyW - 6, r.y + 2, keyW, rowH - 4)
    let labelW = r.w - keyW - 28 - (if added: globalW else: 0)
    let cell = rect(r.x + 14, r.y + 1, labelW + 6, rowH - 2)
    var picked = -1             # the command's own key under the pointer
    if editing:
      # Its command being picked: typed here, from the list under it.
      cmdDrawn = true
      d.cmdAt = cell
      let x = c.addedKeys[row.i]
      let (ok, act) = findAction(x.action)
      let ev = ui.textField(CmdFocus, cell, d.cmdQuery,
        if ok: act.about.label else: "Type the command's name")
      if eeChanged in ev:
        d.cmdHi = 0
        d.cmdTop = 0
      if d.cmdEdit == row.i and (eeCommitted in ev or ui.focusId != CmdFocus):
        let enter = w.buttonPressed[KeyEnter] or w.buttonPressed[NumpadEnter] or w.buttonPressed[KeyTab]
        let m = d.cmdMatches(c)
        if enter and not w.buttonPressed[KeyEscape] and d.cmdHi in 0 ..< m.len:
          d.pickCmd(ui, c, m[d.cmdHi])
        else: d.endCmd(ui)      # Esc, or a click elsewhere
        d.keyTaken = true       # a Tab doesn't go on to the next control
    elif added:
      let x = c.addedKeys[row.i]
      let (ok, _) = findAction(x.action)
      ui.textIn(ui.ellipsize(c.addedLabel(row.i), labelW - 12), rect(r.x + 20, r.y, labelW, rowH),
        if ok: fg elif accent: colOnAccent else: colTextDisabled)
      if ui.hover(cell): ui.tip(cell, "Double-click (or F2) to pick another command")
    else:
      ui.textIn(ui.ellipsize(row.act.about.label, labelW - 12), rect(r.x + 20, r.y, labelW, rowH), fg)
    # Global, for added keys: a box to tick, yellow when the desktop or
    # another program stands in its way.
    let ghov = added and ui.hover(gr)
    if added:
      let global = c.addedKeys[row.i].global
      let (gwarn, gtext) = d.globalStatus(c, row.i)
      let gbox = rect(gr.x + (globalW - 16) / 2, r.y + (rowH - 16) / 2, 16, 16)
      ui.rect(gbox,
        if global and gwarn: colWarning
        elif global: (if accent: colOnAccent else: colAccent)
        else: colPanelRaised)
      ui.border(gbox, if ghov: (if accent: colOnAccent else: colAccent) else: colBorder)
      if global:
        ui.icon("check16", gbox.xy + gbox.wh / 2,
          if accent and not gwarn: colAccent else: colOnAccent)
      if ghov:
        ui.tip(gr, if global: gtext & " Click (or G) to make it work only in the player."
                   else: "Click (or G) to make it global: working while other programs have the keyboard.")
    # The key cell.
    if capturing:
      ui.rect(kr, colBackground)
      ui.border(kr, colAccent)
      ui.textIn("Press a key...", rect(kr.x + 8, kr.y, kr.w - 16, kr.h), colTextDim, FontSmall)
    elif added:
      let k = parseCombo(c.addedKeys[row.i].key)
      let none = k.key == ButtonUnknown
      ui.textIn(if none: "None" else: $k, rect(kr.x + 8, kr.y, kr.w - 16, kr.h),
        if clash: colWarning elif accent: colOnAccent elif none: colTextDisabled else: colText,
        FontSmall)
      if ui.hover(kr): ui.tip(kr, "Click to change the key")
    else:
      let act = row.act
      let own = c.builtinCombos(act)
      let more = c.addedCombos(act).filterIt(it notin own)
      let changed = not c.isDefault(act)
      let kcol =
        if clash: colWarning
        elif accent: colOnAccent
        elif own.len == 0: colTextDisabled
        elif changed: colAccent
        else: colTextDim
      var x = kr.x + 8
      proc put(s: string, col = kcol) =
        ui.textIn(s, rect(x, kr.y, kr.x + kr.w - x, kr.h), col, FontSmall)
        x += ui.textSize(s, FontSmall).x
      if changed: put("• ")
      if own.len == 0: put("None")
      for i, k in own:
        if i > 0: put(" / ")
        let chip = rect(x - 3, kr.y, ui.textSize($k, FontSmall).x + 6, kr.h)
        if ui.hover(chip):
          picked = i
          ui.rect(chip, if accent: colAccentHover else: colPressed)
        put($k)
      # Its added keys after them, dim: they're changed above.
      for k in more: put(" + " & $k, if accent: colOnAccent else: colTextDisabled)
      if ui.hover(kr):
        ui.tip(kr,
          if picked >= 0: "Click to change, right-click to remove"
          elif own.len == 0: "Click to give it a key"
          elif more.len > 0: "Its keys added with Add are changed in Added keys, at the top"
          else: "Add gives it another key")
    if hov and ui.pressed() and not (editing and ui.hover(cell)):
      ui.consumeClick()
      ui.navId = "o-keys-list"
      if ui.focusId != CmdFocus: ui.focusId = ""
      let dbl = sel and w.buttonPressed[DoubleClick]
      if added:
        if ghov: d.toggleGlobal(c, row.i)
        elif ui.hover(kr): d.startAddedCapture(ui, row.i)
        elif dbl: d.openCmd(ui, c, row.i)
        else: d.select(row)
      else:
        # Clicking a key changes it; clicking beside a command that has
        # none, or double-clicking the row, asks for one.
        let own = c.builtinCombos(row.act)
        if ui.hover(kr) and (picked >= 0 or own.len == 0): d.startCapture(ui, row.act, picked)
        elif dbl: d.startCapture(ui, row.act, if own.len > 0: 0 else: -1)
        else: d.select(row)
    elif not added and picked >= 0 and w.buttonPressed[MouseRight] and not wasCapturing:
      let k = c.builtinCombos(row.act)[picked]
      d.select(row)
      c.removeCombo(row.act, k)
      d.noteFor = row.act
      d.noteAdded = -1
      d.keyNote = row.act.about.label & ": " & $k & " removed"
  if rows.len == 0:
    ui.textIn("No matching commands", inner, colTextDim, FontSmall, h = CenterAlign)
  ui.sk.popClipRect()
  ui.hitClip = outerClip
  # The cell being typed in went out of view: no command picked.
  if d.cmdEdit >= 0 and not cmdDrawn: d.endCmd(ui)
  p.y = list.y + list.h + 8

  let isAdded = cur >= 0 and d.selAdded >= 0
  let isCmd = cur >= 0 and d.selAdded < 0
  const bw = 110'f32
  let by = p.y
  proc at(i: int): Rect = rect(list.x + i.float32 * (bw + 8), by, bw, 28)
  if ui.button("o-keyadd", "Add", at(0), true): d.addRow(ui, c)
  if ui.hover(at(0)): ui.tip(at(0), "A key of your own for any command, which can be global (Insert)")
  if ui.button("o-keyremove", "Remove", at(1),
      isAdded or isCmd and c.builtinCombos(d.keySel).len > 0):
    if d.selAdded in 0 ..< c.addedKeys.len: d.removeAdded(c, d.selAdded)
    elif d.selAdded < 0: d.assignKeys(c, d.keySel, @[])
  if ui.button("o-keyreset", "Default", at(2), isCmd and not c.isDefault(d.keySel)):
    d.assignKeys(c, d.keySel, d.keySel.defaults)
  let allR = rect(p.x + p.w - 150, p.y, 150, 28)
  # The desktop's own settings for the global keys, where one it gave no key
  # gets one (KDE asks only once).
  let deskR = rect(at(3).x, by, 130, 28)
  if d.canConfigureGlobal and c.addedKeys.anyIt(it.global) and deskR.x + deskR.w + 8 <= allR.x:
    if ui.textButton("o-keydesk", deskR, "Desktop keys..."):
      d.request = prDesktopKeys
    if ui.hover(deskR): ui.tip(deskR, "The desktop's settings for the global keys")
  if c.keys.len > 0:
    if ui.textButton("o-keyresetall", allR, "Reset all keys"):
      c.keys.clear()
      d.noteFor = d.keySel
      d.noteAdded = -1
      d.keyNote = "Every command's own keys are back to their defaults; the added ones stay."
    if ui.hover(allR): ui.tip(allR, "The commands' own keys back to their defaults; added keys stay")
  else:
    ui.rect(allR, colPanelRaised)
    ui.border(allR, colBorder)
    ui.textIn("Reset all keys", allR, colTextDisabled, h = CenterAlign)
  p.y += 34
  # The rows or the buttons may have changed the selection since (Remove
  # took the last added key, a click asked for a command's key...).
  let onAdded = d.selAdded in 0 ..< c.addedKeys.len and
    (isAdded or d.capturing or d.cmdEdit >= 0)
  let (gwarn, gtext) = if onAdded: d.globalStatus(c, d.selAdded) else: (false, "")
  let noteHere = d.keyNote.len > 0 and
    (if onAdded: d.noteAdded == d.selAdded else: d.noteAdded < 0 and d.noteFor == d.keySel)
  let note =
    if d.capturing:
      let name = if onAdded: c.addedLabel(d.selAdded) else: d.keySel.about.label
      if onAdded and not findAction(c.addedKeys[d.selAdded].action).ok: "Press the key; Esc cancels."
      else: "Press a key for \"" & name & "\"; Esc cancels."
    elif d.cmdEdit >= 0: "Type to find the command; Enter, Tab or a click picks it, Esc cancels."
    elif clashes.card > 0: "The yellow commands share a key: change one of them to save."
    elif noteHere: d.keyNote
    elif gtext.len > 0: gtext
    elif onAdded: "Tick Global to make it work while other programs have the keyboard. F2 picks another command."
    else: "Click a key to change it, right-click to remove it. Add gives a command another key."
  let warn = not d.capturing and d.cmdEdit < 0 and
    (clashes.card > 0 or (note == gtext and gwarn))
  ui.textIn(ui.ellipsize(note, p.w - 8, FontSmall), rect(p.x + 8, p.y, p.w - 8, 18),
    if d.capturing or d.cmdEdit >= 0: colAccent elif warn: colWarning else: colTextDim, FontSmall)
  p.y += 18

proc playbackPage(ui: Ui, c: var Config, p: var Pane) =
  ui.group(p, "Display")
  ui.checkRow(p, "o-awake", "Keep the monitor on while playing video", c.keepDisplayOn)
  ui.hint(p, "Stops the system from blanking or turning off the screen during video playback.")
  ui.group(p, "Track preference")
  ui.textRow(p, "o-slang", "Subtitles", c.subLangs, "e.g. eng, jpn")
  ui.textRow(p, "o-alang", "Audio", c.audioLangs, "e.g. jpn, eng")
  ui.hint(p, "Language codes in order of preference; the first matching track is picked on open.")
  ui.group(p, "Seek bar")
  ui.checkRow(p, "o-prev", "Show thumbnail preview on hover", c.seekPreview)
  ui.checkRow(p, "o-snap", "Hold Shift to snap to chapters", c.snapWithShift)
  ui.hint(p, if c.snapWithShift: "Seeking snaps to chapters only while Shift is held."
             else: "Seeking snaps to chapters; hold Shift to seek freely.")
  ui.checkRow(p, "o-bmch", "Bookmarks as chapters", c.bookmarksAsChapters)
  ui.hint(p, "Next/previous chapter stops at bookmarks; the seek bar titles parts by them.")
  ui.group(p, "Steps")
  ui.numberRow(p, "o-rate", "Playback rate", c.rateStep, 0.05, 0.05, 2, 2)
  var jumpMs = c.seekStep * 1000
  ui.numberRow(p, "o-jump", "Jump (milliseconds)", jumpMs, 100, 1, 600_000)
  c.seekStep = round(jumpMs) / 1000
  ui.numberRow(p, "o-vol", "Volume", c.volumeStep, 0.5, 0.5, 50, 1)
  var samples = c.sampleStep.float
  ui.numberRow(p, "o-samples", "Samples (sound only)", samples, 100, 1, 10_000_000)
  c.sampleStep = int(round(samples))

proc onlinePage(ui: Ui, c: var Config, p: var Pane) =
  ui.group(p, "Sign-in for age-restricted videos")
  ui.textRow(p, "o-cookies", "Sign in with", c.signInCookies, "auto")
  ui.hint(p, "Browser whose cookies yt-dlp uses when a video asks to sign in (age-restricted).")
  ui.hint(p, "auto tries each installed browser; none turns it off; or brave, chrome, firefox...")

  ui.group(p, "Bandwidth")
  ui.radioRow(p, "o-sqbest", "Best quality (highest resolution, frame rate and audio)",
    c.streamQuality, sqBest)
  ui.radioRow(p, "o-sqlimit", "Limit resolution to:", c.streamQuality, sqLimit)
  # The heights to pick from, on a line of their own under it; picking one
  # picks the limit too.
  const Heights = [2160, 1440, 1080, 720, 480, 360, 240]
  if ui.show(p, "Limit resolution to:", Heights.mapIt($it & "p").join(" ")):
    var x = p.x + 32
    for h in Heights:
      let label = $h & "p"
      if ui.radioButton(&"o-sqh{h}", vec2(x, p.y + 2), label,
                        c.streamQuality == sqLimit and c.streamMaxHeight == h):
        c.streamQuality = sqLimit
        c.streamMaxHeight = h
      x += 24 + ui.textSize(label).x + 14
    p.y += Row
  ui.radioRow(p, "o-sqlow", "Lowest quality (uses the least data)", c.streamQuality, sqLowest)
  ui.radioRow(p, "o-sqaudio", "Audio only (no video is downloaded)", c.streamQuality, sqAudioOnly)
  p.gap
  ui.checkRow(p, "o-sqfps", "Limit frame rate to 30 fps", c.streamMaxFps30)
  ui.checkRow(p, "o-sqaudiosmall", "Lower-bitrate audio", c.streamSmallAudio)
  ui.checkRow(p, "o-sqsave", "Also when saving links (File > Save, command lines)", c.streamOnSave)
  ui.hint(p, "Applies to links opened from now on; cached media plays as it was cached.")
  ui.hint(p, "When nothing fits a limit, the smallest version available is fetched instead.")

proc coversPage(ui: Ui, c: var Config, p: var Pane) =
  ui.group(p, "Front cover")
  ui.checkRow(p, "o-cover", "Show an audio file's front cover", c.showCover)
  ui.hint(p, "Animated GIFs move at their own pace, playing or paused.")
  ui.checkRow(p, "o-coverfile", "Show a picture named after the audio file instead", c.showFileCover)
  ui.hint(p, "Song.jpg for song.mp3: shown over the cover inside the file and the folder picture.")
  if ui.show(p, "Folder pictures", c.coverNames):
    ui.textIn("Folder pictures", rect(p.x + 8, p.y, LabelW, 26), colText)
    discard ui.textArea("o-covernames", rect(p.x + 8 + LabelW, p.y, max(120'f32, p.w - LabelW - 8), 144),
      c.coverNames, "e.g. folder")
    p.y += 144 + 4
  ui.hint(p, "Without a cover inside it, the picture found by the first line that finds one, top to bottom.")
  ui.hint(p, "* and ? are wildcards, / goes into a folder and ../ up one: art/*front*.*, ../folder.*")
  ui.hint(p, "Fields and functions: %album%, %artist%, %filename%, %directoryname%, $substr(%filename%,1,4),")
  ui.hint(p, "$left, $right, $lower, $upper, $replace, $if2, [...] (left out without its fields).")
  ui.hint(p, "Letter case doesn't matter; a line without an extension takes any picture's (folder).")

proc visualizerPage(ui: Ui, c: var Config, p: var Pane) =
  ui.group(p, "Visualizer")
  ui.checkRow(p, "o-visualizer", "Show the visualizer for sound without a picture", c.showVisualizer)
  ui.hint(p, "AVS presets, playing to what you hear. Add your own .avs files")
  ui.hint(p, "to the presets folder (right-click the video: Visualizer).")
  ui.numberRow(p, "o-avsbeat", "Beat threshold (%)", c.avsBeatThreshold, 5, 0, 400)
  ui.hint(p, "How loud the sound must be for beats: 100 is Winamp's, lower makes quiet music beat")
  ui.hint(p, "(ReplayGain makes it quieter), 0 lets any sound. Presets can still beat by themselves.")
  ui.numberRow(p, "o-avssens", "Beat sensitivity (%)", c.avsBeatSensitivity, 10, 0, 300)
  ui.hint(p, "How readily beats come at any loudness: 100 is Winamp's, 200 about twice the beats,")
  ui.hint(p, "300 the most. Presets that pass on every Nth beat (Custom BPM) change more often too.")

proc audioFilesPage(d: OptionsDialog, ui: Ui, c: var Config, p: var Pane) =
  ui.group(p, "Tracker chart")
  ui.checkRow(p, "o-trackerchart", "Show the tracker chart (MOD, XM, IT, MIDI...)", c.showTrackerChart)
  ui.hint(p, "Each channel's notes, scrolling as they play. Modules need libopenmpt.")
  ui.group(p, "MIDI files")
  if ui.folderRow(p, "o-soundfont", "SoundFont", c.soundFont, "None: only one beside the file"):
    d.request = prBrowseSoundFont
  ui.fileNote(p, c.soundFont)
  ui.hint(p, "MIDI, HMI and XMI files play through FluidSynth with a SoundFont (.sf2, .sf3): one in")
  ui.hint(p, "the file's folder, else this one. Without either, they don't play.")
  ui.group(p, "Very short files")
  ui.checkRow(p, "o-shortaudio", "Add delay after very short files", c.shortAudioDelay)
  ui.numberRow(p, "o-shortaudioms", "Delay (milliseconds)", c.shortAudioMs, 50, 1, 60_000)
  ui.hint(p, "A file shorter than this is followed by this much silence before the next item.")

proc pluginPage(ui: Ui, c: var Config, p: var Pane, slot: OptionsPage) =
  ## A plugin's page: its items as the player's own rows, their values its
  ## settings (set only as they change).
  let pg = pluginPages[slot]
  if pg.options.items == nil: return
  for it in pg.options.items():
    let id = "o-" & pg.id & "-" & it.key
    var cur = c.pluginSetting(pg.id, it.key)
    if cur == nil: cur = it.default
    case it.kind
    of okGroup: ui.group(p, it.label)
    of okHint: ui.hint(p, it.label)
    of okCheck:
      var v = cur != nil and cur.kind == JBool and cur.getBool
      let was = v
      ui.checkRow(p, id, it.label, v)
      if v != was: c.setPluginSetting(pg.id, it.key, %v)
    of okRadio:
      var v = $cur
      let option = $it.value
      ui.radioRow(p, id & "-" & option, it.label, v, option)
      if v == option and $cur != option: c.setPluginSetting(pg.id, it.key, it.value)
    of okNumber:
      var v = if cur != nil and cur.kind in {JFloat, JInt}: cur.getFloat else: 0.0
      let was = v
      ui.numberRow(p, id, it.label, v, it.step, it.lo, it.hi, it.decimals)
      if v != was: c.setPluginSetting(pg.id, it.key, %v)

proc replayGainPage(ui: Ui, c: var Config, p: var Pane) =
  ui.group(p, "Mode")
  ui.radioRow(p, "o-rgoff", "Off", c.replayGain, rgOff)
  ui.radioRow(p, "o-rgtrack", "Track gain (every file at the same loudness)", c.replayGain, rgTrack)
  ui.radioRow(p, "o-rgalbum", "Album gain (albums keep their quiet and loud songs)", c.replayGain, rgAlbum)
  ui.hint(p, "Uses the loudness values stored in a file's tags; files aren't scanned for them.")
  ui.hint(p, "Album gain falls back to track gain for files with no album values.")
  ui.group(p, "Gain")
  ui.numberRow(p, "o-rgpreamp", "Pre-amp (dB)", c.replayGainPreamp, 0.5, -15, 15, 1)
  ui.hint(p, "Added to every file's ReplayGain value; positive values play louder.")
  ui.numberRow(p, "o-rgfallback", "Without ReplayGain (dB)", c.replayGainFallback, 0.5, -30, 15, 1)
  ui.hint(p, "The gain for files without ReplayGain values (videos too) while ReplayGain is on.")
  p.gap
  ui.checkRow(p, "o-rgclip", "Prevent clipping", c.replayGainNoClip)
  ui.hint(p, "Lowers the gain when it would push the file's peak past full scale.")

proc fmtLeft(secs: float): string =
  ## Time left as the Media Cache list shows it: the larger unit alone, the
  ## next one beside it while that's 1 (3d, 1d 4h, 20h, 1h 05m, 34m).
  let m = max(0, int(secs / 60))
  let (d, h, mm) = (m div 1440, m div 60 mod 24, m mod 60)
  if d > 1: &"{d}d"
  elif d == 1: &"1d {h}h"
  elif h > 1: &"{h}h"
  elif h == 1: &"1h {mm:02}m"
  else: &"{mm}m"

proc webPage(d: OptionsDialog, ui: Ui, c: var Config, p: var Pane, bottom: float32) =
  let web = d.web
  ui.group(p, "Cache folder")
  const bw = 96'f32
  const lw = 110'f32            # narrower labels: the folder field has two buttons
  proc pct(part, whole: float): string =
    let v = 100 * part / whole
    if v < 10: formatFloat(v, ffDecimal, 1) & "%" else: $int(round(v)) & "%"
  var usage = fmtBytes(web.used.float)
  if c.webSizeOn: usage.add "  (" & pct(web.used.float, float(c.webSizeGB.int64 shl 30)) &
    &" of {c.webSizeGB} GiB)"
  elif web.total > 0: usage.add "  (" & pct(web.used.float, web.total.float) & " of the disk)"
  if web.free >= 0: usage.add "  " & fmtBytes(web.free.float) & " free"
  if ui.show(p, "Space taken", usage, "Clear cache"):
    ui.textIn("Space taken", rect(p.x + 8, p.y, lw, 26), colText)
    let uw = p.w - lw - 8 - 128
    ui.textIn(ui.ellipsize(usage, uw), rect(p.x + 8 + lw, p.y, uw, 26), colTextDim)
    let clearR = rect(p.x + p.w - 120, p.y, 120, 26)
    if d.confirmClear:
      if ui.textButton("o-webclear-yes", clearR, "Really clear?", primary = true):
        d.confirmClear = false
        d.request = prClearWeb
      elif ui.pressed() and not ui.hover(clearR): d.confirmClear = false
    elif ui.button("o-webclear", "Clear cache", clearR, web.items.len > 0 or web.used > 0):
      d.confirmClear = true
    p.y += Row + 4
  if ui.show(p, "Folder", c.webDir, defaultSaveDir()):
    ui.textIn("Folder", rect(p.x + 8, p.y, lw, 26), colText)
    let fw = max(120'f32, p.w - lw - 8 - 2 * (bw + 8))
    discard ui.textField("o-webdir", rect(p.x + 8 + lw, p.y, fw, 26), c.webDir,
      defaultSaveDir())
    if ui.textButton("o-webdir-browse", rect(p.x + 16 + lw + fw, p.y, bw, 26), "Browse..."):
      d.request = prBrowseWeb
    if ui.textButton("o-webdir-open", rect(p.x + 24 + lw + fw + bw, p.y, bw, 26), "Open"):
      d.request = prOpenWebDir
    p.y += Row + 4
  ui.hint(p, "Online media is cached here as it streams, and plays from disk when opened again.")
  if p.follows and c.webDir.expandPath notin ["", web.dir]:
    ui.textIn("Applied on OK; what's cached in the current folder stays there.",
      rect(p.x + 8, p.y - 2, p.w - 8, 18), colAccent, FontSmall)
    p.y += 20

  ui.group(p, "Delete automatically")
  ui.toggleNumberRow(p, "o-webkeep", "Delete after (hours)", c.webKeepOn, c.webKeepHours, 1, 1, 87600)
  ui.toggleNumberRow(p, "o-webcount", "Keep at most (items)", c.webCountOn, c.webCount, 1, 1, 10000)
  ui.toggleNumberRow(p, "o-websize", "Max. disk space (GiB)", c.webSizeOn, c.webSizeGB, 1, 1, 100000)
  ui.hint(p, "Checked on OK, at start and as media is cached; the least recently opened go first.")

  ui.group(p, "Cached media")
  if p.find.len > 0:            # the matching links; a click opens the page
    for it in web.items:
      let title = if it.title.len > 0: it.title else: it.url
      if ui.show(p, title, it.url): discard ui.resultRow(p, title, fmtBytes(it.bytes.float), 90)
    return
  # Checked items still cached; the list may have changed since.
  var picked: seq[string]
  for it in web.items:
    if it.url in d.webPicked: picked.add it.url
  d.webPicked = picked
  if ui.iconButton("o-webdel", rect(p.x + 8, p.y + 2, 26, 24), "trash20", "Delete selected",
      enabled = picked.len > 0, toggled = true, toggledCol = colError):
    d.request = prDeleteWeb
  if ui.textButton("o-webshow", rect(p.x + 42, p.y, 190, 28), "Open containing folder"):
    d.request = prOpenWebDir
  let count = &"{web.items.len} item(s)" & (if picked.len > 0: &", {picked.len} selected" else: "")
  ui.textIn(count, rect(p.x + 240, p.y, p.w - 240, 28), colTextDim, FontSmall, h = RightAlign)
  p.y += 36

  const rowH = 24'f32
  const sizeW = 76'f32
  const savedW = 140'f32
  const dateW = 120'f32
  const leftW = 84'f32
  let list = rect(p.x + 8, p.y, p.w - 8, max(160'f32, bottom - p.y - 8))
  ui.rect(list, colBackground)
  ui.border(list, colBorder)
  # Header: a box checking every item, and the columns' names.
  let head = rect(list.x + 1, list.y + 1, list.w - 2, rowH)
  let titleW = head.w - 32 - savedW - sizeW - dateW - leftW
  var all = web.items.len > 0 and picked.len == web.items.len
  if ui.checkbox("o-weball", vec2(head.x + 8, head.y + 1), "", all):
    d.webPicked = @[]
    if all:
      for it in web.items: d.webPicked.add it.url
  var x = head.x + 32
  for (name, cw) in [("Title", titleW), ("Saved", savedW), ("Size", sizeW), ("Last opened", dateW),
      ("Removed in", leftW)]:
    ui.textIn(name, rect(x, head.y, cw - 8, rowH), colTextDim, FontSmall)
    x += cw
  ui.rect(rect(head.x, head.y + rowH, head.w, 1), colBorder)

  let inner = rect(list.x + 1, head.y + rowH + 1, list.w - 2, list.h - rowH - 3)
  let maxScroll = max(0'f32, web.items.len.float32 * rowH - inner.h)
  if ui.hover(inner) and ui.scroll() != 0:
    d.webScroll += ui.scroll() * rowH / 3
    ui.scrollConsumed = true
  d.webScroll = clamp(d.webScroll, 0, maxScroll)
  let outerClip = ui.hitClip
  ui.hitClip = inner
  ui.sk.pushClipRect(inner)
  let now = epochTime()
  for n, it in web.items:
    let row = rect(inner.x, inner.y + n.float32 * rowH - d.webScroll, inner.w, rowH)
    if row.y + rowH < inner.y or row.y > inner.y + inner.h: continue
    let on = it.url in d.webPicked
    let hov = ui.hover(row)
    if hov: ui.rect(row, colHover)
    let box = rect(row.x + 8, row.y + 4, 16, 16)
    ui.rect(box, if on: colAccent else: colPanelRaised)
    ui.border(box, if hov: colAccent else: colBorder)
    if on: ui.icon("check16", box.xy + box.wh / 2, colOnAccent)
    var x = row.x + 32
    let title = if it.title.len > 0: it.title else: it.url
    let tr = rect(x, row.y, titleW - 8, rowH)
    ui.textIn(ui.ellipsize(title, tr.w), tr, colText)
    if ui.hover(tr): ui.tip(tr, it.url)
    x += titleW
    let saved =
      if it.duration > 0 and it.saved >= it.duration - 1: "Complete"
      elif it.duration > 0: fmtTime(it.saved, dur = it.duration) & " / " & fmtTime(it.duration)
      else: fmtTime(it.saved)
    ui.textIn(saved, rect(x, row.y, savedW - 8, rowH), colTextDim, FontSmall)
    x += savedW
    ui.textIn(fmtBytes(it.bytes.float), rect(x, row.y, sizeW - 8, rowH), colTextDim, FontSmall)
    x += sizeW
    let date = if it.used > 0: fromUnix(int64(it.used)).local.format("yyyy-MM-dd HH:mm") else: ""
    ui.textIn(date, rect(x, row.y, dateW - 8, rowH), colTextDim, FontSmall)
    x += dateW
    # Options' own Delete after, previewed before OK applies it.
    if c.webKeepOn and it.used > 0:
      let left = fmtLeft(it.used + c.webKeepHours.float * 3600 - now)
      ui.textIn(left, rect(x, row.y, leftW - 8, rowH), colTextDim, FontSmall)
    if hov and ui.pressed():
      ui.pressId = "o-web" & $n
      ui.consumeClick()
    if hov and ui.window.buttonReleased[MouseLeft] and ui.pressId == "o-web" & $n:
      if on: d.webPicked.delete(d.webPicked.find(it.url))
      else: d.webPicked.add it.url
    if hov and ui.pressed(MouseRight): ui.consumeClick()
    if hov and ui.released(MouseRight):
      # The row right-clicked, then the ones checked, in the list's order.
      d.webCtx = @[it.url]
      for o in web.items:
        if o.url in d.webPicked and o.url != it.url: d.webCtx.add o.url
      d.ctxPos = ui.mouse
      d.request = prWebContext
  if web.items.len == 0:
    ui.textIn("Nothing cached", inner, colTextDim, FontSmall, h = CenterAlign)
  ui.sk.popClipRect()
  ui.hitClip = outerClip
  p.y = list.y + list.h + 8

const SubSwatches = ["#FFFFFF", "#FFF3A0", "#FFE000", "#7FE8FF", "#A0A0A0", "#000000"]
  ## Options > Subtitles: colors one click away

const PickerFocus = "o-picker"  ## focusId while a color picker is open

proc hexColor(hex: string): Color =
  parseHtmlColor("#" & hex.strip.strip(trailing = false, chars = {'#'}))

proc hsvHex(h, s, v: float): string =
  ## Hue, saturation, value (0..1) as #RRGGBB.
  let k = (h mod 1) * 6
  proc f(n: float): float =
    let t = (n + k) mod 6
    v - v * s * clamp(min(t, 4 - t), 0, 1)
  "#" & toHex(int(round(f(5) * 255)), 2) & toHex(int(round(f(3) * 255)), 2) &
    toHex(int(round(f(1) * 255)), 2)

proc hexHsv(hex: string): (float, float, float) =
  let c = hexColor(hex)
  let (r, g, b) = (c.r.float, c.g.float, c.b.float)
  let v = max(r, max(g, b))
  let d = v - min(r, min(g, b))
  let s = if v > 0: d / v else: 0.0
  var h = 0.0
  if d > 0:
    h = (if v == r: (g - b) / d elif v == g: 2 + (b - r) / d else: 4 + (r - g) / d) / 6
    if h < 0: h += 1
  (h, s, v)

proc rgbHex(rgb: (float, float, float)): string =
  proc b(v: float): string = toHex(int(round(clamp(v, 0, 1) * 255)), 2)
  "#" & b(rgb[0]) & b(rgb[1]) & b(rgb[2])

proc openPicker(d: OptionsDialog, ui: Ui, id, value: string, at: Rect) =
  d.picker = id
  d.pickAt = at
  d.pickFrom = if value.validColor: value else: "#FFFFFF"
  (d.pickH, d.pickS, d.pickV) = hexHsv(d.pickFrom)
  d.pickNew = false
  d.pickClose = false
  d.pickDrag = 0
  ui.focusId = PickerFocus      # the window's own keys (Esc, Enter, Tab) stand back
  ui.navVisible = false

const
  PickPad = 10'f32
  PickSq = vec2(200, 160)       ## saturation (across) / value (down) square
  PickHueW = 18'f32
  PickFootH = 26'f32
  PickSwatch = 20'f32           ## saved colors, in a row under the footer
  PickSwatchStep = 24'f32
  MaxSwatches = 9               ## as many as the row fits

proc pickerRect(d: OptionsDialog, ui: Ui): Rect =
  ## Below the swatch, or above it when the window ends first.
  let w = PickPad * 3 + PickSq.x + PickHueW
  let h = PickPad * 4 + PickSq.y + PickFootH + PickSwatch
  let a = d.pickAt
  let y = if a.y + a.h + 4 + h <= ui.size.y - 4: a.y + a.h + 4 else: max(4'f32, a.y - 4 - h)
  rect(clamp(a.x, 4, max(4'f32, ui.size.x - w - 4)), y, w, h)

proc pickerParts(r: Rect): tuple[sq, hue, old, cur, screen, save, saved: Rect] =
  let sq = rect(r.x + PickPad, r.y + PickPad, PickSq.x, PickSq.y)
  let fy = sq.y + sq.h + PickPad
  let right = r.x + r.w - PickPad
  (sq, rect(sq.x + sq.w + PickPad, sq.y, PickHueW, sq.h),
   rect(sq.x, fy, 30, PickFootH), rect(sq.x + 30, fy, 30, PickFootH),
   rect(right - PickFootH * 2 - 4, fy, PickFootH, PickFootH), rect(right - PickFootH, fy, PickFootH, PickFootH),
   rect(sq.x, fy + PickFootH + PickPad, right - sq.x, PickSwatch))

proc savedAt(row: Rect, m: Vec2, count: int): int =
  ## The saved color under m, or -1.
  if not m.inside(row): return -1
  let i = int((m.x - row.x) / PickSwatchStep)
  if i < count and m.x - row.x - i.float32 * PickSwatchStep < PickSwatch: i else: -1

proc pickerInput(d: OptionsDialog, ui: Ui, c: var Config) =
  ## Before anything else is drawn: the open picker takes the mouse and keys.
  var shot = spIdle
  var rgb: (float, float, float)
  if d.screenPicking:
    shot = pollScreenPick(rgb)
    if shot != spWaiting: d.screenPicking = false
    if shot == spFailed: d.screenNote = "The desktop couldn't pick a color"
  if d.picker.len == 0 or d.pickClose: return
  let w = ui.window
  let r = d.pickerRect(ui)
  let parts = r.pickerParts
  let m = ui.mouse
  let was = (d.pickH, d.pickS, d.pickV)
  if shot == spPicked: (d.pickH, d.pickS, d.pickV) = hexHsv(rgbHex(rgb))
  let saved = parts.saved.savedAt(m, c.colorSwatches.len)
  if w.buttonPressed[MouseLeft]:
    if m.inside(parts.sq): d.pickDrag = 1
    elif m.inside(parts.hue): d.pickDrag = 2
    elif m.inside(parts.old): (d.pickH, d.pickS, d.pickV) = hexHsv(d.pickFrom)
    elif m.inside(parts.screen):
      if not d.screenPicking and d.screenNote.len == 0:
        if startScreenPick(): d.screenPicking = true
        else: d.screenNote = "Picking on screen isn't available on this desktop"
    elif m.inside(parts.save):
      let hex = hsvHex(d.pickH, d.pickS, d.pickV)
      let i = c.colorSwatches.find(hex)
      if i >= 0: c.colorSwatches.delete(i)
      c.colorSwatches.insert(hex, 0)
      if c.colorSwatches.len > MaxSwatches: c.colorSwatches.setLen(MaxSwatches)
    elif saved >= 0: (d.pickH, d.pickS, d.pickV) = hexHsv(c.colorSwatches[saved])
    elif not m.inside(r) and not d.screenPicking: d.pickClose = true
  elif w.buttonPressed[MouseRight]:
    if saved >= 0: c.colorSwatches.delete(saved)
    elif not m.inside(r) and not d.screenPicking: d.pickClose = true
  if not w.buttonDown[MouseLeft]: d.pickDrag = 0
  case d.pickDrag
  of 1:
    d.pickS = clamp((m.x - parts.sq.x) / parts.sq.w, 0, 1)
    d.pickV = 1 - clamp((m.y - parts.sq.y) / parts.sq.h, 0, 1)
  of 2: d.pickH = clamp((m.y - parts.hue.y) / parts.hue.h, 0, 0.9999)
  else: discard
  if m.inside(parts.hue) and ui.scroll() != 0:
    d.pickH = clamp(d.pickH + (if ui.scroll() < 0: -0.01 else: 0.01), 0, 0.9999)
  if w.buttonPressed[KeyEscape]:
    (d.pickH, d.pickS, d.pickV) = hexHsv(d.pickFrom)
    d.pickClose = true
  elif w.buttonPressed[KeyEnter] or w.buttonPressed[NumpadEnter]: d.pickClose = true
  if (d.pickH, d.pickS, d.pickV) != was or w.buttonPressed[KeyEscape]:
    d.pickHex = hsvHex(d.pickH, d.pickS, d.pickV)
    if w.buttonPressed[KeyEscape]: d.pickHex = d.pickFrom
    d.pickNew = true
  ui.captured = true            # nothing under the picker reacts

proc drawPicker(d: OptionsDialog, ui: Ui, cfg: Config) =
  if d.picker.len == 0: return
  let r = d.pickerRect(ui)
  let parts = r.pickerParts
  ui.sk.pushLayer(PopupsLayer)
  defer: ui.sk.popLayer()
  ui.rect(rect(r.x + 3, r.y + 3, r.w, r.h), rgbx(0, 0, 0, 90))  # shadow
  ui.rect(r, colPopup)
  ui.border(r, colBorder)
  let hue = hexColor(hsvHex(d.pickH, 1, 1)).rgbx
  let white = rgbx(255, 255, 255, 255)
  let black = rgbx(0, 0, 0, 255)
  let clear = rgbx(0, 0, 0, 0)
  ui.gradient(parts.sq, white, hue, hue, white)
  ui.gradient(parts.sq, clear, clear, black, black)
  ui.border(parts.sq, colBorder)
  let c = vec2(parts.sq.x + d.pickS.float32 * parts.sq.w, parts.sq.y + (1 - d.pickV.float32) * parts.sq.h)
  ui.sk.pushClipRect(parts.sq)
  ui.border(rect(c.x - 6, c.y - 6, 12, 12), black, 1)
  ui.border(rect(c.x - 5, c.y - 5, 10, 10), white, 2)
  ui.sk.popClipRect()
  let seg = parts.hue.h / 6
  for i in 0 ..< 6:
    let top = hexColor(hsvHex(i / 6, 1, 1)).rgbx
    let bottom = hexColor(hsvHex((i + 1) / 6, 1, 1)).rgbx
    ui.gradient(rect(parts.hue.x, parts.hue.y + i.float32 * seg, parts.hue.w, seg), top, top, bottom, bottom)
  ui.border(parts.hue, colBorder)
  let hy = parts.hue.y + d.pickH.float32 * parts.hue.h
  ui.rect(rect(parts.hue.x - 3, hy - 2, parts.hue.w + 6, 4), black)
  ui.rect(rect(parts.hue.x - 2, hy - 1, parts.hue.w + 4, 2), white)
  ui.rect(parts.old, hexColor(d.pickFrom).rgbx)
  ui.rect(parts.cur, hexColor(hsvHex(d.pickH, d.pickS, d.pickV)).rgbx)
  ui.border(rect(parts.old.x, parts.old.y, 60, PickFootH), colBorder)
  ui.textIn(hsvHex(d.pickH, d.pickS, d.pickV), rect(parts.cur.x + parts.cur.w + 10, parts.cur.y, 80, PickFootH), colText)
  let m = ui.mouse
  proc button(r: Rect, icon: string, on, enabled: bool) =
    let hov = enabled and m.inside(r)
    if hov: ui.rect(r, if ui.down(): colPressed else: colHover)
    ui.icon(icon & "16", r.xy + r.wh / 2,
      if not enabled: colTextDisabled elif on: colAccent elif hov: colWhite else: colText)
  button(parts.screen, "eyedropper", d.screenPicking, d.screenNote.len == 0)
  button(parts.save, "plus", false, true)
  for i, hex in cfg.colorSwatches:
    let s = rect(parts.saved.x + i.float32 * PickSwatchStep, parts.saved.y, PickSwatch, PickSwatch)
    ui.rect(s, hexColor(hex).rgbx)
    ui.border(s, if m.inside(s): colAccent else: colBorder)
  if cfg.colorSwatches.len == 0:
    ui.textIn("Saved colors show here", parts.saved, colTextDim, FontSmall)
  template tip(at: Rect, s: string) =
    if m.inside(at):
      ui.tooltip = s
      ui.tooltipAnchor = at
  tip(parts.old, "Back to " & d.pickFrom & " (Esc)")
  tip(parts.screen, if d.screenNote.len > 0: d.screenNote
                    elif d.screenPicking: "Picking on screen..."
                    else: "Pick a color anywhere on screen")
  tip(parts.save, "Save this color")
  let saved = parts.saved.savedAt(m, cfg.colorSwatches.len)
  if saved >= 0:
    tip(parts.saved, cfg.colorSwatches[saved] & "  (right-click: remove)")

proc colorRow(d: OptionsDialog, ui: Ui, p: var Pane, id, label: string, value: var string,
              opacity: var float) =
  ## A #RRGGBB field with its swatch (click: a color picker), an opacity in
  ## percent and a few colors to pick from.
  if d.picker == id:
    if d.pickNew:
      value = d.pickHex
      d.pickNew = false
    if d.pickClose:
      d.picker = ""
      if ui.focusId == PickerFocus: ui.focusId = ""
  if not ui.show(p, label, value): return
  ui.textIn(label, rect(p.x + 8, p.y, LabelW, 26), colText)
  var x = p.x + 8 + LabelW
  let ok = value.validColor
  let sw = rect(x, p.y, 26, 26)
  if d.picker == id: d.pickAt = sw  # follows the page
  if ui.hover(sw):
    ui.tip(sw, "Pick a color")
    if ui.pressed():
      ui.consumeClick()
      d.openPicker(ui, id, value, sw)
  if ok:
    var col = parseHtmlColor("#" & value.strip.strip(trailing = false, chars = {'#'}))
    col.a = clamp(opacity, 0, 100) / 100
    ui.rect(sw, colBackground)
    ui.rect(sw, col.rgbx)
  else:
    ui.rect(sw, colBackground)
    ui.textIn("?", sw, colAccent, h = CenterAlign)
  ui.border(sw, if ui.hover(sw) or d.picker == id: colAccent else: colBorder)
  x += 32
  discard ui.textField(id, rect(x, p.y, 90, 26), value, "#RRGGBB")
  x += 98
  discard ui.numberField(id & "-a", rect(x, p.y, 110, 26), opacity, 5, 0, 100)
  ui.textIn("%", rect(x + 114, p.y, 20, 26), colTextDim)
  x += 140
  for i, hex in SubSwatches:
    let r = rect(x + i.float32 * 24, p.y + 3, 20, 20)
    if r.x + r.w > p.x + p.w: break
    let hov = ui.hover(r)
    ui.rect(r, parseHtmlColor(hex).rgbx)
    ui.border(r, if hov: colAccent else: colBorder)
    if hov:
      ui.tip(r, hex)
      if ui.pressed():
        ui.pressId = id & "-sw" & $i
        ui.consumeClick()
      if ui.window.buttonReleased[MouseLeft] and ui.pressId == id & "-sw" & $i:
        value = hex
  p.y += Row + 4
  if not ok:
    ui.textIn("Not a color; type it as #RRGGBB.", rect(p.x + 8 + LabelW, p.y - 2, p.w - LabelW - 8, 18),
      colAccent, FontSmall)
    p.y += 20


const
  FontFocus = "o-sfont"         ## the Font field's id
  FontRowH = 22'f32             ## a row of its list
  FontRows = 12                 ## rows the list shows at once

proc fontMatches(d: OptionsDialog): seq[string] =
  let q = d.fontQuery.strip.toLowerAscii
  for f in d.fonts:
    if q.len == 0 or q in f.toLowerAscii: result.add f

proc fontListRect(d: OptionsDialog, ui: Ui, n: int): Rect =
  ## Below the field, or above it when the window ends first.
  let h = max(1, min(n, FontRows)).float32 * FontRowH + 2
  let a = d.fontAt
  let y = if a.y + a.h + 2 + h <= ui.size.y - 4: a.y + a.h + 2 else: max(4'f32, a.y - 2 - h)
  rect(a.x, y, a.w, h)

proc showFontHi(d: OptionsDialog, n: int) =
  ## Scrolls the list so the highlighted row is in it.
  if d.fontHi >= 0:
    if d.fontHi < d.fontTop: d.fontTop = d.fontHi
    elif d.fontHi >= d.fontTop + FontRows: d.fontTop = d.fontHi - FontRows + 1
  d.fontTop = clamp(d.fontTop, 0, max(0, n - FontRows))

proc openFonts(d: OptionsDialog, query, current: string) =
  ## Shows the list narrowed to query, highlighting current (or the first
  ## font starting with the query).
  if not d.fontsLoaded:
    d.fonts = systemFonts()
    d.fontsLoaded = true
  d.fontOpen = true
  d.fontQuery = query
  let m = d.fontMatches
  d.fontHi = -1
  let cur = current.strip.toLowerAscii
  let q = query.strip.toLowerAscii
  for i, f in m:
    if f.toLowerAscii == cur:
      d.fontHi = i
      break
  if d.fontHi < 0 and q.len > 0:
    for i, f in m:
      if f.toLowerAscii.startsWith(q):
        d.fontHi = i
        break
  d.fontTop = d.fontHi - FontRows div 2
  d.showFontHi(m.len)

proc fontInput(d: OptionsDialog, ui: Ui, c: var Config) =
  ## Before anything else is drawn: the open font list takes the mouse over
  ## it, the arrows, Enter and Esc.
  if not d.fontOpen: return
  let w = ui.window
  let m = d.fontMatches
  let r = d.fontListRect(ui, m.len)
  let mouse = ui.mouse
  if mouse.inside(r):
    if ui.scroll() != 0:
      d.fontTop += (if ui.scroll() < 0: -3 else: 3)
      d.fontTop = clamp(d.fontTop, 0, max(0, m.len - FontRows))
      ui.scrollConsumed = true
    if w.buttonPressed[MouseLeft]:
      let i = d.fontTop + int((mouse.y - r.y - 1) / FontRowH)
      if i >= 0 and i < m.len:
        c.subFont = m[i]
        d.fontOpen = false
    ui.captured = true          # nothing under the list reacts
  elif w.buttonPressed[MouseLeft] and not mouse.inside(d.fontAt):
    d.fontOpen = false
  if w.buttonPressed[KeyDown] and m.len > 0:
    d.fontHi = min(d.fontHi + 1, m.high)
    d.showFontHi(m.len)
  elif w.buttonPressed[KeyUp] and m.len > 0:
    d.fontHi = max(d.fontHi - 1, 0)
    d.showFontHi(m.len)
  elif w.buttonPressed[KeyPageDown] and m.len > 0:
    d.fontHi = min(d.fontHi + FontRows, m.high)
    d.showFontHi(m.len)
  elif w.buttonPressed[KeyPageUp] and m.len > 0:
    d.fontHi = max(d.fontHi - FontRows, 0)
    d.showFontHi(m.len)
  if w.buttonPressed[KeyEnter] or w.buttonPressed[NumpadEnter]:
    if d.fontHi >= 0 and d.fontHi < m.len: c.subFont = m[d.fontHi]
    d.fontOpen = false
  elif w.buttonPressed[KeyEscape]:
    d.fontOpen = false

proc drawFonts(d: OptionsDialog, ui: Ui, c: Config) =
  if not d.fontOpen: return
  let m = d.fontMatches
  let r = d.fontListRect(ui, m.len)
  ui.sk.pushLayer(PopupsLayer)
  defer: ui.sk.popLayer()
  ui.rect(rect(r.x + 3, r.y + 3, r.w, r.h), rgbx(0, 0, 0, 90))  # shadow
  ui.rect(r, colPopup)
  ui.border(r, colBorder)
  ui.sk.pushClipRect(r)
  defer: ui.sk.popClipRect()
  if m.len == 0:
    ui.textIn(if d.fonts.len == 0: "No fonts found" else: "No matching fonts",
      rect(r.x + 8, r.y + 1, r.w - 16, FontRowH), colTextDim)
    return
  let mouse = ui.mouse
  let cur = c.subFont.strip.toLowerAscii
  for row in 0 ..< min(FontRows, m.len - d.fontTop):
    let i = d.fontTop + row
    let rr = rect(r.x + 1, r.y + 1 + row.float32 * FontRowH, r.w - 2, FontRowH)
    let hi = i == d.fontHi
    if hi: ui.rect(rr, colAccent)
    elif mouse.inside(rr): ui.rect(rr, colHover)
    let col = if hi: colOnAccent elif m[i].toLowerAscii == cur: colAccent else: colText
    ui.textIn(ui.ellipsize(m[i], rr.w - 20), rect(rr.x + 8, rr.y, rr.w - 16, rr.h), col)
  if m.len > FontRows:
    let th = max(16'f32, r.h * FontRows / m.len.float32)
    let ty = r.y + (r.h - th) * (d.fontTop.float32 / float32(m.len - FontRows))
    ui.rect(rect(r.x + r.w - 5, ty, 3, th), colTrack)

proc fontRow(d: OptionsDialog, ui: Ui, p: var Pane, value: var string) =
  ## A font family field with an arrow opening the installed fonts; typing
  ## narrows the list to the matching ones.
  ui.textIn("Font", rect(p.x + 8, p.y, LabelW, 26), colText)
  let fw = max(120'f32, p.w - LabelW - 8) - 26
  let field = rect(p.x + 8 + LabelW, p.y, fw, 26)
  let arrow = rect(field.x + fw, p.y, 26, 26)
  d.fontAt = rect(field.x, field.y, fw + 26, 26)  # follows the page
  let focused = ui.focusId == FontFocus
  let ev = ui.textField(FontFocus, field, value, "sans-serif")
  let wasOpen = d.fontOpen
  if eeChanged in ev: d.openFonts(value, "")
  elif focused and not d.fontOpen and ui.window.buttonPressed[KeyDown]:
    d.openFonts("", value)
  if d.fontOpen and ui.focusId != FontFocus and not ui.mouse.inside(d.fontListRect(ui, d.fontMatches.len)):
    d.fontOpen = false          # Tab or a click left the field
  let hov = ui.hover(arrow)
  ui.rect(arrow, if hov and ui.down(): colPressed elif hov: colHover else: colPanelRaised)
  ui.border(arrow, if hov or d.fontOpen: colAccent else: colBorder)
  ui.icon("expand16", arrow.xy + arrow.wh / 2, if hov: colText else: colTextDim)
  if hov:
    ui.tip(arrow, "Installed fonts")
    if ui.pressed():
      ui.consumeClick()
      if wasOpen: d.fontOpen = false
      else:
        d.openFonts("", value)
        ui.focusId = FontFocus  # typing narrows the list, Esc / Enter reach it
        ui.focusFresh = true
        ui.navId = FontFocus
  p.y += Row + 4

proc subtitlesPage(d: OptionsDialog, ui: Ui, c: var Config, p: var Pane) =
  ui.group(p, "Subtitles")
  ui.numberRow(p, "o-sdelay", "Delay (milliseconds)", c.subDelay, 50, -600_000, 600_000)
  ui.numberRow(p, "o-sdelaystep", "Delay step (milliseconds)", c.subDelayStep, 10, 1, 10_000)
  let early = c.keyText(kaSubEarlier)
  let late = c.keyText(kaSubLater)
  ui.hint(p, "Each press of " & (if early.len > 0: early else: "Subtitles Earlier") & " (earlier) or " &
    (if late.len > 0: late else: "Subtitles Later") & " (later) moves the playing file's subtitles this much.")
  ui.hint(p, "Each file keeps its own shift, added to the delay above.")
  ui.textRow(p, "o-spaths", "Autoload paths", c.subPaths, "e.g. Subs;Subtitles;~/subs")
  ui.hint(p, "Folders searched for subtitles matching the file's name, separated by ';'.")
  ui.hint(p, "Relative paths start at the media file's folder.")

proc subStylePage(d: OptionsDialog, ui: Ui, c: var Config, p: var Pane) =
  ui.group(p, "Default style")
  if ui.show(p, "Font", c.subFont): d.fontRow(ui, p, c.subFont)
  if ui.show(p, "Style", "Bold", "Italic"):
    ui.textIn("Style", rect(p.x + 8, p.y, LabelW, 26), colText)
    discard ui.checkbox("o-sbold", vec2(p.x + 8 + LabelW, p.y + 2), "Bold", c.subBold)
    discard ui.checkbox("o-sitalic", vec2(p.x + 8 + LabelW + 90, p.y + 2), "Italic", c.subItalic)
    p.y += Row + 4
  ui.numberRow(p, "o-ssize", "Size", c.subSize, 2, 1, 300)
  ui.numberRow(p, "o-sspacing", "Character spacing", c.subSpacing, 0.5, -10, 10, 1)
  ui.numberRow(p, "o-slinesp", "Line spacing", c.subLineSpacing, 1, -100, 200, 1)
  d.colorRow(ui, p, "o-scolor", "Color", c.subColor, c.subOpacity)
  p.gap
  ui.numberRow(p, "o-soutline", "Outline size", c.subOutlineSize, 0.25, 0, 20, 2)
  d.colorRow(ui, p, "o-soutcolor", "Outline color", c.subOutlineColor, c.subOutlineOpacity)
  p.gap
  ui.numberRow(p, "o-sshadow", "Shadow offset", c.subShadowOffset, 0.5, 0, 20, 2)
  d.colorRow(ui, p, "o-sshcolor", "Shadow color", c.subShadowColor, c.subShadowOpacity)
  p.gap
  ui.checkRow(p, "o-sass", "Also restyle styled (ASS/SSA) subtitles", c.subStyleAss)
  ui.hint(p, if c.subStyleAss: "Styled subtitles lose their own fonts, colors and positioning."
             else: "Styled subtitles keep their own look; this style is for plain ones (SRT...).")
  p.gap
  if ui.show(p, "Reset style"):
    if ui.textButton("o-sreset", rect(p.x + 8, p.y, 140, 28), "Reset style"):
      c.resetSubStyle()
    p.y += 34

# --- Libraries --------------------------------------------------------------------

const
  LibListW = 200'f32            ## the libraries' column
  LibRowH = 24'f32
  LibKinds = [(lkAudio, "Audio"), (lkVideo, "Video"), (lkAll, "All media"), (lkCustom, "Custom...")]

proc libIndex(d: OptionsDialog, c: Config): int =
  ## The selected library, -1 with none.
  if c.libraries.len == 0: -1 else: clamp(d.libSel, 0, c.libraries.high)

proc selectedLibrary*(d: OptionsDialog, c: Config): int = d.libIndex(c)

proc startLibRename*(d: OptionsDialog, ui: Ui, c: Config) =
  ## Starts typing the selected library's name in its row.
  let i = d.libIndex(c)
  if i < 0: return
  d.libSel = i
  d.libRenaming = true
  d.libRenameText = c.libraries[i].name
  d.libRenameNote = ""
  ui.focusId = "o-lib-rename"
  ui.focusFresh = true

proc endLibRename(d: OptionsDialog, ui: Ui, c: var Config, keep: bool) =
  ## Takes the typed name (unless it can't be used: typing goes on), or
  ## leaves the old one.
  let i = d.libIndex(c)
  if keep and i >= 0:
    let why = validLibraryName(c.libraries, d.libRenameText, i)
    if why.len > 0:
      d.libRenameNote = why
      ui.focusId = "o-lib-rename"
      return
    if c.libraryShown == c.libraries[i].name: c.libraryShown = d.libRenameText.strip  # the panel keeps it
    c.librarySearch = renamedInSearch(c.librarySearch, c.libraries[i].name, d.libRenameText.strip)
    c.libraryExpanded = renamedInTree(c.libraryExpanded, c.libraries[i].name, d.libRenameText.strip)
    c.libraries[i].name = d.libRenameText.strip
  d.libRenaming = false
  d.libRenameNote = ""
  if ui.focusId == "o-lib-rename": ui.focusId = ""
  ui.navId = "o-lib-list"

proc createLibrary*(d: OptionsDialog, ui: Ui, c: var Config) =
  ## Adds a library, "New library" for now, and starts typing its name.
  var name = "New library"
  var n = 2
  while validLibraryName(c.libraries, name).len > 0:
    name = "New library " & $n
    inc n
  c.libraries.add Library(name: name, kind: lkAll)
  d.libSel = c.libraries.high
  d.libItem = -1
  d.libItemScroll = 0
  d.libScroll = max(0'f32, c.libraries.len.float32 * LibRowH)  # clamped when drawn: the end
  d.startLibRename(ui, c)

proc removeLibrary*(d: OptionsDialog, ui: Ui, c: var Config) =
  let i = d.libIndex(c)
  if i < 0: return
  c.libraries.delete(i)
  d.libSel = min(i, c.libraries.high)
  d.libItem = -1
  d.libRenaming = false
  if ui.focusId == "o-lib-rename": ui.focusId = ""

proc showLibrary*(d: OptionsDialog, c: Config, name: string) =
  ## Selects the library of that name (the Library panel's Edit).
  for i, l in c.libraries:
    if l.name == name:
      (d.libSel, d.libItem, d.libItemScroll, d.libRenaming) = (i, -1, 0'f32, false)

proc libMoveItem*(d: OptionsDialog, c: var Config, m: ItemMove) =
  ## Moves the selected folder or file up, down, to the top or the bottom.
  let i = d.libIndex(c)
  if i < 0: return
  let j = d.libItem
  if j notin 0 .. c.libraries[i].paths.high: return
  let to = case m
    of imTop: 0
    of imUp: max(0, j - 1)
    of imDown: min(c.libraries[i].paths.high, j + 1)
    of imBottom: c.libraries[i].paths.high
  if to == j: return
  let p = c.libraries[i].paths[j]
  c.libraries[i].paths.delete(j)
  c.libraries[i].paths.insert(p, to)
  d.libItem = to
  d.libReveal = true

proc libRemoveItem*(d: OptionsDialog, c: var Config) =
  let i = d.libIndex(c)
  if i < 0 or d.libItem notin 0 .. c.libraries[i].paths.high: return
  c.libraries[i].paths.delete(d.libItem)
  d.libItem = min(d.libItem, c.libraries[i].paths.high)

proc libAddPaths*(d: OptionsDialog, c: var Config, paths: seq[string]) =
  ## Adds folders or files to the selected library; one it lists already
  ## is selected instead.
  let i = d.libIndex(c)
  if i < 0: return
  for p in paths:
    let n = p.normPath
    if n.len == 0: continue
    let at = c.libraries[i].paths.mapIt(it.normPath).find(n)
    if at >= 0: d.libItem = at
    else:
      c.libraries[i].paths.add n
      d.libItem = c.libraries[i].paths.high
  d.libReveal = true

proc libChangeItem*(d: OptionsDialog, c: var Config, path: string) =
  ## The selected folder or file becomes path (Change...).
  let i = d.libIndex(c)
  if i < 0 or d.libItem notin 0 .. c.libraries[i].paths.high: return
  let n = path.normPath
  if n.len > 0: c.libraries[i].paths[d.libItem] = n

proc libItemPath*(d: OptionsDialog, c: Config): string =
  ## The selected folder or file, "" with none.
  let i = d.libIndex(c)
  if i >= 0 and d.libItem in 0 .. c.libraries[i].paths.high: c.libraries[i].paths[d.libItem] else: ""

proc libItemInfo*(d: OptionsDialog, path: string): PathInfo =
  if d.pathInfo != nil: d.pathInfo(path) else: (rsUnknown, false)

const AskTrashLabel = "Ask before deleting the files selected in the Library (Delete)"

proc librariesResults(d: OptionsDialog, ui: Ui, c: var Config, p: var Pane) =
  ## Libraries while searching: the matching libraries; a click selects one.
  ui.group(p, "Libraries")
  for i, l in c.libraries:
    let what = &"{l.paths.len} folder(s) and file(s), " & (case l.kind
      of lkAudio: "audio"
      of lkVideo: "video"
      of lkAll: "all media"
      of lkCustom: &"{l.exts.len} type(s)")
    if ui.show(p, l.name, l.paths.join(" ")) and ui.resultRow(p, l.name, what):
      (d.libSel, d.libItem, d.libRenaming) = (i, -1, false)
  ui.group(p, "Confirmations")
  ui.checkRow(p, "o-lib-asktrash", AskTrashLabel, c.libraryAskTrash)

proc libListKeys(d: OptionsDialog, ui: Ui, c: var Config) =
  ## The libraries' list with the keyboard: Up/Down select, Insert creates,
  ## Delete removes, F2 renames.
  let w = ui.window
  let i = d.libIndex(c)
  if w.buttonPressed[KeyUp] and i > 0: (d.libSel, d.libItem) = (i - 1, -1)
  elif w.buttonPressed[KeyDown] and i < c.libraries.high: (d.libSel, d.libItem) = (i + 1, -1)
  elif w.buttonPressed[KeyHome] and c.libraries.len > 0: (d.libSel, d.libItem) = (0, -1)
  elif w.buttonPressed[KeyEnd] and c.libraries.len > 0: (d.libSel, d.libItem) = (c.libraries.high, -1)
  elif w.buttonPressed[KeyInsert]: d.createLibrary(ui, c)
  elif w.buttonPressed[KeyDelete]: d.removeLibrary(ui, c)
  elif w.buttonPressed[KeyF2]: d.startLibRename(ui, c)
  else: return
  ui.navVisible = true

proc libItemKeys(d: OptionsDialog, ui: Ui, c: var Config) =
  ## The folders and files with the keyboard: Up/Down select, F2 or Enter
  ## changes, Delete removes, Ctrl+Shift+Up/Down/Home/End move.
  let w = ui.window
  let i = d.libIndex(c)
  if i < 0: return
  let n = c.libraries[i].paths.len
  let ctrl = w.buttonDown[KeyLeftControl] or w.buttonDown[KeyRightControl]
  let alt = w.buttonDown[KeyLeftAlt] or w.buttonDown[KeyRightAlt]
  let moving = ctrl and w.shiftDown and not alt
  if moving:
    if w.buttonPressed[KeyUp]: d.libMoveItem(c, imUp)
    elif w.buttonPressed[KeyDown]: d.libMoveItem(c, imDown)
    elif w.buttonPressed[KeyHome]: d.libMoveItem(c, imTop)
    elif w.buttonPressed[KeyEnd]: d.libMoveItem(c, imBottom)
    else: return
  elif w.buttonPressed[KeyUp] and n > 0: d.libItem = max(0, d.libItem - 1)
  elif w.buttonPressed[KeyDown] and n > 0: d.libItem = min(n - 1, d.libItem + 1)
  elif w.buttonPressed[KeyHome] and n > 0: d.libItem = 0
  elif w.buttonPressed[KeyEnd] and n > 0: d.libItem = n - 1
  elif w.buttonPressed[KeyDelete]: d.libRemoveItem(c)
  elif (w.buttonPressed[KeyF2] or w.buttonPressed[KeyEnter] or w.buttonPressed[NumpadEnter]) and
      d.libItem in 0 ..< n:
    ui.enterUsed = true  # not OK
    d.request = prLibChange
  elif w.buttonPressed[KeyInsert]: d.request = prLibAddFolder
  else: return
  d.libReveal = true
  ui.navVisible = true

proc librariesPage(d: OptionsDialog, ui: Ui, c: var Config, p: var Pane, bottom: float32) =
  ## The libraries on the left, with buttons to create, remove and rename
  ## them; the selected one's folders and files on the right, and the types
  ## it lists.
  let w = ui.window
  ui.group(p, "Libraries")
  ui.hint(p, "The Library panel (View > Library) lists the media in each library's folders, subfolders included, and files.")
  let top = p.y + 2
  const AskH = 13'f32 + 26 + Row  # Confirmations, under the lists
  let h = max(320'f32, bottom - top - 4 - AskH)
  let keys = ui.focusId.len == 0
  if keys and ui.navId == "o-lib-list" and not d.libRenaming: d.libListKeys(ui, c)
  if keys and ui.navId == "o-lib-items": d.libItemKeys(ui, c)
  let sel = d.libIndex(c)

  # The libraries, under their buttons.
  let lx = p.x + 8
  if ui.iconButton("o-lib-new", rect(lx, top + 2, 26, 24), "plus20", "Create new library (Insert)",
      toggled = true, toggledCol = colGreen):
    d.createLibrary(ui, c)
  if ui.iconButton("o-lib-remove", rect(lx + 28, top + 2, 26, 24), "trash20", "Remove library (Delete)",
      enabled = sel >= 0, toggled = true, toggledCol = colError):
    d.removeLibrary(ui, c)
  if ui.iconButton("o-lib-rename-btn", rect(lx + 56, top + 2, 26, 24), "rename20", "Rename library (F2)",
      enabled = sel >= 0):
    d.startLibRename(ui, c)
  let sel2 = d.libIndex(c)  # the buttons may have changed it
  let list = rect(lx, top + 32, LibListW, h - 32 - (if d.libRenameNote.len > 0: 20'f32 else: 0))
  ui.rect(list, colBackground)
  ui.border(list, colBorder)
  let inner = rect(list.x + 1, list.y + 1, list.w - 2, list.h - 2)
  let listFocused = ui.tabStop("o-lib-list", list)
  let maxScroll = max(0'f32, c.libraries.len.float32 * LibRowH - inner.h)
  if d.libRenaming and sel2 >= 0:  # the row being typed in stays in view
    let y = sel2.float32 * LibRowH
    d.libScroll = clamp(d.libScroll, y + LibRowH - inner.h, y)
  if ui.hover(inner) and ui.scroll() != 0:
    d.libScroll += ui.scroll() * LibRowH / 3
    ui.scrollConsumed = true
  d.libScroll = clamp(d.libScroll, 0, maxScroll)
  let outerClip = ui.hitClip
  ui.hitClip = inner
  ui.sk.pushClipRect(inner)
  for i in 0 ..< c.libraries.len:
    let row = rect(inner.x, inner.y + i.float32 * LibRowH - d.libScroll, inner.w, LibRowH)
    if row.y + LibRowH < inner.y or row.y > inner.y + inner.h: continue
    let l = c.libraries[i]
    let hov = ui.hover(row)
    let isSel = i == sel2
    let active = isSel and (ui.navId in ["o-lib-list", "o-lib-rename"])
    if isSel: ui.rect(row, if active: colAccent else: colPressed)
    elif hov: ui.rect(row, colHover)
    if isSel and listFocused: ui.focusRing(rect(row.x + 2, row.y + 2, row.w - 4, row.h - 4))
    if isSel and d.libRenaming:
      let field = rect(row.x + 1, row.y, row.w - 2, row.h)
      if w.buttonPressed[KeyEscape] and ui.focusId == "o-lib-rename":
        d.endLibRename(ui, c, false)
      else:
        let ev = ui.textField("o-lib-rename", field, d.libRenameText, "Library name")
        if eeCommitted in ev or (eeChanged notin ev and ui.focusId != "o-lib-rename"):
          d.endLibRename(ui, c, true)
      continue
    let fg = if active: colOnAccent elif l.hidden: colTextDim else: colText
    ui.icon("library16", vec2(row.x + 13, row.y + LibRowH / 2), if active: colOnAccent else: colTextDim)
    let suffix = if l.hidden: " (hidden)" else: ""
    ui.textIn(ui.ellipsize(l.name & suffix, row.w - 32), rect(row.x + 26, row.y, row.w - 30, LibRowH), fg)
    if hov and ui.pressed():
      ui.consumeClick()
      if not isSel:
        (d.libSel, d.libItem, d.libItemScroll) = (i, -1, 0'f32)
      ui.navId = "o-lib-list"
    if hov and w.buttonPressed[DoubleClick]: d.startLibRename(ui, c)
  if c.libraries.len == 0:
    ui.textIn("No libraries", inner, colTextDim, FontSmall, h = CenterAlign)
  ui.sk.popClipRect()
  ui.hitClip = outerClip
  if d.libRenameNote.len > 0:
    ui.textIn(ui.ellipsize(d.libRenameNote, LibListW, FontSmall),
      rect(lx, list.y + list.h + 2, LibListW, 18), colError, FontSmall)

  # The selected library's folders and files, and its types.
  let rx = lx + LibListW + 16
  let rw = p.x + p.w - rx
  # Delete on the Library panel's files: a question first.
  p.y = top + h
  ui.group(p, "Confirmations")
  let ask = vec2(lx, p.y + 2)
  discard ui.checkbox("o-lib-asktrash", ask, AskTrashLabel, c.libraryAskTrash)
  ui.tip(rect(ask.x, ask.y, 24 + ui.textSize(AskTrashLabel).x, 22),
    "Delete on the Library panel's files moves them to the trash")
  p.y += Row
  if sel2 < 0:
    ui.textIn("Create a library with the + button", rect(rx, top, rw, h), colTextDim, FontSmall,
      h = CenterAlign)
    return
  ui.textIn("Folders and files", rect(rx, top + 2, rw, 24), colTextDim, FontSmall)
  let kindsH = 26'f32 + 28 + 22 + 30
  let box = rect(rx, top + 32, rw, h - 32 - 36 - kindsH)
  ui.rect(box, colBackground)
  ui.border(box, colBorder)
  let ibox = rect(box.x + 1, box.y + 1, box.w - 2, box.h - 2)
  let itemsFocused = ui.tabStop("o-lib-items", box)
  let paths = c.libraries[sel2].paths
  if d.libItem >= paths.len: d.libItem = paths.high
  let itemMax = max(0'f32, paths.len.float32 * LibRowH - ibox.h)
  if d.libReveal and d.libItem >= 0:
    let y = d.libItem.float32 * LibRowH
    d.libItemScroll = clamp(d.libItemScroll, y + LibRowH - ibox.h, y)
  d.libReveal = false
  if ui.hover(ibox) and ui.scroll() != 0:
    d.libItemScroll += ui.scroll() * LibRowH / 3
    ui.scrollConsumed = true
  d.libItemScroll = clamp(d.libItemScroll, 0, itemMax)
  ui.hitClip = ibox
  ui.sk.pushClipRect(ibox)
  var rowHit = false
  for j, path in paths:
    let row = rect(ibox.x, ibox.y + j.float32 * LibRowH - d.libItemScroll, ibox.w, LibRowH)
    if row.y + LibRowH < ibox.y or row.y > ibox.y + ibox.h: continue
    let hov = ui.hover(row)
    let isSel = j == d.libItem
    let active = isSel and ui.navId == "o-lib-items"
    if isSel: ui.rect(row, if active: colAccent else: colPressed)
    elif hov: ui.rect(row, colHover)
    if isSel and itemsFocused: ui.focusRing(rect(row.x + 2, row.y + 2, row.w - 4, row.h - 4))
    let info = d.libItemInfo(path)
    let note = case info.state
      of rsMissing: "missing"
      of rsStuck: "not responding"
      of rsError: "can't be read"
      of rsScanning: "scanning..."
      else: ""
    let dark = info.state in {rsMissing, rsError}
    let fg = if active: colOnAccent elif dark: colTextDisabled else: colText
    ui.icon(if info.isFile: "nofile16" else: "folder16", vec2(row.x + 13, row.y + LibRowH / 2),
      if active: colOnAccent elif dark: colTextDisabled else: colTextDim)
    let noteW = if note.len > 0: ui.textSize(note, FontSmall).x + 12 else: 0'f32
    ui.textIn(ui.ellipsize(path, row.w - 34 - noteW), rect(row.x + 26, row.y, row.w - 30 - noteW, LibRowH), fg)
    if note.len > 0:
      ui.textIn(note, rect(row.x + row.w - noteW, row.y, noteW - 6, LibRowH),
        if active: colOnAccent elif info.state == rsStuck: colWarning elif dark: colTextDisabled
        else: colTextDim, FontSmall)
    ui.tip(row, path & (if note.len > 0: " (" & note & ")" else: ""))
    if hov and (ui.pressed() or ui.pressed(MouseRight)):
      ui.consumeClick()
      d.libItem = j
      ui.navId = "o-lib-items"
      rowHit = true
    if hov and w.buttonPressed[DoubleClick]: d.request = prLibChange
    if hov and ui.released(MouseRight):
      d.libItem = j
      ui.navId = "o-lib-items"
      d.ctxPos = ui.mouse
      d.request = prLibContext
      rowHit = true
  if ui.hover(ibox) and not rowHit:
    if ui.pressed() or ui.pressed(MouseRight):
      d.libItem = -1
      ui.navId = "o-lib-items"
    if ui.released(MouseRight):
      d.libItem = -1
      d.ctxPos = ui.mouse
      d.request = prLibContext
  if paths.len == 0:
    ui.textIn("Add the folders and files to scan", ibox, colTextDim, FontSmall, h = CenterAlign)
  ui.sk.popClipRect()
  ui.hitClip = outerClip
  let by = box.y + box.h + 6
  if ui.textButton("o-lib-addfolder", rect(rx, by, 120, 28), "Add Folder..."):
    d.request = prLibAddFolder
  if ui.textButton("o-lib-addfiles", rect(rx + 128, by, 120, 28), "Add Files..."):
    d.request = prLibAddFiles

  # What it lists.
  var y = by + 28 + 10
  ui.groupHeader(vec2(rx, y), rw, "Scan for")
  y += 26
  var x = rx + 8
  let lib = c.libraries[sel2]
  for (kind, label) in LibKinds:
    let id = "o-lib-kind-" & $kind
    let r = rect(x, y, 24 + ui.textSize(label).x, 22)
    if ui.radioButton(id, vec2(x, y), label, lib.kind == kind):
      if kind == lkCustom: d.request = prLibCustom
      else: c.libraries[sel2].kind = kind
    elif kind == lkCustom and lib.kind == lkCustom and ui.hover(r) and
        w.buttonReleased[MouseLeft] and ui.pressId == id:
      d.request = prLibCustom  # chosen already: its types again
    x += r.w + 22
  y += 28
  let types = case lib.kind
    of lkAudio: "Audio files, music modules and MIDI files"
    of lkVideo: "Video files"
    of lkAll: "Every audio and video file"
    of lkCustom:
      if lib.exts.len == 0: "No types chosen: Custom... picks them"
      else: &"{lib.exts.len} type(s): " & lib.exts.mapIt("." & it).join(", ")
  ui.textIn(ui.ellipsize(types, rw - 16, FontSmall), rect(rx + 8, y - 2, rw - 16, 18), colTextDim, FontSmall)
  y += 22
  var hidden = lib.hidden
  if ui.checkbox("o-lib-hidden", vec2(rx + 8, y), "Hidden: left out of the Library panel's list, All and searches", hidden):
    c.libraries[sel2].hidden = hidden

proc miscPage(ui: Ui, c: var Config, p: var Pane) =
  ui.group(p, "Steps")
  ui.numberRow(p, "o-move", "Move (pixels)", c.panStep, 1, 1, 500)
  ui.numberRow(p, "o-rot", "Rotate (degrees)", c.rotateStep, 1, 1, 90)
  ui.numberRow(p, "o-size", "Resize (percent)", c.sizeStep, 1, 1, 50)

proc systemPage(ui: Ui, c: var Config, p: var Pane) =
  ui.group(p, "Rendering")
  ui.radioRow(p, "o-rdgpu", "Prefer GPU", c.renderMode, rdPreferGpu)
  ui.hint(p, "Starts on the GPU; on the CPU while the GPU's memory is full, until it frees up.")
  ui.radioRow(p, "o-rdadapt", "Adaptive", c.renderMode, rdAdaptive)
  ui.hint(p, "Switches back and forth as the GPU's memory runs out and frees up.")
  ui.radioRow(p, "o-rdcpu", "Always CPU", c.renderMode, rdCpu)
  ui.hint(p, "Never uses the GPU, at the cost of several CPU cores while playing.")
  p.gap
  ui.hint(p, if softwareGl: "Rendering on the CPU now."
             elif cpuWanted: "Decoding on the CPU now (no software renderer installed)."
             else: "Rendering on the GPU now.")
  ui.hint(p, "Switching restarts the player, picking up where it was.")
  p.gap
  ui.group(p, "Memory")
  var mb = c.loopFramesMB.float
  ui.numberRow(p, "o-lfmem", "Loop frames (MB)", mb, 64, 64, LoopFramesMaxMB.float)
  c.loopFramesMB = clamp(int(round(mb)), 64, LoopFramesMaxMB)
  ui.hint(p, "Video memory for short A-B loops' frames, which keep them moving,")
  ui.hint(p, "and for the frames kept around a paused position, for instant frame steps.")
  ui.hint(p, &"Loops needing more play the plain way, often frozen. At most {LoopFramesMaxMB} MB.")

# --- window -----------------------------------------------------------------------

proc draw*(d: OptionsDialog, ui: Ui, c: var Config, before: Config, r: Rect): OptionsAction =
  ## Draws the window's contents filling r (the Options window's client area).
  ## before is the config when it opened, for the pages with unsaved changes.
  let w = ui.window
  # A page of a plugin turned off gives way to the one above it.
  if not d.shown(d.page): d.selectPage(ui, pluginPages[d.page].after)
  # Keys that belong to the window, not to a text field being edited.
  let keys = ui.focusId.len == 0
  let enter = keys and (w.buttonPressed[KeyEnter] or w.buttonPressed[NumpadEnter])
  d.pickerInput(ui, c)
  d.fontInput(ui, c)
  d.groupInput(ui, c)
  d.cmdInput(ui, c)

  # The search bar spans both columns. Esc in it, or with nothing focused,
  # empties it first.
  let findR = rect(r.x + 16, r.y + 16, r.w - 32, 26)
  if d.find.len > 0 and w.buttonPressed[KeyEscape] and ui.focusId in ["", "o-find"]:
    d.find = ""
    ui.focusId = ""
  if eeChanged in ui.textField("o-find", findR, d.find,
      "Search options: headers, labels or values"):
    d.findScroll = 0
    d.picker = ""
    d.fontOpen = false
    d.groupOpen = false
    d.endCmd(ui)
  let searching = d.find.strip.len > 0

  let body = rect(r.x + 16, findR.y + findR.h + 10, r.w - 32, r.h - 16 - 58 - findR.h - 10)
  let treeR = rect(body.x, body.y, TreeWidth, body.h)
  var changed: set[OptionsPage]
  for (page, _) in tree():
    if page.pageChanged(c, before): changed.incl page
  let clashing = c.keyClashes.card > 0
  # On the Keys page its list shows them already.
  let clashPages = if clashing and (searching or d.page != opKeys): {opKeys} else: {}
  # While searching the tree waits for the pages, to tint those with results
  # (it has no tab stop then, so the Tab order stays tree, page, buttons).
  if not searching:
    d.drawTree(ui, treeR, keys, changed, clashPages, default(array[OptionsPage, int]))

  let pageR = rect(treeR.x + treeR.w + 16, body.y, body.w - treeR.w - 16, body.h)
  ui.sk.pushClipRect(pageR)
  let outerClip = ui.hitClip
  ui.hitClip = pageR
  # A page never scrolls: everything on it must fit the window, only the
  # lists in it (and the search's results) scroll. A page that doesn't fit
  # is a layout bug: it is reported below, and must be split or tightened.
  let origin = if searching: pageR.y - d.findScroll else: pageR.y
  var p = Pane(x: pageR.x, y: origin, w: pageR.w - 12)
  let pageStops = ui.tabStops.len
  if searching:
    # Every page in the tree's order, keeping the rows that match.
    p.find = strutils.splitWhitespace(d.find.toLowerAscii)
    for (page, _) in tree():
      if not d.shown(page): continue
      p.page = page
      case page
      of opPlayer: playerPage(ui, c, p)
      of opInterface: interfacePage(ui, c, p)
      of opPlaylists: d.playlistsPage(ui, c, p)
      of opFormats: d.formatsResults(ui, c, p)
      of opPaths: d.pathsPage(ui, c, p)
      of opKeys: d.keysResults(ui, c, p)
      of opPlayback: playbackPage(ui, c, p)
      of opOnline: onlinePage(ui, c, p)
      of opWeb: d.webPage(ui, c, p, pageR.y + pageR.h)
      of opAudioFiles: d.audioFilesPage(ui, c, p)
      of opPlugin1 .. opPlugin4: pluginPage(ui, c, p, page)
      of opCovers: coversPage(ui, c, p)
      of opVisualizer: visualizerPage(ui, c, p)
      of opReplayGain: replayGainPage(ui, c, p)
      of opSubtitles: d.subtitlesPage(ui, c, p)
      of opSubStyle: d.subStylePage(ui, c, p)
      of opLibraries: d.librariesResults(ui, c, p)
      of opMisc: miscPage(ui, c, p)
      of opSystem: systemPage(ui, c, p)
    if not p.started:
      ui.textIn("No matching options", rect(p.x, p.y, p.w, 40), colTextDim, h = CenterAlign)
  else:
    case d.page
    of opPlayer: playerPage(ui, c, p)
    of opInterface: interfacePage(ui, c, p)
    of opPlaylists: d.playlistsPage(ui, c, p)
    of opFormats: d.formatsPage(ui, c, p, pageR.y + pageR.h)
    of opPaths: d.pathsPage(ui, c, p)
    of opKeys: d.keysPage(ui, c, p, pageR.y + pageR.h)
    of opPlayback: playbackPage(ui, c, p)
    of opOnline: onlinePage(ui, c, p)
    of opWeb: d.webPage(ui, c, p, pageR.y + pageR.h)
    of opAudioFiles: d.audioFilesPage(ui, c, p)
    of opPlugin1 .. opPlugin4: pluginPage(ui, c, p, d.page)
    of opCovers: coversPage(ui, c, p)
    of opVisualizer: visualizerPage(ui, c, p)
    of opReplayGain: replayGainPage(ui, c, p)
    of opSubtitles: d.subtitlesPage(ui, c, p)
    of opSubStyle: d.subStylePage(ui, c, p)
    of opLibraries: d.librariesPage(ui, c, p, pageR.y + pageR.h)
    of opMisc: miscPage(ui, c, p)
    of opSystem: systemPage(ui, c, p)
  ui.hitClip = outerClip
  ui.sk.popClipRect()
  let pageStopsEnd = ui.tabStops.len
  if searching: d.drawTree(ui, treeR, keys, changed, clashPages, p.hits)

  let contentH = p.y - origin
  if searching:
    # The search's results: a list, which scrolls when long.
    let maxScroll = max(0'f32, contentH - pageR.h)
    if ui.hover(pageR) and ui.scroll() != 0:
      d.findScroll += ui.scroll() * 3
      ui.scrollConsumed = true
    d.findScroll = clamp(d.findScroll, 0, maxScroll)
    if maxScroll > 0:
      let th = max(24'f32, pageR.h * pageR.h / contentH)
      let ty = pageR.y + (pageR.h - th) * (d.findScroll / maxScroll)
      ui.rect(rect(pageR.x + pageR.w - 4, ty, 3, th), colTrack)
  else:
    d.fit[d.page] = (contentH, pageR.h)
    if contentH > pageR.h + 0.5 and d.page notin d.overflowed:
      d.overflowed.incl d.page
      stderr.writeLine "Options > ", d.page.title, " is ", int(contentH - pageR.h),
        " px taller than the window: its last rows can't be seen"
  if p.jump:                    # a search result was clicked: open its page
    d.find = ""
    d.selectPage(ui, p.jumpTo)

  ui.rect(rect(r.x + 1, r.y + r.h - 50, r.w - 2, 1), colBorder)
  let by = r.y + r.h - 40
  let okR = rect(r.x + r.w - 212, by, 92, 30)
  if clashing:
    discard ui.button("o-ok", "OK", okR, false)
    ui.tip(okR, "Some keys are on more than one command (Player > Keys)")
  elif ui.textButton("o-ok", okR, "OK", primary = true):
    result = oaOk
  if ui.textButton("o-cancel", rect(r.x + r.w - 112, by, 92, 30), "Cancel"):
    result = oaCancel
  # Enter means OK unless a focused button took it.
  if result == oaNone and enter and not ui.enterUsed and not clashing: result = oaOk
  d.drawPicker(ui, c)
  d.drawFonts(ui, c)
  d.drawGroups(ui, c)
  d.drawCmds(ui, c)
  if result != oaNone:
    ui.focusId = ""
    return

  # Tab / Shift+Tab: tree, page controls, OK, Cancel. In the search's
  # results, scroll so a newly focused control is visible.
  # A Tab that was just bound to a command doesn't move the focus too.
  let i = if d.keyTaken or d.picker.len > 0: -1 else: ui.tabNavigate()
  if searching and i >= pageStops and i < pageStopsEnd:
    let maxScroll = max(0'f32, contentH - pageR.h)
    let sr = ui.tabStops[i].r
    if sr.y < pageR.y: d.findScroll -= pageR.y - sr.y + 4
    elif sr.y + sr.h > pageR.y + pageR.h: d.findScroll += sr.y + sr.h - pageR.y - pageR.h + 4
    d.findScroll = clamp(d.findScroll, 0, maxScroll)
