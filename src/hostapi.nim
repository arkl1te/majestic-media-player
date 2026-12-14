## The player as a plugin sees it: what a plugin may ask of the player (Host)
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

import std/json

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
    timePos*, duration*, speed*: float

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

  ReplayGainJob* = ref object
    ## An analysis asked for (Host.analyzeReplayGain).
    started*: bool        ## under way (the user's own analysis goes first)
    done*: bool           ## over: done, failed or cancelled

  Plugin* = object
    ## What a plugin gives the player, each proc nil for nothing; called only
    ## while it's turned on in View > Plugins...
    id*: string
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
    # Libraries.
    libraryListing*: proc (folder: string): string  ## the library listing that folder alone;
                                            ## "" for none
    addLibrary*: proc (name: string, paths: seq[string], flat: bool): string  ## an audio
                                            ## library (name made unique, returned), saved
    removeLibrary*: proc (name: string)
    walkAgain*: proc (path: string)         ## the Library reads that folder again
    # ReplayGain.
    replayGainMissing*: proc (path: string): bool  ## its gain can be kept (.m2c) and isn't yet
    analyzeReplayGain*: proc (path: string, done: proc ()): ReplayGainJob  ## Analyze and
                                            ## Apply as Track, without messages of its own,
                                            ## after the user's analysis; done once over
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

proc boolSetting*(h: Host, key: string, default: bool): bool =
  let v = h.setting(key)
  if v != nil and v.kind == JBool: v.getBool else: default

proc setBool*(h: Host, key: string, value: bool) =
  h.setSetting(key, %value)
