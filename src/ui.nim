## Small immediate-mode widget layer on top of Silky's drawing primitives.

import std/[strformat, strutils, math]
from std/times import epochTime
import silky, vmath, bumpy, chroma, pixie, opengl
import theme, xwin, glyphcache

type
  Ui* = ref object
    sk*: Silky
    window*: Window
    mouse*: Vec2
    size*: Vec2
    captured*: bool          ## A popup/modal owns the mouse this frame.
    clickConsumed*: bool     ## The left press/release was handled already.
    activeId*: string        ## Widget currently being dragged.
    pressId*: string         ## Widget the left press started on.
    scrollConsumed*: bool
    tooltip*: string
    tooltipAnchor*: Rect
    fakeMouse*: Vec2         ## debug scripting: overrides the pointer when x >= 0
    hitClip*: Rect           ## when w > 0, the mouse only hits widgets inside it
    focusId*: string         ## text field owning the keyboard
    caret*: int              ## byte offset of the caret in the focused field
    selAnchor*: int          ## other end of the focused field's selection (== caret: none)
    dragFrom*: int           ## text field press: byte offset under the press
    dragX*: float32          ## text field press: where it happened
    clickCount*: int         ## text field press: 1, 2 (word), 3 (all) in a quick series
    clickTime: float         ## when the last text field press happened
    clickPos: Vec2           ## where
    clickId: string          ## on which field
    fieldScroll*: float32    ## horizontal scroll of the focused field's text
    editText*: string        ## numberField: text being typed
    typed*: string           ## text typed since the previous frame
    typedPending*: string    ## filled by the window's rune callback
    navId*: string           ## widget with keyboard focus (moved with Tab)
    navVisible*: bool        ## keyboard was used last: draw the focus ring
    focusFresh*: bool        ## focusId was just given by Tab, not by a click
    enterUsed*: bool         ## a focused button took Enter this frame
    tabStops*: seq[TabStop]  ## focusable widgets drawn this frame, in order

  TabStop* = object
    id*: string
    r*: Rect
    edit*: bool              ## a text input: focusing it starts editing

  EditEvent* = enum
    eeChanged, eeFocused, eeCommitted

  ChipKind* = enum
    ## What a text field with chips makes of a comma-separated part of its text.
    ckText    ## free text, drawn as typed
    ckTag     ## a tag: drawn as a chip once a comma ends it
    ckScope   ## a tag a double-click selects after (the Library search's in:)

  FieldPiece = object
    ## A run of a chip field's text as drawn: as typed, or one tag as a chip.
    a, b: int        ## the bytes it covers; a chip's run goes on past its comma
                     ## and the spaces after it, which aren't drawn
    t: int           ## a chip: where its tag ends
    chip: bool
    kind: ChipKind
    x, w: float32    ## where it's drawn from the text's start and how wide (a
                     ## chip's gap after it included)

proc readFramebuffer*(size: IVec2): Image =
  result = newImage(size.x, size.y)
  glReadPixels(0, 0, size.x, size.y, GL_RGBA, GL_UNSIGNED_BYTE, result.data[0].addr)
  result.flipVertical()

when not defined(windows):
  var offPixels: seq[uint8]  ## BGRA, top row first: the last offscreen frame

  proc beginOffscreen*(sk: Silky, fb, size: IVec2, background: ColorRGBX) =
    ## Makes sk's next frame, size big, draw into the current (main window's)
    ## back buffer, fb big, in as many tiles as it takes, each read back into
    ## offscreenPixels for putPixels. Only right after the main swap, when
    ## that buffer is free to scribble on. See xwin_x11's putPixelsOn for why.
    offPixels.setLen(max(0, size.x * size.y * 4))
    sk.drawer.tiles.setLen 0
    var rects: seq[tuple[x, y, w, h: int32]]
    if fb.x > 0 and fb.y > 0:
      for ty in countup(0'i32, size.y - 1, fb.y):
        for tx in countup(0'i32, size.x - 1, fb.x):
          let r = (x: tx, y: ty, w: min(fb.x, size.x - tx), h: min(fb.y, size.y - ty))
          rects.add r
          # Lower left corner that puts the tile's rows at the buffer's bottom.
          sk.drawer.tiles.add ivec2(-r.x, r.y + r.h - size.y)
    var tile = newSeq[uint8](min(size.x, fb.x).max(0) * min(size.y, fb.y).max(0) * 4)
    let c = background.color
    sk.drawer.beforeTile = proc (i: int) =
      glClearColor(c.r, c.g, c.b, 1)
      glClear(GL_COLOR_BUFFER_BIT)
    sk.drawer.afterTile = proc (i: int) =
      let r = rects[i]
      glPixelStorei(GL_PACK_ALIGNMENT, 1)
      glReadPixels(0, 0, r.w, r.h, GL_BGRA, GL_UNSIGNED_BYTE, tile[0].addr)
      for y in 0 ..< r.h:  # GL rows run bottom-up
        copyMem(offPixels[((r.y + y) * size.x + r.x) * 4].addr,
                tile[(r.h - 1 - y) * r.w * 4].addr, r.w * 4)

  proc endOffscreen*(sk: Silky) =
    sk.drawer.tiles.setLen 0
    sk.drawer.beforeTile = nil
    sk.drawer.afterTile = nil

  proc offscreenPixels*(): lent seq[uint8] = offPixels

  proc offscreenImage*(size: IVec2): Image =
    ## The last offscreen frame as an image (for screenshots).
    result = newImage(size.x, size.y)
    for i in 0 ..< min(result.data.len, offPixels.len div 4):
      result.data[i] = rgbx(offPixels[i * 4 + 2], offPixels[i * 4 + 1], offPixels[i * 4], 255)

proc newUi*(sk: Silky, window: Window): Ui =
  Ui(sk: sk, window: window, fakeMouse: vec2(-1, -1))

proc scale*(ui: Ui): float32 =
  ## Window pixels per UI unit (Options > Player > UI scaling). Layout,
  ## mouse and sizes here are in UI units.
  ui.sk.uiScale

proc beginFrame*(ui: Ui) =
  ui.mouse = if ui.fakeMouse.x >= 0: ui.fakeMouse else: ui.window.mousePos.vec2 / ui.scale
  # Windy only tracks the pointer from motion events, so a click without a
  # preceding motion (e.g. the first one after the window appears or gets
  # focus) would be tested against a stale position. Ask the server instead.
  if ui.fakeMouse.x < 0:
    for b in [MouseLeft, MouseRight, MouseMiddle]:
      if ui.window.buttonPressed[b] or ui.window.buttonReleased[b]:
        ui.mouse = ui.window.pointerPos.local.vec2 / ui.scale
        break
  ui.size = ui.window.size.vec2 / ui.scale
  ui.captured = false
  ui.clickConsumed = false
  ui.scrollConsumed = false
  ui.tooltip = ""
  ui.typed = ui.typedPending
  ui.typedPending = ""
  ui.enterUsed = false
  ui.tabStops.setLen 0
  for b in [MouseLeft, MouseRight, MouseMiddle]:
    if ui.window.buttonPressed[b]: ui.navVisible = false

proc endFrame*(ui: Ui) =
  if ui.window.buttonReleased[MouseLeft] or not ui.window.buttonDown[MouseLeft]:
    ui.activeId = ""
    ui.pressId = ""

proc inside*(p: Vec2, r: Rect): bool =
  p.x >= r.x and p.y >= r.y and p.x < r.x + r.w and p.y < r.y + r.h

proc hover*(ui: Ui, r: Rect): bool =
  not ui.captured and ui.mouse.inside(r) and
    (ui.hitClip.w <= 0 or ui.mouse.inside(ui.hitClip))

proc pressed*(ui: Ui, b = MouseLeft): bool =
  ui.window.buttonPressed[b] and not (b == MouseLeft and ui.clickConsumed)

proc released*(ui: Ui, b = MouseLeft): bool =
  ui.window.buttonReleased[b] and not (b == MouseLeft and ui.clickConsumed)

proc down*(ui: Ui, b = MouseLeft): bool = ui.window.buttonDown[b]

proc consumeClick*(ui: Ui) = ui.clickConsumed = true

proc scroll*(ui: Ui): float32 =
  ## Wheel movement this frame in X11 units: ±10 per notch, + = down.
  if ui.scrollConsumed: return 0
  when defined(windows):
    # Windy reports notches there (WHEEL_DELTA = 1), + = up.
    -ui.window.scrollDelta.y * 10
  else:
    ui.window.scrollDelta.y

proc wheelNotches*(ui: Ui): float32 =
  ## Wheel notches this frame, + = down (added up when several arrive within
  ## one poll).
  ui.scroll() / 10

proc shiftDown*(w: Window): bool = w.buttonDown[KeyLeftShift] or w.buttonDown[KeyRightShift]

# --- keyboard focus ----------------------------------------------------------

proc tabStop*(ui: Ui, id: string, r: Rect, edit = false): bool =
  ## Adds a widget to this frame's Tab order; true when it has keyboard focus.
  ui.tabStops.add TabStop(id: id, r: r, edit: edit)
  ui.navId == id

proc navKey*(ui: Ui, id: string, key: Button): bool =
  ## key was pressed while widget id has keyboard focus (and no text field does).
  ui.navId == id and ui.focusId.len == 0 and ui.window.buttonPressed[key]

proc tabNavigate*(ui: Ui): int =
  ## Moves keyboard focus on Tab / Shift+Tab through this frame's stops.
  ## Returns the index of the newly focused stop, or -1.
  let w = ui.window
  result = -1
  if not w.buttonPressed[KeyTab] or ui.tabStops.len == 0: return
  if w.buttonDown[KeyLeftControl] or w.buttonDown[KeyRightControl] or
     w.buttonDown[KeyLeftAlt] or w.buttonDown[KeyRightAlt]: return
  let n = ui.tabStops.len
  var i = -1
  for k, s in ui.tabStops:
    if s.id == ui.navId: i = k
  result =
    if i < 0: (if w.shiftDown: n - 1 else: 0)
    else: (i + (if w.shiftDown: n - 1 else: 1)) mod n
  let s = ui.tabStops[result]
  ui.navId = s.id
  ui.navVisible = true
  ui.focusId = if s.edit: s.id else: ""
  ui.focusFresh = s.edit

# --- drawing helpers -------------------------------------------------------

proc rect*(ui: Ui, r: Rect, color: ColorRGBX) =
  ui.sk.drawRect(r.xy, r.wh, color)

proc gradient*(ui: Ui, r: Rect, tl, tr, br, bl: ColorRGBX) =
  ## r filled with its corners' colors blended across it (premultiplied).
  let e = ui.sk.atlas.entries[WhiteTileKey]
  let uv = vec2(e.x.float32 + e.width.float32 / 2, e.y.float32 + e.height.float32 / 2)
  let (p0, p1, p2, p3) = (r.xy, vec2(r.x + r.w, r.y), r.xy + r.wh, vec2(r.x, r.y + r.h))
  ui.sk.drawTriangle([p0, p1, p2], [uv, uv, uv], [tl, tr, br])
  ui.sk.drawTriangle([p0, p2, p3], [uv, uv, uv], [tl, br, bl])

proc blend*(a, b: ColorRGBX, t: float32): ColorRGBX =
  ## a at t = 0, b at t = 1 (premultiplied).
  proc ch(x, y: uint8): uint8 = uint8(x.float32 + (y.float32 - x.float32) * clamp(t, 0, 1))
  rgbx(ch(a.r, b.r), ch(a.g, b.g), ch(a.b, b.b), ch(a.a, b.a))

proc pill*(ui: Ui, r: Rect, top, bottom: ColorRGBX, feather = 0'f32) =
  ## Upright r with round ends, its color blended from top to bottom. The edge
  ## fades out across feather (0: one window pixel, which antialiases it).
  const ArcSteps = 8
  let f = if feather > 0: feather else: 1 / ui.scale
  let e = ui.sk.atlas.entries[WhiteTileKey]
  let uv = vec2(e.x.float32 + e.width.float32 / 2, e.y.float32 + e.height.float32 / 2)
  let radius = min(r.w, r.h) / 2
  let (inner, outer) = (max(0'f32, radius - f / 2), radius + f / 2)
  let center = r.xy + r.wh / 2
  var solid, faded: array[2 * (ArcSteps + 1), Vec2]
  for i in 0 .. ArcSteps:
    let angle = PI.float32 * i.float32 / ArcSteps
    let d = vec2(cos(angle), sin(angle))
    # The bottom end sweeps right to left, the top one on from there.
    let (lo, hi) = (vec2(center.x, r.y + r.h - radius), vec2(center.x, r.y + radius))
    solid[i] = lo + d * inner
    faded[i] = lo + d * outer
    solid[i + ArcSteps + 1] = hi - d * inner
    faded[i + ArcSteps + 1] = hi - d * outer
  proc shade(p: Vec2): ColorRGBX = blend(top, bottom, (p.y - r.y) / max(r.h, 1))
  let clear = rgbx(0, 0, 0, 0)
  for i in 0 .. solid.high:
    let j = (i + 1) mod solid.len
    let (a, b) = (solid[i], solid[j])
    ui.sk.drawTriangle([center, a, b], [uv, uv, uv], [shade(center), shade(a), shade(b)])
    ui.sk.drawTriangle([a, faded[i], faded[j]], [uv, uv, uv], [shade(a), clear, clear])
    ui.sk.drawTriangle([a, faded[j], b], [uv, uv, uv], [shade(a), clear, shade(b)])

proc roundRect*(ui: Ui, r: Rect, color: ColorRGBX, radius: float32, feather = 0'f32) =
  ## r filled with rounded corners. The edge fades out across feather (0: one
  ## window pixel, which antialiases it); a wide one makes a soft shadow.
  const ArcSteps = 6
  let f = if feather > 0: feather else: 1 / ui.scale
  let e = ui.sk.atlas.entries[WhiteTileKey]
  let uv = vec2(e.x.float32 + e.width.float32 / 2, e.y.float32 + e.height.float32 / 2)
  let rad = clamp(radius, 0, min(r.w, r.h) / 2)
  let (inner, outer) = (max(0'f32, rad - f / 2), rad + f / 2)
  let center = r.xy + r.wh / 2
  # The corners' centers, clockwise from the top left, each sweeping its quarter.
  let corners = [vec2(r.x + rad, r.y + rad), vec2(r.x + r.w - rad, r.y + rad),
                 vec2(r.x + r.w - rad, r.y + r.h - rad), vec2(r.x + rad, r.y + r.h - rad)]
  var solid, faded: array[4 * (ArcSteps + 1), Vec2]
  for k, cc in corners:
    for i in 0 .. ArcSteps:
      let angle = PI.float32 * (1 + k.float32 / 2 + i.float32 / (2 * ArcSteps))
      let d = vec2(cos(angle), sin(angle))
      solid[k * (ArcSteps + 1) + i] = cc + d * inner
      faded[k * (ArcSteps + 1) + i] = cc + d * outer
  let clear = rgbx(0, 0, 0, 0)
  for i in 0 .. solid.high:
    let j = (i + 1) mod solid.len
    let (a, b) = (solid[i], solid[j])
    ui.sk.drawTriangle([center, a, b], [uv, uv, uv], [color, color, color])
    ui.sk.drawTriangle([a, faded[i], faded[j]], [uv, uv, uv], [color, clear, clear])
    ui.sk.drawTriangle([a, faded[j], b], [uv, uv, uv], [color, clear, color])

proc stripes*(ui: Ui, r: Rect, color: ColorRGBX, period = 8'f32, width = 4'f32) =
  ## r crossed by 45-degree stripes. Stripes keep their place when the rect only
  ## changes width, so one rect can fill up over another.
  let e = ui.sk.atlas.entries[WhiteTileKey]
  let uv = vec2(e.x.float32 + e.width.float32 / 2, e.y.float32 + e.height.float32 / 2)
  let (lo, hi) = (r.x, r.x + r.w)
  var x = r.x - r.h - width
  while x < hi:
    let p0 = vec2(clamp(x + r.h, lo, hi), r.y)
    let p1 = vec2(clamp(x + r.h + width, lo, hi), r.y)
    let p2 = vec2(clamp(x + width, lo, hi), r.y + r.h)
    let p3 = vec2(clamp(x, lo, hi), r.y + r.h)
    ui.sk.drawTriangle([p0, p1, p2], [uv, uv, uv], [color, color, color])
    ui.sk.drawTriangle([p0, p2, p3], [uv, uv, uv], [color, color, color])
    x += period

proc stripeOrigin*(r: Rect, width = 4'f32): float32 = r.x + r.y - width
  ## Where stripes(r) has its stripes, for stripedColumn to match them.

proc stripedColumn*(ui: Ui, x, y0, y1: float32, color: ColorRGBX, origin: float32,
                    period = 8'f32, width = 4'f32) =
  ## The 1-unit column at x, from y0 to y1, as the 45-degree stripes of
  ## stripes(r) cross it, `origin` being stripeOrigin(r): columns side by
  ## side draw one striped shape, in step with r's.
  # Stripe k covers x + y - origin in [k * period, k * period + width). Walked
  # by a counted k: stepping y by what's left of a stripe stalled on float32
  # rounding (a step of 0) and froze the app with a black window.
  let s = x.float64 - origin.float64
  let span = y1.float64 - y0.float64
  if not (span > 0 and span < 1e6 and abs(s) < 1e9 and period > 0): return  # NaN fails too
  let p = period.float64
  let k0 = floor((y0.float64 + s) / p)
  for i in 0 .. int(span / p) + 1:
    let top = (k0 + i.float64) * p - s
    let a = max(y0.float64, top)
    let b = min(y1.float64, top + width.float64)
    if b > a: ui.sk.drawRect(vec2(x, a.float32), vec2(1, float32(b - a)), color)

proc border*(ui: Ui, r: Rect, color: ColorRGBX, t = 1'f32) =
  ui.sk.drawRect(r.xy, vec2(r.w, t), color)
  ui.sk.drawRect(vec2(r.x, r.y + r.h - t), vec2(r.w, t), color)
  ui.sk.drawRect(vec2(r.x, r.y), vec2(t, r.h), color)
  ui.sk.drawRect(vec2(r.x + r.w - t, r.y), vec2(t, r.h), color)

proc dashedBorder*(ui: Ui, r: Rect, color: ColorRGBX, dash, gap: float32, t = 1'f32) =
  var x = r.x
  while x < r.x + r.w:
    let w = min(dash, r.x + r.w - x)
    ui.rect(rect(x, r.y, w, t), color)
    ui.rect(rect(x, r.y + r.h - t, w, t), color)
    x += dash + gap
  var y = r.y
  while y < r.y + r.h:
    let h = min(dash, r.y + r.h - y)
    ui.rect(rect(r.x, y, t, h), color)
    ui.rect(rect(r.x + r.w - t, y, t, h), color)
    y += dash + gap

# Each adds the characters the atlas lacks first (glyphcache).

proc textSize*(ui: Ui, s: string, font = FontMain): Vec2 =
  ui.sk.ensureGlyphs(font, s)
  ui.sk.getTextSize(font, s)

proc text*(ui: Ui, s: string, pos: Vec2, color = colText, font = FontMain) =
  ui.sk.ensureGlyphs(font, s)
  discard ui.sk.drawText(font, s, pos.floor, color, clip = false)

proc textIn*(ui: Ui, s: string, r: Rect, color = colText, font = FontMain,
             h = LeftAlign, v = MiddleAlign) =
  ## Draws text clipped and aligned inside a rect.
  ui.sk.ensureGlyphs(font, s)
  discard ui.sk.drawText(font, s, r.xy.floor, color, r.w, r.h, clip = true,
    hAlign = h, vAlign = v)

proc ellipsize*(ui: Ui, s: string, maxW: float32, font = FontMain): string =
  if ui.textSize(s, font).x <= maxW: return s
  var lo = 0
  var hi = s.len
  while lo < hi:
    let mid = (lo + hi + 1) div 2
    if ui.textSize(s[0 ..< mid] & "…", font).x <= maxW: lo = mid
    else: hi = mid - 1
  # Avoid cutting a UTF-8 sequence in half. lo can reach s.len: with invalid
  # UTF-8 (Windows-1252 preset comments, Latin-1 file names) a lead byte
  # swallows the bytes after it, so s & "…" can measure narrower than s.
  while lo > 0 and lo < s.len and (s[lo].ord and 0xC0) == 0x80: dec lo
  s[0 ..< lo] & "…"

proc wrapText*(ui: Ui, s: string, width: float32, maxLines: int, font = FontMain): seq[string] =
  ## Greedy word wrap; the last line is ellipsized when text remains.
  var line = ""
  let words = s.split(' ')
  for i, word in words:
    let next = if line.len == 0: word else: line & " " & word
    if line.len > 0 and ui.textSize(next, font).x > width:
      if result.len == maxLines - 1:
        result.add ui.ellipsize(line & " " & words[i .. ^1].join(" "), width, font)
        return
      result.add ui.ellipsize(line, width, font)
      line = word
    else:
      line = next
  if line.len > 0: result.add ui.ellipsize(line, width, font)

proc focusRing*(ui: Ui, r: Rect) =
  ## Keyboard focus marker around a widget, shown after Tab was used.
  if ui.navVisible: ui.border(rect(r.x - 3, r.y - 3, r.w + 6, r.h + 6), colAccent)

proc icon*(ui: Ui, name: string, center: Vec2, color = colText) =
  let sz = ui.sk.getImageSize(name)
  ui.sk.drawImage(name, (center - sz / 2).floor, color)

proc tip*(ui: Ui, r: Rect, s: string) =
  if ui.hover(r): ui.tooltip = s; ui.tooltipAnchor = r

proc drawTooltip*(ui: Ui) =
  if ui.tooltip.len == 0 or ui.sk.mouseIdleTime < 0.5: return
  let sz = ui.textSize(ui.tooltip, FontSmall) + vec2(14, 8)
  var p = vec2(ui.mouse.x + 12, ui.tooltipAnchor.y - sz.y - 6)
  p.x = clamp(p.x, 4, ui.size.x - sz.x - 4)
  if p.y < 4: p.y = ui.tooltipAnchor.y + ui.tooltipAnchor.h + 6
  ui.sk.pushLayer(PopupsLayer)
  ui.rect(rect(p, sz), colPopup)
  ui.border(rect(p, sz), colBorder)
  ui.text(ui.tooltip, p + vec2(7, 4), colText, FontSmall)
  ui.sk.popLayer()

# --- widgets ---------------------------------------------------------------

proc iconButton*(ui: Ui, id: string, r: Rect, iconName: string, tooltip = "",
                 enabled = true, toggled = false, toggledCol = colAccent): bool =
  let hov = enabled and ui.hover(r)
  if hov and ui.pressed():
    ui.pressId = id
    ui.consumeClick()
  let isDown = hov and ui.pressId == id and ui.down()
  if isDown: ui.rect(r, colPressed)
  elif hov: ui.rect(r, colHover)
  let col =
    if not enabled: colTextDisabled
    elif toggled: toggledCol
    elif hov: colWhite
    else: colText
  ui.icon(iconName, r.xy + r.wh / 2, col)
  if tooltip.len > 0: ui.tip(r, tooltip)
  if hov and ui.window.buttonReleased[MouseLeft] and ui.pressId == id:
    result = true

proc textButton*(ui: Ui, id: string, r: Rect, label: string, primary = false,
                 enabled = true): bool =
  if not enabled:
    ui.rect(r, colPanelRaised)
    ui.border(r, colBorder)
    ui.textIn(label, r, colTextDisabled, h = CenterAlign)
    return
  let hov = ui.hover(r)
  let focused = ui.tabStop(id, r)
  if hov and ui.pressed():
    ui.pressId = id
    ui.navId = id
    ui.consumeClick()
  let base = if primary: colAccent else: colPanelRaised
  let col =
    if hov and ui.pressId == id and ui.down(): colPressed
    elif hov: (if primary: colAccentHover else: colHover)
    else: base
  ui.rect(r, col)
  if not primary: ui.border(r, colBorder)
  ui.textIn(label, r, if primary: colOnAccent else: colText, h = CenterAlign)
  if focused: ui.focusRing(r)
  if hov and ui.window.buttonReleased[MouseLeft] and ui.pressId == id:
    result = true
  if ui.navKey(id, KeySpace) or ui.navKey(id, KeyEnter) or ui.navKey(id, NumpadEnter):
    ui.enterUsed = true
    result = true

proc scrollBar*(ui: Ui, id: string, gutter: Rect, maxScroll: float32,
    scroll: var float32, grab: var (float32, float32), blocked = false, mark = -1'f32) =
  ## A plain scroll bar filling gutter, beside a list as high as gutter that
  ## scrolls by up to maxScroll: drag its thumb, or click the track to jump
  ## there. It lights up under the pointer. id: the ui's activeId while
  ## dragged; grab: the pointer's y and scroll when that began; blocked: the
  ## pointer is on something else there (an edge that resizes); mark: where
  ## in the list (0 top, 1 bottom) a line marks the track, over the thumb
  ## too (the row playing), -1 none.
  let track = rect(gutter.x + 3, gutter.y + 3, gutter.w - 6, gutter.h - 6)
  if track.h <= 0 or maxScroll <= 0: return
  let thumbH = max(28'f32, track.h * gutter.h / (gutter.h + maxScroll)).min(track.h)
  let span = track.h - thumbH
  let over = ui.hover(gutter) and not blocked
  if over and ui.pressed():
    ui.consumeClick()
    ui.activeId = id
    let ty = track.y + span * scroll / maxScroll
    if not (ui.mouse.y >= ty and ui.mouse.y <= ty + thumbH) and span > 0:
      scroll = clamp((ui.mouse.y - track.y - thumbH / 2) / span * maxScroll, 0, maxScroll)
    grab = (ui.mouse.y, scroll)
  if ui.activeId == id and span > 0:
    let (y0, s0) = grab
    scroll = clamp(s0 + (ui.mouse.y - y0) / span * maxScroll, 0, maxScroll)
  let ty = track.y + span * scroll / maxScroll
  ui.pill(track, colPanelRaised, colPanelRaised)
  let lit = ui.activeId == id or over
  ui.pill(rect(track.x, ty, track.w, thumbH), if lit: colAccentHover else: colTextDisabled,
    if lit: colAccent else: colTextDisabled)
  if mark >= 0:
    let my = floor(track.y + track.h * clamp(mark, 0, 1))
    ui.rect(rect(track.x - 1, my - 1, track.w + 2, 2), if lit: colWhite else: colAccent)

proc checkbox*(ui: Ui, id: string, pos: Vec2, label: string, value: var bool,
               enabled = true): bool =
  let box = rect(pos.x, pos.y + 3, 16, 16)
  let r = rect(pos.x, pos.y, 22 + ui.textSize(label).x, 22)
  let hov = enabled and ui.hover(r)
  let focused = enabled and ui.tabStop(id, r)
  if hov and ui.pressed():
    ui.pressId = id
    ui.navId = id
    ui.consumeClick()
  if focused: ui.focusRing(r)
  ui.rect(box, if value and enabled: colAccent else: colPanelRaised)
  ui.border(box, if hov: colAccent else: colBorder)
  if value: ui.icon("check16", box.xy + box.wh / 2, if enabled: colOnAccent else: colTextDisabled)
  ui.textIn(label, rect(pos.x + 24, pos.y, r.w, 22), if enabled: colText else: colTextDisabled)
  if (hov and ui.window.buttonReleased[MouseLeft] and ui.pressId == id) or
     (enabled and ui.navKey(id, KeySpace)):
    value = not value
    result = true

proc stepper*(ui: Ui, id: string, pos: Vec2, label: string, value: var float,
              step, lo, hi: float, unit = "", decimals = 0): bool =
  ## "label   [-] value [+]" row; returns true when value changed.
  ui.textIn(label, rect(pos.x, pos.y, 220, 24), colText)
  let minus = rect(pos.x + 230, pos.y, 24, 24)
  let valR = rect(pos.x + 256, pos.y, 84, 24)
  let plus = rect(pos.x + 342, pos.y, 24, 24)
  ui.rect(valR, colPanel)
  ui.border(valR, colBorder)
  let shown = if decimals == 0: $int(round(value)) else: formatFloat(value, ffDecimal, decimals)
  ui.textIn(shown & unit, valR, colText, h = CenterAlign)
  for (r, dir, sid) in [(minus, -1.0, "-"), (plus, 1.0, "+")]:
    let hov = ui.hover(r)
    if hov and ui.pressed():
      ui.pressId = id & sid
      ui.consumeClick()
    ui.rect(r, if hov: colHover else: colPanelRaised)
    ui.border(r, colBorder)
    ui.textIn(sid, r, colText, h = CenterAlign)
    if hov and ui.window.buttonReleased[MouseLeft] and ui.pressId == id & sid:
      value = clamp(value + dir * step, lo, hi)
      result = true

proc slider*(ui: Ui, id: string, r: Rect, value: var float, lo, hi, step: float): bool =
  ## Horizontal track with a knob: drag or click it, scroll over it, or
  ## Left/Right (Home/End) while it has keyboard focus. Returns true when
  ## value changed.
  let hov = ui.hover(r)
  let focused = ui.tabStop(id, r)
  if hov and ui.pressed():
    ui.activeId = id
    ui.navId = id
    ui.consumeClick()
  var v = value
  if ui.activeId == id and ui.down():
    v = lo + clamp((ui.mouse.x - r.x) / r.w, 0, 1) * (hi - lo)
  if hov and ui.scroll() != 0:
    v += (if ui.scroll() < 0: step else: -step)
    ui.scrollConsumed = true
  if ui.navKey(id, KeyRight) or ui.navKey(id, KeyUp): v += step
  if ui.navKey(id, KeyLeft) or ui.navKey(id, KeyDown): v -= step
  if ui.navKey(id, KeyHome): v = lo
  if ui.navKey(id, KeyEnd): v = hi
  v = clamp(round((v - lo) / step) * step + lo, lo, hi)
  if v != value:
    value = v
    result = true
  let cy = r.y + r.h / 2
  let frac = clamp((value - lo) / (hi - lo), 0, 1).float32
  ui.rect(rect(r.x, cy - 2, r.w, 4), colTrack)
  ui.rect(rect(r.x, cy - 2, r.w * frac, 4), colAccent)
  ui.icon("knob16", vec2(r.x + r.w * frac, cy),
    if hov or ui.activeId == id: colWhite else: colText)
  if focused: ui.focusRing(r)

proc vSlider*(ui: Ui, id: string, r: Rect, value: var float, lo, hi, step: float,
              origin = lo, fill = colAccent, ticks = 0.0, snapTo = NaN): bool =
  ## Vertical slider, hi at the top, its track filled from `origin` to the
  ## knob; otherwise as slider (Up/Down while it has keyboard focus). Lines
  ## mark every `ticks` (0: none), a longer one `origin`; a drag near
  ## `snapTo` lands on it unless Shift is held.
  const SnapPx = 5'f32
  let hov = ui.hover(r)
  let focused = ui.tabStop(id, r)
  if hov and ui.pressed():
    ui.activeId = id
    ui.navId = id
    ui.consumeClick()
  proc yOf(x: float): float32 = r.y + r.h * (1 - clamp((x - lo) / (hi - lo), 0, 1).float32)
  var v = value
  if ui.activeId == id and ui.down():
    v = hi - clamp((ui.mouse.y - r.y) / r.h, 0, 1) * (hi - lo)
    if not math.isNaN(snapTo) and not ui.window.shiftDown and abs(ui.mouse.y - yOf(snapTo)) <= SnapPx:
      v = snapTo
  if hov and ui.scroll() != 0:
    v += (if ui.scroll() < 0: step else: -step)
    ui.scrollConsumed = true
  if ui.navKey(id, KeyUp) or ui.navKey(id, KeyRight): v += step
  if ui.navKey(id, KeyDown) or ui.navKey(id, KeyLeft): v -= step
  if ui.navKey(id, KeyHome): v = lo
  if ui.navKey(id, KeyEnd): v = hi
  v = clamp(round((v - lo) / step) * step + lo, lo, hi)
  if v != value:
    value = v
    result = true
  let cx = r.x + r.w / 2
  if ticks > 0:
    var t = ceil(lo / ticks) * ticks
    while t <= hi + 1e-9:
      let ty = yOf(t).round
      let (len, col) = if t == origin: (7'f32, colTextDim) else: (4'f32, colBorder)
      ui.rect(rect(cx - 4 - len, ty, len, 1), col)
      ui.rect(rect(cx + 4, ty, len, 1), col)
      t += ticks
  let (ky, oy) = (yOf(value), yOf(origin))
  ui.rect(rect(cx - 2, r.y, 4, r.h), colTrack)
  ui.rect(rect(cx - 2, min(ky, oy), 4, abs(ky - oy)), fill)
  # A fader's cap.
  ui.rect(rect(cx - 9, ky - 3, 18, 6), if hov or ui.activeId == id: colWhite else: colText)
  if focused: ui.focusRing(r)

proc radioButton*(ui: Ui, id: string, pos: Vec2, label: string, selected: bool,
                  enabled = true): bool =
  ## Returns true when clicked while not selected.
  let r = rect(pos.x, pos.y, 22 + ui.textSize(label).x, 22)
  let hov = enabled and ui.hover(r)
  let focused = enabled and ui.tabStop(id, r)
  if hov and ui.pressed():
    ui.pressId = id
    ui.navId = id
    ui.consumeClick()
  if focused: ui.focusRing(r)
  let c = vec2(pos.x + 8, pos.y + 11)
  ui.icon("ring16", c, if hov or selected: colAccent else: colBorder)
  if selected: ui.icon("radio16", c, if enabled: colAccent else: colTextDisabled)
  ui.textIn(label, rect(pos.x + 24, pos.y, r.w, 22),
    if enabled: colText else: colTextDisabled)
  if (hov and ui.window.buttonReleased[MouseLeft] and ui.pressId == id) or
     (focused and ui.navKey(id, KeySpace)):
    result = not selected

proc groupHeader*(ui: Ui, pos: Vec2, w: float32, title: string) =
  ## Section title followed by a rule to the right edge.
  let tw = ui.textSize(title, FontSmall).x
  ui.textIn(title, rect(pos.x, pos.y, tw + 2, 20), colTextDim, FontSmall)
  ui.rect(rect(pos.x + tw + 10, pos.y + 10, max(0'f32, w - tw - 10), 1), colBorder)

proc prevRune(s: string, i: int): int =
  result = max(0, i - 1)
  while result > 0 and (s[result].ord and 0xC0) == 0x80: dec result

proc nextRune(s: string, i: int): int =
  result = min(s.len, i + 1)
  while result < s.len and (s[result].ord and 0xC0) == 0x80: inc result

proc countClick*(ui: Ui, id: string): int =
  ## Call on a left press over text input id: 1, then 2 (select a word) and
  ## 3 or more (select all) for presses in quick succession at the same spot.
  let now = epochTime()
  if id == ui.clickId and now - ui.clickTime < 0.4 and (ui.mouse - ui.clickPos).length <= 4:
    inc ui.clickCount
  else:
    ui.clickCount = 1
  ui.clickId = id
  ui.clickTime = now
  ui.clickPos = ui.mouse
  ui.clickCount

proc charClass*(c: char): int =
  ## What separates words: 0 whitespace, 1 letters, digits, underscores and
  ## any non-ASCII byte (so a UTF-8 character is never split), 2 the rest.
  if c in Whitespace: 0
  elif c in IdentChars or c.ord >= 0x80: 1
  else: 2

proc classes*(s: string): seq[int] =
  for c in s: result.add charClass(c)

proc wordLeft*(cls: openArray[int], i: int): int =
  ## Ctrl+Left from i: start of the word before it. cls holds each item's
  ## class; a run of the same nonzero class is a word, 0 is whitespace.
  result = min(i, cls.len)
  while result > 0 and cls[result - 1] == 0: dec result
  if result > 0:
    let c = cls[result - 1]
    while result > 0 and cls[result - 1] == c: dec result

proc wordRight*(cls: openArray[int], i: int): int =
  ## Ctrl+Right from i: start of the next word.
  result = max(i, 0)
  if result < cls.len and cls[result] != 0:
    let c = cls[result]
    while result < cls.len and cls[result] == c: inc result
  while result < cls.len and cls[result] == 0: inc result

proc wordAround*(cls: openArray[int], i: int): tuple[a, b: int] =
  ## Double-click on item i: the run of items of its class around it.
  if cls.len == 0: return (0, 0)
  let k = clamp(i, 0, cls.len - 1)
  result = (k, k + 1)
  while result.a > 0 and cls[result.a - 1] == cls[k]: dec result.a
  while result.b < cls.len and cls[result.b] == cls[k]: inc result.b

proc wordDrag*(cls: openArray[int], fromItem, toItem: int): tuple[anchor, caret: int] =
  ## Dragging after a double-click selects whole words, from the one first
  ## clicked to the one under the pointer.
  let w0 = wordAround(cls, fromItem)
  let w1 = wordAround(cls, toItem)
  if w1.a >= w0.a: (w0.a, max(w0.b, w1.b)) else: (w0.b, w1.a)

const
  TagChipPad = 5'f32  ## room left and right of a chip's text
  TagChipGap = 4'f32  ## after a chip, standing for its comma

type ChipRule* = proc (tag: string): ChipKind {.closure.}

iterator tagParts(text: string): tuple[s, t, q: int] =
  ## The comma-separated parts of text: where each one's text starts and
  ## ends (spaces around it left out), and where its comma is (text.len
  ## for the last part).
  var p = 0
  while true:
    var q = p
    while q < text.len and text[q] != ',': inc q
    var s = p
    while s < q and text[s] == ' ': inc s
    var t = q
    while t > s and text[t - 1] == ' ': dec t
    yield (s, t, q)
    if q >= text.len: break
    p = q + 1

proc partEnd(text: string, q: int): int =
  ## Past the comma at q and the spaces after it.
  result = min(q + 1, text.len)
  while result < text.len and text[result] == ' ': inc result

proc fieldPieces(ui: Ui, text: string, chips: ChipRule, lastToo: bool): seq[FieldPiece] =
  ## text cut into the runs drawn as typed and the tags drawn as chips: the
  ## ones a comma ends (lastToo: the last one as well).
  var plain = 0  # where the run drawn as typed began
  var x = 0'f32
  for (s, t, q) in tagParts(text):
    if t == s or (q >= text.len and not lastToo): continue
    let kind = chips(text[s ..< t])
    if kind == ckText: continue
    if s > plain:
      let w = ui.textSize(text[plain ..< s]).x
      result.add FieldPiece(a: plain, b: s, t: s, x: x, w: w)
      x += w
    let b = partEnd(text, q)
    let w = ui.textSize(text[s ..< t]).x + 2 * TagChipPad + TagChipGap
    result.add FieldPiece(a: s, b: b, t: t, chip: true, kind: kind, x: x, w: w)
    x += w
    plain = b
  if plain < text.len or result.len == 0:
    result.add FieldPiece(a: plain, b: text.len, t: plain, x: x,
                          w: ui.textSize(text[plain ..< text.len]).x)

proc pieceX(ui: Ui, text: string, ps: seq[FieldPiece], i: int): float32 =
  ## Where the caret at byte i is drawn, from the text's start. Past a
  ## chip's tag (its comma and spaces) it's after the chip's gap.
  for k, p in ps:
    if i < p.b or k == ps.high:
      if not p.chip: return p.x + ui.textSize(text[p.a ..< clamp(i, p.a, p.b)]).x
      if i <= p.t: return p.x + TagChipPad + ui.textSize(text[p.a ..< max(i, p.a)]).x
      return p.x + p.w

proc pieceHit(ui: Ui, text: string, ps: seq[FieldPiece], x: float32): tuple[i: int, chip: bool] =
  ## The character boundary nearest to x (from the text's start), and
  ## whether x is over a chip. The gap after a chip is past it.
  proc nearest(s: string, x: float32): int =
    while result < s.len:
      let j = nextRune(s, result)
      if x < (ui.textSize(s[0 ..< result]).x + ui.textSize(s[0 ..< j]).x) / 2: break
      result = j
  for k, p in ps:
    if x < p.x + p.w or k == ps.high:
      if not p.chip: return (p.a + nearest(text[p.a ..< p.b], x - p.x), false)
      if x >= p.x + p.w - TagChipGap: return (p.b, false)
      return (p.a + nearest(text[p.a ..< p.t], x - p.x - TagChipPad), x >= p.x)

proc pastChipTag(ps: seq[FieldPiece], i: int, forward: bool): int =
  ## i, or when it's between a chip's tag and what follows (in its hidden
  ## comma and spaces), the chip's end (forward: what follows).
  for p in ps:
    if p.chip and i > p.t and i < p.b: return (if forward: p.b else: p.t)
  i

proc freeText(text: string, chips: ChipRule): tuple[a, b: int] =
  ## The last run of parts that aren't tags, its outer spaces left out;
  ## (text.len, text.len) when every part is a tag.
  result = (text.len, text.len)
  var run = false
  for (s, t, q) in tagParts(text):
    if t == s: continue
    if chips(text[s ..< t]) == ckText:
      if run: result.b = t else: result = (s, t)
      run = true
    else: run = false

proc afterScope(text: string, chips: ChipRule): int =
  ## Past the first ckScope tag and its comma; 0 without one.
  for (s, t, q) in tagParts(text):
    if t > s and chips(text[s ..< t]) == ckScope: return partEnd(text, q)

proc textField*(ui: Ui, id: string, r: Rect, text: var string,
                placeholder = "", framed = true, lead = 0'f32,
                chips: ChipRule = nil, shiftEnter = ""): set[EditEvent] =
  ## Single-line text input. Focusing it (click or Tab) selects all of its
  ## text; Enter, Tab, Escape or a click elsewhere ends editing (eeCommitted).
  ## Dragging or Shift+click/arrows select, a double-click selects a word and
  ## a triple-click everything; Ctrl+arrows move by words, Ctrl+A/C/X/V work
  ## on the selection. Without framed the caller draws its ground; lead
  ## leaves room left of the text (for an icon). With shiftEnter,
  ## Shift+Enter types it (a line break's symbol) instead of ending editing.
  ##
  ## With chips, the comma-separated parts it names tags are drawn as chips
  ## once a comma ends them (unfocused, the last one too), the comma and
  ## the spaces after it left out. The caret goes into a chip (a click on
  ## it, the arrow keys), which opens it for editing. Focusing selects only
  ## the free text (a click on a chip puts the caret there instead), a
  ## double-click everything after the first ckScope tag, a triple-click
  ## everything; Backspace after a chip selects it, Delete at its end does
  ## nothing (its comma isn't seen).
  let w = ui.window
  let hov = ui.hover(r)
  let pad = 7'f32 + lead
  template pieces(): seq[FieldPiece] = ui.fieldPieces(text, chips, ui.focusId != id)
  proc hitIndex(text: string, x: float32, nearest = true): int =
    ## Character boundary nearest to window x, or with nearest off, where
    ## the character under x starts.
    let x = x - r.x - pad + (if ui.focusId == id: ui.fieldScroll else: 0)
    if chips != nil: return ui.pieceHit(text, pieces, x).i
    while result < text.len:
      let j = nextRune(text, result)
      let edge = if nearest: (ui.textSize(text[0 ..< result]).x + ui.textSize(text[0 ..< j]).x) / 2
                 else: ui.textSize(text[0 ..< j]).x
      if x < edge: break
      result = j
  proc selectOnFocus(text: string) =
    ## Focusing selects all of the text; with chips, the free text alone.
    ui.fieldScroll = 0
    if chips == nil: (ui.selAnchor, ui.caret) = (0, text.len)
    else: (ui.selAnchor, ui.caret) = freeText(text, chips)
  discard ui.tabStop(id, r, edit = true)
  if ui.focusId == id and ui.focusFresh:
    ui.focusFresh = false
    selectOnFocus(text)
    result.incl eeFocused
  if ui.focusId == id and w.buttonPressed[MouseLeft] and not hov:
    ui.focusId = ""
    result.incl eeCommitted
  if hov and ui.pressed():
    ui.consumeClick()
    ui.navId = id
    ui.activeId = id
    let onChip = chips != nil and
      ui.pieceHit(text, pieces, ui.mouse.x - r.x - pad +
                  (if ui.focusId == id: ui.fieldScroll else: 0)).chip
    ui.dragFrom = hitIndex(text, ui.mouse.x)
    ui.dragX = ui.mouse.x
    let clicks = ui.countClick(id)
    if ui.focusId != id:
      ui.focusId = id
      if onChip:
        # Straight into the tag clicked.
        ui.fieldScroll = 0
        (ui.selAnchor, ui.caret) = (ui.dragFrom, ui.dragFrom)
      else: selectOnFocus(text)
      result.incl eeFocused
    elif clicks == 2 and chips != nil:
      (ui.selAnchor, ui.caret) = (afterScope(text, chips), text.len)
    elif clicks == 2:
      (ui.selAnchor, ui.caret) = wordAround(text.classes, hitIndex(text, ui.mouse.x, false))
    elif clicks >= 3:
      ui.selAnchor = 0
      ui.caret = text.len
    else:
      if not w.shiftDown: ui.selAnchor = ui.dragFrom
      ui.caret = ui.dragFrom
  let focused = ui.focusId == id
  if focused and ui.activeId == id and ui.down() and ui.clickCount == 2 and chips == nil:
    (ui.selAnchor, ui.caret) = wordDrag(text.classes,
      hitIndex(text, ui.dragX, false), hitIndex(text, ui.mouse.x, false))
  elif focused and ui.activeId == id and ui.down() and ui.clickCount == 1 and
       abs(ui.mouse.x - ui.dragX) > 3:
    # Dragging selects from the press, even the one that focused the field.
    ui.selAnchor = ui.dragFrom
    ui.caret = hitIndex(text, ui.mouse.x)
  if focused:
    ui.caret = clamp(ui.caret, 0, text.len)
    ui.selAnchor = clamp(ui.selAnchor, 0, text.len)
    if chips != nil:
      # Never in a chip's unseen comma: past it.
      let ps = pieces
      ui.caret = ps.pastChipTag(ui.caret, true)
      ui.selAnchor = ps.pastChipTag(ui.selAnchor, true)
    let ctrl = w.buttonDown[KeyLeftControl] or w.buttonDown[KeyRightControl]
    let shift = w.shiftDown
    # The selection is read where it's used, never once per frame: keys
    # pressed faster than frames (a slow frame) arrive together, and Ctrl+A
    # then Backspace would otherwise delete the selection from before Ctrl+A.
    template selection(): (int, int) =
      (min(ui.selAnchor, ui.caret), max(ui.selAnchor, ui.caret))
    proc deleteSelection(text: var string) =
      let (s0, s1) = selection()
      text.delete(s0 ..< s1)
      ui.caret = s0
      ui.selAnchor = s0
    if ctrl and w.buttonPressed[KeyA]:
      ui.selAnchor = 0
      ui.caret = text.len
    if ctrl and (w.buttonPressed[KeyC] or w.buttonPressed[KeyX]) and ui.caret != ui.selAnchor:
      let (s0, s1) = selection()
      setClipboardString(text[s0 ..< s1])
      if w.buttonPressed[KeyX]:
        deleteSelection(text)
        result.incl eeChanged
    var ins = ""
    for ch in ui.typed:  # drop control characters such as Tab
      if ch.ord >= 0x20 and ch.ord != 0x7f: ins.add ch
    if ctrl and w.buttonPressed[KeyV]:
      ins.add getClipboardString().multiReplace(("\r", ""), ("\n", " "))
    if ins.len > 0:
      if ui.caret != ui.selAnchor: deleteSelection(text)
      text.insert(ins, ui.caret)
      ui.caret += ins.len
      ui.selAnchor = ui.caret
      result.incl eeChanged
    # Right after a chip, Backspace selects it (again: deletes it); at the
    # end of its tag, Delete would take its unseen comma.
    var chipBefore, chipEnd = false
    if chips != nil and ui.caret == ui.selAnchor and not ctrl:
      for p in pieces:
        if p.chip and p.t < p.b:
          if p.b == ui.caret and w.buttonPressed[KeyBackspace]:
            (ui.selAnchor, ui.caret) = (p.a, p.b)
            chipBefore = true
          if p.t == ui.caret: chipEnd = true
    if chipBefore: discard
    elif (w.buttonPressed[KeyBackspace] or w.buttonPressed[KeyDelete]) and
       ui.caret != ui.selAnchor:
      deleteSelection(text)
      result.incl eeChanged
    elif w.buttonPressed[KeyBackspace] and ui.caret > 0:
      let a = if ctrl: 0 else: prevRune(text, ui.caret)
      text.delete(a ..< ui.caret)
      ui.caret = a
      ui.selAnchor = a
      result.incl eeChanged
    elif w.buttonPressed[KeyDelete] and ui.caret < text.len and not chipEnd:
      text.delete(ui.caret ..< nextRune(text, ui.caret))
      result.incl eeChanged
    # Arrows, Home and End move the caret, Ctrl+arrows by words; with Shift
    # they extend the selection, without it a selection collapses to the
    # side moved toward.
    var move = -1
    let (lo, hi) = (min(ui.selAnchor, ui.caret), max(ui.selAnchor, ui.caret))
    if w.buttonPressed[KeyLeft]:
      move = if ctrl: wordLeft(text.classes, ui.caret)
             elif shift or lo == hi: prevRune(text, ui.caret) else: lo
    if w.buttonPressed[KeyRight]:
      move = if ctrl: wordRight(text.classes, ui.caret)
             elif shift or lo == hi: nextRune(text, ui.caret) else: hi
    if chips != nil and move >= 0:
      # Over a chip's unseen comma and spaces in one step.
      move = pieces.pastChipTag(move, w.buttonPressed[KeyRight])
    if w.buttonPressed[KeyHome]: move = 0
    if w.buttonPressed[KeyEnd]: move = text.len
    if move >= 0:
      ui.caret = move
      if not shift: ui.selAnchor = move
    let enter = w.buttonPressed[KeyEnter] or w.buttonPressed[NumpadEnter]
    if enter and shift and shiftEnter.len > 0:
      if ui.caret != ui.selAnchor: deleteSelection(text)
      text.insert(shiftEnter, ui.caret)
      ui.caret += shiftEnter.len
      ui.selAnchor = ui.caret
      result.incl eeChanged
    elif enter or w.buttonPressed[KeyTab] or w.buttonPressed[KeyEscape]:
      ui.focusId = ""
      result.incl eeCommitted
  if framed:
    ui.rect(r, colBackground)
    ui.border(r, if focused: colAccent elif hov: colTextDim else: colBorder)
  let inner = rect(r.x + pad, r.y, r.w - pad - 7, r.h)
  ui.sk.pushClipRect(inner)
  if chips != nil and text.len > 0:
    let ps = pieces
    var cx = 0'f32
    if focused:
      cx = ui.pieceX(text, ps, ui.caret)
      if cx - ui.fieldScroll > inner.w - 2: ui.fieldScroll = cx - inner.w + 2
      if cx - ui.fieldScroll < 0: ui.fieldScroll = cx
    let ox = inner.x - (if focused: ui.fieldScroll else: 0)
    let (lo, hi) = if focused: (min(ui.selAnchor, ui.caret), max(ui.selAnchor, ui.caret))
                   else: (0, 0)
    proc isOpen(p: FieldPiece): bool =
      ## The caret's in its tag (or the selection starts in it): edited as text.
      focused and ((ui.caret >= p.a and ui.caret <= p.t) or
                   (ui.selAnchor > p.a and ui.selAnchor < p.t))
    proc box(p: FieldPiece): Rect = rect(ox + p.x, r.y + 3, p.w - TagChipGap, r.h - 6)
    # Open chips are outlined under the selection; the others are filled
    # over it, a selected one in the selection's color.
    for p in ps:
      if p.chip and p.isOpen:
        let b = p.box
        ui.roundRect(b, colAccent, 4)
        ui.roundRect(rect(b.x + 1, b.y + 1, b.w - 2, b.h - 2), colBackground, 3)
    if lo < hi:
      let (x0, x1) = (ui.pieceX(text, ps, lo), ui.pieceX(text, ps, hi))
      ui.rect(rect(ox + x0, r.y + 4, x1 - x0, r.h - 8), colAccentDim)
    for p in ps:
      if not p.chip:
        ui.textIn(text[p.a ..< p.b], rect(ox + p.x, r.y, 4000, r.h), colText)
        continue
      let tag = text[p.a ..< p.t]
      let tx = ox + p.x + TagChipPad
      if p.isOpen:
        ui.textIn(tag, rect(tx, r.y, 4000, r.h), colText)
        continue
      let b = p.box
      let picked = lo < hi and lo <= p.a and hi >= p.t
      let lit = hov and ui.hover(b)
      ui.roundRect(b, if picked: colSearchSel
                      elif p.kind == ckScope: (if lit: colScopeChipHover else: colScopeChip)
                      elif lit: colTagChipHover else: colTagChip, 4)
      # The key dimmer than its value.
      let colon = tag.find(':')
      if colon < 0: ui.textIn(tag, rect(tx, r.y, 4000, r.h), colText)
      else:
        let key = tag[0 .. colon]
        ui.textIn(key, rect(tx, r.y, 4000, r.h), if picked: colText else: colTextDim)
        ui.textIn(tag[colon + 1 .. ^1], rect(tx + ui.textSize(key).x, r.y, 4000, r.h), colText)
    if focused: ui.rect(rect(ox + cx, r.y + 5, 1, r.h - 10), colAccent)
  elif focused:
    let cx = ui.textSize(text[0 ..< ui.caret]).x
    if cx - ui.fieldScroll > inner.w - 2: ui.fieldScroll = cx - inner.w + 2
    if cx - ui.fieldScroll < 0: ui.fieldScroll = cx
    if ui.selAnchor != ui.caret:
      let ax = ui.textSize(text[0 ..< ui.selAnchor]).x
      ui.rect(rect(inner.x + min(ax, cx) - ui.fieldScroll, r.y + 4, abs(ax - cx), r.h - 8),
        colAccentDim)
    ui.textIn(text, rect(inner.x - ui.fieldScroll, r.y, inner.w + ui.fieldScroll + 4000, r.h), colText)
    ui.rect(rect(inner.x + cx - ui.fieldScroll, r.y + 5, 1, r.h - 10), colAccent)
  elif text.len > 0:
    ui.textIn(text, rect(inner.x, r.y, inner.w + 4000, r.h), colText)
  else:
    ui.textIn(placeholder, rect(inner.x, r.y, inner.w + 4000, r.h), colTextDisabled)
  ui.sk.popClipRect()

proc textArea*(ui: Ui, id: string, r: Rect, text: var string,
               placeholder = ""): set[EditEvent] =
  ## Multiline text input, one item per line: Enter starts a new line; Tab,
  ## Escape or a click elsewhere ends editing (eeCommitted). Selects and
  ## edits as textField does, Up/Down move between lines, Home/End go to
  ## the line's ends (with Ctrl, the text's). The wheel scrolls lines that
  ## don't fit.
  const lineH = 20'f32
  let w = ui.window
  let hov = ui.hover(r)
  let pad = 7'f32
  let inner = rect(r.x + pad, r.y + 4, r.w - pad * 2, r.h - 8)
  proc lineStart(text: string, i: int): int =
    result = min(i, text.len)
    while result > 0 and text[result - 1] != '\n': dec result
  proc lineEnd(text: string, i: int): int =
    result = i
    while result < text.len and text[result] != '\n': inc result
  proc lineOf(text: string, i: int): int = text[0 ..< min(i, text.len)].count('\n')
  proc lineAt(text: string, n: int): int =
    ## Where line n starts (the last line's start past the end).
    var k = 0
    while k < n:
      let e = lineEnd(text, result)
      if e >= text.len: break
      result = e + 1
      inc k
  proc colIndex(text: string, a: int, x: float32, nearest = true): int =
    ## The character boundary in the line starting at a nearest to the
    ## offset x from its left (or with nearest off, where the character
    ## under x starts).
    let e = lineEnd(text, a)
    result = a
    while result < e:
      let j = nextRune(text, result)
      let edge = if nearest: (ui.textSize(text[a ..< result]).x + ui.textSize(text[a ..< j]).x) / 2
                 else: ui.textSize(text[a ..< j]).x
      if x < edge: break
      result = j
  proc hitIndex(text: string, p: Vec2, nearest = true): int =
    let n = max(0, int(floor((p.y - inner.y + ui.fieldScroll) / lineH)))
    colIndex(text, lineAt(text, n), p.x - inner.x, nearest)
  proc caretX(text: string, i: int): float32 = ui.textSize(text[lineStart(text, i) ..< i]).x
  let maxScroll = max(0'f32, (text.count('\n') + 1).float32 * lineH - inner.h)
  discard ui.tabStop(id, r, edit = true)
  if ui.focusId == id and ui.focusFresh:
    ui.focusFresh = false
    ui.fieldScroll = 0
    ui.selAnchor = 0
    ui.caret = text.len
    result.incl eeFocused
  if ui.focusId == id and w.buttonPressed[MouseLeft] and not hov:
    ui.focusId = ""
    result.incl eeCommitted
  if hov and ui.pressed():
    ui.consumeClick()
    ui.navId = id
    ui.activeId = id
    if ui.focusId != id:
      ui.focusId = id
      ui.fieldScroll = 0
      result.incl eeFocused
    ui.dragFrom = hitIndex(text, ui.mouse)
    ui.dragX = ui.mouse.x
    let clicks = ui.countClick(id)
    if clicks == 2:
      ui.dragFrom = hitIndex(text, ui.mouse, false)  # the word drags start from
      (ui.selAnchor, ui.caret) = wordAround(text.classes, ui.dragFrom)
    elif clicks >= 3:
      ui.selAnchor = 0
      ui.caret = text.len
    else:
      if not w.shiftDown or eeFocused in result: ui.selAnchor = ui.dragFrom
      ui.caret = ui.dragFrom
  let focused = ui.focusId == id
  if focused and ui.activeId == id and ui.down() and ui.clickCount == 2:
    (ui.selAnchor, ui.caret) = wordDrag(text.classes,
      ui.dragFrom, hitIndex(text, ui.mouse, false))
  elif focused and ui.activeId == id and ui.down() and ui.clickCount == 1:
    ui.caret = hitIndex(text, ui.mouse)
  if hov and ui.focusId == id and maxScroll > 0 and ui.scroll() != 0:
    ui.fieldScroll = clamp(ui.fieldScroll + ui.wheelNotches * lineH, 0, maxScroll)
    ui.scrollConsumed = true
  var moved = false
  if focused:
    ui.caret = clamp(ui.caret, 0, text.len)
    ui.selAnchor = clamp(ui.selAnchor, 0, text.len)
    let ctrl = w.buttonDown[KeyLeftControl] or w.buttonDown[KeyRightControl]
    let shift = w.shiftDown
    # The selection is read where it's used, never once per frame: keys
    # pressed faster than frames (a slow frame) arrive together, and Ctrl+A
    # then Backspace would otherwise delete the selection from before Ctrl+A.
    template selection(): (int, int) =
      (min(ui.selAnchor, ui.caret), max(ui.selAnchor, ui.caret))
    proc deleteSelection(text: var string) =
      let (s0, s1) = selection()
      text.delete(s0 ..< s1)
      ui.caret = s0
      ui.selAnchor = s0
    if ctrl and w.buttonPressed[KeyA]:
      ui.selAnchor = 0
      ui.caret = text.len
    if ctrl and (w.buttonPressed[KeyC] or w.buttonPressed[KeyX]) and ui.caret != ui.selAnchor:
      let (s0, s1) = selection()
      setClipboardString(text[s0 ..< s1])
      if w.buttonPressed[KeyX]:
        deleteSelection(text)
        result.incl eeChanged
    var ins = ""
    for ch in ui.typed:  # drop control characters such as Tab
      if ch.ord >= 0x20 and ch.ord != 0x7f: ins.add ch
    if w.buttonPressed[KeyEnter] or w.buttonPressed[NumpadEnter]: ins.add '\n'
    if ctrl and w.buttonPressed[KeyV]:
      ins.add getClipboardString().multiReplace(("\r", ""), ("\t", " "))
    if ins.len > 0:
      if ui.caret != ui.selAnchor: deleteSelection(text)
      text.insert(ins, ui.caret)
      ui.caret += ins.len
      ui.selAnchor = ui.caret
      result.incl eeChanged
      moved = true
    if (w.buttonPressed[KeyBackspace] or w.buttonPressed[KeyDelete]) and
       ui.caret != ui.selAnchor:
      deleteSelection(text)
      result.incl eeChanged
      moved = true
    elif w.buttonPressed[KeyBackspace] and ui.caret > 0:
      let a = if ctrl: wordLeft(text.classes, ui.caret) else: prevRune(text, ui.caret)
      text.delete(a ..< ui.caret)
      ui.caret = a
      ui.selAnchor = a
      result.incl eeChanged
      moved = true
    elif w.buttonPressed[KeyDelete] and ui.caret < text.len:
      text.delete(ui.caret ..< nextRune(text, ui.caret))
      result.incl eeChanged
      moved = true
    var move = -1
    let (lo, hi) = (min(ui.selAnchor, ui.caret), max(ui.selAnchor, ui.caret))
    if w.buttonPressed[KeyLeft]:
      move = if ctrl: wordLeft(text.classes, ui.caret)
             elif shift or lo == hi: prevRune(text, ui.caret) else: lo
    if w.buttonPressed[KeyRight]:
      move = if ctrl: wordRight(text.classes, ui.caret)
             elif shift or lo == hi: nextRune(text, ui.caret) else: hi
    if w.buttonPressed[KeyUp] or w.buttonPressed[KeyDown]:
      let n = lineOf(text, ui.caret) + (if w.buttonPressed[KeyUp]: -1 else: 1)
      move = if n < 0: 0
             elif n > text.count('\n'): text.len
             else: colIndex(text, lineAt(text, n), caretX(text, ui.caret))
    if w.buttonPressed[KeyHome]: move = if ctrl: 0 else: lineStart(text, ui.caret)
    if w.buttonPressed[KeyEnd]: move = if ctrl: text.len else: lineEnd(text, ui.caret)
    if move >= 0:
      ui.caret = move
      if not shift: ui.selAnchor = move
      moved = true
    if w.buttonPressed[KeyTab] or w.buttonPressed[KeyEscape]:
      ui.focusId = ""
      result.incl eeCommitted
  ui.rect(r, colBackground)
  ui.border(r, if focused: colAccent elif hov: colTextDim else: colBorder)
  ui.sk.pushClipRect(inner)
  if focused:
    # Keep the caret's line in view after it moved.
    let cy = lineOf(text, ui.caret).float32 * lineH
    if moved or ui.activeId == id:
      if cy + lineH - ui.fieldScroll > inner.h: ui.fieldScroll = cy + lineH - inner.h
      if cy < ui.fieldScroll: ui.fieldScroll = cy
    ui.fieldScroll = clamp(ui.fieldScroll, 0, max(0'f32, (text.count('\n') + 1).float32 * lineH - inner.h))
  let scroll = if focused: ui.fieldScroll else: 0
  if text.len == 0 and not focused:
    ui.textIn(placeholder, rect(inner.x, inner.y, inner.w + 4000, lineH), colTextDisabled)
  var a = 0
  var n = 0
  let (s0, s1) = (min(ui.selAnchor, ui.caret), max(ui.selAnchor, ui.caret))
  while a <= text.len:
    let e = lineEnd(text, a)
    let y = inner.y + n.float32 * lineH - scroll
    if y + lineH >= inner.y and y < inner.y + inner.h:
      if focused and s1 > s0 and s0 <= e and s1 >= a:
        let x0 = ui.textSize(text[a ..< max(a, s0)]).x
        # A selection running past the line's end shows a sliver for the newline.
        let x1 = ui.textSize(text[a ..< min(e, s1)]).x + (if s1 > e: 6'f32 else: 0)
        ui.rect(rect(inner.x + x0, y + 1, x1 - x0, lineH - 2), colAccentDim)
      ui.textIn(text[a ..< e], rect(inner.x, y, inner.w + 4000, lineH), colText)
      if focused and ui.caret >= a and ui.caret <= e:
        ui.rect(rect(inner.x + caretX(text, ui.caret), y + 3, 1, lineH - 6), colAccent)
    a = e + 1
    inc n
  ui.sk.popClipRect()

proc evalMath*(s: string): float =
  ## Basic arithmetic typed into a number field: + - * / and parentheses,
  ## as in 24*3+12/2. Raises ValueError on anything else.
  var i = 0
  proc skip() =
    while i < s.len and s[i] in Whitespace: inc i
  proc expr(): float
  proc atom(): float =
    skip()
    if i < s.len and s[i] in {'+', '-'}:
      let neg = s[i] == '-'
      inc i
      let v = atom()
      return if neg: -v else: v
    if i < s.len and s[i] == '(':
      inc i
      result = expr()
      skip()
      if i >= s.len or s[i] != ')': raise newException(ValueError, "missing )")
      inc i
      return
    let start = i
    while i < s.len and s[i] in Digits + {'.'}: inc i
    if i == start: raise newException(ValueError, "number expected")
    result = parseFloat(s[start ..< i])
  proc term(): float =
    result = atom()
    skip()
    while i < s.len and s[i] in {'*', '/'}:
      let op = s[i]
      inc i
      let v = atom()
      result = if op == '*': result * v else: result / v
      skip()
  proc expr(): float =
    result = term()
    skip()
    while i < s.len and s[i] in {'+', '-'}:
      let op = s[i]
      inc i
      let v = term()
      result = if op == '+': result + v else: result - v
      skip()
  result = expr()
  if i < s.len: raise newException(ValueError, "unexpected " & s[i])
  if result.classify in {fcNan, fcInf, fcNegInf}:
    raise newException(ValueError, "not a number")

proc numberField*(ui: Ui, id: string, r: Rect, value: var float,
                  step, lo, hi: float, decimals = 0): bool =
  ## [-] value [+]: type a number (or basic math, worked out on Enter or
  ## unfocus), click the buttons or scroll over it.
  ## Returns true when value changed.
  let fid = id & "#field"
  proc fmt(v: float): string =
    if decimals == 0: $int(round(v)) else: formatFloat(v, ffDecimal, decimals)
  let minus = rect(r.x, r.y, 24, r.h)
  let plus = rect(r.x + r.w - 24, r.y, 24, r.h)
  let fr = rect(r.x + 26, r.y, r.w - 52, r.h)
  if ui.focusId == fid and ui.focusFresh: ui.editText = fmt(value)
  var buf = if ui.focusId == fid: ui.editText else: fmt(value)
  let ev = ui.textField(fid, fr, buf)
  if eeFocused in ev:
    buf = fmt(value)
    ui.selAnchor = 0
    ui.caret = buf.len
  # Up/Down step the value while typing in it, keeping the field focused.
  var keyDelta = 0.0
  if ui.focusId == fid:
    if ui.window.buttonPressed[KeyUp]: keyDelta = step
    if ui.window.buttonPressed[KeyDown]: keyDelta = -step
    if keyDelta != 0:
      try:
        let v = clamp(evalMath(buf), lo, hi)
        if v != value:
          value = v
          result = true
      except ValueError: discard
  if ui.focusId == fid: ui.editText = buf
  if eeCommitted in ev:
    try:
      let v = clamp(evalMath(buf), lo, hi)
      if v != value:
        value = v
        result = true
    except ValueError: discard
  var delta = 0.0
  if ui.hover(fr) and ui.scroll() != 0 and ui.focusId != fid:
    delta = if ui.scroll() < 0: step else: -step
    ui.scrollConsumed = true
  for (b, dir, sid) in [(minus, -1.0, "-"), (plus, 1.0, "+")]:
    let hov = ui.hover(b)
    if hov and ui.pressed():
      ui.pressId = id & sid
      ui.consumeClick()
    ui.rect(b, if hov and ui.down() and ui.pressId == id & sid: colPressed
               elif hov: colHover else: colPanelRaised)
    ui.border(b, colBorder)
    ui.textIn(sid, b, colText, h = CenterAlign)
    if hov and ui.window.buttonReleased[MouseLeft] and ui.pressId == id & sid:
      delta = dir * step
  if delta != 0 or keyDelta != 0:
    # Snap to the step grid so typed odd values rejoin it.
    let v = clamp(round((value + delta + keyDelta) / step) * step, lo, hi)
    if v != value:
      value = v
      result = true
    if keyDelta != 0:
      ui.editText = fmt(value)
      ui.selAnchor = 0
      ui.caret = ui.editText.len
    elif ui.focusId == fid: ui.focusId = ""

proc fmtTime*(t: float, millis = false, dur = -1.0): string =
  ## HH:MM:SS, or HH:MM:SS.mmm with millis. MM:SS instead when the media's
  ## duration dur is known and under an hour.
  let ms = max(0, int(t * 1000))
  let s = ms div 1000
  result =
    if dur > 0 and dur < 3600 and s < 3600: &"{s div 60:02}:{s mod 60:02}"
    else: &"{s div 3600:02}:{(s mod 3600) div 60:02}:{s mod 60:02}"
  if millis: result.add &".{ms mod 1000:03}"

proc parseTime*(s: string): float =
  ## The other way from fmtTime: "SS", "MM:SS" or "HH:MM:SS", each with an
  ## optional fraction on the seconds. Raises ValueError on anything else.
  let parts = s.strip.split(':')
  if parts.len > 3: raise newException(ValueError, "too many fields: " & s)
  for i, f in parts:
    let v = f.strip.parseFloat
    if not (v >= 0 and v < Inf) or (i < parts.high and v != floor(v)):
      raise newException(ValueError, "bad field: " & f)
    result = result * 60 + v

proc timeField*(ui: Ui, id: string, r: Rect, text: var string, value: var float,
                step: float, lo = 0.0, hi = Inf, dur = -1.0): bool =
  ## A timestamp typed as parseTime reads it, taken on Enter or unfocus;
  ## scrolling over it, or Up/Down while typing in it, steps it by step (a
  ## frame), like numberField. text is shown as fmtTime(millis) with dur.
  ## Returns true when value changed.
  let ev = ui.textField(id, r, text)
  var delta = 0.0
  if ui.focusId == id:
    if ui.window.buttonPressed[KeyUp]: delta = step
    if ui.window.buttonPressed[KeyDown]: delta = -step
  elif ui.hover(r) and ui.scroll() != 0:
    delta = if ui.scroll() < 0: step else: -step
    ui.scrollConsumed = true
  if eeCommitted notin ev and delta == 0: return
  # Left as shown: no change (it's to the millisecond, value may be finer).
  if delta == 0 and text == fmtTime(value, true, dur): return
  # Steps go from what was typed, when it reads as a time.
  var v = value
  try: v = parseTime(text)
  except ValueError: discard
  v = clamp(v + delta, lo, hi)
  if v != value:
    value = v
    result = true
  text = fmtTime(value, true, dur)
  if delta != 0 and ui.focusId == id:
    ui.selAnchor = 0
    ui.caret = text.len
