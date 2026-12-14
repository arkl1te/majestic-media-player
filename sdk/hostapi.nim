## (sdk/) The player as a plugin sees it: what a plugin may ask of the player (Host)
## and what it gives the player in return (Plugin). A plugin imports this and
## none of the player's own modules (PLUGINS-PLAN.md, Phase 1); majestic fills
## a Host in for each plugin, bound to its id.
##
## Shaped as the C interface of a later version will be: verbs, and copies of
## the player's state, never its own objects. Every proc is called on the main
## thread, and the player calls a plugin's procs on the main thread too.
##
## A plugin isn't called every iteration: it's called back by its timers and
## as things happen (its menus' items, links, Next, playback changing...).
## Plugin.tick is there for what nothing else covers, and no plugin of the
## player's own uses it.

import std/[json, tables]

type
  PluginMenuKind* = enum
    pmItem, pmCheck, pmSeparator, pmSub

  PluginMenu* = ref object
    ## A menu, or an item of one, as a plugin describes it; the player turns
    ## it into its own.
    kind*: PluginMenuKind
    label*: string
    enabled*, checked*: bool
    action*: proc ()
    children*: seq[PluginMenu]

  PlayerState* = object
    ## The file open, as it plays.
    loaded*: bool         ## a file is open
    playing*: bool        ## and plays (not paused, not stopped)
    stopped*: bool
    fileLoops*: bool      ## Repeat File is on
    path*: string         ## the file open; "" for none
    entry*: string        ## its playlist entry (a bank's song: "<file>#<n>")
    entryTitle*: string   ## the entry as the playlist names it (a song's own name)
    source*: string       ## what mpv opened instead of path: a decoder's stream...; "" for path
    timePos*, duration*, speed*: float
    channels*, rate*: int ## the decoded sound's; 0 for none
    title*: string        ## the window's title

  PlayingPlace* = object
    ## Where the entry playing is.
    tab*: int             ## the playlist it plays from; -1 for none
    defaultTab*: int      ## the Default playlist's index among the playlists
    inDefault*: bool      ## tab is the Default playlist
    index*, count*: int   ## its entry there, of how many
    queued*: int          ## entries waiting in the playback queue

  NextReason* = enum
    nrNext,               ## Next pressed
    nrEnded,              ## the playing playlist over
    nrDeleted             ## the file playing deleted (path)

  TagFile* = object
    ## A file's tags as the player keeps them beside it (.m2c, Host.readTags).
    exists*: bool                     ## there's one
    tags*: Table[string, seq[string]] ## field -> its values (none empty)
    cleared*: seq[string]             ## fields hidden (the file's own value left unshown)

  ReplayGainJob* = ref object
    ## An analysis asked for (Host.analyzeReplayGain).
    started*: bool        ## under way (the user's own analysis goes first)
    done*: bool           ## over: done, failed or cancelled

  DecodedInfo* = object
    ## What a decoder says of a song (Decoder.probe).
    ok*: bool                 ## it plays it
    rate*, channels*: int
    song*, songs*: int        ## the one opened (from 1) and how many; 0: no songs of its own
    samples*: int64           ## the song's own length, in frames
    played*: int64            ## the frames it plays, loops and fade included
    loops*: bool              ## it has loop points
    loopStart*, loopEnd*: int64
    bitrate*: int             ## bits a second, 0 unknown
    codec*, layout*, format*, name*: string  ## the decoder's names; name: the song's own

  CDecodedInfo* {.bycopy.} = object
    ## Decoder.probe's answer, as C has it (mmp_plugin.h's MmpDecodedInfo): no
    ## memory of either side's own, so any thread may fill it. toInfo reads it.
    size*: uint32             ## sizeof, set by the player
    ok*: bool
    rate*, channels*, song*, songs*: int32
    samples*, played*: int64
    loops*: bool
    loopStart*, loopEnd*: int64
    bitrate*: int32
    codec*, layout*, format*: array[128, char]
    name*: array[256, char]

  DecodedFormat* {.bycopy.} = object
    ## A song opened (Decoder.open), as it plays (mmp_plugin.h's MmpDecodedFormat).
    size*: uint32             ## sizeof, set by the player
    rate*, channels*: int32
    layout*: uint32           ## channel mask (WAVE_FORMAT_EXTENSIBLE), 0 unknown
    frames*: int64            ## frames it plays, loops and fade included

  Decoder* = object
    ## Formats a plugin plays (Plugin.decoder): the player opens its files,
    ## and songs within one ("<file>#<n>"), through it as a float WAV stream
    ## (decodestream), for mpv, the waveform, ReplayGain and loop clips.
    ##
    ## The procs are called from any thread, several at once (mpv's, the
    ## Library's probers, the waveform's...): open, render, seek and close
    ## use no memory of Nim's own (mpv's threads aren't Nim's), and probe
    ## only on the thread calling it.
    name*: string             ## as Properties says it ("Decoded by")
    kind*: string             ## its files' kind: the Library's Type, Open File's filter
    exts*: seq[string]        ## what it plays, lower case, no dot
    scanExts*: seq[string]    ## those gathered with a folder's files (not names other files use)
    usualExts*: seq[string]   ## those Options > Formats offers without Show all types (Windows)
    available*: bool          ## built in (false: the files go to FFmpeg)
    # C function pointers (mmp_plugin.h's MmpDecoderProcs), the same whether the
    # plugin is built in or loaded: nothing on the way.
    probe*: proc (file: cstring, song: int32, info: ptr CDecodedInfo): bool {.cdecl, gcsafe.}
                              ## song from 1; 0 the first; false when it can't play it
    open*: proc (file: cstring, song: int32, fmt: ptr DecodedFormat): pointer {.cdecl, gcsafe.}
                              ## nil when it can't play it
    render*: proc (h: pointer, buf: ptr pointer): int64 {.cdecl, gcsafe.}  ## the next float
                              ## frames, in its own buffer till the next call: their bytes;
                              ## 0 none this time; < 0 its end
    seek*: proc (h: pointer, frame: int64, ended: bool) {.cdecl, gcsafe.}  ## ended: its
                              ## end was reached (render < 0, or nothing for long)
    close*: proc (h: pointer) {.cdecl, gcsafe.}
    stamp*: proc (): int64 {.cdecl, gcsafe.}  ## its settings' version (how songs play):
                              ## what's known of a song is kept while it's the same

  OptionKind* = enum
    okGroup,                  ## a group's header (label)
    okHint,                   ## a line of small text under what it explains (label)
    okCheck,                  ## a checkbox: key's bool
    okRadio,                  ## a radio button: key set to value
    okNumber                  ## a number field: key's float, step, lo..hi, decimals

  OptionItem* = object
    ## A row of a plugin's Options page (Plugin.options), drawn as the
    ## player's own pages are, its value one of the plugin's settings.
    kind*: OptionKind
    label*: string
    key*: string              ## the setting (check, radio, number)
    value*: JsonNode          ## radio: what picking it sets
    default*: JsonNode        ## the setting's value while it's not set
    step*, lo*, hi*: float    ## number
    decimals*: int

  PluginCommand* = object
    ## A command a plugin offers (Plugin.commands): listed in Options > Keys
    ## under Plugins, with no key until one is set there (global too), and in
    ## the command palette.
    id*: string               ## its own, letters, digits and dashes: "next-song"
    label*: string            ## sentence case, for Options and the F1 window ("Next random song")
    hint*: string             ## Title Case, for the status bar's key hints ("Next Random Song")
    run*: proc ()

  PluginOptions* = object
    ## A plugin's page in Options (none while it's turned off).
    title*: string            ## its name in the tree
    under*: string            ## the page it hangs under ("Playback")
    after*: string            ## the page it follows there ("Audio Files"); "": first
    items*: proc (): seq[OptionItem]  ## its rows, asked for as the page is drawn

  Plugin* = object
    ## What a plugin gives the player, each proc nil for nothing; called only
    ## while it's turned on in View > Plugins...
    id*: string
    decoder*: Decoder                       ## formats it plays (probe nil: none)
    options*: PluginOptions                 ## its Options page (items nil: none)
    commands*: seq[PluginCommand]           ## commands keys can be set for
    settingsChanged*: proc ()               ## its settings changed (its Options page, live,
                                            ## or put back by Cancel)
    runMenu*: proc (m: PluginMenu)          ## fills its submenu of Run
    videoMenu*: proc (m: PluginMenu)        ## its items on top of the video's menu
    playlistMenu*: proc (m: PluginMenu, paths: seq[string])  ## and of the playlist's and
                                            ## the Library's files' menus, for those entries
    next*: proc (reason: NextReason, path: string): bool  ## true when it takes it on
    takeLinks*: proc (links: seq[string]): seq[string]  ## links opened, added or dropped:
                                            ## those it leaves (the rest it acts on)
    # The file hooks are called whether it's on or not: the files it fetched
    # stay its own while it's off.
    owns*: proc (path: string): bool        ## a file of its own: deleted for good (deleteOwned),
                                            ## not put in the trash
    deleteOwned*: proc (path: string)       ## deletes such a file
    deleteNote*: proc (owned, total: int): string  ## what the delete confirmation says of
                                            ## `owned` of the `total` files being its own
    locate*: proc (path: string): bool      ## the Library's cursor goes to it as the Library shows
    playbackChanged*: proc ()               ## the file, the playlist it plays from, or
                                            ## playing / paused / stopped changed
    scriptStep*: proc (cmd: string, args: seq[string]): bool  ## a test script's step
                                            ## (MMP_SCRIPT): true when it's its own
    tick*: proc ()                          ## every iteration: for what nothing else covers
    turnedOn*: proc ()                      ## turned on in View > Plugins...
    turnedOff*: proc ()                     ## turned off: its timers are gone already

  Host* = ref object
    ## What a plugin may ask of the player.
    # On screen.
    osd*: proc (text: string, secs: float)  ## a message over the video
    osdErrorSecs*: float                    ## how long a failure's message stays up
    log*: proc (text: string)               ## a line in the Run Log, under Plugins
    openExternally*: proc (target: string)  ## a web page in the browser, a file in its app
    # Playback and playlists.
    player*: proc (): PlayerState
    place*: proc (): PlayingPlace
    playlistLocked*: proc (): bool          ## a synchronized group's master rules the playlist
    editLocked*: proc (): bool              ## the same, saying so on screen (unless quiet)
    entries*: proc (tab: int): seq[string]  ## a playlist's entries
    playlistCount*: proc (): int
    addToDefault*: proc (path, undoLabel: string, play: bool)  ## at the end of the
                                            ## Default playlist; plays it when `play`
    clearDefault*: proc (undoLabel: string) ## empties the Default playlist (one undo step)
    fileMoved*: proc (was, path: string)    ## the playlists' and the queue's entries follow
    savePlaylists*: proc ()
    tagsChanged*: proc (path: string)       ## its tags (.m2c) rewritten: read again everywhere
    askDelete*: proc (paths: seq[string])   ## deletes files from the disk, asked first
    # Tags beside a file (.m2c: the player's format), and a module's own.
    readTags*: proc (path: string): TagFile
    writeTags*: proc (path: string, tags: Table[string, seq[string]], cleared: seq[string]): string
                                            ## whole, replacing it; none: removed; "" or the error
    tagsPath*: proc (path: string): string  ## where a file's .m2c is
    moduleTags*: proc (path: string): tuple[artist, date: string]  ## what a tracker module says
                                            ## of itself (libopenmpt); "" for none
    # Libraries.
    libraryListing*: proc (folder: string): string  ## the library listing that folder alone;
                                            ## "" for none
    addLibrary*: proc (name: string, paths: seq[string], flat: bool): string  ## an audio
                                            ## library (name made unique, returned), saved
    removeLibrary*: proc (name: string)
    walkAgain*: proc (path: string)         ## the Library reads that folder again
    # ReplayGain.
    replayGainMissing*: proc (path: string): bool  ## its gain can be kept (.m2c) and isn't yet
    analyzeReplayGain*: proc (path: string, started, done: proc ()): ReplayGainJob  ## Analyze
                                            ## and Apply as Track, without messages of its own,
                                            ## after the user's analysis: started as it begins,
                                            ## done once over (either may be nil)
    cancelReplayGain*: proc (job: ReplayGainJob)  ## done isn't called then
    # Settings, kept in the config by plugin id.
    setting*: proc (key: string): JsonNode  ## nil when not set
    setSetting*: proc (key: string, value: JsonNode)  ## set and saved
    legacySetting*: proc (key: string): JsonNode  ## a key of the config file itself, as older
                                            ## versions kept a plugin's settings; nil for none
    # Time.
    timer*: proc (after: float, cb: proc ()): int  ## calls cb once, `after` seconds from now
    cancelTimer*: proc (id: int)
    # The plugin itself.
    isOn*: proc (): bool                    ## turned on in View > Plugins...
    # For test scripts.
    pluginsOn*: proc (): seq[string]        ## the ids of the plugins turned on

# --- decoders ----------------------------------------------------------------------

proc text(a: openArray[char]): string =
  for c in a:
    if c == '\0': break
    result.add c

proc toInfo*(c: CDecodedInfo): DecodedInfo =
  ## A probe's answer with the strings of Nim's (the calling thread's).
  DecodedInfo(ok: c.ok, rate: c.rate, channels: c.channels, song: c.song, songs: c.songs,
    samples: c.samples, played: c.played, loops: c.loops, loopStart: c.loopStart,
    loopEnd: c.loopEnd, bitrate: c.bitrate, codec: c.codec.text, layout: c.layout.text,
    format: c.format.text, name: c.name.text)

# --- menus -------------------------------------------------------------------------

proc newPluginMenu*(): PluginMenu = PluginMenu(kind: pmSub, enabled: true)

proc sub*(m: PluginMenu, label: string, enabled = true): PluginMenu =
  result = PluginMenu(kind: pmSub, label: label, enabled: enabled)
  m.children.add result

proc item*(m: PluginMenu, label: string, enabled = true, action: proc () = nil) =
  m.children.add PluginMenu(kind: pmItem, label: label, enabled: enabled, action: action)

proc check*(m: PluginMenu, label: string, checked: bool, enabled = true,
            action: proc () = nil) =
  m.children.add PluginMenu(kind: pmCheck, label: label, checked: checked, enabled: enabled,
    action: action)

proc sep*(m: PluginMenu) =
  m.children.add PluginMenu(kind: pmSeparator)

# --- settings ----------------------------------------------------------------------

proc group*(label: string): OptionItem = OptionItem(kind: okGroup, label: label)

proc hint*(label: string): OptionItem = OptionItem(kind: okHint, label: label)

proc checkOption*(key, label: string, default: bool): OptionItem =
  OptionItem(kind: okCheck, key: key, label: label, default: %default)

proc radioOption*(key, label: string, value, default: JsonNode): OptionItem =
  OptionItem(kind: okRadio, key: key, label: label, value: value, default: default)

proc numberOption*(key, label: string, default, step, lo, hi: float, decimals = 0): OptionItem =
  OptionItem(kind: okNumber, key: key, label: label, default: %default, step: step, lo: lo,
    hi: hi, decimals: decimals)

proc boolSetting*(h: Host, key: string, default: bool): bool =
  let v = h.setting(key)
  if v != nil and v.kind == JBool: v.getBool else: default

proc setBool*(h: Host, key: string, value: bool) =
  h.setSetting(key, %value)

proc floatSetting*(h: Host, key: string, default: float): float =
  let v = h.setting(key)
  if v != nil and v.kind in {JFloat, JInt}: v.getFloat else: default
