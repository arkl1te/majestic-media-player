## Plugins: libraries of their own (pluginload), each found by its manifest
## where the player looks (findPlugins, as the player starts) and turned on
## or off (kept in the config, by id). One turned off adds nothing: no menu
## items, nothing running, nothing fetched.
##
## View > Plugins... is their manager: a table of every plugin, grouped from
## top to bottom: Active (installed and on), Installed (off, or one the
## player can't load) and Available (in the plugin index, not installed),
## each group by name. Each row's checkbox ticks it for the buttons below:
## Install (or update), Enable/Disable (each ticked plugin turned the other
## way), Remove. Install and Remove ask first, in the window, naming each
## plugin (and where it comes from). The app makes the rows (PluginRow) and
## does what's asked (PluginsAction), pluginmgr the downloading; this only
## draws and reports.

import std/[tables, sequtils, strutils, algorithm]
import silky, vmath, bumpy, pixie
import ui, theme, config, assoc
from decoders import nil
from pluginload import findAllPlugins

type
  PluginInfo* = object
    id*: string           ## kept in the config
    name*: string         ## as the menus and the Plugins window show it
    description*: string
    adds*: string         ## where it shows itself
    onByDefault*: bool
    version*: string      ## its own
    api*: string          ## the plugin interface it was built for
    library*: string      ## the path of its library
    dir*: string          ## its folder
    why*: string          ## Unusable's: why the player can't load it

  PluginGroup* = enum
    pgActive = "Active", pgInstalled = "Installed", pgAvailable = "Available"

  PluginRow* = object
    ## A plugin as the manager lists it.
    id*, name*, description*: string
    group*: PluginGroup
    status*: string
    error*: bool          ## status shown as a problem
    installed*: string    ## its version installed ("" not installed)
    latest*: string       ## its latest release's ("" not known)
    required*: string     ## the player releases its newest version loads in (pluginload.playersFor)
    requiredTip*: string  ## the Required cell's tooltip: the interface that says so
    requiredBad*: bool    ## this player isn't one it loads in
    source*: string       ## its repository ("owner/name") or, not in the index, its folder
    canInstall*: bool     ## Install acts on it: not installed, or an update
    canToggle*: bool      ## Enable/Disable acts on it
    canRemove*: bool      ## Remove acts on it (in the user's plugins folder)

  PluginsAction* = enum
    paNone, paInstall, paToggle, paRemove, paConfirm, paRefresh, paRestart, paClose,
    paPrefs  ## a column resized (colWidths): kept in the config

  PluginsDialog* = ref object
    rows*: seq[PluginRow] ## the app's, each frame, in groups' order
    checked*: seq[string] ## the rows ticked, by id
    lookup*: string       ## the index's state: being looked up, or why it couldn't be
    lookupError*: bool
    fetching*: bool       ## the index being looked up: Refresh waits
    busy*: string         ## a download going on ("" none): Install and Remove wait
    outcome*: string      ## how the last install or removal went (busy shown first)
    outcomeError*: bool
    restart*: string      ## what waits for a restart ("" nothing)
    confirm*: PluginsAction  ## paInstall or paRemove asked first; paNone otherwise
    asked*: seq[string]   ## the ids the confirmation names
    colWidths*: Table[string, float]  ## columns resized by hand, by key
    colDrag: string       ## the column whose right edge is being dragged
    colDragFrom: (float32, float32)
    scroll: float32
    dragBar: bool
    dragBarFrom: (float32, float32)

const
  PluginsSize* = ivec2(980, 500)
  PluginsMinSize* = ivec2(760, 340)
  RowH = 26'f32
  CheckW = 30'f32
  BarW = 10'f32
  MinCol = 40'f32
  Columns = [("name", "Name", 150'f32), ("status", "Status", 172'f32), ("installed", "Installed", 74'f32),
    ("latest", "Latest", 64'f32), ("required", "Required", 84'f32), ("source", "Source", 222'f32),
    ("description", "Description", 0'f32)]

var Plugins*: seq[PluginInfo]   ## those found that the player can load (findPlugins), as listed
var Unusable*: seq[PluginInfo]  ## those found that it can't (why), for the manager

proc findPlugins*() =
  ## The plugins there are: a manifest and a library each, where the player
  ## looks (pluginload.pluginDirs), listed in their manifests' order.
  Plugins.setLen 0
  Unusable.setLen 0
  for f in findAllPlugins():
    let info = PluginInfo(id: f.m.id, name: f.m.name, description: f.m.description, adds: f.m.adds,
      onByDefault: f.m.onByDefault, version: f.m.version, api: f.m.api, library: f.m.library, dir: f.m.dir, why: f.why)
    if f.ok: Plugins.add info else: Unusable.add info

proc pluginOn*(c: Config, id: string): bool =
  if id in c.plugins: return c.plugins[id]
  for p in Plugins:
    if p.id == id: return p.onByDefault

proc setPluginOn*(c: var Config, id: string, on: bool) =
  c.plugins[id] = on

proc followPlugins*(c: Config) =
  ## Hands each plugin's file types (its decoder's, decoders.types) to
  ## Options > Formats (assoc), with whether it's on: as the player starts,
  ## once the plugins are loaded, and as one is turned on or off.
  var types: seq[tuple[name: string, types: PluginTypes, on: bool]]
  for p in Plugins:
    let (all, usual) = decoders.types(p.id)
    types.add (p.name, PluginTypes(all: all, usual: usual), c.pluginOn(p.id))
  setPluginTypes(types)

proc sortRows*(rows: var seq[PluginRow]) =
  ## Groups from top to bottom (Active, Installed, Available), each by name.
  rows.sort(proc (a, b: PluginRow): int =
    cmp((a.group.ord, a.name.toLowerAscii, a.id), (b.group.ord, b.name.toLowerAscii, b.id)))

proc ticked*(d: PluginsDialog): seq[PluginRow] =
  ## The rows ticked, in the table's order.
  d.rows.filterIt(it.id in d.checked)

proc checkBox(ui: Ui, c: Vec2, on, partly, hov: bool) =
  let box = rect(c.x - 8, c.y - 8, 16, 16)
  ui.rect(box, if on or partly: colAccent else: colPanelRaised)
  ui.border(box, if hov: colAccent else: colBorder)
  if on: ui.icon("check16", c, colOnAccent)
  elif partly: ui.rect(rect(c.x - 4, c.y - 1, 8, 2), colOnAccent)

proc layout(d: PluginsDialog, r: Rect): seq[(string, string, float32, float32)] =
  ## Every column's key, title, x and width: as wide as resized, else its
  ## default; the last fills the rest. Each keeps MinCol, the last too, by
  ## narrowing the others' share.
  var x = r.x + CheckW
  for i, (key, title, def) in Columns:
    var w = d.colWidths.getOrDefault(key, def).float32
    if i == Columns.high: w = max(MinCol, r.x + r.w - x)
    else: w = clamp(w, MinCol, max(MinCol, r.x + r.w - x - MinCol * float32(Columns.high - i)))
    result.add (key, title, x, w)
    x += w

proc cellText(row: PluginRow, key: string): string =
  case key
  of "name": row.name
  of "status": row.status
  of "installed": row.installed
  of "latest": row.latest
  of "required": row.required
  of "source": row.source
  of "description": row.description
  else: ""

proc drawConfirm(d: PluginsDialog, ui: Ui, r: Rect): PluginsAction =
  ## Install or Remove asked first: in place of the table, the plugins it
  ## names and the buttons to go ahead or not.
  let w = ui.window
  let installing = d.confirm == paInstall
  var lines: seq[(string, ColorRGBX)]
  if installing:
    lines.add ("Install these plugins?", colText)
    lines.add ("", colText)
    for row in d.rows:
      if row.id notin d.asked: continue
      let from0 = if row.source.len > 0: ", from github.com/" & row.source else: ""
      let what = if row.installed.len > 0: " (an update from " & row.installed & ")" else: ""
      lines.add ("    " & row.name & " " & row.latest & what & from0, colText)
    lines.add ("", colText)
    lines.add ("Plugins are programs: they run with the same rights as the player.", colTextDim)
    lines.add ("Install only plugins whose source you trust.", colTextDim)
  else:
    lines.add ("Remove these plugins?", colText)
    lines.add ("", colText)
    for row in d.rows:
      if row.id in d.asked: lines.add ("    " & row.name & " " & row.installed, colText)
    lines.add ("", colText)
    lines.add ("Their settings stay, should they be installed again.", colTextDim)
  var y = r.y + 24
  for (s, c) in lines:
    ui.textIn(ui.ellipsize(s, r.w - 48), rect(r.x + 24, y, r.w - 48, 22), c)
    y += 22
  let goR = rect(r.x + r.w - 16 - 112 - 8 - 112, r.y + r.h - 40, 112, 30)
  let cancelR = rect(r.x + r.w - 16 - 112, r.y + r.h - 40, 112, 30)
  ui.rect(rect(r.x + 1, r.y + r.h - 50, r.w - 2, 1), colBorder)
  if ui.textButton("pg-go", goR, if installing: "Install" else: "Remove", primary = true):
    result = paConfirm
  if ui.textButton("pg-cancel", cancelR, "Cancel") or
     (ui.focusId.len == 0 and w.buttonPressed[KeyEscape]):
    d.confirm = paNone
    d.asked.setLen 0

proc draw*(d: PluginsDialog, ui: Ui, r: Rect): PluginsAction =
  let w = ui.window
  if d.confirm != paNone: return d.drawConfirm(ui, r)
  let ctrl = w.buttonDown[KeyLeftControl] or w.buttonDown[KeyRightControl]
  var ids: seq[string]
  for row in d.rows: ids.add row.id
  d.checked.keepItIf(it in ids)

  # The top row: how the index stands, and Refresh.
  let refreshR = rect(r.x + r.w - 16 - 104, r.y + 12, 104, 28)
  ui.textIn(ui.ellipsize(d.lookup, refreshR.x - r.x - 32), rect(r.x + 16, r.y + 12, refreshR.x - r.x - 32, 28),
    if d.lookupError: colError else: colTextDim)
  if ui.textButton("pg-refresh", refreshR, "Refresh", enabled = not d.fetching):
    result = paRefresh
  ui.tip(refreshR, "Look the plugin index up again, and each plugin's latest release")

  # The table: a header, then each group's rows under its name.
  let bottomH = 50'f32 + (if d.restart.len > 0: 44'f32 else: 0)
  let grid = rect(r.x + 16, r.y + 52, r.w - 32, r.h - 52 - bottomH - 10)
  let head = rect(grid.x, grid.y, grid.w, RowH)
  let cols = d.layout(head)
  ui.rect(head, colPanelRaised)
  ui.border(head, colBorder)
  let nTicked = d.checked.len
  let allTicked = nTicked > 0 and nTicked == d.rows.len
  let hc = vec2(head.x + CheckW / 2, head.y + RowH / 2)
  let hhov = ui.hover(rect(head.x, head.y, CheckW, RowH))
  ui.checkBox(hc, allTicked, nTicked > 0 and not allTicked, hhov)
  ui.tip(rect(head.x, head.y, CheckW, RowH), if allTicked: "Untick every plugin" else: "Tick every plugin")
  if hhov and ui.pressed():
    ui.consumeClick()
    d.checked = if allTicked: @[] else: ids
  for c in cols:
    ui.rect(rect(c[2], head.y, 1, RowH), colBorder)
    ui.textIn(ui.ellipsize(c[1], c[3] - 14, FontSmall), rect(c[2] + 8, head.y, c[3] - 14, RowH),
      colTextDim, FontSmall)
  # Column edges: drag to resize, double-click to fit.
  for i, c in cols:
    if i == cols.high: break
    let edge = rect(c[2] + c[3] - 4, head.y, 8, RowH)
    if not ui.hover(edge) or not ui.pressed(): continue
    ui.consumeClick()
    if ui.countClick("pg-edge-" & c[0]) >= 2:
      var fit = ui.textSize(c[1], FontSmall).x + 22
      for row in d.rows: fit = max(fit, ui.textSize(cellText(row, c[0])).x + 22)
      d.colWidths[c[0]] = max(MinCol, fit)
      result = paPrefs
    else:
      d.colDrag = c[0]
      d.colDragFrom = (ui.mouse.x, c[3])
  if d.colDrag.len > 0:
    if ui.down():
      d.colWidths[d.colDrag] = max(MinCol, d.colDragFrom[1] + ui.mouse.x - d.colDragFrom[0]).float
    else:
      d.colDrag = ""
      result = paPrefs

  # The lines the body shows: a group's name, then its rows.
  type Line = tuple[group: PluginGroup, row: int]  # row -1: the group's name
  var lines: seq[Line]
  for g in PluginGroup:
    var first = true
    for i, row in d.rows:
      if row.group != g: continue
      if first:
        lines.add (g, -1)
        first = false
      lines.add (g, i)
  let body = rect(grid.x, grid.y + RowH - 1, grid.w, grid.h - RowH + 1)
  ui.rect(body, colBackground)
  let inner = rect(body.x + 1, body.y + 1, body.w - 2, body.h - 2)
  let content = lines.len.float32 * RowH
  let maxScroll = max(0'f32, content - inner.h)
  if ui.hover(body) and ui.scroll() != 0:
    d.scroll += ui.wheelNotches * RowH * 3
    ui.scrollConsumed = true
  d.scroll = clamp(d.scroll, 0, maxScroll)
  let rowW = inner.w - (if maxScroll > 0: BarW else: 0)
  let outerClip = ui.hitClip
  ui.hitClip = inner
  ui.sk.pushClipRect(inner)
  for k, line in lines:
    let y = inner.y + k.float32 * RowH - d.scroll
    if y + RowH < inner.y or y > inner.y + inner.h: continue
    let rr = rect(inner.x, y, rowW, RowH)
    let hov = ui.hover(rr)
    if line.row < 0:
      # The group's name: its box ticks (or unticks) its rows.
      ui.rect(rr, colPanel)
      ui.rect(rect(rr.x, y + RowH - 1, rr.w, 1), colBorder)
      let gids = d.rows.filterIt(it.group == line.group).mapIt(it.id)
      let n = gids.countIt(it in d.checked)
      ui.checkBox(vec2(rr.x + CheckW / 2, y + RowH / 2), n == gids.len, n > 0 and n < gids.len, hov)
      ui.textIn($line.group & " (" & $gids.len & ")", rect(rr.x + CheckW + 8, y, rr.w - CheckW - 16, RowH),
        colText, FontSmall)
      if hov and ui.pressed():
        ui.consumeClick()
        if n == gids.len: d.checked.keepItIf(it notin gids)
        else:
          for id in gids:
            if id notin d.checked: d.checked.add id
      continue
    let row = d.rows[line.row]
    let on = row.id in d.checked
    if on: ui.rect(rr, colPressed)
    elif hov: ui.rect(rr, colHover)
    ui.rect(rect(rr.x, y + RowH - 1, rr.w, 1), colBorder)
    ui.checkBox(vec2(rr.x + CheckW / 2, y + RowH / 2), on, false, hov)
    if hov and ui.pressed():
      ui.consumeClick()
      if on: d.checked.keepItIf(it != row.id) else: d.checked.add row.id
    for c in cols:
      ui.rect(rect(c[2], y, 1, RowH), colBorder)
      let cw = min(c[3], inner.x + rowW - c[2]) - 16
      if cw <= 0: continue
      let text = cellText(row, c[0])
      let col = if c[0] == "status" and row.error or c[0] == "required" and row.requiredBad: colError
                elif c[0] == "name": colText
                elif row.group == pgAvailable and c[0] == "latest" and row.canInstall: colText
                elif c[0] == "status" and row.canInstall and row.installed.len > 0: colAccent
                else: colTextDim
      ui.textIn(ui.ellipsize(text, cw), rect(c[2] + 8, y, cw, RowH), col)
      if c[0] == "required" and row.requiredTip.len > 0:
        ui.tip(rect(c[2], y, c[3], RowH), row.requiredTip)
      elif c[0] in ["status", "description", "source"] and ui.textSize(text).x > cw:
        ui.tip(rect(c[2], y, c[3], RowH), text)
  if lines.len == 0:
    ui.textIn(if d.fetching: "Looking up the plugin index..." else: "No plugins installed, none in the index",
      rect(inner.x, inner.y, inner.w, RowH * 3), colTextDim, h = CenterAlign)
  ui.sk.popClipRect()
  ui.hitClip = outerClip
  ui.border(body, colBorder)
  if maxScroll > 0:
    let track = rect(inner.x + inner.w - BarW + 2, inner.y + 2, BarW - 4, inner.h - 4)
    let th = max(20'f32, track.h * inner.h / content)
    let span = track.h - th
    let bhov = ui.hover(rect(track.x - 2, track.y, track.w + 4, track.h))
    if bhov and ui.pressed():
      ui.consumeClick()
      d.dragBar = true
      d.dragBarFrom = (ui.mouse.y, d.scroll)
    if d.dragBar:
      if ui.down() and span > 0:
        d.scroll = clamp(d.dragBarFrom[1] + (ui.mouse.y - d.dragBarFrom[0]) / span * maxScroll, 0, maxScroll)
      else: d.dragBar = false
    ui.rect(rect(track.x, track.y + span * d.scroll / maxScroll, track.w, th),
      if d.dragBar or bhov: colTextDim else: colTrack)
  if ctrl and w.buttonPressed[KeyA] and ui.focusId.len == 0: d.checked = ids

  # What waits for a restart, and Restart Now.
  if d.restart.len > 0:
    let y = r.y + r.h - 50 - 44
    ui.rect(rect(r.x + 1, y, r.w - 2, 1), colBorder)
    let nowR = rect(r.x + r.w - 16 - 132, y + 7, 132, 30)
    ui.textIn(ui.ellipsize("Restart to finish: " & d.restart, nowR.x - r.x - 32),
      rect(r.x + 16, y + 7, nowR.x - r.x - 32, 30), colAccent)
    if ui.textButton("pg-restart", nowR, "Restart Now"): result = paRestart
    ui.tip(nowR, "Restart the player, bringing back what's playing")

  # The buttons, each acting on the ticked rows it applies to.
  let sel = d.ticked
  let toInstall = sel.filterIt(it.canInstall)
  let toToggle = sel.filterIt(it.canToggle)
  let toRemove = sel.filterIt(it.canRemove)
  ui.rect(rect(r.x + 1, r.y + r.h - 50, r.w - 2, 1), colBorder)
  let by = r.y + r.h - 40
  let instR = rect(r.x + 16, by, 120, 30)
  let togR = rect(instR.x + instR.w + 8, by, 136, 30)
  let remR = rect(togR.x + togR.w + 8, by, 104, 30)
  let updatesOnly = toInstall.len > 0 and toInstall.allIt(it.installed.len > 0)
  let instLabel = if updatesOnly: "Update" else: "Install"
  if ui.textButton("pg-install", instR, instLabel & (if toInstall.len > 0: " (" & $toInstall.len & ")" else: ""),
      enabled = toInstall.len > 0 and d.busy.len == 0):
    d.asked = toInstall.mapIt(it.id)
    d.confirm = paInstall
  ui.tip(instR, if d.busy.len > 0: d.busy
                elif toInstall.len > 0: "Download and install the ticked plugins (or their updates)"
                else: "Tick plugins not installed, or with an update, to install them")
  if ui.textButton("pg-toggle", togR, "Enable/Disable" & (if toToggle.len > 0: " (" & $toToggle.len & ")" else: ""),
      enabled = toToggle.len > 0):
    result = paToggle
  ui.tip(togR, if toToggle.len > 0: "Turn each ticked plugin on if it's off, off if it's on"
               else: "Tick installed plugins to turn them on or off")
  if ui.textButton("pg-remove", remR, "Remove" & (if toRemove.len > 0: " (" & $toRemove.len & ")" else: ""),
      enabled = toRemove.len > 0 and d.busy.len == 0):
    d.asked = toRemove.mapIt(it.id)
    d.confirm = paRemove
  ui.tip(remR, if toRemove.len > 0: "Remove the ticked plugins"
               else: "Tick installed plugins to remove them (those built from a source tree can't be)")
  let say = if d.busy.len > 0: d.busy else: d.outcome
  if say.len > 0:
    let bx = remR.x + remR.w + 16
    let bw = r.x + r.w - 16 - 112 - 16 - bx
    ui.textIn(ui.ellipsize(say, bw), rect(bx, by, bw, 30),
      if d.busy.len == 0 and d.outcomeError: colError else: colTextDim)
    if ui.textSize(say).x > bw: ui.tip(rect(bx, by, bw, 30), say)
  if ui.textButton("pg-close", rect(r.x + r.w - 112 - 16, by, 112, 30), "Close", primary = true):
    result = paClose
  if ui.focusId.len == 0 and w.buttonPressed[KeyEscape]: result = paClose
