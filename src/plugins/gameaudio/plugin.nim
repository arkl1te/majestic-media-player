## Game Audio (id gameaudio): game sound formats through vgmstream (vgm),
## given to the player as a decoder (hostapi's Decoder). Everything the
## player does with them goes through decoders and decodestream: as the
## plugin is turned on or off the player turns its decoder on or off and the
## Library walks its folders again for the types gained or lost. The file
## playing plays on as it opened; the next one opens as the plugin now says.

import ../../hostapi
import vgm
export GameLoops, setLoops  # Options > Game Audio's settings, the player's own for now

proc newGameAudioPlugin*(host: Host): Plugin =
  Plugin(id: "gameaudio", decoder: gameDecoder())
