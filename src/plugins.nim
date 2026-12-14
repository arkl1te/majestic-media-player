## Plugins: features of their own that come with the player, each turned on
## or off in View > Plugins... (kept in the config, by id). One turned off
## adds nothing: no menu items, nothing running, nothing fetched.
##
## What a plugin does lives with the player (majestic's PluginHooks: its Run
## submenu, its items on the video's and the playlist's right-click menus,
## its say over Next and a playlist's end, a call every iteration); here is
## the list of them and the window turning them on and off.

import std/tables
import silky, vmath, bumpy
import ui, theme, config, assoc

type
  PluginInfo* = object
    id*: string           ## kept in the config
    name*: string         ## as the menus and the Plugins window show it
    description*: string
    adds*: string         ## where it shows itself
    onByDefault*: bool
    types*: PluginTypes   ## the file types it adds to Options > Formats (assoc)

  PluginsDialog* = ref object
    changed*: int         ## with paToggle: the plugin turned on or off (index into Plugins)

  PluginsAction* = enum
    paNone, paToggle, paClose

const
  AssocGameAudioExtensions = [
    ## The common game audio types: Options > Formats offers them without
    ## Show all types on Windows (the desktop's MIME database has none of them).
    "adx", "hca", "brstm", "bcstm", "bfstm", "bwav", "dsp", "at3", "at9", "fsb", "wem",
    "xwb", "awb", "acb", "xma", "msf", "vag", "ads", "nus3audio", "lopus", "txtp"]

static:
  for e in AssocGameAudioExtensions: doAssert e in GameAudioExtensions, e

const
  Plugins* = [
    PluginInfo(id: "modarchive", name: "ModArchive Music",
      description: "Plays music modules from modarchive.org at random, one after another, " &
        "in the Default playlist.",
      adds: "Run > ModArchive Music; a ModArchive plugin submenu on the video's, the playlist's and the Library's menus",
      onByDefault: true),
    PluginInfo(id: "gameaudio", name: "Game Audio",
      description: "Plays game music through vgmstream (ADX, HCA, BRSTM, FSB, Wwise, XMA " &
        "and hundreds more), looped as games play it.",
      adds: "Options > Game Audio; game audio files to Open File, folders, the Library and " &
        "Options > Formats; a playlist entry per song in a bank",
      onByDefault: true,
      types: PluginTypes(all: @GameAudioExtensions, usual: @AssocGameAudioExtensions))]
  CardH = 128'f32  ## a plugin's card and the gap under it
  PluginsSize* = ivec2(560, int32(40 + Plugins.len.float32 * CardH + 72))

proc pluginOn*(c: Config, id: string): bool =
  if id in c.plugins: return c.plugins[id]
  for p in Plugins:
    if p.id == id: return p.onByDefault

proc setPluginOn*(c: var Config, id: string, on: bool) =
  c.plugins[id] = on

proc followPlugins*(c: Config) =
  ## Hands each plugin's file types to Options > Formats (assoc), with
  ## whether it's on: as the player starts and as one is turned on or off.
  var types: seq[tuple[name: string, types: PluginTypes, on: bool]]
  for p in Plugins: types.add (p.name, p.types, c.pluginOn(p.id))
  setPluginTypes(types)

proc draw*(d: PluginsDialog, ui: Ui, r: Rect, cfg: Config): PluginsAction =
  let w = ui.window
  ui.groupHeader(vec2(r.x + 16, r.y + 12), r.w - 32, "Plugins")
  var y = r.y + 40
  for i, p in Plugins:
    let card = rect(r.x + 16, y, r.w - 32, CardH - 10)
    y += CardH
    ui.rect(card, colPanelRaised)
    ui.border(card, colBorder)
    var on = cfg.pluginOn(p.id)
    if ui.checkbox("pg-" & p.id, vec2(card.x + 12, card.y + 10), p.name, on):
      d.changed = i
      result = paToggle
    let tw = card.w - 24 - 24
    var ly = card.y + 36
    for line in ui.wrapText(p.description, tw, 2):
      ui.textIn(line, rect(card.x + 36, ly, tw, 18), colText, FontSmall)
      ly += 18
    for line in ui.wrapText("Adds: " & p.adds, tw, 2):
      ui.textIn(line, rect(card.x + 36, ly, tw, 18), colTextDim, FontSmall)
      ly += 18
  ui.textIn("A plugin turned off adds nothing to the player.",
    rect(r.x + 16, r.y + r.h - 44, r.w - 160, 30), colTextDim, FontSmall)
  ui.rect(rect(r.x + 1, r.y + r.h - 50, r.w - 2, 1), colBorder)
  if ui.textButton("pg-close", rect(r.x + r.w - 112, r.y + r.h - 40, 92, 30), "Close", primary = true):
    result = paClose
  if ui.focusId.len == 0 and w.buttonPressed[KeyEscape]: result = paClose
