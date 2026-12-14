## Game Audio (id gameaudio): game sound formats through vgmstream (vgm),
## given to the player as a decoder (hostapi's Decoder). Everything the
## player does with them goes through decoders and decodestream: as the
## plugin is turned on or off the player turns its decoder on or off and the
## Library walks its folders again for the types gained or lost. The file
## playing plays on as it opened; the next one opens as the plugin now says.
##
## Its settings (how songs that loop play) are its own, on its page of
## Options (Playback > Game Audio), applied from the next file opened.

import std/[json, os, strutils]
import ../../hostapi
import vgm

let settings = [
  # key, older versions' key of the config, default
  ("loopCount", "gameLoopCount", %2.0),      ## times a song's loop plays, then
  ("fadeSeconds", "gameFadeSeconds", %10.0), ## this long a fade out,
  ("fadeDelay", "gameFadeDelay", %0.0),      ## this long after the last loop;
  ("ignoreLoops", "gameIgnoreLoops", %false)] ## played straight through instead

proc migrateSettings(h: Host) =
  ## Older versions kept them as keys of the config itself: read once.
  if h.setting("loopCount") != nil: return
  for (key, old, default) in settings:
    let v = h.legacySetting(old)
    let fits = v != nil and (v.kind == default.kind or
      v.kind in {JInt, JFloat} and default.kind == JFloat)
    h.setSetting(key, if fits: v else: default)

proc apply(h: Host) =
  ## How songs that loop play, from the next one opened.
  setLoops(GameLoops(count: h.floatSetting("loopCount", 2), fade: h.floatSetting("fadeSeconds", 10),
    delay: h.floatSetting("fadeDelay", 0), ignore: h.boolSetting("ignoreLoops", false)))

proc items(): seq[OptionItem] =
  ## Options > Game Audio.
  result = @[group("Game audio"),
    hint("ADX, HCA, BRSTM, BFSTM, FSB, Wwise, ATRAC3/9, XMA and hundreds more formats play"),
    hint("through vgmstream. A file holding several songs gets a playlist entry for each.")]
  if not Linked:
    result.add hint("This build has no vgmstream: they play only where FFmpeg reads them.")
  result.add @[group("Songs that loop"),
    radioOption("ignoreLoops", "Play the loop over, then fade out", %false, %false),
    numberOption("loopCount", "Times the loop plays", 2, 1, 1, 100, 1),
    numberOption("fadeSeconds", "Fade out (seconds)", 10, 1, 0, 600, 1),
    numberOption("fadeDelay", "Fade delay (seconds)", 0, 1, 0, 600, 1),
    hint("Fade delay: how long the song plays on after its last loop before the fade starts."),
    radioOption("ignoreLoops", "Ignore loop points: play the file through once", %true, %false),
    hint("Changes apply from the next file opened, its length included.")]

proc scriptStep(h: Host, cmd: string, args: seq[string]): bool =
  case cmd
  of "vgmdump":  # the file playing as a game audio stream (vgmstream) or not
    let p = h.player()
    stderr.writeLine "vgm path=", p.path.extractFilename, " source=", p.source, " duration=",
      p.duration.formatFloat(ffDecimal, 3), " t=", p.timePos.formatFloat(ffDecimal, 2),
      " channels=", p.channels, " rate=", p.rate, " title=", p.title, " entry=", p.entryTitle
    true
  else: false

proc newGameAudioPlugin*(host: Host): Plugin =
  migrateSettings(host)
  apply(host)
  Plugin(id: "gameaudio", decoder: gameDecoder(),
    options: PluginOptions(title: "Game Audio", under: "Playback", after: "Audio Files", items: items),
    settingsChanged: proc () = apply(host),
    scriptStep: proc (cmd: string, args: seq[string]): bool = scriptStep(host, cmd, args))
