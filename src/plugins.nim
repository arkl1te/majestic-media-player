## Plugins: libraries of their own (pluginload), each found by its manifest
## where the player looks (findPlugins, as the player starts) and turned on
## or off in View > Plugins... (kept in the config, by id). One turned off
## adds nothing: no menu items, nothing running, nothing fetched.
##
## Here is the list of them and the window turning them on and off.

import std/tables
import silky, vmath, bumpy
import ui, theme, config, assoc
from decoders import nil
from pluginload import discoverPlugins

type
  PluginInfo* = object
    id*: string           ## kept in the config
    name*: string         ## as the menus and the Plugins window show it
    description*: string
    adds*: string         ## where it shows itself
    onByDefault*: bool
    version*: string      ## its own
    library*: string      ## the path of its library

  PluginsDialog* = ref object
    changed*: int         ## with paToggle: the plugin turned on or off (index into Plugins)

  PluginsAction* = enum
    paNone, paToggle, paClose

const CardH = 128'f32  ## a plugin's card and the gap under it

var Plugins*: seq[PluginInfo]  ## those found (findPlugins), as listed

proc findPlugins*() =
  ## The plugins there are: a manifest and a library each, where the player
  ## looks (pluginload.pluginDirs), listed in their manifests' order.
  Plugins.setLen 0
  for m in discoverPlugins():
    Plugins.add PluginInfo(id: m.id, name: m.name, description: m.description, adds: m.adds,
      onByDefault: m.onByDefault, version: m.version, library: m.library)

proc pluginsSize*(): IVec2 =
  ## The Plugins window's size: a card per plugin.
  ivec2(560, int32(40 + max(1, Plugins.len).float32 * CardH + 72))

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
