## Majestic Media Player — an mpv-based video player with a Silky UI.

import gpumem  # first: it picks the GL library before anything loads one
import std/[os, strutils, strformat, times, math, osproc, unicode, sequtils, algorithm,
  random, tables, sets, streams, json, hashes, strtabs]
import silky, vmath, bumpy, chroma, pixie, opengl, jsony
import appimage, mpv, videogl, xwin, config, dialogs, theme, ui, menutree, player, icons, debugscript,
  options, instance, playlists, peers, cmdlines, runlog, mediainfo, inhibit, spherical, keymap, mediactl,
  rectedit, syncdlg, ytdlp, websave, mediasave, mkvtoolnix, updater, ytthumb, ytboard, srv3,
  netprobe, tracker, trackerchart, modstream, midisong, midistream, midichart, rgscan, tagdlg, avsdlg,
  avsview, plmanager, cue, animpic, library, libtypes, glyphcache, crashlog, waveform, subdoc,
  globalkeys
from coverart import pictures
from assoc import loadAssocItems, updateRegistration
import wsaud, m2c, vgm
from folderpics import formatTitle, fileFields
from std/uri import encodeUrl, decodeUrl, parseUri, decodeQuery, UriParseError
when defined(posix): from std/posix import access, W_OK

const
  AppName = "Majestic Media Player"
  AppVersion = staticRead("../VERSION").strip  # single source of truth: /VERSION
  # Bytes, not a string: MSVC refuses a C string literal past 64 KB.
  FontData = block:
    const s = staticRead("../assets/fonts/IBMPlexSans-Regular.ttf")
    var bytes: array[s.len, byte]
    for i, c in s: bytes[i] = byte(c)
    bytes
  MonoFontData = block:
    const s = staticRead("../assets/fonts/IBMPlexMono-Regular.ttf")
    var bytes: array[s.len, byte]
    for i, c in s: bytes[i] = byte(c)
    bytes
  MinWindow = ivec2(480, 270)
  MinCompactWindow = ivec2(16, 16)  ## pixels, not UI units: compact mode shrinks all the way
  OptionsSize = ivec2(912, 684)
  TypesSize = ivec2(600, 600)   ## Options > Libraries > Custom...
  NewPlayerArg = "--new-player" ## files opened in a player of their own, never handed to a running one
  RenameSize = ivec2(400, 178)
  JumpSize = ivec2(340, 120)
  CommandsSize = ivec2(880, 560)
  YtdlpSize = ivec2(460, 176)
  EmbedSize = ivec2(460, 176)
  ConfirmWidth = 480'i32     ## the Yes/Cancel window's width; its height fits the text
  UpdateSize = ivec2(500, 260)
  EqualizerSize = ivec2(520, 336)
  EqMaxGain = 12.0          ## dB at the top of the equalizer's sliders
  EqMinGainLimit = -60.0    ## the lowest its bottom can be set to
  EqSettle = 0.4            ## seconds after an equalizer change it's set for good
  AvsHistoryMax = 200       ## Visualizer's Previous: how many presets shown it can go back through
  PlaylistRowH = 26'f32
  PlaylistHeaderH = 24'f32  ## column headers
  PlaylistIconW = 28'f32    ## the first column's room for the playing icon
  PlaylistMinTextW = 60'f32 ## narrowest a text column gets while it fills the panel
  PlaylistMinColW = 24'f32  ## narrowest a resized column gets
  PlaylistColumnGrip = 4'f32  ## pixels either side of a column's right edge that resize it
  PlaylistColumnDrag = 4'f32  ## pixels a press moves to drag its column, not sort by it
  PlaylistRowDrag = 4'f32     ## pixels a press on a row moves to drag the selection
  # An empty sample: a text column, which shares the width the others leave.
  PlaylistFields: array[PlaylistField, tuple[label, sample: string]] = [
    pfName: ("Name", ""),
    pfFilename: ("Filename", ""),
    pfDuration: ("Duration", "00:00:00"),
    pfSize: ("Size", "999.9 MB"),
    pfDimensions: ("Dimensions", "3840×2160"),
    pfAudioBitrate: ("Audio bitrate", "9 999 kb/s"),
    pfTrack: ("Track number", "999"),  # headed "#": see columnTitle
    pfDisc: ("Disc number", "99"),     # headed "Disc": see columnTitle
    pfArtist: ("Artist", ""),
    pfYear: ("Year", "9999"),
    pfAlbum: ("Album", "")]
  PlaylistGripW = 5'f32     ## draggable left edge of the playlist
  PlaylistFindH = 30'f32    ## the search bar under the playlist's header (Ctrl+F)
  PlaylistTabH = 26'f32     ## a row of the playlist tabs
  PlaylistPlusGap = 9'f32   ## the side column's gap above New playlist, its separator inside
  PlaylistTabMinW = 44'f32  ## narrowest a tab gets, and widest:
  PlaylistTabMaxW = 170'f32
  PlaylistTabRenameW = 150'f32  ## a tab being renamed, at least
  PlaylistTabDrag = 4'f32   ## pixels a press on a tab moves to drag it
  PlaylistTabHover = 0.6    ## seconds rows dragged over a tab wait to show it
  PlaylistSideMinW = 80'f32 ## the side column of playlists, narrowest, and
  PlaylistSideRest = 120'f32  ## at least what it leaves the entries
  RunLogHeaderH = 28'f32
  RunLogRowH = 18'f32
  RunLogGripH = 5'f32       ## draggable bottom edge of the run log
  RunLogBarW = 10'f32       ## its scroll bar
  RunLogWheelRows = 4       ## lines scrolled per mouse wheel step
  SeHeaderH = 28'f32        ## the subtitle editor's header,
  SeFindH = 30'f32          ## search bar,
  SeGridHeaderH = 22'f32    ## grid's column names,
  SeRowH = 22'f32           ## and rows (room for a cell being typed in)
  SeBreak = "¶"             ## a line break in a text cell (Shift+Enter types it)
  SeGripH = 5'f32           ## its draggable bottom edge
  PlaylistWheelRows = 2     ## playlist entries scrolled per mouse wheel step
  PlaylistFollowPage = 0.6'f32  ## of the list's height, when playback reaches its bottom
  PlaylistBarW = 14'f32     ## the playlist's scroll bar gutter
  PlaylistBarThin = 4'f32   ## its thumb's width at rest
  PlaylistBarWide = 10'f32  ## and with the pointer on it
  LibraryMinH = 150'f32     ## the Library panel under the playlist, at least, and
  LibraryPlaylistMinH = 120'f32  ## what it leaves the playlist
  LibrarySplitGrip = 5'f32  ## its top edge's draggable band
  LibrarySearchH = 30'f32   ## its search bar
  LibraryStatusH = 22'f32   ## its bottom line
  LibraryTreeIndent = 14'f32  ## its libraries' column: a folder's step in from the one holding it
  FoldTime = 0.16           ## seconds a Library folder takes to open or close
  LibraryListMinW = 70'f32  ## the libraries' column, narrowest, and
  LibraryListRest = 110'f32 ## at least what it leaves the files
  LibraryBarW = 10'f32      ## the files' scroll bar
  ## What the Library search suggests for a tag being started.
  LibrarySearchTags = ["within:", "in:", "exclude:", "hidden", "format:", "filename contains:",
    "size exactly:", "size biggerthan:", "size smallerthan:", "bitrate exactly:",
    "bitrate biggerthan:", "bitrate smallerthan:", "dimension exactly:", "dimension biggerthan:",
    "dimension smallerthan:", "dc:", "dc:after:", "dc:before:", "path:", "title:", "artist:",
    "album:", "genre:", "year:"]
  SphereFov = 75'f32        ## 360° video: vertical field of view a file opens with
  SphereFovStep = 5'f32     ## degrees per Ctrl+Wheel notch
  SphereTextureMax = 8192   ## cap on the equirectangular texture's longer side

type
  ColumnDrag = object
    ## A column header's right edge being dragged (the playlist's or the library's).
    index: int            ## the column whose edge it is
    x: float32            ## the pointer's x at the press
    widths: seq[float32]  ## every column's width as drawn at the press
    mins: seq[float32]    ## and the narrowest a drag makes each
    panelW: float32       ## the width the columns are laid out in
    scale: float32        ## the text columns' width per unit of weight then (see textScale)
    sizedAt: Table[string, float]  ## the widths set by hand then
    moved: bool           ## the pointer moved: the widths are set from then on

  Overlay = enum
    ovNone, ovOptions, ovProperties, ovShortcuts, ovAbout, ovRename, ovCommands, ovSync,
    ovYtdlp, ovEmbed, ovUpdate, ovTags, ovPalette, ovConfirm, ovJumpTo

  YtMode = enum
    ymInstall, ymUpdate, ymBusy, ymFailed  ## what the yt-dlp window asks or shows

  UpdateMode = enum
    umChecking, umLatest, umAsk, umBusy, umFailed  ## what the Check for Updates window asks or shows

  EmbedMode = enum
    emAsk, emInstall, emBusy, emFailed  ## what the Embed As MKV Chapters window asks or shows

  PaletteItem = object
    ## A menu command or submenu as the command palette (F3) lists it.
    label, shortcut: string
    path: seq[string]         ## the menus leading to it, from the palette's top
    kind: MenuKind            ## mkSub: a submenu, which running opens in the palette
    checked, enabled: bool
    action: proc ()
    remove: proc ()           ## set: Del removes it from its list (Open Recent's files)
    trail: seq[(string, int)] ## mkSub: label and index of each submenu down to it
    id: string                ## Change Visualizer's list: the preset (two may share a name)

  ContextMenu = enum
    cmVideo, cmVideoShift, cmTime, cmStatus, cmSeekBar, cmPlaylist, cmPlaylistTab, cmPlaylistColumns, cmRepeat, cmPlay, cmStop, cmPause, cmRunLog, cmQuality, cmReplayGain, cmLibrary, cmSubEditor  ## where the right-click menu was opened

  AfterCurrent = enum
    acOff, acStop, acPause  ## the Stop and Pause buttons' "... after current": one at a time

  LibCtx = enum
    lcLibrary, lcFolder, lcBlank, lcFiles, lcHeader  ## where in the Library panel its menu was opened

  FoldAnim = object
    ## A folder of the Library opening or closing: its rows unfold under it.
    key: string               ## a group's label, a tree node's libNodeKey; "" for none
    opening: bool
    start: float

  FoldMap = object
    ## Where a list's rows go while a folder in it unfolds: the rows under it
    ## show as far as it's open, those after it follow its edge.
    at, last: int             ## its row and the last row under it; at -1: nothing unfolds
    open: float32             ## how far, 0..1

  LibNode = object
    ## A row of the Library panel's tree: All, a library, a folder of one.
    lib: string               ## "" for All
    folder: string            ## "" for the library itself
    depth: int
    kids, open: bool          ## it has subfolders; they're shown

  PointerShape = enum
    ptArrow, ptHidden, ptResize, ptResizeV, ptResizeNWSE, ptResizeNESW, ptCross, ptMove,
    ptMoving, ptText

  TurnState = enum
    tnOff       ## no seamless turn on the way
    tnParking   ## Enable reverse playback, a video playing: the standby
                ## opening it, facing the other way, for the Play button (parkTick)
    tnParked    ## waiting with it, paused
    tnLoading   ## the standby going to its run-up, facing the other way
    tnReady     ## waiting there
    tnRolling   ## playing its run-up, silent, brought in line
    tnFading    ## took over: the player it took over from fades out

  VideoTransform = object
    pan: Vec2
    rotation: float32
    zoom: float32 = 1
    scaleX: float32 = 1
    scaleY: float32 = 1

  StandbyState = enum
    sbOff       ## no loop to serve
    sbLoading   ## opening the file
    sbSeeking   ## going to its spot before A
    sbReady     ## waiting there, decoded
    sbRolling   ## playing unseen, about to take over: muted, or heard
                ## from A on (its own sound takes over, sbSounds)
    sbDraining  ## the one taken over from, playing on unheard until its
                ## fade-out at B has been heard (takeOver)

  LoopSoundState = enum
    lsOff       ## no loop to serve
    lsLoading   ## going to A
    lsReady     ## waiting at A
    lsRolling   ## started, to be heard from the shown player's jump back on
    lsOn        ## heard; the shown players are silent and keep with it

  LoopFramesState = enum
    lfOff       ## no short loop to serve
    lfSeeking   ## the standby going to A
    lfStepping  ## stepping it through to B, a frame taken each step
    lfDone      ## all of the loop's frames taken
    lfFailed    ## couldn't (no memory, stuck): the plain way for this loop

  StepFramesState = enum
    sfParked    ## the standby waits where it stopped
    sfSeeking   ## going to where the next frames start
    sfStepping  ## stepping through them, a frame taken each step

  BridgeState = enum
    rbOff       ## nothing taken, nor being taken
    rbOpening   ## the bridge player opening the file
    rbFinding   ## the bridge player finding the keyframe playback goes back to next
    rbBefore    ## and the one before it: what the player decodes there
    rbSeeking   ## going to where the frames before it start
    rbStepping  ## stepping through them, a frame taken each step
    rbReady     ## all taken, waiting for playback to get there
    rbIdle      ## nothing to take (the file's first keyframe): waits for a jump or a turn

  LoopFrame = object
    t: float                  ## its time
    target: VideoTarget
    sig: seq[uint8]           ## keyframe bridge: a few of its pixels (pictureSig)

  MasterClock = object
    ## A slave's view of its master's playback, in the master's time.
    known: bool               ## heard from the master since joining
    loaded, playing, stopped: bool
    t: float                  ## master time at `at`
    at: float                 ## when, our clock
    speed: float = 1
    loopA, loopB: float       ## the master's loop (A-B or its file), master time;
                              ## none unless loopB > loopA
    dur: float                ## the master's file's duration, 0 when unknown

  SubLayout = object
    alignX: int = 1           ## 0 left, 1 center, 2 right
    alignY: int = 2           ## 0 top, 1 middle, 2 bottom
    offset: Vec2              ## screen pixels, +x right, +y down
    scale: float32 = 1
    delay: float              ## ms the - and = keys shifted the subtitles by, on top of Options'

  GapNext = object
    ## What mpv goes on to by itself at the end of the file playing.
    path: string              ## "" for nothing
    folder: bool              ## the next file in the folder (Play > After playback)
    tab, i: int               ## else that playlist's (id) entry
    start: float              ## where it starts (Remember position)

  SeSnap = object
    ## The subtitle editor's lines and selection, for undo.
    lines: seq[SubLine]
    sel: int

  App = ref object
    window: Window
    sk: Silky
    ui: Ui
    menus: MenuSystem
    quad: QuadRenderer
    player: Player
    standby: Player           ## seamless loops: the hidden second player
    sbState: StandbyState
    sbPath: string            ## the file it holds
    sbA, sbB, sbStart: float  ## the loop it serves; where it waits
    sbPending: bool           ## the standby has a frame to draw
    sbUsedAt: float           ## when something last needed the standby
    sbLastPos: float          ## the playing player's last position while rolling
    sbPlayingB: float = NaN   ## ab-loop-b as set on the playing player here
    sbFaded: bool             ## it waits with its sound faded in at A (loopFadeIn)
    sbSounds: bool            ## rolling, its own sound is heard from A on
    sbFadeLen: float = 0.02   ## the takeover's crossfade, seconds
    sbFmt: string             ## the playing player's sample format and rate,
    sbRate: int               ## to put the standby's sound in line (alignLoop)
    sbMeasureAt: float        ## when to measure it against the playing one's; 0 not
    sbPass: int               ## measurements this run-up
    sbFadesOn: Player         ## the player the loop's fades below are in, nil none
    sbFadeIn, sbFadeOut: float  ## them: at A (taken over with), at B (loopFades)
    sbFadeJumps: int          ## its jumps when they went in
    sbDrainUntil: float       ## sbDraining: until then
    sbSentAt: float           ## when it was last sent to wait
    sbPrep: float = 0.3       ## how long that takes, learned (with some to spare)
    sbMissed: bool            ## too late for its run-up this round: mpv's own jump
    sbHandoff: bool           ## it serves a link's saved part: opens the
                              ## stream to take over where the part ends
    sbOpts: string            ## mpv's per-file options it opens the file with
    handoffFailed: bool       ## it couldn't, for the part playing
    lsound: Player            ## a loop's sound, seamless (loopSound)
    lsState: LoopSoundState
    lsKey: string             ## the file, track and loop it serves
    lsSrc, lsTrack: string    ## the file it plays and its track there
    lsA, lsB: float           ## that loop
    lsAsked: int              ## its restarts when it was sent to A
    lsShown: Player           ## the playing player as last seen
    lsJumps: int              ## and its jumps then
    lsSilent: bool            ## the shown players' own sound is turned down
    lsRollAt: float           ## when it started rolling
    lsHeard: float = NaN      ## when its A was due to be heard, until learned from
    lsLead: float = 0.05      ## short loops: how long the playing player's
                              ## seek back to A takes, media seconds
    lsRound, lsSoughtRound: int  ## short loops: rounds of the sound, and the
                              ## last one the playing player was sent back for
    lsCheck: int = -1         ## short loops: the playing player's restarts
                              ## once sent back, to see how it landed; -1 none
    lsPhase: float            ## where in the loop it was last seen
    lsMoved: float            ## its position last seen, and since when
    lsMovedAt: float
    lfState: LoopFramesState
    lfKey: string             ## the file, loop, size and look its frames are for
    lfFrames: seq[LoopFrame]  ## a short loop's frames, as shown, in order
    lfTrash: seq[LoopFrame]   ## frames to free in the next GL pass
    lfAsked: int              ## the standby's restarts when it was sent to A
    lfLastT: float            ## its time at the frame last taken
    lfStart: float            ## where it was sent, a little before A
    lfPending: bool           ## it has a new frame to take
    lfSlot: LoopFrame         ## the frame being taken, until it settles
    lfSlotOpen: bool
    lfSettleAt: float         ## when it was last rendered
    lfAskedAt: float          ## when the last seek or step was asked for
    lfBytes: int              ## memory the frames take
    lfSize: (int, int)        ## the playing player's render size, last drawn
    lfLook: string            ## its settings that show in a frame, last drawn
    lfShow: int = -1          ## the frame to show, -1 for the player's own
    lfOn: bool                ## frames are being shown
    lfClock: float            ## without a loop sound: media time into the loop
    lfClockAt: float          ## when it last moved
    lfClockSet: bool          ## it has been put where the playing player is
    lfJumps: int              ## the playing player's jumps, as last seen
    lfDue: bool               ## a frame to draw, or to take, right away
    sfOn: bool                ## paused where step frames can serve
    sfState: StepFramesState
    sfKey: string             ## the file, size and look its frames are for
    sfPath: string            ## the file the standby has open for them
    sfFrames: seq[LoopFrame]  ## consecutive frames around the position, in order
    sfFill: seq[LoopFrame]    ## frames being taken to go before those
    sfBefore: bool            ## they go before (else after, as they're taken)
    sfShow: int = -1          ## the frame to show, -1 for the player's own
    sfOwed: int               ## steps waiting for frames, negative going back
    sfAtStart: bool           ## the first frame is the file's
    sfAtEnd: bool             ## the last one is
    sfStart: float            ## where the standby was sent
    sfStop: float             ## the time the frames being taken go up to
    sfAbort: bool             ## the position left them: stop taking them
    sfParkT: float = -1       ## the frame the standby stopped at, if a kept one's
    sfAsked: int              ## the standby's restarts when it was sent
    sfAskedAt: float          ## when the last seek or step was asked for
    sfLastT: float            ## its time at the frame last taken
    sfPending: bool           ## it has a new frame to take
    sfUpdated: bool           ## it gave a frame since it was last sent on
    sfSlot: LoopFrame         ## the frame being taken, until it settles
    sfSlotOpen: bool
    sfSettleAt: float         ## when it was last rendered
    sfJumps: int              ## the player's jumps, as last seen
    sfMovedAt: float          ## when it last paused or was sent elsewhere
    sfWanted: float           ## when stepping last seemed likely
    sfPlainAt: float          ## when it last stepped the plain way
    ssAt: int64               ## sound only: the sample last stepped to,
    ssJumps: int              ## while the player's jumps are still these,
    ssResumes: int            ## it hasn't played since,
    ssPath: string            ## and its file this
    rbState: BridgeState      ## keyframe bridge (a video playing backward)
    rbKey: string             ## the file, size and look its frames are for
    rbFrames: seq[LoopFrame]  ## the frames just before rbK, in time order
    rbBytes: int              ## memory they take
    rbK: float = -1           ## the keyframe they lead up to
    rbFrom: float             ## where the bridge player was last sent (-1 opening ahead of time)
    rbAsked: int              ## its restarts then
    rbAskedAt: float          ## when the last seek or step was asked for
    rbLastT: float            ## its time at the frame last taken
    rbPending: bool           ## it has a new frame to take
    rbUpdated: bool           ## it gave a frame since it was last sent on
    rbSlot: LoopFrame         ## the frame being taken, until it settles
    rbSlotOpen: bool
    rbSettleAt: float         ## when it was last rendered
    rbFillAt: float           ## when it was sent to find the keyframe
    rb: Player                ## the bridge player (no sound), made when first wanted
    rbPlayerFailed: bool      ## it couldn't be made
    rbUsedAt: float           ## when it was last wanted
    rbOpenFailed: string      ## the file it couldn't open
    rbShow: int = -1          ## the frame to show, -1 for the player's own
    rbJumps: int              ## the player's jumps, as last seen
    rbClock: tuple[pos: float, at: int64]  ## the player's last frame shown before
                              ## standing still, and when it was due (mpv's clock, ns)
    rbPicAt: float            ## when a new picture of the player's was last drawn
    rbPicDue: int64           ## and when it was due, mpv's clock (ns)
    rbPicSig: seq[uint8]      ## and a few of its pixels, near a keyframe (pictureSig)
    rbPicSigAt: float         ## when they were read
    rbSigFbo, rbSigTex: GLuint  ## where pictureSig shrinks a picture
    rbPlayer: Player          ## the player they're for
    rbSince: float            ## since when (its frames before then don't count)
    rbStaleAt: float          ## when the player's picture last fell behind, 0: it hasn't
    rbShowBelow: float        ## then: only frames before this time are shown
    rbNeed: float = 0.4       ## how long a stand-still to bridge, seconds (learned)
    rbRate: float = 0.1       ## seconds standing still per second of the span decoded (learned)
    rbSpan: float             ## the span before the keyframe (rbK), seconds; 0 unknown
    rbLearnt: string          ## the file rbNeed and rbRate were learned on
    rbFirst: bool             ## the next keyframe is the first since a turn or a seek
    rbTraceT: float = NaN     ## the time of the frame last shown, for the trace
    rbTraceSrc: int = -1
    preview: Preview
    cfg: Config
    # The playlist shown is in `playlist` and the pl* fields stashTab moves;
    # the others wait in tabs, the shown one's slot there stale.
    tabs: seq[PlaylistTab]    ## every playlist, in tab order
    tabView: int              ## the one shown
    tabPlaying: int = -1      ## the one playing (next/previous/the end go on in it), -1 none
    closedTabs: seq[PlaylistTab]  ## closed playlists, the latest last, for Restore
    queue: seq[tuple[tab: int, path: string, at: int]]  ## the playback queue: playlist id, entry and where it was
    tabRects: seq[Rect]       ## the tabs as last drawn, and the + button after them
    tabPlus: Rect
    tabNew: Rect              ## where rows or files dropped make a new playlist
    tabStrip: Rect
    tabFrom: tuple[index: int, x: float32, moved: bool]  ## the tab pressed, while "pltab" is active (x is y in the side column)
    tabScroll: float32        ## the side column of playlists (playlistTabsSide), scrolled
    tabThumbFrom: (float32, float32)  ## pointer y and scroll when its scroll bar's thumb drag began
    tabSeen: int = -1         ## the playlist shown when it was last drawn: another is scrolled into view
    sideResizeFrom: (float32, float32)  ## pointer x and the side column's width when its edge drag began
    plRestoreRect: Rect       ## the arrow restoring the collapsed side column of playlists (empty when none)
    sideRestoredAt: float     ## when that column was last restored: a double-click's second press doesn't reach it
    tabRename: int            ## the id of the playlist being renamed, 0 none
    tabRenameText: string
    ctxTab: int = -1          ## the tab right-clicked, -1 for the strip around them
    rowDragTab: int           ## while "plrow" is active: the id of the playlist the rows are from (0 for the library's, "librow")
    rowDragPaths: seq[string] ## and those rows (or files)
    rowDragOver: tuple[tab: int, since: float]  ## the tab they're over, and since when
    plDialogTab: int          ## the id of the playlist Load/Save Playlist was asked from
    ytListTab: int            ## the id of the playlist a YouTube playlist is listed into
    playlist: seq[string]
    plIndex: int
    plSelected: int
    plMarks: seq[int]         ## the whole selection, sorted, when more than plSelected
    plFocused: bool           ## the playlist was clicked last: it takes its keys
    plArrows: bool            ## clicked and the pointer has not left it since: Up/Down select
    plSideKeys: bool          ## the playlists' side column was clicked or reached with Tab: Up/Down show a playlist
    typeText: string          ## typed into the playlist or the library to jump to a name (typeAhead), lowercase
    typeAt: float             ## when it was last typed into
    typeStop: int             ## the PanelStop it was typed into
    plSelRect: Rect           ## the selected entry's row as last drawn, empty when out of view
    libCursorRect: Rect       ## the Library's cursor row (libCursor) as last drawn, the same
    libPickedRect: Rect       ## the library or folder picked in its column as last drawn, the same
    seSelRect: Rect           ## the subtitle editor's selected line as last drawn, the same
    plFindOpen: bool          ## the playlist's search bar is shown (Ctrl+F)
    plFind: string            ## its text
    plFindHits: seq[int]      ## the entries matching it, as of the last frame
    plFindFrom: int           ## the entry selected when searching began: typing finds from there
    plFindKeep: bool          ## Enter stepped to a match: the field keeps the keyboard
    plScroll: float32
    plReveal: bool            ## scroll the selected entry into view
    plFollow: bool            ## as plReveal, paging on when it lands on the bottom row
    plThumbFrom: (float32, float32)      ## pointer y and scroll when the thumb drag began
    plBarLift: float32        ## scroll bar's eased hover: 0 thin and grey, 1 wide and lit
    plBarAt: float            ## when plBarLift last eased
    prober: Prober            ## created on the first sort that needs it
    mediaInfo: Table[string, MediaInfo]  ## probe results, for columns and sorting
    plColumnFrom: tuple[index: int, x: float32, moved: bool]  ## the header pressed, while "plcolumn" is active
    plRowFrom: tuple[index: int, y: float32, moved, reselect: bool, at: float]  ## while "plrow" is active: the row pressed, the pointer's y, whether it left the press, whether a click without a drag selects only that row, and when the list last auto-scrolled
    plWidthFrom: ColumnDrag   ## while "plwidth" is active
    plCellsShown, libCellsShown: seq[(Rect, PlaylistField)]  ## the columns last drawn (celldump)
    plOverEdge: bool          ## the pointer is on a column header's resizable edge
    plDurSeconds: bool        ## the Duration column in plain seconds: nothing lasts over a minute
    plLines: seq[int32]       ## with groups shown, the rows drawn: entries (>= 0) under their
                              ## groups' headers (-(g + 1), plGroups); empty without
    plLineOf: seq[int32]      ## and each entry's place in plLines
    plGroups: seq[tuple[label: string, first, count: int]]  ## runs of entries reading the same
    plGroupLabels: Table[string, tuple[key: (string, string, string, int, int, int), label: string]]
      ## each file's group text, and the tags it was made from
    plGroupPattern: string    ## the pattern plGroupLabels were made with
    fileSizes: Table[string, int64]      ## -1 for streams and unreadable files
    plResizeFrom: (float32, float32)     ## pointer x and width when the drag began
    plFile: string            ## the playlist file the playlist was loaded from or saved to, "" for a new one
    plFileList: seq[string]   ## the entries as last read from or written to plFile
    plFileWritable: bool      ## plFile can be written (it, or its folder when it's gone)
    plAutosaveAt: float       ## when the playlist was last checked for changes to autosave
    plAutosaveFailed: bool    ## the last autosave failed (said on screen once)
    plAutosaveAsk: bool       ## Save Playlist was asked for by ticking Autosave
    plOnline: bool            ## playlistOnline, as of the last autosave check
    library: LibIndex         ## the libraries' files, walked and read on threads (library.nim)
    libConfigured: seq[Library]  ## cfg.libraries as the index last took them
    libRows: seq[int32]       ## the files the Library panel lists (the index's), in order
    libRowsKey: string        ## what they were made from: search, library, sorting...
    libRowsMoving: string     ## and the index's state, as files and tags come in
    libRowsAt: float          ## when they were last made
    libRowsDrop: int          ## the index's dropGen they were made at (their indices hold until it moves)
    libView: seq[int32]       ## the panel's rows: files (the index's), and folder headers as -(group + 1)
    libGroups: seq[tuple[label, dir: string, count: int]]  ## those folders, with Group by Folder
    libDurSeconds: bool       ## the Duration column in plain seconds: nothing listed lasts over a minute
    libColumnFrom: tuple[index: int, x: float32, moved: bool]  ## the header pressed, while "libcolumn" is active
    libWidthFrom: ColumnDrag  ## while "libwidth" is active
    libCtxColumn: PlaylistField  ## the column header right-clicked
    libBase: seq[int32]       ## the libraries listed, sorted, before the search's other tags
    libBaseKey: string        ## what they were made from
    libSel: HashSet[string]   ## the selected files
    libAnchor: string         ## the file Shift+click selects from
    libCursor: string         ## the file last clicked or moved to
    libScroll: float32
    libCatScroll: float32
    libFocused: bool          ## the panel was clicked last: it takes its keys
    libArrows: bool           ## its list was clicked and the pointer stayed: Up/Down select
    libCatKeys: bool          ## its libraries' column was clicked or reached with Tab: Up/Down pick one, F2 renames
    libCatRect: Rect          ## that column, last frame
    libCatReveal: bool        ## scroll the library listed into view in it
    libRename: string         ## the library whose name is being typed over in it, "" none
    libRenameText: string
    libReveal: bool           ## scroll the cursor's row into view
    libListRect: Rect         ## the file rows, last frame
    libVisible: seq[int]      ## the files in view (the index's), whose tags are read first
    libOverEdge: bool         ## the pointer is on one of its resizing edges
    libSplitFrom: (float32, float32)  ## pointer y and height when its top edge's drag began
    libCatFrom: (float32, float32)    ## pointer x and width when its column edge's drag began
    libThumbFrom: (float32, float32)  ## pointer y and scroll when the thumb drag began
    libCatThumbFrom: (float32, float32)  ## the same, for the libraries' column's scroll bar
    libDrag: tuple[y: float32, moved: bool, row: int, reselect: bool]  ## while "librow" is active
    libCtx: LibCtx            ## what its right-click menu is about
    libCtxName: string        ## the library right-clicked ("" for All)
    libCtxFolder: string      ## and its folder right-clicked (lcFolder)
    libTrees: Table[string, FolderTree]  ## each library's folders, by its name
    libFoldFiles, libFoldTree: FoldAnim  ## a folder opening or closing in the files' list, in the tree
    libTreesKey, libTreesMoving: string  ## what they were made from: the libraries, the index
    libTreesAt: float
    libSuggest: int           ## the search suggestion highlighted
    libSuggestOff: bool       ## Escape put the suggestions away (until the search changes)
    libSuggestKeep: int = -1  ## >= 0: a suggestion was taken, the caret goes there; -2: just keep the field
    libSearchSeen: string     ## the search the library listed last followed
    libSearchSynced: bool     ## libSearchSeen is set
    libSuggestBox: Rect       ## where they hang, last frame
    libBusy: bool             ## something plays, as the workers were last told
    libBarSliding: bool       ## the bottom line's bar slides (how far the scan is isn't known)
    libBarDrawn: float        ## when it was last drawn
    libEta: tuple[kind: int, t0, p0, at: float, text: string]
      ## the bottom line's time left: what it's for (0: nothing, 1: the scan,
      ## 2: reading tags), when and how far that was first seen, when the text was made
    typesDlg: TypesDialog     ## Options > Libraries > Custom..., its window created on first use
    typesWin: Window
    typesSk: Silky
    typesUi: Ui
    typesBefore: tuple[kind: LibraryKind, exts: seq[string]]  ## the library's types when it opened
    optMenus: MenuSystem      ## the Options window's context menus (Libraries' folders, Media Cache's list)
    optMenuOpenedAt: float
    xf: VideoTransform
    subs: SubLayout
    subsKey: string           ## mpv subtitle placement last pushed
    osdFit: tuple[key: string, target, x, y: (int, int), subMarginX: int, unit: float, props: string]
    afterPlayback: AfterPlayback
    overlay: Overlay
    optionsDlg: OptionsDialog
    optWin: Window            ## Options dialog window, created on first use
    optSk: Silky              ## its own Silky: one tracks one window's input
    optUi: Ui
    atlasImg: Image
    atlas: SilkyAtlas
    cfgBefore: Config         ## config when Options opened, restored on Cancel
    settingsKey: string       ## player-facing settings last pushed to mpv
    rgKey: string             ## the ReplayGain settings last pushed to mpv
    rgRect: Rect              ## the controls' ReplayGain button, as last drawn
    coverSynced: bool         ## the cover settings below were pushed to mpv
    coverShown: bool          ## and what they were: Show Front Cover,
    fileCoverShown: bool      ## Show Front Cover (file)
    coverNames: string        ## Options' folder picture names
    positions: Positions      ## remembered playback positions
    subScales: SubScales      ## remembered subtitle sizes, per file
    subDelays: SubDelays      ## remembered subtitle delay shifts, per file
    bookmarks: Bookmarks      ## per-file bookmarks, shown on the seek bar
    bmPath, bmKey: string     ## the current file and its mediaKey, once known
    bmPending: string         ## the file whose mediaKey is being worked out
    renWin: Window            ## Edit Bookmark dialog, created on first use
    renSk: Silky
    renUi: Ui
    renPath: string           ## the bookmark being edited: its file and time
    renTime: float            ## its time now, moved as the Time field is left
    renOrigTime: float        ## its time when opened, restored on Cancel
    renText: string
    renTimeText: string       ## the Time field
    renPlaceholder: string    ## its default label, shown when renText is empty
    renOrigPos: float         ## playback position when opened, back to on Cancel
    renSeeked: bool           ## Preview moved playback since it opened
    jmpWin: Window            ## Play > Jump To..., created on first use
    jmpSk: Silky
    jmpUi: Ui
    jmpText: string           ## its Time field
    jmpBad: bool              ## what was typed isn't a time (shown till it's edited)
    embWin: Window            ## Embed as MKV Chapters confirmation, created on first use
    embSk: Silky
    embUi: Ui
    embPath: string           ## the file asked about, then the one being written
    embProc: Process          ## mkvpropedit writing its chapters
    embTmp: string            ## the chapters file mkvpropedit reads
    embClear: bool            ## clear the file's bookmarks once it's done
    embMode: EmbedMode
    cfmWin: Window            ## a Yes/Cancel question (Play button's Always), created on first use
    cfmSk: Silky
    cfmUi: Ui
    cfmText: string           ## what saying Yes means
    cfmQuestion: string       ## the question itself, under it
    cfmSize: IVec2            ## its size, fitted to the text (confirmLayout)
    cfmYes: proc ()           ## run on Yes
    upJob: UpJob              ## Check for Updates at work: the check, then getting the release
    thumb: ThumbJob           ## the YouTube link's thumbnail, for while no video track shows
    thumbTex: GLuint          ## it, uploaded
    thumbTexId: string        ## the video id thumbTex holds
    anim: AnimPic             ## the cover's frames, when it moves (GIF, APNG, WebP): drawn
                              ## over mpv's still first one (animOn)
    animKey: string           ## what it was read from (wantedAnim), read or not
    animOn: bool              ## it shows now
    animFrame: int            ## its frame due
    animNext: float           ## when the one after is
    animTex: GLuint           ## the frame, uploaded
    animTexFrame: int = -1    ## the frame animTex holds, -1 for none
    quickCovers: QuickCovers  ## quick covers saved, by file (Save Quick Cover)
    qcImage: string           ## the quick cover: a picture dropped or pasted on the file
                              ## playing while it showed none; "" for none
    qcTrack: string           ## the file mpv shows for it: the picture, or for an
                              ## animated WebP (FFmpeg can't read one) its first frame
    qcFor: string             ## the file playing it's on
    qcPrevVid: string         ## the video track before it ("no" for none): back when hidden
    qcHooked: tuple[path, image, track: string]  ## the saved one last added as a file opened
    qcTex: GLuint             ## the quick cover as mpv shows it (screenshotRaw): drawn at once
    qcTexSize: IVec2          ## on Show Quick Cover, while mpv sets the picture up again
    qcSnapConfigs: int = -1   ## taking it: the player's videoConfigs when asked (-1: not asked)
    qcSnapDue: float          ## when it's taken (the picture up a moment), 0 until known
    qcSnapAsked: float        ## when it was asked for
    qcBridge: bool            ## drawing qcTex until mpv shows the quick cover again
    qcBridgeConfigs: int      ## the player's videoConfigs then
    qcBridgeAt, qcBridgeEnd: float  ## when it started, and ends (0 until mpv's is up)
    animStash: tuple[key: string, pic: AnimPic]  ## a hidden quick cover's frames, kept
    qcSeen: bool              ## its track has been in the player's track list
    qcSetAt: float            ## when it was put on
    chart: TrackerChart       ## the tracker module's chart, in the video frame
    chartDrawn: float         ## when it was last drawn, to pace its scrolling
    chartT: float             ## the song's time it was last drawn at
    chartBefore: bool         ## the file before showed the chart (see chartHeld)
    heldSide: SideTags        ## the .m2c of the file whose chart is held
    heldSideFor: string
    avs: AvsView              ## the visualizer, for sound without a picture (nil until shown)
    avsArea: Vec2             ## the frame's size it last drew at, in pixels
    soundBefore: bool         ## the file before was sound without a picture (see soundOnly)
    moduleFor: string         ## the path isModule was checked for
    midiFont: string          ## the SoundFont the open MIDI file plays with
    midiError: string         ## why the MIDI file at midiErrorFor didn't play
    midiErrorFor: string
    moduleIs: bool
    tkOpen: bool              ## the tracker button's panel is shown
    tkButton: Rect            ## the tracker button, where the panel opens from
    tkPanel: Rect             ## the panel, as last drawn
    tkTried: string           ## the module last switched to a stream (or failed to)
    tkWas: bool               ## a module stream played: opened anew, it's tried again
    tkFactor: float           ## the pitch factor the module streams have
    tkCorrection: bool        ## audio-pitch-correction as set (true: mpv's default)
    board: BoardJob           ## the YouTube link's seek bar previews, fetched in the background
    upMode: UpdateMode
    upMsg: string             ## the Check for Updates window's text when it failed
    upWin: Window             ## the Check for Updates window, created on first use
    upSk: Silky
    upUi: Ui
    upRestart: bool           ## restarting into the update: the state is saved for it
    rdRestart: string         ## restarting onto the other renderer, "cpu" or "gpu" (gpumem),
                              ## the state saved for it as for an update
    rdForNow: bool            ## on the CPU until the GPU has the memory again
    rdSince: float            ## since when the GPU's memory has been past the line (watchVram)
    rdCheckAt: float          ## when it's looked at next
    rdStart: float            ## when this run started rendering
    rdNote: string            ## what's said of the renderer once the file is open
    resume: ResumeState       ## the state from before restarting into an update,
    resuming: bool            ## brought back as its file opens
    embMsg: string            ## its text while installing or failed
    mkvJob: MkvJob            ## MKVToolNix being installed
    cmdDlg: CmdDialog         ## Commands window, its window created on first use
    cmdWin: Window
    cmdSk: Silky
    cmdUi: Ui
    commands: seq[CommandLine]  ## the Run menu's command lines
    runLog: seq[RunEntry]     ## command lines run, oldest first, with their output
    rlScroll: float32
    rlFollow: bool            ## keep the run log scrolled to its newest line
    rlResizeFrom: (float32, float32)     ## pointer y and height when the drag began
    rlThumbFrom: (float32, float32)      ## pointer y and scroll when the thumb drag began
    rlRows: seq[string]       ## the run log's rows as last drawn, for copying
    rlSelFrom, rlSelTo: (int, int)       ## selected text: (row, byte offset) where the drag began and where it is
    seDoc: SubDoc             ## the subtitle editor's subtitles
    seName: string            ## their name as shown: the file's, or the track's
    sePath: string            ## the file Save writes, "" until Save As gives one
    seKey: string             ## the track they were read from (seTrackKey), "" for none
    seMedia: string           ## the media file open then
    seDirty: bool             ## changed since read or saved
    seNote: string            ## why there's nothing to edit (picture subtitles...), or that they're being read
    seSel: int = -1           ## the line selected: the one the edit box edits
    seScroll: float32
    seReveal: bool            ## scroll the selected line into view
    seFocused: bool           ## clicked last: it takes its keys (arrows, Delete...)
    seRows: Rect              ## the grid's rows, as last drawn
    seUndo, seRedo: seq[SeSnap]
    seUndoKey: string         ## the field typed in (and its line) since the last undo step
    seEditLine: int = -1      ## the line whose cell is being typed in, -1 for none
    seEditCol: string         ## that cell's column (Start, End, Duration, Style, Actor, Text)
    seEditBuf: string         ## what's typed in it
    seEditOrig: SubLine       ## the line before, for Escape
    seEditSnapped: bool       ## the typing made an undo step
    seEditWasDirty: bool      ## there were unsaved changes before
    seEditKey: string         ## a key that ends the typing (esc, tab, backtab, up, down)
    seFind, seReplace: string ## the search bar's fields
    seFindKeep: bool          ## Enter stepped to a match: the field keeps the keyboard
    sePreview: string         ## the working copy mpv shows the edits from
    sePreviewId: int          ## its track, 0 for none
    sePreviewDue: float       ## when to write it again (0: up to date)
    seExtract: Process        ## ffmpeg copying an embedded track out
    seExtractOut: string      ## to this file
    seExtractFmt: SubFormat   ## in this format
    seResizeFrom: (float32, float32)  ## pointer y and height when the drag began
    seThumbFrom: (float32, float32)   ## pointer y and scroll when the thumb drag began
    seQuitOk: bool            ## closing without saving them was confirmed
    pickDlg: PickDialog       ## Run window: timestamps and values for a run
    extRun: CommandLine       ## the command line whose external files are asked for
    extQueue: seq[string]     ## its external-file cards still to ask about
    extPicks: Table[string, string]  ## the files chosen so far, by card name
    pickWin: Window
    pickGrabbing: bool        ## the Run window shows the closed hand of a file drag
    pickDropped: seq[string]  ## files dropped on the Run window, added next frame
    pickDropAt: Vec2          ## where (UI units)
    pickSk: Silky
    pickUi: Ui
    rectEdit: RectEdit        ## a Run window rectangle being drawn over the video
    rectBefore: seq[string]   ## the Run window's values when it began, for Escape
    resumedAt: float          ## start time of the file being loaded, else 0
    savedPos: float           ## playback position last written to positions.json
    positionsAt: Time         ## positions.json's time when last read, to see other players' saves
    forgotPath: string        ## the file playing, its time forgotten: not remembered until opened again
    savedCfg: string          ## config.json as last written by autosave
    autosaveAt: float         ## when the remembered state was last checked
    instance: InstanceServer  ## receives files from later launches
    shielded: bool            ## the shield button: later launches don't hand
                              ## their files here (off in every new player)
    instanceRetry: float      ## when listening for later launches was last tried
    outsideAt: float          ## when files last came from the file manager (or a later launch)
    outsideFiles: seq[string] ## the playlist they made, while more may join it
    outsideTab: int           ## its playlist's id
    scripted: bool            ## run by a debug script: never shares files
    peers: PeerNet            ## other players, for Synchronize
    syncMaster: int           ## pid of our group's master, 0 when not synchronized
    syncMembers: seq[int]     ## the group, master included
    syncQuiet: bool           ## acting on a peer's command (or on our own EOF):
                              ## don't repeat it to the group
    followOffset: float       ## Synchronize > Properties, as a slave: how far ahead of the master, behind when negative
    followLoop: bool          ## as a slave: loop on our own until the master ends
    clock: MasterClock        ## as a slave: where the master is
    clockHeldUntil: float     ## a playback action is in flight: no ticks out (master)
                              ## or in (slave) until then
    tickAt, tickT: float      ## master: when the last tick went out, and its time
    followRunning: bool       ## slave: following has the file playing
    followSought: float       ## slave: time following last sought to while held, NaN when none
    followFixAt: float        ## slave: when following last corrected the playing file
    followLoopSet: string     ## slave: loop-file as following last set it
    followAbSet: string       ## slave: ab-loop-a/b as following last set them
    followAb: tuple[a, b: float]  ## slave: that loop, b = 0 when none
    followPrevT: float        ## slave: following's last target time
    followWrapped: bool       ## slave: the master looped, our file must jump back
    followSettleAt: float     ## slave: drift is played off from then on (after a loop)
    eqWin: Window             ## the Equalizer window, created on first use; shown
    eqSk: Silky               ## alongside the player, not over it
    eqUi: Ui
    eqPos: IVec2              ## where it was when last hidden, outer top-left
    equalizers: Equalizers    ## equalizers saved for media files
    eqUnsaved: string         ## the file whose saved equalizer changed, key
    eqChangedAt: float        ## when the equalizer last changed
    eqDragging: bool          ## a drag across its sliders, at this band and gain
    eqDragAt: (int, float)
    eqTipBand: int            ## a band moved by key or wheel: its value shown
    eqTipUntil: float         ## until then
    syncDlg: SyncDialog       ## Synchronize > Properties, its window created on first use
    syncWin: Window
    syncSk: Silky
    syncUi: Ui
    tagDlg: TagDialog         ## the playlist's Properties, its window created on first use
    avsDlg: AvsDialog         ## Visualizer > Visualizers..., a window of its own
    avsWin: Window            ## shown beside the player, not over it (like the Equalizer)
    avsMenus: MenuSystem      ## its context menus (popups of their own, like the main ones)
    avsMenuOpenedAt: float
    avsCycleId: string        ## Cycle Presets: the preset playing when last looked,
    avsCycleClock: float      ## seconds it has played since (not paused, shown),
    avsCycleTick: float       ## counted from here,
    avsCycleSong: string      ## and the song it showed for last
    avsShuffled: seq[string]  ## Shuffle: the presets played this round
    avsSeen: string           ## Previous / Next: the preset shown when last looked,
    avsBack: seq[string]      ## the ones shown before it (oldest first), however they came,
    avsForward: seq[string]   ## and the ones Previous went back from (latest last)
    avsSk: Silky
    avsUi: Ui
    tagWin: Window
    tagSk: Silky
    tagUi: Ui
    ytJob: YtJob              ## yt-dlp at work: a check, update or install
    ytUrl: string             ## the link it works for
    ytWatch: bool             ## the link being opened goes to yt-dlp if it fails
    ytCurrent, ytLatest: string  ## yt-dlp's versions, installed and released
    ytError: string           ## why the link couldn't be opened
    ytTries: int              ## the link's stream tried again this many times
    ytCookies: Table[string, string]  ## links that asked to sign in: the browser
                              ## whose cookies yt-dlp signs in with (cookieBrowsers)
    ytCookieTried: seq[string]  ## the browsers tried on the link being opened
    streamArgs: tuple[url: string, start: float, opts: string]
    streamPos: float          ## where the link's stream last played, to go on from
    stallAt: float            ## when the stream started waiting for data without
                              ## getting any (0: it isn't), and how much it had then
    stallAhead: float
    dropTries: int            ## the dropped stream reopened this many times
                              ## the link last streamed, to try again with
    stopOnLoad: bool          ## Stop, once the link loads (going online stopped)
    afterCurrent: AfterCurrent  ## Stop or Pause after current, for this session
    pauseOnLoad: bool         ## the file opening came after Pause after current: it waits paused
    saved: SaveIndex          ## links kept on disk as they streamed (websave)
    webInfoAt: float          ## when Options > Playback > Media Cache's list was last read
    rec: Seg                  ## the stream being saved: its file and what it holds
    recUrl: string            ## its link; "" while none is
    recRanges: int            ## mpv's cache ranges as it started
    recWritten: float         ## rec.stop as last written to the index
    ytSubs: YtJob             ## a saved link's subtitles being downloaded
    saveJob: SaveJob          ## File > Save, while saving
    rgJob: RgJob              ## the playlist's ReplayGain > Analyze and Apply ..., while measuring
    rgShown: int              ## its percent as the status bar last drew it
    rgOpenTagged: string      ## the open file, when it tagged it: opened again at the end
    saveSrc: string           ## the file or link File > Save asked where to save
    ytRetry: string           ## a link to open again at ytRetryAt
    ytRetryAt: float
    ytRetryNet: bool          ## ytRetry is a dropped stream's: opened once the
                              ## network answers (netUp), never while it doesn't
    netProbe: NetProbe        ## asking the stream's host whether the network's there
    netProbeAt: float         ## when the next probe may start
    netUp: int                ## what the last probe found: 1 up, -1 down, 0 not known
    netWasDown: bool          ## a probe found no network since the stream last played
    netBackAt: float          ## when a probe found it back after that (0: it isn't)
    ytHooked: string          ## the yt-dlp mpv opens links with, "" until there is one
    ytCaps: YtJob             ## the open link's automatic captions being looked up
    ytCaptions: Table[string, seq[tuple[url, title, lang: string]]]  ## and found, by link
    ytStyling: StyledJob      ## the link's styled subtitles being fetched
    ytStyled: Table[string, seq[StyledTrack]]  ## and made into ASS, by link
    ytQualities: Table[string, tuple[video, audio: seq[Quality]]]  ## a link's formats, found alike
    ytBoards: Table[string, Storyboard]  ## a link's storyboard, found alike
    ytLang: Table[string, string]  ## a link's dub picked in Audio Track (not its own language)
    ytPick: Table[string, tuple[video, audio: string]]  ## formats picked in the quality
                              ## menu, by link ("": as Options > Online picks)
    qualityRect: Rect         ## the controls' quality button, as last drawn
    playFormat: Table[string, string]  ## format ids playing, by link (its stream's,
                              ## or its saved part's); "" unknown
    ytAuto: Table[string, string]  ## format ids Options > Online's choice came to, by link
    ytAutoParts: Table[string, tuple[video, audio: string]]  ## its video and audio
                              ## apart, each as it last played (autoParts)
    qualitySwitch: bool       ## the link opens again in another quality
    linkTracks: tuple[url: string, opts: seq[string]]  ## trackOpts' last, for
                              ## when the link opens again before showing its tracks
    holding: bool             ## the frame before it stays up until the new one's first
    heldTarget: VideoTarget   ## that frame
    heldCorners: array[4, Vec2]  ## where it was drawn
    heldPath: string
    heldSince: float
    heldFresh: bool           ## a frame of the new stream came since it opened
    videoCorners: array[4, Vec2]  ## where the video was last drawn
    ytList: YtJob             ## a YouTube playlist's videos being listed (listYoutube)
    ytListUsed: int           ## the ones in the playlist so far
    ytListLast: string        ## the entry the next ones go after; "" while they go
                              ## before the link's own video (or none plays yet)
    ytListed: HashSet[string] ## links whose playlists were listed
    ytInfo: YtJob             ## YouTube videos' durations and sizes being looked
                              ## up for the playlist's columns (infoNext)
    ytInfoLinks: seq[string]  ## the links it's looking up
    ytInfoTried: HashSet[string]  ## links looked up, found or not
    linkTitles: Table[string, string]  ## links' titles, for the playlist's rows
    linkInfos: LinkInfos      ## links' metadata as the media cache keeps it
    linkInfosChanged: bool    ## not written yet (saveLinkInfos)
    linkInfosRead: HashSet[string]  ## playlist entries given theirs (readLinkInfos)
    ytMode: YtMode
    ytMsg: string             ## the yt-dlp window's text while busy or failed
    ytWin: Window             ## the yt-dlp window, created on first use
    ytSk: Silky
    ytUi: Ui
    props: seq[InfoSection]   ## File > Properties report
    propScroll: float32
    hintScroll: float32         ## status bar key hints' horizontal scroll
    hintScrollKey: string       ## the hints hintScroll belongs to
    propPageH: float32        ## height of its scrolling body, for Page Up / Down
    propThumbFrom: (float32, float32)    ## pointer y and scroll when the thumb drag began
    dialog: Dialog
    children: seq[Process]
    fullscreen: bool
    frameInset: IVec2         ## content minus frame top-left while decorated (for compact mode)
    ctxMenu: ContextMenu
    ctxShift: bool            ## Shift was held when the right button went down on the video
    # the command palette (F3)
    palText: string           ## what's typed; kept for the next time it opens
    palItems: seq[PaletteItem]  ## the commands found, best first, as last drawn
    palSel: int               ## the highlighted one, in palItems
    palSelKey: string         ## its key (paletteKey), to keep it as the list changes
    palScroll: int            ## first row shown
    palFollow: bool           ## scroll palSel into view (moved by the keyboard)
    palRows: int              ## rows shown, for Page Up / Down
    palPress: int             ## row a click began on, -1: none
    palTrail: seq[(string, int)]  ## the submenu open in it (PaletteItem.trail), @[]: the top
    palBack: seq[tuple[trail: seq[(string, int)], text: string]]  ## where opening submenus came from
    palTextNext: string       ## set after the field this frame (a key going back may edit it)
    palTextSet: bool
    palTrackBefore: Table[string, tuple[path: string, id: int]]  ## Disable Audio / Video:
                              ## the track each turned off ("aid"/"vid"), and in which file
    palCenter: bool           ## scroll palSel to the middle (a list opened on its current item)
    palAnchor: Vec2           ## the mouse when it opened: its top-left corner goes there
    palAvsList: bool          ## Change Visualizer's list is open: highlighting a preset plays it
    palAvsBefore: string      ## the preset playing when it opened, back on Esc
    palBuilding: bool         ## buildMenu runs for the palette (Open Recent lists every file kept)
    palAvsTypedAt: float      ## when the search last changed there (it plays a second later), 0: done
    # mouse interaction with the video frame
    videoPress: bool
    videoPressPos: Vec2
    videoClickAt: float       ## when a click on the video last played or paused it (a double-click's first click), 0: none
    movePress: bool           ## left button went down on an empty part that moves the window (dragWindowFrom)
    movePressPos: Vec2
    rotDrag: bool             ## Alt+Middle drag is turning the frame
    rotPivot: Vec2            ## window pixels the frame turns around
    rotStart: VideoTransform  ## transform when the drag began
    rotRef: float32           ## cursor angle around the pivot the turn counts from
    rotRefSet: bool
    rotPressPos: Vec2         ## window pixels where the press began
    panDrag: bool             ## Ctrl+Left drag is panning the zoomed frame
    chartPanDrag: bool        ## Ctrl+Left drag is panning the tracker chart
    chartPanLast: Vec2        ## the pointer when it last moved it (UI units)
    chartZoomNotches: float32 ## Ctrl+Wheel notches on the chart not yet a zoom step
    panFrom: Vec2             ## window pixels where the pan drag began
    panStart: Vec2            ## pan when the drag began
    # 360° video camera, degrees
    lookYaw, lookPitch: float32
    lookFov: float32 = SphereFov
    lookDragging: bool        ## a left drag is turning the camera
    lookLast: Vec2            ## pointer position the drag last turned from
    osdMsg: string            ## OSD message drawn by us over a 360° view
    osdUntil: float
    osdLast: string           ## the OSD message last shown, whichever draws it
    osdAt, osdEnds: float     ## when it was shown, and when it goes
    seenState: string         ## playState's text the last time stateOsd looked
    statusAway: bool          ## the status bar is out of sight (frame)
    osdLayer: OsdLayer        ## draws the OSD over the whole video frame
    osdFlag: bool             ## the OSD layer asked for a redraw
    osdApart: bool            ## the OSD is drawn by osdLayer now
    osdLayerSizes: string     ## osdSizes last pushed to osdLayer
    osdStatus: string         ## the layer's status line as last sent
    rotMoved: bool            ## past the click threshold; a click resets rotation
    lastMouse: Vec2
    lastMouseMove: float
    pointerShape: PointerShape
    # seek bar
    seekDragging: bool
    seekDragT: float
    seekRect: Rect            ## seek bar as last drawn
    seekSpan: float           ## seconds the seek bar's width stands for
    seekGrip: Rect            ## the waveform seek bar's top edge, while drawn
    seekResizeFrom: (float32, float32)   ## pointer y and the seek bar's height when that drag began
    wave: Wave                ## the seek bar's waveform, of waveKey's sound
    waveKey: string           ## the path and audio track it is of; "" none
    waveCache: seq[(string, Wave)]  ## waveforms decoded whole (a link's, in part), the latest last
    waveTried: seq[string]    ## a link's: stretches ("file@from") that decoded nothing
    waveNext: float           ## a link's: when to look for the next stretch, now() seconds
    waveAsked: bool           ## a link's: a stretch was asked for, not yet seen ended
    waveFollowSize: int64     ## a link's: the followed file's size when following it last ended
    waveRecGone: float        ## a link's: when the file followed was seen done being written
    padLen: float             ## the delay under way after a short file; 0 none
    padAt: float              ## when it began, or while held the seconds it has run
    padHeld: bool             ## paused during the delay
    ctxSeekT: float           ## seek bar time the context menu was opened at
    ctxBookmark: int          ## bookmark under the pointer then, else -1
    ctxColumn: PlaylistField  ## playlist column header right-clicked
    ctxOnMarker: bool         ## a chapter or bookmark was under the pointer then
    ctxMarkerT: float         ## and its time
    # A-B loop; marks last only for the current file
    loopA, loopB: float
    hasLoopA, hasLoopB: bool
    abLoop: bool
    pingPongOn: bool          ## a ping-pong loop as last applied
    loneLoopOn: bool          ## a lone entry's loop as last applied (loneLoop)
    ctxKind: tuple[cover, ownCover, visualizer, sphere: bool]  ## what the right-click
                              ## menu took the file for, once it was playing (buildMenu)
    pingPongLast: float       ## its position the pass before, for crossing A or B
    softDecode: bool          ## hwdec off: a ping-pong loop on, or playing in reverse
    selfTurnAfter: string     ## turnSelf backward once the seek or opening under way in this file is done
    tnState: TurnState        ## a seamless turn (turnTick)
    tnAt: float               ## its turning point, the file's time
    tnBack: bool              ## turning to play backward
    tnFrom: bool              ## the playing player's way (backward) as planned
    tnRunUp: float            ## the standby's run-up, media seconds (none at a file's end)
    tnCenter: float           ## the crossfade's middle: tnAt, unless no run-up
    tnUser: bool              ## the Play button's (else Ping-Pong's)
    tnInstant: bool           ## the Play button's with a picture: no run-up,
                              ## the standby takes over as soon as it's there
    tnOpens: bool             ## and had the file to open first
    tnJumps: int              ## the playing player's jumps as planned
    tnAsked: int              ## the standby's restarts when sent to its run-up
    tnSentAt: float           ## and when
    tnArmed: bool             ## the playing player's fade-out is in
    tnFadeLen: float          ## the crossfade's length, seconds
    tnExpect: float           ## how far off the standby is expected to be by then, s
    tnVideo: bool             ## the file has a picture (the standby starts otherwise)
    tnFormat: string          ## the decoded sound's sample format (Player.turnFormat)
    tnRate: int               ## and rate
    tnRolledAt: float         ## when the standby was set playing
    tnMeasureAt: float        ## when to measure how far off it is, 0: done
    tnPass: int               ## measurements taken
    tnOverAt: float           ## when it took over
    tnOld: Player             ## tnFading: the player taken over from
    tnFadeIn: Player          ## the player whose fade-in is still in af
    tnFadeInAt: float         ## its middle, the file's time
    tnFadeInLen: float        ## and length, seconds
    tnFadeInRestarts: int     ## its restarts before the fade's seek (Player.restarts)
    tnQueued: bool            ## the Play button again meanwhile: turns back after
    tnFailed: string          ## a file the standby couldn't open: turned the plain way
    tnPrep: float = 0.3       ## how long the standby takes to get to its run-up, learned
    tnSeekPrep: float = 0.3   ## how long the standby takes to seek a video there
                              ## (tnInstant), learned
    tnEdge: bool              ## Ping-Pong's turn at a file's end or start
    tnSmear: bool             ## the sound's filtered (not mirrored exactly): long crossfade
    tnDelays: array[8, float] = [0.02, 0.02, 0.02, 0.02, 0.02, 0.02, 0.02, 0.02]
                              ## how late the standby's sound comes once set
                              ## playing, media s, learned, by turnDelay's index
    plDir: int = 1            ## ping-pong playlist: the way it goes next
    reopening: bool           ## the file opens again (Player.reopen)
    sideFor: string           ## the file sideTags are of
    sideTags: SideTags        ## the playing file's .m2c (m2c), read once per file
    gapNext: GapNext          ## gapless: the entry queued in mpv (queueGapless)
    gapCheckAt: float         ## when to look at what comes next again
    adopting: bool            ## playIndex: mpv already plays the file (adoptGapless)
    reopenTracks: seq[Track]  ## its added tracks then, to add back
    reopenSel: seq[(string, int)]  ## and the tracks selected
    lastDragSeekAt: float
    dragSought: float         ## where the drag last sought
    dragExact: bool           ## and that seek was exact
    previewQuad: Rect
    showPreview: bool
    # window management
    onTopApplied: bool
    dialogWins: seq[Window]   ## every dialog window made, kept on top with the player
    screenInhibit: Inhibitor  # keeps the display on while video plays
    media: MediaControls      # the task bar's play/pause, previous and next
    mediaPollAt, mediaStateAt: float  # when to look at each next, see syncMediaControls
    globalKeys: GlobalKeys    # commands' keys that work while other programs have the keyboard
    heldKeys: seq[AddedKey]   # cfg.addedKeys as globalKeys holds them
    title: string
    hintsKey: string
    fitPending: bool
    # The side column (playlist/library) or the video frame taking a window
    # resize (see flexPanel).
    flexW: int32              ## the window's width (pixels) last frame, 0 before the first
    flexX: int32              ## and its left edge on screen then
    flexScale: float32        ## and the UI scaling then
    ownW: int32               ## the width Majestic itself asked the window for
    ownUntil: float           ## while that's on its way (resizes then don't flex)
    barsAt: float             ## when Ctrl+2 / Ctrl+Shift+2 last stepped (cycleBars)
    maxPanelW: float32        ## the side column's width while maximized (0: not
                              ## maximized; cfg.playlistWidth is the normal window's)
    flexFrom: float           ## cfg.playlistWidth before the last flex,
    flexAt: float             ## and when that was,
    flexFromW: float32        ## and the window's width (UI units) before it
    unmaxAt: float            ## when the window was last restored from maximized
    # render scheduling
    frameFlag, previewFlag: bool
    framePending: bool        ## mpv has a frame queued for frameDue
    frameDue: int64           ## mpv_get_time_ns when it should be shown
    renderNow: bool           ## render the queued frame this iteration
    dirtyUntil: float
    focusLostAt: float        ## when the window lost focus, else 0
    modSyncAt: float          ## when the focused window's modifiers were last checked
    menuOpenedAt: float       ## when the menus opened, else 0
    fakeMods: string          ## debug scripting: "ctrl", "alt+shift", ...
    inputPending: bool        ## button/key/scroll this iteration; Windy clears
                              ## those per pollEvents, so draw before the next
    videoRect: Rect
    script: Script
    shotPath: string
    dropped: seq[string]      ## paths/URLs from a drag and drop, one per file
    dropAt: Vec2              ## pointer position when the drop arrived
    plListRect: Rect          ## playlist rows area as last drawn (empty if hidden)
    plPanelRect: Rect         ## the whole playlist panel this frame (empty if hidden)
    videoClearRect: Rect      ## the video frame's part no panel or bar covers, this frame

proc setlocale(category: cint, locale: cstring): cstring {.importc, header: "<locale.h>".}
var LC_NUMERIC {.importc, header: "<locale.h>".}: cint

proc now(): float = epochTime()

proc moduleStreamed(a: App): bool =
  ## The open module plays through modstream, not FFmpeg.
  a.player.source.startsWith("mmpmod://")

proc isMidi(a: App): bool =
  ## A MIDI file is open, playing through FluidSynth (midistream).
  a.player.loaded and a.player.source.startsWith("mmpmidi://")

proc isModule(a: App): bool =
  ## A tracker module (MOD, XM, IT...) is open, read by libopenmpt.
  let p = a.player
  if not p.loaded or p.path.contains("://"): return false
  if a.moduleStreamed: return true
  if a.moduleFor != p.path:
    # Opening another file, mpv may still tell the last one's format (loaded
    # stays on meanwhile): the answer is kept for the path, so wait for it.
    if p.opening: return false
    let f = p.h.getStr("file-format")
    if f.len == 0: return false  # not known yet
    a.moduleFor = p.path
    a.moduleIs = f == "libopenmpt"
  a.moduleIs

proc trackerCustom(a: App): bool =
  ## The tracker button's settings differ from playing the module as it is.
  a.cfg.trackerPitch != 0 or not a.cfg.trackerStretch

proc trackerFactor(a: App): float =
  ## libopenmpt's pitch factor: the pitch shift, and with samples not
  ## stretched, the inverse of the speed, which mpv then resamples by (no
  ## pitch correction): samples sound as written while the tempo follows.
  result = pow(2.0, a.cfg.trackerPitch / 12)
  if not a.cfg.trackerStretch and a.player.speed > 0: result /= a.player.speed

proc streamModule(a: App): bool =
  ## Opens the module FFmpeg plays again as a module stream, where it is (its
  ## time, as it may have just been set); false if it can't be one.
  let p = a.player
  let url = modstream.prepare(p.path)
  if url.len == 0: return false
  a.tkFactor = a.trackerFactor
  setPitchFactor(a.tkFactor)
  p.source = url
  p.reopen(p.demux)
  true

proc syncTrackerAudio(a: App) =
  ## The open module's sound as the tracker button has it. FFmpeg plays a
  ## module until a setting differs; then it's opened again as a module
  ## stream where it is, and stays one.
  let p = a.player
  let streamed = a.moduleStreamed
  if streamed: a.tkWas = true
  elif a.tkWas: (a.tkWas, a.tkTried) = (false, "")
  let correction = not (streamed and not a.cfg.trackerStretch)
  if correction != a.tkCorrection:
    a.tkCorrection = correction
    p.h.setProp("audio-pitch-correction", correction)
  if not streamed and a.trackerCustom and a.isModule and p.duration > 0 and
     a.tkTried != p.path:
    a.tkTried = p.path
    discard a.streamModule()
    return
  if not streamed: return
  let f = a.trackerFactor
  if f == a.tkFactor: return
  setPitchFactor(f)
  # mpv has read ahead with the old factor: what's buffered goes for a fresh
  # read from where it plays, unless the change is a synchronized slave's
  # small nudge.
  let big = abs(f / a.tkFactor - 1) > 0.02
  a.tkFactor = f
  if big and p.loaded and not p.stopped: p.seek(p.timePos)

proc setTrackerPanel(a: App, open: bool) =
  ## Shows or hides the tracker button's panel; hidden, its field lets go.
  a.tkOpen = open
  if not open:
    a.tkPanel = Rect()
    if a.ui.focusId.startsWith("tk-"): a.ui.focusId = ""
  a.dirtyUntil = max(a.dirtyUntil, now() + 0.1)

proc chartShown(a: App): bool =
  a.cfg.showTrackerChart and a.chart != nil and a.chart.song != nil and
    a.chart.song.path == a.player.path and a.player.loaded and not a.player.stopped and
    not a.player.hasVideo and a.chart.song.marks.len > 0

proc thumbShown(a: App): bool

proc chartHeld(a: App): bool =
  ## The chart of the file before stays up, as last drawn, while the next
  ## file opens, until that one shows a chart of its own or turns out to have
  ## none (or a picture): no frame of the visualizer between two songs. A
  ## module's chart can only open once mpv has named the file's format. Not
  ## for a link, which has no chart and may take seconds to open.
  let c = a.chart
  let p = a.player
  a.chartBefore and a.cfg.showTrackerChart and c != nil and c.song != nil and
    c.song.path != p.path and c.song.marks.len > 0 and p.switching and
    not p.path.contains("://") and
    (p.loaded or p.opening) and not p.stopped and not p.hasVideo and not a.thumbShown

proc soundOnly(a: App): bool
proc avsShown(a: App): bool
proc avsStep(a: App, how: int)
proc noteAvs(a: App)
proc setAvsCycle(a: App, on: bool)
proc cycleAvs(a: App, shown: bool)
proc showAvsList(a: App)
proc addAvs(a: App, paths: seq[string])
proc avsRateMenu(a: App, m: MenuNode, ids: seq[string])

proc pollTracker(a: App) =
  ## Opens the module's chart, builds it a slice at a time, and paces the
  ## redraws that scroll it while it plays.
  let p = a.player
  let module = a.isModule
  a.syncTrackerAudio()
  if a.chart == nil: a.chart = TrackerChart()
  let c = a.chart
  if not p.switching: a.chartBefore = a.chartShown
  let held = a.chartHeld
  if not held: a.heldSideFor = ""
  elif a.heldSideFor != c.song.path:
    # Its .m2c as the chart was drawn with, the playing file's being the next one's.
    a.heldSideFor = c.song.path
    a.heldSide = if a.sideFor == c.song.path: a.sideTags else: readSide(c.song.path)
  if c.song != nil and (c.song.path != p.path or not p.loaded) and not held:
    c.close()
  if c.tried != p.path: c.tried = ""  # another file: this one may be opened again later
  let midi = a.isMidi
  if not (module or midi) or not a.cfg.showTrackerChart or p.stopped: return
  if (c.song == nil or c.song.path != p.path) and c.tried != p.path:
    c.tried = p.path
    let song = if midi: openMidiChart(openMidi(p.path), a.midiFont) else: openTracker(p.path)
    c.close()  # the one held for the file before
    c.song = song
    a.dirtyUntil = max(a.dirtyUntil, now() + 0.1)
  if c.song == nil or c.song.path != p.path: return
  if c.song.build(0.004): a.dirtyUntil = max(a.dirtyUntil, now() + 0.02)
  let t = now()
  if p.playing and t - a.chartDrawn >= 1 / 144:
    a.dirtyUntil = max(a.dirtyUntil, t + 0.001)

# --- small helpers ----------------------------------------------------------

proc ctrl(w: Window): bool = w.buttonDown[KeyLeftControl] or w.buttonDown[KeyRightControl]
proc shift(w: Window): bool = w.buttonDown[KeyLeftShift] or w.buttonDown[KeyRightShift]
proc alt(w: Window): bool = w.buttonDown[KeyLeftAlt] or w.buttonDown[KeyRightAlt]

proc updateOsdApart(a: App)

const OsdError = 8.0  ## seconds a failure stays up: time to read it, or screenshot it

proc ownOsd(a: App): bool =
  ## mpv draws the OSD into the picture, which a 360° view would warp onto
  ## the sphere (out of sight), and without one (audio, a link that didn't
  ## open) there's nothing to draw it in: the app shows the message instead.
  a.player.isSpherical or not a.player.hasVideo

proc osd(a: App, msg: string, secs = 1.5, redraw = true) =
  ## redraw false: no frames drawn just to take it away when it goes, for a
  ## message shown again before it does (stateOsd).
  a.updateOsdApart()  # the transform may have just changed
  (a.osdLast, a.osdAt) = (msg, now())
  a.osdEnds = a.osdAt + secs
  if a.ownOsd:
    if a.cfg.showOsd:
      a.osdMsg = msg
      a.osdUntil = now() + secs
      a.dirtyUntil = max(a.dirtyUntil, (if redraw: a.osdUntil else: now()) + 0.1)
  elif a.osdApart:
    a.osdLayer.h.commandAsync("show-text", msg, $int(secs * 1000))
  else:
    a.player.osd(msg, secs)

proc fileTitle(path: string): string =
  ## The file's name, a cue track's title, or a game audio file's song's.
  let t = path.cueTitle
  if t.len > 0: return t
  let s = path.subsongTitle
  if s.len > 0: s else: path.extractFilename

proc entryExists(path: string): bool =
  ## A playlist entry that still plays: a link, a file there, a cue track
  ## whose sheet and audio file are there, a song in a game audio file.
  path.contains("://") or fileExists(path) or path.cueEntryExists or vgm.entryExists(path)

proc seekBarH(a: App): float32 =
  ## The seek bar's height: taller with its waveform, as dragged by its top
  ## edge, never shorter than without it.
  if a.cfg.seekWaveform: max(SeekBarHeight, round(a.cfg.waveformHeight).float32)
  else: SeekBarHeight

proc bottomHeight(a: App): float32 =
  (if a.cfg.showSeekBar: a.seekBarH else: 0) +
  (if a.cfg.showControls: ControlsHeight else: 0) +
  (if a.cfg.showStatus: StatusHeight else: 0)

proc panelW(a: App): float32 =
  ## The side column's width as set, unrounded: the maximized window's while
  ## maximized, else the config's.
  max(PlaylistMinWidth, (if a.maxPanelW > 0: a.maxPanelW else: a.cfg.playlistWidth.float32))

proc playlistWidth(a: App): float32 =
  round(a.panelW)

proc flexedPanel(p, oldW, newW: float32): float32 =
  ## The side column's width p in a window oldW wide (UI units) once the
  ## window is newW wide. Whichever of it and the video frame is wider takes a
  ## wider window's room (the video frame on a tie); on a narrower one, the
  ## wider gives its width down to the other's, then both narrow alike (the
  ## roles swapping as they pass each other).
  let p = min(p, oldW)
  let v = oldW - p
  result =
    if newW >= oldW: (if p > v: p + newW - oldW else: p)
    elif p > v: max(newW - v, newW / 2)
    else: min(p, newW / 2)
  result = max(PlaylistMinWidth, result)

proc edgeFlexedPanel(p, oldW, newW: float32, rightEdge: bool): float32 =
  ## The side column's width p in a window oldW wide (UI units) once dragging
  ## one of its edges makes it newW wide. The right edge's drag goes to the
  ## side column next to it, the left edge's to the video frame; narrowing,
  ## once that one is at its narrowest (PlaylistMinWidth, or the half of
  ## MinWindow the column's grip leaves the video frame), the other narrows.
  let p = max(PlaylistMinWidth, min(p, oldW))
  let d = newW - oldW
  if rightEdge: return max(PlaylistMinWidth, p + d)
  if d >= 0: return p
  let v = oldW - p
  let videoGives = min(-d, max(0'f32, v - MinWindow.x.float32 / 2))
  max(PlaylistMinWidth, p + d + videoGives)

proc ownResize(a: App, size: IVec2) =
  ## Majestic resizes the window to size (pixels): the side column keeps its
  ## width while that arrives (see flexPanel).
  if size.x != a.window.size.x:
    a.ownW = size.x
    a.ownUntil = epochTime() + 1.0
  a.window.setClientSize(size)

proc runLogHeight(a: App): float32 =
  max(RunLogMinHeight, round(a.cfg.runLogHeight).float32)

proc subEditorHeight(a: App): float32 =
  max(SubEditorMinHeight, round(a.cfg.subEditorHeight).float32)

proc px(a: App, v: IVec2): IVec2 =
  ## UI units to window pixels (Options > Player > UI scaling).
  let s = a.sk.uiScale
  ivec2(int32(round(v.x.float32 * s)), int32(round(v.y.float32 * s)))

proc px(a: App, r: Rect): Rect =
  let s = a.sk.uiScale
  rect(r.x * s, r.y * s, r.w * s, r.h * s)

proc avsWinSize(a: App): IVec2 =
  ## The Visualizers window's size in UI units: as last resized, else AvsSize.
  let c = a.cfg
  if c.avsWindowW >= AvsMinSize.x and c.avsWindowH >= AvsMinSize.y:
    ivec2(c.avsWindowW.int32, c.avsWindowH.int32)
  else: AvsSize

proc rememberAvsWinSize(a: App): bool =
  ## Keeps the open Visualizers window's size in the config for next time,
  ## in UI units; true when it changed (the config is left to be saved).
  if a.avsWin == nil or not a.avsWin.visible: return
  let s = a.avsWin.size.vec2 / a.sk.uiScale
  let (w, h) = (int(round(s.x)), int(round(s.y)))
  if w < AvsMinSize.x or h < AvsMinSize.y or a.avsWinSize == ivec2(w.int32, h.int32): return
  (a.cfg.avsWindowW, a.cfg.avsWindowH) = (w, h)
  true

proc minWindow(a: App): IVec2 =
  if a.cfg.compactMode: MinCompactWindow else: a.px(MinWindow)

proc menuBarHeight(a: App): float32 =
  ## Height of the menu bar as laid out: none in full screen or compact mode.
  if a.fullscreen or a.cfg.compactMode: 0 else: MenuBarHeight

proc sideShown(a: App): bool =
  ## The column right of the video is shown: the playlist, the library or both.
  a.cfg.showPlaylist or a.cfg.showLibrary

proc setPanelWidth(a: App, w: float32) =
  ## The side column made w wide (by hand). Maximized, the normal window's
  ## width in the config becomes what restoring the window would make of it.
  if a.maxPanelW > 0:
    a.maxPanelW = w
    if a.cfg.windowW > 0:
      let s = a.sk.uiScale
      a.cfg.playlistWidth = flexedPanel(w, a.window.size.x.float32 / s, a.cfg.windowW.float32 / s)
  else: a.cfg.playlistWidth = w

proc flexPanel(a: App) =
  ## Each frame: a change in the window's width Majestic didn't ask for goes
  ## to the side column or the video frame. Dragging the window's right edge
  ## (its left edge staying put), to the side column; its left edge, to the
  ## video frame (edgeFlexedPanel); with Shift held, the other way around.
  ## Any other (maximizing, tiling), to whichever is wider (flexedPanel).
  ## Maximized, the side column's width is kept apart (maxPanelW), so the
  ## config keeps the normal window's.
  if a.fullscreen or a.window.minimized: return
  let w = a.window.size.x
  if w <= 0: return
  let x = a.window.pos.x
  let s = a.sk.uiScale
  let t = epochTime()
  if a.window.maximized:
    if a.maxPanelW <= 0:
      a.maxPanelW = a.panelW
      # The window's width came a moment before it said it's maximized: the
      # config gets back the normal window's, and the maximized window the
      # width a resize that isn't an edge's drag gives it.
      if t - a.flexAt < 0.5 and w == a.flexW:
        a.cfg.playlistWidth = a.flexFrom
        a.maxPanelW = flexedPanel(max(PlaylistMinWidth, a.flexFrom), a.flexFromW, w.float32 / s)
  elif a.maxPanelW > 0:
    a.cfg.playlistWidth = a.maxPanelW
    a.maxPanelW = 0
    a.unmaxAt = t
  if a.flexW > 0 and w != a.flexW:
    let own = t < a.ownUntil
    if own and w == a.ownW: a.ownUntil = 0
    if not own and s == a.flexScale and a.sideShown:
      let (oldW, newW) = (a.flexW.float32 / s, w.float32 / s)
      let leftStays = x == a.flexX
      let rightStays = x + w == a.flexX + a.flexW
      let p =
        if a.window.maximized or t - a.unmaxAt < 0.5 or leftStays == rightStays:
          flexedPanel(a.panelW, oldW, newW)
        else:
          # Shift swaps the edges' roles: the right edge's drag goes to the
          # video frame, the left edge's to the side column.
          edgeFlexedPanel(a.panelW, oldW, newW, rightEdge = leftStays xor shiftHeld())
      if a.maxPanelW > 0: a.maxPanelW = p
      else:
        (a.flexFrom, a.flexAt, a.flexFromW) = (a.cfg.playlistWidth, t, oldW)
        a.cfg.playlistWidth = p
  (a.flexW, a.flexX, a.flexScale) = (w, x, s)

proc chromeSize(a: App): IVec2 =
  ## Window space not used by the video frame (windowed mode), in pixels.
  let menuH = if a.cfg.compactMode: 0'f32 else: MenuBarHeight
  a.px(ivec2(int32(if a.sideShown: a.playlistWidth else: 0),
        int32(menuH + a.bottomHeight + (if a.cfg.showRunLog: a.runLogHeight else: 0) +
          (if a.cfg.showSubEditor: a.subEditorHeight else: 0))))

proc naturalSize(a: App): Vec2 =
  var w = a.player.videoW.float32
  let h = a.player.videoH.float32
  let parts = a.cfg.aspectOverride.split(':')
  if parts.len == 2 and h > 0:
    try: w = h * parseFloat(parts[0]) / parseFloat(parts[1])
    except ValueError: discard
  vec2(w, h)

proc videoAspect(a: App): float =
  let n = a.naturalSize
  if n.y > 0: n.x / n.y else: 0

# --- atlas & UI scaling ----------------------------------------------------

proc glyphSet(): seq[string] =
  result = AsciiGlyphs
  for cp in 0xA0 .. 0x17F: result.add $Rune(cp)
  for cp in 0x400 .. 0x45F: result.add $Rune(cp)  # Cyrillic; other scripts: glyphcache
  for s in ["…", "–", "—", "•", "‘", "’", "“", "”", "→", "←", "×", "°", "·", "▸", "›", "‹"]:
    result.add s

proc buildAtlas(scale: float32): (Image, SilkyAtlas) =
  ## Fonts and icons rasterized at scale (Silky draws them at their UI size).
  let fontPath = getTempDir() / "majestic-media-player-font.ttf"
  if not fileExists(fontPath) or getFileSize(fontPath) != FontData.len:
    writeFile(fontPath, FontData)
  let b = newAtlasBuilder(2048, 2)
  let glyphs = glyphSet()
  proc px(size: int): int = int(round(size.float32 * scale))
  b.addFont(fontPath, FontMain, 15 * scale, glyphs)
  b.addFont(fontPath, FontSmall, 13 * scale, glyphs)
  b.addFont(fontPath, FontTitle, 20 * scale, glyphs)
  let monoPath = getTempDir() / "majestic-media-player-mono.ttf"
  if not fileExists(monoPath) or getFileSize(monoPath) != MonoFontData.len:
    writeFile(monoPath, MonoFontData)
  for i, size in MonoSizes:
    b.addFont(monoPath, monoFont(i), size.float32 * scale, AsciiGlyphs)
  b.addIcons(scale)
  discard b.addImage("crown96", renderIcon(crownPath, 24, px(96)))
  discard b.addImage("music96", renderIcon(musicPath, 24, px(96)))
  discard b.addImage("knob16", renderIcon("M12 4a8 8 0 1 0 0.001 0z", 24, px(16)))
  # Two half circles: one arc to a point a hair away from its start draws nothing.
  discard b.addImage("dot6", renderIcon("M0 12a12 12 0 1 0 24 0a12 12 0 1 0 -24 0z", 24, px(6)))
  initGlyphCache(b, fontPath, monoPath)
  (b.atlasImage, b.atlas)

# --- window management ------------------------------------------------------

proc playingSide(a: App): SideTags =
  ## The playing file's .m2c (m2c): read once per file, and again once
  ## Properties saved it (applyTags).
  if a.player.path != a.sideFor:
    a.sideFor = a.player.path
    a.sideTags = readSide(a.sideFor)
  a.sideTags

proc updateTitle(a: App) =
  let path = a.player.path
  var name = if a.cfg.titleFullPath: path else: path.fileTitle
  if a.cfg.titleUseMediaTitle and a.player.loaded:
    # A .m2c's title first; mpv falls back to the file name when the file
    # has no title tag.
    let side = a.playingSide
    let mt = if side.tags.getOrDefault("TITLE").len > 0: side.tags["TITLE"].join("; ")
             elif "TITLE" in side.cleared: ""  # its own hidden: the file name
             else: a.player.h.getStr("media-title")
    if mt.len > 0 and mt != path.fileTitle and mt != path: name = mt
  let t = if path.len > 0: name & " - " & AppName else: AppName
  if t != a.title:
    a.title = t
    a.window.title = t

proc updateAspectHints(a: App) =
  # Not on Windows, to resize freely as on KWin, which ignores the hint: Fit
  # letterboxes the video in whatever shape the window is given.
  let enforce = not defined(windows) and not a.fullscreen and a.cfg.preserveAspect and
    a.cfg.frameMode == fmFit and a.player.hasVideo and not a.player.stopped and
    not a.sideShown  # a drag of the right edge goes to the side column
  let aspect = if enforce: a.videoAspect else: 0.0
  let chrome = a.chromeSize
  let key = &"{aspect:.4f}/{chrome.x}/{chrome.y}"
  if key != a.hintsKey:
    a.hintsKey = key
    a.window.setAspectHints(aspect, chrome, a.minWindow)

proc fitWindowToVideo(a: App) =
  ## Sizes the window so the video shows at its natural size, capped to 85%
  ## of the monitor.
  if a.fullscreen or a.window.maximized or not a.player.hasVideo: return
  let nat = a.naturalSize
  let chrome = a.chromeSize.vec2
  let mon = a.window.monitorSize.vec2
  let maxV = mon * 0.85 - chrome
  let s = min(1'f32, min(maxV.x / nat.x, maxV.y / nat.y))
  let v = vec2(round(nat.x * s), round(nat.y * s))
  var size = ivec2(int32(v.x + chrome.x), int32(v.y + chrome.y))
  size.x = max(size.x, a.minWindow.x)
  size.y = max(size.y, a.minWindow.y)
  a.ownResize(size)

proc resizeKeepingVideo(a: App, delta: IVec2) =
  ## Grows/shrinks the window by delta when chrome is toggled, so the video
  ## frame keeps its size. delta is in UI units.
  if a.fullscreen or a.window.maximized: return
  a.ownResize(a.window.size + a.px(delta))

proc setFullscreen(a: App, on: bool) =
  if on == a.fullscreen: return
  a.menus.close()
  a.fullscreen = on
  a.window.fullscreen = on
  a.hintsKey = ""
  # The window going back to its width isn't a resize to flex (flexW stays
  # the width it had, see flexPanel).
  if not on and a.flexW > 0: (a.ownW, a.ownUntil) = (a.flexW, epochTime() + 1.0)
  if on:
    a.window.setAspectHints(0, ivec2(0, 0), a.minWindow)
  elif a.cfg.compactMode:
    a.window.setDecorated(false)  # leaving full screen may restore the frame

proc cycleBars(a: App, dir: int) =
  ## Ctrl+2 / Ctrl+Shift+2: steps through the 8 show/hide combinations of
  ## the seek bar, controls and status bar. Forward counts down in binary
  ## (seek bar the high bit) from all three shown to none, so the status bar
  ## goes first; back counts up. After BarsCycleIdle seconds without a step,
  ## the next one returns to the default (all three shown) instead. The video
  ## keeps its size.
  const BarsCycleIdle = 3.0
  let cur = (if a.cfg.showSeekBar: 4 else: 0) or (if a.cfg.showControls: 2 else: 0) or
            (if a.cfg.showStatus: 1 else: 0)
  let t = now()
  let nxt = if cur != 7 and t - a.barsAt > BarsCycleIdle: 7 else: (cur - dir + 8) mod 8
  a.barsAt = t
  let before = a.bottomHeight
  a.cfg.showSeekBar = (nxt and 4) != 0
  a.cfg.showControls = (nxt and 2) != 0
  a.cfg.showStatus = (nxt and 1) != 0
  a.resizeKeepingVideo(ivec2(0, int32(a.bottomHeight - before)))
  var shown: seq[string]
  if a.cfg.showSeekBar: shown.add "Seek bar"
  if a.cfg.showControls: shown.add "Controls"
  if a.cfg.showStatus: shown.add "Status"
  a.osd(if shown.len > 0: shown.join(" + ") else: "No bars")

proc setCompact(a: App, on: bool) =
  ## Compact mode hides the window frame and the menu bar (the right-click
  ## menu still has every command). The video keeps its size and its place on
  ## screen.
  if on == a.cfg.compactMode: return
  a.menus.close()
  a.cfg.compactMode = on
  a.hintsKey = ""
  if a.fullscreen: return  # applied when leaving full screen
  let content = a.window.pos
  if on: a.frameInset = content - a.window.framePos
  a.window.setDecorated(not on)
  if a.window.maximized: return
  let menu = a.px(ivec2(0, int32(MenuBarHeight))).y
  let d = if on: menu else: -menu
  var size = a.window.size - ivec2(0, d)
  size.x = max(size.x, a.minWindow.x)
  size.y = max(size.y, a.minWindow.y)
  a.ownResize(size)
  let moved = content + ivec2(0, d)
  a.window.moveFrame(if on: moved else: moved - a.frameInset)

proc applyOnTop(a: App) =
  let want = case a.cfg.onTop
    of otDefault: false
    of otAlways: true
    of otWhilePlaying: a.player.playing
    of otWhilePlayingVideo: a.player.playing and a.player.hasRealVideo
  if want != a.onTopApplied:
    a.onTopApplied = want
    a.window.setAlwaysOnTop(want)
    for w in a.dialogWins: w.setDialogOnTop(want)

proc applyKeepAwake(a: App) =
  a.screenInhibit.set(a.cfg.keepDisplayOn and a.player.playing and a.player.hasRealVideo)

# --- synchronize ------------------------------------------------------------
# Synchronized players repeat each other's playback controls: whoever acts
# sends the action to every other member, each playing its own file. Times go
# out as absolute positions, clamped to each file's duration. The master (the
# player that started the group) owns the membership and keeps its playlist;
# the others' playlists are emptied and locked while synchronized.
#
# The others (slaves) follow the master's clock: times on the wire are the
# master's, and every action and the master's periodic ticks update a slave's
# view of that clock (MasterClock); `follow` then keeps its file where the
# clock says, offset (Synchronize > Properties) and looping included.

proc synced(a: App): bool = a.syncMaster != 0

proc isSyncMaster(a: App): bool = a.synced and a.syncMaster == a.peers.pid

proc isSlave(a: App): bool = a.synced and not a.isSyncMaster

proc masterNow(a: App): float =
  ## Slave: the master's time now, from its last known time and rate. Inside
  ## its loop it wraps from B back to A just as the master's player does.
  let c = a.clock
  let raw = c.t + (if c.playing: (now() - c.at) * c.speed else: 0.0)
  let len = c.loopB - c.loopA
  if len > 0 and c.t < c.loopB and raw >= c.loopB:
    c.loopA + floorMod(raw - c.loopB, len)
  elif c.dur > 0 and c.t <= c.dur: min(raw, c.dur)  # it stops at its end
  else: raw

proc baseSpeed(a: App): float =
  ## The playback rate as set: a slave's own is nudged to keep up (follow).
  if a.isSlave and a.clock.known: a.clock.speed else: a.player.speed

proc playlistLocked(a: App): bool = a.synced and not a.isSyncMaster

proc editLocked(a: App): bool =
  ## True (with a note on screen) when the playlist may not be edited here.
  if a.playlistLocked and not a.syncQuiet:
    a.osd("Playlist is locked: synchronized with another player")
    return true

template quietly(a: App, body: untyped) =
  let wasQuiet = a.syncQuiet
  a.syncQuiet = true
  try: body
  finally: a.syncQuiet = wasQuiet

proc syncSend(a: App, fields: varargs[string]) =
  ## Repeats a playback action on the other synchronized players.
  if a.syncQuiet or not a.synced: return
  a.clockHeldUntil = now() + 0.5
  for m in a.syncMembers:
    if m != a.peers.pid: a.peers.send(m, fields)

proc clockAction(a: App, f: openArray[string]) =
  ## Slave: a playback action of the group (master time) moves our view of
  ## the master's clock; following does the rest.
  template num(i: int): float =
    (try: parseFloat(f[i]) except ValueError, IndexDefect: 0.0)
  let c = addr a.clock
  c.t = a.masterNow
  c.at = now()
  case f[0]
  of "play":
    c.playing = true
    c.stopped = false
  of "pause":
    c.playing = false
    c.t = num(1)
  of "stop":
    c.playing = false
    c.stopped = true
    c.t = 0
  of "seek":
    c.t = max(num(1), 0)
    c.stopped = false
  of "speed": c.speed = num(1)
  of "frame":  # a frame step pauses, the master on the frame it names
    c.playing = false
    c.t = num(1)
    c.stopped = false
  else: discard

proc followTarget(a: App): tuple[t: float, run: bool] =
  ## Slave: where the master's clock puts our file, and whether it plays.
  ## Behind the master, it waits at its start until the master gets that far
  ## in, then goes along; past its end it loops on its own (Continue looping) or holds the
  ## last frame until the master loops.
  let dur = a.player.duration
  let rel = a.masterNow + a.followOffset
  if rel < 0: (0.0, false)
  elif rel < dur: (rel, a.clock.playing)
  # A master paused on our very end isn't past it: that would be our start.
  elif a.followLoop and (a.clock.playing or rel > dur): (floorMod(rel, dur), a.clock.playing)
  else: (dur, false)

proc stepTo(a: App, t: float)
proc stepPlayer(a: App, forward: bool)
proc atStepEdge(a: App, forward: bool): bool
proc stepTarget(a: App, forward: bool): float

proc slaveFrame(a: App, t: float) =
  ## Slave: the master stepped to time t, which pauses it. Our file goes to
  ## the frame that puts it on rather than stepping too, so it keeps its
  ## offset from the master, whatever the master's edges and our own allow.
  a.clockAction(["frame", $t])
  let p = a.player
  a.followRunning = false
  let (target, _) = a.followTarget
  a.followSought = target  # no seek back to where the step began
  if p.loaded:
    p.stopped = false
    p.keepAtEnd()
    if not p.paused: p.pause()
    a.stepTo(target)

proc slaveDo(a: App, fields: varargs[string]): bool =
  ## Slave: a playback control used here goes to the group, in master time,
  ## and drives our view of the master's clock. False when not a slave.
  if not a.isSlave or a.syncQuiet: return false
  a.syncSend(fields)
  a.clockAction(fields)
  true

proc clampTime(a: App, t: float): float =
  ## A group member's time on this player's (perhaps shorter) file.
  if a.player.duration > 0: clamp(t, 0, a.player.duration) else: max(t, 0)

# --- playback actions -------------------------------------------------------

proc loopReady(a: App): bool =
  a.hasLoopA and a.hasLoopB and a.loopB > a.loopA

proc playingCount(a: App): int

proc pingPongFile(a: App): bool =
  ## Repeat > Ping-Pong on a file repeating forever: back and forth through
  ## it. Not in a synchronize group, whose clock only runs forward.
  a.cfg.repeatPingPong and a.cfg.repeatForever and not a.synced and
    (a.cfg.repeatMode == rmFile or a.playingCount <= 1)

proc pingPongAb(a: App): bool =
  ## Repeat > Ping-Pong on the A-B loop: back and forth between A and B.
  a.cfg.repeatPingPong and a.abLoop and a.loopReady and not a.synced

proc backwardReady(a: App): bool =
  ## Files open as playing in reverse wants (DemuxMode): Ping-Pong, or the
  ## Play button's Enable reverse playback. Sound alone, read in mpv's core,
  ## turns around itself at once; a video reads ahead as ever, the standby
  ## playing it backward.
  a.cfg.repeatPingPong or a.cfg.reversePlayback

proc playingIndex(a: App): int
proc gaplessFile(path: string): bool

proc loneLoop(a: App): bool =
  ## Repeat Playlist on a playlist of one entry, the one playing, nothing
  ## queued: mpv loops the file itself, as with Repeat File, rather than it
  ## opening anew at each end (the picture going black, the right-click menu
  ## changing under the pointer, a stall: with a short animated picture,
  ## several times a second). Not for audio mpv goes on to by itself
  ## (gaplessTarget, with its short-file delay), nor a link, whose end may
  ## be its saved part's (handleEof).
  let p = a.player
  a.cfg.repeatForever and a.cfg.repeatMode == rmPlaylist and a.playingCount == 1 and
    a.playingIndex == 0 and a.queue.len == 0 and p.path.len > 0 and
    not p.path.contains("://") and not p.path.gaplessFile

proc fileLoops(a: App): bool =
  ## mpv loops the file playing: Repeat File, or a lone entry's (loneLoop).
  a.cfg.repeatForever and a.cfg.repeatMode == rmFile or a.loneLoop

proc applyLoop(a: App) =
  ## Repeat File (or a lone entry's repeat) has mpv loop the file itself,
  ## unless Stop or Pause after current waits on its end.
  a.loneLoopOn = a.loneLoop
  a.player.h.setProp("loop-file",
    if a.fileLoops and not a.pingPongFile and a.afterCurrent == acOff: "inf"
    else: "no")

proc keepLoneLoop(a: App) =
  ## The playlist or queue changed under a lone entry's loop (loneLoop):
  ## mpv loops the file, or lets it end, as that now wants. A slave follows
  ## the master's loop instead (follow).
  if a.loneLoop != a.loneLoopOn and not a.isSlave: a.applyLoop()

proc repeatOsd(a: App) =
  ## Names the repeat now set: what repeats, and whether it goes back and forth.
  if not a.cfg.repeatForever:
    a.osd("Repeat off")
    return
  var msg = "Repeat: " & (if a.cfg.repeatMode == rmFile: "File" else: "Playlist")
  if a.cfg.repeatPingPong: msg.add " (ping-pong)"
  a.osd(msg)

proc toggleRepeat(a: App) =
  ## Repeat > Enabled and the Controls menu's Repeat.
  a.cfg.repeatForever = not a.cfg.repeatForever
  a.applyLoop()
  a.repeatOsd()

proc toggleAfterCurrent(a: App, mode: AfterCurrent) =
  ## The Stop and Pause buttons' right-click menus: turning one on turns
  ## the other off.
  a.afterCurrent = if a.afterCurrent == mode: acOff else: mode
  a.applyLoop()
  let name = if mode == acStop: "Stop after current" else: "Pause after current"
  a.osd(name & (if a.afterCurrent == mode: ": on" else: ": off"))

proc afterCurrentKept(a: App): bool =
  ## "Preserve the above after current" for the mode on.
  case a.afterCurrent
  of acStop: a.cfg.stopAfterKeep
  of acPause: a.cfg.pauseAfterKeep
  of acOff: false

proc applyAbLoop(a: App) =
  a.sbPlayingB = NaN  # seamless loops: set again from this
  if a.isSlave:  # the master's loop rules; following sets it
    a.followAbSet = ""
    return
  let on = a.abLoop and a.loopReady and not a.pingPongAb
  for (prop, t) in [("ab-loop-a", a.loopA), ("ab-loop-b", a.loopB)]:
    if on: a.player.h.setProp(prop, t) else: a.player.h.setProp(prop, "no")

proc cycleLoop(a: App) =
  ## The loop button: off, then Repeat, then Loop A-B (when both marks are
  ## set), then back to off. Leaving the A-B loop keeps its marks.
  if a.abLoop and a.loopReady:
    a.abLoop = false
    a.cfg.repeatForever = false
  elif a.cfg.repeatForever:
    a.cfg.repeatForever = false
    if a.loopReady: a.abLoop = true
  else:
    a.cfg.repeatForever = true
  a.applyLoop()
  a.applyAbLoop()
  if a.abLoop and a.loopReady:
    var msg = "Loop A-B"
    if a.cfg.repeatPingPong: msg.add " (ping-pong)"
    a.osd(msg)
  else:
    a.repeatOsd()

proc clearLoopMarks(a: App) =
  a.hasLoopA = false
  a.hasLoopB = false
  a.abLoop = false
  a.applyAbLoop()

proc setLoopMark(a: App, isB: bool, t: float) =
  ## Sets mark A or B; marks placed out of order swap roles. Completing the
  ## pair starts the loop.
  let had = a.loopReady
  if isB: (a.loopB, a.hasLoopB) = (t, true)
  else: (a.loopA, a.hasLoopA) = (t, true)
  if a.hasLoopA and a.hasLoopB and a.loopA > a.loopB: swap(a.loopA, a.loopB)
  if a.loopReady and not had: a.abLoop = true
  a.applyAbLoop()
  a.osd((if isB: "Loop B: " else: "Loop A: ") & fmtTime(t, a.cfg.showMillis, a.player.duration))

proc unsetLoopMark(a: App, isB: bool) =
  ## Removes mark A or B, which also ends the loop.
  if isB: a.hasLoopB = false else: a.hasLoopA = false
  a.abLoop = false
  a.applyAbLoop()
  a.osd(if isB: "Loop B unset" else: "Loop A unset")

proc resumeMin(a: App): float =
  ## Remember time leaves out files this long or shorter (seconds), songs
  ## skimmed through; 0 for none.
  if a.cfg.rememberTimeLimit: a.cfg.rememberTimeMinutes.float * 60 else: 0.0

proc knownLength(a: App, path: string): float =
  ## The file's length as far as known without opening it, else 0.
  let p = a.player
  if p.loaded and p.path == path and p.duration > 0: return p.duration
  let m = a.mediaInfo.getOrDefault(path)
  if m.duration > 0: return m.duration
  if "://" in path:
    let (c, s) = (a.linkInfos.lookup(path), a.saved.lookup(path))
    return if c.duration > 0: c.duration else: s.duration
  if a.library != nil:
    let i = a.library.find(path)
    if i >= 0: return a.library.files[i].duration

proc rememberedTime(a: App, path: string, length = -1.0): float =
  ## Where the file opens with Remember time, 0 for its start: a time saved
  ## before Options left files of its length out counts for nothing.
  ## `length`: the file's, when the caller knows it.
  if not a.cfg.rememberTime: return 0
  result = a.positions.getOrDefault(path, 0.0)
  if result > 0:
    let d = if length > 0: length else: a.knownLength(path)
    if d > 0 and d <= a.resumeMin: result = 0

proc savePosition(a: App) =
  ## Remembers where the current file was left off; finished (or barely
  ## started) files are forgotten, as are files too short to remember.
  let p = a.player
  if not a.cfg.rememberTime or not p.loaded or p.path.len == 0 or p.duration <= 0: return
  a.savedPos = p.timePos
  # Reloaded first so positions other players remembered meanwhile survive.
  a.positions = loadPositions()
  if p.timePos > 5 and p.timePos < p.duration - 5 and not p.eofReached and p.path != a.forgotPath and
     p.duration > a.resumeMin:
    a.positions.remember(p.path, p.timePos)
  else:
    a.positions.del(p.path)
  a.positions.save()

proc hasRememberedTime(a: App, path: string, length = -1.0): bool =
  ## Opening the file resumes where it was left off: its playlist and
  ## Library rows show in pale red.
  a.rememberedTime(path, length) > 0

proc forgetTimes(a: App, paths: seq[string]) =
  ## Forgets where the files were left off, so they open from the start.
  ## The file playing is no longer remembered until it's opened again.
  if paths.len == 0: return
  a.positions = loadPositions()
  for path in paths:
    a.positions.del(path)
    if a.player.loaded and path == a.player.path: a.forgotPath = path
  a.positions.save()
  a.positionsAt = positionsStamp()
  a.osd(if paths.len == 1: "Forgot the remembered time"
        else: "Forgot the remembered times of " & $paths.len & " files")

proc forgetTimeItem(a: App, m: MenuNode, paths: seq[string]) =
  ## Forget Remembered Time, on top of a playlist or Library menu, for the
  ## files selected that have one: contextual (purple), a separator under it.
  let timed = paths.filterIt(a.hasRememberedTime(it))
  if timed.len == 0: return
  m.item("Forget Remembered Time" & (if timed.len > 1: &" ({timed.len} files)" else: ""),
    action = proc () = a.forgetTimes(timed))
  m.markContextual()  # about the files picked: purple, as such items are
  m.sep()

proc fileWritable(path: string): bool =
  ## Whether the file can be written: the file, or its folder when it's gone.
  if not fileExists(path):
    let dir = path.parentDir
    if not dirExists(dir): return false
    when defined(posix): return access(dir.cstring, W_OK) == 0
    else: return true
  when defined(posix): access(path.cstring, W_OK) == 0
  else:
    try: fpUserWrite in getFilePermissions(path) except OSError: false

proc bindPlaylist(a: App, path: string) =
  ## The playlist is now the one in this file ("" for a new playlist, kept in
  ## no file): Autosave writes its changes there.
  a.plFile = if path.len > 0: path.absolutePath else: ""
  a.plFileList = a.playlist
  a.plFileWritable = a.plFile.len > 0 and a.plFile.fileWritable
  a.plAutosaveFailed = false

proc playlistAutosaves(a: App): bool =
  a.plFile.len > 0 and a.plFile in a.cfg.playlistAutosave

proc listedLinks(a: App, entries: seq[string]): seq[string] =
  ## The YouTube links among entries fully listed: their videos are entries
  ## too, not to be added again next run.
  entries.filterIt(it in a.ytListed and not (a.ytList.running and a.ytList.url == it))

proc listedLinks(a: App): seq[string] = a.listedLinks(a.playlist)

proc savePlaylistStore(a: App)

proc rememberState(a: App) =
  ## Copies the state kept between runs (volume, window, pan/rotate/scale,
  ## playlist) into the config.
  a.cfg.volume = a.player.volume
  a.cfg.muted = a.player.muted
  a.cfg.transform = SavedTransform(panX: a.xf.pan.x, panY: a.xf.pan.y,
    rotation: a.xf.rotation, zoom: a.xf.zoom, scaleX: a.xf.scaleX, scaleY: a.xf.scaleY)
  if not a.fullscreen and not a.window.maximized and not a.window.minimized:
    let (pos, size) = (a.window.framePos, a.window.size)
    (a.cfg.windowX, a.cfg.windowY, a.cfg.windowW, a.cfg.windowH) =
      (pos.x.int, pos.y.int, size.x.int, size.y.int)
  discard a.rememberAvsWinSize()
  # The playlists go to playlists.json, all of them (Remember playlist is
  # about the Default one, at start); the config's playlist was older versions'.
  a.savePlaylistStore()
  (a.cfg.playlist, a.cfg.playlistIndex) = (newSeq[string](), -1)
  a.cfg.playlistTitles.clear()
  a.cfg.playlistListed.setLen 0
  a.cfg.playlistFile = ""
  discard a.cfg.reloadRecent()  # another player's changes
  proc titles(a: App): Table[string, string] =
    for r in a.cfg.recentFiles:
      let t = a.linkTitles.getOrDefault(r, a.cfg.recentTitles.getOrDefault(r))
      if t.len > 0: result[r] = t
  if a.titles != a.cfg.recentTitles:
    discard a.cfg.reloadRecent(force = true)  # on top of the latest list
    a.cfg.recentTitles = a.titles
    a.cfg.saveRecent()

proc autosave(a: App) =
  ## Saves the remembered state as it changes rather than only on exit, so
  ## a crash or a killed session loses at most a couple of seconds of it.
  let t = now()
  if t - a.autosaveAt < 2: return
  a.autosaveAt = t
  # Another player remembered or forgot a time: the rows' colors follow.
  let stamp = positionsStamp()
  if stamp != a.positionsAt:
    a.positionsAt = stamp
    a.positions = loadPositions()
  if a.player.loaded and abs(a.player.timePos - a.savedPos) >= 1:
    a.savePosition()
  # Options edits the config live until OK or Cancel; never persist those.
  if a.overlay == ovOptions: return
  a.cfg.reloadKeys()
  a.rememberState()
  let j = a.cfg.toJson
  if j != a.savedCfg:
    a.cfg.save()
    a.savedCfg = j

proc isWebLink(path: string): bool =
  let l = path.toLowerAscii
  l.startsWith("http://") or l.startsWith("https://")

proc quoted(s: string): string = &"%{s.len}%{s}"  ## a per-file option's value, taken as it is

const
  SavedMin = 5.0  ## a link's saved part plays when this much of it is left

proc linkStart(url: string): float =
  ## Where a link says to start (t=1645s, t=27m25s, start=1645...), else 0.
  try:
    let u = parseUri(url)
    for part in [u.query, u.anchor]:
      for (k, v) in decodeQuery(part):
        if k notin ["t", "start"]: continue
        var (num, total) = ("", 0.0)
        for c in v:
          if c in {'0' .. '9', '.'}: num.add c
          elif c in {'h', 'm', 's'} and num.len > 0:
            total += parseFloat(num) * (if c == 'h': 3600.0 elif c == 'm': 60.0 else: 1.0)
            num = ""
          else: return 0
        if num.len > 0: total += parseFloat(num)
        return total
  except UriParseError, ValueError: discard

proc streamOpts(a: App, url: string): seq[string] =
  ## A link's stream, once its subtitles are saved: those, not the yt-dlp
  ## hook's (the same, numbered alike in its saved part and the stream).
  let s = a.saved.lookup(url)
  if s.subsDone and s.subs.len > 0: result.add "sub-files=" & quoted(s.subs.join($PathSep))

proc ytdlRaw(a: App, url: string): string =
  ## The yt-dlp hook's options for a link (all of them: per file, they stand
  ## in for the player's): no subtitles once they're saved (streamOpts), and
  ## the browser it signs in with when it asked to.
  let subsDone = a.saved.lookup(url).subsDone
  let cookies = a.ytCookies.getOrDefault(url)
  if not subsDone and cookies.len == 0: return
  var raw = @["sub-langs=" & quoted(if subsDone: "none" else: YtdlSubLangs), "no-playlist="]
  if cookies.len > 0: raw.add "cookies-from-browser=" & quoted(cookies)
  "ytdl-raw-options=" & quoted(raw.join(","))

proc qualitiesOf(a: App, url: string): tuple[known: bool, video, audio: seq[Quality]] =
  ## The qualities a link offers: as found this time, else as saved with it.
  if url in a.ytQualities:
    let q = a.ytQualities[url]
    return (true, q.video, q.audio)
  let s = a.saved.lookup(url)
  if s.videoOffers.len > 0 or s.audioOffers.len > 0: (true, s.videoOffers, s.audioOffers)
  else: (false, newSeq[Quality](), newSeq[Quality]())

proc audioRows(a: App, url: string): seq[Quality] =
  ## The link's audio qualities in the language it plays in, as the quality
  ## menu lists them: its own unless a dub is picked (and still offered).
  let all = a.qualitiesOf(url).audio
  if all.len == 0: return
  let lang = a.ytLang.getOrDefault(url, all[0].lang)
  result = all.filterIt(it.lang == lang)
  if result.len == 0: result = all.filterIt(it.lang == all[0].lang)

proc chosen(a: App, url: string): tuple[video, audio: string] =
  ## What the quality menu has for the link, video and audio, each: a format
  ## id; "~<lock>" for a locked quality while its formats aren't known; "" for
  ## Auto. The menu's picks come first ("auto": Auto), then its locks: video
  ## by label, audio by rank (AudioRanks).
  let pick = a.ytPick.getOrDefault(url)
  let q = a.qualitiesOf(url)
  proc one(p, lock: string, list: seq[Quality], video: bool): string =
    if p == "auto": return ""
    if p.len > 0: return p
    if lock.len == 0 or lock == "auto": return ""
    if not video and lock notin AudioRanks: return ""  # an older exact lock
    if not q.known: return "~" & lock
    if video:
      for x in list:
        if sameQuality(lock, x.label): return x.id
      ""  # not offered: Auto
    else:
      let row = rankRow(lock, list.len)
      if row >= 0: list[row].id else: ""
  (one(pick.video, a.cfg.streamLockVideo, q.video, true),
   one(pick.audio, a.cfg.streamLockAudio, a.audioRows(url), false))

proc wants(a: App, url: string): tuple[video, audio: string] =
  ## What the link streams in (chosen). Auto's audio is left to Options >
  ## Online but for language: yt-dlp knows no dub was picked, and its "wa" is
  ## any language's, so those are found among the language's own.
  result = a.chosen(url)
  let rows = a.audioRows(url)
  if result.audio.len > 0 or rows.len == 0: return
  let small = a.cfg.streamSmallAudio or a.cfg.streamQuality == sqLowest
  if small and audioLanguages(a.qualitiesOf(url).audio).len > 1: result.audio = rows[^1].id
  elif url in a.ytLang: result.audio = rows[0].id

proc picked(a: App, url: string): bool =
  ## The link doesn't stream in Auto, Auto (a pick or a lock).
  let w = a.wants(url)
  w.video.len > 0 or w.audio.len > 0

proc autoParts(a: App, url: string): tuple[video, audio: string] =
  ## Auto's video and audio format ids for the link, as each last played; "" unknown.
  result = a.ytAutoParts.getOrDefault(url)
  let s = a.saved.lookup(url)
  if result.video.len == 0: result.video = s.autoVideo
  if result.audio.len == 0: result.audio = s.autoAudio
  let full = s.auto.split('+')
  if full.len == 2:
    if result.video.len == 0: result.video = full[0]
    if result.audio.len == 0: result.audio = full[1]

proc linkFormat(a: App, url: string): string =
  ## The format ids the link's stream comes in, as picked or locked (Auto's
  ## as it last came to); "" while unknown.
  let w = a.wants(url)
  if not a.picked(url): return a.ytAuto.getOrDefault(url, a.saved.lookup(url).auto)
  if w.video.startsWith("~") or w.audio.startsWith("~"): return ""
  if w.video.len == 0 and a.cfg.streamQuality == sqAudioOnly: return w.audio
  let auto = a.autoParts(url)
  let v = if w.video.len > 0: w.video else: auto.video
  let au = if w.audio.len > 0: w.audio else: auto.audio
  if v.len > 0 and au.len > 0: v & "+" & au else: ""

proc streamFormat(a: App, url: string): string =
  ## yt-dlp's -f for a link: the quality menu's picks and locks, else Options > Online's.
  let w = a.wants(url)
  pickSpec(a.cfg, w.video, w.audio)

proc entry(a: App, url: string): var Saved = a.saved.mgetOrPut(url.linkKey, Saved())

proc savedIn(a: App, url: string): Saved =
  ## What's saved of the link in the format it streams in (linkFormat).
  let f = a.linkFormat(url)
  result = a.saved.lookup(url).inFormat(f)
  if f.len == 0 and a.picked(url): result.segs.setLen 0  # not knowing which

proc withRaw(a: App, url, opts: string): string =
  ## opts, the yt-dlp hook's options and the format picked (streamFormat).
  let raw = "ytdl-format=" & quoted(a.streamFormat(url)) &
    (let r = a.ytdlRaw(url); if r.len > 0: "," & r else: "")
  if raw.len == 0: opts elif opts.len == 0: raw else: opts & "," & raw

proc savedFile(a: App, url: string): string =
  ## The media cache's file holding all of the link, in the quality saves
  ## download (saveFormat); "" when none does.
  if a.cfg.streamOnSave: a.savedIn(url).wholeFile else: a.saved.lookup(url).wholeFile

proc saveFormat(a: App, url: string): string =
  ## yt-dlp's -f for File > Save and command lines: as the link streams, or the best.
  if a.cfg.streamOnSave: a.streamFormat(url) else: "bv*+ba/b"

proc streamLink(a: App, url: string, start: float, opts: string) =
  ## Streams a link (mpv's yt-dlp hook), noting how, to try again should it fail.
  let args = a.withRaw(url, opts)  # first: opts may be streamArgs' own (a retry)
  a.ytWatch = true
  a.streamArgs = (url, start, opts)
  a.streamPos = start
  a.player.load(url, start, dmAhead, args)

proc playSaved(a: App, url: string, start: float, part: tuple[start, stop: float],
               extra: seq[string] = @[]) =
  ## Plays a link's saved `part` (savedIn) from `start`, the stream to go on
  ## past it; `extra`: more per-file options.
  a.entry(url).used = epochTime()
  let s = a.savedIn(url)
  s.indexAudio()
  a.playFormat[url] = a.linkFormat(url)
  var opts = extra
  if s.chapters.len > 0 and fileExists(s.chapters): opts.add "chapters-file=" & quoted(s.chapters)
  if s.subs.len > 0: opts.add "sub-files=" & quoted(s.subs.join($PathSep))
  if s.title.len > 0: opts.add "force-media-title=" & quoted(s.title)
  a.ytWatch = false
  a.handoffFailed = false
  let edl = s.timeline(part.start, part.stop)
  let sphere = if s.segs.len > 0: s.segs[0].sphere else: SphereInfo()
  if s.complete: a.player.load(url, start, dmAhead, opts.join(","), edl, sphere = sphere)
  else: a.player.load(url, start, dmAhead, opts.join(","), edl, part.start, part.stop, s.duration,
                      sphere)

proc handoffOff(a: App)

proc youtubeList(url: string): string =
  ## The playlist id of a YouTube link (playlist?list=, or a video's with
  ## &list=), "" for anything else.
  let u = try: url.parseUri except UriParseError: return ""
  if u.youtubeHost notin ["youtube.com", "youtu.be"]: return
  for (k, v) in u.query.decodeQuery:
    if k == "list": result = v
  if not result.allCharsInSet(Letters + Digits + {'-', '_'}): result = ""

proc showYtdlp(a: App, mode: YtMode, msg = "")

proc selectOnly(a: App, i: int) =
  a.plSelected = i
  a.plMarks.setLen 0

proc plSelection(a: App): seq[int] =
  ## The selected entries, in playlist order.
  if a.plSelected notin 0 ..< a.playlist.len: return
  if a.plMarks.len == 0: @[a.plSelected]
  else: a.plMarks.filterIt(it < a.playlist.len)

proc plIsSelected(a: App, i: int): bool =
  if a.plMarks.len == 0: i == a.plSelected else: a.plMarks.binarySearch(i) >= 0

# --- playlists (tabs) ---------------------------------------------------------

proc autosavePlaylist(a: App, force = false)
proc playIndex(a: App, i: int, start = -1.0)

proc stashTab(a: App) =
  ## The shown playlist's live fields go back into its tab, left empty.
  let t = addr a.tabs[a.tabView]
  t.entries = move a.playlist
  t.index = a.plIndex
  t.selected = a.plSelected
  t.marks = move a.plMarks
  t.scroll = a.plScroll
  t.reveal = a.plReveal
  t.follow = a.plFollow
  t.file = a.plFile
  t.fileList = move a.plFileList
  t.fileWritable = a.plFileWritable
  t.autosaveFailed = a.plAutosaveFailed
  t.online = a.plOnline
  t.dir = a.plDir

proc unstashTab(a: App, i: int) =
  ## Tab i's playlist into the live fields, as the one shown. Only the
  ## playing playlist has an entry playing.
  a.tabView = i
  let t = addr a.tabs[i]
  a.playlist = move t.entries
  a.plIndex = if i == a.tabPlaying: t.index else: -1
  a.plSelected = t.selected
  a.plMarks = move t.marks
  a.plScroll = t.scroll
  a.plReveal = t.reveal
  a.plFollow = t.follow
  a.plFile = t.file
  a.plFileList = move t.fileList
  a.plFileWritable = t.fileWritable
  a.plAutosaveFailed = t.autosaveFailed
  a.plOnline = t.online
  a.plDir = t.dir

template inTab(a: App, i: int, body: untyped) =
  ## Runs body on tab i's playlist as if it were shown (the playlist fields
  ## hold it), then shows the one that was; its Autosave sees the changes.
  block:
    let shownTab = a.tabView
    let target = i
    if target == shownTab:
      body
    elif target in 0 ..< a.tabs.len:
      a.stashTab()
      a.unstashTab(target)
      try:
        body
      finally:
        a.autosavePlaylist(force = true)
        a.stashTab()
        a.unstashTab(shownTab)

template inPlaying(a: App, body: untyped) =
  ## Body on the playing playlist: next, previous and the end of a file go
  ## on there, whichever is shown. With none playing, the one shown.
  a.inTab((if a.tabPlaying in 0 ..< a.tabs.len: a.tabPlaying else: a.tabView), body)

proc tabAt(a: App, id: int): int =
  ## The tab of the playlist with that id, -1 when it's gone.
  result = -1
  for i, t in a.tabs:
    if t.id == id: return i

proc shownId(a: App): int = a.tabs[a.tabView].id

proc tabEntries(a: App, i: int): seq[string] =
  ## A copy of playlist i's entries.
  if i == a.tabView: a.playlist else: a.tabs[i].entries

proc tabLen(a: App, i: int): int =
  if i == a.tabView: a.playlist.len else: a.tabs[i].entries.len

proc playingEntry(a: App): string =
  ## The playlist entry playing ("" for none), whichever playlist is shown.
  if a.tabPlaying == a.tabView:
    if a.plIndex in 0 ..< a.playlist.len: return a.playlist[a.plIndex]
  elif a.tabPlaying in 0 ..< a.tabs.len:
    let t = addr a.tabs[a.tabPlaying]
    if t.index in 0 ..< t.entries.len: return t.entries[t.index]

proc playingCount(a: App): int =
  ## Entries in the playing playlist (the shown one when none plays).
  if a.tabPlaying in 0 ..< a.tabs.len: a.tabLen(a.tabPlaying) else: a.playlist.len

proc playingIndex(a: App): int =
  ## The entry playing in it, -1 for none.
  if a.tabPlaying in 0 ..< a.tabs.len and a.tabPlaying != a.tabView: a.tabs[a.tabPlaying].index
  else: a.plIndex

proc claimPlaying(a: App) =
  ## The shown playlist plays from now on; the one that did has no entry playing.
  if a.tabPlaying != a.tabView and a.tabPlaying in 0 ..< a.tabs.len:
    a.tabs[a.tabPlaying].index = -1
  a.tabPlaying = a.tabView

proc undoPoint(a: App, label: string) =
  ## The shown playlist as it is, for Undo to bring back; called just
  ## before an edit. Redo's steps are gone.
  let t = addr a.tabs[a.tabView]
  t.undo.add UndoStep(label: label, entries: a.playlist, selected: a.plSelected, marks: a.plMarks)
  t.undo.trimUndo()
  t.redo.setLen 0

proc restoreStep(a: App, s: UndoStep) =
  ## The shown playlist as an undo step has it. The entry playing stays the
  ## playing one where it's still in the list.
  let playing = if a.plIndex in 0 ..< a.playlist.len: a.playlist[a.plIndex] else: ""
  let was = a.plIndex
  a.playlist = s.entries
  a.plIndex =
    if playing.len == 0: -1
    elif was in 0 ..< a.playlist.len and a.playlist[was] == playing: was
    else: a.playlist.find(playing)
  a.plSelected = if s.selected in 0 ..< a.playlist.len: s.selected else: -1
  a.plMarks = if a.plSelected >= 0: s.marks.filterIt(it < a.playlist.len) else: @[]
  a.plReveal = true

proc undoRedo(a: App, redo: bool) =
  ## Ctrl+Z / Ctrl+Y: the shown playlist one edit back, or forward again.
  if a.editLocked: return
  let t = addr a.tabs[a.tabView]
  if (if redo: t.redo.len else: t.undo.len) == 0:
    a.osd(if redo: "Nothing to redo" else: "Nothing to undo")
    return
  let s = if redo: t.redo.pop() else: t.undo.pop()
  let cur = UndoStep(label: s.label, entries: a.playlist, selected: a.plSelected, marks: a.plMarks)
  if redo: t.undo.add cur else: t.redo.add cur
  a.restoreStep(s)
  a.osd((if redo: "Redo: " else: "Undo: ") & s.label)

proc countLabel(n: int, what = "item"): string =
  if n == 1: "1 " & what else: $n & " " & what & "s"

proc tabNames(a: App): seq[string] = a.tabs.mapIt(it.name)

proc insertTab(a: App, t: PlaylistTab, at: int): int =
  ## Puts the tab at `at` (the end when out of range); the shown and playing
  ## ones stay what they were. Returns where it went.
  result = if at in 0 .. a.tabs.len: at else: a.tabs.len
  a.tabs.insert(t, result)
  if a.tabView >= result: inc a.tabView
  if a.tabPlaying >= result: inc a.tabPlaying

proc showTab(a: App, i: int) =
  ## Shows playlist i; playback goes on in the one playing.
  if i == a.tabView or i notin 0 ..< a.tabs.len or a.playlistLocked: return
  a.stashTab()
  a.unstashTab(i)
  a.tabRename = 0
  if a.ui.focusId == "pl-tabname": a.ui.focusId = ""
  a.plFindHits.setLen 0
  a.plFindFrom = max(0, a.plSelected)
  a.dirtyUntil = max(a.dirtyUntil, now() + 0.1)

proc newPlaylist(a: App, name = "", entries: seq[string] = @[], show = true): int =
  ## A playlist after the others; returns its tab.
  var t = newTab(a.tabNames.uniqueName(if name.len > 0: name else: NewName))
  t.entries = entries
  result = a.insertTab(t, -1)
  if show: a.showTab(result)

proc scratchTab(a: App): int =
  ## The Default playlist, where opened files go: made when there's none.
  for i, t in a.tabs:
    if t.scratch: return i
  a.insertTab(newTab(a.tabNames.uniqueName(DefaultName), scratch = true), -1)

proc closeTab(a: App, i: int) =
  ## Closes playlist i, kept for Restore; its file, if any, stays as it is.
  ## The last one leaves an empty Default playlist. What plays goes on.
  if i notin 0 ..< a.tabs.len or a.editLocked: return
  a.autosavePlaylist(force = true)  # the shown one's last change
  a.stashTab()                      # every tab holds its own from here
  let viewId = a.shownId
  var t = a.tabs[i]
  t.closedAt = i  # its index stays: restored while its file still plays, it's the playing one again
  a.closedTabs.add t
  if a.closedTabs.len > ClosedKept: a.closedTabs.delete(0)
  a.queue.keepItIf(it.tab != t.id)
  let playId = if a.tabPlaying in 0 ..< a.tabs.len and a.tabPlaying != i: a.tabs[a.tabPlaying].id else: 0
  a.tabs.delete(i)
  if a.tabs.len == 0: a.tabs.add newTab(DefaultName, scratch = true)
  a.tabPlaying = if playId != 0: a.tabAt(playId) else: -1
  let v = if viewId == t.id: min(i, a.tabs.high) else: a.tabAt(viewId)
  a.unstashTab(v)
  a.tabRename = 0
  a.plFindHits.setLen 0
  a.osd("Closed " & t.name & " (" & countLabel(t.entries.len) & ")")

proc restoreTab(a: App) =
  ## Brings back the playlist closed last, where it was, and shows it. The
  ## empty Default playlist closing the last one left goes.
  if a.closedTabs.len == 0 or a.editLocked: return
  var t = a.closedTabs.pop()
  # It was playing, and nothing has played from a playlist since: it is again.
  let playing = t.index in 0 ..< t.entries.len and a.tabPlaying < 0 and a.player.loaded
  if not playing: t.index = -1
  if a.tabs.len == 1 and a.tabs[0].scratch and a.playlist.len == 0 and a.tabPlaying != 0 and
     a.tabs[0].undo.len == 0:  # the one tab, not playing
    a.stashTab()
    a.tabs.setLen 0
    a.tabs.add t
    a.tabPlaying = if playing: 0 else: -1
    a.unstashTab(0)
  else:
    if t.scratch and a.tabs.anyIt(it.scratch): t.scratch = false  # one Default
    if t.name in a.tabNames: t.name = a.tabNames.uniqueName(t.name)
    let at = a.insertTab(t, t.closedAt)
    if playing: a.tabPlaying = at
    a.showTab(at)
  a.osd("Restored " & t.name)

proc moveTab(a: App, src, dst: int) =
  ## Tab src to position dst (before the tab there now; tabs.len for last).
  if src notin 0 ..< a.tabs.len or dst == src or dst == src + 1: return
  let viewId = a.shownId
  let playId = if a.tabPlaying in 0 ..< a.tabs.len: a.tabs[a.tabPlaying].id else: 0
  let t = a.tabs[src]
  a.tabs.delete(src)
  a.tabs.insert(t, if dst > src: dst - 1 else: dst)
  a.tabView = a.tabAt(viewId)
  a.tabPlaying = if playId != 0: a.tabAt(playId) else: -1

proc renameTab(a: App, i: int, name: string) =
  ## Renamed, the Default playlist is the user's own: files opened go to a new Default.
  let n = name.strip
  if i notin 0 ..< a.tabs.len or n.len == 0 or n == a.tabs[i].name: return
  a.tabs[i].name = a.tabs.filterIt(it.id != a.tabs[i].id).mapIt(it.name).uniqueName(n)
  a.tabs[i].scratch = false

proc startRename(a: App, i: int) =
  if i notin 0 ..< a.tabs.len or a.playlistLocked: return
  a.showTab(i)
  a.tabRename = a.tabs[i].id
  a.tabRenameText = a.tabs[i].name
  a.ui.focusId = "pl-tabname"
  a.ui.focusFresh = true
  a.dirtyUntil = max(a.dirtyUntil, now() + 0.1)

proc duplicateTab(a: App, i: int) =
  if i notin 0 ..< a.tabs.len or a.editLocked: return
  var t = newTab(a.tabNames.uniqueName(a.tabs[i].name))
  t.entries = a.tabEntries(i)
  (t.columns, t.columnWidths, t.columnOrder) = (a.tabs[i].columns, a.tabs[i].columnWidths, a.tabs[i].columnOrder)
  a.showTab(a.insertTab(t, i + 1))

proc ownColumns(a: App): bool =
  ## The shown playlist has columns of its own ("Override columns for this playlist").
  a.tabView in 0 ..< a.tabs.len and a.tabs[a.tabView].columns.len > 0

proc plColumns(a: App): var seq[PlaylistField] =
  ## The shown playlist's columns, left to right: its own, else the config's.
  if a.ownColumns: return a.tabs[a.tabView].columns
  a.cfg.playlistColumns

proc plColumnWidths(a: App): var Table[string, float] =
  ## And their widths resized by hand, by field name.
  if a.ownColumns: return a.tabs[a.tabView].columnWidths
  a.cfg.playlistColumnWidths

proc plColumnOrder(a: App): var seq[PlaylistField] =
  ## And every column, hidden ones too, in the header menu's order.
  if a.ownColumns: return a.tabs[a.tabView].columnOrder
  a.cfg.playlistColumnOrder

proc saveColumns(a: App) =
  ## The shown columns changed: saved where they're kept.
  if a.ownColumns: a.savePlaylistStore() else: a.cfg.save()

proc stepTab(a: App, step: int) =
  ## Ctrl+Tab / Ctrl+Shift+Tab: the next or previous playlist, round the end.
  if a.tabs.len > 1: a.showTab((a.tabView + step + a.tabs.len) mod a.tabs.len)

proc sortTabs(a: App) =
  ## The tabs in name order.
  let viewId = a.shownId
  let playId = if a.tabPlaying in 0 ..< a.tabs.len: a.tabs[a.tabPlaying].id else: 0
  a.tabs.sort(proc (x, y: PlaylistTab): int = naturalCmp(x.name.toLower, y.name.toLower))
  a.tabView = a.tabAt(viewId)
  a.tabPlaying = if playId != 0: a.tabAt(playId) else: -1

proc showPlaying(a: App) =
  ## The playing playlist, its entry playing selected and in view.
  if a.tabPlaying in 0 ..< a.tabs.len: a.showTab(a.tabPlaying)
  if a.tabPlaying == a.tabView and a.plIndex in 0 ..< a.playlist.len:
    a.selectOnly(a.plIndex)
    a.plReveal = true

# --- the playback queue --------------------------------------------------------

proc queuePositions(a: App, i: int): seq[int] =
  ## Every place the shown playlist's entry i has in the queue, from 1; empty
  ## when it has none. An entry queued again is in it once more each time.
  if a.queue.len == 0: return
  let id = a.shownId
  let p = a.playlist[i]
  for k, q in a.queue:
    if q.tab == id and q.path == p: result.add k + 1

proc queuePos(a: App, i: int): int =
  ## Where the shown playlist's entry i is first in the queue, from 1; 0 when not.
  let ps = a.queuePositions(i)
  if ps.len > 0: ps[0] else: 0

proc queueSelected(a: App) =
  ## The selection, in order, at the end of the queue: it plays next.
  if a.editLocked: return
  let sel = a.plSelection
  if sel.len == 0: return
  let id = a.shownId
  for i in sel: a.queue.add (id, a.playlist[i], i)
  a.osd(&"Queued {countLabel(sel.len)} ({a.queue.len} in the queue)")

proc unqueueSelected(a: App) =
  ## Takes the selection out of the queue, every time it was queued.
  let id = a.shownId
  let paths = a.plSelection.mapIt(a.playlist[it])
  let was = a.queue.len
  a.queue.keepItIf(not (it.tab == id and it.path in paths))
  if a.queue.len < was:
    a.osd(&"Unqueued {countLabel(was - a.queue.len)} ({a.queue.len} in the queue)")

proc playQueued(a: App): bool =
  ## Plays the first entry in the queue still there, in its own playlist;
  ## false when the queue has none.
  while a.queue.len > 0:
    let q = a.queue[0]
    a.queue.delete(0)
    let ti = a.tabAt(q.tab)
    if ti < 0: continue
    var found = false
    a.inTab(ti):
      let j = if q.at in 0 ..< a.playlist.len and a.playlist[q.at] == q.path: q.at
              else: a.playlist.find(q.path)
      if j >= 0:
        found = true
        a.playIndex(j)
    if found: return true

# --- playlists.json --------------------------------------------------------------

proc playlistStore(a: App): PlaylistStore =
  ## Every playlist as saved: entries, selection, file, and the entry playing.
  for i, t in a.tabs:
    let shown = i == a.tabView
    let entries = if shown: a.playlist else: t.entries
    let index = if i != a.tabPlaying: -1 elif shown: a.plIndex else: t.index
    var sp = t.toSaved(entries, index, if shown: a.plSelected else: t.selected)
    if shown: sp.file = a.plFile
    for e in entries:
      if e in a.linkTitles: result.titles[e] = a.linkTitles[e]
    for l in a.listedLinks(entries):
      if l notin result.listed: result.listed.add l
    result.playlists.add sp
  result.shown = a.shownId
  result.playing = if a.tabPlaying in 0 ..< a.tabs.len: a.tabs[a.tabPlaying].id else: 0

proc savePlaylistStore(a: App) = savePlaylists(a.playlistStore)

proc loadTabs(a: App) =
  ## The playlists as playlists.json has them, or older versions' one
  ## playlist as Default; shown is the one that was playing (its entry
  ## selected, for Play to start), else the one that was shown. With
  ## Remember playlist off, Default starts empty.
  let c = a.cfg
  let (ok, st) = loadPlaylists()
  a.tabs.setLen 0
  var playing = 0
  if ok:
    for sp in st.playlists:
      var t = sp.toTab
      t.file = sp.file
      if sp.index in 0 ..< t.entries.len: (t.selected, playing) = (sp.index, sp.id)
      a.tabs.add t
    for k, v in st.titles: a.linkTitles[k] = v
    for l in st.listed: a.ytListed.incl l
  else:
    var t = newTab(DefaultName, scratch = true)
    if c.rememberPlaylist:
      t.entries = c.playlist
      t.file = c.playlistFile
      if c.playlistIndex in 0 ..< c.playlist.len: t.selected = c.playlistIndex
      for k, v in c.playlistTitles: a.linkTitles[k] = v
      for l in c.playlistListed: a.ytListed.incl l
    a.tabs.add t
  if not a.tabs.anyIt(it.scratch): a.tabs.add newTab(a.tabNames.uniqueName(DefaultName), scratch = true)
  if not a.cfg.numberWidthsDropped:
    # Older versions stretched the last column to fill the panel and saved
    # every column as cut by a narrow one: the number columns go back to
    # fitting their text (the text columns' widths are kept, as weights).
    a.cfg.numberWidthsDropped = true
    for f in PlaylistField:
      if PlaylistFields[f].sample.len > 0:
        a.cfg.playlistColumnWidths.del $f
        a.cfg.libraryColumnWidths.del $f
        for t in a.tabs.mitems: t.columnWidths.del $f
  for t in a.tabs.mitems:
    if t.scratch:
      if not c.rememberPlaylist: (t.entries, t.file, t.selected) = (newSeq[string](), "", -1)
      else:
        # Gone files leave Default, as they did the one playlist; a playlist
        # of the user's own keeps them (Remove Dead Items takes them out).
        let sel = if t.selected in 0 ..< t.entries.len: t.entries[t.selected] else: ""
        t.entries = t.entries.filterIt(it.entryExists)
        t.selected = if sel.len > 0: t.entries.find(sel) else: -1
        if t.selected < 0 and t.entries.len > 0: t.selected = 0
    t.fileList = t.entries  # bound to its file as it was
    t.fileWritable = t.file.len > 0 and t.file.fileWritable
  var shown = 0
  for i, t in a.tabs:
    if t.id == st.shown: shown = i
  for i, t in a.tabs:
    if c.rememberPlaylist and playing != 0 and t.id == playing: shown = i
  a.tabPlaying = -1
  a.unstashTab(shown)

proc listYoutube(a: App, i: int): bool =
  ## Entry i is a YouTube playlist's link, or a video's with its list= id, not
  ## listed yet: the playlist's videos are looked up, joining around it as
  ## yt-dlp finds them (pollYtList); the video plays meanwhile. True for a
  ## playlist alone, whose first video plays in its place once found.
  let link = a.playlist[i]
  if link.youtubeList.len == 0 or link in a.ytListed: return
  result = link.youtubeId.len == 0
  if result:
    a.plIndex = i
    a.selectOnly(i)
  let exe = findYtdlp(a.cfg.ytdlp)
  if exe.len == 0:
    # A video streams (and asks for yt-dlp on its own); a playlist asks here.
    if result:
      a.ytUrl = link
      a.showYtdlp(ymInstall)
    return
  a.ytListed.incl link
  if a.ytList.running: a.ytList.stop()
  a.ytList = playlistItems(exe, link, a.ytCookies.getOrDefault(link))
  a.ytListTab = a.shownId
  a.ytListUsed = 0
  a.ytListLast = ""
  if result:
    a.cfg.addRecent(link)
    a.osd("Loading playlist...")

proc playIndex(a: App, i: int, start = -1.0) =
  ## Plays entry i from `start`, or from where it was left off when negative.
  if i < 0 or i >= a.playlist.len: return
  a.claimPlaying()
  if a.listYoutube(i): return
  if not a.adopting: a.savePosition()
  a.plIndex = i
  if a.cfg.playlistCursorFollows:
    a.selectOnly(i)
    a.plFollow = true
  let path = a.playlist[i]
  if not a.cfg.rememberTransform: a.xf = VideoTransform()
  a.resumedAt =
    if start >= 0: start
    else: a.rememberedTime(path)
  a.clearLoopMarks()
  a.subs.scale = a.subScales.getOrDefault(path, 1'f32)
  a.subs.delay = a.subDelays.getOrDefault(path, 0.0)
  a.reopening = false  # another file instead
  if a.ytCaps.running and a.ytCaps.url != path:
    a.ytCaps.stop()
    a.ytCaps = nil
  a.ytError = ""
  a.ytRetry = ""
  a.ytTries = 0
  a.dropTries = 0
  a.netWasDown = false
  a.ytCookieTried.setLen 0
  a.stopOnLoad = false
  a.pauseOnLoad = false
  a.handoffOff()
  # A link played before: from disk, when saved where it starts.
  a.qualitySwitch = false
  a.linkTracks = ("", @[])
  let s = a.savedIn(path)
  let at = if a.resumedAt > 0 or not path.isWebLink: a.resumedAt else: path.linkStart
  let part = s.chainAt(at)
  let aud = if path.isAudFile: wsaud.prepare(path) else: ""
  let game = if path.vgmFile.isVgmPath: vgm.prepare(path) else: ""
  # A remembered time of a file whose length is only found as it opens: it
  # goes should the file prove too short for one (Player.resumed).
  (a.player.resumed, a.player.resumeMin) = (start < 0 and a.resumedAt > 0, a.resumeMin)
  a.player.resumeElse = if path.isWebLink: path.linkStart else: 0.0
  if a.adopting: a.player.resumed = false  # mpv went on to it by itself, gapless
  elif path.isWebLink and part.stop > part.start and
     (s.complete or part.stop - at >= SavedMin):
    a.player.resumed = false  # saved: its length known (rememberedTime)
    a.playSaved(path, at, part)
  elif path.isWebLink:
    a.streamLink(path, a.resumedAt, a.streamOpts(path).join(","))
  elif path.isMidiPath:
    # mpv has no synthesizer: FluidSynth plays it, with a SoundFont.
    a.ytWatch = false
    a.midiFont = soundFontFor(path, a.cfg.soundFont)
    let url = if a.midiFont.len > 0: midistream.prepare(path, a.midiFont) else: ""
    a.midiErrorFor = path
    a.midiError =
      if url.len > 0: ""
      elif not midistream.available(): "MIDI needs FluidSynth (libfluidsynth), not found"
      elif a.midiFont.len == 0: "no SoundFont: put a .sf2 in its folder or set one in Options > Audio Files"
      else: "not a MIDI file it can read"
    if a.midiError.len > 0: a.osd("Couldn't play it: " & a.midiError, OsdError)
    # Without one, a stream that fails to open: FFmpeg would otherwise play
    # it with libmodplug's own instruments (or none).
    a.player.load(path, a.resumedAt, dmAhead, source = if url.len > 0: url else: "mmpmidi://0")
  elif path.isCueEntry:
    # Its stretch of the album's file, as a file of its own.
    a.ytWatch = false
    a.player.load(path, a.resumedAt, if a.backwardReady: dmThreadless else: dmAhead,
      opts = "force-media-title=" & quoted(path.fileTitle), source = path.cueSource)
  elif aud.len > 0:
    # Westwood sound, decoded from its start (wsaud): at its true loudness
    # after a seek, as long as its header says.
    a.ytWatch = false
    a.player.load(path, a.resumedAt, if a.backwardReady: dmThreadless else: dmAhead,
      opts = "force-media-title=" & quoted(path.fileTitle), source = aud)
  elif game.len > 0:
    # Game audio, through vgmstream: its loop played over, then faded out
    # (Options > Game Audio). One it can't play, FFmpeg tries.
    a.ytWatch = false
    a.player.load(path, a.resumedAt, if a.backwardReady: dmThreadless else: dmAhead,
      opts = "force-media-title=" & quoted(path.fileTitle), source = game)
  else:
    a.ytWatch = false
    # Sound alone turns around itself, read in mpv's core (DemuxMode); a
    # video reads ahead, as with reverse playback off: the standby plays it
    # backward.
    a.player.load(path, a.resumedAt,
      if a.backwardReady and path.gaplessFile: dmThreadless else: dmAhead)
  a.applyLoop()
  a.cfg.addRecent(path)
  a.cfg.lastDir = path.parentDir
  a.updateTitle()

proc expandPaths(paths: seq[string]): seq[string] =
  ## Files and URLs as given; directories become their media files. An album
  ## in one file with a cue sheet beside it becomes its tracks, as does the
  ## sheet itself.
  var files: seq[string]
  for p in paths:
    if dirExists(p): files.add mediaFilesIn(p, isMediaFile)
    elif p.contains("://"): files.add p.withoutTracking
    elif fileExists(p) or p.cueEntryExists or vgm.entryExists(p): files.add p
  withSubsongs(withCueTracks(files))

proc openPaths(a: App, paths: seq[string]): bool {.discardable.} =
  if a.editLocked: return
  # A cue track (from Open Recent) opens its album, playing from that track.
  let track = if paths.len == 1 and paths[0].isCueEntry: paths[0] else: ""
  let tracks = if track.len > 0: track.cueTrack.sheet.entries else: @[]
  let files = if tracks.len > 0 and track in tracks: tracks else: expandPaths(paths)
  if files.len == 0:
    a.osd("Nothing playable found")
    return
  # Into the Default playlist, so another one isn't replaced (Undo brings
  # back what Default held).
  a.showTab(a.scratchTab)
  if a.playlist.len > 0: a.undoPoint("Open " & countLabel(files.len, "file"))
  a.playlist = files
  a.bindPlaylist("")
  for f in files: a.ytListed.excl f  # opened anew: its videos aren't in here
  a.plScroll = 0
  a.selectOnly(-1)
  a.playIndex(max(files.find(track), 0))
  true

const OutsideGap = 2.0
  ## Launches this close together (in seconds) open one playlist.

proc openFromOutside(a: App, launches: seq[seq[string]]) =
  ## Files from the file manager or the command line, one list per launch.
  ## Several files selected in a file manager can start one player each, all
  ## at once (Windows Explorer does that), in no reliable order: launches that
  ## close together make one playlist, sorted by name and played from the top.
  for paths in launches:
    let joins = a.outsideFiles.len > 0 and now() - a.outsideAt < OutsideGap and
      a.tabPlaying == a.tabView and a.shownId == a.outsideTab and
      a.playlist == a.outsideFiles and not a.editLocked
    if not joins:
      if not a.openPaths(paths):
        a.outsideFiles.setLen 0
        continue
    else:
      let files = expandPaths(paths).filterIt(it notin a.playlist)
      if files.len > 0:
        let playing = if a.plIndex in 0 ..< a.playlist.len: a.playlist[a.plIndex] else: ""
        a.playlist = a.playlist & files
        a.playlist.sort(proc (x, y: string): int = naturalCmp(x, y))
        a.selectOnly(-1)
        a.plScroll = 0
        # The top one plays: the file that came first is any of them.
        if a.playlist[0] != playing: a.playIndex(0)
        else: a.plIndex = 0
    a.outsideAt = now()
    a.outsideFiles = a.playlist
    a.outsideTab = a.shownId

proc saveResume(a: App) =
  ## What the player is doing, for it to restart into an update with: the
  ## playing playlist's part (the playlists themselves are in playlists.json).
  let p = a.player
  let shown = a.shownId
  var r: ResumeState
  a.inPlaying:
    r = ResumeState(playlist: a.playlist, index: (if p.loaded: a.plIndex else: -1),
      selected: a.plSelected, time: p.timePos, paused: p.paused, stopped: p.stopped,
      speed: p.speed, aid: p.selectedTrack("audio"), sid: p.selectedTrack("sub"),
      vid: p.selectedTrack("video"), loopA: a.loopA, loopB: a.loopB,
      hasLoopA: a.hasLoopA, hasLoopB: a.hasLoopB, abLoop: a.abLoop,
      windowX: a.cfg.windowX, windowY: a.cfg.windowY, windowW: a.cfg.windowW,
      windowH: a.cfg.windowH, maximized: a.window.maximized, fullscreen: a.fullscreen,
      transform: a.cfg.transform, listed: a.listedLinks, playlistFile: a.plFile,
      playlistTab: a.shownId, shownTab: shown)
    for f in a.playlist:
      if f in a.linkTitles: r.titles[f] = a.linkTitles[f]
  # A link's captions come back by themselves (addCaptions).
  for t in p.tracks:
    if t.external and t.kind in ["sub", "audio"] and not t.file.contains("://"):
      r.tracks.add (t.kind, t.file)
  r.save()

proc resumeState(a: App, r: ResumeState) =
  ## The playing playlist and its file as they were before restarting into
  ## an update: where it was, paused or stopped as it was (its tracks and
  ## loop once it opens), with the playlist that was shown shown again.
  for k, v in r.titles: a.linkTitles[k] = v
  for l in r.listed: a.ytListed.incl l
  if r.fullscreen: a.setFullscreen(true)
  let ti = a.tabAt(r.playlistTab)
  a.showTab(if ti >= 0: ti else: a.scratchTab)
  if ti < 0 or a.tabs[a.tabView].scratch:
    # The Default playlist as it was, should Remember playlist be off.
    a.playlist = r.playlist.filterIt(it.entryExists)
    a.bindPlaylist(r.playlistFile)
  proc locate(e: seq[string], i: int): int =
    ## Where entry i of the saved playlist is now, there first.
    if i notin 0 ..< r.playlist.len: return -1
    if i < e.len and e[i] == r.playlist[i]: i else: e.find(r.playlist[i])
  let at = a.playlist.locate(r.index)
  a.plSelected = a.playlist.locate(r.selected)
  if at >= 0:
    a.resume = r
    a.resuming = true
    a.playIndex(at, r.time)
    if r.paused or r.stopped: a.player.h.setProp("pause", true)
  let back = a.tabAt(r.shownTab)
  if back >= 0: a.showTab(back)

proc closeFile(a: App) =
  if a.editLocked: return
  a.savePosition()
  a.handoffOff()
  a.clearLoopMarks()
  a.player.close()
  a.preview.forget()
  # The Default playlist empties with it (Undo brings it back); a playlist
  # of the user's own stays.
  a.inPlaying:
    if a.tabs[a.tabView].scratch and a.playlist.len > 0:
      a.undoPoint("Close")
      a.playlist.setLen 0
      a.bindPlaylist("")
      a.selectOnly(-1)
    a.plIndex = -1
  a.tabPlaying = -1
  a.updateTitle()

proc onWayland(): bool =
  getEnv("WAYLAND_DISPLAY").len > 0 and findExe("wl-copy").len > 0 and
    findExe("wl-paste").len > 0

proc fileUri(path: string): string =
  result = "file://"
  for part in path.absolutePath.split('/'):
    if part.len > 0: result.add "/" & encodeUrl(part, usePlus = false)

proc copyToClipboard(a: App) =
  ## The opened file goes on the clipboard as a file (text/uri-list), so a
  ## file manager pastes the file itself (a cue track's album file); streams
  ## go as their URL.
  let path = a.player.path.vgmFile.cueFile
  if not a.player.loaded or path.len == 0: return
  when defined(windows):
    if not path.contains("://"):
      a.window.setClipboardFile(path.absolutePath)
      a.osd("Copied " & path.extractFilename)
      return
  if path.contains("://"):
    setClipboardString(path)
    a.osd("Copied URL")
    return
  if not onWayland():
    setClipboardString(path)
  else:
    try:
      let p = startProcess("wl-copy", args = @["--type", "text/uri-list"],
        options = {poUsePath})
      p.inputStream.write(path.fileUri & "\r\n")
      p.inputStream.close()
      discard p.waitForExit(2000)
      p.close()
    except OSError:
      setClipboardString(path)
  a.osd("Copied " & path.extractFilename)

proc copyTimeLink(a: App) =
  ## The YouTube link with the current position, so it opens right here.
  if not a.player.loaded: return
  let id = a.playingEntry.youtubeId
  if id.len == 0:
    a.osd("Not a YouTube video")
    return
  let t = max(0, a.player.timePos.int)
  setClipboardString("https://www.youtube.com/watch?v=" & id & "&t=" & $t & "s")
  a.osd("Copied link at " & fmtTime(t.float, dur = a.player.duration))

proc looksLikeAddress(s: string): bool =
  ## "www.example.com/watch?v=..." or "youtu.be/...": a host, then a path.
  let host = s.split('/')[0]
  let dot = host.rfind('.')
  '/' in s and ' ' notin s and dot > 0 and host.len - dot - 1 >= 2 and
    host[dot + 1 .. ^1].allCharsInSet(Letters) and
    host.allCharsInSet(Letters + Digits + {'.', '-'})

proc pathOrLink(line: string): string =
  ## A pasted or dropped line as a path or link: file:// URIs become paths,
  ## bare web addresses ("youtu.be/...") links, and a link amid other text
  ## (a dragged sentence) is picked out; "" for blanks and comments.
  var e = strutils.strip(line, chars = Whitespace + {'"', '\''})
  if e.contains("://") and e.contains(' '):
    for word in strutils.splitWhitespace(e):
      if word.contains("://"):
        e = strutils.strip(word, chars = {'"', '\'', '<', '>', '(', ')', ','})
        break
  if e.len == 0 or e.startsWith("#"): ""
  elif e.toLowerAscii.startsWith("file://"): decodeUrl(e.parseUri.path, false)
  elif e.contains("://"): e
  elif not fileExists(e.expandTilde) and not dirExists(e.expandTilde) and e.looksLikeAddress:
    "https://" & e  # for yt-dlp
  else: e.expandTilde

# --- quick cover ---------------------------------------------------------------
# A picture dropped or pasted on the video frame while the file playing shows
# none of its own (sound alone, or a video with its video track off) becomes
# its cover, an album-art track mpv shows as it would the file's own (the
# window fits it; screenshots and video filters see it). It goes with the
# file unless saved (Save Quick Cover: quickcovers.json), and a saved one is
# added as the file opens (the on_preloaded hook), before mpv shows another.

proc quickCoverAllowed(a: App): bool =
  ## Nothing but a cover or nothing at all shows: a picture can be dropped on.
  let p = a.player
  p.loaded and not p.opening and not p.hasRealVideo and not a.holding

proc quickCoverShown(a: App): bool =
  ## The quick cover is the picture shown (Show Quick Cover).
  a.qcImage.len > 0 and a.player.tracks.anyIt(it.isQuickCover and it.selected and it.file == a.qcTrack)

proc quickCoverStill(image: string): string =
  ## The file mpv is to show for a quick cover picture: the picture, or for
  ## an animated WebP (FFmpeg reads none) its first frame as a PNG in the
  ## cache, moved on by animpic; "" when it can't be read (no libwebp).
  try:
    var head = newString(64)
    let f = open(image)
    head.setLen f.readChars(head.toOpenArray(0, head.high))
    f.close()
    if not head.isAnimatedWebp: return image
    if getFileSize(image) > 256 shl 20: return ""
    let data = readFile(image)
    let pic = readAnimPic(data)
    if pic == nil: return ""
    let id = hash(image & "\n" & $getLastModificationTime(image).toUnixFloat & "\n" & $data.len)
    let still = getCacheDir("majestic-media-player") / "quickcovers" / (cast[uint](id).toHex & ".png")
    if not fileExists(still):
      createDir(still.parentDir)
      writeFile(still, pic.firstFramePng)
    still
  except CatchableError: ""

proc forgetQuickCoverFile(a: App) =
  ## The quick cover's picture deleted when it was pasted (a file of ours)
  ## and no file keeps it.
  let img = a.qcImage
  if img.len == 0 or img.parentDir != quickCoverDir(): return
  a.quickCovers = loadQuickCovers()  # another player may have saved it
  for v in a.quickCovers.values:
    if v == img: return
  try: removeFile(img)
  except OSError: discard

proc dropQuickCoverSnap(a: App) =
  if a.qcTex != 0:
    makeContextCurrent(a.window)
    glDeleteTextures(1, a.qcTex.addr)
    a.qcTex = 0
  (a.qcSnapConfigs, a.qcSnapDue, a.qcBridge) = (-1, 0.0, false)

proc snapQuickCover(a: App) =
  ## The quick cover's picture is to be taken as mpv shows it, once mpv has
  ## set it up (its video set up anew).
  a.dropQuickCoverSnap()
  (a.qcSnapConfigs, a.qcSnapAsked) = (a.player.videoConfigs, now())

proc clearQuickCover(a: App) =
  a.forgetQuickCoverFile()
  a.dropQuickCoverSnap()
  a.animStash = ("", nil)
  (a.qcImage, a.qcTrack, a.qcFor, a.qcPrevVid) = ("", "", "", "")

proc quickCoverSaved(a: App): bool =
  a.qcImage.len > 0 and a.quickCovers.getOrDefault(a.qcFor) == a.qcImage

proc shownVid(a: App): string =
  ## The video track shown other than a quick cover, as vid ("no" for none:
  ## the visualizer), read from the track list mpv sent.
  for t in a.player.tracks:
    if t.kind == "video" and t.selected and not t.isQuickCover: return $t.id
  "no"

proc showQuickCover(a: App, on: bool) =
  ## Show Quick Cover: the quick cover, or what showed right before it was
  ## shown (the video, the file's cover, or nothing: the visualizer), so the
  ## two alternate.
  let p = a.player
  var id = 0
  for t in p.tracks:
    if t.isQuickCover and t.file == a.qcTrack: id = t.id
  if id == 0: return
  if on:
    if a.quickCoverShown: return
    a.qcPrevVid = a.shownVid  # what to go back to: picked since, maybe
    p.h.setProp("file-local-options/vid", $id)
    # mpv takes a moment to set the picture up again: its snapshot till then.
    if a.qcTex != 0:
      (a.qcBridge, a.qcBridgeConfigs, a.qcBridgeAt, a.qcBridgeEnd) = (true, p.videoConfigs, now(), 0.0)
    return
  a.qcBridge = false
  let back = a.qcPrevVid
  let known = p.tracks.anyIt(it.kind == "video" and $it.id == back and not it.isQuickCover)
  p.h.setProp("file-local-options/vid", if known: back else: "no")

proc setQuickCover(a: App, image: string) =
  ## The picture at image shown as the file's cover, in place of what showed
  ## (nothing, a visualizer or a cover), until another file opens; it's kept
  ## for the file instead when the one before was saved.
  let p = a.player
  let name = image.extractFilename
  if a.qcImage.len > 0 and a.qcFor != p.path: a.clearQuickCover()
  if image == a.qcImage:  # the same again: shown, if it was hidden
    a.showQuickCover(true)
    return
  let track = quickCoverStill(image)
  if track.len == 0:
    let why = try: (if readFile(image).webpMissing: ": animated WebP needs libwebp" else: "")
              except CatchableError: ""
    a.osd("Can't show " & name & why, secs = 3)
    return
  let old = if a.qcImage.len > 0: p.quickCoverTrack(a.qcTrack) else: 0
  let before = if a.quickCoverShown: a.qcPrevVid else: a.shownVid
  makeContextCurrent(a.window)  # it may need a render context
  let id = p.addQuickCover(track)
  if id == 0:
    a.osd("Can't show " & name, secs = 3)
    return
  if old != 0 and old != id: p.h.command("video-remove", $old)
  a.quickCovers = loadQuickCovers()
  if a.quickCoverSaved:
    a.quickCovers.remember(p.path, image)
    a.quickCovers.save()
  if a.qcImage != image: a.forgetQuickCoverFile()  # a pasted one it replaces
  (a.qcImage, a.qcTrack, a.qcFor, a.qcPrevVid) = (image, track, p.path, before)
  (a.qcSeen, a.qcSetAt) = (false, now())
  a.animStash = ("", nil)
  a.snapQuickCover()
  a.osd("Quick cover: " & name)

proc toggleSaveQuickCover(a: App) =
  ## Save Quick Cover: the file opens with it from now on (the picture read
  ## from where it is), or no more.
  if a.qcImage.len == 0: return
  a.quickCovers = loadQuickCovers()
  if a.quickCovers.getOrDefault(a.qcFor) == a.qcImage:
    a.quickCovers.del(a.qcFor)
    a.osd("Quick cover no longer saved")
  else:
    a.quickCovers.remember(a.qcFor, a.qcImage)
    a.osd("Quick cover saved for " & a.qcFor.fileTitle)
  a.quickCovers.save()

proc quickCoverHook(a: App, path: string): string =
  ## For the on_preloaded hook: the file mpv is to show as the saved quick
  ## cover of the file at path opening, "" for none.
  a.quickCovers = loadQuickCovers()
  let img = a.quickCovers.getOrDefault(path)
  if img.len == 0 or not fileExists(img): return ""
  result = quickCoverStill(img)
  if result.len > 0: a.qcHooked = (path, img, result)

proc pollQuickCover(a: App) =
  ## The quick cover goes with its file (another opens, or it opens again),
  ## and a saved one the hook added is taken up. Only the track list mpv
  ## sent is read: a property read waits while mpv sets a picture up, and
  ## would hold up the frames meant to hide that wait.
  let p = a.player
  if a.qcImage.len > 0:
    let listed = p.tracks.anyIt(it.isQuickCover and it.file == a.qcTrack)
    if listed: a.qcSeen = true
    if p.path != a.qcFor or not p.loaded or (if a.qcSeen: not listed else: now() - a.qcSetAt > 5):
      a.clearQuickCover()
    elif a.qcSeen and not p.switching and not a.quickCoverShown:
      # Hidden: what shows now is what it hides when shown again (from
      # the Video menu too), the video picked meanwhile included.
      a.qcPrevVid = a.shownVid
  let h = a.qcHooked
  if a.qcImage.len == 0 and h.path.len > 0 and p.loaded and h.path == p.path:
    if p.quickCoverTrack(h.track) != 0:
      (a.qcImage, a.qcTrack, a.qcFor, a.qcPrevVid) = (h.image, h.track, h.path, p.ownVid)
      (a.qcSeen, a.qcSetAt) = (false, now())
      a.snapQuickCover()
      if p.hasVideo and a.quickCoverShown: a.qcSnapDue = now() + 0.3  # up already
    a.qcHooked = ("", "", "")
  if a.qcImage.len == 0: return
  let t = now()
  # The snapshot: a moment after mpv set the quick cover up (the picture is
  # still, so any time after will do).
  if a.qcSnapConfigs >= 0:
    if a.qcSnapDue == 0 and p.hasVideo and a.quickCoverShown and
       (p.videoConfigs != a.qcSnapConfigs or t - a.qcSnapAsked > 5):
      a.qcSnapDue = t + 0.3
    if a.qcSnapDue > 0 and t >= a.qcSnapDue and not p.shotAsked and not p.shotDone:
      if p.hasVideo and a.quickCoverShown: p.takeShot()
      else:  # hidden meanwhile: next time it's set up
        (a.qcSnapConfigs, a.qcSnapDue, a.qcSnapAsked) = (p.videoConfigs, 0.0, t)
    if a.qcSnapDue > 0 and p.shotDone:
      p.shotDone = false
      if a.quickCoverShown:  # still the quick cover's
        let shot = move p.shot
        if shot.w > 0:
          makeContextCurrent(a.window)
          glGenTextures(1, a.qcTex.addr)
          glBindTexture(GL_TEXTURE_2D, a.qcTex)
          glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR_MIPMAP_LINEAR.GLint)
          glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR.GLint)
          glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE.GLint)
          glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE.GLint)
          glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA8.GLint, shot.w.GLsizei, shot.h.GLsizei, 0,
            GL_RGBA, GL_UNSIGNED_BYTE, shot.pixels[0].addr)
          glGenerateMipmap(GL_TEXTURE_2D)
          glBindTexture(GL_TEXTURE_2D, 0)
          a.qcTexSize = ivec2(shot.w.int32, shot.h.int32)
        (a.qcSnapConfigs, a.qcSnapDue) = (-1, 0.0)
      else: (a.qcSnapConfigs, a.qcSnapDue, a.qcSnapAsked) = (p.videoConfigs, 0.0, t)
  # Show Quick Cover's snapshot ends a moment after mpv's picture is back.
  if a.qcBridge:
    if not a.quickCoverShown and t - a.qcBridgeAt > 0.5 or t - a.qcBridgeAt > 3:
      a.qcBridge = false
    elif a.qcBridgeEnd == 0 and p.hasVideo and p.videoConfigs != a.qcBridgeConfigs:
      a.qcBridgeEnd = t + 0.1
    elif a.qcBridgeEnd > 0 and t >= a.qcBridgeEnd:
      a.qcBridge = false
    if a.qcBridge: a.dirtyUntil = max(a.dirtyUntil, t + 0.05)
    else: a.renderNow = true  # mpv's own picture, drawn now

proc sweepQuickCovers(a: App) =
  ## Pasted pictures no file keeps (left by a crash), and stills of animated
  ## WebPs unused for a week.
  a.quickCovers = loadQuickCovers()
  var kept = initHashSet[string]()
  for v in a.quickCovers.values: kept.incl v
  try:
    for f in walkFiles(quickCoverDir() / "*"):
      if f notin kept and getLastModificationTime(f) < getTime() - initDuration(days = 1):
        removeFile(f)
    for f in walkFiles(getCacheDir("majestic-media-player") / "quickcovers" / "*.png"):
      if getLastAccessTime(f) < getTime() - initDuration(days = 7) and
         getLastModificationTime(f) < getTime() - initDuration(days = 7):
        removeFile(f)
  except OSError: discard

proc commandBytes(exe: string, args: openArray[string]): string =
  ## What the program writes, byte for byte (execCmdEx rejoins lines with
  ## "\n", which breaks a PNG's signature); "" when it fails.
  try:
    let p = startProcess(exe, args = args, options = {poUsePath})
    p.inputStream.close()
    result = p.outputStream.readAll()
    if p.waitForExit() != 0: result = ""
    p.close()
  except CatchableError: result = ""

proc clipboardImage(): tuple[data, ext: string] =
  ## A picture on the clipboard itself (a browser's Copy Image), not a file:
  ## its bytes and their extension. Animated kinds first.
  const kinds = [("image/gif", "gif"), ("image/webp", "webp"), ("image/png", "png"),
                 ("image/jpeg", "jpg"), ("image/bmp", "bmp")]
  when not defined(windows):
    var (exe, list, get) = ("", @[""], @[""])
    if onWayland(): (exe, list, get) = ("wl-paste", @["--list-types"], @["--no-newline", "--type"])
    elif findExe("xclip").len > 0:
      (exe, list, get) = ("xclip", @["-selection", "clipboard", "-o", "-t", "TARGETS"],
                          @["-selection", "clipboard", "-o", "-t"])
    if exe.len > 0:
      let have = commandBytes(exe, list).splitLines.mapIt(it.strip)
      for (mime, ext) in kinds:
        if mime notin have: continue
        let data = commandBytes(exe, get & mime)
        if data.len > 0: return (data, ext)
  try:
    let img = getClipboardImage()  # Windows: windy's (none on X11)
    if img != nil: return (img.encodeImage(PngFormat), "png")
  except CatchableError: discard

proc pasteQuickCover(a: App, paths: seq[string]): bool =
  ## A picture file on the clipboard, or a picture itself, as the quick
  ## cover; false when there's neither.
  if paths.len == 1:
    let f = paths[0]
    if f.contains("://") or not f.isImageFile or not fileExists(f): return false
    a.setQuickCover(f.absolutePath)
    return true
  if paths.len > 0: return false
  let (data, ext) = clipboardImage()
  if data.len == 0: return false
  # Named after its bytes: the same picture pasted again is the same file.
  let file = quickCoverDir() / ("pasted-" & cast[uint](hash(data)).toHex & "." & ext)
  try:
    createDir(file.parentDir)
    if not fileExists(file): writeFile(file, data)
  except CatchableError:
    a.osd("Can't keep the pasted picture", secs = 3)
    return true
  a.setQuickCover(file)
  true

proc clipboardPaths(a: App): seq[string] =
  ## Files and URLs on the clipboard: a file manager's text/uri-list (on
  ## Windows, Explorer's file list), or plain text holding paths or URLs, one
  ## per line.
  when defined(windows):
    result = a.window.clipboardFiles()
    if result.len > 0: return
  var text = ""
  if onWayland():
    # Listing types never asks the owner for data, so this cannot stall on
    # our own X selection; only a uri-list (never ours) is then fetched.
    let (types, code) = execCmdEx("wl-paste --list-types")
    if code == 0 and "text/uri-list" in types.splitLines:
      let (uris, code2) = execCmdEx("wl-paste --no-newline --type text/uri-list")
      if code2 == 0: text = uris
  if text.len == 0: text = getClipboardString()
  for line in text.splitLines:
    let p = pathOrLink(line)
    if p.len > 0: result.add p

proc openFromClipboard(a: App) =
  ## A file showing no picture takes a picture (or picture file) on the
  ## clipboard as its quick cover; anything else opens.
  let quick = a.quickCoverAllowed
  if a.editLocked and not quick: return
  let paths = a.clipboardPaths()
  if quick and a.pasteQuickCover(paths): return
  if a.editLocked: return
  if paths.len == 0:
    a.osd("Clipboard has no file to open")
    return
  a.openPaths(paths)

proc reopenLast(a: App): bool =
  ## With nothing loaded, Play starts the selected playlist entry, or else
  ## reopens the most recently opened file.
  if a.player.loaded: return false
  if a.playlist.len > 0:
    a.playIndex(max(a.plSelected, 0))
    return true
  if a.playlistLocked: return false
  for r in a.cfg.recentFiles:
    if r.entryExists:
      a.openPaths(@[r])
      return true

proc padRunning(a: App): bool = a.padLen > 0 and not a.padHeld

proc padElapsed(a: App): float =
  if a.padHeld: a.padAt else: now() - a.padAt

proc padHold(a: App, on: bool) =
  if on != a.padHeld:
    a.padAt = now() - a.padAt
    a.padHeld = on

proc atLastFrame(a: App): bool

proc play(a: App) =
  a.pauseOnLoad = false
  if a.padLen > 0:
    a.padHold(false)
    return
  if a.reopenLast(): return
  if a.slaveDo("play"): return
  # Play at the end starts over; stepped onto the last frame, mpv's end is
  # behind it and playing would just stay there.
  let p = a.player
  let restart = p.eofReached or p.paused and a.atLastFrame
  if restart and not p.eofReached: p.seek(0)
  p.play()
  if restart: a.syncSend("seek", "0", "true")
  a.syncSend("play")

proc pause(a: App, report = true) =
  ## report: say "Paused" on the OSD if it was playing.
  let p = a.player
  if report and p.loaded and not p.stopped and (not p.paused or a.padRunning):
    a.osd("Paused")
  if a.padLen > 0:
    a.padHold(true)
    return
  if a.slaveDo("pause", $a.masterNow): return
  a.player.pause()
  a.syncSend("pause", $a.player.timePos)

proc stop(a: App) =
  if a.slaveDo("stop"): return
  a.player.stop()
  a.syncSend("stop")

proc togglePlay(a: App) =
  let p = a.player
  if not p.loaded: return
  if a.padLen > 0: a.padHold(not a.padHeld)
  elif p.stopped or p.eofReached or p.paused: a.play()
  else: a.pause()

proc playPause(a: App) =
  if not a.reopenLast(): a.togglePlay()

proc heading(a: App): bool
proc turnTo(a: App, back: bool)
proc cancelTurn(a: App)

proc playButton(a: App) =
  ## The Play button: playing in reverse goes forward again; with Enable
  ## reverse playback on, playing forward turns around. Plain Play otherwise.
  ## Playing, a turn comes at once (turnTo), a video's as soon as its picture
  ## is there going the other way.
  let p = a.player
  if p.loaded and a.heading and p.playing and not p.opening:
    a.turnTo(false)
    a.osd("Playing forward")
  elif p.loaded and a.heading:
    a.cancelTurn()
    p.setBackward(false)
    if not p.playing: p.play()
    a.osd("Playing forward")
  elif a.cfg.reversePlayback and p.playing and not p.opening and not p.eofReached and
       not a.synced and a.padLen == 0:
    a.turnTo(true)
    a.osd("Playing in reverse")
  else: a.play()

proc seekTo(a: App, t: float, exact = true) =
  if a.padLen > 0 and t >= a.player.duration: return  # already there, waiting
  var at = a.clampTime(t)
  if not a.slaveDo("seek", $(t - a.followOffset), $exact):
    a.player.stopped = false
    a.player.seek(at, exact)
    # A module FFmpeg plays lands on a row's start, usually after the time
    # asked for: that's the time to show (paused, held as soundHold).
    if exact and a.isModule and not a.moduleStreamed:
      let row = modstream.landsAt(a.player.path, at)
      if row >= 0:
        at = row
        a.player.holdSoundAt(row)
    a.syncSend("seek", $t, $exact)
  if exact:
    a.player.landOn(at)
    a.dirtyUntil = max(a.dirtyUntil, now() + LandingWait + 0.1)

proc goToEnd(a: App) =
  ## To the last frame, paused: the file isn't over, no next file or stopping.
  let p = a.player
  if not p.loaded or p.duration <= 0: return
  (a.padLen, a.padHeld) = (0.0, false)
  a.pause(report = false)
  p.holdEnd()
  a.seekTo(p.duration)

proc folderNeighbor(a: App, dir: int): string =
  let path = a.player.path.vgmFile  # a game audio file's song: the file's neighbors
  if path.len == 0 or not fileExists(path): return
  let files = mediaFilesIn(path.parentDir, isMediaFile)
  let i = files.find(path.absolutePath)
  let j = (if i < 0: files.find(path) else: i) + dir
  if j >= 0 and j < files.len: files[j] else: ""

proc playFolderFile(a: App, f: string) =
  ## A file beside the one playing, whose playlist held only it: it plays
  ## alone in the Default playlist, shown when the playing one was. Not
  ## inside inTab: it may show a playlist.
  let s = a.scratchTab
  let shown = a.tabPlaying notin 0 ..< a.tabs.len or a.tabPlaying == a.tabView
  template go() =
    if a.playlist.len > 1: a.undoPoint("Next file in folder")
    a.playlist = @[f]
    a.bindPlaylist("")
    a.selectOnly(-1)
    a.playIndex(0)
  if shown:
    a.showTab(s)
    go()
  else:
    a.inTab(s): go()

proc navigateLocal(a: App, dir: int) =
  ## Previous/next: walks the playing playlist (the queue first, going on),
  ## or the folder when the file is all it holds.
  if dir > 0 and a.playQueued(): return
  var folder = false
  a.inPlaying:
    if a.playlist.len > 1:
      var j = a.plIndex + dir
      if j < 0 or j >= a.playlist.len:
        j = if a.cfg.repeatForever and a.cfg.repeatMode == rmPlaylist:
              (j + a.playlist.len) mod a.playlist.len
            else: -1
      if j >= 0: a.playIndex(j)
    else: folder = true
  if folder:
    let f = a.folderNeighbor(dir)
    if f.len > 0: a.playFolderFile(f)
    else: a.osd(if dir > 0: "Last file in folder" else: "First file in folder")

proc navigate(a: App, dir: int) =
  # Each player has its own file; the folder step would rewrite a locked playlist.
  if not a.editLocked: a.navigateLocal(dir)

# --- task bar controls ------------------------------------------------------

proc mediaUrl(path: string): string =
  ## A local file as a file: URI, a link as it is.
  if path.len == 0 or "://" in path: path
  else: "file://" & path.absolutePath.split(DirSep).mapIt(it.encodeUrl(usePlus = false)).join("/")

proc mediaState(a: App): MediaState =
  let p = a.player
  result = MediaState(rate: p.speed, volume: p.volume / 100, position: p.timePos,
    duration: p.duration, url: p.path.vgmFile.cueFile.mediaUrl,
    # As the Controls bar's buttons.
    canPlay: p.loaded or a.cfg.recentFiles.len > 0, canPause: p.loaded,
    canSeek: p.loaded and p.duration > 0)
  result.canGoNext = p.loaded and not a.playlistLocked
  result.canGoPrevious = result.canGoNext
  result.status = if not p.loaded or p.stopped: msStopped
    elif p.playing or a.padRunning: msPlaying
    else: msPaused
  if p.loaded:
    # As observed: asked for, a player playing backward could keep the
    # window waiting out a keyframe's decoding.
    result.title = p.info.getOrDefault("media-title")
    result.artist = p.info.getOrDefault("metadata/by-key/Artist")
    result.album = p.info.getOrDefault("metadata/by-key/Album")
    # Its .m2c's over them (m2c).
    let side = a.playingSide
    for (field, key) in [(result.title.addr, "TITLE"), (result.artist.addr, "ARTIST"),
                         (result.album.addr, "ALBUM")]:
      if side.tags.getOrDefault(key).len > 0: field[] = side.tags[key].join("; ")
      elif key in side.cleared: field[] = ""
  if result.title.len == 0 and p.path.len > 0: result.title = p.path.fileTitle

proc snapVolume(old, nv: float): float =
  ## A volume change that would cross the soft cap (100) stops on it; the
  ## next change goes on from there.
  if (old < 100 and nv > 100) or (old > 100 and nv < 100): 100.0 else: nv

proc runMediaCommand(a: App, c: MediaCommand) =
  let p = a.player
  let s = a.mediaState
  case c.kind
  of mcPlay: (if s.canPlay: a.play())
  of mcPause: (if s.canPause: a.pause())
  of mcPlayPause: (if s.canPlay: a.playPause())
  of mcStop: (if p.loaded: a.stop())
  of mcNext: (if s.canGoNext: a.navigate(1))
  of mcPrevious: (if s.canGoPrevious: a.navigate(-1))
  of mcSeekBy: (if s.canSeek: a.seekTo(p.timePos + c.value))
  of mcSeekTo: (if s.canSeek and c.value >= 0 and c.value <= p.duration: a.seekTo(c.value))
  of mcVolume: p.setVolume(snapVolume(p.volume, c.value * 100))
  of mcRaise: a.window.activate()
  of mcQuit: a.window.closeRequested = true

proc runAction(a: App, act: KeyAction)  # below

proc syncGlobalKeys(a: App) =
  ## Every iteration: the global keys pressed, run like the window's own.
  ## Options' live edits wait for OK, so the desktop doesn't ask about each
  ## tick (KDE asks to confirm every new global key).
  let g = a.globalKeys
  if a.overlay != ovOptions and a.cfg.addedKeys != a.heldKeys:
    a.heldKeys = a.cfg.addedKeys
    g.setKeys(a.cfg.wantedKeys)
  for id in g.poll():
    let (ok, act) = actionOf(id)
    if ok:
      a.runAction(act)
      a.dirtyUntil = max(a.dirtyUntil, now() + 0.3)
  let report = g.takeReport()
  if report.len > 0: a.osd(report, 4)
  a.optionsDlg.canConfigureGlobal = g.canConfigure

proc syncMediaControls(a: App) =
  ## Every iteration; acts a few dozen times a second at most, as the bus
  ## needn't hear of every frame. A command shows on the bus at the next update.
  let t = now()
  if t >= a.mediaPollAt:
    a.mediaPollAt = t + 0.03
    for c in a.media.poll():
      a.runMediaCommand(c)
      a.dirtyUntil = max(a.dirtyUntil, now() + 0.3)
      a.mediaStateAt = min(a.mediaStateAt, t + 0.05)
  if t >= a.mediaStateAt:
    a.mediaStateAt = t + 0.25
    a.media.update(a.mediaState, t)

# --- playlist editing -------------------------------------------------------

proc insertEntries(a: App, entries: seq[string], at = -1, label = "Add"): int =
  ## Puts entries in the shown playlist at `at` (the end when out of range),
  ## as one undo step; returns where they went.
  result = if at < 0 or at > a.playlist.len: a.playlist.len else: at
  if entries.len == 0: return
  a.undoPoint(label & " " & countLabel(entries.len))
  a.playlist.insert(entries, result)
  if a.plIndex >= result: a.plIndex += entries.len
  if a.plSelected >= result: a.plSelected += entries.len
  for m in a.plMarks.mitems:
    if m >= result: m += entries.len

proc addToPlaylist(a: App, paths: seq[string], at = -1) =
  ## Inserts at `at` (appends when out of range) without touching playback;
  ## starts playing them when nothing is open.
  if a.editLocked: return
  let files = expandPaths(paths)
  if files.len == 0:
    a.osd("Nothing playable found")
    return
  let first = a.insertEntries(files, at)
  if not a.player.loaded: a.playIndex(first)
  else: a.osd(if files.len == 1: "Added to playlist" else: &"Added {files.len} files to playlist")

proc addFromClipboard(a: App) =
  ## Files and URLs on the clipboard, appended to the shown playlist.
  if a.editLocked: return
  let paths = a.clipboardPaths()
  if paths.len == 0: a.osd("Clipboard has no file to add")
  else: a.addToPlaylist(paths)

proc removeEntries(a: App, sel: seq[int], label = "Remove") =
  ## Takes out entries sel (in order) as one undo step; the selection goes
  ## to the entry after them.
  if sel.len == 0: return
  a.undoPoint(label & " " & countLabel(sel.len))
  for i in countdown(sel.high, 0): a.playlist.delete(sel[i])
  if a.plIndex in sel: a.plIndex = -1
  else: a.plIndex -= sel.countIt(it < a.plIndex)
  a.selectOnly(min(sel[0], a.playlist.len - 1))

proc removeSelected(a: App) =
  if a.editLocked: return
  a.removeEntries(a.plSelection)

proc cropToSelection(a: App) =
  ## Keeps only the selected entries.
  if a.editLocked: return
  let sel = a.plSelection
  if sel.len == 0: return
  var keep = newSeq[bool](a.playlist.len)
  for i in sel: keep[i] = true
  a.removeEntries(toSeq(0 ..< a.playlist.len).filterIt(not keep[it]), "Crop: remove")
  a.plMarks = if a.playlist.len > 1: toSeq(0 ..< a.playlist.len) else: @[]
  a.plSelected = if a.playlist.len > 0: 0 else: -1

proc removeDuplicates(a: App) =
  ## Each entry once, where it's first.
  if a.editLocked: return
  var seen: HashSet[string]
  var dups: seq[int]
  for i, p in a.playlist:
    if seen.containsOrIncl(p): dups.add i
  if dups.len == 0:
    a.osd("No duplicates")
    return
  a.removeEntries(dups, "Remove duplicates:")
  a.osd("Removed " & countLabel(dups.len, "duplicate"))

proc removeDeadItems(a: App) =
  ## The files that are gone (links stay).
  if a.editLocked: return
  var dead: seq[int]
  for i, p in a.playlist:
    if not p.entryExists: dead.add i
  if dead.len == 0:
    a.osd("No missing files")
    return
  a.removeEntries(dead, "Remove missing:")
  a.osd("Removed " & countLabel(dead.len, "missing file"))

proc sendSelected(a: App, target: int, move = false) =
  ## The selection, in order, to the end of playlist `target` (a new one,
  ## shown, for -1); moved rather than copied, it leaves this one.
  if a.editLocked: return
  let sel = a.plSelection
  if sel.len == 0 or target == a.tabView: return
  let paths = sel.mapIt(a.playlist[it])
  if move: a.removeEntries(sel, "Move")
  var name: string
  if target notin 0 ..< a.tabs.len:
    let ti = a.newPlaylist(show = false)
    a.tabs[ti].entries = paths
    name = a.tabs[ti].name
    a.showTab(ti)
  else:
    a.inTab(target): discard a.insertEntries(paths, -1, "Add")
    name = a.tabs[target].name
  a.osd((if move: "Moved " else: "Copied ") & countLabel(paths.len) & " to " & name)

proc reorderPlaylist(a: App, order: seq[int], label = "Move") =
  ## order[new position] = old index; the playing and selected entries follow.
  if a.editLocked: return
  if order == toSeq(0 ..< a.playlist.len): return
  a.undoPoint(label)
  let old = a.playlist
  var cur, sel = -1
  var marks: seq[int]
  for i, j in order:
    a.playlist[i] = old[j]
    if j == a.plIndex: cur = i
    if j == a.plSelected: sel = i
    if a.plMarks.binarySearch(j) >= 0: marks.add i
  a.plIndex = cur
  a.plSelected = sel
  a.plMarks = marks
  a.plReveal = true

type PlaylistMove = enum pmTop, pmUp, pmDown, pmBottom

proc canMove(a: App, up: bool): bool =
  ## Whether the selection is not already a block at that end.
  let sel = a.plSelection
  sel.len > 0 and (if up: sel[^1] != sel.high else: sel[0] != a.playlist.len - sel.len)

proc moveSelected(a: App, move: PlaylistMove) =
  ## The selected entries, in their order, one step or to an end; a block
  ## already at the edge stays put while the rest catch up.
  let sel = a.plSelection
  if sel.len == 0: return
  let n = a.playlist.len
  var picked = newSeq[bool](n)
  for i in sel: picked[i] = true
  var order = toSeq(0 ..< n)
  case move
  of pmTop: order = sel & order.filterIt(not picked[it])
  of pmBottom: order = order.filterIt(not picked[it]) & sel
  of pmUp:
    for i in 1 ..< n:
      if picked[order[i]] and not picked[order[i - 1]]: swap(order[i], order[i - 1])
  of pmDown:
    for i in countdown(n - 2, 0):
      if picked[order[i]] and not picked[order[i + 1]]: swap(order[i], order[i + 1])
  a.reorderPlaylist(order)

proc duplicateSelected(a: App) =
  ## Copies of the selected entries go right after the last one and become
  ## the selection.
  if a.editLocked: return
  let sel = a.plSelection
  if sel.len == 0: return
  let at = a.insertEntries(sel.mapIt(a.playlist[it]), sel[^1] + 1, "Duplicate")
  a.plSelected = at + max(0, sel.find(a.plSelected))
  a.plMarks = if sel.len > 1: toSeq(at ..< at + sel.len) else: @[]
  a.plReveal = true

proc selectAll(a: App) =
  if a.playlist.len == 0: return
  if a.plSelected notin 0 ..< a.playlist.len: a.plSelected = 0
  a.plMarks = toSeq(0 ..< a.playlist.len)

type PanelStop = enum
  psNone, psPlaylists, psEntries, psLibraries, psFiles

proc sideCollapsed(a: App): bool =
  ## The playlists' side column (the Playlist Manager) is on but collapsed:
  ## hidden completely, an arrow on the panel's left edge restores it.
  a.cfg.playlistTabsSide and a.cfg.playlistSideCollapsed

proc managerShown(a: App): bool = a.cfg.playlistTabsSide and not a.cfg.playlistSideCollapsed

proc panelStops(a: App): seq[PanelStop] =
  ## The places Tab moves the keyboard through, in order: the playlists'
  ## side column (Playlists in a Side Column), the playlist's entries, the
  ## libraries' column and the Library's files.
  if a.cfg.showPlaylist and not a.playlistLocked:
    if a.managerShown: result.add psPlaylists
    result.add psEntries
  if a.cfg.showLibrary: result.add [psLibraries, psFiles]

proc panelStop(a: App): PanelStop =
  ## The place holding the keyboard (its arrows, Enter...), psNone for none.
  if a.plSideKeys: psPlaylists
  elif a.plArrows: psEntries
  elif a.libCatKeys: psLibraries
  elif a.libArrows: psFiles
  else: psNone

proc typingStop(a: App): PanelStop =
  ## The list or column typing jumps in (typeAhead): the one holding the
  ## arrows, else the playlist's entries or the Library's files when that
  ## panel was clicked last; psNone while neither panel (shown) has the
  ## keyboard, the keys then running their commands.
  let pl = a.cfg.showPlaylist and not a.playlistLocked
  case a.panelStop
  of psPlaylists: (if pl and a.managerShown: psPlaylists else: psNone)
  of psEntries: (if pl: psEntries else: psNone)
  of psLibraries, psFiles: (if a.cfg.showLibrary: a.panelStop else: psNone)
  of psNone:
    if a.plFocused and pl: psEntries
    elif a.libFocused and a.cfg.showLibrary: psFiles
    else: psNone

proc focusPanel(a: App, stop: PanelStop) =
  ## Gives that place the keyboard (psNone: none of them): its arrows, Enter
  ## and Ctrl keys, until Escape or a click elsewhere.
  a.typeText = ""
  a.plFocused = stop in {psPlaylists, psEntries}
  a.plSideKeys = stop == psPlaylists
  a.plArrows = stop == psEntries
  a.libFocused = stop in {psLibraries, psFiles}
  a.libCatKeys = stop == psLibraries
  a.libArrows = stop == psFiles
  if stop == psPlaylists: a.tabSeen = -1  # the playlist shown into view
  if stop == psEntries and a.plSelected in 0 ..< a.playlist.len: a.plReveal = true
  if stop == psLibraries: a.libCatReveal = true
  if stop == psFiles: a.libReveal = true
  a.dirtyUntil = max(a.dirtyUntil, now() + 0.1)

proc setSideCollapsed(a: App, on: bool, save = true) =
  ## Collapses the playlists' side column (the entries take its room) or
  ## restores it at the width it had.
  if a.cfg.playlistSideCollapsed == on: return
  a.cfg.playlistSideCollapsed = on
  if on and a.plSideKeys: a.focusPanel(psEntries)
  if not on:
    a.tabSeen = -1  # the shown playlist into view
    a.sideRestoredAt = now()
  a.dirtyUntil = max(a.dirtyUntil, now() + 0.1)
  if save: a.cfg.save()

proc restoreSideItem(a: App, m: MenuNode) =
  ## Restore Playlist Manager, on top of the playlist panel's menus while
  ## its side column is collapsed: contextual (purple), a separator under it.
  if not a.sideCollapsed or a.playlistLocked: return
  m.item("Restore Playlist Manager", action = proc () = a.setSideCollapsed(false))
  m.markContextual()
  m.sep()

proc showTagProps(a: App)  # Playlist > Properties, below

proc playlistKeys(a: App): bool =
  ## Ctrl+A, Ctrl+D and Ctrl+Shift+Up/Down/Home/End while the playlist has
  ## the focus, and Up/Down, Enter and Shift+Enter (Properties) while it
  ## holds the arrows (plArrows: clicked or reached with Tab, until Escape);
  ## true when one was taken.
  ## In the playlists' side column Up/Down/Home/End show another playlist
  ## and Enter goes on to its entries.
  let w = a.window
  let pressed = w.buttonPressed
  if a.plSideKeys and a.managerShown and a.cfg.showPlaylist and not a.playlistLocked and
      a.tabs.len > 0 and not (w.ctrl or w.alt or w.shiftDown):
    var to = -1
    if pressed[KeyUp]: to = max(0, a.tabView - 1)
    elif pressed[KeyDown]: to = min(a.tabs.high, a.tabView + 1)
    elif pressed[KeyHome]: to = 0
    elif pressed[KeyEnd]: to = a.tabs.high
    elif pressed[KeyEnter] or pressed[NumpadEnter]:
      a.focusPanel(psEntries)
      return true
    if to >= 0:
      if to != a.tabView: a.showTab(to)
      return true
  # Shift+Enter: the selection's Properties (tags), opened on Metadata.
  if a.plArrows and a.cfg.showPlaylist and a.playlist.len > 0 and w.shiftDown and
      not (w.ctrl or w.alt) and (pressed[KeyEnter] or pressed[NumpadEnter]) and
      a.plSelected in 0 ..< a.playlist.len:
    a.showTagProps()
    return true
  if a.plArrows and a.cfg.showPlaylist and not a.playlistLocked and a.playlist.len > 0 and
      not (w.ctrl or w.alt or w.shiftDown):
    if pressed[KeyUp] or pressed[KeyDown]:
      let step = if pressed[KeyUp]: -1 else: 1
      a.selectOnly(clamp(a.plSelected + step, 0, a.playlist.high))
      a.plReveal = true
      return true
    if (pressed[KeyEnter] or pressed[NumpadEnter]) and a.plSelected in 0 ..< a.playlist.len:
      a.playIndex(a.plSelected)
      return true
  if not (a.plFocused and a.cfg.showPlaylist) or a.playlistLocked or not w.ctrl or w.alt:
    return
  result = true
  if w.shiftDown:
    if pressed[KeyUp]: a.moveSelected(pmUp)
    elif pressed[KeyDown]: a.moveSelected(pmDown)
    elif pressed[KeyHome]: a.moveSelected(pmTop)
    elif pressed[KeyEnd]: a.moveSelected(pmBottom)
    else: result = false
  elif pressed[KeyA]: a.selectAll()
  elif pressed[KeyD]: a.duplicateSelected()
  else: result = false

proc probeInfo(a: App, path: string): MediaInfo =
  ## Duration and video size, probed once per file (streams are not probed).
  if path in a.mediaInfo: return a.mediaInfo[path]
  if not path.contains("://"):
    if a.prober == nil: a.prober = newProber()
    result = a.prober.probe(path)
  a.mediaInfo[path] = result

proc fileSize(a: App, path: string): int64 =
  ## Size in bytes, read once per file; -1 for streams and unreadable files.
  if path in a.fileSizes: return a.fileSizes[path]
  result = -1
  if not path.contains("://"):
    try: result = getFileSize(path)
    except OSError: discard
  a.fileSizes[path] = result

proc probeNext(a: App, visible: Slice[int]) =
  ## Starts the background probe of the next file the playlist columns need,
  ## visible rows first; releases the prober's file once all are known.
  if a.prober != nil and a.prober.pending.len > 0: return
  var next = ""
  for i in visible:
    let p = a.playlist[i]
    if not p.contains("://") and p notin a.mediaInfo: next = p; break
  if next.len == 0:
    for p in a.playlist:
      if not p.contains("://") and p notin a.mediaInfo: next = p; break
  if next.len == 0:
    a.prober.finish()
    return
  if a.prober == nil: a.prober = newProber()
  if a.prober != nil: a.prober.start(next)

proc pickOpen(a: App): bool

proc probePickFiles(a: App) =
  ## Starts the background probe of the next file a Run window's file list
  ## shows without its length and picture size.
  if not a.pickOpen or a.prober != nil and a.prober.pending.len > 0: return
  for files in a.pickDlg.files:
    for f in files:
      if f in a.mediaInfo: continue
      if a.prober == nil: a.prober = newProber()
      if a.prober != nil: a.prober.start(f)
      return

proc noteLink(a: App, url: string, title = "", m = MediaInfo(), looked = false) =
  ## Keeps what was found out about a link in the media cache.
  let e = a.linkInfos.mgetOrPut(url.linkKey, LinkInfo()).addr
  if title.len > 0: e.title = title
  if m.duration > 0: e.duration = m.duration
  if m.width > 0 and m.height > 0: (e.width, e.height) = (m.width, m.height)
  if m.audioBitrate > 0: e.audioBitrate = m.audioBitrate
  e.looked = e.looked or looked
  e.noted = epochTime()
  a.linkInfosChanged = true

proc saveLinkInfos(a: App) =
  if a.linkInfosChanged:
    a.linkInfos.save()
    a.linkInfosChanged = false

proc readLinkInfos(a: App) =
  ## Gives new playlist entries what the media cache has of their links, by
  ## video id however they're spelled; those it has all of aren't looked up.
  for p in a.playlist:
    if a.linkInfosRead.containsOrIncl(p) or not p.isWebLink: continue
    let (c, s) = (a.linkInfos.lookup(p), a.saved.lookup(p))
    let title = if c.title.len > 0: c.title else: s.title
    if title.len > 0 and p notin a.linkTitles: a.linkTitles[p] = title
    let m = a.mediaInfo.mgetOrPut(p, MediaInfo()).addr
    if m.duration <= 0: m.duration = if c.duration > 0: c.duration else: s.duration
    if m.width == 0: (m.width, m.height) = (c.width, c.height)
    if m.audioBitrate == 0: m.audioBitrate = c.audioBitrate
    if c.looked and m.duration > 0 and p in a.linkTitles: a.ytInfoTried.incl p

proc infoNext(a: App, visible: Slice[int]) =
  ## Starts looking up the titles, durations and sizes of the YouTube videos
  ## the playlist columns lack (a playlist's listing has no sizes), a few at
  ## a time, visible rows first.
  const Batch = 8
  if a.ytInfo.running: return
  a.readLinkInfos()
  let wantSize = pfDimensions in a.plColumns
  let wantBitrate = pfAudioBitrate in a.plColumns
  var links: seq[string]
  let need = proc (p: string): bool =
    if p in a.ytInfoTried or p in links or p.youtubeId.len == 0: return false
    let m = a.mediaInfo.getOrDefault(p)
    m.duration <= 0 or p notin a.linkTitles or (wantSize and m.width == 0) or
      (wantBitrate and m.audioBitrate == 0)
  for i in visible:
    if links.len < Batch and need(a.playlist[i]): links.add a.playlist[i]
  for p in a.playlist:
    if links.len < Batch and need(p): links.add p
  if links.len == 0: return
  let exe = findYtdlp(a.cfg.ytdlp)
  if exe.len == 0: return
  for p in links: a.ytInfoTried.incl p
  a.ytInfoLinks = links
  a.ytInfo = videoInfos(exe, links, a.ytCookies.getOrDefault(links[0]))

proc pollYtInfo(a: App) =
  ## Collects what was found so far, keeps it and redraws to show it.
  let j = a.ytInfo
  if j == nil or not j.poll(): return
  a.dirtyUntil = max(a.dirtyUntil, now() + 0.05)
  for (id, dur, w, h, abr, title) in j.infos:
    for p in a.ytInfoLinks:
      if p.youtubeId != id: continue
      var m = a.mediaInfo.mgetOrPut(p, MediaInfo()).addr
      if dur > 0: m.duration = dur
      if w > 0 and h > 0: (m.width, m.height) = (w, h)
      if abr > 0: m.audioBitrate = abr
      if title.len > 0 and p notin a.linkTitles: a.linkTitles[p] = title
      a.noteLink(p, title, m[], looked = true)
  j.infos.setLen 0
  if not j.running: a.ytInfo = nil

proc waveTrack(a: App): tuple[stream: int, file: string, id: int] =
  ## The audio track playing: its place among the file's own audio streams,
  ## or an added track's file; id 0 when none plays.
  var n = 0
  for t in a.player.tracks:
    if t.kind != "audio": continue
    if t.selected: return (if t.external: (0, t.file, t.id) else: (n, "", t.id))
    if not t.external: inc n

proc waveSource(a: App): WaveSource =
  ## What the seek bar's waveform shows: the sound playing, as decoded from
  ## the file (a cue track's stretch of its album's), else file "": a link,
  ## no audio track playing.
  let p = a.player
  let (stream, ext, id) = a.waveTrack
  if id == 0: return
  result = WaveSource(duration: p.duration, stream: stream)
  if ext.len > 0:
    if not ext.contains("://"): result.file = ext
  elif p.path.contains("://"): discard
  elif a.isMidi:
    if a.midiFont.len > 0: (result.file, result.font) = (p.path, a.midiFont)
  elif p.path.isCueEntry:
    let (sheet, i) = p.path.cueTrack
    if i >= 0:
      let (start, length) = sheet.span(i)
      (result.file, result.start, result.length) = (sheet.audio, start, max(0.0, length))
  elif p.source.startsWith("mmpvgm://"): (result.file, result.game) = (p.path, true)
  else: result.file = p.path

proc waveLink(a: App) =
  ## A link's waveform: all of it that's at hand, from the files its stream
  ## was saved in (websave). Decodes the next stretch of them not in it yet,
  ## the saved files first, then the one being written, followed as it grows.
  let p = a.player
  let w = a.wave
  let recOn = a.recUrl == p.path and a.rec.file.len > 0
  if not w.done:
    # The file followed is written out: the rest comes from it as saved.
    if w.src.follow and not (recOn and a.rec.file == w.src.file):
      if a.waveRecGone == 0: a.waveRecGone = now()
      elif now() - a.waveRecGone > 1.5: w.stop()
    return
  if a.waveAsked:  # just ended
    a.waveAsked = false
    a.waveNext = now() + 0.25
    if w.src.follow:
      a.waveFollowSize = try: getFileSize(w.src.file) except OSError: -1
    elif w.reach <= w.src.at + 0.05:
      a.waveTried.add w.src.file & "@" & formatFloat(w.src.start, ffDecimal, 1)
  if now() < a.waveNext: return
  var parts: seq[tuple[file: string, start, stop: float]]
  for g in a.savedIn(p.path).segs:
    if not (recOn and g.file == a.rec.file): parts.add (g.file, g.start, g.stop)
  parts.sort(proc (x, y: tuple[file: string, start, stop: float]): int = cmp(x.start, y.start))
  if recOn: parts.add (a.rec.file, a.rec.start, a.rec.stop)
  for i, g in parts:
    let growing = recOn and i == parts.high
    # The first time in it not decoded, and where decoded resumes after it.
    var (t, ahead) = (g.start, g.stop)
    for c in w.covered:
      if c[1] <= t: continue
      if c[0] <= t + 0.05: t = c[1]
      else:
        ahead = min(ahead, c[0])
        break
    if t >= g.stop - (if growing: 1.0 else: 0.1): continue
    let start = t - g.start
    if g.file & "@" & formatFloat(start, ffDecimal, 1) in a.waveTried: continue
    if growing:  # followed to no more since: not again until it grows
      let size = try: getFileSize(g.file) except OSError: -1
      if size < 0 or size == a.waveFollowSize: continue
    w.more(WaveSource(file: g.file, start: start, at: t, follow: growing,
                      length: if growing or ahead >= g.stop: 0.0 else: ahead - t + w.bucket))
    (a.waveAsked, a.waveRecGone) = (true, 0.0)
    return

proc pollWaveform(a: App) =
  ## Keeps the seek bar's waveform that of the sound playing, while shown:
  ## decoded anew for another file or audio track (or taken from the last
  ## few decoded), and redrawn as it fills.
  let p = a.player
  var linked = false  # a link's own sound: from its saved files
  let key =
    if not (a.cfg.seekWaveform and a.cfg.showSeekBar and p.loaded) or p.opening or
       p.duration <= 0: ""
    else:
      let tr = a.waveTrack
      linked = tr.file.len == 0 and p.path.isWebLink
      if tr.id == 0: ""
      else: p.path & "\x00" & $tr.id & "\x00" & tr.file &
              (if linked: "\x00" & a.linkFormat(p.path) else: "")
  if key != a.waveKey:
    let old = a.wave
    let keep = old != nil and (if old.parts: old.filled > 0 else: old.done and old.error.len == 0)
    old.stop()
    if keep and a.waveCache.allIt(it[0] != a.waveKey):
      a.waveCache.add (a.waveKey, old)
      if a.waveCache.len > 4: a.waveCache.delete 0
    a.waveKey = key
    a.wave = nil
    a.waveTried.setLen 0
    (a.waveNext, a.waveAsked, a.waveFollowSize) = (0.0, false, -1'i64)
    if key.len > 0:
      for (k, wv) in a.waveCache:
        if k == key: a.wave = wv
      if a.wave == nil:
        if linked: a.wave = waveform.empty(p.duration)
        else:
          let src = a.waveSource
          if src.file.len > 0: a.wave = waveform.request(src)
    a.dirtyUntil = max(a.dirtyUntil, now() + 0.05)
  if a.wave != nil and a.wave.poll():
    a.dirtyUntil = max(a.dirtyUntil, now() + 0.05)
  if a.wave != nil and a.wave.parts: a.waveLink()

proc pollProbe(a: App) =
  ## Collects a finished background probe and redraws to show it.
  if a.prober == nil or a.prober.pending.len == 0: return
  let path = a.prober.pending
  if a.prober.poll():
    a.mediaInfo[path] = a.prober.info
    a.dirtyUntil = max(a.dirtyUntil, now() + 0.05)

proc rowName(a: App, path: string): string =
  ## A playlist row's name: a link's title when known, else the file's.
  if a.ytList.running and a.ytList.url == path and path.youtubeId.len == 0:
    "Loading playlist..."
  elif path in a.linkTitles: a.linkTitles[path]
  elif path.isWebLink and a.saved.lookup(path).title.len > 0: a.saved.lookup(path).title
  elif a.mediaInfo.getOrDefault(path).title.len > 0: a.mediaInfo[path].title
  else: path.fileTitle

proc sortPlaylist(a: App, by: PlaylistField, selection = false) =
  ## Sorts ascending, or descending when already in ascending order. With
  ## `selection` and two or more entries selected, only those are sorted,
  ## among the places they hold; the rest stay where they are.
  if a.editLocked: return
  let n = a.playlist.len
  if n < 2: return
  let sel = if selection: a.plSelection else: @[]
  let picked = if sel.len >= 2: sel else: toSeq(0 ..< n)
  var keys = newSeq[(float, float)](n)
  var names = newSeq[string](n)
  for i in picked:
    let p = a.playlist[i]
    case by
    of pfFilename: names[i] = p.extractFilename
    of pfSize: keys[i] = (a.fileSize(p).float, 0.0)
    of pfName, pfDuration, pfDimensions, pfAudioBitrate, pfTrack, pfDisc, pfArtist, pfYear, pfAlbum:
      let m = a.probeInfo(p)
      case by
      of pfName: names[i] = a.rowName(p)
      of pfArtist: names[i] = m.artist
      of pfAlbum: names[i] = m.album
      of pfDuration: keys[i] = (m.duration, 0.0)
      of pfDimensions: keys[i] = (float(m.width * m.height), m.width.float)
      of pfAudioBitrate: keys[i] = (m.audioBitrate, 0.0)
      of pfTrack: keys[i] = (m.track.float, 0.0)
      of pfDisc: keys[i] = (m.disc.float, m.track.float)
      of pfYear: keys[i] = (m.year.float, 0.0)
      else: discard
  if by notin {pfFilename, pfSize}: a.prober.finish()
  let byName = by in {pfName, pfFilename, pfArtist, pfAlbum}
  let byKey = proc (i, j: int): int =
    if byName: naturalCmp(names[i], names[j]) else: cmp(keys[i], keys[j])
  let ascending = (0 ..< picked.len - 1).toSeq.allIt(byKey(picked[it], picked[it + 1]) <= 0)
  var sorted = picked
  sorted.sort(byKey, if ascending: Descending else: Ascending)
  var order = toSeq(0 ..< n)
  for k, place in picked: order[place] = sorted[k]
  a.reorderPlaylist(order, (if sel.len >= 2: "Sort Selection by " else: "Sort by ") &
    PlaylistFields[by].label)

proc clearPlaylist(a: App) =
  ## Empties the playlist; the open file keeps playing.
  if a.editLocked or a.playlist.len == 0: return
  a.undoPoint("Clear " & countLabel(a.playlist.len))
  a.playlist.setLen 0
  a.plIndex = -1
  a.selectOnly(-1)
  a.plScroll = 0

proc randomizePlaylist(a: App) =
  var order = toSeq(0 ..< a.playlist.len)
  order.shuffle()
  a.reorderPlaylist(order, "Randomize")

proc spawn(a: App, cmd: string, args: varargs[string]) =
  if findExe(cmd).len == 0:
    stderr.writeLine "not found: ", cmd
    return
  # poDaemon: no console window flashes up on Windows.
  const opts = when defined(windows): {poUsePath, poParentStreams, poDaemon}
               else: {poUsePath, poParentStreams}
  try:
    a.children.add startProcess(cmd, args = @args, options = opts)
  except OSError as e:
    stderr.writeLine "cannot run ", cmd, ": ", e.msg

proc showInFolder(a: App, paths: seq[string]) =
  ## Opens the file manager on the files' folder with them selected (on
  ## Windows only the first: explorer.exe /select takes one).
  let paths = paths.filterIt(it.len > 0 and not it.contains("://")).mapIt(it.absolutePath)
  if paths.len == 0: return
  when defined(windows):
    a.spawn("explorer.exe", "/select," & paths[0])
  else:
    # FileManager1 (Dolphin, Nautilus, ...) selects the files; else just open the
    # folder. The URIs are percent-encoded: no comma splits one.
    if findExe("dbus-send").len > 0 and execCmdEx("dbus-send --session --print-reply " &
        "--dest=org.freedesktop.FileManager1 /org/freedesktop/FileManager1 " &
        "org.freedesktop.FileManager1.ShowItems array:string:" &
        quoteShell(paths.mapIt(it.fileUri).join(",")) & " string:").exitCode == 0:
      return
    a.spawn("xdg-open", paths[0].parentDir)

proc showInFolder(a: App, path: string) =
  ## Opens the file manager on path's folder with the file selected.
  a.showInFolder(@[path])

proc openFolder(a: App, dir: string) =
  ## Opens the file manager on dir, made first should it not be there.
  try: createDir(dir)
  except OSError: discard
  when defined(windows): a.spawn("explorer.exe", dir)
  else: a.spawn("xdg-open", dir)

when defined(windows):
  proc runPowerAction(a: App) =
    case a.afterPlayback
    of apMonitorOff: a.window.monitorOff()
    of apSleep, apHibernate:
      if not suspend(a.afterPlayback == apHibernate):
        a.osd("Windows refused to " &
          (if a.afterPlayback == apSleep: "sleep" else: "hibernate"))
    of apShutdown: a.spawn("shutdown", "/s", "/t", "0")
    of apLogOff: a.spawn("shutdown", "/l")
    of apLock: lockSession()
    else: discard
else:
  proc runPowerAction(a: App) =
    case a.afterPlayback
    of apMonitorOff:
      if findExe("kscreen-doctor").len > 0: a.spawn("kscreen-doctor", "--dpms", "off")
      else: a.spawn("xset", "dpms", "force", "off")
    of apSleep: a.spawn("systemctl", "suspend")
    of apHibernate: a.spawn("systemctl", "hibernate")
    of apShutdown: a.spawn("systemctl", "poweroff")
    of apLogOff:
      if findExe("qdbus6").len > 0:
        a.spawn("qdbus6", "org.kde.Shutdown", "/Shutdown", "org.kde.Shutdown.logout")
      else:
        a.spawn("loginctl", "terminate-session", getEnv("XDG_SESSION_ID"))
    of apLock: a.spawn("loginctl", "lock-session")
    else: discard

proc runAfterPlayback(a: App) =
  case a.afterPlayback
  of apNothing: discard
  of apNextInFolder:
    let f = a.folderNeighbor(1)
    if f.len > 0: a.playFolderFile(f)
  of apExit: a.window.closeRequested = true
  else: a.runPowerAction()

proc afterEof(a: App) =
  ## The file ended: the queue's next, else the playing playlist's. Stop
  ## after current stops there instead; Pause after current has what comes
  ## next wait paused at its start (with Repeat File, this file again).
  let mode = a.afterCurrent
  if mode != acOff and not a.afterCurrentKept:
    a.afterCurrent = acOff
    a.applyLoop()
  if mode == acStop:
    a.stop()
    a.osd("Stopped after current")
    return
  let hold = mode == acPause
  if hold and a.fileLoops:
    a.pause(report = false)
    a.seekTo(0)
    a.osd("Paused after current")
    return
  defer:
    if hold and a.player.opening:  # something comes next: it opens paused
      a.pauseOnLoad = true
      a.player.h.setProp("pause", true)
      a.osd("Paused after current")
  if a.playQueued(): return
  var over = false
  a.inPlaying:
    if a.cfg.repeatForever and a.cfg.repeatMode == rmPlaylist and a.playlist.len > 0:
      if a.cfg.repeatPingPong and a.playlist.len > 1:
        # Ping-pong: back the other way from either end.
        if a.plIndex + a.plDir notin 0 ..< a.playlist.len: a.plDir = -a.plDir
        a.playIndex(clamp(a.plIndex + a.plDir, 0, a.playlist.len - 1))
      else: a.playIndex((a.plIndex + 1) mod a.playlist.len)
    elif a.plIndex + 1 < a.playlist.len:
      a.playIndex(a.plIndex + 1)
    else: over = true
  if over: a.runAfterPlayback()

proc shortAudioPad(a: App): float =
  ## Seconds of silence owed after this file: it is a very short audio file
  ## (Options > Audio Files) and the end of it goes on to another item.
  let p = a.player
  if not a.cfg.shortAudioDelay or not p.loaded or p.hasRealVideo or p.duration <= 0 or
     p.duration * 1000 >= a.cfg.shortAudioMs: return
  if p.partEnd > 0 or a.pingPongFile or a.abLoop or a.playlistLocked: return
  if a.fileLoops: return  # mpv loops it: no end
  if a.afterCurrent != acOff: return  # stops or pauses there
  let n = a.playingCount
  let next = a.queue.len > 0 or a.cfg.repeatForever and n > 0 or a.playingIndex + 1 < n or
    a.afterPlayback == apNextInFolder and a.folderNeighbor(1).len > 0
  if next: a.cfg.shortAudioMs / 1000 else: 0

proc tickPad(a: App) =
  ## The delay after a short file: over, or called off by leaving the end.
  if a.padLen == 0: return
  let p = a.player
  if not (p.loaded and p.eofReached and not p.stopped):
    # Sought away: mpv paused itself at the end, the delay was still playing.
    if p.loaded and not p.stopped and not p.opening and not a.padHeld:
      p.h.setProp("pause", false)
    a.padLen = 0
    a.padHeld = false
  elif a.padElapsed >= a.padLen:
    a.padLen = 0
    a.afterEof()
  else: a.dirtyUntil = max(a.dirtyUntil, now() + 0.05)  # the stripes filling

proc gaplessFile(path: string): bool =
  ## Audio mpv can go on to by itself, gapless: a cue sheet's track, or an
  ## audio file on disk (not MIDI or a module, played through streams of
  ## their own, or a link).
  if path.isCueEntry: return path.cueSource.len > 0
  if path.vgmFile.isVgmPath: return vgm.entryExists(path) or fileExists(path)
  not path.contains("://") and fileExists(path) and
    path.splitFile.ext.toLowerAscii.strip(chars = {'.'}) in AudioExtensions

proc gaplessTarget(a: App): GapNext =
  ## The entry afterEof would play at the end of this file, when both are
  ## audio played straight through: mpv then goes on to it itself, with no
  ## silence between. Path "" when the end is the app's to handle (videos,
  ## loops, the queue, a short file's delay, synchronized players...).
  let p = a.player
  if not p.loaded or p.opening or p.stopped or p.backward or p.hidden or p.endHold or
     a.tnState notin {tnOff, tnParking, tnParked} or
     p.partEnd > 0 or p.hasRealVideo or not p.path.gaplessFile or
     p.source.len > 0 and not p.source.startsWith("edl://") and
     not p.source.startsWith("mmpaud://"): return
  if a.queue.len > 0 or a.playlistLocked or a.abLoop or a.pingPongFile or
     a.cfg.repeatPingPong or a.fileLoops or
     a.afterCurrent != acOff: return
  if a.shortAudioPad > 0: return
  let ti = if a.tabPlaying in 0 ..< a.tabs.len: a.tabPlaying else: a.tabView
  let entries = a.tabEntries(ti)
  let at = if ti == a.tabView: a.plIndex else: a.tabs[ti].index
  let n = entries.len
  let i = if at + 1 < n: at + 1
          elif a.cfg.repeatForever and a.cfg.repeatMode == rmPlaylist and n > 0: 0
          else: -1
  if i >= 0: result = GapNext(path: entries[i], tab: a.tabs[ti].id, i: i)
  elif a.afterPlayback == apNextInFolder: result = GapNext(path: a.folderNeighbor(1), folder: true)
  if result.path.len == 0 or not result.path.gaplessFile: return GapNext()
  result.start = a.rememberedTime(result.path)

proc queueGapless(a: App) =
  ## Near the end of an audio file, the next one goes into mpv's playlist,
  ## for mpv to play straight after it; looked at again as the playlist or
  ## the settings may change meanwhile.
  let p = a.player
  let left = (p.duration - p.timePos) / max(p.speed, 0.01)
  if p.nextPath.len == 0 and not (p.loaded and p.duration > 0 and left < 15):
    p.queueNext("")  # gapless audio off, once a file it went on to plays
    return
  if now() < a.gapCheckAt: return
  a.gapCheckAt = now() + 0.25
  let t = a.gaplessTarget
  let aud = if t.path.isAudFile: wsaud.prepare(t.path) else: ""
  let game = if t.path.vgmFile.isVgmPath: vgm.prepare(t.path) else: ""
  p.resumeMin = a.resumeMin  # its start remembered: see Player.resumed
  if t.path.isCueEntry:
    p.queueNext(t.path, t.start, "force-media-title=" & quoted(t.path.fileTitle), t.path.cueSource,
      resumed = true)
  elif aud.len > 0:
    p.queueNext(t.path, t.start, "force-media-title=" & quoted(t.path.fileTitle), aud, resumed = true)
  elif game.len > 0:
    p.queueNext(t.path, t.start, "force-media-title=" & quoted(t.path.fileTitle), game, resumed = true)
  else: p.queueNext(t.path, t.start, resumed = true)
  if p.nextPath == t.path: a.gapNext = t

proc adoptGapless(a: App) =
  ## mpv went on to the queued file by itself: it becomes the entry playing,
  ## as afterEof would have had it, without being opened again.
  let p = a.player
  if not p.advanced: return
  p.advanced = false
  let t = a.gapNext
  a.gapNext = GapNext()
  a.gapCheckAt = 0
  if a.cfg.rememberTime and p.endedPath.len > 0:  # played to its end: forgotten
    a.positions = loadPositions()
    a.positions.del(p.endedPath)
    a.positions.save()
  a.adopting = true
  defer: a.adopting = false
  if t.path == p.path and t.folder:
    a.playFolderFile(t.path)
    return
  let ti = if t.path == p.path: a.tabAt(t.tab) else: -1
  var found = false
  if ti >= 0:
    a.inTab(ti):
      let j = if t.i in 0 ..< a.playlist.len and a.playlist[t.i] == t.path: t.i
              else: a.playlist.find(t.path)
      if j >= 0:
        found = true
        a.playIndex(j, t.start)
  if not found:  # taken out of the playlist meanwhile: it plays all the same
    a.resumedAt = t.start
    a.cfg.addRecent(p.path)
    a.updateTitle()

proc turnSelf(a: App, back: bool)

proc handleEof(a: App) =
  let p = a.player
  a.tickPad()
  # mpv goes on to the queued file itself (queueGapless); its end may show
  # for a moment before.
  if p.nextPath.len > 0: return
  if not (p.loaded and p.eofReached and not p.eofHandled and not p.stopped): return
  p.eofHandled = true
  if p.partEnd > 0:  # the end of a link's saved part: the stream goes on
    p.beyond = p.timePos
    return
  # At either end of the file: turn around (seamlessly, turnTick, when the
  # standby is running up for it). Stop or Pause after current takes the
  # forward end as the file's.
  if a.tnState in {tnReady, tnRolling}: return
  if a.pingPongFile and not (a.afterCurrent != acOff and not p.backward) or a.pingPongAb:
    a.turnSelf(not p.backward)
    p.h.setProp("pause", false)
    return
  # Played in reverse (the Play button) back to the start: it waits there,
  # paused, facing forward.
  if p.backward:
    p.setBackward(false)
    p.h.setProp("pause", true)
    return
  # A synchronized player's file may be shorter than the master's: it waits at
  # the end (clamped) until the group seeks back.
  if a.playlistLocked: return
  a.padLen = a.shortAudioPad
  if a.padLen > 0: a.padAt = now()
  else: a.afterEof()

proc volumeStep(a: App, up: bool) =
  ## Soft cap 100, hard cap 200: the volume step (default 5) below the soft
  ## cap, +2 above it, and the volume step down, stopping on 100 either way.
  let v = a.player.volume
  let st = a.cfg.volumeStep
  let nv = snapVolume(v,
    if up: (if v < 100: v + st else: min(v + 2, 200))
    else: max(v - st, 0))
  a.player.setVolume(nv)
  a.osd(&"Volume: {nv:g}%")

proc setMute(a: App, on: bool) =
  a.player.h.setProp("mute", on)
  a.osd(if on: "Mute" else: "Unmute")

proc changeRate(a: App, dir: float) =
  if not a.player.loaded: return
  let s = clamp(a.baseSpeed + dir * a.cfg.rateStep, 0.1, 100.0)  # 100 = mpv's own maximum
  a.player.h.setProp("speed", s)
  if a.isSlave: a.clock.speed = s
  a.syncSend("speed", $s)
  a.osd(&"Speed: {s:.2f}x")

proc pickLang(a: App, url, lang: string)

proc cycleTrack(a: App, kind: string, up: bool) =
  if a.player.loaded:
    if kind == "aid":
      # a link's languages are its audio tracks
      let langs = audioLanguages(a.qualitiesOf(a.player.path).audio)
      if a.player.path.isWebLink and langs.len > 1:
        let rows = a.audioRows(a.player.path)
        let cur = langs.mapIt(it.lang).find(rows[0].lang)
        let next = langs[(cur + (if up: 1 else: -1) + langs.len) mod langs.len]
        a.pickLang(a.player.path, next.lang)
        a.osd("Audio: " & next.langName)
        return
      # audio cycles through its tracks only, never landing on "no"
      var ids: seq[int]
      for t in a.player.tracks:
        if t.kind == "audio": ids.add t.id
      if ids.len == 0: return
      let cur = ids.find(a.player.selectedTrack("audio"))
      let next =
        if cur < 0: (if up: ids[0] else: ids[^1])
        else: ids[(cur + (if up: 1 else: -1) + ids.len) mod ids.len]
      if a.osdApart:
        a.player.h.setProp("aid", $next)
        a.player.expandText("aid: ${aid}")
      else:
        a.player.h.commandStr("osd-msg set aid " & $next)
      return
    if a.osdApart:
      a.player.h.commandStr("cycle " & kind & (if up: " up" else: " down"))
      # mpv's own message for it, shown by the OSD layer
      a.player.expandText(kind & ": ${" & kind & "}")
    else:
      a.player.h.commandStr("osd-msg cycle " & kind & (if up: " up" else: " down"))

proc trackProp(prop: string): string =
  ## The mpv property a track choice goes to. A video track's is the open
  ## file's alone: turning it off mustn't hold for the files after (Always
  ## Disable is for that).
  if prop == "vid": "file-local-options/vid" else: prop

proc setTrack(a: App, prop: string, id: int) =
  a.player.h.setProp(trackProp(prop), if id <= 0: "no" else: $id)

proc applyNoVideo(a: App) =
  ## Video Track > Always Disable, on both players: the standby may take over.
  a.player.setNoVideo(a.cfg.noVideo)
  if a.standby != nil: a.standby.setNoVideo(a.cfg.noVideo)

proc stepsSamples(a: App): bool =
  ## No frames to step (no video track on, or only a cover): the frame keys
  ## step the sound's samples instead.
  let p = a.player
  p.loaded and p.tracks.anyIt(it.kind == "audio" and it.selected) and
    not p.tracks.anyIt(it.kind == "video" and it.selected and not it.albumArt)

proc sampleStep(a: App, forward: bool) =
  ## Pauses Options > Playback's sample step (1,000 by default) after (or
  ## before) the sample heard, at the rate the sound is decoded at.
  let p = a.player
  var rate = p.audioRate
  if rate <= 0:
    for t in p.tracks:
      if t.kind == "audio" and t.selected: rate = t.sampleRate
  if rate <= 0: return
  let r = rate.float
  let last = max(int64(ceil(p.duration * r - 1e-6)) - 1, 0)
  # From the sample last stepped to while nothing else moved the player or
  # played; else where a jump went while it hasn't played since (paused,
  # mpv's time lags it by the output's latency: Player.noteTarget); else
  # mpv's time.
  let held = p.heldTarget
  var n = if a.ssPath == p.path and a.ssJumps == p.jumps and a.ssResumes == p.resumes and
             not p.backward: a.ssAt
          elif held >= 0:
            # FFmpeg's module seeks land on a row's start instead.
            let at = if a.isModule and not a.moduleStreamed: modstream.landsAt(p.path, held) else: -1.0
            int64(round((if at >= 0: at else: held) * r))
          elif p.eofReached: last
          else: int64(round(p.timePos * r))
  let was = n
  let step = max(a.cfg.sampleStep, 1).int64
  n += (if forward: step else: -step)
  if p.duration > 0: n = min(n, last)
  n = max(n, 0)
  if n == was and p.paused: return
  p.stopped = false
  p.keepAtEnd()
  if not p.paused:
    p.pause()
    p.paused = true  # mpv is by the seek: it takes them in order
  # A quarter sample in: mpv drops the decoded samples before the time asked
  # for, rounding down.
  let t = (n.float + 0.25) / r
  var reopened = false
  if a.isModule and not a.moduleStreamed:
    # FFmpeg's module seeks land on the next row's start: the module stream
    # lands on the sample. It opens there, and the module stays one.
    let was = p.timePos
    p.timePos = t
    reopened = a.streamModule()
    if not reopened: p.timePos = was
  if not reopened: p.seek(t, digits = 9)
  p.landOn(t)
  (a.ssAt, a.ssJumps, a.ssResumes, a.ssPath) = (n, p.jumps, p.resumes, p.path)
  a.osd("Sample " & insertSep($n, ',') & " (" & fmtTime(t, millis = true, p.duration) & ")")
  a.syncSend("frame", $forward, $t)

proc frameStep(a: App, forward: bool) =
  let p = a.player
  if not p.loaded: return
  if a.isSlave:  # the master steps, if it can; then the group goes with it
    a.peers.send(a.syncMaster, "frame", $forward)
    return
  if a.stepsSamples:
    a.sampleStep(forward)
    return
  if a.atStepEdge(forward): return
  p.stopped = false
  a.stepPlayer(forward)
  a.syncSend("frame", $forward, $a.stepTarget(forward))

proc seekRelative(a: App, d: float) =
  if a.player.loaded:
    if a.slaveDo("seek", $(a.masterNow + d), "false"): return
    a.player.stopped = false
    a.player.seekRelative(d)
    a.syncSend("seek", $(a.player.timePos + d), "false")

proc entryOf(a: App, path: string): string =
  ## The bookmarks key filed under path: an entry last seen there, or one
  ## written by an older version (keyed by path), else "".
  if path in a.bookmarks: return path
  for k, e in a.bookmarks:
    if e.path == path: return k

proc keyKnown(a: App, path, key: string) =
  ## Files the bookmarks found under path (older versions, or the contents
  ## changed) under key, and a moved file's bookmarks under its new path.
  (a.bmPath, a.bmKey) = (path, key)
  if key in a.bookmarks and a.bookmarks[key].path == path: return
  if key notin a.bookmarks and a.entryOf(path).len == 0: return
  a.bookmarks = loadBookmarks()
  if key notin a.bookmarks:
    let old = a.entryOf(path)
    if old.len == 0: return
    a.bookmarks[key] = a.bookmarks[old]
    a.bookmarks.del(old)
  a.bookmarks[key].path = path
  a.bookmarks.save()
  a.dirtyUntil = max(a.dirtyUntil, now() + 0.05)

proc pollMediaKey(a: App) =
  ## Starts working out the current file's key when it changes, and files
  ## its bookmarks under it once done.
  let path = if a.player.loaded: a.player.path else: ""
  if path.len > 0 and path != a.bmPath and path != a.bmPending:
    a.bmPending = path
    requestMediaKey(path)
  while true:
    let r = takeMediaKey()
    if not r.ok: break
    if r.path == a.bmPending:
      a.bmPending = ""
      a.keyKnown(r.path, r.key)

proc bookmarkKey(a: App, path: string): string =
  ## The key of path's bookmarks. Before the background mediaKey is done, the
  ## entry filed under the path (when there is one) stands in.
  if path == a.bmPath: a.bmKey
  else: a.entryOf(path)

proc fileBookmarks(a: App): seq[Bookmark] =
  if a.player.loaded: a.bookmarks.getOrDefault(a.bookmarkKey(a.player.path)).marks
  else: @[]

proc fileChapters(a: App): seq[Bookmark] =
  ## The current file's chapters, named as on the seek bar.
  if a.player.loaded:
    for i, c in a.player.chapters:
      result.add Bookmark(time: c.time, name: (if c.title.len > 0: c.title else: &"Chapter {i + 1}"))

proc timeChoices(a: App): seq[TimeChoice] =
  ## What the Run window's timestamp rows pick from, at the current time.
  timeChoices(a.player.timePos, a.player.duration,
    (if a.hasLoopA: a.loopA else: -1), (if a.hasLoopB: a.loopB else: -1),
    a.fileBookmarks, a.fileChapters)

const SameBookmark = 0.0005  ## seconds; nearer is one bookmark, whatever the frame rate

proc chapterStep(a: App, d: int) =
  let p = a.player
  if not p.loaded: return
  var cur = -1
  for i, c in p.chapters:
    if c.time <= p.timePos + 0.01: cur = i
  # With bookmarks as chapters, a bookmark nearer than the chapter mpv would
  # land on wins. mpv never goes back past the current chapter's start.
  if a.cfg.bookmarksAsChapters:
    let marks = a.fileBookmarks
    var bi = -1
    if d > 0:
      let limit = if cur + 1 < p.chapters.len: p.chapters[cur + 1].time else: Inf
      for i, b in marks:
        if b.time > p.timePos + SameBookmark and b.time < limit: bi = i; break
    else:
      let limit = if cur >= 0: p.chapters[cur].time else: -Inf
      # Playing, a bookmark just passed doesn't hold the step back.
      let past = if p.paused: SameBookmark else: 0.5
      for i in countdown(marks.high, 0):
        if marks[i].time < p.timePos - past and marks[i].time > limit: bi = i; break
    if bi >= 0:
      a.seekTo(marks[bi].time)
      a.osd(marks[bi].label(bi))
      return
  if p.chapters.len > 0:
    let j = cur + d
    if a.isSlave:  # the master's clock moves, not just this file
      if j >= 0 and j < p.chapters.len: a.seekTo(p.chapters[j].time)
      return
    inc p.jumps
    p.noteChapterJump()
    if a.osdApart:
      p.h.commandStr("add chapter " & $d)
      p.expandText("Chapter: ${chapter}")
    else:
      p.h.commandStr("osd-msg add chapter " & $d)
    # The others' files have chapters of their own: send where this one lands.
    if j >= 0 and j < p.chapters.len: a.syncSend("seek", $p.chapters[j].time, "true")

proc nearestBookmark(a: App, t: float): int =
  ## Index of the current file's bookmark closest to time t, else -1.
  result = -1
  var best = Inf
  for i, b in a.fileBookmarks:
    if abs(b.time - t) < best:
      best = abs(b.time - t)
      result = i

proc editBookmarks(a: App, path: string, edit: proc (marks: var seq[Bookmark])) =
  ## Applies `edit` to a file's bookmarks on the file's latest contents, so
  ## other players' bookmarks aren't overwritten.
  # Editing doesn't wait for the background key.
  if path != a.bmPath: a.keyKnown(path, mediaKey(path))
  let key = a.bmKey
  a.bookmarks = loadBookmarks()
  var e = a.bookmarks.getOrDefault(key)
  edit(e.marks)
  e.path = path
  if e.marks.len > 0: a.bookmarks[key] = e
  else: a.bookmarks.del(key)
  a.bookmarks.save()

proc addBookmark(a: App, t: float) =
  let p = a.player
  if not p.loaded or p.path.len == 0: return
  if a.fileBookmarks.anyIt(abs(it.time - t) < SameBookmark): return
  a.editBookmarks(p.path, proc (marks: var seq[Bookmark]) =
    var i = 0
    while i < marks.len and marks[i].time < t: inc i
    marks.insert(Bookmark(time: t), i))
  a.osd("Bookmark added at " & fmtTime(t, a.cfg.showMillis, a.player.duration))

proc removeBookmark(a: App, t: float) =
  ## Removes the current file's bookmark at time t.
  a.editBookmarks(a.player.path, proc (marks: var seq[Bookmark]) =
    for i, b in marks:
      if b.time == t:
        marks.delete(i)
        break)
  a.osd("Bookmark removed at " & fmtTime(t, a.cfg.showMillis, a.player.duration))

proc renameBookmark(a: App, path: string, t: float, name: string) =
  a.editBookmarks(path, proc (marks: var seq[Bookmark]) =
    for b in marks.mitems:
      if b.time == t: b.name = name)

proc moveBookmark(a: App, path: string, t, to: float): bool =
  ## Moves a file's bookmark at time t to time `to`, keeping them in order.
  ## False when another bookmark is already there.
  var moved = false
  a.editBookmarks(path, proc (marks: var seq[Bookmark]) =
    if marks.anyIt(it.time != t and abs(it.time - to) < SameBookmark): return
    for i, b in marks:
      if b.time == t:
        var m = b
        m.time = to
        marks.delete(i)
        var j = 0
        while j < marks.len and marks[j].time < to: inc j
        marks.insert(m, j)
        moved = true
        break)
  a.dirtyUntil = max(a.dirtyUntil, now() + 0.1)  # the seek bar shows it now
  moved

proc eqMinGain(a: App): float = clamp(a.cfg.equalizerMinGain, EqMinGainLimit, -1)

proc bandGains(a: App, gains: seq[float]): seq[float] =
  ## One gain per equalizer band, in the sliders' range.
  result = newSeq[float](EqFreqs.len)
  for i in 0 ..< min(gains.len, result.len): result[i] = clamp(gains[i], a.eqMinGain, EqMaxGain)

proc eqKey(a: App): string =
  ## The current file's key among the saved equalizers: its mediaKey once
  ## known, the entry last seen at its path until then; "" without a file.
  let path = a.player.path
  if path.len == 0: return ""
  if path == a.bmPath: return a.bmKey
  for k, e in a.equalizers:
    if e.path == path: return k

proc eqSaved(a: App): bool =
  ## The current file has an equalizer saved for it.
  let k = a.eqKey
  k.len > 0 and k in a.equalizers

proc equalizer(a: App): tuple[on: bool, gains: seq[float]] =
  ## The equalizer heard: the one saved for the current file, else the
  ## settings'.
  let k = a.eqKey
  if k.len > 0 and k in a.equalizers: (a.equalizers[k].on, a.bandGains(a.equalizers[k].gains))
  else: (a.cfg.equalizerOn, a.bandGains(a.cfg.equalizerGains))

proc changeEqualizer(a: App, on: bool, gains: seq[float]) =
  ## Changes the equalizer heard; the file's saved one is written out once
  ## the change settles (syncEqualizer).
  a.eqChangedAt = now()
  let k = a.eqKey
  if k.len > 0 and k in a.equalizers:
    a.equalizers[k].on = on
    a.equalizers[k].gains = a.bandGains(gains)
    a.eqUnsaved = k
  else:
    (a.cfg.equalizerOn, a.cfg.equalizerGains) = (on, a.bandGains(gains))

proc saveEqualizer(a: App) =
  ## The file's changed equalizer written out, on the file's latest
  ## contents, so other players' entries aren't overwritten.
  let k = a.eqUnsaved
  a.eqUnsaved = ""
  if k notin a.equalizers: return
  let e = a.equalizers[k]
  a.equalizers = loadEqualizers()
  a.equalizers[k] = e
  a.equalizers.save()

proc rememberEqualizer(a: App, on: bool) =
  ## Saves the equalizer heard for the current file, which has it from then
  ## on (turned on or off as it is now), or forgets the file's: the
  ## settings take it as it is, so nothing changes to the ear.
  let path = a.player.path
  if path.len == 0: return
  let (eqOn, gains) = a.equalizer
  # Saving doesn't wait for the background key.
  if path != a.bmPath: a.keyKnown(path, mediaKey(path))
  let k = a.bmKey
  a.eqUnsaved = ""
  a.equalizers = loadEqualizers()
  if on:
    a.equalizers[k] = EqEntry(path: path, on: eqOn, gains: gains)
    a.osd("Equalizer saved for this media")
  else:
    a.equalizers.del(k)
    (a.cfg.equalizerOn, a.cfg.equalizerGains) = (eqOn, gains)
    a.osd("Equalizer no longer saved for this media")
  a.equalizers.save()

proc syncEqualizer(a: App) =
  ## The equalizer heard, onto the players. A slider on the move, or moved
  ## a moment ago, only goes to their running filters (Player.setEqualizer).
  let (on, gains) = a.equalizer
  let live = now() - a.eqChangedAt < EqSettle or
    a.eqUi != nil and a.eqUi.activeId.startsWith("eq-band")
  for p in [a.player, a.standby, a.lsound]:
    if p != nil: p.setEqualizer(on, gains, live)
  if not live and a.eqUnsaved.len > 0: a.saveEqualizer()

const EndSlack = 0.25  ## the last frame starts this close to the end, at most

proc frameRate(a: App, path: string): float =
  ## The frame rate of the current file's video track, when path is that
  ## file; 0 when unknown.
  if path != a.player.path: return
  for tr in a.player.tracks:
    if tr.kind == "video" and tr.selected and not tr.albumArt and tr.fps > 0: return tr.fps

proc snapToFrame(a: App, path: string, t: float): float =
  ## Time t on the nearest frame of the current file's video track, when
  ## path is that file and its frame rate is known.
  let p = a.player
  result = if p.duration > 0 and path == p.path: clamp(t, 0, p.duration) else: max(t, 0)
  let fps = a.frameRate(path)
  if fps > 0:
    # The last frame starts before the end, so from there on it's that one.
    result = round(result * fps) / fps
    if p.duration > 0 and result >= p.duration: result = (ceil(p.duration * fps - 1e-6) - 1) / fps

proc endFrame(a: App): float =
  ## The time of the file's last frame: as taken if it was, else from its rate.
  if a.sfAtEnd and a.sfFrames.len > 0: a.sfFrames[^1].t
  else: a.snapToFrame(a.player.path, a.player.duration)

proc atLastFrame(a: App): bool =
  ## On the end of the file, for the eye: a last frame still starts before it.
  let p = a.player
  let last = a.endFrame
  p.loaded and not p.stopped and p.duration - last <= EndSlack and p.timePos >= last - 0.0005

proc settleEnd(a: App) =
  ## The end reached: the position is the last frame, however far behind or
  ## past it the sound's time left it. Sound that goes on well after the
  ## picture keeps its time; so does an end that's no end of the file.
  let p = a.player
  if not p.loaded or not p.eofReached or p.seeking or p.stopped or p.backward or
     p.holdTime or p.partEnd > 0 or p.duration - p.timePos >= 1: return
  let last = a.endFrame
  if p.duration - last <= EndSlack and p.timePos != last: p.pinEnd(last)

proc framePrefix(a: App, t: float): string =
  ## The frame number at time t counted from 0, as text to go before a
  ## timestamp. Empty unless shown and the frame rate is known.
  let p = a.player
  let fps = a.frameRate(p.path)
  if a.cfg.showFrames and p.loaded and fps > 0:
    result = $int(round(a.snapToFrame(p.path, t) * fps)) & "   "

proc xfChanged(a: App, msg: string) =
  a.osd(msg)

# --- synchronize: group and peer messages -----------------------------------

proc syncState(a: App): seq[string] =
  ## Where the master's playback is, for players joining the group.
  ## Its loop goes along, so slaves wrap when it does.
  let p = a.player
  var (la, lb) = (0.0, 0.0)
  if a.abLoop and a.loopReady: (la, lb) = (a.loopA, a.loopB)
  elif a.cfg.repeatForever and (a.cfg.repeatMode == rmFile or a.playingCount <= 1):
    (la, lb) = (0.0, p.duration)
  # At the end mpv's time is the sound's, past the last frame.
  let pos = if p.eofReached: min(p.posNow, a.endFrame) else: p.posNow
  @["state", $p.loaded, $pos, $(p.paused or p.eofReached), $p.stopped, $p.speed,
    $la, $lb, $p.duration]

proc ownPlayback(a: App) =
  ## No longer a slave: our own looping is back, and the group's rate
  ## without following's nudge.
  if a.clock.known and a.player.loaded: a.player.h.setProp("speed", a.clock.speed)
  a.clock = MasterClock()
  a.followLoopSet = ""
  a.followAbSet = ""
  a.applyLoop()
  a.applyAbLoop()

proc setGroup(a: App, members: seq[int]) =
  ## Master (or a player about to become one): the new membership. Newcomers
  ## get where playback is; a group of one dissolves.
  let me = a.peers.pid
  let old = a.syncMembers
  let keep = if members.len > 1: members else: @[]
  for m in old:
    if m != me and m notin keep: a.peers.send(m, "group", "")
  let wasSlave = a.isSlave
  a.syncMembers = keep
  a.syncMaster = if keep.len > 0: me else: 0
  if wasSlave: a.ownPlayback()
  if keep.len == 0: return
  let list = keep.mapIt($it).join(",")
  for m in keep:
    if m == me: continue
    a.peers.send(m, "group", list)
    if m notin old: a.peers.send(m, a.syncState)

proc handleSyncRequest(a: App, op: string, pid: int) =
  ## Master: a membership change asked for here or by a member.
  let me = a.peers.pid
  var members = if a.synced: a.syncMembers else: @[me]
  case op
  of "all":
    for p in a.peers.peers:
      if p.pid notin members: members.add p.pid
  of "none": members.setLen 0
  of "add":
    if pid notin members and a.peers.find(pid) != nil: members.add pid
  of "remove": members.keepItIf(it != pid)
  a.setGroup(members)

proc syncRequest(a: App, op: string, pid = 0) =
  ## Membership changes go through the master; a player that isn't
  ## synchronized starts a group of its own.
  if a.peers == nil: return
  if a.synced and not a.isSyncMaster:
    a.peers.send(a.syncMaster, "request", op, $pid)
  else:
    a.handleSyncRequest(op, pid)

proc leftGroup(a: App) =
  ## No longer synchronized: our own repeat setting is back, the master's
  ## clock forgotten.
  a.syncMaster = 0
  a.syncMembers.setLen 0
  a.ownPlayback()

proc leaveGroup(a: App) =
  ## Before joining another group.
  if a.isSyncMaster: a.setGroup(@[])
  elif a.synced: a.peers.send(a.syncMaster, "request", "remove", $a.peers.pid)
  a.leftGroup()

proc joined(a: App) =
  ## Just joined a group: the Default playlist is shown, empty (and stays
  ## locked); the open file follows the master from where it is. The other
  ## playlists wait as they are.
  a.showTab(a.scratchTab)
  if a.playlist.len > 0: a.undoPoint("Synchronize")
  a.playlist.setLen 0
  a.bindPlaylist("")
  a.plIndex = -1
  a.selectOnly(-1)
  a.plScroll = 0
  a.claimPlaying()
  a.clock = MasterClock()
  a.followRunning = a.player.playing
  a.followSought = NaN
  a.followFixAt = 0
  a.followLoopSet = ""
  a.followAbSet = ""
  a.followPrevT = 0
  a.followWrapped = false

proc setFollow(a: App, offset: float, loop: bool) =
  ## Our settings as a slave (Synchronize > Properties); the file is placed
  ## again right away.
  a.followOffset = offset
  a.followLoop = loop
  a.followSought = NaN
  a.followFixAt = 0

proc remotePlay(a: App) =
  ## Unlike Play here, doesn't restart a file that ended.
  let p = a.player
  if not p.loaded or p.paused and not p.eofReached and a.atLastFrame: return
  p.stopped = false
  p.endHold = false
  p.h.setProp("pause", false)

proc setClock(a: App, loaded: bool, t: float, paused, stopped: bool, speed: float,
              loopA, loopB, dur: float) =
  ## Slave: the master's playback as it reported it.
  a.clock = MasterClock(known: true, loaded: loaded, playing: not paused and not stopped,
    stopped: stopped, t: t, at: now(), speed: (if speed > 0: speed else: 1.0),
    loopA: loopA, loopB: loopB, dur: dur)

proc followSpeed(a: App, nudge: float) =
  ## Slave: the group's rate, nudged to catch up.
  let s = a.clock.speed * nudge
  if abs(s - a.player.speed) > 0.0005: a.player.h.setProp("speed", s)

proc follow(a: App) =
  ## Slave: keeps our file where the master's clock puts it. Seeks while
  ## playing only on real drift (or a jump of the master), so both play on
  ## undisturbed.
  let p = a.player
  if not a.isSlave or not a.clock.known or not a.clock.loaded or not p.loaded or
     p.duration <= 0: return
  if a.clock.stopped:
    if not p.stopped:
      p.stop()
      a.followRunning = false
      a.followSought = 0
    return
  p.stopped = false
  let (t, run) = a.followTarget
  # mpv loops the file itself, without a seek's hitch. Not while held: a seek
  # or a step onto the last frame would wrap around to the first. Nor when
  # the master ends before our end: there's nothing to loop over.
  let beyond = a.clock.dur <= 0 or a.clock.dur + a.followOffset > p.duration
  let loop = if a.followLoop and run and beyond: "inf" else: "no"
  if loop != a.followLoopSet:
    a.followLoopSet = loop
    p.h.setProp("loop-file", loop)
  # The master's loop, in our time: where it fits our file, our player loops
  # natively, at the same moment as the master's.
  let c = a.clock
  let (la, lb) = (c.loopA + a.followOffset, c.loopB + a.followOffset)
  let ab = if c.loopB > c.loopA and la >= 0 and lb <= p.duration: $la & " " & $lb else: ""
  a.followAb = if ab.len > 0: (la, lb) else: (0.0, 0.0)
  if ab != a.followAbSet:
    a.followAbSet = ab
    a.sbPlayingB = NaN
    p.h.setProp("ab-loop-a", if ab.len > 0: $la else: "no")
    p.h.setProp("ab-loop-b", if ab.len > 0: $lb else: "no")
  # The master looped: our file jumps back with it right away, not on the
  # next drift check.
  let tnow = now()
  if run and a.followRunning and t < a.followPrevT - 0.35:
    a.followWrapped = true
    # A player stutters for a moment after jumping back, the master's known
    # here only from its next tick: no catching up on that. Seamless loops
    # (a standby taking over) don't stutter, and a short loop needs the time.
    a.followSettleAt = tnow + (if a.sbState == sbOff: 0.5 else: 0.0)
  a.followPrevT = t
  if run:
    if not a.followRunning:
      a.followRunning = true
      a.followSought = NaN
      a.followFixAt = tnow
      a.followWrapped = false
      a.followSpeed(1)
      p.seek(t)
      p.h.setProp("pause", false)
    elif not p.seeking:
      # How far ahead we are (behind: negative), across a loop's seam.
      var e = p.posNow - t
      let span = if a.followAbSet.len > 0: c.loopB - c.loopA
                 elif a.followLoop: p.duration
                 else: 0.0
      if span > 0: e -= span * round(e / span)
      if (tnow - a.followFixAt > 1 or a.followWrapped) and (abs(e) > 0.35 or p.paused):
        # drifted far, or the master jumped
        a.followFixAt = tnow
        a.followWrapped = false
        p.seek(t)
        p.h.setProp("pause", false)
      elif tnow - a.followFixAt > 0.5:
        # Small drift (each player's loop takes its own time to jump back,
        # decoders and outputs differ) is played off: a touch slower when
        # ahead, faster when behind, so it never adds up.
        a.followWrapped = false
        # Not while a seamless loop's standby runs up at our rate: it would
        # take over off by the change.
        if a.sbState != sbRolling:
          let nudge = if tnow < a.followSettleAt or abs(e) < 0.004: 1.0 else: 1 - clamp(round(e * 2, 3), -0.05, 0.05)
          a.followSpeed(nudge)
  else:
    if a.followRunning:
      a.followRunning = false
      p.pause()
    if t >= p.duration and p.eofReached: a.followSought = t  # on the last frame already
    if math.isNaN(a.followSought) or abs(t - a.followSought) > 0.0005:
      a.followSought = t
      p.seek(t)

proc syncTick(a: App) =
  ## Master: where playback is, to the slaves a few times a second, and right
  ## away when the file looped. Held back while an action is in flight.
  let p = a.player
  # A seek back from the end plays again, whoever asked for it: the seek went
  # out with the group believing we're paused, and the tick is held back.
  let resumed = p.endResumed
  p.endResumed = false
  if not a.isSyncMaster: return
  if resumed:
    for m in a.syncMembers:
      if m != a.peers.pid: a.peers.send(m, "play")
  let t = now()
  if t < a.clockHeldUntil or p.seeking: return
  if t - a.tickAt < 0.25 and p.timePos >= a.tickT - 0.5: return
  a.tickAt = t
  a.tickT = p.timePos
  for m in a.syncMembers:
    if m != a.peers.pid: a.peers.send(m, a.syncState)

proc handlePeerMessage(a: App, m: Message) =
  let f = m.fields
  let me = a.peers.pid
  template arg(i: int): string = (if i < f.len: f[i] else: "")
  template num(i: int): float =
    (try: parseFloat(arg(i)) except ValueError: 0.0)
  template flag(i: int): bool = arg(i) == "true"
  case f[0]
  of "group":
    let members = arg(1).split(',').filterIt(it.len > 0).mapIt(
      (try: parseInt(it) except ValueError: 0))
    if me in members:
      let isNew = a.syncMaster != m.sender
      if a.synced and isNew: a.leaveGroup()
      a.syncMaster = m.sender
      a.syncMembers = members
      if isNew: a.joined()
    elif a.syncMaster == m.sender:  # left the group, or it was dissolved
      a.leftGroup()
    return
  of "request":  # op pid
    # Members ask the master; Synchronize > Properties on any player asks
    # the master to be (or a slave's master) to take or let go of a player.
    let op = arg(1)
    if a.isSyncMaster and m.sender in a.syncMembers or
       op in ["add", "remove"] and not a.isSlave:
      a.handleSyncRequest(op, int(num(2)))
    return
  of "follow":  # offset loop: our settings as a slave, from any player's Properties
    a.setFollow(num(1), flag(2))
    return
  else: discard
  # Everything else only from our own group.
  if not a.synced or m.sender notin a.syncMembers: return
  if a.isSlave:  # all of it moves the master's clock; following does the rest
    case f[0]
    of "state":
      if m.sender == a.syncMaster and (not a.clock.known or now() >= a.clockHeldUntil):
        a.setClock(flag(1), num(2), flag(3), flag(4), num(5), num(6), num(7), num(8))
    of "play", "pause", "stop", "seek": a.clockAction(f)
    of "frame": a.slaveFrame(num(2))
    of "speed":
      a.clockAction(f)
      if a.player.loaded: a.player.h.setProp("speed", num(1))
    else: discard
    return
  # Master: a slave's playback controls, in our time.
  a.clockHeldUntil = now() + 0.5
  a.quietly:
    case f[0]
    of "open":  # files launched on a member go into the master's playlist
      a.syncQuiet = false
      a.openPaths(f[1 .. ^1])
    of "play": a.remotePlay()
    of "pause":
      a.pause()
      a.seekTo(num(1))
    of "stop": a.stop()
    of "seek": a.seekTo(num(1), flag(2))
    of "frame":  # the group follows from here, the one who asked included
      a.syncQuiet = false
      a.frameStep(flag(1))
    of "speed":
      if a.player.loaded: a.player.h.setProp("speed", num(1))
    else: discard

proc pollPeers(a: App): bool =
  ## Handles peer messages and lost peers; true when anything arrived.
  if a.peers == nil: return
  for m in a.peers.poll():
    result = true
    a.handlePeerMessage(m)
  for pid in a.peers.takeGone():
    result = true
    if pid == a.syncMaster:
      a.leftGroup()
      a.osd("Synchronization ended: the master player closed")
    elif a.isSyncMaster and pid in a.syncMembers:
      a.setGroup(a.syncMembers.filterIt(it != pid))
  a.syncTick()
  a.follow()
  a.peers.announce(a.player.path.extractFilename, a.syncMaster, a.followOffset, a.followLoop,
    a.frameRate(a.player.path))

# --- seamless loops ---------------------------------------------------------
# Jumping back from a loop's B to its A is a seek, and a seek decodes from the
# keyframe before A: with keyframes far apart, picture and sound freeze for a
# moment every round. A second, hidden player (the standby) waits paused a
# little before A with that work done; shortly before B it starts playing,
# unseen, and at B it takes over, the other one becoming the standby for the
# next round. mpv's own A-B loop stays set as the fallback.
# While the loop sound plays (loopSound), the takeovers keep time with it.
# Otherwise the sound changes hands as a seamless turn's does (turnTick): a
# mute only reaches sound mpv hasn't given its output yet, and sending the
# player taken over from back before A drops what it has queued, so swapping
# their mutes at B left a silence as long as the output's latency (90 ms on
# a null sink, tmp/abgap). Instead the standby's sound is faded in at A and
# the playing player's out at B, placed by the file's time with ffmpeg's
# afade (Player.setTurnFades), so each is heard up to its side of the seam
# whenever mpv hands it on; the standby is heard as it runs up (silent before
# A), measured against the playing player as both are heard and put in line
# to the sample, and the player taken over from plays on unheard until its
# fade-out has been heard.

const
  StandbyPreroll = 0.2    ## how far before A the standby waits, media seconds
  StandbyRunUp = 1.0      ## and as far as there's time for, its own sound to
                          ## take over: time to measure it and put it in line
  StandbyMinLoop = 0.5    ## shorter loops jump the plain way
  LoopArm = 0.45          ## the fades go in at least this long before the seam,
                          ## seconds: mpv filters the sound up to ~0.3 s ahead of
                          ## what's heard (as TurnArm)
  LoopFade = 0.02         ## the crossfade at the seam, seconds
  LoopFadeStretch = 0.08  ## with pitch correction at another speed (as TurnFadeStretch)
  LoopStart = 0.06        ## from setting the standby playing until its time is good
  LoopSettle = 0.33       ## until a change of its sound is all heard, seconds
  LoopClose = 0.0004      ## in line closer than this: left as it is, seconds
  LoopLate = 0.04         ## it starts this much later than it's learned to: its
                          ## sound is only put in line by dropping some of it.
                          ## Silence put in (adelay) stays held in the filter,
                          ## dropped once the fade-in is taken out: a skip.

proc soundTarget(a: App): float
proc heardNow(p: Player): float

proc loopRegion(a: App): tuple[a, b: float] =
  ## The A-B loop the playing player is in, b = 0 when none: ours, or as a
  ## slave the master's (follow).
  if a.isSlave: a.followAb
  elif a.abLoop and a.loopReady and not a.pingPongAb: (a.loopA, a.loopB)
  else: (0.0, 0.0)  # a ping-pong loop turns around instead of jumping

proc loopRunUp(la, lb: float): float =
  ## How far before A the standby waits for the loop from la to lb: time for
  ## its seek there after a takeover, the loop's length less its run-up.
  max(StandbyPreroll, min(StandbyRunUp, lb - la - 0.5))

proc loopSoundCarries(a: App): bool =
  ## The loop sound has the loop's sound, or is about to: not the standby.
  a.lsState != lsOff and a.lsound != nil and a.lsound.loadError.len == 0

proc loopFadeLen(a: App): float =
  let p = a.player
  if abs(p.speed - 1) > 1e-6 and p.h.getStr("audio-pitch-correction") != "no": LoopFadeStretch
  else: LoopFade

proc mirrorOnto(a: App, sb: Player, skip: openArray[string] = []) =
  ## The playing player's settings (but skip) and added tracks, onto sb.
  ## Nothing here waits on sb: it may be busy loading or seeking.
  let p = a.player
  let have = sb.tracks.filterIt(it.external).mapIt(it.file)
  for t in p.tracks:  # in the same order, so track ids match
    if t.external and t.file notin have and t.kind in ["sub", "audio"]:
      sb.h.commandAsync(t.kind & "-add", t.file, "auto", t.title, t.lang)
  for name in MirroredProps:
    if name in p.props and name notin skip and sb.props.getOrDefault(name) != p.props[name]:
      sb.h.setProp(trackProp(name), p.props[name])

proc mirrorStandby(a: App) =
  ## The playing player's settings and added tracks, onto the standby.
  a.mirrorOnto(a.standby)

proc standbyForward(a: App) =
  ## The standby as seamless loops, loop frames and step frames want it
  ## before they open a file in it, whatever a turn left it as: forward, no
  ## fades, decoding as usual.
  let sb = a.standby
  sb.setBackward(false)
  sb.clearTurnFades()
  sb.h.setProp("hwdec", hwdecMode())

proc standbyAt(a: App, path: string, start: float, opts = "", fadeIn = NaN) =
  ## Sends the standby (paused, muted) to `start` in `path`, opened with
  ## mpv's per-file options `opts`, its sound faded in at fadeIn (silent
  ## before it), or not (NaN).
  let sb = a.standby
  sb.h.setProp("mute", true)
  sb.muted = true
  sb.stopped = false
  a.sbStart = start
  if a.sbFadesOn == sb: a.sbFadesOn = nil  # its fades are this one's now
  a.sbFaded = not math.isNaN(fadeIn)
  a.sbSounds = false
  a.sbMeasureAt = 0
  a.sbSentAt = now()
  a.sbMissed = false
  if path != a.sbPath or opts != a.sbOpts or not sb.loaded:
    a.sbPath = path
    a.sbOpts = opts
    sb.path = path
    sb.source = ""
    sb.partStart = 0
    sb.partEnd = 0
    sb.fullDuration = 0
    sb.loaded = false
    sb.loadError = ""
    sb.sphere = a.player.sphere  # its added tracks come with mirroring
    sb.h.setProp("pause", true)
    a.standbyForward()
    # Before opening, as filters made anew take them.
    if a.sbFaded: sb.setTurnFades(fadeIn = fadeIn, d = a.sbFadeLen)
    # Before opening: changed later, it would reopen the sound output.
    sb.h.setProp("audio-device", a.player.h.getStr("audio-device"))
    sb.h.commandAsync("loadfile", path, "replace", "-1", withDecoderOpts(
      "start=" & formatFloat(start, ffDecimal, 6) & (if opts.len > 0: "," & opts else: ""), path))
    a.sbState = sbLoading
  else:
    # Before the seek, which makes the filters anew with them.
    sb.setTurnFades(fadeIn = fadeIn, d = a.sbFadeLen)
    # Seeking first: pausing first would have it wait for its sound to stop.
    sb.h.commandAsync("seek", formatFloat(start, ffDecimal, 6), "absolute", "exact")
    sb.h.setProp("pause", true)
    sb.seeking = true  # until mpv says otherwise
    a.sbState = sbSeeking

proc loopFadeIn(a: App, la: float): float =
  ## Where the standby's sound fades in for the loop from la: at A when its
  ## own sound is to take over, NaN when the loop sound has it.
  if a.loopSoundCarries: NaN else: la

proc standbyBack(a: App, start = NaN) =
  ## The standby back to wait before A of the loop it serves, its whole
  ## run-up (loopRunUp) or from `start`.
  let at = if math.isNaN(start): max(a.sbA - loopRunUp(a.sbA, a.sbB), 0) else: start
  a.sbFadeLen = a.loopFadeLen
  a.standbyAt(a.sbPath, at, a.sbOpts, a.loopFadeIn(a.sbA))

proc dropLoopFades(a: App) =
  ## The playing player's loop fades out, if in (loopFades).
  let q = a.sbFadesOn
  a.sbFadesOn = nil
  if q != nil and q == a.player: q.clearTurnFades()

proc standbyOff(a: App) =
  a.dropLoopFades()
  if a.sbState == sbOff: return
  a.sbState = sbOff
  if not math.isNaN(a.sbPlayingB): a.applyAbLoop()  # B back where it was
  a.sbPath = ""
  a.sbOpts = ""
  a.standby.h.setProp("pause", true)
  a.standby.close()

proc takeOver(a: App, past = NaN) =
  ## At B: the standby, rolling, becomes the playing player; the other one
  ## goes back to wait before A. `past`: how far the loop sound is past A.
  let (old, sb) = (a.player, a.standby)
  let sounds = a.sbSounds
  # The fade-out at B in (loopFades), its sound is heard up to there: it
  # plays on, unheard, until it's all been heard.
  let drain = sounds and a.sbFadesOn == old and not math.isNaN(a.sbFadeOut)
  a.mirrorStandby()  # anything changed during its run-up
  sb.h.setProp("mute", old.muted)
  if not drain: old.h.setProp("mute", true)
  # Its own A-B loop would jump back to A first, a second slow seek.
  old.h.setProp("ab-loop-b", "no")
  # Each player's own time to get going, learned from where it got to.
  # With the loop sound starting or playing, a miss puts picture and sound
  # apart for the round: learned in one go, for the other player too (they're
  # alike). Its own sound measured (alignLoop), learned from that.
  if not (sounds and a.sbPass > 0):
    let want = a.sbA + (if math.isNaN(past): max(old.posNow - a.sbB, 0) else: past)
    let miss = want - sb.posNow
    let sound = a.lsState in {lsRolling, lsOn}
    sb.startDelay = clamp(sb.startDelay + (if sound: miss else: miss / 2), -0.1, 0.15)  # it varies a little
    if sound: old.startDelay = sb.startDelay
  sb.muted = old.muted
  sb.volume = old.volume
  a.player = sb
  a.standby = old
  (sb.hidden, old.hidden) = (false, true)
  a.sbPlayingB = NaN
  a.framePending = false
  a.renderNow = true  # the new one's frame, right away
  a.sbPending = false
  if a.sbHandoff:  # the stream from here on; the saved part is done with
    a.sbHandoff = false
    a.sbState = sbOff
    (a.sbPath, a.sbOpts) = ("", "")
    old.h.setProp("pause", true)
    old.close()
    return
  # Its fade-in at A goes once heard (loopFades).
  if a.sbFaded:
    (a.sbFadesOn, a.sbFadeIn, a.sbFadeOut, a.sbFadeJumps) = (sb, a.sbA, NaN, sb.jumps)
  else: a.sbFadesOn = nil
  a.sbSounds = false
  if drain:
    # Until the fade-out's end is heard, and a little more.
    let (hp, ht) = old.heardPos
    let heard = if math.isNaN(hp): old.posNow else: hp + (now() - ht) * old.speed
    let left = (a.sbB + a.sbFadeLen / 2 - heard) / max(old.speed, 0.01)
    a.sbDrainUntil = now() + clamp(left, 0, 0.25) + 0.03
    a.sbState = sbDraining
    return
  a.standbyBack()

proc loopLate(a: App, la, lb: float): float =
  ## How much later the standby's sound gets to A than the playing player's
  ## to B, seconds (negative: sooner), as both are heard; NaN when that
  ## can't be told now.
  let (p, sb) = (a.player, a.standby)
  var v: seq[float]
  for i in 0 ..< 3:
    let (mp, mt) = p.heardPos
    let (sp, st) = sb.heardPos
    if math.isNaN(mp) or math.isNaN(sp): continue
    v.add la + (mp + p.speed * (st - mt) - lb) - sp
  if v.len < 2: return NaN
  v.sort
  v[v.len div 2]

proc alignLoop(a: App, la, lb: float) =
  ## While the standby runs up, heard but silent before A: measures how far
  ## off its sound is and puts it in line, to the sample, by dropping some
  ## (Player.setTurnFades' shift); measured again once that's heard, and
  ## mended if there's time. The first measurement also has the next round
  ## start it that much earlier or later.
  let (p, sb) = (a.player, a.standby)
  if a.sbMeasureAt == 0 or now() < a.sbMeasureAt or sb.seeking or not sb.playing: return
  let late = a.loopLate(la, lb)
  if math.isNaN(late): return  # again next pass
  a.sbMeasureAt = 0
  inc a.sbPass
  if abs(late) > 0.25: return  # way off: one of them stalled, nothing to mend
  if a.sbPass == 1:  # both players alike
    sb.startDelay = clamp(sb.startDelay + late - LoopLate, -0.1, 0.25)
    p.startDelay = sb.startDelay
  # Only in time to reach its sound before mpv filters A.
  let ahead = (lb - p.posNow) / max(p.speed, 0.01)
  if late < LoopClose or ahead < LoopArm + 0.04: return
  sb.setTurnFades(fadeIn = la, d = a.sbFadeLen, shift = late, fmt = a.sbFmt, rate = a.sbRate)
  a.sbMeasureAt = now() + LoopSettle  # to check, once heard

proc loopFades(a: App, la, lb: float) =
  ## The playing player's own fades while the standby's sound takes over: its
  ## fade-out at B, once the standby is set to take over from there and in
  ## time for mpv's filters (else it breaks off at the takeover, as ever);
  ## the fade-in at A it took over with, out once that's been heard. Both
  ## out should it be sent elsewhere, or anything change; kept while paused
  ## (a change of af as playback goes on again held its sound back 0.3 s).
  let p = a.player
  var (fin, fout) = (NaN, NaN)
  let mine = a.sbFadesOn == p and p.jumps == a.sbFadeJumps
  if mine and not math.isNaN(a.sbFadeIn) and p.posNow - a.sbFadeIn <= a.sbFadeLen / 2 + 0.06:
    fin = a.sbFadeIn
  let lead = max(la - a.sbStart, LoopArm) + 0.1  # how long before B it goes in
  let ok = a.sbFaded and not a.sbMissed and not a.loopSoundCarries and
    p.posNow >= lb - max(lead, StandbyRunUp + 0.1) - 0.3
  if ok and mine and a.sbFadeOut == lb: fout = lb
  elif ok and a.sbState in {sbReady, sbRolling} and p.playing and not p.seeking and
       p.posNow >= lb - lead and p.posNow < lb and
       (lb - p.posNow) / max(p.speed, 0.01) >= LoopArm + 0.02:
    fout = lb
  if math.isNaN(fin) and math.isNaN(fout):
    a.dropLoopFades()
    return
  let same = (proc (x, y: float): bool = x == y or math.isNaN(x) and math.isNaN(y))
  if a.sbFadesOn == p and same(fin, a.sbFadeIn) and same(fout, a.sbFadeOut): return
  if a.sbFadesOn != p: a.sbFadeJumps = p.jumps
  (a.sbFadesOn, a.sbFadeIn, a.sbFadeOut) = (p, fin, fout)
  p.setTurnFades(fadeIn = fin, fadeOut = fout, d = a.sbFadeLen)

proc standbyStep(a: App, la, lb, start: float) =
  ## One step of the standby's round: ready, rolling, taking over. `start`:
  ## where it waits as a link's handoff has it.
  let (p, sb) = (a.player, a.standby)
  case a.sbState
  of sbOff: discard
  of sbLoading:
    if sb.justLoaded:
      sb.justLoaded = false
      a.mirrorStandby()
      a.sbState = sbSeeking
  of sbSeeking:
    if not sb.seeking and abs(sb.timePos - a.sbStart) < 0.1:
      a.sbPrep = clamp(0.7 * a.sbPrep + 0.3 * 1.3 * (now() - a.sbSentAt), 0.05, 2)
      a.sbState = sbReady
  of sbReady:
    # Its run-up before A takes as long as the playing one's before B,
    # started that much earlier as it takes to get going (its own sound to
    # take over, with time to put it in line: a little later, LoopLate).
    let sounds = a.sbFaded and not a.sbHandoff and not a.loopSoundCarries
    let runUp = la - a.sbStart
    let late = if sounds and runUp >= LoopArm + LoopStart + 0.15: LoopLate else: 0.0
    let rollAt = lb - runUp - sb.startDelay + late
    var pos = if a.lsState == lsOn: a.soundTarget else: p.posNow
    # Its own sound to take over: by the sound heard, which the picture is
    # tens of milliseconds off (heardNow, asked only once close).
    if sounds and pos >= rollAt - 0.2 and p.playing and not p.seeking: pos = p.heardNow
    if a.sbMissed and pos < rollAt - 0.1: a.sbMissed = false  # mpv's jump made: a new round
    if sounds and not a.sbMissed and p.playing and not p.seeking and pos >= rollAt + 0.06 and
       pos < lb:
      # Its moment gone by (playback went on, or got here, after it was sent):
      # a run-up as long as there's time for, else none this round. Its
      # sound starting late would leave a silence (silent before A).
      let r = (lb - pos) - (a.sbPrep + 0.05) * max(p.speed, 0.01)
      if r >= 0.1:
        a.standbyBack(max(la - r, 0))
      else: a.sbMissed = true
      return
    if p.playing and not p.seeking and not a.sbMissed and pos >= rollAt and pos < lb:
      a.mirrorStandby()
      a.sbSounds = sounds
      if sounds:
        # Heard from A on (its fade-in): unmuted before any of its sound goes
        # out, which happens as it plays.
        sb.muted = p.muted
        sb.h.setProp("mute", p.muted)
        (a.sbFmt, a.sbRate) = (p.turnFormat, p.h.getInt("audio-params/samplerate"))
        a.sbPass = 0
        a.sbMeasureAt = if a.sbRate > 0: now() + LoopStart else: 0.0  # no sound: nothing to measure
      sb.h.setProp("pause", false)
      a.sbState = sbRolling
      a.sbLastPos = pos
  of sbRolling:
    if a.lsState == lsOn:
      # At the loop sound's B; the playing player may be a little off it.
      let pos = a.soundTarget
      let wrapped = pos < a.sbLastPos - (lb - la) / 2
      if wrapped or pos >= lb - 0.004: a.takeOver(if wrapped: pos - la else: 0.0)
      elif not p.playing: a.standbyBack()
      else: a.sbLastPos = pos
      return
    if a.sbSounds: a.alignLoop(la, lb)
    let pos = p.posNow
    let jumped = p.seeking or p.timePos < a.sbLastPos - 0.3
    # A little early: the frame at B is due then, and shown later this pass.
    if pos >= lb - 0.004 or p.eofReached or (jumped and a.sbLastPos >= lb - 0.05):
      a.takeOver()  # at B, or mpv's own loop just beat us to it
    elif jumped or not p.playing:  # sought or paused meanwhile: wait again
      if a.sbHandoff: a.standbyAt(p.path, start, a.sbOpts)
      else: a.standbyBack()
    else:
      a.sbLastPos = pos
  of sbDraining:
    # The one taken over from: once its fade-out's been heard, or it can't
    # play on.
    if now() >= a.sbDrainUntil or not sb.playing or sb.eofReached:
      a.standbyBack()

proc seamlessLoop(a: App) =
  ## Keeps a standby ready for the loop playing, and hands over at B.
  if a.sbHandoff: return  # busy going online (webHandoff)
  if a.tnState != tnOff: return  # a turn has it (turnTick)
  let p = a.player
  let (la, lb) = a.loopRegion
  let need = lb > la and lb - la >= StandbyMinLoop and p.loaded and not p.stopped and
    p.path.len > 0 and not p.path.contains("://") and p.hasRealVideo and not p.isSpherical
  if not need:
    a.standbyOff()
    return
  if a.standby == nil: return
  let sb = a.standby
  discard sb.pollEvents()
  if sb.loadError.len > 0 and p.path == a.sbPath: return  # can't open it: plain jumps
  let start = max(la - loopRunUp(la, lb), 0)
  if p.path != a.sbPath or la != a.sbA or lb != a.sbB or a.sbState == sbOff:
    if a.sbState in {sbRolling, sbDraining}: sb.h.setProp("pause", true)
    a.dropLoopFades()
    (a.sbA, a.sbB) = (la, lb)
    a.sbFadeLen = a.loopFadeLen
    a.standbyAt(p.path, start, fadeIn = a.loopFadeIn(la))
  else: a.standbyStep(la, lb, start)
  a.loopFades(la, lb)

proc placeLoopEnd(a: App) =
  ## mpv's own jump back comes a moment before B: while the standby can take
  ## over, or the loop sound times the jumps, it moves a little past B, still
  ## there should they not come. Without video, mpv jumps once it has decoded
  ## up to B, its sound buffered ahead: so far past B that what's heard gets
  ## there, for the loop sound to start at.
  let (la, lb) = a.loopRegion
  let q = a.player  # the other one, after a takeover
  if lb <= la:
    if not math.isNaN(a.sbPlayingB): a.applyAbLoop()  # B back where it was
    return
  let video = q.hasRealVideo
  let timed = a.sbState in {sbReady, sbRolling} and not a.sbMissed or a.sbState == sbOff and
    (a.lsState == lsOn or not video and a.lsState in {lsReady, lsRolling})
  let past = if video: 0.1 else: 0.5
  let b = if timed and lb + past < q.duration: lb + past else: lb
  if b != a.sbPlayingB:
    a.sbPlayingB = b
    q.h.setProp("ab-loop-b", b)

proc reopenHere(a: App, demux: DemuxMode, back = false) =
  ## The file playing opens again where it is, paused or not, for what mpv
  ## reads only on opening one (its tags, after they're written; how it's
  ## read, DemuxMode); its added tracks and the tracks picked come back once
  ## it's open. back: facing backward (turnSelf).
  let p = a.player
  a.reopening = true
  a.reopenTracks = p.tracks.filterIt(it.external and it.kind in ["sub", "audio"])
  a.reopenSel = @[("aid", p.selectedTrack("audio")), ("sid", p.selectedTrack("sub")),
                  ("vid", p.selectedTrack("video"))]
  if back:
    # Read as it will be (the step back goes by it), then turned: mpv starts
    # turning the file open, which the one opening replaces.
    p.setDemuxing(demux)
    p.setBackward(true)
  p.reopen(demux)

proc turnTrace(a: App, msg: string)

proc noVideoTrack(p: Player): bool =
  ## The file open has no video track (cover art aside), as far as mpv has
  ## told: once it's playing from where it was opened.
  p.settled and p.tracks.len > 0 and
    not p.tracks.anyIt(it.kind == "video" and not it.albumArt)

proc turnSelf(a: App, back: bool) =
  ## The playing player turns around itself the plain way (mpv's own turn,
  ## from its time). A local video read ahead in mpv's demuxer thread
  ## (dmAhead: the standby wasn't to be had) opens again where it is facing
  ## backward, read in mpv's core instead (dmThreadless): turned in that
  ## thread, it stood still a second or two near the file's end, or for good
  ## on a network drive (mpv's cache), where it reads to the end (DemuxMode).
  let p = a.player
  a.selfTurnAfter = ""
  if back and not p.backward and p.demux == dmAhead and p.loaded and
     p.hasRealVideo and not p.path.contains("://") and
     (p.source.len == 0 or p.source.startsWith("edl://")):
    if p.opening or p.seeking:
      # Where it's going isn't its time yet: once it's there (pingPong).
      a.selfTurnAfter = p.path
      a.turnTrace("self: once the seek's done")
      return
    a.turnTrace(&"self: reopens backward at {p.timePos:.3f}")
    # Decoded in software backward (pingPong's softDecode), from the start.
    a.softDecode = true
    p.h.setProp("hwdec", "no")
    a.reopenHere(dmThreadless, back = true)
  else:
    p.setBackward(back)

proc pingPong(a: App) =
  ## Ping-pong loops: turns around on crossing B forward or A backward (the
  ## file's own ends come as EOF: handleEof). Back to forward when turned
  ## off; otherwise backward stays as the Play button left it.
  let p = a.player
  if a.selfTurnAfter.len > 0 and not p.opening and not p.seeking and not a.reopening:
    if a.selfTurnAfter == p.path: a.turnSelf(true)
    else: a.selfTurnAfter = ""  # another file meanwhile
  let on = a.pingPongFile or a.pingPongAb
  if on != a.pingPongOn:
    a.pingPongOn = on
    if not on and p.backward: p.setBackward(false)
    if not a.isSlave:  # following sets its loops itself
      a.applyLoop()
      a.applyAbLoop()
  # A synchronized group's clock only runs forward.
  if a.synced and p.backward: p.setBackward(false)
  # mpv plays backward a keyframe's span at a time, decoding all of it
  # before showing its last frame: hardware decoders take several times
  # as long to hand over a span's frames.
  let soft = on or p.backward
  if soft != a.softDecode:
    a.softDecode = soft
    p.h.setProp("hwdec", if soft: "no" else: hwdecMode())
  # Ping-Pong or Enable reverse playback on with sound alone open, read in
  # mpv's demuxer thread (turned on since it opened, or no video once open):
  # it opens again read in mpv's core, as such files open from now on.
  if a.backwardReady and not a.synced and p.loaded and p.demux == dmAhead and
     not a.reopening and not p.path.contains("://") and p.noVideoTrack and
     (p.source.len == 0 or p.path.isCueEntry or p.path.isAudFile or
      p.source.startsWith("mmpvgm://")):
    a.reopenHere(dmThreadless)
  if not on: return
  let pos = p.timePos
  # A seamless turn (turnTick) turns around itself; this is for when the
  # standby couldn't be had or ready in time.
  if a.pingPongAb and p.playing and not p.seeking and a.tnState == tnOff:
    if not p.backward and a.pingPongLast < a.loopB and pos >= a.loopB: a.turnSelf(true)
    elif p.backward and a.pingPongLast > a.loopA and pos <= a.loopA: p.setBackward(false)
  a.pingPongLast = pos

# --- seamless turns ---------------------------------------------------------
# mpv turns around (play-direction) with a seek: it throws away the sound
# queued for the output and starts again from the turning point, so the
# sound jumps by the output's latency (40-65 ms) with a click, and with video
# breaks off while the decoder catches up. A turn goes to the standby
# instead. Facing the other way, it waits a little past the turning point
# (its run-up) and plays from there unheard: its sound fades in at the
# turning point, the playing player's fades out there, both placed by the
# file's time with ffmpeg's afade, so to the sample (Player.setTurnFades).
# It starts on a PipeWire cycle (21 ms or more), never quite in time, so
# while both play, how far it is from the playing player's mirror image is
# measured (Player.heardPos, to a fraction of a millisecond) and taken out
# to the sample, dropping some of its silent sound or adding silence. (A
# speed change can't: mpv filters the sound in bursts, a tenth of a second
# each, so how much it covers is anyone's guess.) At the turning point it
# takes over the picture too, as at a seamless loop's B, and the sound turns
# around there through a crossfade, in line to ~0.2 ms (recorded off a null
# sink: tmp/revsnd).
# The crossfade is as short as that allows: two mirrored copies of a sound
# partly cancel while they overlap (a dip on a steady tone).

const
  TurnRunUp = 1.2         ## Ping-Pong's run-up, seconds (at the speed playing):
                          ## time to line the standby up, and check
  TurnArm = 0.45          ## the fades go in at least this long before the
                          ## turning point, seconds: mpv filters the sound up to
                          ## ~0.3 s ahead of what's heard
  TurnArmAt = 0.52        ## and at the latest this long before (a pass of the
                          ## loop can take a while: the visualizer drawing);
                          ## usually right after the first measurement
  TurnFade = 0.02         ## the crossfade, seconds, unless lined up closely
  TurnFadeMin = 0.005     ## the shortest, for a standby in line to 1.25 ms
  TurnFadeStretch = 0.08  ## with pitch correction at another speed: mpv's
                          ## scaletempo2 puts its sound together from pieces
                          ## (~20 ms, sought within 30), and can skip over
                          ## much of a shorter fade
  TurnSettle = 0.33       ## until a change of the standby's sound is all heard, seconds
  TurnStart = 0.06        ## from setting the standby playing until its time is good
  TurnClose = 0.0004      ## in line closer than this: left as it is, seconds
  TurnHereFade = 0.01     ## the Play button's turn fades its new sound in over
                          ## this long, seconds, when that can't simply carry the
                          ## wave on (turnHere: smeared; seekTurn: two players);
                          ## the sound before it breaks off, too late for a fade
  TurnSeekMargin = 0.04   ## the standby's learned seek time plus this, seconds:
                          ## where a turn with a picture is sent ahead of playback
  TurnOpenExtra = 0.25    ## and this much more when it has the file to open
  TurnEdge = 0.04         ## Ping-Pong turns this far inside a file's start, seconds:
                          ## playing backward, mpv's sound stops ~17 ms short of it
  TurnEdgeEnd = 0.17      ## and this far inside its end: sent backward, mpv
                          ## starts at the start of the packet holding that point
                          ## (up to ~0.1 s short), and not from the last 60 ms

let traceTurns = existsEnv("MMP_TRACE_TURNS")  ## each turn's steps to stderr

proc turnTrace(a: App, msg: string) =
  if traceTurns: stderr.writeLine &"turn {epochTime():.4f} {msg}"

proc heading(a: App): bool =
  ## Which way the Play button's turn has playback going (backward), once a
  ## turn on the way is done.
  if a.tnState in {tnLoading, tnReady, tnRolling}: a.tnBack else: a.player.backward

proc turnFree(a: App): bool =
  ## Whether a turn can go to the standby: a local file playing on (sound
  ## alone read in mpv's core, as the standby reads it: DemuxMode), and
  ## nothing else using the standby or the sound (the loop sound).
  let (p, sb) = (a.player, a.standby)
  let (la, lb) = a.loopRegion
  sb != nil and p.loaded and p.playing and not p.opening and not p.seeking and
    not p.eofReached and not p.endHold and (p.demux != dmAhead or p.hasRealVideo) and
    p.duration > 0 and
    p.path.len > 0 and not p.path.contains("://") and
    (p.source.len == 0 or p.source.startsWith("edl://") or p.source.startsWith("mmpaud://")) and
    p.partEnd <= 0 and not p.isSpherical and not a.synced and a.padLen == 0 and lb <= la and
    a.sbState == sbOff and a.lfState in {lfOff, lfFailed} and not a.sfOn and
    a.lsState == lsOff and p.path != a.tnFailed

proc canTurn(a: App): bool =
  ## turnFree, and the standby not busy with a turn (or waiting for one).
  a.turnFree and a.tnState == tnOff

proc sendStandby(a: App, start: float, back: bool, fadeIn: float, startIn = false)

proc turnDelay(a: App): var float =
  ## The standby's learned start delay for this turn: it differs going
  ## backward (mpv decodes back from a keyframe, and starts the sound with the
  ## picture) and with or without a picture. A file's ends have their own:
  ## too little run-up to put it in line there, it's learned turn by turn at
  ## the same place.
  a.tnDelays[ord(a.tnBack) * 2 + ord(a.tnVideo) + 4 * ord(a.tnEdge)]

proc smeared(a: App): bool =
  ## Whether the sound played backward isn't the mirror image of its own
  ## going forward: the equalizer (filters with a phase, up to a millisecond
  ## or so apart by frequency) or pitch correction's stretching at another
  ## speed.
  let p = a.player
  let (eqOn, gains) = a.equalizer
  eqOn and gains.anyIt(it != 0) or
    abs(p.speed - 1) > 1e-6 and p.h.getStr("audio-pitch-correction") != "no"

proc planTurn(a: App, at: float, back: bool, runUp: float, user: bool): bool =
  ## Sends the standby to its run-up for a turn at `at` (the file's time),
  ## to play backward from there or not; false if it can't be had, or there's
  ## no time for it.
  let (p, sb) = (a.player, a.standby)
  if not a.canTurn or back == p.backward: return false
  let dir = if p.backward: -1.0 else: 1.0
  let ahead = dir * (at - p.posNow) / max(p.speed, 0.01)  # wall seconds
  if ahead < a.tnPrep + TurnArm + 0.05: return false
  # Inside the file as Ping-Pong would turn at its ends at the latest.
  if at > p.duration - TurnEdgeEnd + 1e-6 or at < TurnEdge - 1e-6: return false
  # The sound as the turn's filters take it (asked of the playing player,
  # going forward or not: not of the standby, which may be busy reading).
  a.tnFormat = p.turnFormat
  a.tnRate = p.h.getInt("audio-params/samplerate")
  if a.tnFormat.len == 0 or a.tnRate <= 0: return false
  # As much run-up past the turning point as the file has, and as there's
  # time for: it starts once the standby's there. Not from the very end:
  # sent backward there, mpv starts tens of milliseconds short of it.
  let room = if dir > 0: p.duration - 0.06 - at else: at
  let r = clamp(min(runUp, ahead - a.tnPrep - 0.05) * p.speed, 0, max(room, 0))
  (a.tnAt, a.tnBack, a.tnFrom, a.tnRunUp, a.tnUser) = (at, back, p.backward, r, user)
  a.tnEdge = not user and a.pingPongFile and not a.pingPongAb
  a.tnVideo = p.hasRealVideo
  # Not mirrored exactly (smeared), a short crossfade would leave a hole.
  # The longest one smooths it over.
  let stretch = abs(p.speed - 1) > 1e-6 and p.h.getStr("audio-pitch-correction") != "no"
  a.tnSmear = a.smeared
  a.tnFadeLen = if stretch: TurnFadeStretch else: TurnFade
  # With no room (a file's end), the crossfade can't reach past the turning
  # point: it ends there, the standby's sound fading in from where it starts.
  a.tnCenter = at - dir * max(a.tnFadeLen / 2 - r, 0)
  a.tnJumps = p.jumps
  a.tnArmed = false
  a.tnInstant = false
  a.tnExpect = 1
  a.tnPass = 0
  a.tnMeasureAt = 0
  # mpv mustn't go on to a gapless next file once the turn's done.
  p.queueNext("")
  a.sendStandby(at + dir * r, back, a.tnCenter)
  a.tnState = tnLoading
  a.turnTrace(&"plan at {at:.4f} back={back} runup={r:.3f} from {p.posNow:.4f} prep {a.tnPrep:.3f}")
  true

proc standbyDemux(a: App, back: bool): DemuxMode =
  ## How the standby reads the file playing for a turn (DemuxMode): played
  ## backward, or sound alone (as the playing player does), in mpv's core; a
  ## video played forward, read ahead.
  if back or not a.player.hasRealVideo: dmThreadless else: dmAhead

proc standbyOpens(a: App, back: bool): bool =
  ## Whether sendStandby opens the file playing anew (a while more) rather
  ## than seeking: the standby has another, or reads it otherwise than a
  ## turn this way wants. A video played forward reads either way.
  let (p, sb) = (a.player, a.standby)
  sb.path != p.path or sb.source != p.source or not sb.loaded or
    (back or not p.hasRealVideo) and sb.demux != a.standbyDemux(back)

proc sendStandby(a: App, start: float, back: bool, fadeIn: float, startIn = false) =
  ## The standby to `start` in the file playing, paused, facing backward or
  ## not, its sound faded in at fadeIn (silent before it), or from where it
  ## starts (startIn).
  let (p, sb) = (a.player, a.standby)
  (a.sbPath, a.sfPath) = ("", "")  # the standby holds the file for the turn now
  sb.h.setProp("pause", true)
  sb.stopped = false
  sb.setBackward(back)
  sb.setTurnFades(fadeIn = fadeIn, d = a.tnFadeLen, startIn = startIn)
  sb.h.setProp("hwdec", if back or a.pingPongOn: "no" else: hwdecMode())
  sb.muted = p.muted
  sb.h.setProp("mute", p.muted)
  sb.setVolume(p.volume)
  let f = (proc (t: float): string = formatFloat(t, ffDecimal, 6))
  if a.standbyOpens(back):
    sb.setDemuxing(a.standbyDemux(back))
    (sb.path, sb.source, sb.partStart, sb.partEnd, sb.fullDuration) = (p.path, p.source, 0.0, 0.0, 0.0)
    # How far back mpv reads at a time goes by the file's size and length:
    # the one opening, not the one the standby had (or none).
    sb.duration = p.duration
    if back: sb.setBackStep()
    sb.loaded = false
    sb.loadError = ""
    sb.sphere = p.sphere  # its added tracks come with mirroring
    # Before opening: changed later, it would reopen the sound output.
    sb.h.setProp("audio-device", p.h.getStr("audio-device"))
    sb.h.commandAsync("loadfile", if p.source.len > 0: p.source else: p.path, "replace", "-1",
      "start=" & f(start) & (if p.openOpts.len > 0: "," & p.openOpts else: ""))
  else:
    sb.h.commandAsync("seek", f(start), "absolute", "exact")
    sb.seeking = true  # until mpv says otherwise
  a.tnAsked = sb.restarts
  a.tnSentAt = now()

proc cancelTurn(a: App) =
  ## Called off before the takeover: the standby stops, the playing player
  ## keeps its sound.
  if a.tnState notin {tnLoading, tnReady, tnRolling}: return
  a.turnTrace(&"cancel in {a.tnState}")
  a.standby.h.setProp("pause", true)
  a.standby.clearTurnFades()
  a.player.clearTurnFades()
  a.tnInstant = false
  a.tnState = tnOff

proc heardNow(p: Player): float =
  ## Where the sound heard is now, the file's time: mpv's audio-pts as of
  ## now; the picture's time (posNow) when that can't be had.
  for i in 0 ..< 3:
    let (h, at) = p.heardPos
    if not math.isNaN(h):
      return h + (if p.backward: -1.0 else: 1.0) * (now() - at) * p.speed
  p.posNow

proc turnHere(a: App, back: bool) =
  ## The playing player turns around itself, at once, from the sound heard
  ## (the Play button's turn without a picture, or when the standby can't
  ## have it). mpv drops the sound it has queued (~0.44 s filtered ahead of
  ## what's heard, out of a fade's reach), and with the file read without
  ## the demuxer thread (threadless), the sound going the other way follows
  ## with no gap, from the spot heard to a fraction of a millisecond; now and
  ## then a PipeWire cycle (21 ms) later, as the drop lands (tmp/revsnd:
  ## runapp.sh, exact2.py; FLAC, MP3, AAC). Set apart, the turn and its seek
  ## race (Player.turnAt). mpv's own turn goes back from its time, ~60 ms
  ## behind what's heard; a link, or a cue track (a part of its file), is
  ## left to that, and a video read ahead (dmAhead) opens again backward
  ## (turnSelf).
  let p = a.player
  if back == p.backward: return
  if not p.playing or p.opening or p.seeking or p.eofReached or p.demux == dmAhead or
     p.duration <= 0 or p.path.contains("://") or p.partEnd > 0:
    a.turnSelf(back)
    return
  let dir = if p.backward: -1.0 else: 1.0
  let at = clamp(p.heardNow, 0, p.duration)
  # Its sound going the other way from there is the mirror image of what was
  # heard: the wave goes on unbroken, no fade wanted (one would only break it,
  # going by a simulation on music, tmp/revsnd/clicksim.py). Unless the sound
  # isn't mirrored exactly (smeared): it fades in then (afade takes the
  # formats turnFormat names; others would have mpv reopen its output).
  let center = if a.smeared and p.turnFormat.len > 0: at - dir * TurnHereFade / 2 else: NaN
  let restarts = p.restarts
  p.turnAt(back, at, fadeIn = center, d = TurnHereFade, soft = back and p.hasVideo and not a.softDecode)
  if not math.isNaN(center):
    (a.tnFadeIn, a.tnFadeInAt, a.tnFadeInLen, a.tnFadeInRestarts) = (p, center, TurnHereFade, restarts)
  a.turnTrace(&"here at {at:.4f} back={back}")

proc missedTurn(a: App) =
  ## The standby not ready in time, or not able: the Play button's turn
  ## goes on without it (turnHere); Ping-Pong's turns the plain way
  ## (pingPong, handleEof).
  let (user, back) = (a.tnUser, a.tnBack)
  a.cancelTurn()
  if user: a.turnHere(back)

proc turnLate(a: App): float =
  ## How much later than the playing player the standby gets to the turning
  ## point, media seconds (negative: sooner), as both are heard; NaN when
  ## that can't be told now. They mirror each other there: the sum of their
  ## places stays twice the turning point's.
  let (p, sb) = (a.player, a.standby)
  let dir = if p.backward: -1.0 else: 1.0
  var v: seq[float]
  for i in 0 ..< 3:
    let (mp, mt) = p.heardPos
    let (sp, st) = sb.heardPos
    if math.isNaN(mp) or math.isNaN(sp): continue
    v.add dir * (sp + mp + dir * p.speed * (st - mt) - 2 * a.tnAt)
  if v.len < 2: return NaN
  v.sort
  v[v.len div 2]

proc alignTurn(a: App) =
  ## While the standby runs up, unheard: measures how far off it is and puts
  ## it in line, to the sample (Player.setTurnFades' shift), with the
  ## crossfade as short as that allows; measured again once that's heard,
  ## and mended if there's time.
  let (p, sb) = (a.player, a.standby)
  if a.tnMeasureAt == 0 or now() < a.tnMeasureAt or sb.seeking: return
  let late = a.turnLate
  if math.isNaN(late): return  # again next pass
  # Way off: one of them stalled (a slow disk?), nothing to mend.
  if abs(late) > 0.25:
    a.turnTrace(&"late {late * 1000:+.1f} ms: way off")
    a.missedTurn()
    return
  inc a.tnPass
  a.tnMeasureAt = 0
  # The first one: how late it started, for the next turn to start it that
  # much earlier.
  if a.tnPass == 1: a.turnDelay = clamp(a.turnDelay + late, -0.15, 0.25)
  let dir = if p.backward: -1.0 else: 1.0
  let ahead = dir * (a.tnAt - p.posNow) / max(p.speed, 0.01)
  a.turnTrace(&"measure {a.tnPass}: late {late * 1000:+.2f} ms, {ahead:.3f} s ahead")
  # A change must reach the standby's sound before mpv filters it for the
  # turning point (~0.44 s ahead, TurnArm), with time to spare for a busy
  # core: else it stays as it is.
  let shift = if abs(late) >= TurnClose: late else: 0.0
  a.tnExpect = if shift != 0: 0.0003 else: abs(late) + 0.0002
  if ahead < TurnArm + 0.04: return
  # The crossfade as short as that allows, unless the playing player's
  # fade-out is in already (or there's no run-up: it ends at the turning point).
  let d = if a.tnArmed or a.tnCenter != a.tnAt or a.tnSmear: a.tnFadeLen
          else: clamp(4 * a.tnExpect, TurnFadeMin, TurnFade)
  if shift == 0 and d == a.tnFadeLen: return
  a.tnFadeLen = d
  sb.setTurnFades(fadeIn = a.tnCenter, d = d, shift = shift, fmt = a.tnFormat, rate = a.tnRate)
  if shift != 0: a.tnMeasureAt = now() + TurnSettle  # to check, once heard

proc swapPlayers(a: App) =
  ## The standby becomes the playing player, and the playing one the standby.
  let (old, sb) = (a.player, a.standby)
  a.mirrorStandby()  # anything changed meanwhile
  (sb.muted, sb.volume) = (old.muted, old.volume)
  sb.h.setProp("mute", old.muted)
  a.player = sb
  a.standby = old
  (sb.hidden, old.hidden) = (false, true)
  sb.justLoaded = false  # not to be taken for a file opened
  a.framePending = false
  a.renderNow = true  # the new one's frame, right away
  a.sbPending = false
  a.pingPongLast = sb.timePos

proc turnOver(a: App) =
  ## At the turning point: the standby, running up, becomes the playing
  ## player. The other one plays on unheard until its fade-out's heard.
  let (old, sb) = (a.player, a.standby)
  a.swapPlayers()
  (a.tnOld, a.tnFadeIn, a.tnFadeInAt, a.tnFadeInLen) = (old, sb, a.tnCenter, a.tnFadeLen)
  a.tnFadeInRestarts = sb.restarts - 1  # playing from there already
  a.tnOverAt = now()
  a.tnState = tnFading
  a.turnTrace(&"over at {old.posNow:.4f} (standby {sb.posNow:.4f})")

proc seekOver(a: App) =
  ## The Play button's turn with a picture (tnInstant), at its turning
  ## point: the playing player stops there, its sound breaking off, and the
  ## standby, waiting there with its picture and its sound faded in, plays
  ## on from it. The old one waits paused, the file open facing its way: the
  ## standby parked for the next turn.
  let (old, sb) = (a.player, a.standby)
  old.h.setProp("pause", true)
  a.swapPlayers()
  sb.h.setProp("pause", false)
  sb.paused = false  # mpv says so in a moment; playing now for what follows
  if math.isNaN(a.tnCenter): a.tnFadeIn = nil
  else:
    (a.tnFadeIn, a.tnFadeInAt, a.tnFadeInLen) = (sb, a.tnCenter, a.tnFadeLen)
    a.tnFadeInRestarts = sb.restarts - 1  # sought there already
  a.tnInstant = false
  a.tnState = tnParked
  a.turnTrace(&"seek over at {old.posNow:.4f} (standby {sb.posNow:.4f})")

proc unpark(a: App) =
  if a.tnState notin {tnParking, tnParked}: return
  a.standby.h.setProp("pause", true)
  a.tnState = tnOff

proc park(a: App) =
  ## With Enable reverse playback on and a video playing, the standby has it
  ## open (read as standbyDemux has it), facing the other way and paused, so
  ## the Play button's turn only has it seek (seekTurn): opening the file
  ## would take a while more. Already so (the player a turn took over from),
  ## it stays as it is.
  let (p, sb) = (a.player, a.standby)
  (a.sbPath, a.sfPath) = ("", "")  # the standby holds the file for the turn now
  if not a.standbyOpens(not p.backward) and not sb.opening and sb.loadError.len == 0 and
     sb.backward != p.backward:
    if not sb.paused: sb.h.setProp("pause", true)
    a.tnState = tnParked
    return
  # Where in the file doesn't matter: it's sent to the turn on the click.
  let x = clamp(p.posNow, TurnEdge, max(p.duration - TurnEdgeEnd, TurnEdge))
  # Silent all through: its fade-in far ahead of it.
  a.sendStandby(x, not p.backward, if p.backward: 1e5 else: -1e5)
  a.tnState = tnParking
  a.turnTrace(&"park at {x:.3f}")

proc parkTick(a: App) =
  ## Keeps the standby parked while Enable reverse playback is on and a
  ## video plays (not in a ping-pong loop, which turns by itself). Without
  ## a picture, the playing player turns itself (turnHere).
  if a.tnState notin {tnOff, tnParking, tnParked}: return
  let (p, sb) = (a.player, a.standby)
  if not (a.cfg.reversePlayback and not (a.pingPongFile or a.pingPongAb) and not a.tnQueued and
          p.hasRealVideo and a.turnFree):
    a.unpark()
    return
  if a.tnState == tnOff or sb.path != p.path or sb.source != p.source or sb.backward == p.backward:
    a.park()

proc seekTurn(a: App, back: bool): bool =
  ## The Play button's turn with a picture: the standby goes to where
  ## playback will be once it's there (tnSeekPrep, learned), facing the
  ## other way, its sound fading in there, and takes over as soon as playback
  ## gets there (seekOver). Played backward, mpv decodes from the keyframe
  ## before the spot: a parked standby had 3 s of 1080p H.264 ready in
  ## ~0.15 s, where the playing player turning itself stopped the sound and
  ## picture for 0.3-0.5 s (tmp/revsnd). False if the standby can't.
  let (p, sb) = (a.player, a.standby)
  if a.tnState notin {tnOff, tnParking, tnParked} or back == p.backward or not a.turnFree:
    return false
  let dir = if p.backward: -1.0 else: 1.0
  # As sendStandby opens the file (a while more) or only seeks.
  let opens = a.standbyOpens(back)
  let lead = a.tnSeekPrep + TurnSeekMargin + (if opens: TurnOpenExtra else: 0)
  var at = p.heardNow + dir * lead * p.speed
  # Sent to a spot, mpv starts the sound with the frame holding it, up to a
  # frame's time away (tmp/revsnd): the turn's at the start of a frame, on
  # the grid of the one shown, the standby sent a little inside it.
  let fps = a.frameRate(p.path)
  var inside = 0.0
  if fps > 0 and not p.seeking:
    let k = (at - p.timePos) * fps
    at = p.timePos + (if dir > 0: ceil(k) else: floor(k)) / fps
    inside = min(0.002, 0.25 / fps)
  if at > p.duration - TurnEdgeEnd or at < TurnEdge: return false
  (a.tnAt, a.tnBack, a.tnFrom, a.tnRunUp, a.tnUser) = (at, back, p.backward, 0.0, true)
  (a.tnInstant, a.tnOpens, a.tnEdge, a.tnVideo, a.tnArmed) = (true, opens, false, true, false)
  a.tnFadeLen = TurnHereFade
  # Its sound fades in from wherever it starts (two players can't carry the
  # wave on unbroken), if afade takes the sound's format (Player.turnFormat).
  let fades = p.turnFormat.len > 0
  a.tnCenter = if fades: at - dir * TurnHereFade / 2 else: NaN
  a.tnJumps = p.jumps
  a.tnMeasureAt = 0
  # mpv mustn't go on to a gapless next file once the turn's done.
  p.queueNext("")
  a.sendStandby(at + inside, back, NaN, startIn = fades)
  a.tnState = tnLoading
  a.turnTrace(&"seek turn at {at:.4f} back={back} from {p.posNow:.4f}, lead {lead:.3f}")
  true

proc turnTo(a: App, back: bool) =
  ## The Play button turning playback around, at once: a video as soon as
  ## the standby has its picture there (seekTurn), anything else from the
  ## sound heard at the click (turnHere).
  let p = a.player
  case a.tnState
  of tnLoading, tnReady:
    if back == p.backward:  # asked to go on the way it goes: called off
      a.turnTrace("called off")
      a.cancelTurn()
    return  # else on its way already
  of tnRolling:
    if back == p.backward and (not a.tnArmed or
       (if p.backward: -1.0 else: 1.0) * (a.tnAt - p.posNow) / p.speed > TurnArmAt):
      a.turnTrace("called off")
      a.cancelTurn()
      return
    a.tnQueued = back == p.backward  # too late to call off: back after it
    return
  of tnFading:
    a.tnQueued = back != p.backward
    return
  of tnOff, tnParking, tnParked: discard
  if back == p.backward: return
  if p.playing and p.hasRealVideo and a.seekTurn(back): return
  a.unpark()
  a.turnHere(back)

proc pingPongTurn(a: App) =
  ## Ping-Pong's next turn, at B or A, or the file's end or start, readied
  ## as soon as the standby's free.
  let p = a.player
  if not (a.pingPongAb or a.pingPongFile) or not p.playing or a.tnQueued: return
  let (at, back) =
    if a.pingPongAb: (if p.backward: (a.loopA, false) else: (a.loopB, true))
    elif p.backward: (TurnEdge, false)
    else: (p.duration - TurnEdgeEnd, true)
  # Stop or Pause after current takes the forward end as the file's (handleEof).
  if a.pingPongFile and not a.pingPongAb and not p.backward and a.afterCurrent != acOff: return
  discard a.planTurn(at, back, TurnRunUp, user = false)

proc turnBroken(a: App): bool =
  ## Something took the playing player elsewhere since the turn was planned,
  ## or its reason went.
  let p = a.player
  p.jumps != a.tnJumps or p.stopped or not p.loaded or p.opening or
    p.backward != a.tnFrom or a.synced or p.path != a.standby.path or
    not a.tnUser and not (a.pingPongAb and a.tnAt == (if p.backward: a.loopA else: a.loopB) or
                          a.pingPongFile and not a.pingPongAb)

proc armTurn(a: App) =
  ## The playing player's fade-out in, as long as the standby's fade-in
  ## (alignTurn shortens that once it's lined it up).
  let p = a.player
  let ahead = (if p.backward: -1.0 else: 1.0) * (a.tnAt - p.posNow) / max(p.speed, 0.01)
  p.setTurnFades(fadeOut = a.tnCenter, d = a.tnFadeLen)
  a.tnArmed = true
  a.turnTrace(&"arm {a.tnFadeLen * 1000:.1f} ms crossfade, {ahead:.3f} s ahead (expect {a.tnExpect * 1000:.2f} ms off)")

proc turnTick(a: App) =
  ## Each pass: a seamless turn's next step.
  let sb = a.standby
  if sb == nil: return
  # The new playing player's fade-in, once heard, goes from af: once its
  # seek there is made (its time before then is the old way's).
  let q = a.tnFadeIn
  if q != nil and (q != a.player or not q.playing or
     q.restarts > a.tnFadeInRestarts and not q.seeking and
     (if q.backward: -1.0 else: 1.0) * (q.posNow - a.tnFadeInAt) > a.tnFadeInLen / 2 + 0.06):
    q.clearTurnFades()
    a.tnFadeIn = nil
  if a.tnState == tnOff: a.pingPongTurn()
  a.parkTick()
  if a.tnState == tnOff: return
  discard sb.pollEvents()
  if traceTurns and a.tnState notin {tnLoading, tnParking, tnParked} and now() - a.sbUsedAt > 0.04:
    a.turnTrace(&"slow pass: {(now() - a.sbUsedAt) * 1000:.0f} ms")
  a.sbUsedAt = now()
  let p = a.player
  let dir = if p.backward: -1.0 else: 1.0
  let s = max(p.speed, 0.01)
  if a.tnState in {tnLoading, tnReady, tnRolling} and a.turnBroken:
    let (user, back, paused) = (a.tnUser, a.tnBack, p.paused and not p.stopped)
    a.turnTrace(&"broken: jumps {p.jumps}/{a.tnJumps} backward {p.backward}/{a.tnFrom}")
    a.cancelTurn()
    # Paused, a turn makes no sound: the Play button's goes the plain way.
    if user and paused and p.jumps == a.tnJumps and p.backward == a.tnFrom: a.turnSelf(back)
    return
  let ahead = dir * (a.tnAt - p.posNow) / s  # wall seconds to the turning point
  case a.tnState
  of tnOff, tnParked: discard
  of tnParking:
    if sb.loadError.len > 0:
      a.tnFailed = p.path
      a.unpark()
    elif sb.justLoaded:
      sb.justLoaded = false
      a.mirrorStandby()
    elif sb.loaded and sb.restarts > a.tnAsked and not sb.seeking:
      a.tnPrep = clamp(0.7 * a.tnPrep + 0.3 * 1.3 * (now() - a.tnSentAt), 0.05, 3)
      a.mirrorStandby()
      a.tnState = tnParked
      a.turnTrace(&"parked after {now() - a.tnSentAt:.3f} s")
  of tnLoading:
    if sb.loadError.len > 0:
      a.tnFailed = p.path
      a.missedTurn()
      return
    if sb.justLoaded:
      sb.justLoaded = false
      a.mirrorStandby()
    if sb.loaded and sb.restarts > a.tnAsked and not sb.seeking:
      let took = now() - a.tnSentAt
      if not a.tnInstant:
        a.tnPrep = clamp(0.7 * a.tnPrep + 0.3 * 1.3 * took, 0.05, 3)
      elif not a.tnOpens:
        # Up at once, down slowly: it varies with how far the keyframe is,
        # and late, the turn goes back to where it's waiting.
        a.tnSeekPrep = clamp(max(took, 0.7 * a.tnSeekPrep + 0.3 * took), 0.03, 2)
      a.mirrorStandby()
      a.tnState = tnReady
      a.turnTrace(&"ready after {took:.3f} s at {sb.timePos:.4f}, {ahead:.3f} s ahead")
    elif a.tnInstant:
      if now() - a.tnSentAt > 2.5:  # a slow disk? Not waited on any longer
        a.turnTrace("standby too slow")
        a.missedTurn()
    elif ahead < TurnArm + 0.05 and not p.paused:
      a.turnTrace(&"not ready in time ({ahead:.3f} s ahead)")
      a.missedTurn()
  of tnReady:
    if a.tnInstant:
      if not p.playing and not p.eofReached:
        # Paused meanwhile: it turns where it is (silent).
        let back = a.tnBack
        a.turnTrace("paused")
        a.cancelTurn()
        if p.paused and not p.stopped: a.turnSelf(back)
        return
      # Timed by the sound heard; past it already (the standby slow), the
      # turn goes back there.
      let near = if p.eofReached: 0.0 else: dir * (a.tnAt - p.heardNow) / s
      if near > 0.02: return
      if near > 0.001: sleep(int(near * 1000))  # closer than a pass of the loop
      a.seekOver()
      return
    if not p.playing and not p.eofReached: return  # waits ready
    # Started a little late (a pass of the loop can take a while: the
    # visualizer drawing), alignTurn makes up for it; much later, its run-up
    # would end past the turning point.
    # Without run-up (a file's end) the start is all there is: timed by the
    # sound heard (posNow lags it there, and the end may come first).
    var near = ahead
    if a.tnRunUp / s < 0.1 and ahead < 0.3:
      let (hp, ht) = p.heardPos
      if not math.isNaN(hp): near = dir * (a.tnAt - hp) / s - (now() - ht)
    let rollIn = near - (a.tnRunUp + a.turnDelay) / s
    # Started late, alignTurn mends it given run-up; else it's that late.
    let tolerance = if a.tnRunUp / s >= TurnArm + 0.15: 0.2 else: 0.08
    if rollIn < -tolerance and not p.eofReached or ahead < TurnArm and not a.tnArmed:
      a.turnTrace(&"missed the start ({rollIn:.3f} s, {ahead:.3f} s ahead)")
      a.missedTurn()
      return
    # Too little run-up to line it up (a file's end): the fades go in now,
    # with time to spare; else once it's lined up (alignTurn), or by TurnArmAt.
    if not a.tnArmed and (ahead <= TurnArmAt or a.tnRunUp / s < TurnArm + 0.15 and ahead < 2):
      a.armTurn()
    if rollIn <= 0 or p.eofReached:
      a.mirrorStandby()
      sb.h.setProp("mute", p.muted)
      sb.h.setProp("pause", false)
      a.tnRolledAt = now()
      # Measured once it's had time to start; with too little run-up to put
      # it in line (a file's end) as soon as can be, to start the next one
      # better.
      a.tnMeasureAt = now() + (if a.tnRunUp / s >= TurnArm + 0.15: TurnStart else: 0.03)
      a.tnState = tnRolling
      a.turnTrace(&"roll at {p.posNow:.4f}, {ahead:.3f} s ahead")
  of tnRolling:
    # At the end, mpv pauses there by itself: the standby takes over then.
    if p.eofReached:
      a.turnOver()
      return
    if not p.playing:
      # Paused (the Play button's turns then the plain way, unheard).
      let (user, back) = (a.tnUser, a.tnBack)
      a.turnTrace("paused")
      a.cancelTurn()
      if user and p.paused and not p.stopped: a.turnSelf(back)
      return
    a.alignTurn()
    if a.tnState != tnRolling: return  # given up
    if not a.tnArmed:
      if ahead < TurnArm:  # too late for the fades (the loop held up)
        a.turnTrace(&"too late for the fades ({ahead:.3f} s ahead)")
        a.missedTurn()
        return
      # Once the standby's lined up (the crossfade's length known), or at
      # the latest TurnArmAt.
      if a.tnPass > 0 or ahead <= TurnArmAt: a.armTurn()
    # The picture goes over at the turning point (its sound's fades are in
    # place); a file's end waits a moment for its measurement.
    let measuring = a.tnRunUp / s < TurnArm + 0.15 and a.tnMeasureAt > 0 and
      ahead > -0.05 / s
    if ahead <= 0.004 / s and not measuring: a.turnOver()
  of tnFading:
    # Its fade-out heard (or nothing more to hear): it waits as the standby.
    # By the sound heard: the picture's time (posNow) can be ahead of it, by
    # more than the crossfade at a higher speed.
    let old = a.tnOld
    let odir = if old.backward: -1.0 else: 1.0
    let (heard, _) = if old.playing and not old.eofReached: old.heardPos else: (NaN, 0.0)
    if not old.playing or old.eofReached or now() - a.tnOverAt > 1 or
       not math.isNaN(heard) and odir * (heard - a.tnCenter) > a.tnFadeLen / 2 + 0.01:
      old.h.setProp("pause", true)
      old.clearTurnFades()
      a.tnOld = nil
      a.tnState = tnOff
      a.turnTrace("faded")
      if a.tnQueued:
        a.tnQueued = false
        a.turnTo(not a.player.backward)

proc releaseStandby(a: App) =
  ## Its render context, once nothing's needed the standby a while. Loop
  ## frames leave it open.
  let sb = a.standby
  if sb == nil or sb.render == nil: return
  if a.sbState != sbOff or a.lfState in {lfSeeking, lfStepping} or a.sfOn or a.tnState != tnOff:
    a.sbUsedAt = now()
    return
  discard sb.pollEvents()
  if now() - a.sbUsedAt < ContextIdle: return
  if sb.path.len > 0:
    sb.close()
    a.sfPath = ""
  else: sb.freeRender()

proc renderStandby(a: App) =
  ## The standby's frames go to its own target, unseen, so it plays on and
  ## shows the right one the moment it takes over.
  let sb = a.standby
  if sb == nil or a.sbState notin {sbSeeking, sbReady, sbRolling} and
     a.tnState notin {tnParking, tnParked, tnLoading, tnReady, tnRolling, tnFading}: return
  if (sb.render.update() and MpvRenderUpdateFrame) != 0:
    a.sbPending = true
  if not a.sbPending: return
  if a.sbState == sbRolling or a.tnState in {tnRolling, tnFading}:
    let due = sb.render.nextFrameTarget()
    if due != 0 and mpv_get_time_ns(sb.h) < due - 1_500_000: return
  a.sbPending = false
  sb.target.ensureSize(a.player.target.w, a.player.target.h)
  sb.render.render(sb.target)
  # Once told of swaps (while it was the shown one), mpv waits for each.
  sb.render.reportSwap()

# --- loop sound -------------------------------------------------------------
# A jump back from B to A, a seek or a standby's takeover, is never exact to
# the sample: every round the sound breaks off, or skips or repeats a little,
# which in a short loop is much of what's heard. While a loop plays, its
# sound comes from a third, video-less player instead (Player.loopSoundAt),
# with no seam at all. It starts at one of the playing player's jumps back,
# from then on silent like the standby; their jumps back keep time with it.

const
  LoopSoundMax = 60.0     ## longer loops keep their own sound: it holds the
                          ## loop's whole sound in memory
  LoopSoundPreroll = 0.1  ## decoding starts this much before A

proc soundPhase(a: App): float =
  ## Where in the loop the loop sound is heard now (at A until it gets there).
  a.lsA + floorMod(max(a.lsound.posNow - a.lsA, 0), a.lsB - a.lsA)

proc soundTarget(a: App): float =
  ## Where in the loop the picture belongs now: the loop sound's place, and
  ## audio-delay's (sound that late shows with the picture that far on).
  let delay = try: parseFloat(a.player.props.getOrDefault("audio-delay", "0"))
              except ValueError: 0.0
  a.lsA + floorMod(a.soundPhase + delay - a.lsA, a.lsB - a.lsA)

proc silenceShown(a: App, on: bool) =
  ## The playing player's own sound, and the standby's, down while the loop
  ## sound is heard: volume-gain, which nothing else uses or shows.
  if on == a.lsSilent: return
  a.lsSilent = on
  for p in [a.player, a.standby]:
    if p != nil: p.h.setProp("volume-gain", if on: -150.0 else: 0.0)

proc armLoopSound(a: App) =
  ## The loop sound to A, to wait there; the playing player's own sound until
  ## it's heard.
  let s = a.lsound
  a.silenceShown(false)
  if a.lsSrc != s.path or not s.loaded:
    # Before opening: changed later, it would reopen the sound output.
    s.h.setProp("audio-device", a.player.h.getStr("audio-device"))
  s.loopSoundAt(a.lsSrc, a.lsTrack, a.lsA, a.lsB, max(a.lsA - LoopSoundPreroll, 0))
  a.lsAsked = s.restarts
  a.lsState = lsLoading
  a.lsCheck = -1

proc loopSoundOff(a: App) =
  a.silenceShown(false)
  a.lsKey = ""
  if a.lsState == lsOff: return
  a.lsState = lsOff
  a.lsound.h.setProp("pause", true)
  a.lsound.close()

proc nativeJumps(a: App) =
  ## The playing player's own jumps back to A (no standby to take over) while
  ## the loop sound plays: a seek takes a while, so it goes that much before
  ## the sound's B, learned from how each one landed.
  let p = a.player
  let (la, lb) = (a.lsA, a.lsB)
  let span = lb - la
  if a.lsCheck >= 0 and p.restarts > a.lsCheck and not p.seeking and p.timePos > la + 0.001:
    a.lsCheck = -1
    var e = p.posNow - a.soundTarget  # ahead of the sound: went too early
    e -= span * round(e / span)
    a.lsLead = clamp(a.lsLead - clamp(e, -0.1, 0.1) / 2, 0.01, 0.9 * span)
  let late = a.lsSoughtRound < a.lsRound - 1  # missed last round's B
  if late or a.lsSoughtRound < a.lsRound and a.soundTarget >= lb - a.lsLead:
    a.lsSoughtRound = if late: a.lsRound - 1 else: a.lsRound
    a.lsCheck = p.restarts
    p.h.commandAsync("seek", formatFloat(la, ffDecimal, 6), "absolute", "exact")

proc soundHeard(a: App, tookOver: bool, late = false) =
  ## The playing player's jump back: from here on, the loop sound is heard.
  ## `late`: it only started now, nothing to learn its start from.
  let p = a.player
  a.silenceShown(true)
  if not tookOver and not p.seeking and not p.hasRealVideo and not late:
    p.h.commandAsync("seek", formatFloat(a.lsA, ffDecimal, 6), "absolute", "exact")
  a.lsState = lsOn
  a.lsHeard = if late: NaN else: now()
  a.lsRound = 0
  a.lsSoughtRound = -1
  a.lsCheck = if tookOver: -1 else: p.restarts
  a.lsPhase = a.lsA
  a.lsMoved = NaN

proc loopSound(a: App) =
  ## Keeps the loop sound ready for the loop playing, has it take over the
  ## sound at a jump back, and the jumps back in time with it.
  let s = a.lsound
  if s == nil: return
  discard s.pollEvents()
  let p = a.player
  let (la, lb) = a.loopRegion
  var (src, track) = (p.path, $p.selectedTrack("audio"))
  for t in p.tracks:
    if t.kind == "audio" and t.selected and t.external: (src, track) = (t.file, "auto")
  let need = lb > la and lb - la <= LoopSoundMax and track != "0" and p.loaded and
    not p.stopped and p.path.len > 0 and not p.path.contains("://")
  if not need:
    a.loopSoundOff()
    return
  let key = src & "\n" & track & "\n" & $la & "\n" & $lb
  if key != a.lsKey:
    a.loopSoundOff()
    a.lsKey = key
    (a.lsSrc, a.lsTrack, a.lsA, a.lsB) = (src, track, la, lb)
    a.lsShown = p
    a.lsJumps = p.jumps
    a.armLoopSound()
    return
  if s.loadError.len > 0: return  # can't open it: the playing player's sound
  # The playing player sent elsewhere (seek, step): from A again. Not a
  # standby taking over.
  let tookOver = p != a.lsShown
  let jumped = not tookOver and p.jumps != a.lsJumps
  a.lsShown = p
  a.lsJumps = p.jumps
  if jumped and a.lsState in {lsRolling, lsOn}:
    if a.sbState == sbRolling:  # not to take over from where it went
      a.standby.h.setProp("pause", true)
      a.standbyBack()
    a.armLoopSound()
    return
  let heard = a.lsState in {lsRolling, lsOn}
  if abs(s.volume - p.volume) > 0.001: s.setVolume(p.volume)
  if s.muted != (p.muted or not heard):
    s.muted = p.muted or not heard
    s.h.setProp("mute", s.muted)
  if abs(s.speed - p.speed) > 1e-6:
    s.speed = p.speed
    s.h.setProp("speed", p.speed)
  let pos = p.posNow
  case a.lsState
  of lsOff: discard
  of lsLoading:
    if s.loaded and s.restarts > a.lsAsked:
      a.lsState = lsReady
  of lsReady:
    # Started as long before the playing player's B as it takes to get
    # going, or at A for loops shorter than that. Missed (the jump back came
    # first): right away, a moment late.
    let at = max(lb - s.startDelay, la)
    let wrapped = not jumped and (tookOver or
      a.lsPhase >= lb - 0.05 and p.timePos < a.lsPhase - (lb - la) / 2)
    if p.playing and (wrapped or not p.seeking and pos >= at and pos < lb):
      s.muted = p.muted
      s.h.setProp("mute", s.muted)
      s.h.setProp("pause", false)
      s.paused = false
      a.lsState = lsRolling
      a.lsRollAt = now()
      a.lsPhase = pos
      if wrapped: a.soundHeard(tookOver, late = true)
    elif jumped: a.lsPhase = 0  # where the playing player was before B
    elif not p.seeking: a.lsPhase = pos
  of lsRolling:
    if tookOver or p.seeking or pos >= lb - 0.004 or p.timePos < a.lsPhase - 0.3:
      a.soundHeard(tookOver)
    elif not p.playing or now() - a.lsRollAt > (lb - la) / max(p.speed, 0.01) + 1:
      a.armLoopSound()  # paused, or never got there
    else: a.lsPhase = max(a.lsPhase, pos)
  of lsOn:
    if not math.isNaN(a.lsHeard) and s.timePos > la + 0.0005:
      # How long it took to be heard: when its A was, against when wanted.
      # Learned in one go, there being one such start a loop.
      let late = (now() - a.lsHeard) * s.speed - (s.posNow - la)
      s.startDelay = clamp(s.startDelay + late, 0, 0.3)
      a.lsHeard = NaN
    if not p.playing:
      if not s.paused:
        s.h.setProp("pause", true)
        s.paused = true
      return
    if s.paused:
      s.h.setProp("pause", false)
      s.paused = false
      a.lsMoved = NaN
    # A sound that stopped coming (its output gone, say): the playing
    # player's own again.
    if s.timePos != a.lsMoved:
      (a.lsMoved, a.lsMovedAt) = (s.timePos, now())
    elif now() - a.lsMovedAt > 0.5:
      a.armLoopSound()
      return
    let ph = a.soundPhase
    if ph < a.lsPhase - (lb - la) / 2: inc a.lsRound
    a.lsPhase = ph
    if a.sbState == sbOff: a.nativeJumps()  # no standby for this loop

# --- loop frames ------------------------------------------------------------
# A loop too short for the standby jumps back by seeking, and a seek decodes
# from the keyframe before A: taking about as long as the loop, it leaves the
# picture all but frozen. The loop's frames are taken once instead, stepping
# the (otherwise idle) standby from A to B and rendering each frame into a
# texture of its own, then shown in turn, in time with the loop sound (or a
# clock of their own when there's no sound).

const
  LoopFrameLook = ["vid", "sid", "secondary-sid", "sub-delay", "sub-visibility",
    "sub-align-x", "sub-align-y", "sub-margin-x", "sub-margin-y", "sub-pos",
    "sub-scale", "sub-font", "sub-bold", "sub-italic", "sub-font-size",
    "sub-spacing", "sub-line-spacing", "sub-color", "sub-outline-size", "sub-outline-color",
    "sub-shadow-offset", "sub-back-color", "sub-ass-override", "video-margin-ratio-left",
    "video-margin-ratio-right",
    "video-margin-ratio-top", "video-margin-ratio-bottom", "keepaspect",
    "video-scale-x", "video-scale-y"]  ## what shows in a frame

proc loopFramesMax(a: App): int =
  ## Memory the frames may take, bytes (Options > System).
  clamp(a.cfg.loopFramesMB, 64, LoopFramesMaxMB) * 1024 * 1024

proc dropLoopFrames(a: App) =
  ## Frees them (in the next GL pass).
  a.lfTrash.add a.lfFrames
  a.lfFrames.setLen 0
  a.lfBytes = 0

proc loopFramesOff(a: App) =
  if a.lfState in {lfSeeking, lfStepping}: a.standby.h.setProp("pause", true)
  if a.lfSlotOpen:
    a.lfSlotOpen = false
    a.lfTrash.add a.lfSlot
  a.dropLoopFrames()
  a.lfState = lfOff
  a.lfKey = ""

proc loopFramesFailed(a: App) =
  ## The plain way for this loop: no retrying until it changes.
  let key = a.lfKey
  a.loopFramesOff()
  a.lfKey = key
  a.lfState = lfFailed

proc takeLoopFrames(a: App, tw, th: int) =
  ## GL pass: renders the standby's frame, once it has a new one, into a
  ## texture of its own, and steps it on to the next, up to B. The new time
  ## and the new frame come separately: each is rendered again on every
  ## update until they stop, so the frame kept is the one of that time.
  a.lfSize = (tw, th)
  if a.lfState notin {lfSeeking, lfStepping}: return
  let sb = a.standby
  if (sb.render.update() and MpvRenderUpdateFrame) != 0:
    a.lfPending = true
  if a.lfSlotOpen:
    if a.lfPending:
      a.lfPending = false
      sb.render.render(a.lfSlot.target)
      sb.render.reportSwap()
      a.lfSettleAt = now()
    elif now() - a.lfSettleAt > 0.025:
      a.lfSlotOpen = false
      a.lfFrames.add a.lfSlot
      a.lfBytes += tw * th * 4
      a.lfLastT = a.lfSlot.t
      a.lfState = lfStepping
      sb.h.commandAsync("frame-step")
      a.lfAskedAt = now()
    return
  # (A restart from before the load would still be at its old place.)
  let fresh = if a.lfState == lfSeeking:
                sb.loaded and sb.restarts > a.lfAsked and
                  sb.timePos >= a.lfStart - 0.001 and sb.timePos < a.lfStart + 0.1
              else: sb.timePos != a.lfLastT
  if not fresh:
    # Frames not to keep (from before the seek) still go somewhere: mpv
    # waits for each to be rendered before it gets on with the next.
    if a.lfPending:
      a.lfPending = false
      sb.target.ensureSize(tw, th)
      sb.render.render(sb.target)
      sb.render.reportSwap()
    return
  sb.justLoaded = false  # not to be taken for the standby's own loading
  let t = sb.timePos
  let (la, lb) = a.loopRegion
  if t >= lb - 0.0005 or a.lfState == lfStepping and t < a.lfLastT or sb.eofReached:
    # Past B (or the end): all there is.
    if a.lfFrames.len == 0: a.loopFramesFailed()
    else: a.lfState = lfDone
    return
  if a.lfBytes + tw * th * 4 > a.loopFramesMax:
    a.loopFramesFailed()
    return
  if t <= la + 0.0005:  # showing at A, so the ones before it never are
    a.dropLoopFrames()
  for _ in 1 .. 8:  # errors from before, not to be taken for this one's
    if glGetError() == GL_NO_ERROR: break
  a.lfSlot = LoopFrame(t: t)
  a.lfSlot.target.ensureSize(tw, th)
  if glGetError() == GL_OUT_OF_MEMORY:
    a.lfTrash.add a.lfSlot
    a.loopFramesFailed()
    return
  a.lfPending = false
  sb.render.render(a.lfSlot.target)
  sb.render.reportSwap()
  a.lfSlotOpen = true
  a.lfSettleAt = now()

proc loopFrames(a: App) =
  ## Keeps a short loop's frames taken, and picks the one to show.
  let p = a.player
  let sb = a.standby
  let (la, lb) = a.loopRegion
  let need = sb != nil and lb > la and lb - la < StandbyMinLoop and a.sbState == sbOff and
    a.tnState == tnOff and
    p.loaded and not p.stopped and p.hasRealVideo and not p.isSpherical and
    p.path.len > 0 and not p.path.contains("://") and a.lfSize[0] > 1
  var want = -1
  a.lfOn = false
  if not need:
    if a.lfState != lfOff: a.loopFramesOff()
  else:
    # The memory allowed too: changed, a loop that didn't fit may now.
    var key = p.path & "\n" & $la & "\n" & $lb & "\n" & $a.lfSize & "\n" & $a.loopFramesMax
    for name in LoopFrameLook: key.add "\n" & p.props.getOrDefault(name)
    if key != a.lfKey:
      # Taken from A on: the standby there, looking like the playing player,
      # its sound, OSD and loops off.
      a.loopFramesOff()
      a.lfKey = key
      a.mirrorStandby()
      for (k, v) in [("aid", "no"), ("osd-level", "0"), ("ab-loop-a", "no"),
                     ("ab-loop-b", "no"), ("loop-file", "no"), ("mute", "yes"),
                     ("pause", "yes")]:
        sb.h.setProp(k, v)
      sb.stopped = false
      # A little before A: a seek lands on the first frame from there on, and
      # the one showing at A may have started before it. Opened anew: a seek
      # in the middle of a step lands anywhere.
      a.lfStart = max(la - 0.1, 0)
      a.standbyForward()
      sb.path = p.path
      sb.loaded = false
      sb.loadError = ""
      sb.sphere = p.sphere
      sb.h.commandAsync("loadfile", p.path, "replace", "-1",
        withDecoderOpts("start=" & formatFloat(a.lfStart, ffDecimal, 6), p.path))
      a.lfAsked = sb.restarts
      a.lfAskedAt = now()
      a.lfPending = false
      a.lfFrames.setLen 0
      a.lfState = lfSeeking
    if a.lfState in {lfSeeking, lfStepping}:
      discard sb.pollEvents()
      a.dirtyUntil = max(a.dirtyUntil, now() + 0.05)  # GL passes to take them in
      if sb.loadError.len > 0 or now() - a.lfAskedAt > 3: a.loopFramesFailed()
    # Where the picture is: with the loop sound, once it's heard; without
    # sound, a clock of its own, from where the playing player is.
    var t = NaN
    if a.lsState == lsOn: t = a.soundTarget
    elif a.lsState == lsOff:
      if p.jumps != a.lfJumps:
        a.lfJumps = p.jumps
        a.lfClockSet = false
      if not a.lfClockSet and not p.seeking:
        a.lfClock = if p.timePos >= la and p.timePos < lb: p.timePos - la else: 0.0
        a.lfClockSet = true
        a.lfClockAt = now()
      if a.lfClockSet:
        if p.playing: a.lfClock += (now() - a.lfClockAt) * p.speed
        a.lfClockAt = now()
        t = la + floorMod(a.lfClock, lb - la)
    if a.lfState == lfDone and not math.isNaN(t):
      a.lfOn = true
      want = 0
      for i, f in a.lfFrames:
        if f.t <= t + 0.0005: want = i
  if want != a.lfShow:
    a.lfShow = want
    a.lfDue = true

# --- step frames ------------------------------------------------------------
# Going back a frame is a seek: mpv decodes from the keyframe before it, on
# every press, however many frames that is. While paused, the standby takes
# the frames around the position instead, as for a short loop, so a step
# either way just shows another texture at once. The player follows with a
# seek (they coalesce), to be there on playing or stepping past them. More
# frames are taken, out of the way, before stepping gets to the edge of those
# kept. Anything they can't serve steps the plain way.

const
  StepBack = 120      ## frames taken at a time before the position, at most
  StepAhead = 30      ## and after it
  StepMargin = 30     ## more are taken this close to an edge
  StepMin = 16        ## fewer than this fit in memory: not worth it
  StepSettle = 0.004  ## seconds without an update for a frame to be final
  StepPause = 0.15    ## how long the position must stay put to take frames
  StepIdle = 30.0     ## seconds without a step until they're let go
  StepPlain = 0.25    ## a plain step unpauses the player for about this long

proc stepFramesMax(a: App): int =
  a.loopFramesMax div max(a.lfSize[0] * a.lfSize[1] * 4, 1)

proc stepDur(a: App): float =
  let fps = a.frameRate(a.player.path)
  if fps > 0: 1 / fps else: 1 / 30

proc bookmarkHere(a: App): int =
  ## Index of the current file's bookmark on the frame showing, else -1. An
  ## exact seek lands on the first frame at or after the bookmark's time.
  result = -1
  if not a.player.loaded: return
  for i, b in a.fileBookmarks:
    let d = a.player.timePos - b.time
    if d > -0.01 and d < a.stepDur - 0.001: return i

proc stepIndex(a: App, t: float): int =
  ## The kept frame showing at time t; -1 outside them. After the file's last
  ## frame it's still that one: at the end mpv's time is the sound's.
  result = -1
  if a.sfFrames.len == 0 or t > a.sfFrames[^1].t + a.stepDur / 2 and not a.sfAtEnd: return
  for i, f in a.sfFrames:
    if f.t > t + 0.0005: break
    result = i

proc stepRelease(a: App) =
  ## The player's own picture and time again.
  if a.sfShow >= 0: a.lfDue = true
  a.sfShow = -1
  a.sfOwed = 0
  a.player.holdTime = false

proc stepFramesOff(a: App) =
  ## Frees them (in the next GL pass). The standby stays open, for the next
  ## ones, unless caught in the middle: a seek during a step lands anywhere.
  a.stepRelease()
  if a.sfState != sfParked: a.sfPath = ""
  if a.sfSlotOpen:
    a.sfSlotOpen = false
    a.lfTrash.add a.sfSlot
  a.lfTrash.add a.sfFrames
  a.lfTrash.add a.sfFill
  a.sfFrames.setLen 0
  a.sfFill.setLen 0
  a.sfState = sfParked
  a.sfAbort = false
  a.sfAtStart = false
  a.sfAtEnd = false
  a.sfParkT = -1

proc stepFramesFailed(a: App) =
  ## The plain way, until the next step asks for them again.
  a.stepFramesOff()
  a.sfWanted = 0
  a.sfPath = ""

proc stepShow(a: App, i: int) =
  let p = a.player
  a.sfShow = i
  a.lfDue = true
  p.holdTime = true
  p.timePos = a.sfFrames[i].t
  p.seek(p.timePos)
  p.holdJumps = p.jumps
  a.sfJumps = p.jumps

proc payStepsOwed(a: App) =
  while a.sfOwed != 0:
    let d = sgn(a.sfOwed)
    let i = a.stepIndex(a.player.timePos)
    if i < 0: return  # the frames around it are still to come
    let j = i + d
    if j >= 0 and j < a.sfFrames.len:
      a.stepShow(j)
      a.sfOwed -= d
    else:
      if (if d < 0: a.sfAtStart else: a.sfAtEnd): a.sfOwed = 0
      return

proc stepFromFrames(a: App, forward: bool): bool =
  ## A step among the kept frames; false to step the plain way.
  let p = a.player
  a.sfWanted = now()
  if not a.sfOn or not p.paused: return false
  let d = if forward: 1 else: -1
  if a.sfOwed != 0:
    a.sfOwed += d
    return true
  let i = a.stepIndex(p.timePos)
  if i < 0:
    # mpv can't step from the end, where its time is the sound's: wait for them.
    if p.eofReached: a.sfOwed = d
    return p.eofReached
  if i + d < 0 or i + d >= a.sfFrames.len:
    if not (if forward: a.sfAtEnd else: a.sfAtStart): a.sfOwed = d
    return true
  a.stepShow(i + d)
  true

proc atStepEdge(a: App, forward: bool): bool =
  ## Nothing to step to: on the file's last frame going forward, or its first
  ## going back.
  let p = a.player
  let i = if a.sfOn and p.paused and a.sfOwed == 0: a.stepIndex(p.timePos) else: -1
  if i >= 0: (if forward: i == a.sfFrames.len - 1 and a.sfAtEnd else: i == 0 and a.sfAtStart)
  elif forward: p.eofReached or a.atLastFrame
  else: p.timePos <= 0 and not p.eofReached

proc stepTarget(a: App, forward: bool): float =
  ## Where the step just asked for lands: known for a kept frame, otherwise
  ## about there, until the time comes in.
  let p = a.player
  if a.sfOn and p.holdTime and a.sfOwed == 0: return p.timePos
  let d = if forward: a.stepDur else: -a.stepDur
  clamp(p.timePos + d, 0, a.endFrame)

proc stepPlayer(a: App, forward: bool) =
  let p = a.player
  p.keepAtEnd()  # stepping onto the last frame isn't playing to it
  if a.stepFromFrames(forward): return
  # Likewise for mpv's own step: from the sound's end it finds the last frame
  # again each time.
  if not forward and (p.eofReached or a.atLastFrame): p.seek(a.endFrame - a.stepDur)
  else: p.frameStep(forward)
  a.sfJumps = p.jumps
  a.sfPlainAt = now()

proc stepTo(a: App, t: float) =
  ## The frame showing at time t, wherever that is.
  let p = a.player
  let i = if a.sfOn and p.paused: a.stepIndex(t) else: -1
  if i < 0:
    p.seek(t)
    a.sfJumps = p.jumps
    a.sfPlainAt = now()
  elif i != a.stepIndex(p.timePos): a.stepShow(i)

proc stepFill(a: App, start, stop: float, before: bool) =
  ## Sends the standby to take the frames from `start` up to `stop`.
  let (p, sb) = (a.player, a.standby)
  (a.sfStart, a.sfStop, a.sfBefore) = (max(start, 0), stop, before)
  a.sfAsked = sb.restarts
  a.sfAskedAt = now()
  a.sfPending = false
  a.sfUpdated = false
  a.sfState = sfSeeking
  if a.sfPath == p.path and sb.loaded and sb.path == p.path:
    sb.h.commandAsync("seek", formatFloat(a.sfStart, ffDecimal, 6), "absolute", "exact")
    return
  # As for loop frames: looking like the playing player, the rest off.
  a.sfPath = p.path
  a.mirrorStandby()
  for (k, v) in [("aid", "no"), ("osd-level", "0"), ("ab-loop-a", "no"),
                 ("ab-loop-b", "no"), ("loop-file", "no"), ("mute", "yes"),
                 ("pause", "yes"), ("speed", "100")]:  # a step waits out the frame's time
    sb.h.setProp(k, v)
  sb.stopped = false
  a.standbyForward()
  sb.path = p.path
  sb.loaded = false
  sb.loadError = ""
  sb.sphere = p.sphere
  sb.h.commandAsync("loadfile", p.path, "replace", "-1",
    withDecoderOpts("start=" & formatFloat(a.sfStart, ffDecimal, 6), p.path))

proc stepOn(a: App) =
  ## Has the standby step to the next frame.
  a.sfState = sfStepping
  a.sfUpdated = false
  a.standby.h.commandAsync("frame-step")
  a.sfAskedAt = now()

proc stepTrim(a: App) =
  ## Back within memory, letting go of the frames furthest from the position.
  while a.sfFrames.len > a.stepFramesMax:
    if a.stepIndex(a.player.timePos) >= a.sfFrames.len div 2:
      a.lfTrash.add a.sfFrames[0]
      a.sfFrames.delete(0)
      a.sfAtStart = false
      if a.sfShow >= 0: dec a.sfShow
    else:
      a.lfTrash.add a.sfFrames.pop()
      a.sfAtEnd = false
      a.sfParkT = -1

proc stepFillDone(a: App) =
  ## The standby stops where it is, its frames joining the ones kept.
  let sb = a.standby
  a.sfState = sfParked
  a.sfParkT = sb.timePos
  if a.sfAbort:
    a.sfAbort = false
    a.lfTrash.add a.sfFill
    a.sfFill.setLen 0
    return
  if a.sfBefore:
    if a.sfFill.len == 0: a.sfAtStart = true
    if a.sfShow >= 0: a.sfShow += a.sfFill.len
    a.sfFrames = a.sfFill & a.sfFrames
    a.sfFill.setLen 0
    a.stepTrim()
  a.payStepsOwed()

proc keepStepFrame(a: App, f: LoopFrame) =
  if a.sfStart <= 0: a.sfAtStart = true
  if a.sfBefore:
    a.sfFill.add f
    if a.sfFill.len > a.stepFramesMax:
      a.lfTrash.add a.sfFill[0]
      a.sfFill.delete(0)
  elif a.sfFrames.len == 0 or f.t > a.sfFrames[^1].t + 0.0005:
    a.sfFrames.add f
    a.stepTrim()
    a.payStepsOwed()
  else: a.lfTrash.add f

proc takeStepFrame(a: App, tw, th: int): bool =
  ## One go at the standby's frame, as takeLoopFrames; true if it's waiting
  ## for mpv, nothing else to do for now.
  let sb = a.standby
  discard sb.pollEvents()
  if (sb.render.update() and MpvRenderUpdateFrame) != 0:
    a.sfPending = true
    a.sfUpdated = true
  if a.sfSlotOpen:
    if a.sfPending:
      a.sfPending = false
      sb.render.render(a.sfSlot.target, untimed = true)
      sb.render.reportSwap()
      a.sfSettleAt = now()
    elif now() - a.sfSettleAt > StepSettle:
      a.sfSlotOpen = false
      a.sfLastT = a.sfSlot.t
      let t = a.sfSlot.t
      a.keepStepFrame(a.sfSlot)
      if not a.sfBefore and t >= a.sfStop - 0.0005: a.stepFillDone()
      else: a.stepOn()
    return true
  if a.sfState == sfStepping and sb.eofReached and sb.timePos == a.sfLastT:
    a.sfAtEnd = true
    a.stepFillDone()
    return true
  # Sent past the last frame: mpv shows that one, so there's nothing after.
  if a.sfState == sfSeeking and not a.sfBefore and sb.loaded and sb.restarts > a.sfAsked and
     sb.eofReached and sb.timePos < a.sfStart - 0.001:
    if a.sfFrames.len == 0: a.stepFill(sb.timePos, a.sfStop, false)
    else:
      a.sfAtEnd = true
      a.stepFillDone()
    return true
  # The time and the frame both new, whichever came first: the time alone
  # would have the last frame taken for this one.
  let fresh = a.sfUpdated and (if a.sfState == sfSeeking:
                sb.loaded and sb.restarts > a.sfAsked and sb.timePos >= a.sfStart - 0.001
              else: sb.timePos != a.sfLastT)
  if not fresh:
    if a.sfPending:  # as for loop frames: mpv waits for it to be rendered
      a.sfPending = false
      sb.target.ensureSize(tw, th)
      sb.render.render(sb.target, untimed = true)
      sb.render.reportSwap()
    return true
  sb.justLoaded = false
  let t = sb.timePos
  if a.sfAbort or a.sfBefore and t >= a.sfStop - 0.0005:
    a.stepFillDone()
    return true
  for _ in 1 .. 8:  # errors from before, not to be taken for this one's
    if glGetError() == GL_NO_ERROR: break
  a.sfSlot = LoopFrame(t: t)
  a.sfSlot.target.ensureSize(tw, th)
  if glGetError() == GL_OUT_OF_MEMORY:
    a.lfTrash.add a.sfSlot
    a.stepFramesFailed()
    return true
  a.sfPending = false
  sb.render.render(a.sfSlot.target, untimed = true)
  sb.render.reportSwap()
  a.sfSlotOpen = true
  a.sfSettleAt = now()
  true

proc takeStepFrames(a: App, tw, th: int) =
  ## GL pass: takes frames for a few milliseconds, mpv being quicker at
  ## stepping than the window is at drawing.
  let until = now() + 0.005
  while a.sfState != sfParked and a.takeStepFrame(tw, th) and now() < until: discard

proc stepFrames(a: App) =
  ## Keeps the frames around a paused position taken.
  let (p, sb) = (a.player, a.standby)
  let (la, lb) = a.loopRegion
  if a.sbState != sbOff or a.lfState != lfOff: a.sfPath = ""
  let need = sb != nil and not cpuWanted and lb <= la and a.sbState == sbOff and
    a.lfState == lfOff and a.tnState == tnOff and p.loaded and not p.stopped and not p.backward and
    (p.paused or now() - a.sfPlainAt < StepPlain) and
    p.hasRealVideo and not p.isSpherical and p.path.len > 0 and
    not p.path.contains("://") and a.lfSize[0] > 1 and a.stepFramesMax >= StepMin
  if not need:
    if a.sfOn:
      a.sfOn = false
      let open = a.sfPath.len > 0
      a.stepFramesOff()
      if open:  # its decoder's memory, not to be held on to while playing
        sb.close()
        a.sfPath = ""
    return
  if not a.sfOn:
    a.sfOn = true
    a.sfWanted = now()
    a.sfMovedAt = now()
    a.sfJumps = p.jumps
  var key = p.path & "\n" & $a.lfSize & "\n" & $a.loopFramesMax
  for name in LoopFrameLook: key.add "\n" & p.props.getOrDefault(name)
  if key != a.sfKey:
    a.stepFramesOff()
    a.sfKey = key
    a.sfPath = ""
    a.sfMovedAt = now()
  if p.jumps != a.sfJumps:  # sent elsewhere
    a.sfJumps = p.jumps
    a.sfMovedAt = now()
    a.stepRelease()
  if a.sfState != sfParked:
    discard sb.pollEvents()
    a.dirtyUntil = max(a.dirtyUntil, now() + 0.05)  # GL passes to take them in
    if sb.loadError.len > 0 or now() - a.sfAskedAt > 3:
      a.stepFramesFailed()
    elif a.stepIndex(p.timePos) < 0 and
         (p.timePos < a.sfStart or p.timePos > a.sfStop + a.stepDur):
      a.sfAbort = true
    return
  if a.sfWanted == 0 or now() - a.sfWanted > StepIdle:
    if a.sfFrames.len > 0:
      a.stepFramesOff()
      if sb.loaded:
        sb.close()
        a.sfPath = ""
    return
  let
    t = p.timePos
    d = a.stepDur
    i = a.stepIndex(t)
    most = a.stepFramesMax
    back = min(StepBack, most * 2 div 3)
    ahead = min(StepAhead, most div 4)
    margin = min(StepMargin, most div 3)
  if i < 0:
    if not p.seeking and now() - a.sfMovedAt >= StepPause:
      let owed = a.sfOwed
      a.stepFramesOff()
      a.sfOwed = owed
      a.stepFill(t - back.float * d, t + ahead.float * d, false)
  elif i < margin and not a.sfAtStart:
    let first = a.sfFrames[0].t
    a.stepFill(first - back.float * d, first, true)
  elif a.sfFrames.len - 1 - i < margin and not a.sfAtEnd:
    let last = a.sfFrames[^1].t
    if a.sfParkT == last:  # already there
      (a.sfBefore, a.sfStop, a.sfLastT) = (false, last + ahead.float * d, last)
      a.stepOn()
    else: a.stepFill(last + d / 4, last + ahead.float * d, false)

# --- keyframe bridge --------------------------------------------------------
# Played backward, mpv decodes a keyframe's whole span of frames before it
# shows the last of them, and only once it has shown the span after it: at
# every keyframe the picture stands still while it decodes (0.1-0.2 s for
# 1080p60 with keyframes 4 s apart, 0.35 s for 4K60, the sound playing on),
# then skips frames to catch up. Nothing in mpv starts that decoding sooner
# (its decoder thread, vd-queue-enable, breaks backward playback threadless:
# tmp/rvs). So a player of its own, without sound (the bridge player), takes
# the frames just before the keyframe playback goes back to next, ahead of
# time, as step frames are taken: it finds the keyframe (a keyframe seek
# from the shown frame's time), seeks exactly to a little before it going
# forward (hardware decoding, if on), and steps through to it, a texture each
# frame (and a few past it). When the playing player's picture stands still
# there, they're shown instead, from the one after its last picture (told by
# a few of its pixels), timed by the sound playing on, until its own
# pictures catch up; checked picture by picture on a clip with each frame's
# number on it (tmp/rvs: mkcheck.sh, chk.py), no frame skipped or shown out
# of order. (The standby can't: parked for a turn, its sound makes each
# step wait ~60 ms, and its sound turned off and on again leaves the next
# seek's decoding broken, AV1 failing over from hardware decoding, the
# window waiting on that.)

const
  BridgeMin = 0.25    ## the shortest stand-still bridged, seconds
  BridgeMax = 3.0     ## the longest
  BridgeFirst = 0.7   ## the shortest for the first keyframe after a turn or a seek
  BridgeLate = 1.25   ## no new picture this many frames after the last was due: standing still
  BridgeStale = 3.0   ## seconds standing still at most: anything longer isn't a keyframe's
  BridgeAfter = 3     ## frames taken past the keyframe too (the player's last
                      ## picture before standing still can be one of those)
  SigW = 32           ## pictureSig's grid
  SigH = 18
  BridgeSkip = ["aid", "volume", "speed"]  ## the playing player's settings it doesn't take

let noBridge = existsEnv("MMP_NO_BRIDGE")  ## tests: stand-stills shown as mpv has them (traced)

proc bridgePlayer(a: App): Player =
  ## The bridge player, made the first time it's wanted; nil if it can't be.
  if a.rbPlayerFailed: return nil
  if a.rb == nil:
    try:
      let t0 = now()
      a.rb = newPlayer(a.cfg.volume, true, false, pictureOnly = true)
      a.turnTrace(&"bridge player made in {int((now() - t0) * 1000)} ms")
    except MpvError as e:
      stderr.writeLine "keyframe bridge disabled: ", e.msg
      a.rbPlayerFailed = true
      return nil
  a.rb

proc bridgeDrop(a: App) =
  ## Frees the frames (in the next GL pass), the player's own picture shown.
  if a.rbSlotOpen:
    a.rbSlotOpen = false
    a.lfTrash.add a.rbSlot
  a.lfTrash.add a.rbFrames
  a.rbFrames.setLen 0
  a.rbBytes = 0
  if a.rbShow >= 0: a.lfDue = true
  a.rbShow = -1

proc bridgeOff(a: App) =
  ## No more frames taken or shown. A file opening goes on opening, sought
  ## anew once open.
  a.bridgeDrop()
  if a.rbState == rbOpening: a.rbFrom = -1
  else: a.rbState = rbOff
  a.rbK = -1
  a.rbStaleAt = 0

proc bridgeStep(a: App) =
  a.rbState = rbStepping
  a.rbUpdated = false
  a.rb.h.commandAsync("frame-step")
  a.rbAskedAt = now()

proc bridgeKeep(a: App, f: LoopFrame) =
  ## A frame taken; the earliest go when they don't fit in memory, the ones
  ## right before the keyframe being those wanted first.
  a.rbFrames.add f
  a.rbBytes += f.target.w * f.target.h * 4
  while a.rbFrames.len > 1 and a.rbBytes > a.loopFramesMax:
    a.rbBytes -= a.rbFrames[0].target.w * a.rbFrames[0].target.h * 4
    a.lfTrash.add a.rbFrames[0]
    a.rbFrames.delete(0)

proc bridgeDone(a: App) =
  a.rbState = rbReady
  a.turnTrace(&"bridge ready: {a.rbFrames.len} frames {(if a.rbFrames.len > 0: a.rbFrames[0].t else: NaN):.3f}..{(if a.rbFrames.len > 0: a.rbFrames[^1].t else: NaN):.3f} before {a.rbK:.3f} in {now() - a.rbFillAt:.3f} s")

proc pictureSig(a: App, t: VideoTarget): seq[uint8] =
  ## A few of a picture's pixels (SigW x SigH, nearest), GL pass: enough to
  ## tell frames apart, the same for the bridge player's and the playing
  ## player's renderings of one (but for rounding).
  if t.fbo == 0: return
  if a.rbSigFbo == 0:
    var sig = VideoTarget()
    sig.ensureSize(SigW, SigH)
    (a.rbSigFbo, a.rbSigTex) = (sig.fbo, sig.tex)
  glBindFramebuffer(GL_READ_FRAMEBUFFER, t.fbo)
  glBindFramebuffer(GL_DRAW_FRAMEBUFFER, a.rbSigFbo)
  glBlitFramebuffer(0, 0, GLint(t.w), GLint(t.h), 0, 0, SigW, SigH, GLbitfield(GL_COLOR_BUFFER_BIT), GLenum(GL_NEAREST))
  glBindFramebuffer(GL_READ_FRAMEBUFFER, a.rbSigFbo)
  result.setLen SigW * SigH * 4
  glReadPixels(0, 0, SigW, SigH, GL_RGBA, GL_UNSIGNED_BYTE, result[0].addr)
  glBindFramebuffer(GL_FRAMEBUFFER, 0)

proc bridgeMatch(a: App, sig: seq[uint8]): int =
  ## The bridge frame a picture is, by pictureSig; -1 when none is clearly
  ## it (not among them, or alike: a still picture, where any will do).
  result = -1
  var best, second = int.high
  for i, f in a.rbFrames:
    if f.sig.len != sig.len: continue
    var dist = 0
    for k in 0 ..< sig.len: dist += abs(sig[k].int - f.sig[k].int)
    if dist < best: (second, best, result) = (best, dist, i)
    elif dist < second: second = dist
  # The same frame: apart by rounding at most (hardware and software
  # decoding, ~0.03 a value on AV1); the next one, clearly more, though
  # in a still scene not by much (~0.1 a value: by then which one hardly
  # shows).
  if result >= 0 and not (best <= sig.len and (second == int.high or 2 * second >= 3 * best + 16)):
    result = -1

proc bridgeSeek(a: App, t: float, how: string) =
  ## Sends the bridge player to t ("keyframes" or "exact"); its landing is
  ## the next restart showing another time (until it lands, mpv tells the
  ## spot asked for as its time).
  let b = a.rb
  discard b.pollEvents()  # restarts from before don't count
  a.rbFrom = t
  a.rbAsked = b.restarts
  a.rbAskedAt = now()
  a.rbUpdated = false
  b.h.commandAsync("seek", formatFloat(t, ffDecimal, 6), "absolute+" & how)

proc takeBridgeFrame(a: App, tw, th: int): bool =
  ## One go at the bridge player's frame, as takeStepFrame; true if it's
  ## waiting for mpv, nothing else to do for now.
  let b = a.rb
  discard b.pollEvents()
  if b.render == nil: return false  # not set up for a picture (yet)
  if (b.render.update() and MpvRenderUpdateFrame) != 0:
    a.rbPending = true
    a.rbUpdated = true
  if a.rbSlotOpen:
    if a.rbPending:
      a.rbPending = false
      b.render.render(a.rbSlot.target, untimed = true)
      b.render.reportSwap()
      a.rbSettleAt = now()
    elif now() - a.rbSettleAt > StepSettle:
      a.rbSlotOpen = false
      a.rbLastT = a.rbSlot.t
      a.rbSlot.sig = a.pictureSig(a.rbSlot.target)
      a.bridgeKeep(a.rbSlot)
      a.bridgeStep()
    return true
  let landed = b.loaded and b.restarts > a.rbAsked and not b.seeking and
    abs(b.timePos - a.rbFrom) > 0.0002
  if a.rbState == rbFinding:
    # Any frame it shows meanwhile goes somewhere: mpv waits for each.
    if a.rbPending:
      a.rbPending = false
      b.target.ensureSize(tw, th)
      b.render.render(b.target, untimed = true)
      b.render.reportSwap()
    if landed:
      let k = b.timePos
      a.rbK = k
      if k < a.stepDur / 2 or k > a.player.timePos + 0.01 or
         a.pingPongAb and a.hasLoopA and k <= a.loopA + a.stepDur / 2:
        # The file's first keyframe (nothing before it), not one found
        # before the frame shown, or one before Ping-Pong turns at A: nothing
        # to bridge until playback jumps (or turns).
        a.rbState = rbIdle
        a.turnTrace(&"bridge idle: keyframe {k:.3f}, shown {a.player.timePos:.3f}")
        return true
      # And the keyframe before it: the player decodes all from there to it
      # before showing any, so the longer that span, the longer it stands
      # still (4K HEVC 10-bit: ~0.1 s a second of it, 1 s for 8.5 s).
      a.rbSpan = 0
      a.rbState = rbBefore
      a.bridgeSeek(k - a.stepDur / 2, "keyframes")
    return true
  if a.rbState == rbBefore:
    if a.rbPending:
      a.rbPending = false
      b.target.ensureSize(tw, th)
      b.render.render(b.target, untimed = true)
      b.render.reportSwap()
    if landed:
      let (k, d) = (a.rbK, a.stepDur)
      if b.timePos < k - d / 4: a.rbSpan = k - b.timePos
      # As long a stand-still as learned for a span that long; unknown, as
      # learned whatever the span. The first keyframe after a turn or a
      # seek takes longer (mpv reads back from there too: ~0.3 s for
      # 1080p60 where later ones take 0.2, up to 0.65 s in the window).
      var need = if a.rbSpan > 0: clamp(1.25 * a.rbRate * a.rbSpan + 2 * d, BridgeMin, BridgeMax)
                 else: a.rbNeed
      if a.rbFirst: need = max(need, BridgeFirst)
      a.rbFirst = false
      # Off the frames' grid, a third of a frame before one: where it lands
      # isn't mistaken for where it was sent.
      let n = ceil((need + d) / d)
      a.rbState = rbSeeking
      a.bridgeSeek(max(k - n * d - d / 3, 0), "exact")
      a.turnTrace(&"bridge keyframe {k:.3f} (shown {a.player.timePos:.3f}, span {a.rbSpan:.3f}, need {need:.3f}) after {now() - a.rbFillAt:.3f} s: from {a.rbFrom:.3f}")
    return true
  if a.rbState == rbStepping and b.eofReached and b.timePos == a.rbLastT:
    a.bridgeDone()
    return true
  # The time and the frame both new, whichever came first.
  let fresh = a.rbUpdated and (if a.rbState == rbSeeking: landed and b.timePos >= a.rbFrom - 0.001
                               else: b.timePos != a.rbLastT)
  if not fresh:
    if a.rbPending:
      a.rbPending = false
      b.target.ensureSize(tw, th)
      b.render.render(b.target, untimed = true)
      b.render.reportSwap()
    return true
  let t = b.timePos
  if t > a.rbK + (BridgeAfter.float + 0.5) * a.stepDur:
    a.bridgeDone()
    return true
  for _ in 1 .. 8:  # errors from before, not to be taken for this one's
    if glGetError() == GL_NO_ERROR: break
  a.rbSlot = LoopFrame(t: t)
  a.rbSlot.target.ensureSize(tw, th)
  if glGetError() == GL_OUT_OF_MEMORY:
    a.lfTrash.add a.rbSlot
    a.bridgeDrop()
    a.bridgeDone()
    return true
  a.rbPending = false
  b.render.render(a.rbSlot.target, untimed = true)
  b.render.reportSwap()
  a.rbSlotOpen = true
  a.rbSettleAt = now()
  true

proc takeBridgeFrames(a: App, tw, th: int) =
  ## GL pass: takes frames for a few milliseconds.
  let until = now() + 0.004
  while a.rbState in {rbFinding, rbBefore, rbSeeking, rbStepping} and a.takeBridgeFrame(tw, th) and
        now() < until: discard

proc bridgeClock(a: App): float =
  ## Where playback is heard to be now: from the player's last frame shown
  ## before standing still, the sound playing on from when it was due
  ## (mpv's clock: the frames are timed by it, and reading it waits on
  ## nothing).
  a.rbClock.pos - float(mpv_get_time_ns(a.player.h) - a.rbClock.at) / 1e9 * a.player.speed

proc bridgeDue(a: App): int =
  ## Standing still, the bridge frame to show now: the one whose time the
  ## clock is at or a frame before (one shows from its time back to the
  ## next), the earliest once the clock's past them all (held until the
  ## player's own picture gets there: an older one after it would be a step
  ## back); -1 none (none taken, or none newer than the player's last).
  if a.rbStaleAt == 0 or a.rbState != rbReady or a.rbFrames.len == 0 or noBridge: return -1
  let d = a.stepDur
  let c = a.bridgeClock
  for i, f in a.rbFrames:
    if f.t >= c - 0.0005 and f.t < c + d + 0.002 and f.t < a.rbShowBelow - d / 2: return i
  if c < a.rbFrames[0].t and a.rbFrames[0].t < a.rbShowBelow - d / 2: return 0
  -1

proc bridgeCaughtUp(a: App): bool =
  ## Standing still, whether the player's own pictures have caught up, to be
  ## shown again: its picture (found among the bridge's, or else at most two
  ## frames before the time told) at or past the frame due (or the bridge's
  ## earliest, held). Asked again right after it draws a new one
  ## (drawVideo): a pass later, the next could already be on its way.
  let p = a.player
  if a.rbStaleAt == 0: return
  let d = a.stepDur
  let c = a.bridgeClock
  let drew = a.rbPicAt > a.rbStaleAt  # a new picture since
  let fresh = a.rbPicSigAt >= a.rbPicAt and a.rbPicSig.len > 0 and drew
  let m = if fresh: a.bridgeMatch(a.rbPicSig) else: -1
  let due = a.bridgeDue
  let target = if due >= 0: a.rbFrames[due].t else: c
  let behind = (if m >= 0: a.rbFrames[m].t elif drew: p.timePos + 2 * d else: a.rbClock.pos) - target
  # Drawing again with nothing of the bridge's due (none taken, or not yet
  # past its last: it didn't stand still after all), it's its own; or
  # standing still too long for a keyframe.
  let idle = drew and due < 0
  if behind > d / 2 and not idle and now() - a.rbStaleAt <= BridgeStale: return
  # That much was bridged (or would have been), for the next.
  let stood = a.rbClock.pos - c
  if behind <= d / 2 and abs(a.rbClock.pos - a.rbK) < 2 * d:
    # Up quickly but not all at once: now and then mpv (or the computer)
    # stands still far longer, and frames for that would take a lot of
    # memory every time.
    a.rbNeed = clamp(max(0.8 * a.rbNeed, min(1.3 * stood, 1.6 * a.rbNeed + 0.1)), BridgeMin, BridgeMax)
    # And by the span's length, as quickly (the longer the span, the longer
    # standing still; a short one tells little).
    if a.rbSpan >= 1:
      a.rbRate = clamp(max(0.8 * a.rbRate, min(stood / a.rbSpan, 1.6 * a.rbRate + 0.01)), 0.01, 0.5)
  a.turnTrace(&"bridge caught up at {p.timePos:.3f}: stood {stood:.3f} s (behind {behind:.3f}), need {a.rbNeed:.3f}, rate {a.rbRate:.3f}")
  a.rbStaleAt = 0
  if a.rbShow >= 0:
    a.rbShow = -1
    a.lfDue = true
  true

proc bridgeOpen(a: App, at: float) =
  ## Opens the playing player's file in the bridge player (paused, forward,
  ## without sound), its first keyframe seek at `at` once it's open.
  let (p, b) = (a.player, a.rb)
  b.setDemuxing(dmThreadless)  # stepped in mpv's core, keeping nothing
  (b.path, b.source, b.partStart, b.partEnd, b.fullDuration) = (p.path, p.source, 0.0, 0.0, 0.0)
  b.loaded = false
  b.loadError = ""
  b.sphere = p.sphere
  b.stopped = false
  discard b.pollEvents()
  a.rbAsked = b.restarts
  b.h.commandAsync("loadfile", if p.source.len > 0: p.source else: p.path, "replace", "-1",
    "start=" & formatFloat(at, ffDecimal, 6) & ",hr-seek=no" &
    (if p.openOpts.len > 0: "," & p.openOpts else: ""))
  a.rbState = rbOpening
  a.rbAskedAt = now()
  a.rbFrom = if p.backward and p.playing: at else: -1.0  # -1: opened ahead of time

proc bridgeFrames(a: App) =
  ## Keeps the frames before the next keyframe taken while a video plays
  ## backward, and shows them while the player's picture stands still there.
  let p = a.player
  # A video that may play backward (Ping-Pong, Enable reverse playback):
  # the bridge player has it open (paused), as setting up its picture (its
  # render context) holds the window up ~0.1 s; playing backward, it takes
  # the frames.
  # Not for a video of keyframes alone (Player.intraVideo): mpv shows each
  # as it goes, no span to stand still over.
  let fits = not cpuWanted and p.loaded and p.hasRealVideo and not p.isSpherical and
    p.path.len > 0 and not p.path.contains("://") and
    (p.source.len == 0 or p.source.startsWith("edl://")) and p.partEnd <= 0 and
    not p.intraVideo
  let need = fits and p.backward and p.playing and not p.seeking and a.lfSize[0] > 1
  if not need:
    if a.rbState notin {rbOff, rbOpening} or a.rbShow >= 0: a.bridgeOff()
    a.rbPlayer = nil  # anew when it's needed again
    if fits and a.backwardReady and a.bridgePlayer != nil:
      a.rbUsedAt = now()
      let b = a.rb
      if a.rbState == rbOpening:
        discard b.pollEvents()
        if b.justLoaded:
          b.justLoaded = false
          a.mirrorOnto(b, BridgeSkip)
        if b.loaded and b.restarts > a.rbAsked and not b.seeking or b.loadError.len > 0 or
           now() - a.rbAskedAt > 3:
          a.rbState = rbOff
      elif (b.path != p.path or b.source != p.source or not b.loaded) and p.path != a.rbOpenFailed:
        if b.loadError.len > 0 and b.path == p.path: a.rbOpenFailed = p.path
        else: a.bridgeOpen(max(p.timePos, 0))
    elif a.rb != nil and a.rb.render != nil and now() - a.rbUsedAt > ContextIdle:
      # Its file and render context (video memory) let go once unused a while.
      let b = a.rb
      discard b.pollEvents()
      if b.path.len > 0: b.close()
      else: b.freeRender()
    return
  let b = a.bridgePlayer
  if b == nil: return
  a.rbUsedAt = now()
  var key = p.path & "\n" & $a.lfSize & "\n" & $a.loopFramesMax
  for name in LoopFrameLook: key.add "\n" & p.props.getOrDefault(name)
  if p.path != a.rbLearnt:
    # Learned anew for each file: 4K HEVC stands still ten times as long as
    # 1080p H.264. Generous until then: too short shows, too long only takes
    # memory a while.
    (a.rbLearnt, a.rbNeed, a.rbRate) = (p.path, 0.4, 0.1)
  if key != a.rbKey or p.jumps != a.rbJumps or p != a.rbPlayer:
    a.bridgeOff()
    a.rbFirst = p.jumps != a.rbJumps or p != a.rbPlayer
    a.rbKey = key
    a.rbJumps = p.jumps
    a.rbPlayer = p
    a.rbSince = now()
  let d = a.stepDur
  let (pos, at, _) = p.timeSince
  # mpv tells a frame's time as it hands it on, up to two frames before
  # it's shown (one waits in its output's queue, one for the window to draw
  # it: read back from a clip with each frame's number on it,
  # tmp/rvs/numclip2.mkv), and standing still, those don't always come. So
  # it's the picture itself that tells which frame the window last drew,
  # found among the bridge's by a few of its pixels (pictureSig, read near
  # the keyframe). Its picture stands still once none new has been drawn for
  # BridgeLate frames after it was due (none waiting); the sound plays on
  # from then (bridgeClock). Not found, it's taken as one frame before the
  # time told, and only frames past that time are shown (the ones before it
  # may still come): an older picture after a newer one would be worse than
  # a frame skipped.
  let moving = at > a.rbSince and a.rbPicAt > a.rbSince
  let picFresh = a.rbPicSigAt >= a.rbPicAt and a.rbPicSig.len > 0
  if a.rbStaleAt == 0:
    # Not before it's late: mpv doesn't always stand still at a keyframe (a
    # short span decoded in time), and the bridge's picture after one of the
    # player's newer ones would be a step back (tmp/rvs: Fulb01.mp4).
    if moving and not a.framePending and
       float(mpv_get_time_ns(p.h) - a.rbPicDue) / 1e9 > BridgeLate * d / p.speed:
      let m = if picFresh: a.bridgeMatch(a.rbPicSig) else: -1
      let last = if m >= 0: a.rbFrames[m].t else: pos + d
      a.rbStaleAt = now()
      a.rbClock = (last, a.rbPicDue)
      a.rbShowBelow = if m >= 0: last else: pos
      let how = if m >= 0: "seen" else: "guessed"
      a.turnTrace(&"bridge stale at {last:.3f} ({how}, told {pos:.3f}; keyframe {a.rbK:.3f}, {a.rbState}, {a.rbFrames.len} frames)")
  else: discard a.bridgeCaughtUp()
  let show = a.bridgeDue
  if show != a.rbShow:
    a.rbShow = show
    a.lfDue = true
  # Past the keyframe and caught up: the next one's frames.
  if a.rbState in {rbReady, rbFinding, rbBefore, rbSeeking, rbStepping} and a.rbK >= 0 and
     pos < a.rbK - d / 2 and a.rbStaleAt == 0:
    if a.rbState != rbReady: a.turnTrace(&"bridge too slow for {a.rbK:.3f}")
    a.bridgeDrop()
    a.rbState = rbOff
  if a.rbState == rbOff and a.rbStaleAt == 0 and pos > d and p.path != a.rbOpenFailed:
    a.rbFillAt = now()
    a.rbK = -1
    if b.path != p.path or b.source != p.source or not b.loaded:
      a.bridgeOpen(pos + 0.0005)
    else:
      a.rbState = rbFinding
      a.bridgeSeek(pos + 0.0005, "keyframes")
  if a.rbState == rbOpening and a.rbFrom < 0:
    # Opened ahead of time, elsewhere: a keyframe seek from here once it's open.
    discard b.pollEvents()
    if b.justLoaded:
      b.justLoaded = false
      a.mirrorOnto(b, BridgeSkip)
    if b.loaded and b.restarts > a.rbAsked and not b.seeking:
      a.rbFillAt = now()
      a.rbState = rbFinding
      a.bridgeSeek(pos + 0.0005, "keyframes")
  elif a.rbState == rbOpening:
    discard b.pollEvents()
    if b.justLoaded:
      b.justLoaded = false
      a.mirrorOnto(b, BridgeSkip)
    # Opened at the spot (a keyframe seek, hr-seek off): as found by a seek.
    if b.loaded and b.restarts > a.rbAsked and not b.seeking:
      a.rbFrom = pos + 0.0005
      a.rbAsked = b.restarts - 1
      a.rbState = rbFinding
  elif a.rbState in {rbFinding, rbBefore, rbSeeking, rbStepping}:
    discard b.pollEvents()
    if b.justLoaded:
      b.justLoaded = false
      a.mirrorOnto(b, BridgeSkip)
  if a.rbState in {rbOpening, rbFinding, rbBefore, rbSeeking, rbStepping}:
    if b.loadError.len > 0 or now() - a.rbAskedAt > 3:
      a.turnTrace("bridge: player stuck")
      a.bridgeDrop()
      a.rbState = rbIdle
  if a.rbState in {rbFinding, rbBefore, rbSeeking, rbStepping}:
    a.mirrorOnto(b, BridgeSkip)  # subtitles chosen meanwhile
  if a.rbState != rbOff and a.rbState != rbIdle:
    a.dirtyUntil = max(a.dirtyUntil, now() + 0.05)  # GL passes to take and show them

# --- synchronize: Properties window ---------------------------------------

proc syncInstances(a: App): seq[SyncInstance] =
  ## Every player found, this one included, by pid.
  if a.peers == nil: return
  result.add SyncInstance(pid: a.peers.pid, title: a.player.path.extractFilename,
    master: a.syncMaster, offset: a.followOffset, loop: a.followLoop,
    fps: a.frameRate(a.player.path), me: true)
  for p in a.peers.peers:
    result.add SyncInstance(pid: p.pid, title: p.title, master: p.master, offset: p.offset,
      loop: p.loop, fps: p.fps)
  result.sort(proc (x, y: SyncInstance): int = cmp(x.pid, y.pid))

proc setMasterOf(a: App, pid, master: int) =
  ## pid follows master from now on (0: none). Membership is the master's:
  ## the new master takes pid in (it leaves its old group by itself), or the
  ## current one lets it go.
  let me = a.peers.pid
  proc ask(on: int, op: string) =
    if on == me: a.handleSyncRequest(op, pid)
    else: a.peers.send(on, "request", op, $pid)
  if master != 0: ask(master, "add")
  else:
    let peer = a.peers.find(pid)
    let cur = if pid == me: a.syncMaster elif peer != nil: peer.master else: 0
    if cur != 0 and cur != pid: ask(cur, "remove")

proc setFollowOf(a: App, pid: int, offset: float, loop: bool) =
  ## pid's offset and looping as a slave; it keeps them itself. The list
  ## shows them right away, before pid announces them.
  if pid == a.peers.pid:
    a.setFollow(offset, loop)
    return
  a.peers.send(pid, "follow", $offset, $loop)
  let peer = a.peers.find(pid)
  if peer != nil: (peer.offset, peer.loop) = (offset, loop)

# --- dialogs ----------------------------------------------------------------

proc startDir(a: App): string =
  let custom = a.cfg.openDir.expandPath  # Options > Player > Paths
  if custom.len > 0 and dirExists(custom): custom
  elif a.player.path.len > 0 and fileExists(a.player.path.vgmFile.cueFile):
    a.player.path.vgmFile.cueFile.parentDir
  elif a.cfg.lastDir.len > 0 and dirExists(a.cfg.lastDir): a.cfg.lastDir
  else: getHomeDir()

proc ask(a: App, kind: DialogKind, purpose, title: string, start = "",
         exts: seq[string] = @[], filterName = "",
         extraFilters: seq[(string, seq[string])] = @[]) =
  if a.dialog != nil: return
  a.menus.close()
  a.dialog = startDialog(kind, purpose, title,
    if start.len > 0: start else: a.startDir, exts, filterName, extraFilters)

proc openFileDialog(a: App) =
  a.ask(dkOpenFiles, "open", "Open File", exts = @MediaExtensions & "cue",
    filterName = "Media files", extraFilters = @[("Tracker modules", @TrackerExtensions),
                                                 ("MIDI files", @MidiExtensions),
                                                 ("Game audio", @VgmExtensions),
                                                 ("Cue sheets", @["cue"])])

proc screenshot(a: App) =
  if not a.player.loaded: return
  let base = a.player.path.splitFile.name
  let stamp = fmtTime(a.player.timePos).replace(":", ".")
  let dir = a.cfg.screenshotFolder
  if a.cfg.screenshotNoAsk:
    var p = dir / &"{base}_{stamp}.png"
    var n = 2
    while fileExists(p) or shotPending(p):  # or one taken just before, still being written
      p = dir / &"{base}_{stamp}_{n}.png"
      inc n
    try: createDir(dir)
    except OSError: discard
    a.player.saveShot(p)  # reportShots says how it went
    return
  a.ask(dkSaveFile, "screenshot", "Save Screenshot",
    dir / &"{base}_{stamp}.png", @["png", "jpg", "webp"], "Images")

proc saveMedia(a: App) =
  ## File > Save: asks where to save the media playing, whole.
  let p = a.player
  if not p.loaded: return
  if a.saveJob.running:
    let pc = a.saveJob.progress
    a.osd("Already saving " & a.saveJob.dest.extractFilename &
      (if pc >= 0: &" ({pc:.0f}%)" else: ""))
    return
  a.saveSrc = p.path
  if p.path.isWebLink:
    var title = a.linkTitles.getOrDefault(p.path, a.saved.lookup(p.path).title)
    if title.len == 0: title = p.h.getStr("media-title")
    if title.len == 0 or title == p.path: title = p.path.youtubeId
    a.ask(dkSaveFile, "savemedia", "Save", a.startDir / safeName(title) & ".mkv",
      @["mkv", "mp4"], "Videos")
  else:
    let ext = p.path.splitFile.ext
    a.ask(dkSaveFile, "savemedia", "Save", a.startDir / p.path.extractFilename,
      (if ext.len > 1: @[ext[1 .. ^1]] else: @[]), "Media files")

proc startSave(a: App, dest: string) =
  let src = a.saveSrc
  var d = dest
  var note = ""
  if src.isWebLink:
    let whole = a.savedFile(src)
    # As fetched by now: a save doesn't wait for them, only an .mkv holds them.
    var styled = a.ytStyled.getOrDefault(src).filterIt(fileExists(it.path))
    if d.splitFile.ext.toLowerAscii == ".mp4" and styled.len > 0:
      styled.setLen 0
      note = "plain subtitles: an .mp4 can't hold styled ones"
    if whole.len > 0:  # the media cache holds all of it
      indexAudioFile(whole)  # the copy seeks as quickly with the video off
      if d.splitFile.ext.len == 0: d.add whole.splitFile.ext
      a.saveJob = copying(whole, d, styled)
    elif findYtdlp(a.cfg.ytdlp).len == 0:
      a.osd("Saving links needs yt-dlp")
      return
    else:
      a.saveJob = downloading(findYtdlp(a.cfg.ytdlp), src, d, a.ytCookies.getOrDefault(src),
        a.saveFormat(src), styled)
    a.saveJob.warning = note
  else:
    if d.splitFile.ext.len == 0: d.add src.splitFile.ext
    a.saveJob = copying(src, d)
  if a.saveJob.done: a.osd("Cannot save: " & a.saveJob.error)
  else: a.osd("Saving...")

proc pollSave(a: App) =
  let j = a.saveJob
  if not j.running or not j.poll(): return
  a.dirtyUntil = max(a.dirtyUntil, now() + 0.05)  # the status bar's progress
  if j.done:
    a.saveJob = nil
    if j.error.len == 0:
      a.osd("Saved: " & j.dest.extractFilename &
        (if j.warning.len > 0: " (" & j.warning & ")" else: ""))
    else: a.osd("Save failed: " & j.error)

proc cancelSave(a: App) =
  if not a.saveJob.running: return
  a.saveJob.cancel()
  a.saveJob = nil
  a.osd("Saving cancelled")

proc rgTaggable(path: string): bool =
  ## path is a file of its own that ReplayGain values can be measured for:
  ## not a link, a cue sheet or one of its tracks (a stretch of its album's file).
  not path.contains("://") and not path.isCueFile and not path.isCueEntry

proc rgFiles(a: App): seq[string] =
  ## The selected playlist items that are files, whose tags can be written.
  for i in a.plSelection:
    if a.playlist[i].rgTaggable: result.add a.playlist[i]

proc saveReplayGain(a: App, mode: RgMode, files: seq[string]) =
  ## Measures files and writes their ReplayGain values into their tags;
  ## rmAlbum also gives them all the album gain of them together.
  if a.rgJob.running: return
  if files.len == 0: return
  # MIDI files measured as they play: with the SoundFont they play with.
  let fonts = files.mapIt(if it.isMidiPath: soundFontFor(it, a.cfg.soundFont) else: "")
  a.rgJob = rgscan.start(files, files.mapIt(a.mediaInfo.getOrDefault(it).duration), mode, fonts)
  a.rgShown = -1
  a.rgOpenTagged = ""
  a.osd(&"Analyzing ReplayGain of {files.len} file" & (if files.len == 1: "" else: "s"))

proc rgReport(a: App, did: string, written, total: int, failed: seq[string]) =
  ## The OSD's word on a finished ReplayGain job: how many, and the first
  ## file that failed.
  let n = if total == 1: "1 file" else: &"{total} files"
  if failed.len == 0: a.osd(&"ReplayGain {did} {n}", 3)
  else:
    let more = if failed.len > 1: &" (and {failed.len - 1} more)" else: ""
    a.osd(&"ReplayGain {did} {written} of {n}. {failed[0]}{more}", 6)

proc rgProgressText(a: App): string =
  ## The status bar's word on a running ReplayGain job: which file of how
  ## many, and with several, the percent of them all.
  let (_, pc, step, steps) = a.rgJob.progress
  (if a.rgJob.writing: "Applying ReplayGain" else: "Analyzing ReplayGain") &
    (if steps > 1: &" ({step}/{steps}), {int(pc)}% of all" else: &" {int(pc)}%")

proc reopenRetagged(a: App, path: string) =
  ## path's ReplayGain tags were written: still the file playing, it opens
  ## again where it is, as mpv reads them (and the button and menus show
  ## them) only on opening it.
  let p = a.player
  if path.len > 0 and p.loaded and p.path == path and not a.reopening:
    a.reopenHere(p.demux)

proc gainWritten(a: App, path: string): bool =
  ## path's ReplayGain values changed (written or removed): the playlist's
  ## probe and the Library read them again. True when they went to its
  ## .m2c (m2c): the file playing then needs no reopening, the values
  ## applied as they are (syncSettings, playingSide read again).
  a.mediaInfo.del path
  if path == a.player.path: a.sideFor = ""  # its .m2c read again, if it has one
  if a.library != nil: a.library.reprobe(path, sideTime(path))
  fileExists(path.sidePath) or path.usesSide(true)

proc pollReplayGain(a: App) =
  let j = a.rgJob
  if not j.running: return
  let changed = j.poll()
  # A file tagged: the playlist's probe reads its new values. The open file
  # opens again once the job ends, not twice for an album's track and album
  # gains.
  for path in j.tagged:
    if not a.gainWritten(path) and path == a.player.path: a.rgOpenTagged = path
  j.tagged.setLen 0
  let pc = int(j.progress.percent)
  if changed or pc != a.rgShown:
    a.rgShown = pc
    a.dirtyUntil = max(a.dirtyUntil, now() + 0.05)  # the status bar's progress
  if not j.done: return
  a.rgJob = nil
  if j.cancelled:
    a.osd(&"ReplayGain analysis cancelled: applied to {j.written} of {j.paths.len} files")
  else: a.rgReport("applied to", j.written, j.paths.len, j.failed)
  a.reopenRetagged(a.rgOpenTagged)
  a.rgOpenTagged = ""

proc cancelReplayGain(a: App) =
  if not a.rgJob.running: return
  a.rgJob.cancel()

proc removeReplayGain(a: App, files: seq[string]) =
  ## Takes the ReplayGain values out of files' tags.
  var failed: seq[string]
  var open = ""
  for f in files:
    let err = rgscan.removeGain(f)
    if err.len > 0: failed.add f.extractFilename & ": " & err
    elif not a.gainWritten(f):
      # Opened again only for values mpv had (a file without is untouched).
      if f == a.player.path and
         a.player.tracks.anyIt(it.kind == "audio" and it.selected and it.rg.known): open = f
  a.rgReport("removed from", files.len - failed.len, files.len, failed)
  a.reopenRetagged(open)

const PlaylistFilters = @[("M3U playlist", @["m3u", "m3u8"]), ("PLS playlist", @["pls"])]

proc loadPlaylistDialog(a: App) =
  a.plDialogTab = a.shownId
  a.ask(dkOpenFile, "plload", "Load Playlist", exts = @PlaylistExtensions,
    filterName = "Playlists", extraFilters = PlaylistFilters)

proc savePlaylistDialog(a: App, autosave = false) =
  ## `autosave`: asked for by ticking Autosave, which comes on with the file.
  ## What's saved is the playlist shown now, whichever is when it's answered.
  a.plDialogTab = a.shownId
  a.plAutosaveAsk = autosave
  let start = if a.plFile.len > 0: a.plFile else: a.startDir / "Playlist.m3u"
  a.ask(dkSaveFile, "plsave", "Save Playlist", start, extraFilters = PlaylistFilters)

const ChapterFilters = @[("Matroska simple chapters", @["txt"])]

proc exportBookmarksDialog(a: App) =
  if a.fileBookmarks.len == 0: return
  let name = a.player.path.extractFilename.splitFile.name
  a.ask(dkSaveFile, "bmexport", "Export Bookmarks",
    a.startDir / name & ".chapters.txt", extraFilters = ChapterFilters)

proc importBookmarksDialog(a: App) =
  if not a.player.loaded: return
  a.ask(dkOpenFile, "bmimport", "Import Bookmarks", exts = @["txt"],
    filterName = "Matroska simple chapters")

proc exportBookmarks(a: App, path: string) =
  var p = path
  if p.splitFile.ext.len == 0: p.add ".txt"
  try:
    writeFile(p, a.fileBookmarks.toSimpleChapters)
    a.osd("Bookmarks exported: " & p.extractFilename)
  except IOError, OSError:
    a.osd("Cannot write " & p.extractFilename)

proc importBookmarks(a: App, path: string) =
  ## Adds the file's chapters to the current file's bookmarks; ones at a
  ## bookmark's time already only fill in its name when it has none.
  if not a.player.loaded or a.player.path.len == 0: return
  var marks: seq[Bookmark]
  try: marks = readFile(path).parseSimpleChapters
  except IOError, OSError, ValueError:
    a.osd("No bookmarks found in " & path.extractFilename)
    return
  var added = 0
  a.editBookmarks(a.player.path, proc (cur: var seq[Bookmark]) =
    for m in marks:
      var j = -1
      for i, b in cur:
        if abs(b.time - m.time) < 0.001: j = i; break  # the file's times are in ms
      if j >= 0:
        if cur[j].name.len == 0: cur[j].name = m.name
        continue
      var i = 0
      while i < cur.len and cur[i].time < m.time: inc i
      cur.insert(m, i)
      inc added)
  a.osd(if added == 1: "1 bookmark imported" else: $added & " bookmarks imported")

proc loadPlaylist(a: App, path: string, play = true) =
  ## The file's entries as a playlist of their own, named after it and bound
  ## to it (an empty playlist shown takes them), and plays the first. A
  ## playlist bound to the file already is shown instead.
  if a.editLocked: return
  let full = path.absolutePath
  for i in 0 ..< a.tabs.len:
    if (if i == a.tabView: a.plFile else: a.tabs[i].file) == full:
      a.showTab(i)
      a.osd("Already open: " & a.tabs[i].name)
      return
  var entries: seq[string]
  try: entries = readPlaylist(path)
  except IOError, OSError:
    a.osd("Cannot read playlist: " & path.extractFilename)
    return
  let files = expandPaths(entries)
  if files.len == 0:
    a.osd("Nothing playable found")
    return
  let name = path.splitFile.name
  if a.playlist.len == 0 and a.plFile.len == 0:
    a.renameTab(a.tabView, name)
  else:
    discard a.newPlaylist(name)
  a.playlist = files
  a.bindPlaylist(path)
  a.plScroll = 0
  a.selectOnly(0)
  if play: a.playIndex(0)

proc playlistEntries(a: App): seq[PlaylistEntry] =
  for f in a.playlist:
    # durations only as already probed: probing every file here would stall
    let d = if f in a.mediaInfo and a.mediaInfo[f].duration > 0: a.mediaInfo[f].duration
            else: -1.0
    let title = if f.contains("://"): a.linkTitles.getOrDefault(f, f)
                elif f.isCueEntry or f.isSubsongEntry: f.fileTitle
                else: f.splitFile.name
    result.add PlaylistEntry(path: (if f.contains("://"): f else: f.absolutePath),
                             title: title, duration: d)

proc savePlaylist(a: App, path: string) =
  ## M3U, or PLS for a .pls name; .m3u is added when there is no extension.
  ## The playlist is the file's from then on: Autosave keeps it up to date.
  var p = path
  if p.splitFile.ext.len == 0: p.add ".m3u"
  try:
    writePlaylist(p, a.playlistEntries)
    a.bindPlaylist(p)
    if a.plAutosaveAsk and a.plFile notin a.cfg.playlistAutosave:
      a.cfg.playlistAutosave.add a.plFile
    a.osd((if a.playlistAutosaves: "Playlist saved, autosaving: " else: "Playlist saved: ") &
      p.extractFilename)
  except IOError, OSError:
    a.osd("Cannot save playlist: " & p.extractFilename)
  a.plAutosaveAsk = false

proc playlistOnline(a: App): bool =
  ## The playlist has a YouTube playlist still to list (or being listed): its
  ## entries are the site's until saved to a file.
  a.ytList.running and a.ytListTab == a.shownId or
    a.playlist.anyIt(it.contains("youtu") and it.youtubeList.len > 0 and it notin a.ytListed)

proc setPlaylistAutosave(a: App, on: bool) =
  ## The Autosave checkbox: a playlist in no file asks for one first.
  if a.plFile.len == 0:
    if on: a.savePlaylistDialog(autosave = true)
  elif on:
    if a.plFile notin a.cfg.playlistAutosave: a.cfg.playlistAutosave.add a.plFile
    a.autosavePlaylist(force = true)
  else: a.cfg.playlistAutosave.keepItIf(it != a.plFile)

proc autosavePlaylist(a: App, force = false) =
  ## With Autosave on, writes the playlist to its file when it changed;
  ## checked a few times a second (`force`: now).
  let t = now()
  if not force and t - a.plAutosaveAt < 0.25: return
  a.plAutosaveAt = t
  if a.plFile.len == 0:
    a.plOnline = a.playlistOnline
    return
  a.plFileWritable = a.plFile.fileWritable  # it may change meanwhile
  if not a.playlistAutosaves or a.playlist == a.plFileList or not a.plFileWritable: return
  try:
    writePlaylist(a.plFile, a.playlistEntries)
    a.plFileList = a.playlist
    a.plAutosaveFailed = false
  except IOError, OSError:
    if not a.plAutosaveFailed: a.osd("Cannot autosave playlist: " & a.plFile.extractFilename)
    a.plAutosaveFailed = true

proc askExternal(a: App)  # Run menu, below

proc listablePaths(a: App, paths: seq[string]): seq[string] =
  ## Files to add to a Run window's file list: each file as an absolute
  ## path, a folder's media files in name order (numbers by value).
  for p in paths:
    if p.dirExists:
      result.add mediaFilesIn(p, isMediaFile).mapIt(it.absolutePath)
    elif p.fileExists: result.add p.absolutePath

proc pickOpen(a: App): bool =
  ## The Run window is up. It doesn't hold the main window: the times it
  ## offers follow the seek bar as the player is used.
  a.pickWin != nil and a.pickWin.visible

proc seOpenFile(a: App, path: string)
proc seSaveTo(a: App, path: string): bool

proc handleDialogResult(a: App, purpose: string, paths: seq[string]) =
  if paths.len == 0: return
  case purpose
  of "open": a.openPaths(paths)
  of "opendir": a.openPaths(paths[0 .. 0])
  of "pladd": a.addToPlaylist(paths)
  of "avsadd":
    a.cfg.avsLastDir = paths[0].parentDir  # saved by addAvs
    a.addAvs(paths)
  of "avsadddir":
    a.cfg.avsLastDir = paths[0]  # saved by addAvs
    a.addAvs(paths[0 .. 0])
  of "plload": a.loadPlaylist(paths[0])
  of "plsave":
    let ti = if a.plDialogTab == 0: a.tabView else: a.tabAt(a.plDialogTab)
    if ti >= 0:
      a.inTab(ti): a.savePlaylist(paths[0])
    else: a.osd("The playlist to save was closed")
  of "savemedia": a.startSave(paths[0])
  of "bmexport": a.exportBookmarks(paths[0])
  of "bmimport": a.importBookmarks(paths[0])
  of "pickfiles":  # Run window, a file list's Add... button
    let d = a.pickDlg
    if a.pickOpen:
      d.addFiles(d.addRow, a.listablePaths(paths))
      a.pickWin.activate()
  of "pickpath":  # Run window, a path row's folder button
    let d = a.pickDlg
    if a.pickOpen and d.browseRow >= 0 and d.browseRow < d.texts.len:
      d.texts[d.browseRow] = paths[0]
      a.pickWin.activate()
  of "extfile":
    if a.extQueue.len > 0:
      a.extPicks[a.extQueue[0]] = paths[0].absolutePath
      a.extQueue.delete(0)
      a.askExternal()
  of "optmkvpe":  # Options' mkvpropedit Browse... button
    if a.overlay == ovOptions: a.cfg.mkvpropedit = paths[0]
  of "optytdlp":  # Options' yt-dlp Browse... button
    if a.overlay == ovOptions: a.cfg.ytdlp = paths[0]
  of "libaddfolder", "libaddfiles":  # Options > Libraries' Add Folder... and Add Files...
    if a.overlay == ovOptions: a.optionsDlg.libAddPaths(a.cfg, paths)
  of "libchange":  # its Change...
    if a.overlay == ovOptions: a.optionsDlg.libChangeItem(a.cfg, paths[0])
  of "optsoundfont":  # Options' SoundFont Browse... button
    if a.overlay == ovOptions: a.cfg.soundFont = paths[0]
  of "optshotdir", "optopendir", "optwebdir":  # Options' Browse... buttons
    if a.overlay == ovOptions:
      if purpose == "optshotdir": a.cfg.screenshotDir = paths[0]
      elif purpose == "optwebdir": a.cfg.webDir = paths[0]
      else: a.cfg.openDir = paths[0]
  of "subtitle":
    if a.player.loaded: a.player.h.command("sub-add", paths[0], "select")
  of "subopen":  # the subtitle editor's Open...
    a.seOpenFile(paths[0])
  of "subsave":  # its Save As...
    var p = paths[0]
    if p.splitFile.ext.len == 0: p.add "." & $a.seDoc.format
    discard a.seSaveTo(p)
  of "audio":
    if a.player.loaded: a.player.h.command("audio-add", paths[0], "select")
  of "screenshot":
    var p = paths[0]
    if p.splitFile.ext.len == 0: p.add ".png"
    a.player.saveShot(p)  # reportShots says how it went

proc reportShots(a: App) =
  ## Says how the screenshots mpv has finished went (Player.saveShot).
  for s in shotsSaved:
    a.osd(if s.ok: "Screenshot saved: " & s.file.extractFilename else: "Screenshot failed")
  shotsSaved.setLen 0

proc pollDialog(a: App) =
  if a.dialog == nil: return
  var done: bool
  let res = a.dialog.poll(done)
  if done:
    let purpose = a.dialog.purpose
    a.dialog = nil
    a.handleDialogResult(purpose, res)

# --- properties -------------------------------------------------------------

proc gatherProperties(a: App) =
  ## MediaInfo-style report, plus how this player is decoding the file.
  let h = a.player.h
  a.props = gatherMediaInfo(h, a.player.path.cueFile)  # a game audio song's entry as it is
  a.propScroll = 0
  var p = InfoSection(title: "Playback")
  template add(k, v: string) =
    if v.len > 0: p.rows.add (k, v)
  if a.player.hasVideo:
    add "Video decoder", h.getStr("video-codec")
    add "Hardware decoding", h.getStr("hwdec-current")
    add "Decoded pixel format", h.getStr("video-params/pixelformat")
    add "Display size", &"{a.player.videoW} x {a.player.videoH}"
    add "Video output", h.getStr("current-vo")
  add "Audio decoder", h.getStr("audio-codec")
  add "Audio output", h.getStr("current-ao")
  add "Audio device", h.getStr("audio-device")
  if p.rows.len > 0: a.props.add p

# --- settings -----------------------------------------------------------------

proc langList(s: string): string =
  ## "eng, jpn" or "eng jpn" -> "eng,jpn" (mpv's list syntax).
  s.multiReplace((";", ","), (" ", ",")).split(',').filterIt(it.len > 0).join(",")

proc coverNameList(s: string): seq[string] =
  ## Options' folder pictures, one pattern per line (folderpics).
  s.splitLines.mapIt(it.strip).filterIt(it.len > 0)

proc subPathList(s: string): string =
  ## "Subs; ~/subs" -> "Subs:/home/me/subs" (mpv's path-list syntax).
  s.split(';').mapIt(it.strip.expandTilde).filterIt(it.len > 0).join(":")

proc applyOsd(a: App) =
  ## Level 3 adds the time / duration status line to the OSD. With the OSD
  ## apart (see osdLayer), mpv's own stays off.
  let level = if not a.cfg.showOsd: "0" elif a.cfg.osdTimestamp: "3" else: "1"
  a.player.h.setProp("osd-level", if a.osdApart: "0" else: level)
  if a.osdLayer != nil:
    a.osdLayer.h.setProp("osd-level", if a.osdApart: level else: "0")
  # Empty osd-msg3 is mpv's built-in elapsed-time line.
  let f = if a.cfg.showMillis: "/full" else: ""
  let frame = if a.cfg.showFrames: "${?estimated-frame-number:${estimated-frame-number}   }" else: ""
  let time = if a.cfg.showRemaining: "-${time-remaining" & f & "}" else: "${time-pos" & f & "}"
  a.player.h.setProp("osd-msg3", if not a.cfg.showRemaining and not a.cfg.showFrames: "" else:
    "${osd-sym-cc} " & frame & time & " / ${duration" & f & "} (${percent-pos}%)")

proc syncSettings(a: App) =
  ## Pushes the player-facing options to mpv (and the title) when they change.
  let c = a.cfg
  vgm.setLoops(GameLoops(count: c.gameLoopCount, fade: c.gameFadeSeconds, delay: c.gameFadeDelay,
                         ignore: c.gameIgnoreLoops))
  let key = &"{c.showOsd}|{c.osdTimestamp}|{c.showMillis}|{c.showRemaining}|{c.showFrames}|{c.subLangs}|{c.audioLangs}|{c.subDelay}|{a.subs.delay}|" &
    &"{c.subPaths}|{c.titleFullPath}|{c.titleUseMediaTitle}|{c.subFont}|{c.subBold}|{c.subItalic}|" &
    &"{c.subSize}|{c.subSpacing}|{c.subLineSpacing}|{c.subColor}|{c.subOpacity}|{c.subOutlineSize}|{c.subOutlineColor}|" &
    &"{c.subOutlineOpacity}|{c.subShadowOffset}|{c.subShadowColor}|{c.subShadowOpacity}|{c.subStyleAss}"
  # The cover's apart: showing or hiding it picks the video track, which
  # other settings changing mustn't do again.
  if not a.coverSynced or c.coverNames != a.coverNames:
    a.coverNames = c.coverNames
    setCoverPatterns(coverNameList(c.coverNames))
  if not a.coverSynced or c.showFileCover != a.fileCoverShown:
    a.fileCoverShown = c.showFileCover
    if a.standby != nil: a.standby.fileCover = c.showFileCover
    a.player.setFileCover(c.showFileCover)
  if not a.coverSynced or c.showCover != a.coverShown:
    a.coverShown = c.showCover
    a.player.showCover(c.showCover)
  a.coverSynced = true
  # ReplayGain on every player that sounds: the loop sound and the standby
  # taking over must keep the level (they play the file the player does).
  # A .m2c's values are applied by us (rgFor), as mpv reads only a file's
  # own: pushed again as the file changes. Files open with them too
  # (rgOpts), for their first samples.
  let rgs = RgSettings(known: true, mode: c.replayGain.ord, preamp: c.replayGainPreamp,
                       fallback: c.replayGainFallback, noClip: c.replayGainNoClip)
  let gain = sideGain(a.playingSide)
  let rgKey = &"{c.replayGain}|{c.replayGainPreamp}|{c.replayGainFallback}|{c.replayGainNoClip}|" &
    &"{a.player.path}|{gain}"
  if rgKey != a.rgKey:
    a.rgKey = rgKey
    for p in [a.player, a.standby, a.lsound]:
      if p == nil: continue
      p.applyRg(rgs, gain)
  if key == a.settingsKey: return
  a.settingsKey = key
  a.applyOsd()
  let h = a.player.h
  h.setProp("slang", langList(c.subLangs))
  h.setProp("alang", langList(c.audioLangs))
  h.setProp("sub-delay", (c.subDelay + a.subs.delay) / 1000)
  h.setProp("osd-fractions", if c.showMillis: "yes" else: "no")
  h.setProp("sub-file-paths", subPathList(c.subPaths))
  # Options > Subtitles style: text subtitles (SRT...), and ASS ones too when asked.
  let font = c.subFont.strip
  h.setProp("sub-font", if font.len > 0: font else: "sans-serif")
  h.setProp("sub-bold", c.subBold)
  h.setProp("sub-italic", c.subItalic)
  h.setProp("sub-font-size", clamp(c.subSize, 1, 300))
  h.setProp("sub-spacing", clamp(c.subSpacing, -10, 10))
  h.setProp("sub-line-spacing", clamp(c.subLineSpacing, -100, 200))
  h.setProp("sub-color", mpvColor(c.subColor, c.subOpacity, "#FFFFFF"))
  h.setProp("sub-outline-size", max(c.subOutlineSize, 0))
  h.setProp("sub-outline-color", mpvColor(c.subOutlineColor, c.subOutlineOpacity, "#000000"))
  h.setProp("sub-shadow-offset", max(c.subShadowOffset, 0))
  h.setProp("sub-back-color", mpvColor(c.subShadowColor, c.subShadowOpacity, "#000000"))
  h.setProp("sub-ass-override", if c.subStyleAss: "force" else: "scale")
  a.updateTitle()

proc recordEnd(a: App)
proc switchQuality(a: App, url: string)
proc pruneSaved(a: App)

proc hookYtdlp(a: App)

proc rendererChanged(a: App, before: RenderMode)

proc closeTypes(a: App, ok: bool)  # below

proc closeOptions(a: App, ok: bool) =
  if a.typesWin != nil and a.typesWin.visible: a.closeTypes(false)
  if a.optMenus != nil: a.optMenus.close()
  if ok:
    a.cfg.save(ownKeys = a.cfg.keys != a.cfgBefore.keys or
      a.cfg.addedKeys != a.cfgBefore.addedKeys)
    a.rendererChanged(a.cfgBefore.renderMode)
    # Another folder for links: its own index, the current one left as is.
    let dir = a.cfg.webDir.expandPath
    if (if dir.len > 0: dir else: defaultSaveDir()) != saveDir():
      a.recordEnd()
      a.handoffOff()
      a.saveLinkInfos()
      setSaveDir(dir)
      a.saved = loadSaveIndex()
      a.linkInfos = loadLinkInfos()
      a.linkInfosRead.clear()
    a.pruneSaved()
    a.hookYtdlp()  # another yt-dlp chosen: mpv opens links with it
  else:
    let swatches = a.cfg.colorSwatches  # saved colors stay, like the recent files
    let (recents, titles) = (a.cfg.recentFiles, a.cfg.recentTitles)
    let eq = (a.cfg.equalizerOn, a.cfg.equalizerGains)  # its own window's, not Options'
    a.cfg = a.cfgBefore  # undo the live edits
    a.cfg.colorSwatches = swatches
    (a.cfg.recentFiles, a.cfg.recentTitles) = (recents, titles)
    (a.cfg.equalizerOn, a.cfg.equalizerGains) = eq
  a.optUi.focusId = ""
  a.overlay = ovNone
  a.syncSettings()
  if a.optWin.visible:
    a.optWin.visible = false
    a.window.activate()

proc newDialogWindow(a: App, title: string, size: IVec2, modal = true,
                     resizable = false, parent: Window = nil): (Window, Silky, Ui) =
  ## A hidden dialog window over the main one (or parent), with its own
  ## Silky and Ui.
  let w = newWindow(title, size, style = if resizable: DecoratedResizable else: Decorated,
    visible = false,
    vsync = false)
  # Windy made the new window's own context current; it is drawn with the
  # main one instead (same visual), sharing the atlas texture and shaders.
  makeContextCurrent(a.window)
  w.icon = appIcon()
  w.setDialogFor(if parent != nil: parent else: a.window, modal)
  w.setDialogOnTop(a.onTopApplied)
  a.dialogWins.add w
  w.keepContentsOnResize(colPanel)
  let sk = newSilky(w, a.atlasImg, a.atlas)
  sk.uiScale = a.sk.uiScale
  sk.atlasScale = a.sk.atlasScale
  let ui = newUi(sk, w)
  let touch = proc () = a.dirtyUntil = now() + 1.2
  let input = proc () =
    touch()
    a.inputPending = true
  w.onMouseMove = touch
  w.onFocusChange = touch
  w.onResize = input  # drawn at once, so the new size isn't shown empty
  w.onScroll = input
  w.onButtonPress = proc (b: Button) = input()
  w.onButtonRelease = proc (b: Button) = input()
  w.onRune = proc (r: Rune) =
    input()
    ui.typedPending.add $r
  (w, sk, ui)

proc ensureOptionsWindow(a: App) =
  if a.optWin != nil: return
  (a.optWin, a.optSk, a.optUi) = a.newDialogWindow("Options", OptionsSize)
  # Libraries' folders and files: what the index knows of them (never asked
  # of the file system here, which a silent share would hold up).
  a.optionsDlg.pathInfo = proc (path: string): PathInfo =
    let r = a.library.roots.getOrDefault(path.normPath)
    (r.state, r.isFile)
  a.optionsDlg.globalInfo = proc (act: KeyAction, k: KeyCombo): tuple[known: bool,
      state: GlobalKeyState, trigger: string] =
    # Only as held: a key changed in Options is "from OK on".
    if a.heldKeys.anyIt(it.global and it.action == $act and parseCombo(it.key) == k):
      a.globalKeys.state(globalId(act, k))
    else: (false, gkWaiting, "")

proc showDialog(a: App, w: Window, size: IVec2, minSize = ivec2(0, 0)) =
  ## Centres a dialog's frame on the main window's frame (both have the
  ## same decorations), kept on the main window's monitor. size is in UI units,
  ## as is minSize, which makes it resizable down to that.
  let size = a.px(size)
  var pos = a.window.framePos + (a.window.size - size) div 2
  let m = monitorAt(a.window.pos + a.window.size div 2)
  pos.x = clamp(pos.x, m.pos.x, max(m.pos.x, m.pos.x + m.size.x - size.x))
  pos.y = clamp(pos.y, m.pos.y, max(m.pos.y, m.pos.y + m.size.y - size.y))
  w.placeDialog(pos, size, a.px(minSize))
  w.visible = true
  w.activate()

proc uiScale(a: App): float32 = float32(clamp(a.cfg.uiScale, 50, 300) / 100)

proc applyUiScale(a: App) =
  ## Rebuilds the atlas when Options > Player > UI scaling changed; windows
  ## sized in UI units follow (the main window keeps its size).
  let s = a.uiScale
  if s == a.sk.uiScale: return
  discard a.rememberAvsWinSize()  # at the old scale
  let (img, atlas) = buildAtlas(s)
  (a.atlasImg, a.atlas) = (img, atlas)
  for sk in [a.sk, a.optSk, a.renSk, a.jmpSk, a.cmdSk, a.pickSk, a.syncSk, a.ytSk, a.embSk, a.cfmSk, a.upSk, a.eqSk,
             a.tagSk, a.avsSk, a.typesSk]:
    if sk == nil: continue
    (sk.image, sk.atlas, sk.builder) = (img, atlas, AtlasBuilder(nil))
    sk.uiScale = s
    sk.atlasScale = s
    sk.uploadAtlas()
  for (w, size) in [(a.optWin, OptionsSize), (a.renWin, RenameSize), (a.jmpWin, JumpSize), (a.cmdWin, CommandsSize),
                    (a.syncWin, SyncSize), (a.ytWin, YtdlpSize), (a.embWin, EmbedSize),
                    (a.cfmWin, a.cfmSize),
                    (a.tagWin, TagSize),
                    (a.upWin, UpdateSize), (a.eqWin, EqualizerSize)]:
    if w != nil and w.visible: a.showDialog(w, size)
  if a.avsWin != nil and a.avsWin.visible:
    a.showDialog(a.avsWin, a.avsWinSize, AvsMinSize)
  if a.pickWin != nil and a.pickWin.visible:
    let (sw, sh) = a.pickDlg.size
    a.showDialog(a.pickWin, ivec2(sw, sh))
  a.dirtyUntil = now() + 0.5

proc previewBookmark(a: App) =
  ## With Preview checked, playback jumps to the bookmark being edited.
  if not a.cfg.bookmarkPreview or not a.player.loaded or a.renPath != a.player.path: return
  a.seekTo(a.renTime)
  a.renSeeked = true

proc showRename(a: App, i: int) =
  ## Opens the Edit Bookmark dialog for the current file's bookmark i.
  let marks = a.fileBookmarks
  if i < 0 or i >= marks.len: return
  a.menus.close()
  a.renPath = a.player.path
  a.renTime = marks[i].time
  a.renOrigTime = a.renTime
  a.renTimeText = fmtTime(a.renTime, true, a.player.duration)
  a.renText = marks[i].name
  a.renPlaceholder = marks[i].label(i)
  a.renOrigPos = a.player.timePos
  a.renSeeked = false
  a.previewBookmark()
  if a.renWin == nil:
    (a.renWin, a.renSk, a.renUi) = a.newDialogWindow("Edit Bookmark", RenameSize)
  # Type right away, the caret after the current name.
  a.renUi.focusId = "ren-name"
  a.renUi.focusFresh = true
  a.showDialog(a.renWin, RenameSize)
  a.overlay = ovRename

proc closeRename(a: App, keep = false) =
  ## Closes the Edit Bookmark dialog; unless kept, as on Cancel, the
  ## bookmark goes back to where it was.
  if not keep and a.renTime != a.renOrigTime:
    discard a.moveBookmark(a.renPath, a.renTime, a.renOrigTime)
    a.renTime = a.renOrigTime
  # Playback too, when Preview moved it.
  if not keep and a.renSeeked and a.renPath == a.player.path: a.seekTo(a.renOrigPos)
  a.renUi.focusId = ""
  a.overlay = ovNone
  if a.renWin.visible:
    a.renWin.visible = false
    a.window.activate()

proc showJumpTo(a: App) =
  ## Opens the Jump To dialog, its Time field the current position, all of
  ## it selected so typing replaces it.
  if not a.player.loaded: return
  a.menus.close()
  a.jmpText = fmtTime(a.player.timePos, true, a.player.duration)
  a.jmpBad = false
  if a.jmpWin == nil:
    (a.jmpWin, a.jmpSk, a.jmpUi) = a.newDialogWindow("Jump To", JumpSize)
  a.jmpUi.focusId = "jmp-time"
  a.jmpUi.focusFresh = true
  a.showDialog(a.jmpWin, JumpSize)
  a.overlay = ovJumpTo

proc closeJumpTo(a: App) =
  a.jmpUi.focusId = ""
  a.overlay = ovNone
  if a.jmpWin.visible:
    a.jmpWin.visible = false
    a.window.activate()

proc jumpTo(a: App, text: string): bool =
  ## Jumps to the time typed, as parseTime reads it (past the end: the end).
  ## False when it isn't one.
  var t: float
  try: t = parseTime(text)
  except ValueError: return false
  let p = a.player
  if p.duration > 0: t = min(t, p.duration)
  a.seekTo(t)
  a.osd("Jump To: " & fmtTime(t, false, p.duration))
  true

# --- Embed As MKV Chapters ---------------------------------------------------
# The current file's bookmarks written into it as chapters by mkvpropedit
# (MKVToolNix), in place; the chapters it has already are kept.

const MatroskaExts = [".mkv", ".mka", ".mk3d", ".webm"]

proc closeDialogs(a: App)  # below
proc closePalette(a: App)  # below
proc paletteAvsCancel(a: App)  # below
proc pickAvs(a: App, id: string)  # below
proc showPalette(a: App)  # below
proc closeUpdate(a: App)  # Check for Updates, below
proc shortPath(path: string): string  # yt-dlp, below

proc canEmbed(a: App): bool =
  ## A Matroska file on disk, with bookmarks, and nothing being written yet.
  let p = a.player
  p.loaded and not p.path.isWebLink and p.path.splitFile.ext.toLowerAscii in MatroskaExts and
    a.fileBookmarks.len > 0 and a.embProc == nil

proc showEmbedWindow(a: App, mode: EmbedMode, msg = "") =
  a.menus.close()
  if a.overlay notin {ovNone, ovEmbed}: a.closeDialogs()
  if a.embWin == nil:
    (a.embWin, a.embSk, a.embUi) = a.newDialogWindow("Embed As MKV Chapters", EmbedSize)
  a.embMode = mode
  a.embMsg = msg
  if a.overlay != ovEmbed:
    a.embUi.focusId = ""
    a.showDialog(a.embWin, EmbedSize)
    a.overlay = ovEmbed

proc showEmbed(a: App) =
  ## Asks whether to embed the current file's bookmarks, and whether to keep
  ## them; first, without mkvpropedit, whether to install MKVToolNix.
  a.menus.close()
  if not a.canEmbed: return
  a.embPath = a.player.path
  if a.mkvJob.running: a.showEmbedWindow(emBusy, a.embMsg)
  elif findMkvpropedit(a.cfg.mkvpropedit).len > 0: a.showEmbedWindow(emAsk)
  elif canInstallMkvtoolnix(): a.showEmbedWindow(emInstall)
  else: a.osd("Embedding chapters needs mkvpropedit (MKVToolNix)")

proc closeEmbed(a: App) =
  a.embUi.focusId = ""
  if a.overlay == ovEmbed: a.overlay = ovNone
  if a.embWin.visible:
    a.embWin.visible = false
    a.window.activate()

type ConfirmLine = tuple[s: string, x, y: float32, dot: bool]

proc confirmLayout(ui: Ui, text, question: string, width: float32):
    tuple[lines: seq[ConfirmLine], height: float32] =
  ## The Yes/Cancel window's lines in UI units, wrapped to width: text's
  ## paragraphs split by blank lines, a line starting with "- " a bullet
  ## point (its wrapped lines hang under its text), the question last; and
  ## the window height that shows them all above the buttons.
  const LineH = 22'f32
  const Bullet = 18'f32   # a bullet point's text indent, past its dot
  var lines: seq[ConfirmLine]
  var y = 14'f32
  let paras = (text & "\n\n" & question).split("\n\n")
  for i, para in paras:
    if i > 0: y += 12
    let items = para.split('\n')
    for k, item in items:
      let point = item.startsWith("- ")
      if point and k > 0: y += 4  # bullet points a little apart
      let x = if point: 16 + Bullet else: 16'f32
      for j, line in ui.wrapText(if point: item[2 .. ^1] else: item, width - 16 - x, 100):
        lines.add (line, x, y, point and j == 0)
        y += LineH
  (lines, y + 16 + 28 + 16)  # a gap, the buttons and the bottom margin

proc showConfirm(a: App, title, text, question: string, yes: proc ()) =
  ## Asks question (text explaining it above) with Yes and Cancel; Yes runs
  ## yes. text may hold paragraphs and "- " bullet points (confirmLayout);
  ## the window is as tall as they need.
  a.menus.close()
  if a.overlay notin {ovNone, ovConfirm}: a.closeDialogs()
  if a.cfmWin == nil:
    (a.cfmWin, a.cfmSk, a.cfmUi) = a.newDialogWindow(title, ivec2(ConfirmWidth, 200))
  else: a.cfmWin.title = title
  (a.cfmText, a.cfmQuestion, a.cfmYes) = (text, question, yes)
  let h = confirmLayout(a.cfmUi, text, question, ConfirmWidth.float32).height
  let size = ivec2(ConfirmWidth, ceil(h).int32)
  if a.overlay != ovConfirm or size != a.cfmSize:
    a.cfmSize = size
    a.cfmUi.focusId = ""
    a.showDialog(a.cfmWin, size)
    a.overlay = ovConfirm

proc closeConfirm(a: App) =
  a.cfmUi.focusId = ""
  if a.overlay == ovConfirm: a.overlay = ovNone
  if a.cfmWin.visible:
    a.cfmWin.visible = false
    a.window.activate()

proc confirmAnswer(a: App, yes: bool) =
  let act = a.cfmYes
  a.cfmYes = nil
  a.closeConfirm()
  if yes and act != nil: act()

proc askReverseAlways(a: App) =
  ## The Play button menu's Always: keeping Enable reverse playback on from
  ## one session to the next costs all the time, so it asks first.
  a.showConfirm("Always Enable Reverse Playback",
    "Reverse playback uses extra computer power the whole time it's on, " &
      "even when nothing is playing backward:\n\n" &
      "- More RAM and video memory: each video is loaded up to three " &
      "times, so it can switch direction instantly and play backward smoothly.\n" &
      "- More work for the CPU and GPU.",
    "Turn on reverse playback every time the player starts?",
    proc () =
      a.cfg.reversePlaybackAlways = true
      a.cfg.reversePlayback = true
      a.cfg.save())

proc embedChapters(a: App): seq[Bookmark] =
  ## The file's chapters and bookmarks together, by time, all named. A
  ## bookmark at a chapter's time takes its place, keeping its title when the
  ## bookmark has no name of its own.
  let marks = a.fileBookmarks
  for c in a.player.chapters:
    if not marks.anyIt(abs(it.time - c.time) < 0.05):
      result.add Bookmark(time: c.time, name: c.title)
  for i, b in marks:
    var name = b.name
    if name.len == 0:
      for c in a.player.chapters:
        if abs(c.time - b.time) < 0.05 and c.title.len > 0: name = c.title
    result.add Bookmark(time: b.time, name: (if name.len > 0: name else: b.label(i)))
  result.sort(proc (x, y: Bookmark): int = cmp(x.time, y.time))
  for i, b in result.mpairs:
    if b.name.len == 0: b.name = &"Chapter {i + 1}"

proc startEmbed(a: App, clear: bool) =
  ## Runs mkvpropedit on the file asked about, if it's still the one playing.
  if a.embProc != nil or not a.player.loaded or a.player.path != a.embPath: return
  a.embTmp = getTempDir() / &"majestic-chapters-{getCurrentProcessId()}.txt"
  try:
    # The BOM: without one, mkvpropedit reads it in the system's code page.
    writeFile(a.embTmp, "\xEF\xBB\xBF" & a.embedChapters.toSimpleChapters)
  except IOError, OSError:
    a.osd("Cannot write the chapters file")
    return
  const opts = when defined(windows): {poUsePath, poStdErrToStdOut, poDaemon}
               else: {poUsePath, poStdErrToStdOut}
  try:
    a.embProc = startProcess(findMkvpropedit(a.cfg.mkvpropedit), args = @[a.embPath, "--chapters", a.embTmp],
      options = opts)
  except OSError as e:
    a.osd("Cannot run mkvpropedit: " & e.msg)
    return
  a.embClear = clear
  a.osd("Embedding chapters...")

proc mkvStatus(a: App): string =
  ## Installing MKVToolNix, for the status bar; "" when not.
  let j = a.mkvJob
  if not j.running: return
  result = "Installing MKVToolNix"
  if j.stage == mkDownload and j.progress >= 0: result.add &" {int(j.progress)}%"

proc embAnswer(a: App, ok: bool, clear = false) =
  ## The Embed As MKV Chapters window's buttons: embed (keeping the bookmarks
  ## or clearing them) or install MKVToolNix; else cancel, close or hide.
  let mode = a.embMode
  a.closeEmbed()
  if not ok: return
  case mode
  of emAsk: a.startEmbed(clear)
  of emInstall:
    a.mkvJob = installMkvtoolnix()
    a.showEmbedWindow(emBusy, "Installing MKVToolNix's mkvpropedit to " &
      shortPath(mkvManagedPath()) & "...")
  of emBusy, emFailed: discard

proc pollMkvtoolnix(a: App) =
  ## Once MKVToolNix is installed, asks about embedding as it would have.
  let j = a.mkvJob
  if j == nil or not j.poll(): return
  a.dirtyUntil = max(a.dirtyUntil, now() + 0.1)
  if j.running: return
  a.mkvJob = nil
  if j.code != 0:
    a.showEmbedWindow(emFailed, "MKVToolNix couldn't be installed: " & j.errorText)
    return
  a.osd("MKVToolNix installed")
  if a.canEmbed and a.player.path == a.embPath: a.showEmbedWindow(emAsk)
  elif a.overlay == ovEmbed: a.closeEmbed()

proc pollEmbed(a: App) =
  ## Once mkvpropedit is done: clears the bookmarks when asked to, and opens
  ## the file anew where it was, for mpv to read its new chapters.
  a.pollMkvtoolnix()
  let pr = a.embProc
  if pr == nil or pr.peekExitCode == -1: return
  let code = pr.peekExitCode
  let output = try: pr.outputStream.readAll except IOError, OSError: ""
  pr.close()
  a.embProc = nil
  try: removeFile(a.embTmp)
  except OSError: discard
  let path = a.embPath
  # 1: done, with warnings.
  if code notin {0, 1}:
    var err = ""
    for line in output.splitLines:
      if line.startsWith("Error:"): err = line[6 .. ^1].strip
    a.osd("Embedding chapters failed" & (if err.len > 0: ": " & err else: ""))
    return
  # The contents changed, so did their key: the bookmarks go under the new one.
  a.keyKnown(path, mediaKey(path))
  if a.embClear: a.editBookmarks(path, proc (marks: var seq[Bookmark]) = marks.setLen 0)
  if a.player.loaded and a.player.path == path and a.playingEntry == path:
    a.inPlaying: a.playIndex(a.plIndex, a.player.timePos)
  a.osd("Chapters embedded" & (if a.embClear: ", bookmarks cleared" else: ""))

proc showSyncProps(a: App) =
  ## Opens Synchronize > Properties on this player.
  a.menus.close()
  if a.syncWin == nil:
    (a.syncWin, a.syncSk, a.syncUi) = a.newDialogWindow("Synchronize Properties", SyncSize)
    a.syncDlg = newSyncDialog(a.cfg.syncOffsetSeconds)
  a.syncDlg.selected = a.peers.pid
  a.syncUi.focusId = ""
  a.showDialog(a.syncWin, SyncSize)
  a.overlay = ovSync

proc closeSyncProps(a: App) =
  a.syncUi.focusId = ""
  a.overlay = ovNone
  if a.syncWin.visible:
    a.syncWin.visible = false
    a.window.activate()

# --- Playlist > Properties ----------------------------------------------------
# The selected files' tags, edited in a window of their own (tagdlg) and
# written with TagLib (tagedit) on OK or Apply.

proc tagPaths(a: App): seq[string] =
  ## The selection's files on disk, in playlist order.
  for i in a.plSelection:
    let p = a.playlist[i]
    if not p.contains("://") and fileExists(p) and p notin result: result.add p

proc showTagProps(a: App) =
  a.menus.close()
  let paths = a.tagPaths
  if paths.len == 0: return
  if a.overlay notin {ovNone, ovTags}: a.closeDialogs()
  if a.tagWin == nil:
    (a.tagWin, a.tagSk, a.tagUi) = a.newDialogWindow("Properties", TagSize)
  let pattern = if a.cfg.tagPatterns.len > 0: a.cfg.tagPatterns[0] else: ""
  a.tagDlg = newTagDialog(paths, pattern, a.cfg.tagPatterns, a.cfg.tagNumberTotal, a.cfg.tagNumberPad)
  a.tagDlg.colWidths = a.cfg.tagColumnWidths
  a.tagUi.focusId = ""
  a.showDialog(a.tagWin, TagSize)
  a.overlay = ovTags

proc closeTagProps(a: App) =
  if a.tagDlg != nil:
    (a.cfg.tagNumberTotal, a.cfg.tagNumberPad) = (a.tagDlg.numberTotal, a.tagDlg.numberPad)
    a.cfg.save()
  a.tagUi.focusId = ""
  a.overlay = ovNone
  if a.tagWin.visible:
    a.tagWin.visible = false
    a.window.activate()

proc rekeyMedia(a: App, path, oldKey: string) =
  ## path's contents changed (its tags): its bookmarks and saved equalizer,
  ## kept under the key of its old contents, go under the new one's.
  let key = mediaKey(path)
  if key == oldKey or key == path: return
  a.bookmarks = loadBookmarks()  # as another player may have left them
  if oldKey in a.bookmarks and key notin a.bookmarks:
    var e = a.bookmarks[oldKey]
    e.path = path
    a.bookmarks.del oldKey
    a.bookmarks[key] = e
    a.bookmarks.save()
  if oldKey in a.equalizers and key notin a.equalizers:
    let e = a.equalizers[oldKey]
    a.equalizers.del oldKey
    a.equalizers[key] = e
    a.equalizers.save()
  if a.bmPath == path: a.bmKey = key

proc applyTags(a: App): bool =
  ## Writes the Properties window's edits; false when a file couldn't be.
  ## The file playing opens again where it is, for mpv to read it as it
  ## is now (its new tags, and its data where TagLib moved it).
  let d = a.tagDlg
  let p = a.player
  var saved = 0
  var notes: seq[string]
  var failed = false
  var reopen = false
  for i in 0 ..< d.files.len:
    if not d.files[i].changed: continue
    let path = d.files[i].path
    let side = d.files[i].side  # into its .m2c (m2c): the file itself stays as it is
    let oldKey = mediaKey(path)
    let (ok, msg) = d.saveFile(i)
    if not ok:
      failed = true
      notes.add path.extractFilename & ": " & msg
      continue
    inc saved
    if msg.len > 0: notes.add path.extractFilename & ": " & msg
    if not side: a.rekeyMedia(path, oldKey)
    # The Library reads them again.
    if a.library != nil: a.library.reprobe(path, sideTime(path))
    # The playlist's columns show the new fields right away.
    if path in a.mediaInfo:
      var fields: seq[(string, string)]
      for k, vs in d.files[i].tags:
        if vs.len > 0: fields.add (k, vs[0])
      a.mediaInfo[path].retag(fields)
    if p.loaded and p.path == path:
      if side:
        # Nothing for mpv to read again: the title and media controls
        # take the .m2c as it is now.
        a.sideFor = ""
        a.updateTitle()
      else: reopen = true
  if a.prober != nil: a.prober.finish()
  if reopen and not a.reopening: a.reopenHere(p.demux)
  d.statusError = notes.len > 0
  d.status =
    if notes.len > 0: notes.join("; ")
    elif saved == 1: "Saved 1 file"
    else: &"Saved {saved} files"
  if saved > 0: a.osd(if saved == 1: "Tags saved" else: &"Tags saved to {saved} files")
  a.dirtyUntil = max(a.dirtyUntil, now() + 0.2)
  not failed

proc rememberPattern(a: App, pattern: string) =
  ## Autofill's pattern first among those used, eight kept.
  if pattern.strip.len == 0: return
  a.cfg.tagPatterns.keepItIf(it != pattern)
  a.cfg.tagPatterns.insert(pattern, 0)
  if a.cfg.tagPatterns.len > 8: a.cfg.tagPatterns.setLen 8
  a.tagDlg.patterns = a.cfg.tagPatterns
  a.cfg.save()

proc toggleEqualizer(a: App) =
  ## Shows the Equalizer window, or hides it. Not a dialog the player waits
  ## on: both stay in use. It opens over the player the first time, where it
  ## was left after that.
  if a.eqWin != nil and a.eqWin.visible:
    a.eqPos = a.eqWin.framePos
    a.eqUi.focusId = ""
    a.eqWin.visible = false
    a.window.activate()
  elif a.eqWin == nil:
    (a.eqWin, a.eqSk, a.eqUi) = a.newDialogWindow("Equalizer", EqualizerSize, modal = false)
    a.showDialog(a.eqWin, EqualizerSize)
  else:
    a.eqWin.placeDialog(a.eqPos, a.px(EqualizerSize))
    a.eqWin.visible = true
    a.eqWin.activate()

proc latestCommandLine(a: App): CommandLine =
  ## The command line created last (edits keep their place), else a new one.
  if a.commands.len > 0: a.commands[^1] else: CommandLine()

proc showCommands(a: App) =
  ## Opens the Commands window on the command line created last.
  a.menus.close()
  a.commands = loadCommandLines()
  a.cmdDlg.saved = a.commands
  a.cmdDlg.load(a.latestCommandLine)
  if a.cmdWin == nil:
    (a.cmdWin, a.cmdSk, a.cmdUi) = a.newDialogWindow("Commands", CommandsSize)
  a.cmdUi.focusId = "cl-title"
  a.cmdUi.focusFresh = true
  a.cmdUi.navVisible = false
  a.showDialog(a.cmdWin, CommandsSize)
  a.overlay = ovCommands

proc closeCommands(a: App) =
  a.cmdUi.focusId = ""
  a.overlay = ovNone
  if a.cmdWin.visible:
    a.cmdWin.visible = false
    a.window.activate()

proc editCommandLines(a: App, edit: proc (cmds: var seq[CommandLine])) =
  ## Like editBookmarks: applied to the file's latest contents.
  a.commands = loadCommandLines()
  edit(a.commands)
  a.commands.save()

proc frameEdgeAt(a: App, p: Vec2): set[WindowEdge] =
  ## The window edge under p (UI units) that resizes the window in compact
  ## mode, which has no frame to grab: its outermost pixels act as the border.
  ## Empty elsewhere, and when the window can't be resized. Always empty on
  ## Windows, where the window procedure reports those edges to the system.
  when defined(windows): return
  if not a.cfg.compactMode or a.fullscreen or a.window.maximized: return
  const Grip = 5'f32  # pixels
  let g = Grip / a.sk.uiScale
  let s = a.ui.size
  let (l, r, t, b) = (p.x < g, p.x >= s.x - g, p.y < g, p.y >= s.y - g)
  if t and l: {weTopLeft} elif t and r: {weTopRight}
  elif b and l: {weBottomLeft} elif b and r: {weBottomRight}
  elif t: {weTop} elif b: {weBottom} elif l: {weLeft} elif r: {weRight}
  else: {}

proc closeTip(a: App, act: KeyAction): string =
  ## Tooltip of a panel's close button, with the key that toggles the panel.
  let key = a.cfg.keyText(act)
  if key.len > 0: &"Close ({key})" else: "Close"

proc setPlaylistShown(a: App, shown: bool) =
  ## Shows or hides the playlist, growing or shrinking the window by its
  ## width (not when the library keeps the column).
  if a.cfg.showPlaylist == shown: return
  a.cfg.showPlaylist = shown
  if a.cfg.showLibrary: return
  let w = int32(a.playlistWidth)
  a.resizeKeepingVideo(ivec2(if shown: w else: -w, 0))

# --- playlist search (Ctrl+F) ------------------------------------------------

proc plFindMatches(a: App): seq[int] =
  ## Entries whose name, filename, artist or album hold every word searched
  ## for, ignoring case.
  let words = strutils.splitWhitespace(unicode.toLower(a.plFind))
  if words.len == 0: return
  for i, p in a.playlist:
    let m = a.mediaInfo.getOrDefault(p)
    let hay = unicode.toLower(a.rowName(p) & "\n" & p.extractFilename & "\n" & m.artist & "\n" & m.album)
    if words.allIt(it in hay): result.add i

proc plFindGo(a: App, step: int) =
  ## Selects the next (step 1) or previous (-1) match from the selection,
  ## wrapping around; step 0 selects the first one from where searching began.
  a.plFindHits = a.plFindMatches
  let hits = a.plFindHits
  if hits.len == 0: return
  var j =
    if step == 0: hits.lowerBound(a.plFindFrom)
    elif step > 0: hits.lowerBound(a.plSelected + 1)
    else: hits.lowerBound(a.plSelected) - 1
  if j >= hits.len: j = 0
  if j < 0: j = hits.high
  a.selectOnly(hits[j])
  a.plReveal = true
  a.dirtyUntil = max(a.dirtyUntil, now() + 0.1)

proc openPlaylistFind(a: App) =
  ## Shows the playlist with its search bar, the field taking the keyboard
  ## with its text selected.
  a.setPlaylistShown(true)
  if a.playlistLocked: return
  a.plFindOpen = true
  a.plFindFrom = max(0, a.plSelected)
  a.plFocused = true
  a.ui.focusId = "pl-find"
  a.ui.focusFresh = true
  a.dirtyUntil = max(a.dirtyUntil, now() + 0.1)

proc closePlaylistFind(a: App) =
  ## Hides the search bar; the selection stays on the match it reached.
  a.plFindOpen = false
  a.plFindHits.setLen 0
  if a.ui.focusId == "pl-find": a.ui.focusId = ""
  a.dirtyUntil = max(a.dirtyUntil, now() + 0.1)

proc setRunLogShown(a: App, shown: bool) =
  ## Shows or hides the run log, growing or shrinking the window by its height.
  if a.cfg.showRunLog == shown: return
  a.cfg.showRunLog = shown
  if shown: a.rlFollow = true
  let h = int32(a.runLogHeight)
  a.resizeKeepingVideo(ivec2(0, if shown: h else: -h))

# --- subtitle editor: the document ------------------------------------------

const
  SeImageCodecs = ["hdmv_pgs_subtitle", "dvd_subtitle", "dvb_subtitle", "xsub",
                   "dvb_teletext", "arib_caption", "pgssub", "dvdsub", "vobsub"]
  SeTextExtensions = ["srt", "ass", "ssa", "vtt"]  ## what it reads and writes
  SeUndoMax = 300
  SeEditCols = ["Start", "End", "Duration", "Style", "Actor", "Text"]  ## cells that can be typed in
  SeNewLength = 2.0   ## seconds: an inserted line's length

proc seTrack(a: App): (bool, Track) =
  ## The subtitle track shown, unless it's the editor's own working copy.
  for t in a.player.tracks:
    if t.kind == "sub" and t.selected and
       not (a.sePreview.len > 0 and t.external and t.file == a.sePreview):
      return (true, t)

proc seTrackKey(a: App, t: Track): string =
  a.player.path & "|" & (if t.external: t.file else: "#" & $t.id)

proc seDropPreview(a: App) =
  ## Takes the working copy's track out of mpv.
  if a.sePreviewId == 0: return
  for t in a.player.tracks:
    if t.kind == "sub" and t.id == a.sePreviewId and t.file == a.sePreview:
      a.player.h.command("sub-remove", $t.id)
      break
  a.sePreviewId = 0
  a.sePreviewDue = 0

proc seStopExtract(a: App) =
  if a.seExtract == nil: return
  try:
    a.seExtract.kill()
    a.seExtract.close()
  except OSError: discard
  a.seExtract = nil

proc seSetDoc(a: App, d: SubDoc, name, path, key: string) =
  ## The document the editor shows from now on, as read (nothing to save).
  a.seStopExtract()
  a.seDropPreview()
  a.seDoc = d
  (a.seName, a.sePath, a.seKey, a.seMedia) = (name, path, key, a.player.path)
  a.seDirty = false
  a.seNote = ""
  a.seUndo.setLen 0
  a.seRedo.setLen 0
  a.seUndoKey = ""
  # The line playing, else the first one after the position.
  a.seSel = -1
  let t = a.player.timePos
  for i, l in d.lines:
    if l.stop > t:
      a.seSel = i
      break
  if a.seSel < 0 and d.lines.len > 0: a.seSel = d.lines.high
  a.seReveal = true
  if a.ui.focusId.startsWith("se-") and a.ui.focusId != "se-find": a.ui.focusId = ""
  a.dirtyUntil = max(a.dirtyUntil, now() + 0.1)

proc seCacheDir(): string = getCacheDir("majestic-media-player") / "subedit"

proc seLoadTrack(a: App) =
  ## Reads the subtitle track shown into the editor: its file, or for one in
  ## the media file, what ffmpeg makes of it. With none shown, an empty
  ## document (SubRip, until saved as something else).
  let p = a.player
  let (has, t) = a.seTrack
  if not p.loaded or not has:
    a.seSetDoc(newDoc(sfSrt), "", "", if p.loaded: p.path & "|none" else: "")
    return
  let key = a.seTrackKey(t)
  if t.external:
    if t.file.contains("://") or not fileExists(t.file):
      a.seSetDoc(newDoc(sfSrt), "", "", key)
      a.seNote = "These subtitles come from a link: open a saved copy to edit them."
      return
    try:
      let d = parseSubs(readFile(t.file), formatOf(t.file))
      a.seSetDoc(d, t.file.extractFilename, t.file, key)
    except IOError, OSError:
      a.seSetDoc(newDoc(sfSrt), "", "", key)
      a.seNote = "Couldn't read " & t.file.extractFilename
    return
  # In the media file: ffmpeg copies it out (in the background: it reads
  # the whole file to find it).
  let name = (if t.title.len > 0: t.title elif t.lang.len > 0: t.lang else: "Track " & $t.id)
  a.seSetDoc(newDoc(sfSrt), name, "", key)
  if t.codec.toLowerAscii in SeImageCodecs:
    a.seNote = "Picture subtitles (" & t.codec & ") can't be edited: only text ones can."
    return
  if p.path.contains("://") or not fileExists(p.path):
    a.seNote = "Subtitles inside a link's stream can't be read for editing."
    return
  var ff = -1
  for n in p.h.getNode("track-list"):
    if n{"type"}.getStr == "sub" and n{"id"}.getInt == t.id: ff = n{"ff-index"}.getInt(-1)
  if ff < 0:
    a.seNote = "Couldn't find this track in the file."
    return
  let ass = t.codec.toLowerAscii in ["ass", "ssa"]
  let fmt = if ass: sfAss else: sfSrt
  try: createDir(seCacheDir())
  except OSError: discard
  let outPath = seCacheDir() / &"{getCurrentProcessId()}-track.{fmt}"
  try:
    a.seExtract = startProcess("ffmpeg", args = ["-nostdin", "-v", "error", "-y", "-i", p.path,
      "-map", "0:" & $ff, "-c:s", (if ass: "ass" else: "srt"), outPath],
      options = {poUsePath, poDaemon, poStdErrToStdOut})  # poDaemon: no console window on Windows
    a.seExtractOut = outPath
    a.seExtractFmt = fmt
    a.seNote = "Reading the subtitles from the file…"
  except OSError:
    a.seNote = "ffmpeg can't be run: it reads subtitles from inside media files."

proc pollSeExtract(a: App) =
  ## ffmpeg reading an embedded track: its result into the editor once done.
  let pr = a.seExtract
  if pr == nil or pr.running: return
  let code = pr.peekExitCode
  var err = ""
  try:
    err = pr.outputStream.readAll.strip
    pr.close()
  except IOError, OSError: discard
  a.seExtract = nil
  if code != 0:
    a.seNote = "ffmpeg couldn't read these subtitles" &
      (if err.len > 0: ": " & err.splitLines[^1] else: ".")
    return
  try:
    let d = parseSubs(readFile(a.seExtractOut), a.seExtractFmt)
    let (name, key) = (a.seName, a.seKey)
    a.seSetDoc(d, name, "", key)
    removeFile(a.seExtractOut)
  except IOError, OSError:
    a.seNote = "Couldn't read what ffmpeg wrote."

proc seWritePreview(a: App) =
  ## Shows the document as it is now: written to its working copy, which
  ## mpv opens again in the place of the one before.
  a.sePreviewDue = 0
  let p = a.player
  if not p.loaded: return
  try: createDir(seCacheDir())
  except OSError: discard
  let path = seCacheDir() / &"{getCurrentProcessId()}-preview.{a.seDoc.format}"
  try: writeFile(path, a.seDoc.render)
  except IOError, OSError:
    a.osd("Couldn't write the subtitles' working copy")
    return
  a.seDropPreview()
  a.sePreview = path
  let title = (if a.seName.len > 0: a.seName else: "New subtitles") & " (editing)"
  if p.h.command("sub-add", path, "select", title) < 0:
    a.osd("mpv couldn't show the edited subtitles")
    return
  p.refreshTracks()
  for t in p.tracks:
    if t.kind == "sub" and t.external and t.file == path: a.sePreviewId = t.id

proc seSnap(a: App, key = "") =
  ## An undo step before an edit, unless it goes on with the one before
  ## (typing in the same field of the same line: key).
  if key.len > 0 and key == a.seUndoKey: return
  a.seUndo.add SeSnap(lines: a.seDoc.lines, sel: a.seSel)
  if a.seUndo.len > SeUndoMax: a.seUndo.delete(0)
  a.seRedo.setLen 0
  a.seUndoKey = key

proc seChanged(a: App) =
  ## After an edit: unsaved, and shown on the video right away.
  a.seDirty = true
  a.sePreviewDue = now()  # on the video at once: the next pass of the main loop
  a.dirtyUntil = max(a.dirtyUntil, now() + 0.1)

proc seEndEdit(a: App, cancel: bool) =
  ## Stops typing in a cell: what was typed stays (it's in already), or
  ## with cancel the line goes back to what it was.
  let i = a.seEditLine
  a.seEditLine = -1
  a.seEditKey = ""
  a.seUndoKey = ""
  if not cancel or i notin 0 ..< a.seDoc.lines.len or not a.seEditSnapped: return
  if a.seUndo.len > 0: a.seUndo.setLen(a.seUndo.len - 1)
  a.seDoc.lines[i] = a.seEditOrig
  a.seChanged()
  a.seDirty = a.seEditWasDirty

proc seEditCell(a: App, i: int, col: string) =
  ## Starts typing in line i's cell col (all of it selected).
  if i notin 0 ..< a.seDoc.lines.len: return
  if a.seEditLine >= 0: a.seEndEdit(cancel = false)
  a.seSel = i
  a.seReveal = true
  (a.seEditLine, a.seEditCol, a.seEditKey) = (i, col, "")
  a.seEditOrig = a.seDoc.lines[i]
  (a.seEditSnapped, a.seEditWasDirty) = (false, a.seDirty)
  a.seEditBuf = case col
    of "Start": editTime(a.seEditOrig.start)
    of "End": editTime(a.seEditOrig.stop)
    of "Duration": editTime(max(0.0, a.seEditOrig.stop - a.seEditOrig.start))
    of "Style": a.seDoc.style(a.seEditOrig)
    of "Actor": a.seDoc.actor(a.seEditOrig)
    else: a.seEditOrig.text.replace("\n", SeBreak)
  a.ui.focusId = "se-cell"
  a.ui.focusFresh = true
  a.seFocused = true
  a.dirtyUntil = max(a.dirtyUntil, now() + 0.1)

proc seUndoStep(a: App, redo: bool) =
  let fromS = if redo: addr a.seRedo else: addr a.seUndo
  let toS = if redo: addr a.seUndo else: addr a.seRedo
  if fromS[].len == 0:
    a.osd(if redo: "Nothing to redo" else: "Nothing to undo")
    return
  let s = fromS[][^1]
  fromS[].setLen(fromS[].len - 1)
  toS[].add SeSnap(lines: a.seDoc.lines, sel: a.seSel)
  a.seDoc.lines = s.lines
  a.seSel = min(s.sel, a.seDoc.lines.high)
  a.seUndoKey = ""
  a.seReveal = true
  if a.ui.focusId.startsWith("se-") and a.ui.focusId != "se-find": a.ui.focusId = ""
  a.seChanged()

proc seDelay(a: App): float =
  ## The subtitle delay (- and =): what the lines' times are shown later by.
  try: parseFloat(a.player.props.getOrDefault("sub-delay", "0"))
  except ValueError: 0.0

proc seVideoTime(a: App): float =
  ## The position as the subtitles' own time: the subtitle delay taken off.
  max(0.0, a.player.timePos - a.seDelay)

proc setSubEditorSeek(a: App, on: bool) =
  ## Ties the subtitle editor to playback (selecting a line seeks there) or not.
  a.cfg.subEditorSeek = on
  a.osd(if on: "Subtitle editor: selecting a line goes there" else: "Subtitle editor: untied from playback")

proc seSelect(a: App, i: int, seek = true) =
  ## Selects line i; with seek (and the editor tied to playback), the video
  ## goes to its start.
  if a.seDoc.lines.len == 0: return
  let i = clamp(i, 0, a.seDoc.lines.high)
  if i != a.seSel: a.seUndoKey = ""
  a.seSel = i
  a.seReveal = true
  if seek and a.cfg.subEditorSeek and a.player.loaded:
    a.seekTo(a.seDoc.lines[i].start + a.seDelay)
  a.dirtyUntil = max(a.dirtyUntil, now() + 0.1)

proc seInsert(a: App, atVideo: bool) =
  ## A new line: at the video's time (in time order), or after the one selected.
  let ls = a.seDoc.lines
  var at: float
  var i: int
  if atVideo or a.seSel notin 0 ..< ls.len:
    at = a.seVideoTime
    i = 0
    while i < ls.len and ls[i].start <= at: inc i
  else:
    i = a.seSel + 1
    at = ls[a.seSel].stop
  var stop = at + SeNewLength
  # Up to the next line, unless that leaves it too short.
  if i < ls.len and ls[i].start > at + 0.5: stop = min(stop, ls[i].start)
  let like = if a.seSel in 0 ..< ls.len: ls[a.seSel] elif i > 0: ls[i - 1]
             elif ls.len > 0: ls[0] else: SubLine()
  var l = a.seDoc.newLine(at, stop, like)
  l.text = ""
  l.comment = false
  a.seSnap()
  a.seDoc.lines.insert(l, i)
  a.seSel = i
  a.seReveal = true
  a.seChanged()
  a.seEditCell(i, "Text")  # type its text right away

proc seDuplicate(a: App) =
  if a.seSel notin 0 ..< a.seDoc.lines.len: return
  a.seSnap()
  a.seDoc.lines.insert(a.seDoc.lines[a.seSel], a.seSel + 1)
  inc a.seSel
  a.seReveal = true
  a.seChanged()

proc seDelete(a: App) =
  if a.seSel notin 0 ..< a.seDoc.lines.len: return
  a.seSnap()
  a.seDoc.lines.delete(a.seSel)
  a.seSel = min(a.seSel, a.seDoc.lines.high)
  a.seReveal = true
  if a.ui.focusId.startsWith("se-") and a.ui.focusId != "se-find": a.ui.focusId = ""
  a.seChanged()

proc seSplit(a: App) =
  ## Splits the selected line in two at the video's time; its text at the
  ## text box's caret while typing in it, else at its first line break (with
  ## neither, both keep all of it).
  let i = a.seSel
  if i notin 0 ..< a.seDoc.lines.len: return
  let l = a.seDoc.lines[i]
  let t = a.seVideoTime
  if t <= l.start or t >= l.stop:
    a.osd("Split: the video's time is outside the line")
    return
  var (first, second) = (l.text, l.text)
  # Typing in its text: at the caret (the cell shows line breaks as SeBreak).
  let typing = a.ui.focusId == "se-cell" and a.seEditLine == i and a.seEditCol == "Text"
  let cut = if typing: a.seEditBuf[0 ..< min(a.ui.caret, a.seEditBuf.len)].replace(SeBreak, "\n").len
            else: l.text.find('\n')
  if a.seEditLine >= 0:
    a.seEndEdit(cancel = false)
    if a.ui.focusId == "se-cell": a.ui.focusId = ""
  if cut > 0 and cut < l.text.len:
    first = l.text[0 ..< cut].strip(leading = false)
    second = l.text[cut .. ^1].strip(trailing = false)
  a.seSnap()
  a.seDoc.lines[i].stop = t
  a.seDoc.lines[i].text = first
  var n = l
  n.start = t
  n.text = second
  a.seDoc.lines.insert(n, i + 1)
  a.seChanged()

proc seJoin(a: App) =
  ## The selected line and the next as one: from the first's start to the
  ## second's end, their texts on two lines.
  let i = a.seSel
  if i notin 0 ..< a.seDoc.lines.high: return
  a.seSnap()
  let b = a.seDoc.lines[i + 1]
  a.seDoc.lines[i].stop = max(a.seDoc.lines[i].stop, b.stop)
  a.seDoc.lines[i].start = min(a.seDoc.lines[i].start, b.start)
  let t = a.seDoc.lines[i].text
  a.seDoc.lines[i].text = if t.len == 0: b.text elif b.text.len == 0: t else: t & "\n" & b.text
  a.seDoc.lines.delete(i + 1)
  if a.ui.focusId.startsWith("se-") and a.ui.focusId != "se-find": a.ui.focusId = ""
  a.seChanged()

proc seSetTime(a: App, isEnd: bool) =
  ## The selected line's start or end to the video's time ([ and ]).
  let i = a.seSel
  if i notin 0 ..< a.seDoc.lines.len: return
  let t = a.seVideoTime
  a.seSnap()
  if isEnd:
    a.seDoc.lines[i].stop = t
    if a.seDoc.lines[i].start > t: a.seDoc.lines[i].start = t
  else:
    let len = a.seDoc.lines[i].stop - a.seDoc.lines[i].start
    a.seDoc.lines[i].start = t
    if a.seDoc.lines[i].stop < t: a.seDoc.lines[i].stop = t + max(len, 0.0)
  a.seChanged()

proc seSort(a: App) =
  a.seSnap()
  let sel = a.seSel
  let order = a.seDoc.sortByTime
  a.seSel = order.find(sel)
  a.seReveal = true
  a.seChanged()

# --- subtitle editor: finding -----------------------------------------------

proc seHits(a: App): seq[int] =
  ## The lines whose text has the search's text.
  if a.seFind.len == 0: return
  for i, l in a.seDoc.lines:
    if findText(l.text, a.seFind, 0, a.cfg.subFindCase) >= 0: result.add i

proc seFindGo(a: App, step: int) =
  ## Selects the next match (step 1), the one before (-1), or with 0 the
  ## first from the selection on (typing).
  let hits = a.seHits
  if hits.len == 0: return
  let cur = a.seSel
  var k =
    if step > 0: hits.upperBound(cur)
    elif step < 0: hits.lowerBound(cur) - 1
    else: hits.lowerBound(max(0, cur))
  if k >= hits.len: k = 0
  if k < 0: k = hits.high
  a.seSelect(hits[k])

proc seReplaceOne(a: App) =
  ## Replaces the matches in the selected line when it has some, then goes
  ## to the next line that does.
  let i = a.seSel
  if a.seFind.len == 0: return
  if i in 0 ..< a.seDoc.lines.len and findText(a.seDoc.lines[i].text, a.seFind, 0, a.cfg.subFindCase) >= 0:
    a.seSnap()
    a.seDoc.lines[i].text = replaceText(a.seDoc.lines[i].text, a.seFind, a.seReplace, a.cfg.subFindCase).text
    a.seChanged()
  a.seFindGo(1)

proc seReplaceAll(a: App) =
  if a.seFind.len == 0: return
  var total = 0
  var snapped = false
  for l in a.seDoc.lines.mitems:
    let (t, n) = replaceText(l.text, a.seFind, a.seReplace, a.cfg.subFindCase)
    if n == 0: continue
    if not snapped:
      a.seSnap()
      snapped = true
    l.text = t
    total += n
  if total > 0: a.seChanged()
  a.osd(if total == 0: "Nothing to replace"
        elif total == 1: "Replaced 1 match" else: &"Replaced {total} matches")

# --- subtitle editor: files -------------------------------------------------

proc seDefaultSaveName(a: App): string =
  ## Where Save As starts: the file it came from, else next to the media file
  ## and named after it (with the track's language).
  if a.sePath.len > 0: return a.sePath
  let ext = $a.seDoc.format
  let media = a.player.path
  if media.len == 0 or media.contains("://"): return getHomeDir() / "subtitles." & ext
  let (_, t) = a.seTrack
  let lang = if t.lang.len > 0 and t.lang.len <= 3: "." & t.lang else: ""
  media.changeFileExt("") & lang & "." & ext

proc seSaveTo(a: App, path: string): bool =
  ## Writes the document to path, in the format its extension names (tags
  ## translated where they can be). mpv shows the saved file from then on.
  let fmt = formatOf(path)
  let doc = a.seDoc.convertTo(fmt)
  let tmp = path & ".saving"
  try:
    writeFile(tmp, doc.render)
    moveFile(tmp, path)
  except IOError, OSError:
    try: removeFile(tmp)
    except OSError: discard
    a.osd("Couldn't save " & path.extractFilename)
    return false
  a.seDoc = doc
  a.sePath = path
  a.seName = path.extractFilename
  a.seDirty = false
  a.osd("Saved " & path.extractFilename)
  # The saved file in the place of the working copy (and of an older copy
  # of the same file).
  let p = a.player
  if p.loaded:
    a.seDropPreview()
    p.refreshTracks()
    for t in p.tracks:
      if t.kind == "sub" and t.external and t.file == path: p.h.command("sub-remove", $t.id)
    p.h.command("sub-add", path, "select")
    p.refreshTracks()
    for t in p.tracks:
      if t.kind == "sub" and t.external and t.file == path: a.seKey = a.seTrackKey(t)
  true

proc seSaveAs(a: App) =
  a.ask(dkSaveFile, "subsave", "Save Subtitles", a.seDefaultSaveName,
    @SeTextExtensions, "Subtitles")

proc seSave(a: App) =
  if a.sePath.len > 0 and not a.sePath.contains("://"): discard a.seSaveTo(a.sePath)
  else: a.seSaveAs()

proc seOpenFile(a: App, path: string) =
  ## Subtitles from a file: edited, and shown over the video.
  try:
    let d = parseSubs(readFile(path), formatOf(path))
    if a.player.loaded:
      a.player.h.command("sub-add", path, "select")
      a.player.refreshTracks()
    var key = ""
    for t in a.player.tracks:
      if t.kind == "sub" and t.external and t.file == path: key = a.seTrackKey(t)
    a.seSetDoc(d, path.extractFilename, path, key)
  except IOError, OSError:
    a.osd("Couldn't read " & path.extractFilename)

proc seNew(a: App) =
  a.seSetDoc(newDoc(sfSrt), "", "", a.seKey)

proc seConfirmDiscard(a: App, what: string, then: proc ()) =
  ## Runs then, asking first when there are unsaved changes.
  if not a.seDirty or a.seDoc.lines.len == 0 and a.sePath.len == 0:
    then()
    return
  a.showConfirm("Unsaved Subtitles",
    "The subtitles being edited (" & (if a.seName.len > 0: a.seName else: "new subtitles") &
      ") have changes that weren't saved.", what, then)

proc setSubEditorShown(a: App, shown: bool) =
  ## Shows or hides the subtitle editor, growing or shrinking the window by
  ## its height. Shown, it reads the subtitles on screen (unless it has
  ## unsaved changes of its own).
  if a.cfg.showSubEditor == shown: return
  a.cfg.showSubEditor = shown
  let h = int32(a.subEditorHeight)
  a.resizeKeepingVideo(ivec2(0, if shown: h else: -h))
  if shown:
    a.seFocused = true
    if not a.seDirty and (a.seKey.len == 0 or a.seMedia != a.player.path): a.seLoadTrack()
  else:
    a.seFocused = false
    if a.ui.focusId.startsWith("se-"): a.ui.focusId = ""

proc pollSubEditor(a: App) =
  ## Follows the subtitles shown while there's nothing unsaved; writes the
  ## working copy once typing pauses.
  a.pollSeExtract()
  if a.sePreviewDue > 0 and now() >= a.sePreviewDue: a.seWritePreview()
  if not a.cfg.showSubEditor or a.seDirty or a.seExtract != nil: return
  let p = a.player
  if not p.loaded or p.opening or p.justLoaded: return
  let (has, t) = a.seTrack
  let key = if has: a.seTrackKey(t) else: p.path & "|none"
  # Hiding the subtitles keeps what was read from them.
  if not has and a.seMedia == p.path: return
  if key != a.seKey: a.seLoadTrack()

proc seQuitBlocked(a: App): bool =
  ## Closing with unsaved subtitles: asks first (true: not closing yet).
  if not a.seDirty or a.seQuitOk or a.upRestart or a.rdRestart.len > 0: return false
  a.seConfirmDiscard("Quit without saving them?", proc () =
    a.seQuitOk = true
    a.window.closeRequested = true)
  true

proc runDir(a: App): string =
  ## Where command lines run: the media file's folder, else home.
  let path = if a.player.loaded: a.player.path else: ""
  if path.len > 0 and not path.contains("://"): path.parentDir else: getHomeDir()

proc execute(a: App, c: CommandLine, picks = initTable[string, string](),
             plays = initTable[string, bool]()) =
  ## Runs c with bash in the media file's folder, its cards resolved against
  ## the current file and picks (what the Run window gave each card). Output
  ## goes to the run log (and our stdout). plays says which path cards' files
  ## play in a new player once it succeeds (else the cards' own setting).
  var picks = picks
  var path = if a.player.loaded: a.player.path else: ""
  # A link: tools like ffmpeg can't open its page, so its file cards get a
  # file on disk, the saved one when all of it is, else one downloaded first.
  # With two timestamps or more (From and To), only the span between them is
  # downloaded, and the timestamps become times of that clip.
  var fetch, fetchErr, timeFix = ""
  if path.isWebLink and c.parts.anyIt(it.card and it.kind == ckReference and it.content == "file"):
    let local = a.savedFile(path)
    if local.len > 0: path = local
    elif findYtdlp(a.cfg.ytdlp).len == 0: fetchErr = "Opening links needs yt-dlp"
    else:
      var times: seq[float]
      for p in c.parts.runCards:
        if p.isTimestamp and p.name in picks:
          try: times.add parseTime(picks[p.name])
          except ValueError: discard
      let tmp = getTempDir() / &"majestic-{getCurrentProcessId()}-{int64(epochTime() * 1000)}"
      let file = tmp / "media.mkv"
      let (exe, cookies, format) = (findYtdlp(a.cfg.ytdlp), a.ytCookies.getOrDefault(path),
        a.saveFormat(path))
      fetch = "trap " & quoteShellPosix("rm -rf " & quoteShellPosix(tmp)) & " EXIT\n" &
        "mkdir -p " & quoteShellPosix(tmp) & " || exit\n"
      if times.len >= 2 and times.max > times.min:
        const Margin = 1.0  # seconds kept around the span
        let (lo, hi) = (max(0.0, times.min - Margin), times.max + Margin)
        fetch.add "echo " & quoteShellPosix(&"Downloading {fmtTime(lo, millis = true)}-" &
            &"{fmtTime(hi, millis = true)} of {path}") & "\n" &
          sectionScript(exe, path, file, lo, hi, cookies, format)
        timeFix = "mmp_clip"
      else:
        fetch.add "echo " & quoteShellPosix("Downloading " & path) & "\n" &
          downloadScript(exe, path, file, cookies, format)
      path = file
  # File lists passed as a list file get one for the run, deleted after it.
  var temps: seq[string]
  var listErr = ""
  for p in c.parts.runCards:
    if not p.isList or p.list == lfArgs or picks.getOrDefault(p.name).len == 0: continue
    let f = getTempDir() /
      &"majestic-{getCurrentProcessId()}-{int64(epochTime() * 1000)}-{p.name}.txt"
    try:
      writeFile(f, listFileText(picks[p.name].listItems, p.list))
      temps.add f
      picks[p.name] = f
    except IOError, OSError:
      listErr = "Cannot write the list of " & p.name & " to " & f
  var (script, err) = c.parts.compose(path, picks, timeFix)
  if fetchErr.len > 0: err = fetchErr
  if listErr.len > 0: err = listErr
  script = fetch & script
  let dir = a.runDir
  let e = newRunEntry(c.title, dir)
  e.temps = temps
  for p in c.parts:
    if not p.isPath: continue
    let play = plays.getOrDefault(p.name, p.play)
    if not p.reveal and not play: continue
    let v = p.resolve(path, picks).value.strip
    if v.len == 0: continue
    let f = if v.isAbsolute: v else: dir / v
    if p.reveal and f notin e.reveal: e.reveal.add f
    if play and f notin e.play: e.play.add f
  a.runLog.add e
  a.runLog.trim()
  a.rlFollow = true
  a.setRunLogShown(true)
  if err.len > 0:
    e.error = err
    e.removeTemps()
    a.osd(c.title & ": " & err)
    stderr.writeLine "run ", c.title, ": ", err
    return
  try:
    e.start(script)
    a.osd("Running " & c.title)
  except OSError as ex:
    e.removeTemps()
    e.error = "cannot run bash: " & ex.msg
    a.osd(c.title & ": cannot run bash")
    stderr.writeLine "run ", c.title, ": ", ex.msg

proc localFile(a: App, entry: string): string =
  ## A playlist entry as a file on disk: itself, a link's saved file, or ""
  ## (a link not saved, a missing file).
  let f = if entry.isWebLink: a.savedFile(entry) else: entry
  if f.len > 0 and not f.contains("://") and f.fileExists: f.absolutePath else: ""

proc listSeed(a: App): tuple[files: seq[string], picked: bool] =
  ## What a Run window's file lists start with: the files selected in the
  ## playlist when two or more are (picked), else the media file playing.
  let sel = a.plSelection
  if sel.len >= 2:
    for i in sel:
      let f = a.localFile(a.playlist[i])
      if f.len > 0: result.files.add f
    if result.files.len >= 2:
      result.picked = true
      return
    result.files.setLen 0
  if a.player.loaded:
    let f = a.localFile(a.player.path)
    if f.len > 0: result.files.add f

proc askExternal(a: App) =
  ## Asks for the next external file of a.extRun, then goes on with the run
  ## once all are chosen. Cancelling a dialog cancels the run.
  if a.extQueue.len > 0:
    a.ask(dkOpenFile, "extfile", a.extRun.title & ": " & a.extQueue[0])
    return
  let c = a.extRun
  let cards = c.parts.runCards
  if cards.len == 0:
    a.execute(c, a.extPicks)
    return
  if cards.anyIt(it.isTimestamp) and not a.player.loaded:
    a.osd(c.title & ": No media file is open")
    return
  a.menus.close()
  let (seed, picked) = a.listSeed
  a.pickDlg.start(c, a.timeChoices, c.lastValues, seed, picked)
  let (sw, sh) = a.pickDlg.size
  if a.pickWin == nil:
    (a.pickWin, a.pickSk, a.pickUi) = a.newDialogWindow("Run", ivec2(sw, sh), modal = false)
    # Files dropped from a file manager go to a file list (one at a time
    # from Windy: gathered, then added together).
    a.pickWin.onFileDrop = proc (path: string, data: string) =
      a.dirtyUntil = now() + 1.2
      a.inputPending = true
      if a.pickDropped.len == 0: a.pickDropAt = a.pickWin.mousePos.vec2 / a.pickSk.uiScale
      a.pickDropped.add path
  a.pickWin.title = c.title
  a.pickUi.focusId = ""
  a.pickUi.navId = "pk-0"
  a.pickUi.navVisible = false
  a.showDialog(a.pickWin, ivec2(sw, sh))

proc runCommandLine(a: App, c: CommandLine) =
  ## Runs c, first asking for its external files, timestamps and values when
  ## it has any.
  a.extRun = c
  a.extQueue = c.parts.externalCards
  a.extPicks = initTable[string, string]()
  a.askExternal()

proc closePick(a: App) =
  a.rectEdit = nil
  a.pickDlg.drawing = 0
  if a.pickWin.visible:
    a.pickWin.visible = false
    a.window.activate()

proc libPlayNew(a: App, paths: seq[string])

proc pollJobs(a: App) =
  for e in a.runLog:
    if not e.running or not e.poll(): continue
    if a.cfg.showRunLog: a.dirtyUntil = max(a.dirtyUntil, now() + 0.1)
    if not e.running:
      e.removeTemps()
      a.osd(if e.stopped: e.title & " stopped"
        elif e.code == 0: e.title & " finished"
        else: &"{e.title} failed (exit code {e.code})")
      if e.code == 0 and not e.stopped:
        for f in e.reveal: a.showInFolder(f)
        let made = e.play.filterIt(it.fileExists)
        if made.len > 0: a.libPlayNew(made)

# --- yt-dlp -------------------------------------------------------------------
# A link mpv can't open (its yt-dlp hook included) goes on from here: its
# stream is tried again at once (YouTube turns some down now and then), then
# yt-dlp is installed when missing, or updated when a newer one is out.
# Nothing is downloaded whole: a link always streams.

proc shortPath(path: string): string =
  ## path with the home folder as "~".
  let home = getHomeDir().strip(leading = false, chars = {DirSep})
  if path.startsWith(home & DirSep): "~" & path[home.len .. ^1] else: path

const HookStart = 0.5  ## seconds for a newly loaded mpv hook script to get going

proc hookYtdlp(a: App) =
  ## Lets mpv open links through yt-dlp, once there is one. mpv keeps the
  ## path it first found, so outside Windows it gets a link of ours, moved
  ## to whichever yt-dlp is found now.
  let exe = findYtdlp(a.cfg.ytdlp)
  if exe.len == 0 or exe == a.ytHooked: return
  var path = exe
  when not defined(windows):
    let link = getCacheDir("majestic-media-player") / "yt-dlp-exe"
    try:
      createDir(link.parentDir)
      if symlinkExists(link) or fileExists(link): removeFile(link)
      createSymlink(exe, link)
      path = link
    except OSError: discard
  # Moving the link is enough for a hook that has it already. The standby
  # opens links too (webHandoff), and takes turns with the player.
  if a.ytHooked.len == 0 or path == exe:
    for p in [a.player, a.standby]:
      if p != nil: p.useYtdlp(path)
  a.ytHooked = exe

proc ytStatus(a: App): string =
  ## What yt-dlp is doing, for the status bar; "" when nothing.
  let j = a.ytJob
  if not j.running: return
  case j.task
  of ytVersion, ytLatest: result = "Checking yt-dlp"
  of ytUpdate: result = "Updating yt-dlp"
  of ytInstall:
    result = "Installing yt-dlp"
    if j.progress >= 0: result.add &" {int(j.progress)}%"
    if j.bytes > 0 and j.speed > 0: result.add " · " & fmtBytes(j.speed) & "/s"
  of ytCaptions, ytSubs, ytPlaylist, ytInfo, ytDownload: discard  # their own slots, quietly

proc ytCurrentLink(a: App): string = a.playingEntry

proc ytOpen(a: App, url: string, delay = 0.0) =
  ## Streams url again (from where it was tried), unless another entry has
  ## been opened meanwhile.
  if delay > 0:
    (a.ytRetry, a.ytRetryAt, a.ytRetryNet) = (url, now() + delay, false)
  elif url.len > 0 and a.ytCurrentLink == url:
    if a.streamArgs.url == url: a.streamLink(url, a.streamArgs.start, a.streamArgs.opts)
    else: a.inPlaying: a.playIndex(a.plIndex)

proc ytGiveUp(a: App) =
  ## The link's stream failed, yt-dlp as new as it gets. yt-dlp's reason, when
  ## it gave one: mpv's is then about the web page it tried in its place.
  let p = a.player
  if p.hookError.len > 0:
    a.ytError = errorReason(p.hookError)
    if a.ytCookieTried.len > 0:
      a.ytError.add " (not signed in on " & a.ytCookieTried.join(", ") & ")"
    elif not wantsSignIn(p.hookError): discard
    elif a.cfg.signInCookies.strip.toLowerAscii == "none":
      a.ytError.add " (signing in is off: Options > Playback)"
    else: a.ytError.add " (no browser found to sign in with)"
  else:
    a.ytError = "couldn't stream it" &
      (if p.loadError.len > 0: " (" & p.loadError & ")" else: "")
  a.osd("Couldn't open the link: " & a.ytError, OsdError)

proc closeDialogs(a: App) =
  ## Closes whichever dialog or overlay is up (as Cancel would).
  case a.overlay
  of ovOptions: a.closeOptions(false)
  of ovRename: a.closeRename()
  of ovJumpTo: a.closeJumpTo()
  of ovCommands: a.closeCommands()
  of ovSync: a.closeSyncProps()
  of ovTags: a.closeTagProps()
  of ovYtdlp:
    a.ytUi.focusId = ""
    a.ytWin.visible = false
  of ovEmbed: a.closeEmbed()
  of ovConfirm: a.confirmAnswer(false)
  of ovUpdate: a.closeUpdate()
  of ovPalette: a.closePalette()
  else: discard
  a.overlay = ovNone

proc showYtdlp(a: App, mode: YtMode, msg = "") =
  a.menus.close()
  if a.overlay notin {ovNone, ovYtdlp}: a.closeDialogs()
  if a.ytWin == nil:
    (a.ytWin, a.ytSk, a.ytUi) = a.newDialogWindow("yt-dlp", YtdlpSize)
  a.ytMode = mode
  a.ytMsg = msg
  if a.overlay != ovYtdlp:
    a.ytUi.focusId = ""
    a.showDialog(a.ytWin, YtdlpSize)
    a.overlay = ovYtdlp

proc closeYtdlp(a: App) =
  ## Hides the yt-dlp window. Turning down an update gives up on the link.
  let declined = a.ytMode == ymUpdate
  a.ytUi.focusId = ""
  if a.overlay == ovYtdlp: a.overlay = ovNone
  if a.ytWin.visible:
    a.ytWin.visible = false
    a.window.activate()
  if declined: a.ytGiveUp()

const
  StreamTries = 2     ## a link's stream is tried again at once this many times
  StallTimeout = 20.0 ## a stream waiting this long for data without any is dropped
  StallProbe = 2.0    ## one waiting this long has the network probed
  ResumeGrace = 3.0   ## once it's back, mpv's own reconnecting gets this long
                      ## (seconds) to bring the stream back before it's reopened
  ProbeEvery = 1.0    ## seconds between network probes
  DropDelays = [0.0, 2, 4, 8, 15, 15, 15, 15, 15, 15]
    ## a dropped stream is reopened after each of these in turn (seconds),
    ## the network maybe still coming back; at once when it answers again
    ## after it didn't, never while it doesn't

proc ytSignIn(a: App, url: string): bool =
  ## The link asked to sign in (or the browser yt-dlp signed in with didn't
  ## do): its stream again with the next browser's cookies, else it gives up.
  ## False when the failure is about something else.
  let err = a.player.hookError
  if a.ytCookieTried.len == 0 and a.ytCookies.getOrDefault(url).len > 0:
    a.ytCookieTried.add a.ytCookies[url]  # from an earlier opening
  # Its cookies couldn't be read (no profile, locked keyring...): the next one.
  let unread = a.ytCookieTried.len > 0 and "cookie" in err.toLowerAscii
  if not (wantsSignIn(err) or unread): return
  for b in cookieBrowsers(a.cfg.signInCookies):
    if b in a.ytCookieTried: continue
    a.ytCookieTried.add b
    a.ytCookies[url] = b
    a.osd("Signing in with " & b & "'s cookies...")
    a.ytOpen(url)
    return true
  a.ytCookies.del url
  a.ytGiveUp()
  true

proc ytFailed(a: App, url: string) =
  ## A link didn't open: its stream again, else on to yt-dlp.
  if a.ytJob.running and a.ytJob.task in {ytUpdate, ytInstall}: return
  if a.ytJob.running: a.ytJob.stop()
  a.ytUrl = url
  a.ytError = ""
  if a.ytSignIn(url): return
  let exe = findYtdlp(a.cfg.ytdlp)
  if exe.len == 0:
    a.showYtdlp(ymInstall)
  elif exe != a.ytHooked:
    a.hookYtdlp()  # installed meanwhile: mpv tries again with it
    a.ytOpen(url, HookStart)
  elif a.ytTries < StreamTries:
    inc a.ytTries
    a.osd("Couldn't stream the link" & (if a.player.loadError.len > 0:
      " (" & a.player.loadError & ")" else: "") & ", trying again...", OsdError)
    a.ytOpen(url)
  else:
    (a.ytCurrent, a.ytLatest) = ("", "")
    a.ytJob = version(exe)

proc reconnect(a: App, url: string) =
  ## The link's stream dropped (the system slept, the network went away): it
  ## opens again where it was, waiting longer each time for the network.
  if a.dropTries >= DropDelays.len:
    a.dropTries = 0
    a.ytFailed(url)
    return
  a.osd("Connection lost, reconnecting...", OsdError)
  (a.ytRetry, a.ytRetryAt, a.ytRetryNet) = (url, now() + DropDelays[a.dropTries], true)
  (a.netUp, a.netBackAt) = (0, 0.0)  # what it is now, not what it was
  inc a.dropTries

proc probeNet(a: App, url: string) =
  ## Keeps asking url's host whether the network's there (netUp).
  if a.netProbe.poll():
    a.netUp = if a.netProbe.up: 1 else: -1
    if a.netUp < 0: (a.netWasDown, a.netBackAt) = (true, 0.0)
    elif a.netWasDown and a.netBackAt == 0: a.netBackAt = now()
  if a.netProbe.running or now() < a.netProbeAt: return
  a.netProbeAt = now() + ProbeEvery
  a.netProbe = probeHost(url)
  if a.netProbe == nil and a.ytRetryNet:
    a.ytRetryNet = false  # no curl: reopened after the delays alone

proc ytInstall(a: App, msg: string) =
  a.ytJob = install()
  a.showYtdlp(ymBusy, msg)

proc ytAnswer(a: App, ok: bool) =
  ## The yt-dlp window's buttons: install or update, else close it.
  if ok and a.ytMode == ymInstall:
    a.ytInstall("Installing yt-dlp to " & shortPath(managedPath()) & "...")
  elif ok and a.ytMode == ymUpdate:
    a.ytJob = update(findYtdlp(a.cfg.ytdlp))
    a.showYtdlp(ymBusy, "Updating yt-dlp (yt-dlp -U)...")
  else: a.closeYtdlp()

proc addCaptions(a: App, url: string) =
  for c in a.ytCaptions.getOrDefault(url):
    a.player.h.commandAsync("sub-add", c.url, "auto", c.title, c.lang)

proc addStyled(a: App, url: string) =
  ## A link's styled subtitles, in the place of its plain ones in that language
  ## (the automatic captions, in the same language, are something else; saved
  ## files have their language in their name alone).
  let p = a.player
  p.refreshTracks()
  for t in a.ytStyled.getOrDefault(url):
    var (plain, selected, styled) = (0, false, false)
    for old in p.tracks:
      if old.kind != "sub" or not old.external or old.title.endsWith(" (automatic)") or
         old.lang != t.lang and not old.file.splitFile.name.endsWith("." & t.lang): continue
      if old.file.endsWith(".ass"): styled = true
      else: (plain, selected) = (old.id, old.selected)
    if styled: continue
    if plain != 0: p.h.command("sub-remove", $plain)
    # Not async: each would land whenever it's parsed, out of order in the menu.
    p.h.command("sub-add", t.path, if selected: "select" else: "auto", t.title, t.lang)

proc styleSaved(a: App, url: string) =
  ## A saved link's subtitles, styled from now on where they can be.
  if not a.saved.lookup(url).subsDone: return
  for t in a.ytStyled.getOrDefault(url):
    for f in a.entry(url).subs.mitems:
      if f.endsWith(".ass") or not f.splitFile.name.endsWith("." & t.lang): continue
      try:
        copyFile(t.path, f.changeFileExt("ass"))
        removeFile(f)
        f = f.changeFileExt("ass")
      except OSError, IOError: discard
  a.saved.save()

proc hookSubs(p: Player): seq[SubLink] =
  ## The subtitles mpv's yt-dlp hook found, as srv3: there from the start,
  ## where the lookup (captions) takes its time.
  for t in p.tracks:
    if t.kind == "sub" and t.external and "fmt=srt" in t.file and
       not t.title.endsWith(" (automatic)"):
      # Wrapped in an edl:// until it's first read.
      let link = t.file[max(t.file.find("https://"), 0) .. ^1]
      result.add (link.replace("fmt=srt", "fmt=srv3"), t.title, t.lang)

proc startStyling(a: App, url: string) =
  ## A link's styled subtitles: those found before, else the hook's.
  let p = a.player
  p.refreshTracks()
  if url in a.ytStyled: a.addStyled(url)
  elif a.ytStyling == nil or a.ytStyling.link != url:
    a.ytStyling.cancel()
    a.ytStyling = fetchStyled(url, p.hookSubs)

proc pollStyled(a: App) =
  let wasLoading = a.ytStyling.loading
  let finished = a.ytStyling.poll()
  if finished or a.ytStyling.loading != wasLoading:
    a.dirtyUntil = max(a.dirtyUntil, now() + 0.1)  # the status bar's note
  if not finished: return
  let j = a.ytStyling
  a.ytStyling = nil
  a.ytStyled[j.link] = j.done
  a.styleSaved(j.link)
  if a.player.path == j.link and a.player.loaded: a.addStyled(j.link)

proc takeYtItems(a: App, j: YtJob): bool =
  ## pollYtList's new videos into the shown playlist; false once the link
  ## is gone from it (or it's locked), for the listing to stop.
  result = true
  let link = j.url
  let id = link.youtubeId
  while a.ytListUsed < j.items.len:
    let (vid, title, dur) = j.items[a.ytListUsed]
    inc a.ytListUsed
    let url = "https://www.youtube.com/watch?v=" & vid
    if dur > 0: a.mediaInfo.mgetOrPut(url, MediaInfo()).duration = dur
    a.noteLink(url, title, MediaInfo(duration: dur))
    let at = a.playlist.find(if a.ytListLast.len > 0: a.ytListLast else: link)
    if at < 0 or a.playlistLocked: return false  # gone from the playlist meanwhile
    if vid == id and a.ytListLast.len == 0:
      a.ytListLast = link
      if link notin a.linkTitles: a.linkTitles[link] = title
      continue
    a.linkTitles[url] = title
    if id.len == 0 and a.ytListLast.len == 0:
      a.playlist[at] = url
      a.ytListLast = url
      a.playIndex(at)
      continue
    if url in a.playlist:  # brought back from a previous run, or listed before
      if a.ytListLast.len > 0: a.ytListLast = url
      continue
    let pos = if a.ytListLast.len > 0: at + 1 else: at
    a.playlist.insert(url, pos)
    if a.plIndex >= pos: inc a.plIndex
    if a.plSelected >= pos: inc a.plSelected
    for m in a.plMarks.mitems:
      if m >= pos: inc m
    if a.ytListLast.len > 0: a.ytListLast = url

proc pollYtList(a: App) =
  ## A YouTube playlist's videos, as yt-dlp finds them, into the playlist
  ## that listed it, shown or not: those before the link's own video go
  ## before it, the rest after (a playlist alone: the first in its place,
  ## playing).
  let j = a.ytList
  if j == nil or not j.poll(): return
  a.dirtyUntil = max(a.dirtyUntil, now() + 0.1)
  let ti = a.tabAt(a.ytListTab)
  var going = ti >= 0
  if going:
    a.inTab(ti): going = a.takeYtItems(j)
  if not going:  # its playlist closed, or the link gone from it
    j.stop()
    a.ytList = nil
    return
  let link = j.url
  let id = link.youtubeId
  if j.running: return
  a.ytList = nil
  if j.code != 0 and a.ytListUsed == 0:
    a.ytListed.excl link  # to try again
    a.osd("Couldn't load the playlist: " & errorReason(j.errorText), OsdError)
  elif a.ytListUsed > 1 or id.len == 0:
    a.osd(&"Playlist: {a.ytListUsed} videos")

proc goOnline(a: App, t: float, stopped = false)

var traceAt = 0.0
proc pollYtdlp(a: App) =
  let p = a.player
  if existsEnv("MMP_TRACE") and now() - traceAt >= 0.5:
    traceAt = now()
    stderr.writeLine "TRACE ", formatFloat(epochTime(), ffDecimal, 2), " pos=", formatFloat(p.timePos, ffDecimal, 1),
      " buf=", p.buffering, " ahead=", formatFloat(p.cacheAhead, ffDecimal, 1), " retry=", a.ytRetry.len > 0,
      " net=", a.netUp, " drops=", a.dropTries, " opening=", p.opening
  a.pollYtList()
  a.pollStyled()
  a.pollYtInfo()
  a.readLinkInfos()
  if not a.ytList.running and not a.ytInfo.running: a.saveLinkInfos()
  if a.ytRetry.len > 0 and a.ytRetryNet:
    a.probeNet(a.ytRetry)
    # The network back after it was gone: at once. Gone: not yet, yt-dlp
    # would only hang on it (and the stream wait for that once it's back).
    if a.netUp > 0 and a.netWasDown: a.ytRetryAt = now()
    elif a.netUp <= 0: a.ytRetryAt = max(a.ytRetryAt, now() + 0.1)
  if a.ytRetry.len > 0 and now() >= a.ytRetryAt:
    let url = a.ytRetry
    a.ytRetry = ""
    a.ytOpen(url)
  if a.ytWatch and not p.opening and (p.loaded or p.loadError.len > 0):
    a.ytWatch = false
    if p.loadError.len > 0:
      if a.dropTries > 0: a.reconnect(p.path) else: a.ytFailed(p.path)
  # A stream YouTube turned down (403) once open: mpv skips to the end, which
  # is a failed link, not the video over (no After playback). It goes on
  # from where it last played. So does one whose connection dropped (the
  # system slept, the network went away): mpv takes that for the stream's
  # end, well before the video's, or waits on it for data that never comes.
  if p.loaded and p.source.len == 0 and p.path.isWebLink and p.path == a.streamArgs.url and
      a.ytRetry.len == 0:  # not while it waits to reopen
    # A seek that failed (the stream refused it, say): mpv goes to the end and
    # pauses, which isn't the video over. The stream opens again at the spot.
    if p.sought >= 0 and not p.seeking and (p.paused or p.eofReached) and
       p.timePos >= p.duration - 1:
      let t = p.sought
      a.recordEnd()
      a.goOnline(t)
      return
    if not p.eofReached:
      a.streamPos = if p.sought >= 0: p.sought else: p.timePos
      # Played on fine since it was opened: tries count from here.
      if p.timePos > a.streamArgs.start + 30: a.ytTries = 0
      if p.timePos > a.streamArgs.start + 5: (a.dropTries, a.netWasDown) = (0, false)
    let cutShort = p.eofReached and p.duration > 0 and p.timePos < p.duration - 5
    var stalled = false
    if (p.buffering or p.seeking) and not p.paused:
      if a.stallAt == 0 or p.cacheAhead > a.stallAhead + 0.5:
        (a.stallAt, a.stallAhead, a.netUp, a.netBackAt) = (now(), p.cacheAhead, 0, 0.0)
      # Waiting a while: the network asked whether it's there. Back after it
      # was gone, mpv may reconnect by itself (the quickest); when it
      # doesn't soon (its connection hung on the gone network), it's reopened.
      if now() - a.stallAt > StallProbe: a.probeNet(p.path)
      stalled = now() - a.stallAt > StallTimeout or
        a.netBackAt > 0 and now() - a.netBackAt > ResumeGrace
    else: a.stallAt = 0
    if stalled or p.eofReached and not p.eofHandled and (p.streamError.len > 0 or cutShort):
      p.eofHandled = true
      a.stallAt = 0
      p.loadError =
        if p.streamError.len > 0: p.streamError
        elif stalled and a.netBackAt > 0: "the network came back, the stream didn't"
        elif stalled: "no data for " & $int(StallTimeout) & " s"
        else: "the connection dropped"
      a.streamArgs.start = a.streamPos
      if p.streamError.len > 0: a.ytFailed(p.path) else: a.reconnect(p.path)
  # A link opened (streamed or from disk): its automatic captions join.
  let link = a.ytCurrentLink
  if p.justLoaded and link.isWebLink:
    let mt = p.h.getStr("media-title")
    if mt.len > 0 and mt != link:
      a.linkTitles[link] = mt
      a.noteLink(link, mt)
  # The formats its stream came in (a saved part's are noted as it opens).
  if p.justLoaded and link.isWebLink and p.path == link and p.source.len == 0:
    let f = p.hookFormat
    a.playFormat[link] = f
    let w = a.wants(link)
    if f.len > 0 and not a.picked(link):
      a.ytAuto[link] = f
      if link.linkKey in a.saved and a.entry(link).auto != f:
        a.entry(link).setAuto(f)
        a.saved.save()
    # Auto's video or audio, whichever played in Auto (yt-dlp picks each
    # alike whatever the other is).
    let parts = f.split('+')
    if parts.len == 2 and (w.video.len == 0 or w.audio.len == 0):
      var ap = a.autoParts(link)
      if w.video.len == 0: ap.video = parts[0]
      if w.audio.len == 0: ap.audio = parts[1]
      a.ytAutoParts[link] = ap
      if link.linkKey in a.saved and (a.entry(link).autoVideo, a.entry(link).autoAudio) != ap:
        (a.entry(link).autoVideo, a.entry(link).autoAudio) = ap
        a.saved.save()
  if p.justLoaded and not a.reopening and link.isWebLink and findYtdlp(a.cfg.ytdlp).len > 0:
    a.startStyling(link)
    if link in a.ytCaptions: a.addCaptions(link)
    elif not a.ytCaps.running:
      a.ytCaps = captions(findYtdlp(a.cfg.ytdlp), link, a.ytCookies.getOrDefault(link))
  if a.ytCaps != nil and a.ytCaps.poll() and not a.ytCaps.running:
    let j = a.ytCaps
    a.ytCaps = nil
    if j.code == 0:
      a.ytCaptions[j.url] = j.originalCaptions
      # A saved link has no hook subtitles to go by.
      if j.url notin a.ytStyled and not a.ytStyling.running:
        a.ytStyling = fetchStyled(j.url, j.styledSubs)
      a.ytQualities[j.url] = j.qualities
      a.ytBoards[j.url] = j.storyboard
      if j.url.linkKey in a.saved:
        (a.entry(j.url).videoOffers, a.entry(j.url).audioOffers) = j.qualities
        a.saved.save()
      # A lock it opened without knowing them (the middle audio row) now
      # knows what it stands for: in it, once (the formats are found once).
      let f = a.linkFormat(j.url)
      if p.path == j.url and p.loaded and a.picked(j.url) and f.len > 0 and
         a.playFormat.getOrDefault(j.url).len > 0 and f != a.playFormat[j.url]:
        a.switchQuality(j.url)
      if link == j.url and p.loaded: a.addCaptions(link)
  let j = a.ytJob
  if j == nil or not j.poll(): return
  a.dirtyUntil = max(a.dirtyUntil, now() + 0.1)
  if j.running: return
  a.ytJob = nil
  case j.task
  of ytCaptions, ytSubs, ytPlaylist, ytInfo, ytDownload: discard
  of ytVersion:
    a.ytCurrent = j.versionText
    a.ytJob = latest()
  of ytLatest:
    a.ytLatest = j.versionText
    if newer(a.ytLatest, a.ytCurrent): a.showYtdlp(ymUpdate)
    else: a.ytGiveUp()
  of ytUpdate:
    if j.code == 0:
      a.closeYtdlp()
      a.ytOpen(a.ytUrl)
    else:
      # yt-dlp can't update itself (one from a package manager): the
      # standalone build instead, which can.
      a.ytInstall("This yt-dlp can't update itself (" & j.errorText &
        "). Installing the standalone build, which can, to " & shortPath(managedPath()) & "...")
  of ytInstall:
    if j.code == 0:
      a.hookYtdlp()
      a.closeYtdlp()
      a.osd("yt-dlp installed")
      a.ytOpen(a.ytUrl, HookStart)
    else:
      a.showYtdlp(ymFailed, "yt-dlp couldn't be installed: " & j.errorText)

# --- Check for Updates -------------------------------------------------------
# The latest release, looked up on GitHub; once agreed to, it's got ready in
# the background (updater) and installed, and the player restarts into it,
# its state brought back (ResumeState).

proc showUpdate(a: App, mode: UpdateMode, msg = "") =
  a.menus.close()
  if a.overlay notin {ovNone, ovUpdate}: a.closeDialogs()
  if a.upWin == nil:
    (a.upWin, a.upSk, a.upUi) = a.newDialogWindow("Check for Updates", UpdateSize)
  a.upMode = mode
  a.upMsg = msg
  if a.overlay != ovUpdate:
    a.upUi.focusId = ""
    a.showDialog(a.upWin, UpdateSize)
    a.overlay = ovUpdate

proc closeUpdate(a: App) =
  ## Hides the window; a check still looking is given up, an update going
  ## on carries on (the status bar shows it).
  if a.upJob.running and a.upJob.stage == upLatest:
    a.upJob.stop()
    a.upJob = nil
  a.upUi.focusId = ""
  if a.overlay == ovUpdate: a.overlay = ovNone
  if a.upWin.visible:
    a.upWin.visible = false
    a.window.activate()

proc checkForUpdates(a: App) =
  ## Help > Check for Updates: an update going on shows how it goes.
  if a.upJob.running and a.upJob.stage != upLatest:
    a.showUpdate(umBusy)
    return
  if not a.upJob.running: a.upJob = checkForUpdate()
  a.showUpdate(umChecking)

proc upAnswer(a: App, ok: bool) =
  ## The Check for Updates window's buttons: get the update; else cancel
  ## (stopping one going on), close or hide.
  if ok and a.upMode == umAsk:
    a.upJob.download()
    if a.upJob.running: a.showUpdate(umBusy)
    else: a.showUpdate(umFailed, "The update couldn't be got: " & a.upJob.errorText)
  elif not ok and a.upMode == umBusy and a.upJob.running:
    a.upJob.stop()
    a.upJob = nil
    a.closeUpdate()
    a.osd("Update cancelled")
  else: a.closeUpdate()

proc upStatus(a: App): string =
  ## The update being got, for the status bar; "" when none is.
  let j = a.upJob
  if not j.running or j.stage == upLatest: return
  case j.stage
  of upLatest: discard
  of upDownload:
    result = "Downloading " & AppName & " " & j.version
    if j.progress >= 0: result.add &" {int(j.progress)}%"
  of upExtract: result = "Unpacking " & AppName & " " & j.version
  of upBuild: result = "Building " & AppName & " " & j.version
  of upInstall: result = "Installing " & AppName & " " & j.version

proc pollUpdate(a: App) =
  ## The check's answer; once the update is in place, the player restarts
  ## into it.
  let j = a.upJob
  if j == nil or not j.poll(): return
  a.dirtyUntil = max(a.dirtyUntil, now() + 0.1)
  if j.running: return
  if j.code != 0:
    a.upJob = nil
    if j.code == 130: return  # cancelled
    let what = if j.stage == upLatest: "The latest release couldn't be looked up: "
               else: "The update couldn't be installed: "
    a.showUpdate(umFailed, what & j.errorText)
  elif j.stage == upLatest:
    if newer(j.version, AppVersion): a.showUpdate(umAsk)
    else:
      a.upJob = nil
      if a.overlay == ovUpdate: a.showUpdate(umLatest)
  else:
    a.upJob = nil
    a.osd("Restarting into " & AppName & " " & j.version & "...")
    a.upRestart = true
    a.window.closeRequested = true

# --- Rendering: GPU or CPU ----------------------------------------------------
# Options > System > Rendering. The renderer is picked as the program starts
# (gpumem); going over to the other is a restart, the state brought back as
# after an update.

const
  VramSettle = 3.0      ## seconds the GPU's memory stays past the line before a switch
  VramDwell = 30.0      ## Adaptive: seconds on a renderer before leaving it

proc restartRenderer(a: App, cpu: bool) =
  ## Restarts onto the CPU or the GPU, unless something going on would be
  ## lost or cut short: then it's looked at again shortly.
  if a.overlay != ovNone or a.pickOpen or a.menus.isOpen or pointerButtonsDown() or
     a.saveJob.running or a.rgJob.running or a.upJob.running or a.embProc != nil or a.upRestart:
    return
  a.rdRestart = if cpu: "cpu" else: "gpu"
  a.window.closeRequested = true

proc watchVram(a: App) =
  ## Prefer GPU: back to the GPU once it has the memory. Adaptive: that,
  ## and over to the CPU when the GPU runs out (or mpv says it did).
  ## Always CPU, chosen while on the GPU: over to the CPU.
  let t = now()
  # Said once the file it restarted with plays, its tracks brought back
  # (mpv's OSD drops what comes before), or straight away when there's none.
  let p = a.player
  if a.rdNote.len > 0 and not a.resuming and
     (p.loaded and p.restarts > p.loadedRestarts or not p.loaded and not p.opening and t - a.rdStart > 1):
    a.osd(a.rdNote, 4)
    a.rdNote = ""
  let oom = p.gpuOom
  p.gpuOom = false
  if a.rdRestart.len > 0 or t < a.rdCheckAt and not oom: return
  a.rdCheckAt = t + 1
  let mode = a.cfg.renderMode
  if mode == rdCpu:
    if not cpuWanted: a.restartRenderer(true)
    return
  if not cpuWanted and mode != rdAdaptive:
    a.rdSince = 0
    return
  let free = freeVram()
  let past =
    if cpuWanted: a.rdForNow and free >= ReturnVram
    else: oom or free >= 0 and free < LowVram
  if not past:
    a.rdSince = 0
    return
  if a.rdSince == 0: a.rdSince = t
  if not oom and t - a.rdSince < VramSettle: return
  if mode == rdAdaptive and t - a.rdStart < VramDwell: return
  a.restartRenderer(not cpuWanted)

proc rendererChanged(a: App, before: RenderMode) =
  ## Options > System > Rendering, changed: from Always CPU, the GPU comes
  ## back once it has the memory; to it, the CPU at once (watchVram).
  let mode = a.cfg.renderMode
  if mode == before: return
  a.rdForNow = cpuWanted and mode != rdCpu
  a.rdStart = 0  # no waiting on Adaptive's dwell: the user asked
  a.rdCheckAt = 0

proc rendererNote(): string =
  ## What the start says of the renderer, when it's not the usual.
  if restartedOnto() == "gpu": "GPU memory is free again: rendering on the GPU"
  elif not cpuWanted: ""
  elif not softwareGl: "Software rendering unavailable: decoding on the CPU only"
  elif not startedLow: (if restartedOnto() == "cpu": "Rendering on the CPU" else: "")  # Always CPU
  elif restartedOnto() == "cpu": "GPU out of memory: rendering on the CPU"
  else: "GPU memory is full: rendering on the CPU until it frees up"

# --- online videos kept on disk ----------------------------------------------
# A link streaming is saved as it plays, a file for each stretch read without
# a jump (websave). Opened again where some of it was saved, that part plays
# from disk (playSaved), and the standby opens the stream shortly before the
# part ends, taking over there as it would at a seamless loop's B.

const
  HandoffLead = 30.0    ## the stream opens this long before the saved part ends, media seconds
  HandoffMargin = 0.5   ## and takes over this long before its end
  RecordMin = 2.0       ## a stream's new part worth saving, seconds

proc webLimits(a: App): Limits =
  Limits(hours: (if a.cfg.webKeepOn: a.cfg.webKeepHours.float else: 0),
         count: (if a.cfg.webCountOn: a.cfg.webCount else: 0),
         bytes: (if a.cfg.webSizeOn: a.cfg.webSizeGB.int64 shl 30 else: 0))

proc pruneSaved(a: App) =
  ## Applies Options > Playback > Media Cache's limits, sparing the link playing.
  a.saved.prune(a.webLimits, if a.player.path.isWebLink: a.player.path else: "")

proc handoffOff(a: App) =
  if not a.sbHandoff: return
  a.sbHandoff = false
  a.standbyOff()

proc trackOpts(a: App, url: string): seq[string] =
  ## The tracks chosen now, for the link opening again (from disk or its stream).
  ## While it's opening mpv lists none: as they were asked for then, not "none".
  let p = a.player
  if p.tracks.len == 0:
    return if a.linkTracks.url == url: a.linkTracks.opts else: @[]
  let aid = p.selectedTrack("audio")
  result.add "aid=" & (if aid == 0: "no" else: $aid)
  if a.saved.lookup(url).subsDone:  # numbered alike only then
    var sid = p.selectedTrack("sub")
    for t in p.tracks:  # but for a styled track put in later (addStyled)
      if t.id == sid and t.file.endsWith(".ass"):
        for i, f in a.saved.lookup(url).subs:
          if f.splitFile.name.endsWith("." & t.lang): sid = i + 1
    result.add "sid=" & (if sid == 0: "no" else: $sid)
  a.linkTracks = (url, result)

proc holdFrame(a: App)

proc goOnline(a: App, t: float, stopped = false) =
  ## From a link's saved part to its stream at t, the same tracks chosen
  ## (`stopped`: there, stopped). As with another quality, the frame, the
  ## window and the seek bar stay up meanwhile.
  let p = a.player
  a.handoffOff()
  let url = p.path
  let dur = p.duration
  var opts = a.streamOpts(url) & a.trackOpts(url)
  if t <= 0: opts.add "start=0"  # not the link's own (t=...)
  if stopped: opts.add "pause=yes"
  if not stopped: a.holdFrame()
  a.qualitySwitch = true
  a.stopOnLoad = stopped
  a.ytTries = 0
  a.dropTries = 0
  a.streamLink(url, t, opts.join(","))
  p.duration = max(p.duration, dur)
  p.keepTime = true

proc switchQuality(a: App, url: string) =
  ## The link playing goes on in the quality it wants now (wants) from where
  ## it is, from what's saved of it in that quality when there is some
  ## there, else its stream. Nothing reopens when it plays in it already.
  let p = a.player
  if p.path != url or not p.loaded: return
  let f = a.linkFormat(url)
  if f.len > 0 and f == a.playFormat.getOrDefault(url): return
  let t = p.posNow
  let dur = p.duration
  let stopped = p.stopped
  var opts = a.trackOpts(url)
  if stopped or p.paused: opts.add "pause=yes"
  a.recordEnd()  # what it saved so far, in the quality it was in
  a.handoffOff()
  if not stopped: a.holdFrame()
  a.qualitySwitch = true
  a.ytTries = 0
  a.dropTries = 0
  let s = a.savedIn(url)
  let part = s.chainAt(t)
  if part.stop > part.start and (s.complete or part.stop - t >= SavedMin):
    a.playSaved(url, t, part, opts)
  else:
    if t <= 0: opts.add "start=0"  # not the link's own (t=...)
    a.streamLink(url, t, (a.streamOpts(url) & opts).join(","))
  a.stopOnLoad = stopped
  # The time and the seek bar stay up meanwhile, as the frame does.
  p.duration = max(p.duration, dur)
  p.keepTime = true

proc pickQuality(a: App, url: string, video, audio: string) =
  ## The quality menu's pick ("auto": Auto, whatever is locked): the link
  ## goes on in it.
  if a.ytPick.getOrDefault(url) == (video, audio): return
  a.ytPick[url] = (video, audio)
  a.switchQuality(url)

proc pickLang(a: App, url, lang: string) =
  ## Audio Track's pick of a link's languages: the link goes on in it, in the
  ## row of its qualities the one picked was in (Auto stays Auto), heard even
  ## if its audio was off.
  let p = a.player
  let all = a.qualitiesOf(url).audio
  if p.path != url or all.len == 0: return
  let row = a.audioRows(url).mapIt(it.id).find(a.ytPick.getOrDefault(url).audio)
  if lang == all[0].lang: a.ytLang.del(url) else: a.ytLang[url] = lang
  if row >= 0:
    let rows = a.audioRows(url)
    a.ytPick[url].audio = rows[min(row, rows.high)].id
  if p.selectedTrack("audio") == 0:
    for t in p.tracks.mitems:
      if t.kind == "audio":
        t.selected = true  # as mpv says soon: the link may reopen before it does
        a.setTrack("aid", t.id)
        break
  a.switchQuality(url)

proc webHandoff(a: App) =
  ## While a link's saved part plays: the standby opens the stream a little
  ## before the part ends, to take over there (standbyStep, takeOver).
  let p = a.player
  let part = p.partEnd
  if a.standby == nil or part <= 0 or not p.loaded or p.stopped or a.handoffFailed:
    a.handoffOff()
    return
  let h = part - HandoffMargin
  let start = max(h - StandbyPreroll, 0)
  if not a.sbHandoff:
    let pos = p.posNow
    if p.seeking or pos >= h or pos < h - HandoffLead * max(p.speed, 1): return
    a.sbHandoff = true
    (a.sbA, a.sbB) = (h, h)
    a.standbyAt(p.path, start, a.withRaw(p.path, a.streamOpts(p.path).join(",")))
    return
  discard a.standby.pollEvents()
  if a.standby.loadError.len > 0:  # the part's end goes online the plain way
    a.handoffFailed = true
    a.handoffOff()
    return
  a.standbyStep(h, h, start)

proc recordEnd(a: App) =
  ## Done saving the stream: what its file holds goes in the index.
  if a.recUrl.len == 0: return
  let url = a.recUrl
  a.recUrl = ""
  if a.player.path == url: a.player.stopDump()
  # A dump that failed (mpv couldn't write a track) leaves a file that would
  # play without it, if at all: the link streams again next time instead.
  if a.player.dumpFailed or a.rec.stop - a.rec.start < 1:
    if a.player.dumpFailed and url.linkKey in a.saved:  # written now and then (recordStep)
      a.entry(url).segs.keepItIf(it.file != a.rec.file)
      a.saved.save()
    try: removeFile(a.rec.file)
    except OSError: discard
    return
  a.entry(url).addSeg(a.rec)
  a.pruneSaved()

proc recordStep(a: App) =
  ## Saves the link streaming as it streams, a file for each stretch read
  ## without a jump that reaches past what's saved there.
  let p = a.player
  if a.recUrl.len > 0:
    if p.path != a.recUrl or not p.loaded or not p.dumping:
      a.recordEnd()
      return
    if p.buffered.len == 0: return
    # mpv's cache range it's writing: the one reaching on from where it got to.
    var ours = (-1.0, -1.0)
    for r in p.buffered:
      if r[0] <= a.rec.stop + 0.5 and r[1] >= a.rec.stop - 0.05 and r[1] > ours[1]: ours = r
    # Read elsewhere (sought past the cache): the file would go on from there.
    let pos = p.timePos
    if ours[1] < 0 or p.buffered.len > a.recRanges or
       not p.seeking and (pos < ours[0] - 1 or pos > ours[1] + 15):
      a.recordEnd()
      return
    a.recRanges = p.buffered.len
    a.rec.stop = max(a.rec.stop, ours[1])
    # Read to its end: nothing more comes, and closing the file writes out
    # the end mpv's muxer still holds (the seek bar's waveform shows it).
    if p.cacheEof and ours[1] >= p.buffered.mapIt(it[1]).max:
      a.recordEnd()
      return
    if a.rec.stop - a.recWritten >= 10:  # now and then, should the player not get to close
      a.recWritten = a.rec.stop
      a.entry(a.recUrl).addSeg(a.rec)
      a.saved.save()
    return
  let link = a.ytCurrentLink
  if not (p.loaded and link.isWebLink and p.path == link and p.source.len == 0 and
          p.duration > 0 and not p.seeking): return
  # mpv's cache range being read; a dump would also take in any range after
  # it, out of place, so only the last one is saved.
  var cur = (-1.0, -1.0)
  for r in p.buffered:
    if r[0] <= p.timePos + 1 and p.timePos <= r[1] + 15 and r[0] > cur[0]: cur = r
  if cur[1] < 0: return
  for r in p.buffered:
    if r[0] > cur[1]: return
  # In the quality it streams in, noted with it; not knowing which, a pick
  # isn't saved (it would stand for Auto).
  let format = a.playFormat.getOrDefault(link)
  if format.len == 0 and a.picked(link): return
  # Worth it once it reaches past what's saved there in that quality.
  let c = a.saved.lookup(link).inFormat(
    if format.len > 0: format else: a.saved.lookup(link).auto).chainAt(cur[0])
  let have = if c.stop > c.start: c.stop else: cur[0]
  if cur[1] >= have + RecordMin:
    let r = cur
    try: createDir(saveDir())
    except OSError: return
    a.rec = Seg(file: newSegFile(link), start: max(r[0], 0), stop: max(r[0], 0), format: format,
                sphere: p.sphere)
    a.recUrl = link
    a.recRanges = p.buffered.len
    a.recWritten = a.rec.start
    p.dumpFrom(r[0], a.rec.file)
    a.entry(link).duration = p.duration
    a.entry(link).used = epochTime()
    if link in a.ytAuto and a.entry(link).auto != a.ytAuto[link]: a.entry(link).setAuto(a.ytAuto[link])
    if link in a.ytAutoParts:
      (a.entry(link).autoVideo, a.entry(link).autoAudio) = a.ytAutoParts[link]
    if link in a.ytQualities:
      (a.entry(link).videoOffers, a.entry(link).audioOffers) = a.ytQualities[link]
    let title = p.h.getStr("media-title")
    if title.len > 0 and title != link: a.entry(link).title = title
    if a.entry(link).chapters.len == 0 and p.chapters.len > 0:
      a.entry(link).chapters = writeChapters(link,
        p.chapters.mapIt((it.time, it.title)), p.duration)
    if not a.entry(link).subsDone and not a.ytSubs.running and findYtdlp(a.cfg.ytdlp).len > 0:
      a.ytSubs = subtitles(findYtdlp(a.cfg.ytdlp), link, saveDir() / keyOf(link) & "-subs",
        a.ytCookies.getOrDefault(link))

proc pollWebSave(a: App) =
  let p = a.player
  # Got before the saved part some other way (a chapter back, say): what
  # plays there only stands in for the time.
  if p.partEnd > 0 and p.beyond < 0 and p.settled and not p.seeking and
     p.timePos < p.partStart - 0.5:
    p.beyond = max(p.timePos, 0)
  if p.beyond >= 0:  # sought outside the saved part, or played to its end
    let t = p.beyond
    p.beyond = -1
    if p.partEnd > 0: a.goOnline(t, p.stopped)
  a.webHandoff()
  a.recordStep()
  if a.ytSubs != nil and a.ytSubs.poll() and not a.ytSubs.running:
    let j = a.ytSubs
    a.ytSubs = nil
    if j.code == 0:
      a.entry(j.url).subs = j.subs
      a.entry(j.url).subsDone = true
      a.saved.save()
      a.styleSaved(j.url)

proc dropSaved(a: App, urls: seq[string]) =
  ## Deletes links' saved files (Options > Playback > Media Cache); one playing from
  ## them goes on streaming.
  let p = a.player
  if a.recUrl.len > 0 and a.recUrl.linkKey in urls: a.recordEnd()
  if p.partEnd > 0 and p.path.linkKey in urls: a.goOnline(p.posNow, p.stopped)
  a.saved.drop(urls)

proc refreshWebInfo(a: App) =
  a.webInfoAt = now()
  let (free, total) = diskSpace()
  a.optionsDlg.web = WebInfo(dir: saveDir(), used: usedBytes(), free: free, total: total,
                             items: a.saved.items)

proc showOverlay(a: App, o: Overlay) =
  a.menus.close()
  if o == ovProperties:
    if not a.player.loaded: return
    a.gatherProperties()
  if o == ovOptions and a.overlay != ovOptions:
    a.cfgBefore = a.cfg
    a.ensureOptionsWindow()
    a.optionsDlg.opened(a.optUi)
    a.refreshWebInfo()
    a.showDialog(a.optWin, OptionsSize)
  a.overlay = o

# --- menu tree --------------------------------------------------------------

proc bindAct[T](f: proc (x: T), x: T): proc () =
  ## Binds a value to an action. Closures made directly in a loop would share
  ## the loop's variables; building them here gives each item its own copy.
  result = proc () = f(x)

# --- library ------------------------------------------------------------------

proc setLibraryShown(a: App, shown: bool) =
  ## Shows or hides the Library panel: under the playlist when that's shown
  ## (the two share its column, the window keeps its size), else as the
  ## column itself, growing or shrinking the window by its width.
  if a.cfg.showLibrary == shown: return
  a.cfg.showLibrary = shown
  if shown: a.library.activate()
  else:
    a.libFocused = false
    a.libArrows = false
    a.libCatKeys = false
    if a.ui.focusId == "lib-search": a.ui.focusId = ""
  if not a.cfg.showPlaylist:
    let w = int32(a.playlistWidth)
    a.resizeKeepingVideo(ivec2(if shown: w else: -w, 0))

proc openLibrarySearch(a: App) =
  ## Shows the Library panel (when it's hidden) with its search field taking
  ## the keyboard, its text selected.
  a.setLibraryShown(true)
  a.libFocused = true
  a.libArrows = false
  a.libCatKeys = false
  a.ui.focusId = "lib-search"
  a.ui.focusFresh = true
  a.dirtyUntil = max(a.dirtyUntil, now() + 0.1)

proc libraryIndexOf(a: App, name: string): int =
  ## The library of that name, -1 for none (All).
  for i, l in a.cfg.libraries:
    if l.name == name: return i
  -1

proc libraryRows(a: App, baseKey: string): seq[int32] =
  ## The files the panel lists: the library shown (or All, every library not
  ## hidden), or those the search's within: tags pick, without those its
  ## exclude: tags pick, matching the rest of the search (its in: folders
  ## included), sorted. The sorted
  ## libraries are kept while only the rest of the search changes (typing
  ## only filters them, which keeps their order).
  let ix = a.library
  let libs = a.cfg.libraries
  let q = parseQuery(a.cfg.librarySearch)
  let key = baseKey & "\n" & $q.within & $q.excludes & $q.hidden & $q.folders.len
  if key == a.libBaseKey:
    result = a.libBase
    ix.filterRows(result, q)
    return
  var pick: seq[int]
  if q.within.len > 0:
    for v in q.within:
      for i in libraryNamed(libs, v, q.hidden):
        if i notin pick: pick.add i
  else:
    let shown = a.libraryIndexOf(a.cfg.libraryShown)
    if shown >= 0: pick = @[shown]
    else:
      for i, l in libs:
        if not l.hidden or q.hidden: pick.add i
  var mark = newSeq[bool](ix.files.len)
  for i in pick:
    for id in ix.members(libs[i]): mark[id] = true
  for v in q.excludes:
    for i in libraryNamed(libs, v, true):
      for id in ix.members(libs[i]): mark[id] = false
  # A folder of the library listed, picked in its tree (the search's only
  # in: tag names it): what's in it and below, wherever else folders of
  # the same names are.
  let folder = a.cfg.libraryFolder
  let inFolder = folder.len > 0 and pick == @[a.libraryIndexOf(a.cfg.libraryShown)] and
    q.folders.len == 1
  for id in 0 ..< ix.files.len:
    if mark[id] and (not inFolder or ix.files[id].path.under(folder)): result.add int32(id)
  let sortKey = try: parseEnum[PlaylistField](a.cfg.librarySort) except ValueError: pfName
  ix.sortRows(result, sortKey, a.cfg.librarySortDescending)
  a.libBase = result
  a.libBaseKey = key
  ix.filterRows(result, q)

proc foldOpen(f: FoldAnim): float32 =
  ## How far it's open, eased (fast, then settling): 0 closed, 1 open.
  let k = clamp((now() - f.start) / FoldTime, 0, 1)
  let e = 1 - (1 - k) * (1 - k) * (1 - k)
  float32(if f.opening: e else: 1 - e)

proc folding(f: FoldAnim): bool = f.key.len > 0 and now() - f.start < FoldTime

proc foldArrow(open: float32): string =
  ## The arrow of a folder that far open: turned from right to down.
  "fold" & $int(round(clamp(open, 0, 1) * float32(FoldFrames - 1)))

proc rowY(m: FoldMap, i: int, rowH: float32): float32 =
  ## Row i's top in the list.
  if m.at >= 0 and i > m.last: (i.float32 - (1 - m.open) * float32(m.last - m.at)) * rowH
  else: i.float32 * rowH

proc folded(m: FoldMap, i: int): bool = m.at >= 0 and i > m.at and i <= m.last

proc foldBottom(m: FoldMap, rowH: float32): float32 =
  ## Where the rows unfolding stop showing.
  (m.at + 1).float32 * rowH + m.open * float32(m.last - m.at) * rowH

proc rowAt(m: FoldMap, y, rowH: float32): int =
  ## The row at y in the list (rows unfolding past its edge not counted).
  if m.at < 0 or y < m.foldBottom(rowH): int(y / rowH)
  else: int(y / rowH + (1 - m.open) * float32(m.last - m.at))

proc startFold(a: App, f: var FoldAnim, key: string, opening: bool) =
  f = FoldAnim(key: key, opening: opening, start: now())
  a.dirtyUntil = max(a.dirtyUntil, now() + FoldTime + 0.05)

proc buildLibraryView(a: App) =
  ## The rows to draw: the files, under a header per folder when grouped, a
  ## collapsed folder showing its header alone. The selection keeps the files
  ## still shown.
  let ix = a.library
  if a.libGroups.len > 0:
    let collapsed = a.cfg.libraryCollapsed.toHashSet
    a.libView = newSeqOfCap[int32](a.libRows.len + a.libGroups.len)
    var k = 0
    for g, grp in a.libGroups:
      a.libView.add int32(-(g + 1))
      # A folder closing keeps its rows until it has.
      if grp.label notin collapsed or grp.label == a.libFoldFiles.key:
        a.libView.add a.libRows[k ..< k + grp.count]
      k += grp.count
  else: a.libView = a.libRows
  if a.libSel.len > 0:
    var keep = initHashSet[string]()
    for id in a.libView:
      if id >= 0 and ix.files[id].path in a.libSel: keep.incl ix.files[id].path
    a.libSel = keep

proc libGroupCollapsed(a: App, label: string): bool = label in a.cfg.libraryCollapsed

proc libToggleGroup(a: App, label: string, deep = false) =
  ## Collapses a folder's group, or expands it again; deep, its subfolders'
  ## groups too (those listed collapsing, all expanding).
  let i = a.cfg.libraryCollapsed.find(label)
  if i >= 0: a.cfg.libraryCollapsed.delete(i)
  else: a.cfg.libraryCollapsed.add label
  if deep:
    let sub = label & " / "
    if i >= 0: a.cfg.libraryCollapsed.keepItIf(not it.startsWith(sub))
    else:
      for g in a.libGroups:
        if g.label.startsWith(sub) and g.label notin a.cfg.libraryCollapsed:
          a.cfg.libraryCollapsed.add g.label
  a.startFold(a.libFoldFiles, label, i >= 0)
  a.buildLibraryView()
  a.cfg.save()

proc libCollapseAll(a: App, collapse: bool) =
  ## Collapses every group listed, or expands every group (listed or not).
  if collapse:
    let had = a.cfg.libraryCollapsed.toHashSet
    for g in a.libGroups:
      if g.label notin had: a.cfg.libraryCollapsed.add g.label
  else: a.cfg.libraryCollapsed.setLen 0
  a.libFoldFiles.key = ""
  a.buildLibraryView()
  a.cfg.save()

proc libSelectShown(a: App) =
  ## Selects every file shown (not those of collapsed folders).
  a.libSel.clear()
  for id in a.libView:
    if id >= 0: a.libSel.incl a.library.files[id].path

proc refreshLibraryTrees(a: App)

proc libFolderTag(a: App, lib, folder: string): string =
  ## How the search's in: tag names a folder of the library lib ("" for none).
  if folder.len == 0 or lib.len == 0: return ""
  a.refreshLibraryTrees()
  a.libTrees.getOrDefault(lib).folderTag(folder)

proc libShow(a: App, name: string, folder = "") =
  ## Lists the library name ("" for All), or its folder, the search's first
  ## within: tag (and first in: tag) naming it (withScope).
  if a.cfg.libraryShown != name:
    a.libScroll = 0
    a.cfg.libraryFolder = ""
  a.cfg.libraryShown = name
  a.cfg.librarySearch = withScope(a.cfg.librarySearch, name, a.libFolderTag(name, folder))
  a.libSearchSeen = a.cfg.librarySearch
  a.libSearchSynced = true

proc libPick(a: App, name: string, folder = "") =
  ## A library (or a folder of its tree) picked in the libraries' column (a
  ## click, the arrow keys): listed, the search's first within: and in:
  ## tags naming it again if they were changed.
  let folder = if name.len > 0: folder else: ""
  let q = parseQuery(a.cfg.librarySearch)
  let inTag = folderValue(a.libFolderTag(name, folder))
  if a.cfg.libraryShown != name or a.cfg.libraryFolder != folder or
      (if name.len > 0: q.within.len == 0 or q.within[0] != unicode.toLower(name)
       else: q.within.len > 0) or
      (if folder.len > 0: q.folders.len == 0 or q.folders[0] != inTag
       else: q.folders.len > 0):
    a.libShow(name, folder)
    if a.cfg.libraryFolder != folder: a.libScroll = 0
    a.cfg.libraryFolder = folder
    a.cfg.save()

proc libColumnNames(a: App): seq[string] =
  ## The libraries' column, top to bottom: "" for All, then the libraries
  ## not hidden (all of them with Show Hidden Libraries, and the one listed).
  result = @[""]
  for l in a.cfg.libraries:
    if not l.hidden or a.cfg.libraryShowHidden or l.name == a.cfg.libraryShown: result.add l.name

proc startLibRename(a: App) =
  ## F2 in the libraries' column: the name of the library listed typed over
  ## in its row (All has none to change).
  let name = a.cfg.libraryShown
  if name.len == 0 or a.libraryIndexOf(name) < 0: return
  a.libRename = name
  a.libRenameText = name
  a.libCatReveal = true
  a.ui.focusId = "lib-rename"
  a.ui.focusFresh = true
  a.dirtyUntil = max(a.dirtyUntil, now() + 0.1)

proc endLibRename(a: App) =
  ## Takes the name typed for the library being renamed, as Options >
  ## Libraries does: the search's within: and exclude: tags follow. A name that
  ## can't be used says why and, unless a click went elsewhere, typing goes on.
  let i = a.libraryIndexOf(a.libRename)
  let old = a.libRename
  let name = a.libRenameText.strip
  if i >= 0 and name != old:
    let why = validLibraryName(a.cfg.libraries, name, i)
    if why.len > 0:
      a.osd(why)
      if not a.window.buttonPressed[MouseLeft]:
        a.ui.focusId = "lib-rename"
        return
      a.libRename = ""
      return
    if a.cfg.libraryShown == old: a.cfg.libraryShown = name
    a.cfg.librarySearch = renamedInSearch(a.cfg.librarySearch, old, name)
    a.cfg.libraryExpanded = renamedInTree(a.cfg.libraryExpanded, old, name)
    a.libSearchSeen = a.cfg.librarySearch
    a.cfg.libraries[i].name = name
    a.cfg.save()
  a.libRename = ""

proc libScopeOnly(a: App): string =
  ## The search naming only the library (and folder) listed.
  withScope("", a.cfg.libraryShown, a.libFolderTag(a.cfg.libraryShown, a.cfg.libraryFolder))

proc libSearchIsLibraryOnly(a: App): bool =
  ## Whether the search is only the within: (and in:) tag of the library
  ## (and folder) listed, or empty for All: what clearing it leaves first.
  const Trim = Whitespace + {','}
  a.cfg.librarySearch.strip(chars = Trim) == a.libScopeOnly.strip(chars = Trim)

proc clearLibrarySearch(a: App) =
  ## Clears the Library's search a step at a time (Escape, the clear
  ## button): to the within: (and in:) tag of the library (and folder)
  ## listed, then to nothing, which lists All. The caret ends after what's left.
  if a.cfg.librarySearch.len == 0: return
  if a.libSearchIsLibraryOnly: a.libShow("")
  else: a.cfg.librarySearch = a.libScopeOnly
  a.libSuggestOff = true  # not straight back after the scope tags' comma
  a.libSuggest = 0
  a.libScroll = 0
  a.cfg.save()
  a.dirtyUntil = max(a.dirtyUntil, now() + 0.1)

proc libRevealFolder(a: App, lib, folder: string)

proc syncLibraryShown(a: App) =
  ## The library listed follows the search's within: tag: one naming a
  ## library lists it, none lists All; the folder picked follows its first
  ## in: tag: the folder of the library listed it names, else none. A
  ## library or folder listed without a tag (as older versions left them)
  ## gets one.
  if a.libSearchSynced and a.cfg.librarySearch == a.libSearchSeen: return
  var q = parseQuery(a.cfg.librarySearch)
  var retry = false  # the folders aren't known yet (at launch): again next frame
  if q.within.len == 0:
    if not a.libSearchSynced and a.cfg.libraryShown.len > 0:
      a.cfg.librarySearch = withScope(a.cfg.librarySearch, a.cfg.libraryShown,
        a.libFolderTag(a.cfg.libraryShown, a.cfg.libraryFolder))
      q = parseQuery(a.cfg.librarySearch)
    else: a.cfg.libraryShown = ""
  elif q.within.len == 1:
    for l in a.cfg.libraries:
      if unicode.toLower(l.name) == q.within[0] and a.cfg.libraryShown != l.name:
        a.cfg.libraryShown = l.name
        a.cfg.libraryFolder = ""
  if a.cfg.libraryShown.len == 0: a.cfg.libraryFolder = ""
  elif q.folders.len == 0:
    if not a.libSearchSynced and a.cfg.libraryFolder.len > 0:
      a.cfg.librarySearch = withScope(a.cfg.librarySearch, a.cfg.libraryShown,
        a.libFolderTag(a.cfg.libraryShown, a.cfg.libraryFolder))
    else: a.cfg.libraryFolder = ""
  else:
    # Kept while the tag names it (its names end with the tag's, which
    # needs no tree: at launch the index may not be read yet).
    let v = q.folders[0]
    let f = a.cfg.libraryFolder
    let kept = f.len > 0 and (if v.isAbsolute: f == v
                              else: ("/" & folderValue(f) & "/").endsWith("/" & v & "/"))
    if not kept:
      # The folder it names, else the only one whose names end with it
      # (in:Album 1 for Artist/Album 1).
      a.cfg.libraryFolder = ""
      a.refreshLibraryTrees()
      let t = a.libTrees.getOrDefault(a.cfg.libraryShown)
      var ends: seq[string]
      for d in t.allFolders:
        let tag = if v.isAbsolute: d else: folderValue(t.folderTag(d))
        if tag == v:
          a.cfg.libraryFolder = d
          break
        if not v.isAbsolute and ("/" & tag).endsWith("/" & v): ends.add d
      if a.cfg.libraryFolder.len == 0 and ends.len == 1: a.cfg.libraryFolder = ends[0]
      if a.cfg.libraryFolder.len > 0: a.libRevealFolder(a.cfg.libraryShown, a.cfg.libraryFolder)
      retry = a.cfg.libraryFolder.len == 0 and t.tops.len == 0
  a.libSearchSeen = if retry: "" else: a.cfg.librarySearch
  a.libSearchSynced = true

proc refreshLibraryRows(a: App, force = false) =
  ## Makes the list again when what it's made from changed: at once for
  ## the search, the library shown, the sorting or files gone; while files
  ## and tags pour in, now and then (less often while something plays).
  a.syncLibraryShown()
  let ix = a.library
  let base = &"{a.cfg.libraryShown}\n{a.cfg.libraryFolder}\n{a.cfg.librarySort}\n{a.cfg.libraryGroupFolders}\n" &
    &"{a.cfg.librarySortDescending}\n{ix.dropGen}\n{a.cfg.libraries.len}\n" &
    a.cfg.libraries.mapIt(it.name & "|" & $it.hidden & "|" & $it.kind & "|" & it.paths.join("|") &
      "|" & it.exts.join(",")).join("\n")
  let settled = a.cfg.librarySearch & "\n" & base
  let moving = &"{ix.gen}/{ix.metaGen}"
  let now = now()
  let wait = if a.player.loaded and not a.player.stopped: 1.5 else: 0.4
  if not force and settled == a.libRowsKey and
     (moving == a.libRowsMoving or now - a.libRowsAt < wait):
    return
  a.libRowsKey = settled
  a.libRowsMoving = moving
  a.libRowsAt = now
  a.libRowsDrop = ix.dropGen
  a.libRows = a.libraryRows(base & "\n" & moving)
  a.libDurSeconds = not a.libRows.anyIt(ix.files[it].duration > 60)
  a.libGroups.setLen 0
  if a.cfg.libraryGroupFolders and a.libRows.len > 0: a.libGroups = ix.groupRows(a.libRows)
  a.buildLibraryView()

proc refreshLibraryTrees(a: App) =
  ## Makes the libraries' folder trees again when the libraries or the
  ## index changed: at once for files gone, now and then while files pour in.
  let ix = a.library
  let settled = $ix.dropGen & "\n" & a.cfg.libraries.mapIt(it.name & "|" & $it.kind & "|" &
    it.paths.join("|") & "|" & it.exts.join(",")).join("\n")
  let moving = $ix.gen
  let t = now()
  let wait = if a.player.loaded and not a.player.stopped: 1.5 else: 0.4
  if settled == a.libTreesKey and (moving == a.libTreesMoving or t - a.libTreesAt < wait): return
  a.libTreesKey = settled
  a.libTreesMoving = moving
  a.libTreesAt = t
  a.libTrees.clear()
  for l in a.cfg.libraries: a.libTrees[l.name] = ix.folderTree(l)

proc libNodeKey(lib, folder: string): string = lib & "\n" & folder

proc libExpanded(a: App, lib, folder: string): bool =
  libNodeKey(lib, folder) in a.cfg.libraryExpanded

proc libTreeRows(a: App, drawn = false): seq[LibNode] =
  ## The libraries' column, top to bottom: All, then each library shown
  ## (libColumnNames) with its expanded folders under it; drawn, a folder
  ## closing with its folders still under it.
  a.refreshLibraryTrees()
  let closing = if drawn and a.libFoldTree.folding and not a.libFoldTree.opening: a.libFoldTree.key
                else: ""
  for name in a.libColumnNames:
    if name.len == 0:
      result.add LibNode()
      continue
    let t = a.libTrees.getOrDefault(name)
    var stack = @[("", 0)]
    while stack.len > 0:
      let (f, d) = stack.pop
      let kids = t.children(f)
      let open = kids.len > 0 and a.libExpanded(name, f)
      result.add LibNode(lib: name, folder: f, depth: d, kids: kids.len > 0, open: open)
      if open or (kids.len > 0 and libNodeKey(name, f) == closing):
        for j in countdown(kids.high, 0): stack.add (kids[j], d + 1)

proc libNodeIndex(a: App, nodes: seq[LibNode]): int =
  ## The row of the library or folder listed, -1 when it isn't in view.
  for i, n in nodes:
    if n.lib == a.cfg.libraryShown and n.folder == a.cfg.libraryFolder: return i
  -1

proc libSetExpanded(a: App, lib, folder: string, open: bool, deep = false) =
  ## Expands a library or folder of the tree, or collapses it: a folder
  ## listed inside it is then left for it, as it's hidden. Deep, every
  ## folder under it holding folders too.
  let key = libNodeKey(lib, folder)
  let i = a.cfg.libraryExpanded.find(key)
  var under: seq[string]  # deep: the keys of the folders under it holding folders
  if deep:
    let t = a.libTrees.getOrDefault(lib)
    var stack = t.children(folder)
    while stack.len > 0:
      let f = stack.pop
      let kids = t.children(f)
      if kids.len > 0:
        under.add libNodeKey(lib, f)
        stack.add kids
  if open == (i >= 0) and under.allIt((it in a.cfg.libraryExpanded) == open): return
  if open != (i >= 0): a.startFold(a.libFoldTree, key, open)
  if open:
    for k in @[key] & under:
      if k notin a.cfg.libraryExpanded: a.cfg.libraryExpanded.add k
  else:
    let gone = (@[key] & under).toHashSet
    a.cfg.libraryExpanded.keepItIf(it notin gone)
    let f = a.cfg.libraryFolder
    if a.cfg.libraryShown == lib and f.len > 0 and f != folder and (folder.len == 0 or f.under(folder)):
      a.libPick(lib, folder)
      a.libCatReveal = true
  a.cfg.save()

proc libCrumbs(label, dir: string): seq[tuple[name, folder: string]] =
  ## A folder header's breadcrumbs: its label's parts ("Music / Album"),
  ## each with the folder it names, dir's last.
  let parts = label.split(" / ")
  var folders = newSeq[string](parts.len)
  var d = dir
  for k in countdown(parts.high, 0):
    folders[k] = d
    d = d.parentDir
  for k, p in parts: result.add (p, folders[k])

proc libCrumbCurrent(a: App, folder: string): bool =
  ## Whether a breadcrumb names the folder picked in the libraries' column
  ## (a library picked: its listed folders).
  if a.cfg.libraryFolder.len > 0: folder == a.cfg.libraryFolder
  elif a.cfg.libraryShown.len > 0: folder in a.libTrees.getOrDefault(a.cfg.libraryShown).tops
  else: false

proc libGoToFolder(a: App, folder: string) =
  ## A breadcrumb clicked: its folder picked in the libraries' column (in the
  ## library listed, else the first library showing it), the ones holding
  ## it expanded.
  a.refreshLibraryTrees()
  var lib = ""
  let shown = a.cfg.libraryShown
  if shown.len > 0 and folder in a.libTrees.getOrDefault(shown).count: lib = shown
  else:
    for name in a.libColumnNames:
      if name.len > 0 and folder in a.libTrees.getOrDefault(name).count:
        lib = name
        break
  if lib.len == 0: return
  let t = a.libTrees[lib]
  # A library of one folder shows its subfolders straight under its name.
  let node = if t.tops.len == 1 and folder == t.tops[0]: "" else: folder
  a.libRevealFolder(lib, folder)
  a.libPick(lib, node)
  a.cfg.save()

proc libRevealFolder(a: App, lib, folder: string) =
  ## The library lib and the folders of its tree holding folder expanded,
  ## and the libraries' column scrolled to the row picked.
  let t = a.libTrees.getOrDefault(lib)
  let flat = t.tops.len == 1
  var open = @[libNodeKey(lib, "")]
  if not (flat and folder == t.tops[0]) and folder notin t.tops:
    var d = folder.parentDir
    while d.len > 0 and d in t.count and not (flat and d == t.tops[0]):
      open.add libNodeKey(lib, d)
      if d in t.tops: break
      d = d.parentDir
  for k in open:
    if k notin a.cfg.libraryExpanded: a.cfg.libraryExpanded.add k
  a.libCatReveal = true

proc libFolderPaths(a: App, lib, folder: string): seq[string] =
  ## The files a library lists in a folder of it and below, sorted as the
  ## list is.
  let i = a.libraryIndexOf(lib)
  if i < 0: return
  let ix = a.library
  var ids: seq[int32]
  for id in ix.members(a.cfg.libraries[i]):
    if folder.len == 0 or ix.files[id].path.under(folder): ids.add id
  let sortKey = try: parseEnum[PlaylistField](a.cfg.librarySort) except ValueError: pfName
  ix.sortRows(ids, sortKey, a.cfg.librarySortDescending)
  ids.mapIt(ix.files[it].path)

proc libSelectedPaths(a: App): seq[string] =
  ## The selected files, in the list's order.
  for id in a.libRows:
    let p = a.library.files[id].path
    if p in a.libSel: result.add p

proc libDragging(a: App): bool =
  ## Library rows are being dragged out of the press, toward the playlist or
  ## the video frame.
  a.ui.activeId == "librow" and a.libDrag.moved and not a.editLocked

proc libCursorRow(a: App): int =
  ## The row of the file last clicked or moved to, -1 when it's not listed.
  for i, id in a.libView:
    if id >= 0 and a.library.files[id].path == a.libCursor: return i
  -1

proc libFileRow(a: App, row, step: int): int =
  ## The row of a file at row or past it going step (1 or -1), else the other
  ## way; folder headers are skipped. -1 when there's no file.
  let n = a.libView.len
  if n == 0: return -1
  var r = clamp(row, 0, n - 1)
  while r in 0 ..< n and a.libView[r] < 0: r += step
  if r in 0 ..< n: return r
  r = clamp(row, 0, n - 1)
  while r in 0 ..< n and a.libView[r] < 0: r -= step
  if r in 0 ..< n: r else: -1

proc libSelectRow(a: App, row: int, extend = false) =
  ## Selects row alone, or with extend every file from the anchor to it.
  if row notin 0 ..< a.libView.len or a.libView[row] < 0: return
  let path = a.library.files[a.libView[row]].path
  if extend and a.libAnchor.len > 0:
    var from0 = -1
    for i, id in a.libView:
      if id >= 0 and a.library.files[id].path == a.libAnchor: from0 = i
    if from0 >= 0:
      a.libSel.clear()
      for i in min(from0, row) .. max(from0, row):
        if a.libView[i] >= 0: a.libSel.incl a.library.files[a.libView[i]].path
      a.libCursor = path
      a.libReveal = true
      return
  a.libSel = toHashSet([path])
  a.libAnchor = path
  a.libCursor = path
  a.libReveal = true

proc libPlay(a: App, paths: seq[string]) =
  ## Plays files of the library in the Default playlist, as opening them
  ## would. They're files the walk found: nothing checks them again here,
  ## where a share gone silent would hold up the window.
  if paths.len == 0 or a.editLocked: return
  a.showTab(a.scratchTab)
  if a.playlist.len > 0: a.undoPoint("Open " & countLabel(paths.len, "file"))
  a.playlist = paths
  a.bindPlaylist("")
  a.plScroll = 0
  a.selectOnly(-1)
  a.playIndex(0)

proc libAddToPlaylist(a: App, paths: seq[string], at = -1) =
  ## Adds files of the library to the playlist shown, showing the playlist
  ## when it is hidden so the files added can be seen.
  if paths.len == 0 or a.editLocked: return
  a.setPlaylistShown(true)
  let first = a.insertEntries(paths, at)
  if at >= 0:
    a.plSelected = first
    a.plMarks = if paths.len > 1: toSeq(first ..< first + paths.len) else: @[]
  if not a.player.loaded: a.playIndex(first)
  else: a.osd("Added " & countLabel(paths.len, "file") & " to " & a.tabs[a.tabView].name)

proc libPlayNew(a: App, paths: seq[string]) =
  ## Plays files of the library in a player of its own, whatever "Same
  ## player for each media file" says (this one keeps what it plays).
  if paths.len == 0: return
  var env = newStringTable()
  for k, v in envPairs():
    if k != "MMP_SCRIPT": env[k] = v  # a debug script stays with this player
  try:
    startProcess(selfExe(), args = @[NewPlayerArg] & paths, env = env,
      options = {poParentStreams, poDaemon}).close()
    a.osd(if paths.len == 1: "Playing in a new player" else: "Playing " & $paths.len & " files in a new player")
  except OSError as e:
    a.osd("Can't start another player: " & e.msg)
    stderr.writeLine "new player: ", e.msg

proc editLibraries(a: App, name = "", create = false) =
  ## Options > Libraries, with the library of that name selected, or a new
  ## one being named.
  a.showOverlay(ovOptions)
  a.optionsDlg.selectPage(a.optUi, opLibraries)
  if create: a.optionsDlg.createLibrary(a.optUi, a.cfg)
  elif name.len > 0: a.optionsDlg.showLibrary(a.cfg, name)
  a.optWin.activate()

proc setLibraryHidden(a: App, name: string, hidden: bool) =
  let i = a.libraryIndexOf(name)
  if i < 0: return
  a.cfg.libraries[i].hidden = hidden
  if hidden and a.cfg.libraryShown == name and not a.cfg.libraryShowHidden: a.libShow("")
  a.cfg.save()

proc libGroupItems(a: App, m: MenuNode) =
  ## Collapse All Groups and Expand All Groups, for the folders listed.
  let collapsed = a.cfg.libraryCollapsed.toHashSet
  m.item("Collapse All Groups", enabled = a.libGroups.anyIt(it.label notin collapsed),
    action = proc () = a.libCollapseAll(true))
  m.item("Expand All Groups", enabled = a.libGroups.anyIt(it.label in collapsed),
    action = proc () = a.libCollapseAll(false))

proc libReplayGainSub(a: App, m: MenuNode, sel: seq[string])  # below

proc libraryMenu(a: App): MenuNode =
  ## The Library panel's right-click menus: a library's, the blank space
  ## under them, the files', the column headers'.
  let m = newMenuRoot()
  case a.libCtx
  of lcLibrary:
    let name = a.libCtxName
    let i = a.libraryIndexOf(name)
    m.item("Edit...", action = proc () = a.editLibraries(name))
    if i >= 0 and a.cfg.libraries[i].hidden:
      m.item("Show", action = proc () = a.setLibraryHidden(name, false))
    else:
      m.item("Hide", enabled = i >= 0, action = proc () = a.setLibraryHidden(name, true))
    m.sep()
    m.item("Rescan", enabled = a.cfg.libraries.len > 0, action = proc () =
      a.library.activate()
      a.library.rescan())
  of lcFolder:
    let (lib, folder) = (a.libCtxName, a.libCtxFolder)
    m.item("Play", enabled = not a.editLocked, action = proc () = a.libPlay(a.libFolderPaths(lib, folder)))
    m.item("Add to Playlist", enabled = not a.editLocked, action = proc () =
      a.libAddToPlaylist(a.libFolderPaths(lib, folder)))
    m.sep()
    m.item("Play in New Player", action = proc () = a.libPlayNew(a.libFolderPaths(lib, folder)))
    m.sep()
    m.item("Open Folder", action = proc () =
      when defined(windows): a.spawn("explorer.exe", folder)
      else: a.spawn("xdg-open", folder))
    m.item("Copy Path", action = proc () =
      setClipboardString(folder)
      a.osd("Copied the path"))
    m.sep()
    m.item("Rescan", enabled = a.cfg.libraries.len > 0, action = proc () =
      a.library.activate()
      a.library.rescan())
  of lcBlank:
    m.item("Create Library...", action = proc () = a.editLibraries(create = true))
    m.sep()
    m.check("Show Hidden Libraries", checked = a.cfg.libraryShowHidden, action = proc () =
      a.cfg.libraryShowHidden = not a.cfg.libraryShowHidden
      let i = a.libraryIndexOf(a.cfg.libraryShown)
      if not a.cfg.libraryShowHidden and i >= 0 and a.cfg.libraries[i].hidden: a.libShow("")
      a.cfg.save())
  of lcFiles:
    let sel = a.libSelectedPaths
    let one = if sel.len == 1: sel[0] else: ""
    a.forgetTimeItem(m, sel)
    m.item("Play", "Enter", enabled = sel.len > 0 and not a.editLocked, action = proc () = a.libPlay(sel))
    m.item("Add to Playlist", enabled = sel.len > 0 and not a.editLocked, action = proc () =
      a.libAddToPlaylist(sel))
    m.sep()
    m.item("Play in New Player", "Shift+Enter", enabled = sel.len > 0, action = proc () =
      a.libPlayNew(sel))
    m.sep()
    m.item("Open Containing Directory", enabled = one.len > 0, action = proc () = a.showInFolder(one))
    m.item("Copy Path", enabled = sel.len > 0, action = proc () =
      setClipboardString(sel.join("\n"))
      a.osd(if sel.len == 1: "Copied the path" else: "Copied " & $sel.len & " paths"))
    if sel.len > 0: a.libReplayGainSub(m, sel)
    m.sep()
    m.item("Select All", "Ctrl+A", enabled = a.libView.anyIt(it >= 0), action = proc () =
      a.libSelectShown())
    m.item("Rescan", enabled = a.cfg.libraries.len > 0, action = proc () = a.library.rescan())
    if a.libGroups.len > 0:
      m.sep()
      a.libGroupItems(m)
  of lcHeader:
    # As the playlist's column headers: the columns shown, their widths, and
    # the files grouped by folder.
    if a.libCtxColumn == pfDuration:
      m.check("Show milliseconds", checked = a.cfg.libraryShowMillis, action = proc () =
        a.cfg.libraryShowMillis = not a.cfg.libraryShowMillis
        a.cfg.save())
      m.sep()
    let toggle = proc (f: PlaylistField) =
      toggleColumn(a.cfg.libraryColumnOrder, a.cfg.libraryColumns, f)
      a.cfg.save()
    let shown = a.cfg.libraryColumns
    # In the header's order, a hidden column where it was when last shown.
    for f in columnOrder(a.cfg.libraryColumnOrder, shown):
      # The last column left stays: the header is what brings the others back.
      m.check(PlaylistFields[f].label, checked = f in shown,
        enabled = f notin shown or shown.len > 1, action = bindAct(toggle, f))
    m.sep()
    m.item("Reset column widths", enabled = a.cfg.libraryColumnWidths.len > 0, action = proc () =
      a.cfg.libraryColumnWidths.clear()
      a.cfg.save())
    m.sep()
    m.check("Group by Folder", checked = a.cfg.libraryGroupFolders, action = proc () =
      a.cfg.libraryGroupFolders = not a.cfg.libraryGroupFolders
      a.libReveal = true
      a.cfg.save())
    if a.libGroups.len > 0: a.libGroupItems(m)
  m

proc relabeled(n: MenuNode, label: string): MenuNode =
  ## Same item under another name, sharing its action and children.
  result = MenuNode()
  result[] = n[]
  result.label = label

proc fmtDb(v: float, decimals = 1): string =
  if abs(v) < 0.005: "0 dB"
  else: (if v > 0: "+" else: "") & formatFloat(v, ffDecimal, decimals) & " dB"

proc currentRg(a: App): ReplayGain =
  ## The ReplayGain values of the audio track playing; none known without one.
  ## A .m2c's first (m2c): the ones applied.
  let g = sideGain(a.playingSide)
  if g.rg.known or g.hidden: return g.rg
  for t in a.player.tracks:
    if t.kind == "audio" and t.selected: return t.rg

proc rgButton(a: App): bool =
  ## A local file with sound is open: the controls show the ReplayGain button.
  let p = a.player
  p.loaded and not p.path.contains("://") and p.tracks.anyIt(it.kind == "audio")

proc replayGainItems(a: App, m: MenuNode, rg: ReplayGain, read: bool) =
  ## ReplayGain's menu items. With `read` (the file's tags were read), first
  ## what the file has and the gain it gets, on purple; then the mode, the
  ## gains, clipping and the Options page.
  let c = a.cfg
  if read:
    if rg.known:
      m.item("Track Gain", &"{fmtDb(rg.trackGain, 2)}  (peak {rg.trackPeak:.3f})")
      if rg.albumGain != rg.trackGain or rg.albumPeak != rg.trackPeak:
        m.item("Album Gain", &"{fmtDb(rg.albumGain, 2)}  (peak {rg.albumPeak:.3f})")
      else:
        m.item("Album Gain", "same as track")
      m.item("Applied", if c.replayGain == rgOff: "none (off)"
        else: fmtDb(rg.applied(c.replayGain == rgAlbum, c.replayGainPreamp, c.replayGainNoClip), 2))
    else:
      m.item("No ReplayGain Values", if c.replayGain == rgOff: ""
        else: fmtDb(c.replayGainFallback) & " applied")
    m.markContextual()
    m.sep()
  let setMode = proc (x: ReplayGainMode) =
    a.cfg.replayGain = x
    a.cfg.save()
    a.osd("ReplayGain: " & ["off", "track gain", "album gain"][x.ord])
  for (label, x) in [("Off", rgOff), ("Use Track Gain", rgTrack), ("Use Album Gain", rgAlbum)]:
    m.radio(label, checked = c.replayGain == x, action = bindAct(setMode, x))
  m.sep()
  # A value set in Options between the steps shows on top, picked.
  proc steps(m: MenuNode, label: string, value: float, values: openArray[float],
             pick: proc (v: float)) =
    let s = m.sub(label & ": " & fmtDb(value))
    if value notin values:
      s.radio(fmtDb(value), checked = true)
      s.sep()
    for v in values:
      s.radio(fmtDb(v), checked = value == v, action = bindAct(pick, v))
    s.markListed()
  m.steps("Pre-amp", c.replayGainPreamp, [12.0, 9, 6, 3, 0, -3, -6, -9, -12], proc (v: float) =
    a.cfg.replayGainPreamp = v
    a.cfg.save()
    a.osd("ReplayGain pre-amp: " & fmtDb(v)))
  m.steps("Without ReplayGain", c.replayGainFallback, [6.0, 3, 0, -3, -6, -9, -12], proc (v: float) =
    a.cfg.replayGainFallback = v
    a.cfg.save()
    a.osd("Without ReplayGain: " & fmtDb(v)))
  m.check("Prevent Clipping", checked = c.replayGainNoClip, action = proc () =
    a.cfg.replayGainNoClip = not a.cfg.replayGainNoClip
    a.cfg.save()
    a.osd("Prevent clipping: " & (if a.cfg.replayGainNoClip: "on" else: "off")))
  m.sep()
  m.item("ReplayGain Options...", action = proc () =
    a.showOverlay(ovOptions)
    a.optionsDlg.selectPage(a.optUi, opReplayGain))

proc replayGainMenu(a: App, m: MenuNode) =
  ## The ReplayGain button's menu (also Play > ReplayGain): its items, then
  ## analyzing the open file or removing its values.
  a.replayGainItems(m, a.currentRg, a.rgButton)
  m.sep()
  if a.rgJob.running:
    m.item("Cancel Analysis", action = proc () = a.cancelReplayGain())
  else:
    # The open file's own tags (a sheet's track has none of its own).
    let path = a.player.path
    let ok = a.rgButton and not path.isCueEntry and canWriteGain(path)
    m.item("Analyze and Apply as Track", enabled = ok, action = proc () =
      a.saveReplayGain(rmTrack, @[path]))
    m.item("Remove ReplayGain Values", enabled = ok, action = proc () =
      a.removeReplayGain(@[path]))

proc replayGainSub(a: App, m: MenuNode, files: seq[string], rg: ReplayGain, read: bool) =
  ## A list's ReplayGain submenu (the playlist's, the Library's): the menu
  ## items (rg: the values of the file picked, when `read`), then analyzing
  ## the files selected, each as a track or all as one album, or removing
  ## their values.
  let rgm = m.sub("ReplayGain")
  a.replayGainItems(rgm, rg, read)
  rgm.sep()
  if a.rgJob.running:
    rgm.item("Cancel Analysis", action = proc () = a.cancelReplayGain())
  else:
    # Measured from the audio (ffmpeg decodes it), written with TagLib.
    let ok = files.anyIt(canWriteGain(it))
    let count = if files.len > 1: &" ({files.len} files)" else: ""
    rgm.item("Analyze and Apply as Tracks" & count, enabled = ok, action = proc () =
      a.saveReplayGain(rmTrack, files))
    rgm.item("Analyze and Apply as Album" & count, enabled = ok, action = proc () =
      a.saveReplayGain(rmAlbum, files))
    rgm.item("Remove ReplayGain Values" & count, enabled = ok, action = proc () =
      a.removeReplayGain(files))

proc libReplayGainSub(a: App, m: MenuNode, sel: seq[string]) =
  ## The Library's ReplayGain submenu for its selected files: the values of
  ## the one last clicked (the playing file's as applied, else its tags and
  ## .m2c's as the Library read them).
  let pick = if a.libCursor in a.libSel: a.libCursor else: sel[0]
  let p = a.player
  var rg: ReplayGain
  var read = true
  if p.loaded and p.path == pick: rg = a.currentRg
  elif pick in a.mediaInfo: rg = a.mediaInfo[pick].rg
  else:
    let i = a.library.find(pick)
    read = i >= 0 and a.library.files[i].probed
    if read:
      var info: MediaInfo
      info.retag(a.library.files[i].tags)
      rg = info.rg
  a.replayGainSub(m, sel.filterIt(it.rgTaggable), rg, read)

proc setShield(a: App, on: bool)  # below

proc rlSelection(a: App): string =
  ## The run log text selected by dragging, its rows joined by newlines.
  var (s, e) = (a.rlSelFrom, a.rlSelTo)
  if e < s: swap(s, e)
  if s == e or s[0] >= a.rlRows.len: return
  for r in s[0] .. min(e[0], a.rlRows.len - 1):
    let row = a.rlRows[r]
    let c0 = if r == s[0]: min(s[1], row.len) else: 0
    let c1 = if r == e[0]: min(e[1], row.len) else: row.len
    if r > s[0]: result.add '\n'
    if c1 > c0: result.add row[c0 ..< c1]

proc recentName(a: App, path: string): string =
  ## An Open Recent entry's name: "title [id]" for a link.
  if path.isCueEntry:
    let album = path.cueTrack.sheet.title
    return if album.len > 0: path.fileTitle & " (" & album & ")" else: path.fileTitle
  if path.isSubsongEntry: return path.fileTitle & " (" & path.vgmFile.extractFilename & ")"
  if not path.isWebLink: return path.extractFilename
  var title = a.linkTitles.getOrDefault(path, a.cfg.recentTitles.getOrDefault(path))
  if title.len == 0: title = a.saved.lookup(path).title
  var id = path.youtubeId
  if id.len == 0: id = path.youtubeList
  if title.len == 0: return path
  if id.len == 0: title else: &"{title} [{id}]"

proc buildMenu(a: App): tuple[bar, context: MenuNode] =
  let root = newMenuRoot()
  let p = a.player
  let loaded = p.loaded
  let cfg = addr a.cfg
  let k = proc (act: KeyAction): string = a.cfg.keyText(act)

  # File
  let locked = a.playlistLocked  # synchronized: the master's playlist rules
  let file = root.sub("File")
  file.item("Open File...", k(kaOpenFile), enabled = not locked, action = proc () = a.openFileDialog())
  let recent = file.sub("Open Recent", enabled = a.cfg.recentFiles.len > 0 and not locked)
  let openOne = proc (path: string) = a.openPaths(@[path])
  let removeOne = proc (path: string) =
    a.cfg.removeRecent(path)
    if a.cfg.recentFiles.len == 0: a.menus.close()
  # The menu shows the latest; the command palette's Open Recent all kept.
  let shownRecent = if a.palBuilding: a.cfg.recentFiles.len else: MenuRecent
  for r in a.cfg.recentFiles[0 ..< min(shownRecent, a.cfg.recentFiles.len)]:
    recent.item(a.recentName(r), action = bindAct(openOne, r),
      remove = bindAct(removeOne, r))
  if a.cfg.recentFiles.len > 0:
    recent.sep()
    recent.item("Clear List", action = proc () = a.cfg.clearRecent())
  recent.markListed()
  file.item("Open Directory...", enabled = not locked, action = proc () =
    a.ask(dkOpenDir, "opendir", "Open Directory"))
  file.item("Open From Clipboard", k(kaOpenClipboard), enabled = not locked,
    action = proc () = a.openFromClipboard())
  file.item("Copy to Clipboard", k(kaCopyClipboard), enabled = loaded,
    action = proc () = a.copyToClipboard())
  file.item("Copy YouTube Link at Current Time", k(kaCopyTimeLink),
    enabled = loaded and a.playingEntry.youtubeId.len > 0, action = proc () = a.copyTimeLink())
  if a.saveJob.running:
    file.item("Cancel Saving", action = proc () = a.cancelSave())
  else:
    file.item("Save...", k(kaSave), enabled = loaded, action = proc () = a.saveMedia())
  file.item("Close", k(kaClose), enabled = loaded and not locked, action = proc () = a.closeFile())
  file.sep()
  file.item("Save Screenshot...", k(kaScreenshot), enabled = loaded and p.hasVideo,
    action = proc () = a.screenshot())
  file.sep()
  let loadTrack = file.sub("Load Track From File", enabled = loaded)
  loadTrack.item("Subtitle File...", k(kaLoadSubtitle), action = proc () =
    a.ask(dkOpenFile, "subtitle", "Load Subtitle", exts = @SubtitleExtensions,
      filterName = "Subtitles"))
  loadTrack.item("Audio File...", k(kaLoadAudio), action = proc () =
    a.ask(dkOpenFile, "audio", "Load Audio Track", exts = @MediaExtensions,
      filterName = "Audio files"))
  file.sep()
  file.item("Properties", k(kaProperties), enabled = loaded, action = proc () = a.showOverlay(ovProperties))
  file.sep()
  # The controls bar's Shield button: files opened elsewhere start a new player.
  file.check("Shield From Files Opened Elsewhere", checked = a.shielded,
    action = proc () = a.setShield(not a.shielded))
  file.sep()
  file.item("Exit", k(kaExit), action = proc () = a.window.closeRequested = true)
  let exitItem = file.children[^1]

  # View
  let view = root.sub("View")
  view.check("Compact Mode", k(kaCompact), cfg.compactMode, action = proc () =
    a.setCompact(not a.cfg.compactMode))
  view.check("Seek Bar", k(kaSeekBar), cfg.showSeekBar, action = proc () =
    a.cfg.showSeekBar = not a.cfg.showSeekBar
    a.resizeKeepingVideo(ivec2(0, int32(if a.cfg.showSeekBar: a.seekBarH else: -a.seekBarH))))
  view.check("Controls", k(kaControls), cfg.showControls, action = proc () =
    a.cfg.showControls = not a.cfg.showControls
    a.resizeKeepingVideo(ivec2(0, int32(if a.cfg.showControls: ControlsHeight else: -ControlsHeight))))
  view.check("Status", k(kaStatus), cfg.showStatus, action = proc () =
    a.cfg.showStatus = not a.cfg.showStatus
    a.resizeKeepingVideo(ivec2(0, int32(if a.cfg.showStatus: StatusHeight else: -StatusHeight))))
  view.check("Playlist", k(kaPlaylist), cfg.showPlaylist, action = proc () =
    a.setPlaylistShown(not a.cfg.showPlaylist))
  view.check("Library", k(kaLibrary), cfg.showLibrary, action = proc () =
    a.setLibraryShown(not a.cfg.showLibrary))
  view.check("Subtitle Editor", k(kaSubEditor), cfg.showSubEditor, action = proc () =
    a.setSubEditorShown(not a.cfg.showSubEditor))
  view.check("Run Log", k(kaRunLog), cfg.showRunLog, action = proc () =
    a.setRunLogShown(not a.cfg.showRunLog))
  view.sep()
  view.check("Show OSD", k(kaShowOsd), cfg.showOsd, action = proc () =
    a.cfg.showOsd = not a.cfg.showOsd
    a.syncSettings())
  view.check("Full Screen", k(kaFullScreen), a.fullscreen, action = proc () =
    a.setFullscreen(not a.fullscreen))
  let fullScreen = view.children[^1]

  let grab = view.sub("Pan, Rotate && Zoom".replace("&&", "&"))
  # On the tracker chart they pan and zoom it instead of the (absent) video.
  grab.item("Center", k(kaCenter), action = proc () =
    if a.chartShown:
      a.chart.pan = vec2(0, 0); a.osd("Pan: center"); return
    a.xf.pan = vec2(0, 0); a.xfChanged("Pan: center"))
  for (label, key, d) in [("Move Up", kaMoveUp, vec2(0, -1)), ("Move Down", kaMoveDown, vec2(0, 1)),
                          ("Move Left", kaMoveLeft, vec2(-1, 0)), ("Move Right", kaMoveRight, vec2(1, 0))]:
    grab.item(label, k(key), action = bindAct(proc (dir: Vec2) =
      if a.chartShown:
        a.chart.pan += dir * a.cfg.panStep.float32
        a.osd("Pan"); return
      a.xf.pan += dir * a.cfg.panStep.float32
      a.xfChanged(&"Pan: {int(a.xf.pan.x)}, {int(a.xf.pan.y)}"), d))
  grab.sep()
  grab.item("0 Degrees", k(kaRotate0), action = proc () =
    a.xf.rotation = 0; a.xfChanged("Rotation: 0°"))
  grab.item("Rotate Clockwise", k(kaRotateCw), action = proc () =
    a.xf.rotation = floorMod(a.xf.rotation + a.cfg.rotateStep.float32, 360)
    a.xfChanged(&"Rotation: {a.xf.rotation:g}°"))
  grab.item("Rotate Counter-clockwise", k(kaRotateCcw), action = proc () =
    a.xf.rotation = floorMod(a.xf.rotation - a.cfg.rotateStep.float32, 360)
    a.xfChanged(&"Rotation: {a.xf.rotation:g}°"))
  grab.sep()
  grab.item("Restore Size", k(kaRestoreSize), action = proc () =
    if a.chartShown:
      a.chart.resetView(); a.osd("Zoom: fit"); return
    a.xf.zoom = 1; a.xf.scaleX = 1; a.xf.scaleY = 1; a.xfChanged("Size: 100%"))
  let step = a.cfg.sizeStep.float32 / 100
  for (label, key, which, d) in [
      ("Increase Size", kaSizeUp, 0, 1'f32), ("Decrease Size", kaSizeDown, 0, -1'f32),
      ("Increase Width", kaWidthUp, 1, 1'f32), ("Decrease Width", kaWidthDown, 1, -1'f32),
      ("Increase Height", kaHeightUp, 2, 1'f32), ("Decrease Height", kaHeightDown, 2, -1'f32)]:
    grab.item(label, k(key), action = bindAct(proc (wd: (int, float32)) =
      let (w, dd) = wd
      if a.chartShown and w == 0:
        let msg = a.chart.zoomBy(int(dd))
        if msg.len > 0: a.osd(msg)
        return
      case w
      of 0:
        a.xf.zoom = max(0.05, a.xf.zoom + dd * step)
        a.xfChanged(&"Size: {int(round(a.xf.zoom * 100))}%")
      of 1:
        a.xf.scaleX = max(0.05, a.xf.scaleX + dd * step)
        a.xfChanged(&"Width: {int(round(a.xf.scaleX * 100))}%")
      else:
        a.xf.scaleY = max(0.05, a.xf.scaleY + dd * step)
        a.xfChanged(&"Height: {int(round(a.xf.scaleY * 100))}%"), (which, d)))
  grab.sep()
  grab.item("Reset", k(kaPanReset), action = proc () =
    if a.chartShown:
      a.chart.resetView(); a.osd("Reset"); return
    a.xf = VideoTransform(); a.xfChanged("Reset"))

  let frame = view.sub("Video Frame")
  for (label, mode) in [("Half Size", fmHalf), ("Normal Size", fmFull), ("Double Size", fmDouble),
                        ("Stretch To Window", fmStretch), ("Fit", fmFit)]:
    frame.radio(label, "", cfg.frameMode == mode, action = bindAct(proc (m: FrameMode) =
      a.cfg.frameMode = m; a.hintsKey = "", mode))
  frame.sep()
  let ar = frame.sub("Aspect Ratio")
  for (label, value) in [("Original", ""), ("4:3", "4:3"), ("5:4", "5:4"),
                         ("16:9", "16:9"), ("16:10", "16:10")]:
    ar.radio(label, "", cfg.aspectOverride == value, action = bindAct(proc (v: string) =
      a.cfg.aspectOverride = v
      a.hintsKey = ""
      a.fitPending = true, value))
  frame.check("Preserve Aspect Ratio", "", cfg.preserveAspect, action = proc () =
    a.cfg.preserveAspect = not a.cfg.preserveAspect; a.hintsKey = "")
  view.sep()
  let ontop = view.sub("On Top")
  for (label, mode) in [("Default", otDefault), ("Always", otAlways),
                        ("While Playing", otWhilePlaying),
                        ("While Playing Video", otWhilePlayingVideo)]:
    ontop.radio(label, "", cfg.onTop == mode,
      action = bindAct(proc (m: OnTopMode) = a.cfg.onTop = m, mode))
  view.item("Options...", k(kaOptions), action = proc () = a.showOverlay(ovOptions))
  let options = view.children[^1]

  # Play
  let play = root.sub("Play")
  play.item(if p.playing or a.padRunning: "Pause" else: "Play", k(kaPlayPause),
    enabled = loaded or a.cfg.recentFiles.len > 0,
    action = proc () = a.playPause())
  play.item("Stop", k(kaStop), enabled = loaded, action = proc () = a.stop())
  let (playPause, stop) = (play.children[0], play.children[1])
  let samples = a.stepsSamples
  let sampleCount = max(cfg.sampleStep, 1)
  let (sampleFwd, sampleBack) =
    if sampleCount == 1: ("Next Sample", "Previous Sample")
    else:
      let n = insertSep($sampleCount, ',')
      (&"Forward {n} Samples", &"Back {n} Samples")
  play.item(if samples: sampleFwd else: "Frame Forward", k(kaFrameForward), enabled = loaded,
    action = proc () = a.frameStep(true))
  play.item(if samples: sampleBack else: "Frame Back", k(kaFrameBack), enabled = loaded,
    action = proc () = a.frameStep(false))
  play.item(&"Fast-Forward (+{a.cfg.rateStep:g}x)", k(kaFaster), enabled = loaded,
    action = proc () = a.changeRate(1))
  play.item(&"Slow Down (-{a.cfg.rateStep:g}x)", k(kaSlower), enabled = loaded,
    action = proc () = a.changeRate(-1))
  play.item("Jump To...", k(kaJumpTo), enabled = loaded, action = proc () = a.showJumpTo())
  let rep = play.sub("Repeat")
  rep.check("Enabled", k(kaRepeatForever), cfg.repeatForever, action = proc () =
    a.toggleRepeat())
  rep.check("Ping-Pong", k(kaRepeatPingPong), cfg.repeatPingPong, action = proc () =
    a.cfg.repeatPingPong = not a.cfg.repeatPingPong; a.applyLoop(); a.applyAbLoop()
    if a.cfg.repeatForever: a.repeatOsd())
  rep.sep()
  rep.radio("File", "", cfg.repeatMode == rmFile, action = proc () =
    a.cfg.repeatMode = rmFile; a.applyLoop()
    if a.cfg.repeatForever: a.repeatOsd())
  rep.radio("Playlist", "", cfg.repeatMode == rmPlaylist, action = proc () =
    a.cfg.repeatMode = rmPlaylist; a.applyLoop()
    if a.cfg.repeatForever: a.repeatOsd())
  rep.sep()
  rep.check("Loop A-B", "", a.abLoop and a.loopReady, enabled = loaded and a.loopReady,
    action = proc () =
      a.abLoop = not a.abLoop; a.applyAbLoop())
  play.sep()
  var trackMenus: seq[MenuNode]
  let selectTrack = proc (pt: (string, int)) = a.setTrack(pt[0], pt[1])
  let selectLang = proc (lang: string) =
    a.pickLang(a.player.path, lang)
  for (title, kind, prop) in [("Audio Track", "audio", "aid"),
                              ("Subtitle Track", "sub", "sid"),
                              ("Video Track", "video", "vid")]:
    # Always Disable is there with nothing open too.
    let m = play.sub(title, enabled = loaded or kind == "video")
    trackMenus.add m
    # A link's languages stand for its one audio track: it comes in one at a
    # time. Audio loaded from a file is listed still.
    let langs = if kind == "audio" and p.path.isWebLink: audioLanguages(a.qualitiesOf(p.path).audio)
                else: @[]
    let dubbed = langs.len > 1
    let opening = dubbed and not p.tracks.anyIt(it.kind == "audio")  # in another one, perhaps
    m.radio("None", "", loaded and p.selectedTrack(kind) == 0 and not opening,
      enabled = loaded, action = bindAct(selectTrack, (prop, 0)))
    if dubbed:
      let lang = a.audioRows(p.path)[0].lang
      let heard = opening or p.tracks.anyIt(it.kind == "audio" and it.selected and not it.loadedFile)
      for l in langs:
        m.radio(if l.langName.len > 0: l.langName else: "Unknown", "", heard and l.lang == lang,
          action = bindAct(selectLang, l.lang))
    for t in p.tracks:
      if t.kind == kind and (not dubbed or t.loadedFile):
        m.radio(t.trackLabel, "", t.selected, action = bindAct(selectTrack, (prop, t.id)))
    m.markListed()
    if kind == "video":
      m.sep()
      m.check("Always Disable", "", a.cfg.noVideo, action = proc () =
        a.cfg.noVideo = not a.cfg.noVideo
        a.cfg.save()
        a.applyNoVideo())
  play.sep()
  let vol = play.sub("Volume")
  vol.item("Up", k(kaVolumeUp), action = proc () = a.volumeStep(true))
  vol.item("Down", k(kaVolumeDown), action = proc () = a.volumeStep(false))
  vol.check("Mute", k(kaMute), p.muted, action = proc () = a.setMute(not a.player.muted))
  vol.item("Max", action = proc () =
    a.player.setVolume(100); a.osd("Volume: 100%"))
  # The controls bar's Equalizer and ReplayGain buttons.
  play.check("Equalizer", checked = a.eqWin != nil and a.eqWin.visible,
    action = proc () = a.toggleEqualizer())
  a.replayGainMenu(play.sub("ReplayGain"))
  let after = play.sub("After Playback")
  for (label, mode) in [("Do Nothing", apNothing), ("Play Next File In The Folder", apNextInFolder),
                        ("Turn Off The Monitor", apMonitorOff), ("Exit", apExit),
                        ("Sleep", apSleep), ("Hibernate", apHibernate),
                        ("Shutdown", apShutdown), ("Log Off", apLogOff), ("Lock", apLock)]:
    after.radio(label, "", a.afterPlayback == mode,
      action = bindAct(proc (m: AfterPlayback) = a.afterPlayback = m, mode))

  # Navigate
  let nav = root.sub("Navigate")
  let bm = nav.sub("Bookmarks", enabled = loaded)
  bm.item("Add Bookmark", k(kaAddBookmark), enabled = loaded, action = proc () = a.addBookmark(a.player.timePos))
  bm.item("Remove Bookmark", k(kaRemoveFromPlaylist), enabled = a.fileBookmarks.len > 0, action = proc () =
    let i = a.nearestBookmark(a.player.timePos)
    if i >= 0: a.removeBookmark(a.fileBookmarks[i].time))
  bm.sep()
  bm.item("Import Bookmarks...", enabled = loaded, action = proc () = a.importBookmarksDialog())
  bm.item("Export Bookmarks...", enabled = a.fileBookmarks.len > 0,
    action = proc () = a.exportBookmarksDialog())
  bm.item("Embed As MKV Chapters...", enabled = a.canEmbed, action = proc () = a.showEmbed())
  let marks = a.fileBookmarks
  if marks.len > 0:
    bm.sep()
    let first = bm.children.len
    for i, b in marks:
      bm.item(fmtTime(b.time, dur = p.duration) & "  " & b.label(i), action = bindAct(proc (t: float) = a.seekTo(t), b.time))
    bm.markListed(first)
  nav.sep()
  nav.item(&"Jump Forward {a.cfg.seekStep:g}s", k(kaJumpForward), enabled = loaded,
    action = proc () = a.seekRelative(a.cfg.seekStep))
  nav.item(&"Jump Back {a.cfg.seekStep:g}s", k(kaJumpBack), enabled = loaded,
    action = proc () = a.seekRelative(-a.cfg.seekStep))
  nav.item("Go To Beginning", k(kaGoBeginning), enabled = loaded, action = proc () = a.seekTo(0))
  nav.item("Go To Last Frame", k(kaGoEnd), enabled = loaded, action = proc () = a.goToEnd())
  nav.sep()
  let hasCh = p.chapters.len > 0
  let canStep = hasCh or (a.cfg.bookmarksAsChapters and a.fileBookmarks.len > 0)
  let chm = nav.sub("Chapters", enabled = hasCh)
  for i, c in p.chapters:
    let label = fmtTime(c.time, dur = p.duration) & "  " & (if c.title.len > 0: c.title else: &"Chapter {i + 1}")
    chm.item(label, action = bindAct(proc (t: float) = a.seekTo(t), c.time))
  chm.markListed()
  nav.item("Next Chapter", k(kaNextChapter), enabled = canStep, action = proc () = a.chapterStep(1))
  nav.item("Previous Chapter", k(kaPrevChapter), enabled = canStep, action = proc () = a.chapterStep(-1))
  nav.sep()
  nav.item("Next File", k(kaNextFile), enabled = loaded and not locked, action = proc () = a.navigate(1))
  nav.item("Previous File", k(kaPrevFile), enabled = loaded and not locked, action = proc () = a.navigate(-1))

  # Synchronize: the other players found, checked when in our group.
  let syn = root.sub("Synchronize")
  let others = if a.peers == nil: newSeq[Peer]() else: a.peers.peers
  syn.item("Connect All", enabled = others.anyIt(it.pid notin a.syncMembers),
    action = proc () = a.syncRequest("all"))
  syn.item("Disconnect All", enabled = a.synced, action = proc () = a.syncRequest("none"))
  syn.item("Properties...", enabled = a.peers != nil, action = proc () = a.showSyncProps())
  syn.sep()
  if others.len == 0:
    syn.item("No other players running", enabled = false)
  let toggle = proc (pid: int) =
    if pid notin a.syncMembers: a.syncRequest("add", pid)
    # Unchecking the master leaves its group.
    elif pid == a.syncMaster: a.syncRequest("remove", a.peers.pid)
    else: a.syncRequest("remove", pid)
  for peer in others.sortedByIt(it.pid):
    var label = (if peer.title.len > 0: peer.title else: "No file") & &"  (PID {peer.pid})"
    if peer.pid == a.syncMaster: label.add "  · master"
    elif peer.master != 0 and peer.pid notin a.syncMembers: label.add "  · synchronized elsewhere"
    syn.check(label, checked = peer.pid in a.syncMembers, action = bindAct(toggle, peer.pid))
  syn.markListed(4)  # the players, after Connect All, Disconnect All, Properties...

  # Run: the Commands window and the command lines it saved.
  let run = root.sub("Run")
  run.item("Commands...", action = proc () = a.showCommands())
  if a.commands.len == 0:
    run.sep()
    run.item("No command lines", enabled = false)
  let runOne = proc (c: CommandLine) = a.runCommandLine(c)
  # Presets first, then the user's own, each group behind a separator.
  for presets in [true, false]:
    var first = true
    for c in a.commands:
      if c.isPreset != presets: continue
      if first: run.sep()
      first = false
      run.item(c.title, action = bindAct(runOne, c))

  # Help
  let help = root.sub("Help")
  help.item("Keyboard Shortcuts", k(kaShortcuts), action = proc () = a.showOverlay(ovShortcuts))
  help.item("Command Palette", k(kaCommandPalette), action = proc () = a.showPalette())
  help.item("Check for Updates...", action = proc () = a.checkForUpdates())
  help.sep()
  help.item("About " & AppName, action = proc () = a.showOverlay(ovAbout))

  # Right-click menu, built from the bar's nodes.
  let ctx = newMenuRoot()
  # What the file is (has it a picture, a cover of its own...) is known once
  # it plays: while it opens (again, as looping a playlist of one short
  # file does), the items stay as they were, not changing under the pointer.
  if loaded and not p.switching:
    a.ctxKind = (
      # Only for audio files: not links (YouTube's have a thumbnail item of
      # their own) nor videos, even with their video track turned off.
      cover: not p.path.contains("://") and
        not p.tracks.anyIt(it.kind == "video" and not it.albumArt),
      # A picture named after the file, over the one inside it and the folder's.
      ownCover: p.hasOwnCover,
      # The visualizer, for sound without a picture.
      visualizer: not p.hasVideo,
      sphere: p.isSpherical)
  let fileKind = a.ctxKind
  # A picture dropped or pasted on the file: first, over everything else.
  if loaded and a.qcImage.len > 0 and a.qcFor == p.path:
    let shown = a.quickCoverShown
    ctx.check("Show Quick Cover", checked = shown, action = proc () = a.showQuickCover(not shown))
    ctx.check("Save Quick Cover", checked = a.quickCoverSaved, action = proc () =
      a.toggleSaveQuickCover())
    ctx.sep()
  # A tracker module or MIDI file has no cover: its chart instead.
  let module = a.isModule or a.isMidi
  if module and a.chart != nil and (a.chart.song != nil or a.chart.tried != p.path or
                                    not a.cfg.showTrackerChart):
    ctx.check("Show Tracker Chart", checked = a.cfg.showTrackerChart, action = proc () =
      a.cfg.showTrackerChart = not a.cfg.showTrackerChart
      a.cfg.save()
      a.dirtyUntil = max(a.dirtyUntil, now() + 0.1))
    ctx.sep()
  elif loaded and fileKind.cover:
    ctx.check("Show Front Cover", checked = a.cfg.showCover, action = proc () =
      a.cfg.showCover = not a.cfg.showCover
      a.cfg.save()
      a.syncSettings())
    if fileKind.ownCover:
      ctx.check("Show Front Cover (file)", checked = a.cfg.showFileCover,
                enabled = a.cfg.showCover, action = proc () =
        a.cfg.showFileCover = not a.cfg.showFileCover
        a.cfg.save()
        a.syncSettings())
    ctx.sep()
  if loaded and fileKind.visualizer:
    ctx.check("Show Visualizer", checked = a.cfg.showVisualizer, action = proc () =
      a.cfg.showVisualizer = not a.cfg.showVisualizer
      a.cfg.save()
      a.dirtyUntil = max(a.dirtyUntil, now() + 0.1))
    if a.avsShown and a.avs != nil:
      let pre = ctx.sub("Visualizer")
      pre.item("Visualizers...", action = proc () = a.showAvsList())
      pre.sep()
      pre.item("Next", action = proc () = a.avsStep(1))
      pre.item("Previous", action = proc () = a.avsStep(-1))
      pre.item("Random", action = proc () = a.avsStep(0))
      # How it cycles is set in Visualizers...
      pre.check("Cycle Presets", checked = a.cfg.avsCycle, action = proc () =
        a.setAvsCycle(not a.cfg.avsCycle))
      if a.avs.current >= 0:
        pre.sep()
        let rates = pre.sub("Frame Rate")
        a.avsRateMenu(rates, @[a.avs.presets[a.avs.current]])
        rates.markListed()
      pre.sep()
      # The list itself (the presets turned on), while it's short enough for a menu.
      let shownPresets = toSeq(0 ..< a.avs.presets.len).filterIt(a.avs.enabled(it))
      if shownPresets.len in 1 .. 150:
        let first = pre.children.len
        for i in shownPresets:
          let id = a.avs.presets[i]
          pre.radio(presetName(id), "", i == a.avs.current, action = bindAct(proc (k: int) =
            if a.avs.select(k):
              a.cfg.avsPreset = a.avs.presets[k]
              a.cfg.save(), i))
        pre.markListed(first)
        pre.sep()
      pre.item("Open Presets Folder", action = proc () =
        a.openFolder(configDir() / "avs")
        a.avs.rescan())
    ctx.sep()
  # Items about the opened link, in one group.
  let isYoutube = a.playingEntry.youtubeId.len > 0
  if loaded and a.player.path.contains("://"):
    ctx.item("Copy URL", k(kaCopyClipboard), action = proc () = a.copyToClipboard())
    if isYoutube:
      ctx.item("Copy with Timestamp", k(kaCopyTimeLink), action = proc () = a.copyTimeLink())
    else:
      ctx.sep()
  if isYoutube:
    # Not at Options > Online's Lowest Quality, which downloads no thumbnails.
    ctx.check("Show Thumbnail When Video Is Off", checked = a.cfg.ytThumbnail,
      enabled = a.cfg.streamQuality != sqLowest, action = proc () =
        a.cfg.ytThumbnail = not a.cfg.ytThumbnail
        a.cfg.save())
    ctx.sep()
  if loaded and fileKind.sphere:
    ctx.check("Ctrl+Drag to Look",
      checked = a.cfg.sphereDragMovesWindow, action = proc () =
        a.cfg.sphereDragMovesWindow = not a.cfg.sphereDragMovesWindow
        a.cfg.save())
    ctx.sep()
  # All of the above is about what's open: set apart in purple.
  ctx.markContextual()
  ctx.children.add file
  ctx.sep()
  ctx.children.add [playPause.relabeled("Play/Pause"), stop, rep]
  ctx.sep()
  ctx.children.add fullScreen
  ctx.sep()
  ctx.children.add nav
  ctx.sep()
  ctx.children.add [trackMenus[0].relabeled("Audio"), trackMenus[1].relabeled("Subtitles"),
                    trackMenus[2].relabeled("Video")]
  ctx.sep()
  ctx.children.add after
  ctx.sep()
  ctx.children.add view
  ctx.sep()
  ctx.children.add options
  ctx.sep()
  ctx.children.add exitItem

  case a.ctxMenu
  of cmVideo: (root, ctx)
  of cmVideoShift:
    # The bar's menus, with Options and Exit at hand.
    let bar = newMenuRoot()
    bar.children.add file
    bar.sep()
    bar.children.add [play, nav]
    bar.sep()
    bar.children.add run
    bar.sep()
    bar.children.add syn
    bar.sep()
    bar.children.add view
    bar.sep()
    bar.children.add help
    bar.sep()
    bar.children.add options
    bar.sep()
    bar.children.add exitItem
    (root, bar)
  of cmRepeat:
    let rc = newMenuRoot()
    rc.children = rep.children
    (root, rc)
  of cmPlay:
    let m = newMenuRoot()
    m.check("Enable reverse playback", checked = cfg.reversePlayback, action = proc () =
      a.cfg.reversePlayback = not a.cfg.reversePlayback
      if not a.cfg.reversePlayback: a.cfg.reversePlaybackAlways = false
      a.cfg.save())
    # On from one session to the next, asked first (askReverseAlways).
    m.check("Always", checked = cfg.reversePlaybackAlways, action = proc () =
      if a.cfg.reversePlaybackAlways:
        a.cfg.reversePlaybackAlways = false
        a.cfg.save()
      else: a.askReverseAlways())
    (root, m)
  of cmStop, cmPause:
    # The button's "... after current", and whether it stays on once done.
    let m = newMenuRoot()
    let stopping = a.ctxMenu == cmStop
    let mode = if stopping: acStop else: acPause
    m.check(if stopping: "Stop after current" else: "Pause after current",
      checked = a.afterCurrent == mode,
      action = bindAct(proc (md: AfterCurrent) = a.toggleAfterCurrent(md), mode))
    m.check("Preserve the above after current",
      checked = (if stopping: cfg.stopAfterKeep else: cfg.pauseAfterKeep),
      action = bindAct(proc (st: bool) =
        if st: a.cfg.stopAfterKeep = not a.cfg.stopAfterKeep
        else: a.cfg.pauseAfterKeep = not a.cfg.pauseAfterKeep
        a.cfg.save(), stopping))
    (root, m)
  of cmReplayGain:
    let rg = newMenuRoot()
    a.replayGainMenu(rg)
    (root, rg)
  of cmTime:
    let timeCtx = newMenuRoot()
    timeCtx.check("Enable milliseconds", checked = a.cfg.showMillis, action = proc () =
      a.cfg.showMillis = not a.cfg.showMillis
      a.cfg.save())
    timeCtx.check("Show remaining time", checked = a.cfg.showRemaining, action = proc () =
      a.cfg.showRemaining = not a.cfg.showRemaining
      a.cfg.save())
    timeCtx.check("Show frames", checked = a.cfg.showFrames, action = proc () =
      a.cfg.showFrames = not a.cfg.showFrames
      a.cfg.save())
    (root, timeCtx)
  of cmStatus:
    let st = newMenuRoot()
    st.check("Show all shortcuts", checked = a.cfg.showAllShortcuts, action = proc () =
      a.cfg.showAllShortcuts = not a.cfg.showAllShortcuts
      a.cfg.save())
    (root, st)
  of cmSeekBar:
    # Adds at the time clicked; edits or removes the bookmark clicked on.
    let sb = newMenuRoot()
    let i = a.ctxBookmark
    let on = i >= 0 and i < a.fileBookmarks.len
    let (t, bt) = (a.ctxSeekT, if on: a.fileBookmarks[i].time else: 0.0)
    if a.playingEntry.youtubeId.len > 0:
      # Not at Options > Online's Lowest Quality, which downloads no thumbnails.
      sb.check("Preview YouTube Videos", checked = a.cfg.ytSeekPreview,
        enabled = a.cfg.seekPreview and a.cfg.streamQuality != sqLowest, action = proc () =
          a.cfg.ytSeekPreview = not a.cfg.ytSeekPreview
          a.cfg.save())
      sb.sep()
    sb.item("Add Bookmark", enabled = loaded, action = proc () = a.addBookmark(t))
    sb.item("Edit Bookmark...", enabled = on, action = proc () = a.showRename(i))
    sb.item("Remove Bookmark", enabled = on, action = proc () = a.removeBookmark(bt))
    # Loop marks go at the marker clicked on, else at the time clicked.
    let mt = if a.ctxOnMarker: a.ctxMarkerT else: t
    sb.sep()
    for (isB, has, lt, name) in [(false, a.hasLoopA, a.loopA, "Loop A"),
                                 (true, a.hasLoopB, a.loopB, "Loop B")]:
      if has and abs(lt - mt) < 0.001:
        sb.check(name, checked = true, enabled = loaded,
          action = bindAct(proc (b: bool) = a.unsetLoopMark(b), isB))
      else:
        sb.check(name, checked = false, enabled = loaded,
          action = bindAct(proc (b: bool) = a.setLoopMark(b, mt), isB))
    sb.item("Clear Loop", enabled = a.hasLoopA or a.hasLoopB, action = proc () =
      a.clearLoopMarks(); a.osd("Loop cleared"))
    sb.sep()
    # The video frame keeps its size, as with View > Seek Bar.
    sb.check("Waveform", checked = a.cfg.seekWaveform, action = proc () =
      let before = a.seekBarH
      a.cfg.seekWaveform = not a.cfg.seekWaveform
      a.resizeKeepingVideo(ivec2(0, int32(a.seekBarH - before)))
      a.cfg.save())
    sb.check("Show Marks", checked = a.cfg.seekMarks, action = proc () =
      a.cfg.seekMarks = not a.cfg.seekMarks
      a.cfg.save())
    sb.check("Bookmarks as chapters", checked = a.cfg.bookmarksAsChapters, action = proc () =
      a.cfg.bookmarksAsChapters = not a.cfg.bookmarksAsChapters
      a.cfg.save())
    (root, sb)
  of cmQuality:
    # Video qualities on the left, audio on the right; "Auto" is Options >
    # Online's. A lock has every link open alike: in that video quality when
    # offered, in the audio row that far down (first, middle, last).
    let q = newMenuRoot()
    q.columns = true
    let url = a.player.path
    let w = a.chosen(url)
    let found = a.qualitiesOf(url)
    let looking = not found.known and a.ytCaps.running and a.ytCaps.url == url
    let pickVideo = proc (id: string) =
      a.pickQuality(url, id, a.ytPick.getOrDefault(url).audio)
    let pickAudio = proc (id: string) =
      a.pickQuality(url, a.ytPick.getOrDefault(url).video, id)
    # Locking picks it for this link too; unlocking keeps this link as it is.
    let lockVideo = proc (x: Quality) =  # x.label: what's locked
      if a.cfg.streamLockVideo == x.label:
        let cur = a.chosen(url).video
        if not cur.startsWith("~"):
          a.ytPick.mgetOrPut(url, ("", "")).video = if cur.len > 0: cur else: "auto"
        a.cfg.streamLockVideo = ""
      else:
        pickVideo(x.id)
        a.cfg.streamLockVideo = x.label
      a.cfg.save()
    let audio = a.audioRows(url)
    let rows = audio.len
    let lockAudio = proc (x: Quality) =  # x.label: "auto" or a rank
      let lk = a.cfg.streamLockAudio
      if lk == x.label or lk in AudioRanks and rankRow(lk, rows) == rankRow(x.label, rows):
        let cur = a.chosen(url).audio
        if not cur.startsWith("~"):
          a.ytPick.mgetOrPut(url, ("", "")).audio = if cur.len > 0: cur else: "auto"
        a.cfg.streamLockAudio = ""
      else:
        pickAudio(x.id)
        a.cfg.streamLockAudio = x.label
      a.cfg.save()
    let vc = q.column("Video")
    vc.radio("Auto", checked = w.video.len == 0, action = bindAct(pickVideo, "auto"),
      lock = bindAct(lockVideo, ("auto", "auto", "", "")), locked = a.cfg.streamLockVideo == "auto")
    for x in found.video:
      vc.radio(x.label, checked = w.video == x.id, action = bindAct(pickVideo, x.id),
        lock = bindAct(lockVideo, x), locked = a.cfg.streamLockVideo == x.label)
    if looking: vc.item("...", enabled = false)
    let ac = q.column("Audio")
    ac.radio("Auto", checked = w.audio.len == 0, action = bindAct(pickAudio, "auto"),
      lock = bindAct(lockAudio, ("auto", "auto", "", "")), locked = a.cfg.streamLockAudio == "auto")
    for i, x in audio:
      # Only the rows a rank stands for take a lock, so it sits where it means.
      var rank = ""
      for r in ["highest", "lowest", "mid"]:  # two rows: the second is the lowest
        if rankRow(r, rows) == i and rank.len == 0: rank = r
      if rank.len > 0:
        let lk = a.cfg.streamLockAudio
        ac.radio(x.label, checked = w.audio == x.id, action = bindAct(pickAudio, x.id),
          lock = bindAct(lockAudio, (x.id, rank, "", "")),
          locked = lk in AudioRanks and rankRow(lk, rows) == i)
      else:
        ac.radio(x.label, checked = w.audio == x.id, action = bindAct(pickAudio, x.id))
    if looking: ac.item("...", enabled = false)
    vc.markListed()
    ac.markListed()
    (root, q)
  of cmLibrary: (root, a.libraryMenu())
  of cmSubEditor:
    let m = newMenuRoot()
    let n = a.seDoc.lines.len
    let has = a.seSel in 0 ..< n
    m.item("Edit Text", "Enter", enabled = has, action = proc () = a.seEditCell(a.seSel, "Text"))
    if a.seDoc.format == sfAss:
      let st = m.sub("Style", enabled = has)
      let cur = if has: a.seDoc.style(a.seDoc.lines[a.seSel]) else: ""
      for name in a.seDoc.styles:
        st.radio(name, checked = name == cur, action = bindAct(proc (name: string) =
          if a.seSel notin 0 ..< a.seDoc.lines.len: return
          a.seSnap()
          a.seDoc.setField(a.seDoc.lines[a.seSel], "Style", name)
          a.seChanged(), name))
      m.check("Comment", checked = has and a.seDoc.lines[a.seSel].comment, enabled = has,
        action = proc () =
          if a.seSel notin 0 ..< a.seDoc.lines.len: return
          a.seSnap()
          a.seDoc.lines[a.seSel].comment = not a.seDoc.lines[a.seSel].comment
          a.seChanged())
    m.sep()
    m.item("Insert at Video Time", "Insert", enabled = a.player.loaded or n == 0,
      action = proc () = a.seInsert(true))
    m.item("Insert After", "Shift+Insert", enabled = has, action = proc () = a.seInsert(false))
    m.item("Duplicate", "Ctrl+D", enabled = has, action = proc () = a.seDuplicate())
    m.item("Split at Video Time", "Ctrl+K", enabled = has, action = proc () = a.seSplit())
    m.item("Join With Next", "Ctrl+J", enabled = has and a.seSel < n - 1, action = proc () = a.seJoin())
    m.item("Delete", "Delete", enabled = has, action = proc () = a.seDelete())
    m.sep()
    m.check("Selecting a Line Seeks There", checked = a.cfg.subEditorSeek,
      action = proc () = a.setSubEditorSeek(not a.cfg.subEditorSeek))
    m.item("Start at Video Time", "[", enabled = has, action = proc () = a.seSetTime(false))
    m.item("End at Video Time", "]", enabled = has, action = proc () = a.seSetTime(true))
    m.item("Sort by Time", enabled = n > 1, action = proc () = a.seSort())
    m.sep()
    m.item("Undo", "Ctrl+Z", enabled = a.seUndo.len > 0, action = proc () = a.seUndoStep(false))
    m.item("Redo", "Ctrl+Y", enabled = a.seRedo.len > 0, action = proc () = a.seUndoStep(true))
    m.sep()
    m.item("New", action = proc () =
      a.seConfirmDiscard("Start new subtitles without saving them?", proc () = a.seNew()))
    m.item("Open...", action = proc () =
      a.seConfirmDiscard("Open another file without saving them?", proc () =
        a.ask(dkOpenFile, "subopen", "Edit Subtitles", exts = @SeTextExtensions, filterName = "Subtitles")))
    m.item("Read Subtitles Shown Again", enabled = a.player.loaded, action = proc () =
      a.seConfirmDiscard("Read them again without saving your changes?", proc () = a.seLoadTrack()))
    m.item("Save", k(kaSave), action = proc () = a.seSave())
    m.item("Save As...", "Ctrl+Shift+S", action = proc () = a.seSaveAs())
    (root, m)
  of cmRunLog:
    let rl = newMenuRoot()
    # The selected text, or the whole log when nothing is selected.
    let sel = a.rlSelection
    rl.item("Copy to Clipboard", enabled = a.rlRows.len > 0, action = proc () =
      if sel.len > 0:
        setClipboardString(sel)
        a.osd("Copied the selected text")
      else:
        setClipboardString(a.rlRows.join("\n"))
        a.osd("Copied the run log"))
    (root, rl)
  of cmPlaylist:
    let pl = newMenuRoot()
    let n = a.playlist.len
    let hasSel = a.plSelection.len > 0
    let edit = not locked
    # ReplayGain, under Properties (or Add Media File with nothing selected).
    # With a local file selected, its values once the columns' probe read them.
    let sel = if hasSel: a.playlist[a.plSelected] else: ""
    let opened = sel.len > 0 and sel == p.path and p.loaded
    let read = opened or sel.len > 0 and not sel.contains("://") and sel in a.mediaInfo
    let replayGainSub = proc () =
      a.replayGainSub(pl, a.rgFiles,
        if opened: a.currentRg elif read: a.mediaInfo[sel].rg else: ReplayGain(), read)
    a.restoreSideItem(pl)
    if hasSel: a.forgetTimeItem(pl, a.plSelection.mapIt(a.playlist[it]))
    # Read only when picked: the menu is rebuilt every frame.
    pl.item("Add Clipboard to Playlist", k(kaAddClipboardPlaylist), enabled = edit,
      action = proc () = a.addFromClipboard())
    pl.sep()
    if hasSel:
      let path = a.playlist[a.plSelected]
      pl.item("Open Containing Directory", enabled = not path.contains("://"),
        action = proc () = a.showInFolder(path))
      pl.item("Properties...", "Shift+Enter", enabled = a.plSelection.anyIt(not a.playlist[it].contains("://")),
        action = proc () = a.showTagProps())
      replayGainSub()
      pl.sep()
    else:
      pl.item("Add Media File...", enabled = edit, action = proc () =
        a.ask(dkOpenFiles, "pladd", "Add Media File", exts = @MediaExtensions & "cue",
          filterName = "Media files",
          extraFilters = @[("Tracker modules", @TrackerExtensions),
                           ("MIDI files", @MidiExtensions), ("Game audio", @VgmExtensions),
                           ("Cue sheets", @["cue"])]))
      replayGainSub()
      pl.sep()
    pl.item("Remove From List", k(kaRemoveFromPlaylist), enabled = hasSel and edit, action = proc () =
      a.removeSelected())
    pl.item("Duplicate", "Ctrl+D", enabled = hasSel and edit, action = proc () =
      a.duplicateSelected())
    pl.item("Find...", k(kaFindPlaylist), enabled = n > 0 and edit, action = proc () =
      a.openPlaylistFind())
    pl.sep()
    # The playback queue: what plays next, before the playlist goes on.
    pl.item("Add to Playback Queue", k(kaQueue), enabled = hasSel and edit, action = proc () =
      a.queueSelected())
    if hasSel and a.plSelection.anyIt(a.queuePos(it) > 0):
      pl.item("Remove from Playback Queue", k(kaUnqueue), action = proc () = a.unqueueSelected())
    if a.queue.len > 0:
      pl.item(&"Clear Playback Queue ({a.queue.len})", action = proc () = a.queue.setLen 0)
    # Send to Playlist: copies; Shift held as it's picked moves them.
    let send = pl.sub("Send to Playlist", enabled = hasSel and edit)
    let sendTo = proc (target: int) = a.sendSelected(target, move = a.window.shiftDown)
    send.item("New Playlist", action = bindAct(sendTo, -1))
    if a.tabs.len > 1: send.sep()
    for i, t in a.tabs:
      if i != a.tabView: send.item(t.name, action = bindAct(sendTo, i))
    send.markListed()
    let clean = pl.sub("Clean Up", enabled = n > 0 and edit)
    clean.item("Crop to Selection", enabled = hasSel and a.plSelection.len < n, action = proc () =
      a.cropToSelection())
    clean.item("Remove Duplicates", action = proc () = a.removeDuplicates())
    clean.item("Remove Missing Files", action = proc () = a.removeDeadItems())
    pl.sep()
    let srt = pl.sub("Sort...")
    # Two or more entries selected: the sorts reorder only those.
    let sortBy = proc (by: PlaylistField) = a.sortPlaylist(by, selection = true)
    for (label, by) in [("Sort by A-Z", pfName), ("Sort by Track Number", pfTrack),
                        ("Sort by Duration", pfDuration), ("Sort by Dimensions", pfDimensions),
                        ("Sort by Size", pfSize)]:
      srt.item(label, enabled = n > 1 and edit, action = bindAct(sortBy, by))
    srt.sep()
    let moveTo = proc (m: PlaylistMove) = a.moveSelected(m)
    let up = a.canMove(true) and edit
    let down = a.canMove(false) and edit
    srt.item("Move to Top", "Ctrl+Shift+Home", enabled = up, action = bindAct(moveTo, pmTop))
    srt.item("Move Up", "Ctrl+Shift+Up", enabled = up, action = bindAct(moveTo, pmUp))
    srt.item("Move Down", "Ctrl+Shift+Down", enabled = down, action = bindAct(moveTo, pmDown))
    srt.item("Move to Bottom", "Ctrl+Shift+End", enabled = down, action = bindAct(moveTo, pmBottom))
    srt.sep()
    srt.item("Randomize", enabled = n > 1 and edit, action = proc () = a.randomizePlaylist())
    pl.sep()
    pl.item("Save Playlist...", enabled = n > 0, action = proc () = a.savePlaylistDialog())
    pl.item("Load Playlist...", enabled = edit, action = proc () = a.loadPlaylistDialog())
    pl.sep()
    pl.item("Clear", enabled = n > 0 and edit, action = proc () = a.clearPlaylist())
    pl.sep()
    pl.check("Cursor follows playback", checked = a.cfg.playlistCursorFollows, action = proc () =
      a.cfg.playlistCursorFollows = not a.cfg.playlistCursorFollows)
    (root, pl)
  of cmPlaylistTab:
    # A tab's menu (it's shown), or the strip's around the tabs.
    let tm = newMenuRoot()
    let i = a.ctxTab
    let on = i in 0 ..< a.tabs.len
    tm.item("New Playlist", k(kaNewPlaylist), enabled = not locked, action = proc () =
      discard a.newPlaylist())
    if on:
      tm.item("Rename...", k(kaRenamePlaylist), enabled = not locked, action = proc () =
        a.startRename(i))
      tm.item("Duplicate", enabled = not locked, action = proc () = a.duplicateTab(i))
      tm.item("Close", k(kaClosePlaylist), enabled = not locked, action = proc () = a.closeTab(i))
    tm.item(if a.closedTabs.len > 0: "Restore " & a.closedTabs[^1].name else: "Restore Closed Playlist",
      k(kaRestorePlaylist), enabled = a.closedTabs.len > 0 and not locked, action = proc () =
        a.restoreTab())
    tm.sep()
    tm.item("Load Playlist...", enabled = not locked, action = proc () = a.loadPlaylistDialog())
    if on:
      tm.item("Save Playlist...", enabled = a.tabLen(i) > 0, action = proc () =
        a.showTab(i)
        a.savePlaylistDialog())
    tm.sep()
    tm.item("Show Playing Playlist", k(kaShowPlaying),
      enabled = a.tabPlaying in 0 ..< a.tabs.len and a.tabPlaying != a.tabView and not locked,
      action = proc () = a.showPlaying())
    tm.item("Sort Playlists by Name", enabled = a.tabs.len > 1 and not locked, action = proc () =
      a.sortTabs())
    tm.sep()
    # Tabs above the entries, or a list of the playlists left of them.
    tm.check("Playlists in a Side Column", checked = a.cfg.playlistTabsSide, action = proc () =
      # Turned off collapsed, it took no room; turned on, it shows.
      let hidden = a.sideCollapsed
      a.cfg.playlistTabsSide = not a.cfg.playlistTabsSide
      a.cfg.playlistSideCollapsed = false
      # The panel widens by the column, so that the entries keep their room.
      let side = max(PlaylistSideMinW, round(a.cfg.playlistSideWidth).float32) + 1
      if not hidden:
        a.setPanelWidth(clamp(a.panelW +
          (if a.cfg.playlistTabsSide: side else: -side), PlaylistMinWidth,
          max(PlaylistMinWidth, a.ui.size.x - MinWindow.x.float32 / 2)))
      a.tabSeen = -1  # the shown one into view
      a.cfg.save())
    # The column hidden completely, the entries taking its room.
    tm.item("Collapse Playlist Manager", enabled = a.managerShown, action = proc () =
      a.setSideCollapsed(true))
    (root, tm)
  of cmPlaylistColumns:
    let cols = newMenuRoot()
    a.restoreSideItem(cols)
    if a.ctxColumn == pfDuration:
      cols.check("Show milliseconds", checked = a.cfg.playlistShowMillis, action = proc () =
        a.cfg.playlistShowMillis = not a.cfg.playlistShowMillis
        a.cfg.save())
      cols.sep()
    let toggle = proc (f: PlaylistField) =
      var (order, shown) = (a.plColumnOrder, a.plColumns)
      toggleColumn(order, shown, f)
      (a.plColumnOrder, a.plColumns) = (order, shown)
      a.saveColumns()
    let shown = a.plColumns
    # In the header's order, a hidden column where it was when last shown.
    for f in columnOrder(a.plColumnOrder, shown):
      # The last column left stays: the header is what brings the others back.
      cols.check(PlaylistFields[f].label, checked = f in shown,
        enabled = f notin shown or shown.len > 1, action = bindAct(toggle, f))
    cols.sep()
    cols.item("Reset column widths", enabled = a.plColumnWidths.len > 0, action = proc () =
      a.plColumnWidths.clear()
      a.saveColumns())
    # A header over each run of entries whose pattern reads the same, as
    # foobar2000 groups them; the pattern is in Options > Player > Playlists.
    cols.sep()
    cols.check("Show groups", checked = a.cfg.playlistGroups, action = proc () =
      a.cfg.playlistGroups = not a.cfg.playlistGroups
      a.plReveal = true  # the selection stays in view as the rows move
      a.cfg.save())
    cols.item("Grouping pattern...", action = proc () =
      a.showOverlay(ovOptions)
      a.optionsDlg.selectPage(a.optUi, opPlaylists)
      a.optUi.focusId = "o-plgroup"
      a.optUi.focusFresh = true
      a.optWin.activate())
    # This playlist's own columns and widths, starting as the shared ones are;
    # unchecked, it shows the shared ones again and forgets its own.
    cols.sep()
    let own = a.ownColumns
    cols.check("Override columns for this playlist", checked = own,
      enabled = a.tabView in 0 ..< a.tabs.len, action = proc () =
        let t = addr a.tabs[a.tabView]
        if own: (t.columns, t.columnWidths, t.columnOrder) = (newSeq[PlaylistField](), initTable[string, float](), newSeq[PlaylistField]())
        else: (t.columns, t.columnWidths, t.columnOrder) = (a.cfg.playlistColumns, a.cfg.playlistColumnWidths, a.cfg.playlistColumnOrder)
        a.savePlaylistStore())
    (root, cols)

# --- keyboard ---------------------------------------------------------------

proc runMenuPath(a: App, path: seq[string]) =
  ## Runs the action of the menu item at path, e.g. @["View", "Seek Bar"].
  var node = a.buildMenu().bar
  for name in path:
    var found: MenuNode
    for ch in node.children:
      if ch.label == name: found = ch
    if found == nil:
      if existsEnv("MMP_SCRIPT"):
        stderr.writeLine "menu path not found: ", name, " in ", $node.children.mapIt(it.label)
      return
    node = found
  if node.action != nil and node.enabled: node.action()

# --- command palette -------------------------------------------------------
# F3: every command, searched by name: the menu bar's items, from the menus as
# they are right now; the right-click menu's items about the file; the
# controls bar's buttons and the menus their right-click opens; the status
# bar's; and the commands that only have a key. Submenus are items too, which
# open in the palette; lists (files, tracks, chapters...) only show inside
# their own submenu. Running a check or radio item leaves it open, to toggle
# more.

const
  PaletteSep = " › "
  PaletteRecentMax = 12
  PaletteContext = "Right-Click Menu"  ## the right-click menu's own items
  ## Commands with a key but no menu item, filed under the menu of their key group.
  PaletteKeyOnly = {kaNextAudio, kaPrevAudio, kaNextSub, kaPrevSub, kaSeek10 .. kaSeek90,
    kaSubTopLeft .. kaSubLater, kaFindPlaylist, kaNewPlaylist .. kaUnqueue,
    kaSearchLibrary}
  ## Submenus that come first among what a search finds.
  PaletteFavored = ["Play › Audio Track", "Play › Subtitle Track", "Play › Video Track"]
  PaletteSubBonus = 50
  PaletteFavoredBonus = 150
  ## The presets, in a list of its own: highlighting one plays it.
  PaletteAvs = "Change Visualizer"
  PaletteAvsTypeDelay = 1.0  ## seconds a search waits before playing the preset it highlights
  ## Other names that find a command as well as its own.
  PaletteAliases = [(PaletteAvs, "Switch Visualizer"),
    ("View" & PaletteSep & "Search Library", "Find Library")]
  ## Other first words for the commands in a menu that start with a word:
  ## (menu, word, alias), "Join videos" found as "Concatenate videos" too.
  PaletteWordAliases = [("Run", "Join", "Concatenate")]

proc trackerButton(a: App): bool  # below

proc paletteKey(it: PaletteItem): string =
  result = (it.path & it.label).join(PaletteSep)
  if it.id.len > 0: result.add "\t" & it.id

proc avsPaletteItem(a: App, i: int): PaletteItem =
  let id = a.avs.presets[i]
  PaletteItem(label: presetName(id), path: @[PaletteAvs], kind: mkRadio,
    checked: i == a.avs.current, enabled: true, id: id)

proc paletteRoot(a: App): MenuNode =
  ## Everything the palette lists, as one menu tree.
  let was = a.ctxMenu
  a.palBuilding = true
  defer:
    a.ctxMenu = was
    a.palBuilding = false
  proc menuOf(which: ContextMenu): seq[MenuNode] =
    a.ctxMenu = which
    a.buildMenu().context.children
  let p = a.player
  result = newMenuRoot()
  # The menu bar's menus, and the right-click menu's items about what's open.
  for c in menuOf(cmVideo):
    if c.contextual and c.kind != mkSeparator:
      if result.children.len == 0: discard result.sub(PaletteContext)
      result.children[0].children.add c
  let ownCtx = if result.children.len > 0: result.children[0] else: nil
  result.children.setLen 0
  a.ctxMenu = cmVideo
  for c in a.buildMenu().bar.children: result.children.add c
  if ownCtx != nil: result.children.add ownCtx
  # The controls bar's buttons (all of them, as a wide bar has them), and
  # the menus their right-click opens.
  let ctl = result.sub("Controls")
  ctl.item("Play", enabled = p.loaded or a.cfg.recentFiles.len > 0, action = proc () = a.playButton())
  ctl.sub("Play Options").children = menuOf(cmPlay)
  ctl.item("Pause", enabled = p.loaded, action = proc () = a.pause())
  ctl.sub("Pause Options").children = menuOf(cmPause)
  ctl.item("Stop", enabled = p.loaded, action = proc () = a.stop())
  ctl.sub("Stop Options").children = menuOf(cmStop)
  let navOk = p.loaded and not a.playlistLocked
  ctl.item("Previous", enabled = navOk, action = proc () = a.navigate(-1))
  ctl.item("Slow Down", enabled = p.loaded, action = proc () = a.changeRate(-1))
  ctl.item("Fast-Forward", enabled = p.loaded, action = proc () = a.changeRate(1))
  ctl.item("Next", enabled = navOk, action = proc () = a.navigate(1))
  ctl.check("Repeat", checked = a.cfg.repeatForever, action = proc () =
    a.toggleRepeat())
  ctl.sub("Repeat Options").children = menuOf(cmRepeat)
  ctl.item("Equalizer", action = proc () = a.toggleEqualizer())
  if p.path.isWebLink:
    ctl.sub("Quality", enabled = p.loaded).children = menuOf(cmQuality)
  if a.trackerButton:
    ctl.item("Tracker Playback", action = proc () = a.setTrackerPanel(true))
  if a.rgButton:
    ctl.sub("ReplayGain").children = menuOf(cmReplayGain)
  ctl.check("Mute", checked = p.muted, action = proc () = a.setMute(not a.player.muted))
  ctl.check("Shield", checked = a.shielded, action = proc () = a.setShield(not a.shielded))
  # The presets, listed by paletteFind (they play as they're highlighted).
  discard result.sub(PaletteAvs, enabled = a.avsShown and a.avs != nil)
  # The status bar's right-click menus: its time's and its own.
  let st = result.sub("Status Bar")
  st.sub("Timestamp").children = menuOf(cmTime)
  st.children.add menuOf(cmStatus)
  # The playlist's right-click menu on the entry playing, built as if it
  # were right-clicked: its playlist shown (moved into the live fields and
  # back) and it alone selected. Picking an item does that for real first.
  let elsewhere = a.tabPlaying in 0 ..< a.tabs.len and a.tabPlaying != a.tabView
  if a.playingIndex >= 0 and not (elsewhere and a.playlistLocked):
    let shown = a.tabView
    var items: seq[MenuNode]
    if elsewhere:
      a.stashTab()
      a.unstashTab(a.tabPlaying)
    let (sel, marks) = (a.plSelected, a.plMarks)
    try:
      if a.plIndex in 0 ..< a.playlist.len:
        a.selectOnly(a.plIndex)
        items = menuOf(cmPlaylist)
    finally:
      a.plSelected = sel
      a.plMarks = marks
      if elsewhere:
        a.stashTab()
        a.unstashTab(shown)
    if items.len > 0:
      let entry = result.sub("Playlist").sub("Playing Item")
      entry.children = items
      proc atPlaying(f: proc ()): proc () =
        result = proc () =
          a.showPlaying()
          f()
      proc wrap(n: MenuNode) =
        for c in n.children:
          if c.action != nil: c.action = atPlaying(c.action)
          wrap(c)
      wrap(entry)
  # Disable Audio / Video: the track to None, and back to the one it was.
  var play: MenuNode
  for c in result.children:
    if c.kind == mkSub and c.label == "Play": play = c
  let toggleTrack = proc (kp: (string, string)) =
    let (kind, prop) = kp
    let p = a.player
    if not p.loaded: return
    let cur = p.selectedTrack(kind)
    if cur > 0:
      a.palTrackBefore[prop] = (p.path, cur)
      a.setTrack(prop, 0)
      a.osd(if kind == "audio": "Audio: Off" else: "Video: Off")
      return
    # back to the track turned off, if it's this file's; else the first
    let was = a.palTrackBefore.getOrDefault(prop)
    var id = 0
    for t in p.tracks:
      if t.kind == kind and (id == 0 or (was.path == p.path and t.id == was.id)): id = t.id
    if id > 0:
      a.setTrack(prop, id)
      a.osd(if kind == "audio": "Audio: On" else: "Video: On")
  if play != nil:
    for (label, kind, prop) in [("Disable Audio", "audio", "aid"), ("Disable Video", "video", "vid")]:
      let has = p.loaded and p.tracks.anyIt(it.kind == kind)
      play.check(label, "", has and p.selectedTrack(kind) == 0, enabled = has,
        action = bindAct(toggleTrack, (kind, prop)))
  # The commands that only have a key, in the menu of their group.
  for act in PaletteKeyOnly:
    let name =
      case Actions[act].group
      of kgPlayback: "Play"
      else: $Actions[act].group
    var menu: MenuNode
    for c in result.children:
      if c.kind == mkSub and c.label == name: menu = c
    if menu == nil: menu = result.sub(name)
    menu.item(Actions[act].hint, a.cfg.keyText(act),
      action = bindAct(proc (x: KeyAction) = a.runAction(x), act))

proc paletteNode(root: MenuNode, trail: seq[(string, int)]): MenuNode =
  ## The submenu at trail, or nil when it's gone. A submenu is found by its
  ## label, else at its place (labels showing a value change: "Pre-amp: +3 dB").
  result = root
  for (label, i) in trail:
    var next: MenuNode
    for c in result.children:
      if c.kind == mkSub and c.label == label:
        next = c
        break
    if next == nil and i < result.children.len and result.children[i].kind == mkSub:
      next = result.children[i]
    if next == nil: return nil
    result = next

proc paletteItems(n: MenuNode, trail: seq[(string, int)], path: seq[string],
                  enabled, deep: bool, res: var seq[PaletteItem], direct = true) =
  ## n's items for the palette and, with deep, those of its submenus but for
  ## lists, which show only in their own (direct: n is the palette's
  ## submenu). A column's items count as its menu's.
  for i, c in n.children:
    let on = enabled and c.enabled
    case c.kind
    of mkSeparator: discard
    of mkColumn:
      paletteItems(c, trail, path & c.label, on, deep, res, direct)
    of mkSub:
      let t = trail & (c.label, i)
      res.add PaletteItem(label: c.label, path: path, kind: mkSub, enabled: on, trail: t)
      if deep and not c.listed:
        paletteItems(c, t, path & c.label, on, deep, res, direct = false)
    of mkAction, mkCheck, mkRadio:
      if c.action == nil or c.label == "Command Palette" or (c.listed and not direct): continue
      res.add PaletteItem(label: c.label, path: path, shortcut: c.shortcut, kind: c.kind,
        checked: c.checked, enabled: on, action: c.action, remove: c.remove)

proc paletteFind(a: App): seq[PaletteItem] =
  ## What the palette shows, best first. With nothing typed, the open
  ## submenu's items in menu order, at the top after the ones run lately.
  let root = a.paletteRoot()
  var node = paletteNode(root, a.palTrail)
  if node == nil or (a.palAvsList and not node.enabled):
    # It went (the file closed, the visualizer hid): back to the top.
    a.paletteAvsCancel()
    a.palTrail = @[]
    a.palBack.setLen 0
    node = root
  let base = a.palTrail.mapIt(it[0])  # the open submenu's path
  var all: seq[PaletteItem]
  if a.palAvsList:
    # The presets turned on: those turned off are hidden, the one playing too.
    for i in 0 ..< a.avs.presets.len:
      if a.avs.enabled(i): all.add a.avsPaletteItem(i)
    if a.palText.strip.len == 0: return all
  else:
    paletteItems(node, a.palTrail, base, true, true, all)
  let recent = a.cfg.paletteRecent
  if a.palText.strip.len == 0:
    if a.palTrail.len == 0:
      for key in recent:
        for it in all:
          if it.paletteKey == key:
            result.add it
            break
    var own: seq[PaletteItem]
    paletteItems(node, a.palTrail, base, true, false, own)
    for it in own:
      if a.palTrail.len > 0 or it.paletteKey notin recent: result.add it
    return
  var scored: seq[(int, int, PaletteItem)]
  for i, it in all:
    let where = it.path[base.len .. ^1].join(" ")  # the menus below the open one
    var score = searchScore(it.label, where & " " & it.shortcut, a.palText)
    for (key, alias) in PaletteAliases:
      if it.paletteKey == key:
        score = max(score, searchScore(alias, where & " " & it.shortcut, a.palText))
    for (menu, word, alias) in PaletteWordAliases:
      if it.path == @[menu] and it.label.startsWith(word & " "):
        let label = alias & it.label[word.len .. ^1]
        score = max(score, searchScore(label, where & " " & it.shortcut, a.palText))
    if score < 0: continue
    if it.kind == mkSub:
      score += PaletteSubBonus
      if it.paletteKey in PaletteFavored: score += PaletteFavoredBonus
    let r = recent.find(it.paletteKey)
    if r >= 0: score += PaletteRecentMax - r  # a nudge between equals
    if not it.enabled: score -= 25
    scored.add (score, i, it)
  scored.sort(proc (x, y: (int, int, PaletteItem)): int =
    result = cmp(y[0], x[0])
    if result == 0: result = cmp(x[1], y[1]))
  result = scored.mapIt(it[2])

proc paletteReset(a: App) =
  a.palSel = 0
  a.palSelKey = ""
  a.palScroll = 0
  a.palFollow = true

proc showPalette(a: App) =
  ## Opens the command palette at its top, with the last search selected,
  ## so typing replaces it and Enter runs its first command again.
  a.menus.close()
  if a.tkOpen: a.setTrackerPanel(false)
  a.overlay = ovPalette
  if a.palTrail.len > 0 or a.palBack.len > 0:  # closed in a submenu: the search it came from
    a.palText = if a.palBack.len > 0: a.palBack[0].text else: ""
    a.palTrail = @[]
    a.palBack.setLen 0
  a.paletteReset()
  a.palPress = -1
  # Asked of the server: the pointer may have moved without motion events
  # (opened by a key right after the window got focus).
  a.palAnchor = if a.ui.fakeMouse.x >= 0: a.ui.fakeMouse
                else: a.window.pointerPos.local.vec2 / a.ui.scale
  a.ui.focusId = "palette"
  a.ui.focusFresh = true

proc closePalette(a: App) =
  a.paletteAvsCancel()
  if a.ui.focusId == "palette": a.ui.focusId = ""
  if a.overlay == ovPalette: a.overlay = ovNone

proc paletteAvsSelectCurrent(a: App) =
  ## Highlights the preset playing in Change Visualizer's list, in the middle.
  if a.avs.current >= 0:
    a.palSelKey = a.avsPaletteItem(a.avs.current).paletteKey
    a.palCenter = true

proc paletteOpen(a: App, it: PaletteItem) =
  ## Opens a submenu in the palette, its search empty.
  a.palBack.add (a.palTrail, a.palText)
  a.palTrail = it.trail
  a.palText = ""
  a.paletteReset()
  if it.trail.len == 1 and it.label == PaletteAvs and a.avs != nil:
    a.palAvsList = true
    a.palAvsBefore = if a.avs.current >= 0: a.avs.presets[a.avs.current] else: ""
    a.palAvsTypedAt = 0
    a.paletteAvsSelectCurrent()

proc paletteUp(a: App) =
  ## Back to where the open submenu was opened from, its search as it was.
  if a.palBack.len == 0: return
  a.paletteAvsCancel()
  let (trail, text) = a.palBack.pop()
  a.palTrail = trail
  # After the field has taken this frame's keys: the Backspace that brought
  # it here would edit the search.
  a.palTextNext = text
  a.palTextSet = true
  a.paletteReset()

proc paletteAvsPreview(a: App, it: PaletteItem) =
  ## Plays the preset highlighted in Change Visualizer's list, kept only
  ## when it's picked (paletteAvsCancel puts the one before back).
  a.palAvsTypedAt = 0
  if it.id.len == 0 or a.avs == nil: return
  if a.avs.current < 0 or a.avs.presets[a.avs.current] != it.id:
    if a.avs.selectId(it.id): a.cfg.avsPreset = it.id
  a.palSelKey = it.paletteKey
  a.dirtyUntil = max(a.dirtyUntil, now() + 0.1)

proc paletteAvsCancel(a: App) =
  ## Leaving Change Visualizer's list without picking a preset: the one
  ## playing when it opened plays again.
  if not a.palAvsList: return
  a.palAvsList = false
  a.palAvsTypedAt = 0
  let id = a.palAvsBefore
  a.palAvsBefore = ""
  if id.len > 0 and a.avs != nil and
     (a.avs.current < 0 or a.avs.presets[a.avs.current] != id):
    a.pickAvs(id)

proc runPaletteItem(a: App, it: PaletteItem) =
  ## Runs a command found, or opens a submenu. A check or radio item leaves
  ## the palette open, any other command closes it first (it may open a
  ## dialog of its own). A preset in Change Visualizer's list is kept, and
  ## closes it.
  if it.id.len > 0:
    a.palAvsList = false
    a.palAvsTypedAt = 0
    if a.avs != nil and a.avs.current >= 0 and a.avs.presets[a.avs.current] == it.id:
      a.cfg.avsPreset = it.id  # playing already: kept, not started over
      a.cfg.save()
    else: a.pickAvs(it.id)
    a.closePalette()
    return
  if not it.enabled or (it.kind != mkSub and it.action == nil): return
  let key = it.paletteKey
  a.cfg.paletteRecent.keepItIf(it != key)
  a.cfg.paletteRecent.insert(key, 0)
  if a.cfg.paletteRecent.len > PaletteRecentMax: a.cfg.paletteRecent.setLen PaletteRecentMax
  case it.kind
  of mkSub: a.paletteOpen(it)
  of mkCheck, mkRadio:
    it.action()
    a.palFollow = true
  else:
    a.closePalette()
    it.action()
  a.dirtyUntil = max(a.dirtyUntil, now() + 0.1)

proc paletteKeys(a: App) =
  ## The keyboard while the palette is open: what isn't typed into its
  ## field moves through the list, runs a command, goes back from a
  ## submenu (Backspace in an empty search) or closes it.
  let w = a.window
  let pressed = w.buttonPressed
  let (ok, act) = a.cfg.pressedAction(w)
  if pressed[KeyEscape] or (ok and act == kaCommandPalette):
    a.closePalette()
    return
  if pressed[KeyBackspace] and a.palText.len == 0 and a.palBack.len > 0:
    a.paletteUp()
    return
  let n = a.palItems.len
  if n == 0: return
  # Del removes the highlighted entry from its list (Open Recent), at once,
  # unless the search field has something after its caret to delete.
  let sel0 = clamp(a.palSel, 0, n - 1)
  if pressed[KeyDelete] and a.palItems[sel0].remove != nil and
     a.ui.caret == a.ui.selAnchor and a.ui.caret >= a.palText.len:
    a.palItems[sel0].remove()
    # The one below takes its place (the list is found again as it's drawn).
    a.palSelKey = if sel0 + 1 < n: a.palItems[sel0 + 1].paletteKey
                  elif sel0 > 0: a.palItems[sel0 - 1].paletteKey
                  else: ""
    a.palFollow = true
    a.dirtyUntil = max(a.dirtyUntil, now() + 0.1)
    return
  let page = max(1, a.palRows - 1)
  var sel = a.palSel
  if pressed[KeyDown]: sel = (sel + 1) mod n
  elif pressed[KeyUp]: sel = (sel - 1 + n) mod n
  elif pressed[KeyPageDown]: sel = min(n - 1, sel + page)
  elif pressed[KeyPageUp]: sel = max(0, sel - page)
  if sel != a.palSel:
    a.palSel = sel
    a.palSelKey = a.palItems[sel].paletteKey
    a.palFollow = true
    if a.palAvsList: a.paletteAvsPreview(a.palItems[sel])
  if pressed[KeyEnter] or pressed[NumpadEnter]:
    a.runPaletteItem(a.palItems[clamp(a.palSel, 0, n - 1)])

proc paletteOverlay(a: App) =
  ## The command palette: a search field over the commands found, opened
  ## with its top-left corner at the mouse and kept inside the window, in the look
  ## of Blender's menu search; the highlighted one runs with Enter or a
  ## click. In a submenu, a button left of the field goes back.
  let ui = a.ui
  const
    Pad = 6'f32
    FieldH = 30'f32
    Gap = 6'f32
    RowH = 26'f32
    IconW = 24'f32
    ArrowW = 22'f32
    SepW = 14'f32      ## a ▸ between a path's menus
    Radius = 6'f32
    MaxRows = 12
    Edge = 4'f32       ## kept clear between it and the window's edges
  let W = ui.size.x
  let H = ui.size.y
  let pw = max(120'f32, min(560'f32, W - Edge * 2))
  # Clamped as though all the rows showed, so the field stays put as
  # typing changes how many do.
  let fullH = Pad * 2 + FieldH + Gap + MaxRows.float32 * RowH
  let px = max(Edge, min(W - Edge - pw, floor(a.palAnchor.x)))
  let py = max(Edge, min(H - Edge - fullH, floor(a.palAnchor.y)))
  # The field's ground, drawn first: the field only draws its text.
  var fieldR = rect(px + Pad, py + Pad, pw - Pad * 2, FieldH)
  ui.roundRect(fieldR, colSearchField, 4)
  # The submenu open: its name on a button that goes back.
  if a.palTrail.len > 0:
    let name = ui.ellipsize("‹  " & a.palTrail[^1][0], pw * 0.4)
    let bw = ui.textSize(name).x + 20
    let br = rect(fieldR.x + 3, fieldR.y + 3, bw, FieldH - 6)
    let hov = ui.hover(br)
    ui.roundRect(br, if hov: blend(colPressed, colText, 0.12) else: colPressed, 3)
    ui.textIn(name, br, colText, h = CenterAlign)
    if hov and ui.pressed():
      ui.consumeClick()
      a.paletteUp()
    fieldR = rect(br.x + bw + 3, fieldR.y, fieldR.x + fieldR.w - br.x - bw - 3, FieldH)
  else:
    ui.icon("search16", vec2(fieldR.x + 14, fieldR.y + FieldH / 2), colTextDim)
  let before = a.palText
  let placeholder =
    if a.palAvsList: "Search visualizer presets…"
    elif a.palTrail.len > 0: "Search " & a.palTrail.mapIt(it[0]).join(PaletteSep) & "…"
    else: "Search…"
  let ev = ui.textField("palette", fieldR, a.palText, placeholder, framed = false,
                        lead = if a.palTrail.len > 0: 0'f32 else: 20'f32)
  ui.focusId = "palette"  # Enter and Tab end editing; this field keeps it
  if eeChanged in ev and a.palText != before:
    a.paletteReset()
    if a.palAvsList:
      # The preset found plays once typing pauses; with the search
      # emptied, the one playing is highlighted again.
      if a.palText.strip.len > 0: a.palAvsTypedAt = now()
      else:
        a.palAvsTypedAt = 0
        a.paletteAvsSelectCurrent()
  if a.palTextSet:
    a.palTextSet = false
    a.palText = a.palTextNext
    ui.selAnchor = 0  # all of it, so typing replaces it
    ui.caret = a.palText.len
  # The list, refreshed every frame: checkmarks follow what's toggled.
  a.palItems = a.paletteFind()
  let n = a.palItems.len
  # The highlighted command stays put while the list changes around it.
  if a.palSelKey.len > 0:
    for i, it in a.palItems:
      if it.paletteKey == a.palSelKey:
        a.palSel = i
        break
  a.palSel = clamp(a.palSel, 0, max(0, n - 1))
  if a.palAvsList and a.palAvsTypedAt > 0:
    if now() - a.palAvsTypedAt >= PaletteAvsTypeDelay:
      if n > 0: a.paletteAvsPreview(a.palItems[a.palSel])
      else: a.palAvsTypedAt = 0
    else: a.dirtyUntil = max(a.dirtyUntil, a.palAvsTypedAt + PaletteAvsTypeDelay + 0.02)
  let fit = int((H - Edge - py - Pad * 2 - FieldH - Gap) / RowH)
  let rows = clamp(min(fit, n), 1, MaxRows)
  a.palRows = rows
  let r = rect(px, py, pw, Pad * 2 + FieldH + Gap + rows.float32 * RowH)
  let listR = rect(px + Pad, py + Pad + FieldH + Gap, pw - Pad * 2, rows.float32 * RowH)
  a.palScroll = clamp(a.palScroll, 0, max(0, n - rows))
  if a.palCenter:
    a.palCenter = false
    a.palFollow = false
    a.palScroll = clamp(a.palSel - rows div 2, 0, max(0, n - rows))
  if a.palFollow:
    a.palFollow = false
    if a.palSel < a.palScroll: a.palScroll = a.palSel
    elif a.palSel >= a.palScroll + rows: a.palScroll = a.palSel - rows + 1
  if ui.hover(listR) and ui.scroll() != 0:
    a.palScroll = clamp(a.palScroll + (if ui.scroll() > 0: 3 else: -3), 0, max(0, n - rows))
    ui.scrollConsumed = true
  # Under the field, which went first to take the keys first: on the layer
  # below, last there. A soft shadow, a thin edge and the ground.
  ui.sk.pushLayer(NormalLayer)
  ui.roundRect(rect(r.x - 2, r.y + 3, r.w + 4, r.h + 5), colShadow, Radius + 6, feather = 14)
  ui.roundRect(r, colBorder, Radius)
  ui.roundRect(rect(r.x + 1, r.y + 1, r.w - 2, r.h - 2), colSearchBg, Radius - 1)
  ui.sk.popLayer()
  if n == 0:
    ui.textIn(if a.palText.strip.len > 0: (if a.palAvsList: "No presets found" else: "No commands found")
              else: "Empty",
      rect(listR.x + IconW, listR.y, listR.w - IconW, RowH), colTextDim)
  let shown = a.palTrail.len  # path entries the open submenu accounts for
  ui.sk.pushClipRect(listR)
  for row in 0 ..< rows:
    let i = a.palScroll + row
    if i >= n: break
    let it = a.palItems[i]
    let rr = rect(listR.x, listR.y + row.float32 * RowH, listR.w, RowH)
    let hov = ui.hover(rr)
    if hov and ui.pressed():
      ui.consumeClick()
      a.palPress = i
    let sel = i == a.palSel
    if sel: ui.roundRect(rr, colSearchSel, 4)
    elif hov: ui.roundRect(rr, colHover, 4)
    let fg = if not it.enabled: colTextDisabled elif sel: colWhite else: colText
    let dim = if not it.enabled: colTextDisabled elif sel: colSearchSelDim else: colTextDim
    if it.checked:
      ui.icon(if it.kind == mkRadio: "radio16" else: "check16",
        vec2(rr.x + IconW / 2 + 2, rr.y + RowH / 2),
        if not it.enabled: colTextDisabled elif sel: colWhite else: colAccent)
    # Shortcut or submenu arrow at the right, then the path (dim, a ▸ after
    # each menu) and the label; the path gives way first when it's narrow.
    var right = rr.x + rr.w - 8
    if it.kind == mkSub:
      ui.icon("arrow16", vec2(rr.x + rr.w - ArrowW / 2, rr.y + RowH / 2), fg)
      right = rr.x + rr.w - ArrowW - 4
    elif it.shortcut.len > 0:
      let sw = ui.textSize(it.shortcut, FontSmall).x
      ui.textIn(it.shortcut, rect(right - sw - 2, rr.y, sw + 2, RowH), dim, FontSmall,
        h = RightAlign)
      right -= sw + 16
    var x = rr.x + IconW + 4
    let labelW = ui.textSize(it.label).x
    var path = it.path[min(shown, it.path.len) .. ^1]
    let room = right - x - labelW
    if path.len > 0 and room > 40:
      proc crumbsW(p: seq[string]): float32 =
        for s in p: result += ui.textSize(s).x + SepW
      # The outer menus give way to "…" first, then the innermost shortens.
      if path.len > 1 and crumbsW(path) > room:
        var k = 1
        while k < path.high and crumbsW(@["…"] & path[k .. ^1]) > room: inc k
        path = @["…"] & path[k .. ^1]
      let others = crumbsW(path[0 ..< path.high])
      if others + crumbsW(path[^1 .. ^1]) > room:
        path[^1] = ui.ellipsize(path[^1], max(0'f32, room - others - SepW))
      for s in path:
        let sw = ui.textSize(s).x
        ui.textIn(s, rect(x, rr.y, sw + 2, RowH), dim)
        ui.icon("arrow16", vec2(x + sw + SepW / 2, rr.y + RowH / 2), dim)
        x += sw + SepW
    ui.textIn(ui.ellipsize(it.label, max(0'f32, right - x)), rect(x, rr.y, right - x, RowH), fg)
  ui.sk.popClipRect()
  # A thin scroll bar when the list runs past the rows shown.
  if n > rows:
    let th = max(16'f32, listR.h * rows.float32 / n.float32)
    let ty = listR.y + (listR.h - th) * a.palScroll.float32 / float32(n - rows)
    ui.roundRect(rect(r.x + r.w - 5, ty, 3, th), colBorder, 1.5)
  if ui.released() and a.palPress >= 0:
    let i = a.palPress
    a.palPress = -1
    let row = i - a.palScroll
    if i < n and row in 0 ..< rows and
       ui.mouse.inside(rect(listR.x, listR.y + row.float32 * RowH, listR.w, RowH)):
      a.palSel = i
      a.palSelKey = a.palItems[i].paletteKey
      ui.consumeClick()
      a.runPaletteItem(a.palItems[i])
  elif not ui.down(): a.palPress = -1
  # A press outside closes it, without reaching anything beneath.
  if (ui.pressed() or ui.pressed(MouseRight)) and not ui.mouse.inside(r):
    a.closePalette()
    ui.consumeClick()

# --- subtitle placement ------------------------------------------------------

const
  SubMoveStep = 2'f32        ## Shift+arrows, screen pixels
  SubScaleStep = 0.1'f32     ## Shift+Numpad +/-
  SubMarginX = 19            ## mpv's sub-margin-x / sub-margin-y defaults
  SubMarginY = 34
  OsdMargin = 16'f32         ## mpv's osd-margin-x / osd-margin-y defaults
  OsdOutline = 1.65'f32      ## osd-outline-size
  OsdBarW = 75'f32           ## osd-bar-w / -h (percent), -align-x / -y
  OsdBarH = 3.125'f32
  OsdBarAlign = (x: 0'f32, y: 0.5'f32)
  OsdBarOutline = 0.5'f32    ## osd-bar-outline-size
  OsdBarMarkerMin = 1.6'f32  ## osd-bar-marker-min-size

proc alignSubs(a: App, x, y: int) =
  ## Re-aligning drops the nudge: it was relative to the old anchor.
  a.subs.alignX = x
  a.subs.alignY = y
  a.subs.offset = vec2(0, 0)
  const names = [["Top Left", "Top", "Top Right"], ["Left", "Middle", "Right"],
                 ["Bottom Left", "Bottom", "Bottom Right"]]
  a.osd("Subtitles: " & names[y][x])

proc moveSubs(a: App, d: Vec2) =
  a.subs.offset += d
  a.osd(&"Subtitle offset: {int(a.subs.offset.x)}, {int(a.subs.offset.y)}")

proc scaleSubs(a: App, dir: float32) =
  a.subs.scale = clamp(round((a.subs.scale + dir * SubScaleStep) * 10) / 10, 0.2'f32, 5'f32)
  let path = a.player.path
  if a.player.loaded and path.len > 0:
    # Reloaded first so sizes other players remembered meanwhile survive.
    a.subScales = loadSubScales()
    if a.subs.scale == 1: a.subScales.del(path)
    else: a.subScales.remember(path, a.subs.scale)
    a.subScales.save()
  a.osd(&"Subtitle size: {int(round(a.subs.scale * 100))}%")

proc shiftSubDelay(a: App, dir: float) =
  ## Subtitles Earlier / Later: the file's own shift, on top of Options'
  ## delay (syncSettings hands mpv the sum), remembered like the size.
  let step = max(1.0, a.cfg.subDelayStep)
  a.subs.delay = clamp(round(a.subs.delay + dir * step), -600_000.0, 600_000.0)
  let path = a.player.path
  if a.player.loaded and path.len > 0:
    # Reloaded first so delays other players remembered meanwhile survive.
    a.subDelays = loadSubDelays()
    if a.subs.delay == 0: a.subDelays.del(path)
    else: a.subDelays.remember(path, a.subs.delay)
    a.subDelays.saveSubDelays()
  let total = int(round(a.cfg.subDelay + a.subs.delay))
  a.osd("Subtitle delay: " & (if total > 0: "+" else: "") & $total & " ms")

proc subPadding(a: App): tuple[l, r, t, b: float32] =
  ## mpv can't shift centered subtitles, but text subtitles are laid out on
  ## the whole render target while video-margin-ratio keeps the video out of
  ## its margins: padding one side of the target moves them by half of it.
  let o = a.subs.offset
  if a.subs.alignX == 1:
    result.l = max(0, -2 * o.x)
    result.r = max(0, 2 * o.x)
  if a.subs.alignY == 1:
    result.t = max(0, -2 * o.y)
    result.b = max(0, 2 * o.y)

proc marginFill(a: App, target: (int, int), mx, my: (int, int)): (float32, float32) =
  ## video-scale-x/y that stretch mpv's aspect-fitted video over the whole
  ## box left inside the margins: mpv only honors the margins with
  ## keepaspect, and keepaspect would otherwise undo the frame's own aspect
  ## (Stretch, Increase Width...). Mirrors aspect_calc_panscan, plus half a
  ## pixel so mpv's truncation lands on the box edge.
  let (dw, dh) = (a.player.videoW.float32, a.player.videoH.float32)
  if dw <= 0 or dh <= 0: return (1'f32, 1'f32)
  let boxW = target[0] - mx[0] - mx[1]
  let boxH = target[1] - my[0] - my[1]
  var fw = boxW
  var fh = int(boxW.float32 / dw * dh)
  if fh > boxH or fh < a.player.videoH:
    let tw = int(boxH.float32 / dh * dw)
    if tw <= boxW:
      fh = boxH
      fw = tw
  ((boxW.float32 + 0.5) / max(1, fw).float32, (boxH.float32 + 0.5) / max(1, fh).float32)

const OsdPlayResY = 288.0  ## mpv's canvas height for the OSD and text subtitles

proc lrint(x: float): float =
  ## C's lrint under the default rounding mode: halves go to the even side.
  let f = floor(x)
  if x - f > 0.5 or (x - f == 0.5 and (int64(f) and 1) != 0): f + 1 else: f

proc subMarginPx(marginX, w, h, cw, ch: int): float =
  ## Pixels between a left/right-anchored text subtitle and the target's edge
  ## for --sub-margin-x=marginX, in a w x h target holding a cw x ch video:
  ## mpv truncates the margin to 288-high units, rescales it to its
  ## video-aspect PlayResX (sd_ass configure_ass) and libass maps those
  ## units over the video fitted into the target (fit_width).
  let resX = float(int(OsdPlayResY * (float(cw) / float(ch))))
  let units = lrint(float(int(float(marginX) * OsdPlayResY / 720)) * resX / 384)
  let fit = if cw * h >= ch * w: float(w) else: float(cw) * float(h) / float(ch)
  units * fit / resX

proc unitsOpt(units: int): int =
  ## Smallest margin option mpv truncates to `units` 288-high units.
  int(ceil(float(units) * 720 / OsdPlayResY + 0.1))

proc osdLayout(alignX, marginX: int, target: (int, int), mx, my: (int, int)):
    tuple[target, x, y: (int, int), subMarginX: int, unit: float, props: string] =
  ## The OSD is laid out on the whole (padded) target: counter-scale and
  ## re-place it so it keeps the look and spot it has on the unpadded video.
  ## Its canvas is 288 units high (PlayResX = 288 * aspect, truncated) and
  ## mpv truncates its margins to whole units, ~2 pixels or more, so a padded
  ## target gets extra pixels on both sides of each axis, chosen so whole
  ## units land on the spot. They leave centered subtitles in place; anchored
  ## ones get their sub-margin-x redone to stay put. Returns the grown target
  ## and margins, the subtitles' margin option, the factor that undoes the
  ## padding's growth of OSD sizes and the OSD property settings (but for
  ## osd-scale and osd-outline-size, see osdSizes).
  let (cw, ch) = (target[0] - mx[0] - mx[1], target[1] - my[0] - my[1])
  result = (target, mx, my, marginX, 1.0, "")
  if cw <= 0 or ch <= 0: return
  let (vw, vh) = (float(cw), float(ch))
  proc playResX(w, h: float): float = float(int(OsdPlayResY * (w / h)))
  const marginUnits = int(OsdMargin * OsdPlayResY / 720)  # mpv's own text margin
  # Where the text sits on the unpadded video, in target pixels.
  let textX = float(marginUnits) * vw / playResX(vw, vh)
  let textY = float(marginUnits) * vh / OsdPlayResY
  # Where the anchored subtitles sit, from the video's left edge.
  proc subX(m, w, h, left: int): float =
    let px = subMarginPx(m, w, h, cw, ch)
    (if alignX == 0: px else: float(w) - px) - float(left)
  let subRef = subX(marginX, target[0], target[1], mx[0])
  let padded = mx[0] + mx[1] + my[0] + my[1] > 0
  # Each extra pixel moves the spot by one but also grows the units the
  # margin is made of, so the farther the margin, the more pixels it takes
  # to sweep a whole unit; anchored subtitles' units add their own period.
  let (w0, h0) = (float(target[0]), float(target[1]))
  let (ux0, uy0) = (w0 / playResX(w0, h0), h0 / OsdPlayResY)
  let slowX = max(0.08, 1 - 2 * (textX + float(mx[0])) / ux0 / playResX(w0, h0))
  let slowY = max(0.08, 1 - 2 * (textY + float(my[0])) / uy0 / OsdPlayResY)
  let spanX = if not padded: 0 else: min(400, max(64, max(int(24 * uy0), int(32 / slowX))))
  let spanY = if not padded or my[0] + my[1] == 0: 0 else: min(400, max(32, int(32 / slowY)))
  var best = (score: Inf, ex: 0, ey: 0, ml: marginUnits, mv: marginUnits, sm: marginX)
  for ey in 0 .. spanY:
    for ex in 0 .. spanX:
      let left = mx[0] + ex
      let (w, h) = (target[0] + 2 * ex, target[1] + 2 * ey)
      let (ux, uy) = (float(w) / playResX(float(w), float(h)), float(h) / OsdPlayResY)  # pixels per unit
      let (x, y) = (textX + float(left), textY + float(my[0] + ey))
      let (ml, mv) = (int(round(x / ux)), int(round(y / uy)))
      var err = max(abs(float(ml) * ux - x), abs(float(mv) * uy - y))
      var sm = marginX
      if alignX != 1 and ex > 0:
        # Redo the subtitles' margin for the moved edge: try the unit counts
        # around the one that would put them back.
        let need = (if alignX == 0: subRef + float(left) else: float(w - left) - subRef)
        var subErr = Inf
        let perUnit = subMarginPx(unitsOpt(8), w, h, cw, ch) / 8  # pixels per 288-high unit, roughly
        let k = int(need / perUnit)
        for kk in max(0, k - 2) .. k + 2:
          let m = unitsOpt(kk)
          let e = abs(subX(m, w, h, left) - subRef)
          if e < subErr: (subErr, sm) = (e, m)
        err = max(err, 2 * subErr)  # the subtitles are what's being watched
      let score = err + 0.001 * float(ex + ey)  # equal fits: less padding
      if score < best.score: best = (score, ex, ey, ml, mv, sm)
  let (ex, ey) = (best.ex, best.ey)
  result.target = (target[0] + 2 * ex, target[1] + 2 * ey)
  result.x = (mx[0] + ex, mx[1] + ex)
  result.y = (my[0] + ey, my[1] + ey)
  result.subMarginX = best.sm
  let (w, h) = (float(result.target[0]), float(result.target[1]))
  let (resX0, resX) = (playResX(vw, vh), playResX(w, h))
  let f = vh / h  # undoes the taller canvas's bigger units
  let barOutline = OsdBarOutline * f
  let barW = OsdBarW * vw / w
  let barH = max(0.1, OsdBarH * f)
  proc align(a, frame0, unit0, offset, frame, unit: float, obj, border: float): float =
    ## osd-bar-align that puts the bar where `a` puts it on the unpadded
    ## video (mirrors mpv's get_align; frames in units, units in pixels).
    let (obj0, border0) = (obj * unit / unit0, border * unit / unit0)
    let pos0 = border0 + (frame0 - 2 * border0 - obj0) / 2 * (1 + a)
    let pos = (pos0 * unit0 + offset) / unit
    let free = (frame - 2 * border - obj) / 2
    if free <= 0: a else: clamp((pos - border - free) / free, -1.0, 1.0)
  let barX = align(OsdBarAlign.x, resX0, vw / resX0, float(result.x[0]), resX, w / resX,
                   resX * barW / 100, barOutline)
  let barY = align(OsdBarAlign.y, OsdPlayResY, vh / OsdPlayResY, float(result.y[0]), OsdPlayResY,
                   h / OsdPlayResY, OsdPlayResY * barH / 100, barOutline)
  let markerMin = OsdBarMarkerMin * f
  result.unit = f
  result.props = &"osd-margin-x={unitsOpt(best.ml)}|osd-margin-y={unitsOpt(best.mv)}|" &
    &"osd-bar-w={barW:.6f}|osd-bar-h={barH:.6f}|osd-bar-align-x={barX:.6f}|" &
    &"osd-bar-align-y={barY:.6f}|osd-bar-outline-size={barOutline:.6f}|" &
    &"osd-bar-marker-min-size={markerMin:.6f}"

proc osdSizes(a: App, frameH: float, unit = 1.0): string =
  ## osd-scale and osd-outline-size for an OSD over a frame frameH pixels
  ## high (unit: see osdLayout). Options > Interface > OSD scaling sizes the
  ## text; unless it scales with the window, text and outline keep the size
  ## they have on a 720 pixel high frame.
  let fixed = if a.cfg.osdScaleByWindow: 1.0 else: 720 / max(1.0, frameH)
  let text = clamp(a.cfg.osdScale, OsdScaleMin, OsdScaleMax) * fixed * unit
  &"osd-scale={text:.6f}|osd-outline-size={OsdOutline * fixed * unit:.6f}"

proc applySubLayout(a: App, video: Vec2, pad: tuple[l, r, t, b: float32],
                    target: (int, int)): tuple[x, y: (int, int), target: (int, int)] =
  ## Pushes the placement for a video drawn `video` pixels big into a
  ## `target` pixels big render target, returning the margins (target
  ## pixels) mpv keeps the video out of and the target size, which the OSD
  ## placement may grow by a few pixels. The anchored
  ## cases use mpv's own margins, in scaled pixels: 720 of them span the
  ## height, and text subtitles' 384x288 canvas makes 960 span the width.
  let s = a.subs
  let full = video + vec2(pad.l + pad.r, pad.t + pad.b)
  let (kx, ky) = (full.x / 960, full.y / 720)
  let marginX0 =
    case s.alignX
    of 0: max(0, int(round(SubMarginX + s.offset.x / kx)))
    of 2: max(0, int(round(SubMarginX - s.offset.x / kx)))
    else: SubMarginX
  let marginY = if s.alignY == 0: max(0, int(round(SubMarginY + s.offset.y / ky))) else: SubMarginY
  let pos = if s.alignY == 2: clamp(100 + s.offset.y / video.y * 100, 0'f32, 150'f32) else: 100'f32
  # Whole target pixels per margin; the ratios carry an extra half pixel so
  # mpv's truncation (calc_margin) lands on exactly these.
  let mx0 = (int(round(pad.l / full.x * target[0].float32)), int(round(pad.r / full.x * target[0].float32)))
  let my0 = (int(round(pad.t / full.y * target[1].float32)), int(round(pad.b / full.y * target[1].float32)))
  let fitKey = &"{s.alignX}|{s.alignY}|{marginX0}|{target}|{mx0}|{my0}"
  if a.osdFit.key != fitKey:
    let (t, x, y, m, u, props) = osdLayout(s.alignX, marginX0, target, mx0, my0)
    a.osdFit = (fitKey, t, x, y, m, u, props)
  let (target, mx, my) = (a.osdFit.target, a.osdFit.x, a.osdFit.y)
  let osd = a.osdFit.props & "|" & a.osdSizes(video.y, a.osdFit.unit)
  let marginX = a.osdFit.subMarginX
  # Subtitles scale with the target height; keep padding from growing them.
  let scale = s.scale * float32(target[1] - my[0] - my[1]) / target[1].float32
  proc ratio(m, size: int): float32 = (if m > 0: (m.float32 + 0.5) / size.float32 else: 0)
  let ratios = (l: ratio(mx[0], target[0]), r: ratio(mx[1], target[0]),
                t: ratio(my[0], target[1]), b: ratio(my[1], target[1]))
  let padded = mx[0] + mx[1] + my[0] + my[1] > 0
  result = (mx, my, target)
  let (fillX, fillY) = if padded: a.marginFill(target, mx, my) else: (1'f32, 1'f32)
  let key = &"{s.alignX}|{s.alignY}|{marginX}|{marginY}|{pos:.3f}|{scale:.4f}|" &
    &"{ratios.l:.5f}|{ratios.r:.5f}|{ratios.t:.5f}|{ratios.b:.5f}|{fillX:.6f}|{fillY:.6f}|{osd}"
  if key == a.subsKey: return
  a.subsKey = key
  let h = a.player.h
  h.setProp("sub-align-x", ["left", "center", "right"][s.alignX])
  h.setProp("sub-align-y", ["top", "center", "bottom"][s.alignY])
  h.setProp("sub-margin-x", $marginX)
  h.setProp("sub-margin-y", $marginY)
  h.setProp("sub-pos", pos)
  h.setProp("sub-scale", scale)
  h.setProp("video-margin-ratio-left", ratios.l)
  h.setProp("video-margin-ratio-right", ratios.r)
  h.setProp("video-margin-ratio-top", ratios.t)
  h.setProp("video-margin-ratio-bottom", ratios.b)
  # Unpadded, keepaspect stays off: the target already has the frame's aspect.
  h.setProp("keepaspect", padded)
  h.setProp("video-scale-x", fillX)
  h.setProp("video-scale-y", fillY)
  for kv in osd.split('|'):
    if kv.len > 0:
      let p = kv.split('=')
      h.setProp(p[0], p[1])

const PanMenuLabels: array[kaCenter .. kaPanReset, string] = [
  "Center", "Move Up", "Move Down", "Move Left", "Move Right", "0 Degrees",
  "Rotate Clockwise", "Rotate Counter-clockwise", "Restore Size", "Increase Size",
  "Decrease Size", "Increase Width", "Decrease Width", "Increase Height",
  "Decrease Height", "Reset"]

proc runAction(a: App, act: KeyAction) =
  ## Carries out a rebindable command (Options > Player > Keys). View toggles
  ## and Pan/Rotate/Scale go through the menu actions so the window-resizing
  ## side effects live in one place.
  case act
  of kaOpenFile: a.openFileDialog()
  of kaLoadSubtitle:
    if a.player.loaded:
      a.ask(dkOpenFile, "subtitle", "Load Subtitle", exts = @SubtitleExtensions,
        filterName = "Subtitles")
  of kaLoadAudio:
    if a.player.loaded:
      a.ask(dkOpenFile, "audio", "Load Audio Track", exts = @MediaExtensions,
        filterName = "Audio files")
  of kaOpenClipboard: a.openFromClipboard()
  of kaCopyClipboard: a.copyToClipboard()
  of kaCopyTimeLink: a.copyTimeLink()
  of kaClose: a.closeFile()
  of kaSave: a.saveMedia()
  of kaScreenshot: a.screenshot()
  of kaProperties: a.showOverlay(ovProperties)
  of kaExit: a.window.closeRequested = true
  of kaPlayPause: a.playPause()
  of kaStop: a.runMenuPath(@["Play", "Stop"])
  of kaFrameForward: a.frameStep(true)
  of kaFrameBack: a.frameStep(false)
  of kaFaster: a.changeRate(1)
  of kaSlower: a.changeRate(-1)
  of kaJumpTo: a.showJumpTo()
  of kaRepeatForever: a.runMenuPath(@["Play", "Repeat", "Enabled"])
  of kaRepeatPingPong: a.runMenuPath(@["Play", "Repeat", "Ping-Pong"])
  of kaVolumeUp: a.volumeStep(true)
  of kaVolumeDown: a.volumeStep(false)
  of kaMute: a.setMute(not a.player.muted)
  of kaNextAudio: a.cycleTrack("aid", true)
  of kaPrevAudio: a.cycleTrack("aid", false)
  of kaNextSub: a.cycleTrack("sid", true)
  of kaPrevSub: a.cycleTrack("sid", false)
  of kaJumpForward: a.seekRelative(a.cfg.seekStep)
  of kaJumpBack: a.seekRelative(-a.cfg.seekStep)
  of kaGoBeginning: a.seekTo(0)
  of kaGoEnd: a.goToEnd()
  of kaSeek10 .. kaSeek90:
    if a.player.loaded:
      let k = act.ord - kaSeek10.ord + 1
      if a.isSlave: a.seekTo(a.player.duration * k.float / 10)
      else:
        a.player.stopped = false
        a.player.seekPercent(float(k * 10))
        a.syncSend("seek", $(a.player.duration * k.float / 10), "true")
  of kaNextChapter: a.chapterStep(1)
  of kaPrevChapter: a.chapterStep(-1)
  of kaNextFile: a.navigate(1)
  of kaPrevFile: a.navigate(-1)
  of kaAddBookmark: a.addBookmark(a.player.timePos)
  of kaRemoveFromPlaylist:
    # A clicked playlist keeps the key; otherwise a bookmark right here goes first.
    let i = if a.plFocused and a.cfg.showPlaylist: -1 else: a.bookmarkHere()
    if i >= 0: a.removeBookmark(a.fileBookmarks[i].time)
    elif a.cfg.showPlaylist: a.removeSelected()
  of kaSubTopLeft .. kaSubBottomRight:
    # The numpad as a 3x3 grid.
    let i = act.ord - kaSubTopLeft.ord
    a.alignSubs(i mod 3, i div 3)
  of kaSubUp: a.moveSubs(vec2(0, -SubMoveStep))
  of kaSubDown: a.moveSubs(vec2(0, SubMoveStep))
  of kaSubMoveLeft: a.moveSubs(vec2(-SubMoveStep, 0))
  of kaSubMoveRight: a.moveSubs(vec2(SubMoveStep, 0))
  of kaSubBigger: a.scaleSubs(1)
  of kaSubSmaller: a.scaleSubs(-1)
  of kaSubEarlier: a.shiftSubDelay(-1)
  of kaSubLater: a.shiftSubDelay(1)
  of kaCompact: a.setCompact(not a.cfg.compactMode)
  of kaSeekBar: a.runMenuPath(@["View", "Seek Bar"])
  of kaControls: a.runMenuPath(@["View", "Controls"])
  of kaStatus: a.runMenuPath(@["View", "Status"])
  of kaCycleBars, kaCycleBarsBack: a.cycleBars(if act == kaCycleBars: 1 else: -1)
  of kaPlaylist: a.runMenuPath(@["View", "Playlist"])
  of kaFindPlaylist: a.openPlaylistFind()
  of kaNewPlaylist:
    if not a.editLocked:
      a.setPlaylistShown(true)
      discard a.newPlaylist()
  of kaClosePlaylist: (if a.cfg.showPlaylist: a.closeTab(a.tabView))
  of kaRestorePlaylist:
    a.setPlaylistShown(true)
    a.restoreTab()
  of kaRenamePlaylist: (if a.cfg.showPlaylist: a.startRename(a.tabView))
  of kaNextPlaylist, kaPrevPlaylist:
    a.setPlaylistShown(true)
    a.stepTab(if act == kaNextPlaylist: 1 else: -1)
  of kaShowPlaying:
    a.setPlaylistShown(true)
    a.showPlaying()
  of kaUndoPlaylist, kaRedoPlaylist: a.undoRedo(act == kaRedoPlaylist)
  of kaQueue: (if a.cfg.showPlaylist: a.queueSelected())
  of kaUnqueue: (if a.cfg.showPlaylist: a.unqueueSelected())
  of kaAddClipboardPlaylist: a.addFromClipboard()
  of kaSubEditor: a.runMenuPath(@["View", "Subtitle Editor"])
  of kaRunLog: a.runMenuPath(@["View", "Run Log"])
  of kaLibrary: a.runMenuPath(@["View", "Library"])
  of kaSearchLibrary: a.openLibrarySearch()
  of kaShowOsd: a.runMenuPath(@["View", "Show OSD"])
  of kaFullScreen: a.setFullscreen(not a.fullscreen)
  of kaOptions: a.showOverlay(ovOptions)
  of kaShortcuts: a.showOverlay(ovShortcuts)
  of kaCommandPalette: a.showPalette()
  of kaCenter .. kaPanReset:
    a.runMenuPath(@["View", "Pan, Rotate & Zoom", PanMenuLabels[act]])

proc rectKeys(a: App): bool  # rectangle drawing, below

proc libraryKeys(a: App): bool  # below

const
  TypingKeys = {Key0 .. KeyZ, KeyBacktick, KeyMinus, KeyEqual, KeyLeftBracket, KeyRightBracket,
                KeyBackslash, KeySemicolon, KeyApostrophe, KeyComma, KeyPeriod, KeySlash,
                Numpad0 .. Numpad9}
    ## The keys that type into typeAhead (Space too, once it has begun);
    ## the numpad's digits type while Num Lock is on, else do nothing
  TypePause = 1.0  ## seconds without typing after which typing starts over

proc typeJump(a: App, stop: PanelStop) =
  ## Selects the row of that list or column whose name begins with what was
  ## typed (typeText): for a first letter the next one after the row
  ## selected (the same letter again goes on to the next), else from the
  ## row selected on, round the end. A letter typed over and over that no
  ## name begins with goes on through those beginning with the letter.
  var names: seq[string]
  var cur = -1
  var nodes: seq[LibNode]
  var fileRows: seq[int]
  case stop
  of psEntries:
    for p in a.playlist: names.add a.rowName(p)
    cur = a.plSelected
  of psPlaylists:
    names = a.tabNames
    cur = a.tabView
  of psLibraries:
    nodes = a.libTreeRows
    for nd in nodes:
      names.add(if nd.lib.len == 0: "All" elif nd.folder.len == 0: nd.lib else: nd.folder.lastPathPart)
    cur = a.libNodeIndex(nodes)
  of psFiles:
    let at = a.libCursorRow
    for i, id in a.libView:
      if id < 0: continue
      if i == at: cur = names.len
      names.add a.library.files[id].displayName
      fileRows.add i
  of psNone: return
  let n = names.len
  if n == 0: return
  if cur notin 0 ..< n: cur = -1
  proc firstFrom(prefix: string, start: int): int =
    for k in 0 ..< n:
      let i = (start + k) mod n
      if unicode.toLower(names[i]).startsWith(prefix): return i
    -1
  let typed = a.typeText.toRunes
  let next = cur + 1  # 0 with none selected
  var hit = if typed.len == 1: firstFrom(a.typeText, next) else: firstFrom(a.typeText, max(cur, 0))
  if hit < 0 and typed.len > 1 and typed.allIt(it == typed[0]): hit = firstFrom($typed[0], next)
  if hit < 0: return
  case stop
  of psEntries:
    a.selectOnly(hit)
    a.plReveal = true
  of psPlaylists: (if hit != a.tabView: a.showTab(hit))
  of psLibraries:
    a.libPick(nodes[hit].lib, nodes[hit].folder)
    a.libCatReveal = true
  of psFiles: a.libSelectRow(fileRows[hit])
  of psNone: discard

proc typeAhead(a: App): bool =
  ## While the playlist or the library has the keyboard (typingStop),
  ## typing jumps to the row whose name begins with what was typed (see
  ## typeJump), and the keys without a modifier don't run their commands
  ## (letters, digits, punctuation; the arrows only do what the list does
  ## with them) until Escape gives them back. Shift with a key that has a
  ## command runs it. True when the keys were taken.
  let stop = a.typingStop
  if stop == psNone or a.menus.isOpen: return
  let w = a.window
  let mods = w.heldMods
  if mods notin [{}, {kmShift}]: return
  let pressed = w.buttonPressed
  let t = now()
  if a.typeStop != stop.ord or t - a.typeAt > TypePause: a.typeText = ""
  var typing = false
  for k in TypingKeys:
    if pressed[k]: typing = true
  if pressed[KeySpace] and a.typeText.len > 0: typing = true  # "the b": on past the space
  let arrows = mods == {} and (pressed[KeyUp] or pressed[KeyDown] or pressed[KeyLeft] or pressed[KeyRight])
  if not typing and not arrows:
    # A key no button stands for (one only some layouts have) types too.
    if a.ui.typedPending.len == 0 or w.pressedKey != ButtonUnknown: return
    typing = true
  if mods == {kmShift} and a.cfg.pressedAction(w).ok: return
  if a.panelStop == psNone:
    # The panel was clicked, not one of its lists: its list takes the keys.
    a.focusPanel(stop)
    if a.playlistKeys() or a.libraryKeys(): return true
  if not typing: return true  # arrows the list has no use for do nothing
  var text = ""
  for r in a.ui.typedPending.runes:
    if r.int >= 0x20 and r.int != 0x7F: text.add $r
  if text.len == 0: return true
  a.typeText.add unicode.toLower(text)
  a.typeAt = t
  a.typeStop = stop.ord
  a.typeJump(stop)
  a.dirtyUntil = max(a.dirtyUntil, now() + 0.1)
  true

proc menuKeyAt(a: App, row, area: Rect): Vec2 =
  ## Where the context menu key opens a list's menu: under the row, as far
  ## as it shows in the list; at the list's top when it's out of view.
  if row.h > 0 and row.y + row.h > area.y and row.y < area.y + area.h:
    vec2(row.x + 16, clamp(row.y + row.h, area.y, area.y + area.h))
  else: vec2(area.x + 16, area.y)

proc menuKey(a: App): bool =
  ## The context menu key (Menu): the menu that right-clicking what has the
  ## keyboard opens, on the selection: the subtitle editor's line, the
  ## playlist shown (its side column), the playlist's entries, the library
  ## or folder picked, the Library's files; else the video's (with Shift:
  ## the menu bar's, as Shift+right-click), at the pointer when it's over
  ## the video, else in its middle. Pressed again, it closes the menu.
  let w = a.window
  if not w.buttonPressed[KeyMenu] or w.heldMods notin [{}, {kmShift}] or
      a.cfg.pressedAction(w).ok:
    return
  if a.menus.isOpen:
    a.menus.close()
    return true
  var pos: Vec2
  let stop = a.typingStop
  if a.seFocused and a.cfg.showSubEditor and a.seRows.h > 0:
    a.ctxMenu = cmSubEditor
    pos = a.menuKeyAt(a.seSelRect, a.seRows)
  elif stop == psPlaylists:
    a.ctxTab = a.tabView
    a.ctxMenu = cmPlaylistTab
    pos = a.menuKeyAt(if a.tabView < a.tabRects.len: a.tabRects[a.tabView] else: Rect(), a.tabStrip)
  elif stop == psEntries:
    a.ctxMenu = cmPlaylist
    pos = a.menuKeyAt(a.plSelRect, a.plListRect)
  elif stop == psLibraries:
    let nodes = a.libTreeRows
    let at = a.libNodeIndex(nodes)
    if at >= 0:
      a.libCtx = if nodes[at].lib.len == 0 or nodes[at].folder.len == 0: lcLibrary else: lcFolder
      a.libCtxName = nodes[at].lib
      a.libCtxFolder = nodes[at].folder
    else: a.libCtx = lcBlank
    a.ctxMenu = cmLibrary
    pos = a.menuKeyAt(a.libPickedRect, a.libCatRect)
  elif stop == psFiles:
    a.libCtx = lcFiles
    a.ctxMenu = cmLibrary
    pos = a.menuKeyAt(a.libCursorRect, a.libListRect)
  else:
    let v = a.videoRect
    a.ctxMenu = if w.shiftDown: cmVideoShift else: cmVideo
    pos = if w.mouseInside and a.ui.mouse.inside(v): a.ui.mouse else: v.xy + v.wh / 2
  a.menus.openContext(pos, keyboard = true)
  a.dirtyUntil = max(a.dirtyUntil, now() + 0.1)
  true

proc menuNavKeys(a: App): bool =
  ## The arrows, Home, End and Enter move through the open menus and run
  ## their items, instead of running their commands. True when taken.
  if not a.menus.isOpen: return
  let pressed = a.window.buttonPressed
  for (b, k) in [(KeyUp, mkeyUp), (KeyDown, mkeyDown), (KeyHome, mkeyHome), (KeyEnd, mkeyEnd),
                 (KeyLeft, mkeyLeft), (KeyRight, mkeyRight), (KeyEnter, mkeyEnter),
                 (NumpadEnter, mkeyEnter)]:
    if pressed[b]:
      a.menus.pressKey(k)
      result = true
  if result: a.dirtyUntil = max(a.dirtyUntil, now() + 0.1)

proc panelTab(a: App): bool =
  ## Tab / Shift+Tab: the keyboard to the next or previous place shown (see
  ## panelStops), round the end, unless a command has the key.
  let w = a.window
  if not w.buttonPressed[KeyTab] or a.ui.focusId.len > 0: return
  let mods = w.heldMods
  if mods notin [{}, {kmShift}] or a.cfg.pressedAction(w).ok: return
  let stops = a.panelStops
  if stops.len == 0: return
  let back = kmShift in mods
  let at = stops.find(a.panelStop)
  let next =
    if at < 0: (if back: stops.high else: 0)
    else: (at + (if back: stops.high else: 1)) mod stops.len
  a.focusPanel(stops[next])
  true

proc subEditorKeys(a: App, typing: bool): bool =
  ## The subtitle editor's keys: with typing, while one of its fields has
  ## the keyboard (they take every key but these); else while it was
  ## clicked last. True when a key was taken.
  if not a.cfg.showSubEditor: return
  let w = a.window
  let pressed = w.buttonPressed
  let ui = a.ui
  let f = ui.focusId
  let mods = w.heldMods
  if not typing and not a.seFocused: return
  # Its Ctrl keys, typing or not.
  if mods == {kmCtrl} or mods == {kmCtrl, kmShift}:
    let shift = kmShift in mods
    if pressed[KeyS]:
      if shift: a.seSaveAs() else: a.seSave()
      return true
    if pressed[KeyZ] or pressed[KeyY]:
      if typing and f != "se-find" and f != "se-replace": ui.focusId = ""
      if typing and (f == "se-find" or f == "se-replace"): return true  # its own text
      a.seUndoStep(redo = pressed[KeyY] or shift)
      return true
    if pressed[KeyF] or pressed[KeyH]:
      ui.focusId = if pressed[KeyH]: "se-replace" else: "se-find"
      ui.focusFresh = true
      a.seFocused = true
      return true
  if typing:
    # A cell: Escape puts it back, Tab goes on to the next one, Up and Down
    # to the line above or below (subEditorPanel acts on seEditKey).
    if f == "se-cell":
      if pressed[KeyEscape]: a.seEditKey = "esc"
      elif pressed[KeyTab]: a.seEditKey = if w.shiftDown: "backtab" else: "tab"
      elif pressed[KeyUp] and mods == {}: a.seEditKey = "up"
      elif pressed[KeyDown] and mods == {}: a.seEditKey = "down"
    if f == "se-find" or f == "se-replace":
      if pressed[KeyEscape]:
        ui.focusId = ""
      elif f == "se-find" and (pressed[KeyEnter] or pressed[NumpadEnter] or pressed[KeyF3]):
        a.seFindGo(if w.shiftDown: -1 else: 1)
        a.seFindKeep = true
      elif f == "se-replace" and (pressed[KeyEnter] or pressed[NumpadEnter]):
        a.seReplaceOne()
        a.seFindKeep = true
        ui.focusId = "se-replace"
      elif f == "se-find" and (pressed[KeyDown] or pressed[KeyUp]):
        a.seFindGo(if pressed[KeyUp]: -1 else: 1)
    return true
  if a.seFind.len > 0 and pressed[KeyF3] and mods in [{}, {kmShift}]:
    a.seFindGo(if kmShift in mods: -1 else: 1)
    return true
  let n = a.seDoc.lines.len
  let page = max(1, int(a.seRows.h / SeRowH) - 1)
  template go(i: int) =
    if n > 0: a.seSelect(i)
    return true
  if mods == {}:
    if pressed[KeyUp]: go(max(0, a.seSel - 1))
    if pressed[KeyDown]: go(min(n - 1, a.seSel + 1))
    if pressed[KeyPageUp]: go(max(0, a.seSel - page))
    if pressed[KeyPageDown]: go(min(n - 1, a.seSel + page))
    if pressed[KeyHome]: go(0)
    if pressed[KeyEnd]: go(n - 1)
    if pressed[KeyEnter] or pressed[NumpadEnter] or pressed[KeyF2]:
      if a.seSel in 0 ..< n: a.seEditCell(a.seSel, "Text")
      return true
    if pressed[KeyInsert]: (a.seInsert(true); return true)
    if pressed[KeyDelete]: (a.seDelete(); return true)
    if pressed[KeyLeftBracket]: (a.seSetTime(false); return true)
    if pressed[KeyRightBracket]: (a.seSetTime(true); return true)
    if pressed[KeyEscape]:
      a.seFocused = false
      return true
  if mods == {kmShift} and pressed[KeyInsert]: (a.seInsert(false); return true)
  if mods == {kmCtrl}:
    if pressed[KeyD]: (a.seDuplicate(); return true)
    if pressed[KeyK]: (a.seSplit(); return true)
    if pressed[KeyJ]: (a.seJoin(); return true)

proc handleKeys(a: App) =
  let w = a.window
  let pressed = w.buttonPressed
  if a.rectKeys(): return
  if a.overlay == ovPalette:
    a.paletteKeys()
    return
  # An open menu takes the arrows and Enter.
  if a.menuNavKeys(): return

  # The tracker panel's field takes the keys while it's being typed in.
  if a.tkOpen and a.ui.focusId.startsWith("tk-"):
    if pressed[KeyEscape]: a.setTrackerPanel(false)
    return
  # A tab's name being edited takes them all; Escape leaves it as it was.
  if a.ui.focusId == "pl-tabname":
    if a.tabRename == 0 or not a.cfg.showPlaylist or pressed[KeyEscape]:
      a.tabRename = 0
      a.ui.focusId = ""
    return
  # So does the playlist's search field; Enter and F3 (Shift: back) step
  # through the matches, as do Up and Down.
  if a.plFindOpen and a.ui.focusId == "pl-find":
    if pressed[KeyEscape]: a.closePlaylistFind()
    elif pressed[KeyEnter] or pressed[NumpadEnter] or pressed[KeyF3]:
      a.plFindGo(if w.shiftDown: -1 else: 1)
      a.plFindKeep = true
    elif pressed[KeyDown] or pressed[KeyUp]:
      a.plFindGo(if pressed[KeyUp]: -1 else: 1)
    return
  # And the subtitle editor's fields, but for its Ctrl keys.
  if a.ui.focusId.startsWith("se-"):
    discard a.subEditorKeys(typing = true)
    return
  # So does a library's name being typed over in the libraries' column.
  if a.ui.focusId == "lib-rename":
    if a.libRename.len == 0 or not a.cfg.showLibrary or pressed[KeyEscape]:
      a.libRename = ""
      a.ui.focusId = ""
    return
  # And the library's search field.
  if a.ui.focusId == "lib-search":
    if a.overlay == ovNone: discard a.libraryKeys()
    return
  if pressed[KeyEscape]:
    # A text field being edited takes Escape itself.
    if a.overlay == ovOptions: a.closeOptions(false)
    elif a.overlay == ovRename: a.closeRename()
    elif a.overlay in {ovCommands, ovSync, ovYtdlp, ovEmbed, ovConfirm, ovUpdate, ovTags, ovJumpTo}: discard  # their windows handle Escape
    elif a.overlay != ovNone: a.overlay = ovNone
    elif a.menus.isOpen: a.menus.close()
    elif a.tkOpen: a.setTrackerPanel(false)
    elif a.plFindOpen: a.closePlaylistFind()
    elif a.libFocused and a.cfg.showLibrary and a.cfg.librarySearch.len > 0:
      a.clearLibrarySearch()  # then the next Escape gives the keys back
    elif a.seFocused and a.cfg.showSubEditor: a.seFocused = false  # the same
    elif a.panelStop != psNone or a.typingStop != psNone:
      a.focusPanel(psNone)  # the arrows' and the letters' commands again
    elif a.fullscreen: a.setFullscreen(false)
    return
  if a.overlay == ovProperties:
    # The report scrolls from the keyboard too; propertiesOverlay clamps.
    const RowH = 21'f32
    let page = max(RowH, a.propPageH - RowH * 2)
    if pressed[KeyDown]: a.propScroll += RowH
    elif pressed[KeyUp]: a.propScroll -= RowH
    elif pressed[KeyPageDown] or pressed[KeySpace]: a.propScroll += page
    elif pressed[KeyPageUp]: a.propScroll -= page
    elif pressed[KeyHome]: a.propScroll = 0
    elif pressed[KeyEnd]: a.propScroll = float32.high
  if a.overlay != ovNone: return
  if a.menuKey(): return

  # Ctrl+C with text selected in the run log copies that text instead.
  if pressed[KeyC] and w.ctrl and not w.alt and not w.shiftDown and a.cfg.showRunLog:
    let sel = a.rlSelection
    if sel.len > 0:
      setClipboardString(sel)
      a.osd("Copied the selected text")
      return
  if a.plFindOpen and pressed[KeyF3] and not (w.ctrl or w.alt):
    a.plFindGo(if w.shiftDown: -1 else: 1)
    return
  if a.panelTab(): return
  if a.subEditorKeys(typing = false): return
  if a.playlistKeys(): return
  if a.libraryKeys(): return
  if a.typeAhead(): return

  let (ok, act) = a.cfg.pressedAction(w)
  if ok: a.runAction(act)

# --- video geometry ---------------------------------------------------------

proc videoGeometry(a: App, area: Rect, xf: VideoTransform): tuple[center, size: Vec2] =
  let nat = a.naturalSize
  var base =
    case a.cfg.frameMode
    of fmHalf: nat * 0.5
    of fmFull: nat
    of fmDouble: nat * 2
    of fmStretch: area.wh
    of fmFit:
      if a.cfg.preserveAspect and nat.x > 0 and nat.y > 0:
        nat * min(area.w / nat.x, area.h / nat.y)
      else: area.wh
  base *= xf.zoom
  base.x *= xf.scaleX
  base.y *= xf.scaleY
  (area.xy + area.wh / 2 + xf.pan, base)

proc videoGeometry(a: App, area: Rect): tuple[center, size: Vec2] =
  a.videoGeometry(area, a.xf)

proc clockDur(p: Player): float =
  ## The duration fmtTime sizes the clock by: with nothing loaded it counts
  ## as short media (MM:SS), a stream of unknown length as long (HH:MM:SS).
  if p.loaded: p.duration else: 1

proc offsetLabel(a: App): string =
  ## Slave: the offset from the master, signed, as Properties counts it:
  ## frames of the master's frame rate, or seconds. Empty without one.
  if not a.isSlave: return
  let master = a.peers.find(a.syncMaster)
  let fps = if master != nil: master.fps else: 0.0
  let sign = if a.followOffset < 0: "-" else: "+"
  if fps > 0 and not a.cfg.syncOffsetSeconds:
    let n = round(abs(a.followOffset) * fps)
    if n > 0: result = sign & $int(n)
  elif abs(a.followOffset) >= 0.0005:
    result = abs(a.followOffset).formatFloat(ffDecimal, 3)
    result.trimZeros()
    result = sign & result

proc osdStatusText(a: App): string =
  ## The status line mpv's OSD level 3 shows (see applyOsd), as the OSD
  ## layer's literal text: its own player has no file to take it from.
  let p = a.player
  let ms = a.cfg.showMillis
  let pos = p.shownPos
  # osd-sym-cc: mpv's escape for a glyph of its OSD symbol font
  result = "\xC2\x91" & (if p.paused or p.stopped: '\x02' else: '\x01') & " " & a.framePrefix(pos)
  if a.cfg.showRemaining: result.add "-" & fmtTime(max(0, p.duration - pos), ms, p.clockDur)
  else: result.add fmtTime(pos, ms, p.clockDur)
  result.add " / " & fmtTime(p.duration, ms, p.clockDur)
  if p.duration > 0:
    let part = if a.atLastFrame and p.landingOn < 0: 1.0 else: clamp(pos / p.duration, 0, 1)
    result.add &" ({int(part * 100)}%)"

proc updateOsdApart(a: App) =
  ## mpv draws its OSD into the picture: a video of another aspect than the
  ## frame would squeeze it into the picture (smaller, off the letterbox),
  ## and pan, rotation and scaling would carry it along. Loop and step
  ## frames hold none, and an animated cover covers it. So whenever video
  ## shows, the OSD layer draws it instead, over the whole video frame.
  let l = a.osdLayer
  if l == nil: return
  while mpv_wait_event(l.h, 0).eventId != evNone: discard  # nothing to act on
  let p = a.player
  let apart = p.hasVideo and not p.stopped and not p.isSpherical
  if apart != a.osdApart:
    a.osdApart = apart
    a.osdStatus = ""
    a.osdFlag = true
    a.applyOsd()
  if not apart and a.osdFlag:  # nothing to draw: just take the update
    a.osdFlag = false
    discard l.render.update()
  if apart and a.cfg.showOsd and a.cfg.osdTimestamp:
    let s = a.osdStatusText()
    if s != a.osdStatus:
      a.osdStatus = s
      l.h.setProp("osd-msg3", s.replace("$", "$$"))
  for t in p.expanded:
    if apart: l.h.commandAsync("show-text", t, "1500")
    else: p.osd(t)
  p.expanded.setLen 0

proc osdLayerRect(a: App, area: Rect): Rect =
  ## Where the OSD layer goes: over the whole video frame, letterbox and all.
  let (x, y) = (round(area.x), round(area.y))
  rect(x, y, max(1'f32, round(area.x + area.w) - x), max(1'f32, round(area.y + area.h) - y))

proc renderOsdLayer(a: App, area: Rect) =
  ## Brings the OSD layer's texture up to date. Outside the frame's scissor
  ## clip, like the video's own render, which it would otherwise cut.
  let l = a.osdLayer
  if l == nil: return
  let redraw = a.osdFlag
  if a.osdFlag:
    a.osdFlag = false
    discard l.render.update()
  if not a.osdApart: return
  let r = a.osdLayerRect(area)
  let sizes = a.osdSizes(r.h)
  if sizes != a.osdLayerSizes:
    a.osdLayerSizes = sizes
    for kv in sizes.split('|'):
      let p = kv.split('=')
      l.h.setProp(p[0], p[1])
  let resized = int(r.w) != l.target.w or int(r.h) != l.target.h
  l.target.ensureSize(int(r.w), int(r.h))
  if redraw or resized: l.render.render(l.target)

proc drawOsdLayer(a: App, area: Rect, fb: IVec2) =
  if a.osdLayer == nil or not a.osdApart: return
  let r = a.osdLayerRect(area)
  a.quad.draw(a.osdLayer.target.tex, rectCorners(r.xy, r.wh), fb.vec2, premul = true)

proc zoomAt(a: App, area: Rect, at: Vec2, notches: float32) =
  ## Ctrl+Wheel: zooms by the Resize step per notch (up = in). Zooming in
  ## keeps the point under the cursor in place; zooming out keeps the window
  ## center's. `area` and `at` are window pixels. Zooming out stops once the
  ## (rotated) frame touches the window from inside, and the pan shrinks so
  ## the frame ends up centered there.
  let step = 1 + a.cfg.sizeStep.float32 / 100
  var z = clamp(a.xf.zoom * pow(step, -notches), 0.05, 50)
  let c = area.xy + area.wh / 2
  if notches > 0:
    let size = a.videoGeometry(area).size
    let rad = a.xf.rotation * PI.float32 / 180
    let bw = abs(size.x * cos(rad)) + abs(size.y * sin(rad))
    let bh = abs(size.x * sin(rad)) + abs(size.y * cos(rad))
    if bw < 1 or bh < 1: return
    # Zoom at which the frame touches the window; a frame already smaller
    # (Half size, Decrease Size) just stays as it is.
    let touch = a.xf.zoom * min(area.w / bw, area.h / bh)
    let floorZ = min(a.xf.zoom, touch)
    if z <= floorZ:
      z = floorZ
      if a.xf.zoom == z and a.xf.pan == vec2(0, 0): return
    # Anchored at the window center (a cursor anchor slides the picture
    # sideways while it shrinks), with an edge that reaches the window's
    # staying on it. Never less than a pull in step with the zoom, so the
    # frame lands centered exactly when it reaches the touching size.
    let t = if a.xf.zoom > floorZ: (z - floorZ) / (a.xf.zoom - floorZ) else: 0'f32
    let k = z / a.xf.zoom
    let lim = vec2(max(0'f32, bw * k - area.w) / 2, max(0'f32, bh * k - area.h) / 2)
    for i in 0 .. 1:
      let p = a.xf.pan[i]
      a.xf.pan[i] = sgn(p).float32 * min(abs(p * k), max(lim[i], abs(p * t)))
  else:
    let k = z / a.xf.zoom
    a.xf.pan = at + (c + a.xf.pan - at) * k - c
  a.xf.zoom = z
  a.xfChanged(&"Zoom: {int(round(z * 100))}%")

proc frameBounds(a: App, area: Rect): Vec2 =
  ## Size of the (rotated) frame's bounding box, window pixels.
  let size = a.videoGeometry(area).size
  let rad = a.xf.rotation * PI.float32 / 180
  vec2(abs(size.x * cos(rad)) + abs(size.y * sin(rad)),
    abs(size.x * sin(rad)) + abs(size.y * cos(rad)))

proc panLimit(a: App, area: Rect): Vec2 =
  ## How far the pan may go from the center on each axis so the frame's
  ## edges don't cross into the window: a frame larger than the window
  ## keeps covering it, a smaller one stays inside it.
  let b = a.frameBounds(area)
  vec2(abs(b.x - area.w) / 2, abs(b.y - area.h) / 2)

proc canPan(a: App, area: Rect): bool =
  ## Zoomed in far enough that part of the frame lies outside the window.
  let b = a.frameBounds(area)
  a.xf.zoom > 1 and (b.x > area.w + 0.5 or b.y > area.h + 0.5)

proc panDragTo(a: App, area: Rect, at: Vec2) =
  ## Ctrl+Left drag: the frame follows the pointer, stopping where its
  ## edges meet the window's. A pan already past that (Numpad moves) doesn't
  ## jump back, it just can't go further out. `area` and `at` are window pixels.
  let lim = a.panLimit(area)
  let want = a.panStart + at - a.panFrom
  let p = vec2(
    clamp(want.x, min(-lim.x, a.panStart.x), max(lim.x, a.panStart.x)),
    clamp(want.y, min(-lim.y, a.panStart.y), max(lim.y, a.panStart.y)))
  if p != a.xf.pan:
    a.xf.pan = p
    a.xfChanged(&"Pan: {int(p.x)}, {int(p.y)}")

proc resetLook(a: App) =
  a.lookYaw = 0; a.lookPitch = 0; a.lookFov = SphereFov

proc lookDrag(a: App, at: Vec2) =
  ## Left drag on a 360° view: the picture follows the pointer, as if
  ## grabbed. `at` is in UI units, like the frame area.
  let k = a.lookFov / max(1'f32, a.videoRect.h)
  let d = at - a.lookLast
  a.lookLast = at
  a.lookYaw = floorMod(a.lookYaw - d.x * k, 360)
  a.lookPitch = clamp(a.lookPitch + d.y * k, -90, 90)

proc changeFov(a: App, notches: float32) =
  ## Ctrl+Wheel on a 360° view: up narrows the view (zooms in).
  a.lookFov = clamp(a.lookFov + notches * SphereFovStep, 20, 120)
  a.osd(&"Field of view: {int(round(a.lookFov))}°")

proc beginRotate(a: App, area: Rect, at: Vec2, atCursor: bool) =
  ## Alt+Middle press: the frame turns around its center, or around the
  ## cursor (Ctrl). `area` and `at` are window pixels.
  a.rotDrag = true
  a.rotStart = a.xf
  a.rotRefSet = false
  a.rotPressPos = at
  a.rotMoved = false
  a.rotPivot = if atCursor: at else: area.xy + area.wh / 2 + a.xf.pan

proc rotateDrag(a: App, area: Rect, at: Vec2, snap: bool) =
  ## Alt+Middle drag: turns the frame by the angle the cursor sweeps around
  ## the pivot; Shift snaps the rotation to multiples of the Rotate step.
  if not a.rotMoved:
    if (at - a.rotPressPos).length <= 4: return
    a.rotMoved = true
  let v = at - a.rotPivot
  if v.length < 8: return  # too close to the pivot for a steady angle
  let ang = arctan2(v.y, v.x) * 180 / PI.float32
  if not a.rotRefSet:
    a.rotRef = ang; a.rotRefSet = true
    return
  var r = floorMod(a.rotStart.rotation + ang - a.rotRef, 360)
  if snap:
    let step = max(1'f32, a.cfg.rotateStep.float32)
    r = floorMod(round(r / step) * step, 360)
  else: r = round(r * 10) / 10
  let d = (r - a.rotStart.rotation) * PI.float32 / 180
  let c = area.xy + area.wh / 2
  let o = c + a.rotStart.pan - a.rotPivot
  a.xf.pan = a.rotPivot + vec2(o.x * cos(d) - o.y * sin(d), o.x * sin(d) + o.y * cos(d)) - c
  if r != a.xf.rotation:
    a.xf.rotation = r
    a.xfChanged(&"Rotation: {r:g}°")

# --- rectangle drawing (Run window) ------------------------------------------

proc videoMap(a: App): VideoMap =
  let s = a.sk.uiScale
  let (center, size) = a.videoGeometry(a.px(a.videoRect))
  VideoMap(center: center / s, size: size / s, rotation: a.xf.rotation,
    video: ivec2(a.player.pixelW.int32, a.player.pixelH.int32))

proc rectBlocker(a: App): string =
  ## Why no rectangle can be drawn over the video now, else "".
  let p = a.player
  if not p.hasVideo or p.stopped or p.pixelW <= 0 or p.pixelH <= 0: "No video is showing"
  elif p.isSpherical: "Rectangles can't be drawn on a 360° video"
  elif abs(a.xf.rotation / 90 - round(a.xf.rotation / 90)) > 0.001:
    "Rectangles need the frame turned by a multiple of 90°"
  else: ""

proc applyRect(a: App) =
  ## The drawn rectangle's numbers into the Run window rows it sets.
  let e = a.rectEdit
  let d = a.pickDlg
  if e == nil or not e.has: return
  for i, row in d.rows:
    if row.isRect and row.rect == e.rect and not d.crossed[i]:
      d.texts[i] = $e.value($row.dim)
  a.dirtyUntil = now() + 0.5

proc endRectDraw(a: App, keep: bool, refocus = true) =
  ## Stops drawing, keeping the numbers drawn or going back to the values
  ## from before.
  if a.rectEdit == nil: return
  if not keep: a.pickDlg.texts = a.rectBefore
  a.rectEdit = nil
  a.pickDlg.drawing = 0
  a.dirtyUntil = now() + 0.5
  if refocus and a.pickOpen: a.pickWin.activate()

proc movePickAside(a: App) =
  ## Takes the Run window off the video: beside the main window, when its
  ## monitor has room there.
  let w = a.pickWin
  let fp = w.framePos
  let off = w.pos - fp
  let width = w.size.x + 2 * off.x
  let mainL = a.window.framePos.x
  let mainR = a.window.pos.x + a.window.size.x + (a.window.pos.x - mainL)
  if fp.x + width <= mainL or fp.x >= mainR: return
  let m = monitorAt(a.window.pos + a.window.size div 2)
  let x =
    if mainR + width <= m.pos.x + m.size.x: mainR
    elif mainL - width >= m.pos.x: mainL - width
    else: return
  w.pos = ivec2(x, fp.y) + off

proc beginRectDraw(a: App, id: int) =
  ## Left-click on a Run window rectangle icon: draw that rectangle over the
  ## video, starting from the numbers its rows hold.
  let err = a.rectBlocker
  if err.len > 0:
    a.osd(err)
    return
  a.endRectDraw(true, refocus = false)
  let d = a.pickDlg
  a.rectBefore = d.texts
  var v: array[RectDim, int]
  var known: set[RectDim]
  for i, row in d.rows:
    if row.isRect and row.rect == id and d.texts[i].len > 0:
      try:
        v[row.dim] = parseInt(d.texts[i])
        known.incl row.dim
      except ValueError: discard
  let m = a.videoMap
  let e = RectEdit(rect: id)
  # Numbers without a card take the rest of the video; a rectangle of no
  # size isn't one.
  if known != {} and not (rdWidth in known and v[rdWidth] == 0) and
     not (rdHeight in known and v[rdHeight] == 0):
    e.seed(v[rdX], v[rdY],
      if rdWidth in known: v[rdWidth] else: m.video.x - v[rdX],
      if rdHeight in known: v[rdHeight] else: m.video.y - v[rdY], m)
  a.rectEdit = e
  d.drawing = id
  a.movePickAside()
  a.window.activate()
  a.dirtyUntil = now() + 0.5

proc rectKeys(a: App): bool =
  ## Keys while a rectangle is drawn: Enter keeps it, Escape goes back, the
  ## arrows move it a pixel.
  let e = a.rectEdit
  if e == nil: return false
  result = true
  let p = a.window.buttonPressed
  if p[KeyEnter] or p[NumpadEnter]: a.endRectDraw(true)
  elif p[KeyEscape]: a.endRectDraw(false)
  else:
    var d = ivec2(0, 0)
    if p[KeyLeft]: d.x -= 1
    if p[KeyRight]: d.x += 1
    if p[KeyUp]: d.y -= 1
    if p[KeyDown]: d.y += 1
    if e.nudge(a.videoMap, d): a.applyRect()

proc pollVideoFrame(a: App) =
  ## Picks up newly queued mpv frames and decides whether one is due.
  if a.frameFlag:
    a.frameFlag = false
    let flags = a.player.render.update()
    if (flags and MpvRenderUpdateFrame) != 0:
      a.framePending = true
      a.frameDue = a.player.render.nextFrameTarget()
  a.renderNow = a.framePending and
    (a.frameDue == 0 or mpv_get_time_ns(a.player.h) >= a.frameDue - 1_500_000)

proc drawSphere(a: App, area: Rect, fb: IVec2, flags: uint64) =
  ## 360° video: mpv renders the whole equirectangular picture at its own
  ## size, then the camera's view of it fills the frame area.
  let p = a.player
  let cap = min(1'f32, SphereTextureMax / max(p.videoW, p.videoH).float32)
  let size = (max(1, int(round(p.videoW.float32 * cap))), max(1, int(round(p.videoH.float32 * cap))))
  let (_, _, (tw, th)) = a.applySubLayout(vec2(size[0].float32, size[1].float32),
    (l: 0'f32, r: 0'f32, t: 0'f32, b: 0'f32), size)
  let resized = tw != p.target.w or th != p.target.h
  p.target.ensureSize(tw, th)
  let fresh = resized or (flags and MpvRenderUpdateFrame) != 0
  if fresh: p.render.render(p.target)
  let s = p.sphere
  var v = SphereView(yaw: a.lookYaw, pitch: a.lookPitch, fov: a.lookFov,
    poseYaw: s.yaw, posePitch: s.pitch, poseRoll: s.roll,
    bounds: [s.left, s.right, s.top, s.bottom], eye: [0'f32, 0, 1, 1])
  # Stereo pictures hold both eyes: show the first.
  case s.stereo
  of slTopBottom: v.eye = [0'f32, 0, 1, 0.5]
  of slSideBySide: v.eye = [0'f32, 0, 0.5, 1]
  of slMono: discard
  glEnable(GL_SCISSOR_TEST)
  glScissor(GLint(area.x), GLint(fb.y.float32 - area.y - area.h), GLsizei(area.w), GLsizei(area.h))
  if s.projection == prMesh:
    if a.quad.meshKey != s.mesh:
      a.quad.meshKey = s.mesh
      let part = s.meshes[0]  # one, or the first eye's
      a.quad.setMesh(part.vertices, part.indices)
    a.quad.drawMesh(p.target.tex, area, fb.vec2, v, fresh)
  else:
    a.quad.drawSphere(p.target.tex, area, fb.vec2, v, fresh)
  glDisable(GL_SCISSOR_TEST)

proc holdFrame(a: App) =
  ## The frame shown stays up while the link opens again in another quality,
  ## until the new stream shows its own (drawVideo).
  let p = a.player
  if a.holding:  # picked again meanwhile: the first frame still
    a.heldSince = now()
    a.heldFresh = false
    return
  if not p.hasVideo or p.stopped or p.isSpherical or p.target.tex == 0: return
  a.heldTarget = p.target
  p.target = VideoTarget()
  a.heldCorners = a.videoCorners
  a.heldPath = p.path
  a.heldSince = now()
  a.heldFresh = false
  a.holding = true

proc drawHeld(a: App, area: Rect, fb: IVec2, flags: uint64): bool =
  ## While holding: the held frame where it was, true; false once the new
  ## stream has a frame to show (or it failed, or something else opened).
  let p = a.player
  let fresh = (flags and MpvRenderUpdateFrame) != 0
  if fresh and not p.opening: a.heldFresh = true
  let ready = not p.opening and p.loaded and p.hasVideo and
    p.restarts > p.loadedRestarts and a.heldFresh
  if ready or p.path != a.heldPath or p.stopped or p.loadError.len > 0 or
     now() - a.heldSince > 30:
    a.heldTarget.free()
    a.holding = false
    return false
  if fresh:  # consumed, so mpv keeps its pipeline moving
    p.target.ensureSize(16, 16)
    p.render.render(p.target)
  a.renderOsdLayer(area)
  glEnable(GL_SCISSOR_TEST)
  glScissor(GLint(area.x), GLint(fb.y.float32 - area.y - area.h), GLsizei(area.w), GLsizei(area.h))
  a.quad.draw(a.heldTarget.tex, a.heldCorners, fb.vec2)
  a.drawOsdLayer(area, fb)
  glDisable(GL_SCISSOR_TEST)
  true

proc wantedThumb(a: App): string =
  ## The YouTube video id whose thumbnail the frame shows, "" for none: while
  ## a link plays without a video track, unless turned off or at Options >
  ## Online's Lowest Quality (nothing downloaded beyond the streams).
  let p = a.player
  if not a.cfg.ytThumbnail or a.cfg.streamQuality == sqLowest: return
  if not p.loaded or p.stopped or p.hasVideo or a.holding: return
  a.playingEntry.youtubeId

const AnimCodecs = ["gif", "apng", "webp"]  ## covers that may move

proc wantedAnim(a: App): string =
  ## What the cover shown is read from when it may move (GIF, APNG, WebP):
  ## its file (a quick cover's own picture, not the still mpv shows of it),
  ## or the audio file, the picture's place among those inside it and their
  ## count (on lines of their own); "" for none.
  let p = a.player
  if a.qcBridge: return a.qcImage  # drawn before mpv's picture is back
  if not p.hasVideo or p.stopped or a.holding: return
  if a.quickCoverShown: return a.qcImage
  if p.path.contains("://"): return
  var inside: seq[int]
  for t in p.tracks:
    if t.kind == "video" and t.albumArt and not t.external: inside.add t.id
  for t in p.tracks:
    if t.kind != "video" or not t.selected: continue
    if not t.albumArt or t.codec notin AnimCodecs: return
    return if t.external: t.file else: p.path & "\n" & $inside.find(t.id) & "\n" & $inside.len

proc readAnimCover(key: string): AnimPic =
  ## The frames of the picture wantedAnim's key names, nil when it isn't an
  ## animated one (or is too big to read).
  let k = key.split('\n')
  try:
    if k.len == 1:
      if getFileSize(key) <= 256 shl 20: result = readAnimPic(readFile(key))
    else:
      # Only when the pictures read are the ones mpv found, in its order.
      let pics = pictures(k[0], data = true)
      let i = parseInt(k[1])
      if pics.len == parseInt(k[2]) and i in 0 ..< pics.len: result = readAnimPic(pics[i].data)
  except CatchableError: discard

proc pollAnimCover(a: App) =
  ## Reads a moving cover's frames, and paces the redraws that step through
  ## them: at the picture's own pace, around and around, playing or paused.
  let key = a.wantedAnim
  if key != a.animKey:
    # A quick cover hidden keeps its frames, to move on at once when shown.
    if a.anim != nil and a.animKey == a.qcImage: a.animStash = (a.animKey, a.anim)
    a.animKey = key
    a.anim = if key.len == 0: nil
             elif key == a.animStash.key: a.animStash.pic
             else: readAnimCover(key)
    a.animFrame = 0
    a.animTexFrame = -1
    if a.anim != nil: a.animNext = now() + a.anim.delay(0)
    elif a.animTex != 0:
      glDeleteTextures(1, a.animTex.addr)
      a.animTex = 0
  a.animOn = a.anim != nil
  if not a.animOn: return
  let t = now()
  if t < a.animNext: return
  if t - a.animNext > 1: a.animNext = t  # held up (a dialog, a stall): goes on from here
  while t >= a.animNext:
    a.animFrame = (a.animFrame + 1) mod a.anim.len
    a.animNext += a.anim.delay(a.animFrame)
  a.dirtyUntil = max(a.dirtyUntil, t + 0.001)

proc drawAnim(a: App, center, size: Vec2, fb: IVec2) =
  ## The moving cover's frame due, on the picture's own rect: over
  ## mpv's still first frame, panned, rotated and sized as it is.
  let g = a.anim
  if a.animTexFrame != a.animFrame:
    if a.animTex == 0:
      glGenTextures(1, a.animTex.addr)
      glBindTexture(GL_TEXTURE_2D, a.animTex)
      glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR_MIPMAP_LINEAR.GLint)
      glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR.GLint)
      glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE.GLint)
      glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE.GLint)
    glBindTexture(GL_TEXTURE_2D, a.animTex)
    glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA8.GLint, g.w.GLsizei, g.h.GLsizei, 0,
      GL_RGBA, GL_UNSIGNED_BYTE, g.frame(a.animFrame))
    glGenerateMipmap(GL_TEXTURE_2D)  # smaller than it is, it mustn't shimmer
    glBindTexture(GL_TEXTURE_2D, 0)
    a.animTexFrame = a.animFrame
  a.quad.draw(a.animTex, transformedCorners(center, size, a.xf.rotation), fb.vec2)

proc thumbShown(a: App): bool =
  let id = a.wantedThumb
  id.len > 0 and a.thumb != nil and a.thumb.id == id and a.thumb.image != nil

proc soundOnly(a: App): bool =
  ## Sound without a picture plays (or is paused) in the frame. While another
  ## file opens, only if the one before was that too, and never once the new
  ## one has a video track on: the frame stays black between two videos.
  let p = a.player
  p.loaded and not p.stopped and not p.hasVideo and not p.videoTrackOn and
    (not p.switching or a.soundBefore)

proc avsShown(a: App): bool =
  ## The visualizer plays in the frame: sound without a picture (no video
  ## track, cover, chart or thumbnail), playing or paused.
  a.cfg.showVisualizer and a.soundOnly and not a.chartShown and not a.chartHeld and
    not a.thumbShown and not a.holding

proc avsGain(a: App): float32 =
  ## The tap hears mpv's output, after its volume (cubic): this undoes it, so
  ## the visualizer sees the same at any volume. Muted, there's nothing to see.
  let v = a.player.volume / 100
  if a.player.muted or v <= 0.01: 1'f32 else: float32(1 / (v * v * v))

proc applyAvsLists(a: App) =
  ## Visualizers...' choices on the presets: those turned off, added, removed.
  let v = a.avs
  v.disabled = a.cfg.avsDisabled.toHashSet
  v.rates = a.cfg.avsFrameRates
  (v.extra, v.hidden) = (a.cfg.avsAdded, a.cfg.avsHidden)
  v.rescan()
  # Files first seen now were added now (built-in ones have no date): those
  # listed before dates were kept share the first date, in their old order.
  var stamped = false
  let t = epochTime()
  for id in v.presets:
    if not id.isBuiltin and id notin a.cfg.avsAddedDates:
      a.cfg.avsAddedDates[id] = t
      stamped = true
  if stamped: a.cfg.save()
  if a.avsDlg != nil: a.avsDlg.added = a.cfg.avsAddedDates

proc folderCopyRoot(a: App, dir: string): string =
  ## Where a folder's presets are copied: a folder of its name in the presets
  ## folder.
  let name = dir.normalizedPath.lastPathPart
  a.avs.dir / (if name.len > 0: name else: "Added")

proc renameAvs(a: App, old, new: string) =
  ## What's kept by preset (turned off, rating, frame rate, date, the one in
  ## use) moved from preset file old to new.
  a.cfg.avsAdded.keepItIf(it != old)
  a.cfg.avsHidden.keepItIf(it != new)
  if old in a.cfg.avsDisabled:
    a.cfg.avsDisabled.keepItIf(it != old)
    if new notin a.cfg.avsDisabled: a.cfg.avsDisabled.add new
  if a.cfg.avsPreset == old: a.cfg.avsPreset = new
  for h in [addr a.avsBack, addr a.avsForward]:
    for it in h[].mitems:
      if it == old: it = new
  if a.avsSeen == old: a.avsSeen = new
  template moveKey(t: untyped) =
    if old in t:
      if new notin t: t[new] = t[old]
      t.del old
  moveKey a.cfg.avsStarRatings
  moveKey a.cfg.avsFrameRates
  moveKey a.cfg.avsAddedDates

proc copyAddedAvs(a: App) =
  ## Presets added when Add... listed them where they were (`avsAdded`),
  ## copied into the presets folder like ones added now: laid out as in the
  ## folder they all came from (in a folder of its name), unless that's the
  ## home folder or above it, then each in a folder named after its own.
  ## Ones that can't be copied (missing for now) stay listed where they are.
  let v = a.avs
  let old = a.cfg.avsAdded.filterIt(fileExists(it) and not v.inPresetsFolder(it))
  if old.len == 0: return
  var common = old[0].parentDir
  for f in old:
    while common.len > 0 and not f.isRelativeTo(common):
      let up = common.parentDir
      common = if up == common: "" else: up
  let home = getHomeDir().normalizedPath
  let shared = common.len > 0 and common.parentDir != common and not home.isRelativeTo(common)
  let commonDest = if shared: a.folderCopyRoot(common) else: ""
  var copied = 0
  for f in old:
    let p = if shared: v.importPreset(f, common, commonDest)
            else: v.importPreset(f, f.parentDir, a.folderCopyRoot(f.parentDir))
    if p.len == 0: continue
    a.renameAvs(f, p)
    inc copied
  if copied > 0: a.cfg.save()

proc ensureAvs(a: App) =
  ## The presets, listed without starting the visualizer (that's on its
  ## first preset).
  if a.avs != nil: return
  a.avs = newAvsView(configDir() / "avs")
  a.copyAddedAvs()
  a.applyAvsLists()

proc pollAvs(a: App) =
  ## Starts the visualizer the first time it shows, keeps its worker rendering
  ## only while it shows, and redraws for its frames.
  let shown = a.avsShown
  if not a.player.switching or not a.player.loaded: a.soundBefore = a.soundOnly
  if a.avs == nil and not shown: return
  a.ensureAvs()
  if shown and a.avs.current < 0:
    if not a.avs.selectId(a.cfg.avsPreset): discard a.avs.randomPreset()
    if a.avs.current >= 0: a.cfg.avsPreset = a.avs.presets[a.avs.current]
  let p = a.player
  a.cycleAvs(shown)
  a.noteAvs()
  if a.avs.update(shown, a.avsArea, a.avsGain, p.timePos * 1000, p.duration, a.cfg.avsBeatThreshold,
      a.cfg.avsBeatSensitivity):
    a.dirtyUntil = max(a.dirtyUntil, now() + 0.001)

proc noteAvs(a: App) =
  ## Previous / Next's history: a preset shown in place of another, by any
  ## means (Cycle Presets, the menu, Visualizers...), puts that one on the
  ## way back and forgets the way forward.
  if a.avs == nil or a.avs.current < 0: return
  let id = a.avs.presets[a.avs.current]
  if id == a.avsSeen: return
  if a.avsSeen.len > 0:
    a.avsBack.add a.avsSeen
    if a.avsBack.len > AvsHistoryMax: a.avsBack.delete(0)
  a.avsForward.setLen 0
  a.avsSeen = id

proc avsHistoryStep(a: App, back: bool): bool =
  ## Previous: the preset shown before this one; Next after Previous: the one
  ## it went back from. Presets turned off or gone since are passed over.
  a.noteAvs()
  let v = a.avs
  while (if back: a.avsBack.len > 0 else: a.avsForward.len > 0):
    let id = if back: a.avsBack.pop() else: a.avsForward.pop()
    let i = v.presets.find(id)
    if id == a.avsSeen or i < 0 or not v.enabled(i) or not v.select(i): continue
    if back: a.avsForward.add a.avsSeen else: a.avsBack.add a.avsSeen
    a.avsSeen = id
    return true

proc avsStep(a: App, how: int) =
  ## Next (1), previous (-1) or a random (0) preset, named on the OSD. Previous
  ## goes back through the presets shown, Next forward again after it; past
  ## either end they go by the list (Previous's still retraced by Next).
  if a.avs == nil: return
  var ok = how != 0 and a.avsHistoryStep(back = how < 0)
  if not ok:
    ok = if how == 0: a.avs.randomPreset() else: a.avs.step(how)
    if ok and how < 0:
      if a.avsSeen.len > 0: a.avsForward.add a.avsSeen
      a.avsSeen = a.avs.presets[a.avs.current]
  if ok:
    a.cfg.avsPreset = a.avs.presets[a.avs.current]
    a.cfg.save()
    a.osd(presetName(a.cfg.avsPreset))
  elif not toSeq(0 ..< a.avs.presets.len).anyIt(a.avs.enabled(it)):
    a.osd("Every preset is turned off (Visualizer > Visualizers...)")

proc cycleAvsStep(a: App): bool =
  ## Cycle Presets' next preset, in its order: Shuffle plays each preset
  ## turned on once before any comes again (a new round never starts with
  ## the one playing).
  let v = a.avs
  case a.cfg.avsCycleOrder
  of acIncremental: result = v.step(1)
  of acDecremental: result = v.step(-1)
  of acShuffle:
    let cur = if v.current >= 0: v.presets[v.current] else: ""
    if cur.len > 0 and cur notin a.avsShuffled: a.avsShuffled.add cur
    var pool: seq[int]
    for i in 0 ..< v.presets.len:
      if v.enabled(i) and v.presets[i] notin a.avsShuffled: pool.add i
    if pool.len == 0:  # a new round
      a.avsShuffled = if cur.len > 0: @[cur] else: @[]
      for i in 0 ..< v.presets.len:
        if v.enabled(i) and i != v.current: pool.add i
    if pool.len == 0: return false
    let i = pool[rand(pool.high)]
    a.avsShuffled.add v.presets[i]
    result = v.select(i)
  if result:
    a.cfg.avsPreset = v.presets[v.current]
    a.cfg.save()

proc cycleAvs(a: App, shown: bool) =
  ## Cycle Presets: a new preset as a song starts (`avsCyclePerSong`), or
  ## after `avsCycleSeconds` of one playing, counted while the visualizer
  ## shows and isn't paused, from 0 again whenever the preset changes (by
  ## hand too).
  let t = now()
  # A long gap between frames (none were drawn) isn't counted.
  let dt = if a.avsCycleTick > 0 and t - a.avsCycleTick in 0.0 .. 0.5: t - a.avsCycleTick else: 0.0
  a.avsCycleTick = t
  let v = a.avs
  if not shown or v.current < 0: return
  let id = v.presets[v.current]
  if id != a.avsCycleId: (a.avsCycleId, a.avsCycleClock) = (id, 0.0)
  let p = a.player
  # Followed with the cycling off too, so turning it on doesn't count the
  # song playing as a new one.
  let song = if p.loaded and not p.switching: p.path else: a.avsCycleSong
  let newSong = song != a.avsCycleSong and a.avsCycleSong.len > 0
  a.avsCycleSong = song
  if not a.cfg.avsCycle: return
  if a.cfg.avsCyclePerSong:
    if not newSong: return
  else:
    if not p.paused: a.avsCycleClock += dt
    if a.avsCycleClock < a.cfg.avsCycleSeconds: return
  a.avsCycleClock = 0
  if a.cycleAvsStep():
    a.avsCycleId = a.cfg.avsPreset
    if a.cfg.avsCycleFollow and a.avsDlg != nil: a.avsDlg.jumpTo(a.cfg.avsPreset)
    a.dirtyUntil = max(a.dirtyUntil, now() + 0.1)

proc setAvsCycle(a: App, on: bool) =
  ## Cycle Presets on or off; on, the preset playing gets its full time.
  a.cfg.avsCycle = on
  a.cfg.save()
  a.avsCycleClock = 0
  a.osd(if not on: "Cycle Presets: off"
        elif a.cfg.avsCyclePerSong: "Cycle Presets: once per song"
        else: "Cycle Presets: every " & $int(round(a.cfg.avsCycleSeconds)) & " s")

# --- Visualizer > Visualizers... ----------------------------------------

proc showAvsList(a: App) =
  ## Shows the presets' window, or brings it up, scrolled to the preset
  ## playing; it opens over the player, where it was left after that.
  a.menus.close()
  a.ensureAvs()
  if a.avsDlg == nil:
    a.avsDlg = newAvsDialog(a.cfg.avsColumnWidths, a.cfg.avsStarRatings, a.cfg.avsAddedDates,
      a.cfg.avsSort, a.cfg.avsSortDescending, a.cfg.avsAddSubfolders, a.cfg.avsShowHidden)
  let cur = a.avs.current
  a.avsDlg.jumpTo(if cur >= 0: a.avs.presets[cur] else: "")
  a.avsDlg.forget()
  if a.avsWin == nil:
    (a.avsWin, a.avsSk, a.avsUi) = a.newDialogWindow("Visualizers", AvsSize, modal = false,
      resizable = true)
    a.showDialog(a.avsWin, a.avsWinSize, AvsMinSize)
  elif not a.avsWin.visible:
    a.showDialog(a.avsWin, a.avsWinSize, AvsMinSize)
  else: a.avsWin.activate()

proc closeAvsList(a: App) =
  if a.avsWin == nil or not a.avsWin.visible: return
  if a.rememberAvsWinSize(): a.cfg.save()
  a.avsUi.focusId = ""
  a.avsMenus.close()
  a.avsWin.visible = false
  a.window.activate()

proc pickAvs(a: App, id: string) =
  ## Plays preset id, as highlighting it in Visualizers... does.
  if a.avs.selectId(id):
    a.cfg.avsPreset = id
    a.cfg.save()
    a.dirtyUntil = max(a.dirtyUntil, now() + 0.1)

proc toggleAvs(a: App, ids: seq[string]) =
  ## Turns the presets on, or off: all of them off when any is on.
  let anyOn = ids.anyIt(it notin a.cfg.avsDisabled)
  for id in ids:
    a.cfg.avsDisabled.keepItIf(it != id)
    if anyOn: a.cfg.avsDisabled.add id
  a.avs.disabled = a.cfg.avsDisabled.toHashSet
  a.cfg.save()

proc avsFilesIn(dir: string, subfolders: bool): seq[string] =
  ## A folder's preset files (and its subfolders', with subfolders), by path.
  let isAvs = proc (f: string): bool = f.toLowerAscii.endsWith(".avs") and fileExists(f)
  try:
    if subfolders:
      for f in walkDirRec(dir, yieldFilter = {pcFile, pcLinkToFile}):
        if isAvs(f): result.add f
    else:
      for kind, f in walkDir(dir):
        if kind in {pcFile, pcLinkToFile} and isAvs(f): result.add f
  except OSError: discard
  result.sort(proc (x, y: string): int = cmpIgnoreCase(x, y))

proc addAvs(a: App, paths: seq[string]) =
  ## Lists preset files, and those in folders (their subfolders too when
  ## Visualizers' Include subfolders is on): copied into the presets folder
  ## with their images (files at its top, a folder's into a folder of its
  ## name, as they're laid out in it), back in the list if removed. One that
  ## can't be copied is listed where it is.
  var files: seq[(string, string, string)]  # the file, the folder taken from, the one copied to
  var folders = 0
  for p in paths:
    let p = p.absolutePath
    if dirExists(p):
      inc folders
      let dest = if a.avs.inPresetsFolder(p) or p == a.avs.dir: p else: a.folderCopyRoot(p)
      for f in avsFilesIn(p, a.cfg.avsAddSubfolders): files.add (f, p, dest)
    else: files.add (p, p.parentDir, a.avs.dir)
  var added: seq[string]
  var notCopied = 0
  for (f, srcRoot, destRoot) in files:
    if not f.toLowerAscii.endsWith(".avs") or not fileExists(f): continue
    var p = a.avs.importPreset(f, srcRoot, destRoot)
    if p.len == 0:
      p = f
      inc notCopied
      if p notin a.avs.presets and p notin a.cfg.avsAdded: a.cfg.avsAdded.add p
    if p in added: continue
    a.cfg.avsHidden.keepItIf(it != p)
    a.cfg.avsAddedDates[p] = epochTime()  # added again: added now
    added.add p
  a.applyAvsLists()
  a.cfg.save()
  if a.avsDlg != nil and added.len > 0: a.avsDlg.sel = added.filterIt(it in a.avs.presets)
  a.osd(if added.len == 1: "Added " & presetName(added[0])
        elif added.len == 0 and folders > 0: "No .avs presets in " &
          (if folders == 1: "that folder" else: "those folders")
        else: &"Added {added.len} presets")
  if notCopied > 0:
    a.osd(if notCopied == 1: "Could not copy a preset to the presets folder: listed where it is"
          else: &"Could not copy {notCopied} presets to the presets folder: listed where they are",
          secs = 3)

proc removeAvs(a: App, ids: seq[string]) =
  ## Takes presets out of the list (built-in ones stay): an added file is
  ## forgotten, one in the presets folder hidden. No file is deleted.
  var n = 0
  for id in ids:
    if id.isBuiltin: continue
    inc n
    if id in a.cfg.avsAdded: a.cfg.avsAdded.keepItIf(it != id)
    elif id notin a.cfg.avsHidden: a.cfg.avsHidden.add id
    a.cfg.avsDisabled.keepItIf(it != id)
    a.cfg.avsAddedDates.del id
  a.applyAvsLists()
  a.cfg.save()
  if a.avsDlg != nil: a.avsDlg.sel.setLen 0
  if n > 0: a.osd(if n == 1: "Removed a preset from the list" else: &"Removed {n} presets from the list")

proc showHiddenAvs(a: App, on: bool) =
  ## Visualizers' Show hidden: the presets turned off listed too.
  a.cfg.avsShowHidden = on
  if a.avsDlg != nil: a.avsDlg.showHidden = on
  a.cfg.save()

proc askAddAvs(a: App) =
  ## Visualizers' Add...: its own folder, not the media one, as presets live
  ## apart from media.
  let dir = a.cfg.avsLastDir
  a.ask(dkOpenFiles, "avsadd", "Add Visualizer Presets",
    if dir.len > 0 and dirExists(dir): dir else: configDir() / "avs",
    exts = @["avs"], filterName = "AVS presets")

proc askAddAvsDir(a: App) =
  ## Visualizers' Add Folder...: every preset in a folder (and its
  ## subfolders, with Include subfolders).
  let dir = a.cfg.avsLastDir
  a.ask(dkOpenDir, "avsadddir", "Add Visualizer Preset Folder",
    if dir.len > 0 and dirExists(dir): dir else: configDir() / "avs")

proc sortAvs(a: App, key: string, desc: bool) =
  ## Visualizers' sorting, as a header click sets it.
  let d = a.avsDlg
  (d.sortKey, d.sortDesc) = (key, desc)
  (a.cfg.avsSort, a.cfg.avsSortDescending) = (key, desc)
  a.cfg.save()

proc rateAvs(a: App, ids: seq[string], quarters: int) =
  let d = a.avsDlg
  for id in ids:
    if quarters > 0: d.ratings[id] = quarters else: d.ratings.del id
  a.cfg.avsStarRatings = d.ratings
  a.cfg.save()

const AvsRates = [60, 50, 40, 30, 25, 20, 15, 10]

proc rateAvsFps(a: App, ids: seq[string], fps: int) =
  ## How many times a second the presets step: MaxFps (every display frame)
  ## is the default, and forgotten.
  for id in ids:
    if fps >= MaxFps: a.cfg.avsFrameRates.del id else: a.cfg.avsFrameRates[id] = fps
  a.avs.rates = a.cfg.avsFrameRates
  a.cfg.save()

proc avsRateMenu(a: App, m: MenuNode, ids: seq[string]) =
  ## Frame Rate: AVS presets move a set amount each frame, so ones made on
  ## slower computers play too fast at 60; slower ones blend between steps.
  if ids.len == 0: return
  let r0 = a.avs.rateOf(ids[0])
  let same = ids.allIt(a.avs.rateOf(it) == r0)
  let setTo = proc (fps: int) = a.rateAvsFps(ids, fps)
  for fps in AvsRates:
    m.radio(if fps == MaxFps: &"{fps} fps (Default)" else: &"{fps} fps", checked = same and r0 == fps,
      action = bindAct(setTo, fps))

proc avsSortMenu(a: App, m: MenuNode) =
  ## Sort by each column, then which way.
  let d = a.avsDlg
  # bindAct: a closure made in a loop would see the loop's last value.
  let sortBy = proc (key: string) =
    a.sortAvs(key, if key == a.avsDlg.sortKey: a.avsDlg.sortDesc else: false)
  for (key, title) in columnTitles():
    m.radio(title, checked = d.sortKey == key, action = bindAct(sortBy, key))
  m.sep()
  m.radio("Ascending", checked = not d.sortDesc, action = proc () = a.sortAvs(a.avsDlg.sortKey, false))
  m.radio("Descending", checked = d.sortDesc, action = proc () = a.sortAvs(a.avsDlg.sortKey, true))
  m.sep()
  m.item("Order Added", enabled = d.sortKey != "added" or d.sortDesc, action = proc () =
    a.sortAvs("added", false))

proc buildAvsMenu(a: App): MenuNode =
  ## Visualizers' context menu: for the highlighted rows, the header or the
  ## space under the rows.
  let d = a.avsDlg
  result = newMenuRoot()
  if d == nil or a.avs == nil: return
  let m = result
  case d.ctx
  of acHeader: a.avsSortMenu(m)
  of acEmpty:
    m.item("Add...", action = proc () = a.askAddAvs())
    m.item("Add Folder...", action = proc () = a.askAddAvsDir())
    m.sep()
    m.check("Show Hidden", checked = d.showHidden, action = proc () = a.showHiddenAvs(not a.avsDlg.showHidden))
    a.avsSortMenu(m.sub("Sort By"))
  of acRows:
    let sel = d.sel.filterIt(it in a.avs.presets)
    if sel.len == 0: return
    let files = sel.filterIt(not it.isBuiltin)
    let anyOn = sel.anyIt(it notin a.cfg.avsDisabled)
    m.item("Play", enabled = sel.len == 1, action = proc () = a.pickAvs(sel[0]))
    m.item(if anyOn: "Turn Off" else: "Turn On", "Space", action = proc () = a.toggleAvs(sel))
    let rm = m.sub("Rating")
    let r0 = d.ratings.getOrDefault(sel[0])
    let same = sel.allIt(d.ratings.getOrDefault(it) == r0)
    rm.radio("None", checked = same and r0 == 0, action = proc () = a.rateAvs(sel, 0))
    let rate = proc (q: int) = a.rateAvs(sel, q)
    for n in 1 .. 5:
      rm.radio(if n == 1: "1 Star" else: &"{n} Stars", checked = same and r0 == n * 4,
        action = bindAct(rate, n * 4))
    a.avsRateMenu(m.sub("Frame Rate"), sel)
    m.sep()
    m.item("Open Containing Directory", enabled = files.len == 1 and sel.len == 1,
      action = proc () = a.showInFolder(files[0]))
    m.item("Copy Path", enabled = files.len > 0, action = proc () =
      setClipboardString(files.join("\n")))
    m.sep()
    m.item("Add...", action = proc () = a.askAddAvs())
    m.item("Add Folder...", action = proc () = a.askAddAvsDir())
    m.item("Remove", "Delete", enabled = files.len > 0, action = proc () = a.removeAvs(files))
    m.sep()
    m.check("Show Hidden", checked = d.showHidden, action = proc () = a.showHiddenAvs(not a.avsDlg.showHidden))
    a.avsSortMenu(m.sub("Sort By"))

proc pollThumbnail(a: App) =
  let id = a.wantedThumb
  if id.len == 0:
    if a.thumb.running:  # turned off meanwhile: no more downloading
      a.thumb.cancel()
      a.thumb = nil
    return
  if a.thumb == nil or a.thumb.id != id:
    a.thumb.cancel()
    a.thumb = fetchThumbnail(id)
    a.dirtyUntil = max(a.dirtyUntil, now() + 0.1)
  elif a.thumb.poll():
    a.dirtyUntil = max(a.dirtyUntil, now() + 0.1)

proc wantedBoard(a: App): string =
  ## The YouTube video id whose storyboard the seek bar previews, "" for none:
  ## a link playing, unless turned off or at Options > Online's Lowest Quality.
  ## Files have their frames (a link saved plays from one).
  if not a.cfg.seekPreview or not a.cfg.ytSeekPreview or a.cfg.streamQuality == sqLowest: return
  let p = a.player
  if a.preview == nil or not p.loaded or not p.path.contains("://"): return
  a.ytCurrentLink.youtubeId

proc shownBoard(a: App): BoardJob =
  ## The storyboard the seek bar previews now, nil for none.
  let id = a.wantedBoard
  if id.len > 0 and a.board != nil and a.board.id == id: a.board else: nil

proc pollBoard(a: App) =
  let id = a.wantedBoard
  if id.len == 0:
    if a.board != nil:  # turned off meanwhile: no more downloading
      a.board.cancel()
      a.board = nil
    return
  if a.board == nil or a.board.id != id:
    let sb = a.ytBoards.getOrDefault(a.ytCurrentLink)
    if sb.sheets.len > 0:
      a.board.cancel()
      a.board = fetchBoard(id, sb)
  elif a.board.poll():
    a.dirtyUntil = max(a.dirtyUntil, now() + 0.1)

proc drawThumbnail(a: App, area: Rect, fb: IVec2) =
  ## The thumbnail, fit in the frame.
  if not a.thumbShown: return
  let img = a.thumb.image
  if a.thumbTexId != a.thumb.id:
    if a.thumbTex == 0: glGenTextures(1, a.thumbTex.addr)
    glBindTexture(GL_TEXTURE_2D, a.thumbTex)
    glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA8.GLint, img.width.GLsizei, img.height.GLsizei, 0,
      GL_RGBA, GL_UNSIGNED_BYTE, img.data[0].addr)
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR.GLint)
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR.GLint)
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE.GLint)
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE.GLint)
    glBindTexture(GL_TEXTURE_2D, 0)
    a.thumbTexId = a.thumb.id
  let sz = vec2(img.width.float32, img.height.float32)
  let size = (sz * min(area.w / sz.x, area.h / sz.y)).floor
  a.quad.draw(a.thumbTex, rectCorners((area.xy + (area.wh - size) / 2).floor, size), fb.vec2)

proc drawVideo(a: App, area: Rect, fb: IVec2) =
  ## GL pass beneath the UI: black frame area and the transformed video.
  let flags = if a.renderNow: MpvRenderUpdateFrame else: 0'u64
  if a.renderNow:
    a.renderNow = false
    a.framePending = false
  a.lfDue = false
  for f in a.lfTrash.mitems: f.target.free()
  a.lfTrash.setLen 0
  glEnable(GL_SCISSOR_TEST)
  glScissor(GLint(area.x), GLint(fb.y.float32 - area.y - area.h), GLsizei(area.w), GLsizei(area.h))
  glClearColor(0, 0, 0, 1)
  glClear(GL_COLOR_BUFFER_BIT)
  glDisable(GL_SCISSOR_TEST)
  if a.holding and a.drawHeld(area, fb, flags): return
  if a.qcBridge and a.qcTex != 0:
    # Show Quick Cover: its snapshot while mpv sets the picture up again,
    # still taking mpv's frames so it isn't held up.
    if (flags and MpvRenderUpdateFrame) != 0:
      a.player.target.ensureSize(max(16, a.player.target.w), max(16, a.player.target.h))
      a.player.render.render(a.player.target)
    let ts = a.qcTexSize.vec2
    let size = ts * min(area.w / ts.x, area.h / ts.y)
    let center = area.xy + area.wh / 2
    glEnable(GL_SCISSOR_TEST)
    glScissor(GLint(area.x), GLint(fb.y.float32 - area.y - area.h), GLsizei(area.w), GLsizei(area.h))
    a.quad.draw(a.qcTex, transformedCorners(center, size, a.xf.rotation), fb.vec2)
    if a.animOn: a.drawAnim(center, size, fb)
    glDisable(GL_SCISSOR_TEST)
    return
  if not a.player.hasVideo or a.player.stopped:
    # Still consume frames so mpv keeps its pipeline moving.
    if (flags and MpvRenderUpdateFrame) != 0:
      a.player.target.ensureSize(16, 16)
      a.player.render.render(a.player.target)
    a.drawThumbnail(area, fb)
    if a.avsShown:
      a.avsArea = area.wh
      if a.avs != nil: a.avs.draw(a.quad, area, fb)
    return
  if a.player.isSpherical:
    a.drawSphere(area, fb, flags)
    return
  let (center, size) = a.videoGeometry(area)
  if size.x < 1 or size.y < 1: return
  # The target is padded around the video to move centered subtitles.
  let pad = a.subPadding()
  let full = size + vec2(pad.l + pad.r, pad.t + pad.b)
  # Render at the on-screen size (mpv does the high-quality scaling); cap the
  # texture so extreme zoom doesn't allocate huge buffers.
  let cap = min(1'f32, 4096 / max(full.x, full.y))
  let (mx, my, (tw, th)) = a.applySubLayout(size, pad,
    (max(1, int(round(full.x * cap))), max(1, int(round(full.y * cap)))))
  let resized = tw != a.player.target.w or th != a.player.target.h
  a.player.target.ensureSize(tw, th)
  if resized or (flags and MpvRenderUpdateFrame) != 0:
    a.player.render.render(a.player.target)
    if (flags and MpvRenderUpdateFrame) != 0:  # a picture of its own
      a.rbPicAt = now()
      a.rbPicDue = if a.frameDue != 0: a.frameDue else: mpv_get_time_ns(a.player.h)
      # Near the keyframe the bridge is ready for, or standing still there:
      # which frame it is (bridgeFrames).
      if a.rbState == rbReady and a.rbFrames.len > 0 and a.player.backward and
         (a.rbStaleAt > 0 or a.player.timePos < a.rbFrames[^1].t + 0.5):
        a.rbPicSig = a.pictureSig(a.player.target)
        a.rbPicSigAt = now()
        discard a.bridgeCaughtUp()
  a.renderStandby()
  a.takeLoopFrames(tw, th)
  a.takeStepFrames(tw, th)
  a.takeBridgeFrames(tw, th)
  a.renderOsdLayer(area)
  glEnable(GL_SCISSOR_TEST)
  glScissor(GLint(area.x), GLint(fb.y.float32 - area.y - area.h), GLsizei(area.w), GLsizei(area.h))
  # Size and shift the padded quad so the texels mpv filled with video land
  # exactly on the video's own rect (margins are whole texels, `full` isn't).
  let k = vec2(size.x / max(1, tw - mx[0] - mx[1]).float32, size.y / max(1, th - my[0] - my[1]).float32)
  let quadSize = vec2(tw.float32 * k.x, th.float32 * k.y)
  let sh = vec2((mx[1] - mx[0]).float32 * k.x / 2, (my[1] - my[0]).float32 * k.y / 2)
  let rad = a.xf.rotation * PI.float32 / 180
  let shift = vec2(sh.x * cos(rad) - sh.y * sin(rad), sh.x * sin(rad) + sh.y * cos(rad))
  let tex = if a.lfShow >= 0 and a.lfShow < a.lfFrames.len and
                a.lfFrames[a.lfShow].target.w == tw and a.lfFrames[a.lfShow].target.h == th:
              a.lfFrames[a.lfShow].target.tex
            elif a.sfShow >= 0 and a.sfShow < a.sfFrames.len and
                 a.sfFrames[a.sfShow].target.w == tw and a.sfFrames[a.sfShow].target.h == th:
              a.sfFrames[a.sfShow].target.tex
            elif a.rbShow >= 0 and a.rbShow < a.rbFrames.len and
                 a.rbFrames[a.rbShow].target.w == tw and a.rbFrames[a.rbShow].target.h == th:
              a.rbFrames[a.rbShow].target.tex
            else: a.player.target.tex
  if traceTurns:
    # Each frame shown: the player's own (0) or a bridge's (1).
    let bridged = a.rbShow >= 0 and a.rbShow < a.rbFrames.len and tex == a.rbFrames[a.rbShow].target.tex
    let (src, ft) = if bridged: (1, a.rbFrames[a.rbShow].t) else: (0, a.player.timePos)
    if src != a.rbTraceSrc or ft != a.rbTraceT:
      (a.rbTraceSrc, a.rbTraceT) = (src, ft)
      a.turnTrace(&"shown {src} {ft:.4f}")
  a.videoCorners = transformedCorners(center + shift, quadSize, a.xf.rotation)
  a.quad.draw(tex, a.videoCorners, fb.vec2)
  if a.animOn: a.drawAnim(center, size, fb)
  a.drawOsdLayer(area, fb)
  glDisable(GL_SCISSOR_TEST)

proc drawPreview(a: App, fb: IVec2) =
  if a.preview == nil: return
  if a.previewFlag:
    a.previewFlag = false
    let flags = a.preview.render.update()
    if (flags and MpvRenderUpdateFrame) != 0 and a.preview.target.fbo != 0:
      a.preview.render.render(a.preview.target)
  if a.showPreview and a.preview.hasFrame:
    let q = a.px(a.previewQuad)
    a.quad.draw(a.preview.target.tex, rectCorners(q.xy, q.wh), fb.vec2)

# --- UI panels --------------------------------------------------------------

proc seekBarContext(a: App, pos: Vec2) =
  ## Opens the seek bar's context menu for the point pos on it.
  let r = a.seekRect
  let (x0, w, dur, span) = (r.x + 12, r.w - 24, a.player.duration, a.seekSpan)
  if dur <= 0 or not a.player.loaded: return
  a.ctxSeekT = min(clamp((pos.x - x0) / w, 0, 1) * span, dur)
  a.ctxBookmark = -1
  # Marks hidden (Show Marks off) aren't picked: all but an active loop's.
  let marks = a.cfg.seekMarks
  let loops = marks or a.abLoop and a.loopReady
  var best = max(a.cfg.snapDistance, 4)
  if marks:
    for i, b in a.fileBookmarks:
      let d = abs(x0 + w * (b.time / span) - pos.x)
      if d <= best:
        best = d
        a.ctxBookmark = i
  # Nearest chapter, bookmark or loop mark, for the loop marks.
  a.ctxOnMarker = a.ctxBookmark >= 0
  if a.ctxOnMarker: a.ctxMarkerT = a.fileBookmarks[a.ctxBookmark].time
  var times: seq[float]
  if marks:
    for c in a.player.chapters: times.add c.time
  if a.hasLoopA and loops: times.add a.loopA
  if a.hasLoopB and loops: times.add a.loopB
  for mt in times:
    let d = abs(x0 + w * (mt / span) - pos.x)
    if d < best or (d <= best and not a.ctxOnMarker):
      best = d
      a.ctxOnMarker = true
      a.ctxMarkerT = mt
  a.ctxMenu = cmSeekBar
  a.menus.openContext(pos)

const
  SkipMin = 0.25  ## a hole in a link's download worth showing, seconds
  SeekClickHold = 0.25  ## the seek bar held longer than a click, seconds

proc heldRanges(a: App): seq[(float, float)] =
  ## What's at hand of what's playing, in order and joined: mpv's cache and,
  ## for a link, what's been saved of it in the quality it plays in.
  let p = a.player
  var spans = p.buffered
  if p.path.isWebLink:
    for g in a.savedIn(p.path).segs: spans.add (g.start, g.stop)
    if a.recUrl == p.path: spans.add (a.rec.start, a.rec.stop)
  spans.sort(proc (x, y: (float, float)): int = cmp(x[0], y[0]))
  for s in spans:
    if result.len > 0 and s[0] <= result[^1][1] + SkipMin:
      result[^1][1] = max(result[^1][1], s[1])
    else: result.add s

proc drawWave(a: App, wv: Wave, x0, x1: float32, dur: float, cy, half, playX: float32,
              skips: seq[(float32, float32, float32)]) =
  ## The seek bar's waveform from x0 (the start) to x1 (dur), a column per
  ## unit: the peaks dim, the loudness (RMS) bright over them, played up to
  ## playX in the accent's colors; where nothing's decoded, nothing. Within
  ## `skips` (from x, to x, stripeOrigin: a link's skipped stretches), striped
  ## in step with their ribbons.
  let ui = a.ui
  let cols = int(x1 - x0)
  if cols <= 0 or wv.filled == 0 or dur <= 0: return
  let top = max(wv.top, 0.05)  # silence stays flat
  for i in 0 ..< cols:
    let b0 = int(dur * i.float / cols.float / wv.bucket)
    if b0 >= wv.peak.len: break
    let b1 = min(wv.peak.len, max(b0 + 1, int(ceil(dur * float(i + 1) / cols.float / wv.bucket))))
    var (pk, rm) = (-1'f32, -1'f32)  # below 0: not decoded
    for b in b0 ..< b1:
      pk = max(pk, wv.peak[b])
      rm = max(rm, wv.rms[b])
    if pk < 0: continue
    let x = x0 + i.float32
    let played = x < playX
    let ph = round(min(1, pk / top) * half)
    let rh = round(min(1, rm / top) * half)
    var (striped, origin) = (false, 0'f32)  # x in a skipped stretch: its stripes
    for (lx, rx, o) in skips:
      if x + 0.5 >= lx and x + 0.5 < rx: (striped, origin) = (true, o)
    if not striped:
      if ph > 0: ui.rect(rect(x, cy - ph, 1, ph * 2), if played: colWavePlayed else: colWave)
      if rh > 0: ui.rect(rect(x, cy - rh, 1, rh * 2), if played: colAccent else: colWaveRms)
    else:
      if ph > 0: ui.stripedColumn(x, cy - ph, cy + ph, if played: colWavePlayed else: colWave, origin)
      if rh > 0: ui.stripedColumn(x, cy - rh, cy + rh, if played: colAccent else: colWaveRms, origin)

proc seekBar(a: App, r: Rect) =
  let ui = a.ui
  let p = a.player
  a.seekRect = r
  ui.rect(r, colPanel)
  let x0 = r.x + 12
  let w = r.w - 24
  let cy = r.y + r.h / 2
  let dur = p.duration
  # Waveform: its top edge, dragged up, makes the bar taller (never shorter
  # than without it); the video frame gives the room.
  let waveOn = a.cfg.seekWaveform
  if waveOn:
    a.seekGrip = rect(r.x, r.y, r.w, SeekGripH)
    if ui.hover(a.seekGrip) and ui.pressed() and not a.seekDragging:
      ui.activeId = "seekresize"
      a.seekResizeFrom = (ui.mouse.y, r.h)
      ui.consumeClick()
    if ui.activeId == "seekresize":
      let (y0, h0) = a.seekResizeFrom
      let others = a.bottomHeight - r.h +
        (if a.fullscreen: 0'f32 else: a.menuBarHeight + (if a.cfg.showRunLog: a.runLogHeight else: 0) +
          (if a.cfg.showSubEditor: a.subEditorHeight else: 0))
      a.cfg.waveformHeight = clamp(h0 - (ui.mouse.y - y0), SeekBarHeight,
        max(SeekBarHeight, ui.size.y - others - MinWindow.y.float32 / 2))
  let half = round((r.h - 12) / 2)  # the waveform's, above and below cy
  let wv = if waveOn and a.wave != nil and a.waveKey.len > 0: a.wave else: nil
  let showWave = wv != nil and wv.filled > 0 and dur > 0 and p.loaded
  # A short file's delay takes up the bar past its end.
  let pad = if a.padLen > 0: a.padLen else: a.shortAudioPad
  let span = dur + pad
  a.seekSpan = span
  let active = a.seekDragging
  # The bar spans the window's width, so leaving it sideways leaves the window
  # too, and Windy keeps reporting the last pointer position from inside it.
  let mouseIn = ui.fakeMouse.x >= 0 or a.window.mouseInside
  let barR = if waveOn: rect(r.x, r.y + SeekGripH, r.w, r.h - SeekGripH) else: r
  let hov = (ui.hover(barR) and mouseIn and ui.activeId != "seekresize" or active) and
    dur > 0 and p.loaded
  let th = if hov: 6'f32 else: 4'f32
  let endX = if span > 0: round(x0 + w * (dur / span)) else: x0 + w
  let landing = p.landingOn
  let cur = if active: a.seekDragT
            elif landing >= 0: landing
            elif a.padLen > 0: dur + a.padElapsed
            elif pad > 0 and p.eofReached or a.atLastFrame: dur
            else: p.timePos
  let frac = if dur > 0: clamp(cur / span, 0, 1) else: 0
  let held = a.heldRanges
  if showWave:
    # The bare midline where nothing's decoded, in the read-ahead's color
    # where a link is held.
    ui.rect(rect(x0, cy - 0.5, endX - x0, 1), colTrack)
    if wv.parts:
      for (bs, be) in held:
        let bx = x0 + w * clamp(bs / span, 0, 1)
        ui.rect(rect(bx, cy - 0.5, x0 + w * clamp(be / span, 0, 1) - bx, 1), colBuffered)
  else:
    ui.rect(rect(x0, cy - th / 2, endX - x0, th), colTrack)
    if dur > 0 and p.loaded:
      # What has been read ahead, beneath the played part.
      for (bs, be) in held:
        let bx = x0 + w * clamp(bs / span, 0, 1)
        ui.rect(rect(bx, cy - th / 2, x0 + w * clamp(be / span, 0, 1) - bx, th), colBuffered)
    ui.rect(rect(x0, cy - th / 2, min(w * frac, endX - x0), th), colAccent)
  # What a link's download jumped over, up to as far as it got: a ribbon of
  # stripes, in the played part's color left of the knob; the waveform, where
  # it has some of it, striped in step with it.
  var skips: seq[(float32, float32, float32)]  # from x, to x, stripeOrigin
  if dur > 0 and p.loaded and p.path.isWebLink:
    let reach = max(p.timePos, if held.len > 0: held[^1][1] else: 0)
    var at = 0.0
    for (bs, be) in held & @[(reach, reach)]:
      if bs - at >= SkipMin:
        let (lx, rx) = (x0 + w * clamp(at / span, 0, 1), x0 + w * clamp(bs / span, 0, 1))
        let zone = rect(lx, cy - th / 2, rx - lx, th)
        ui.rect(zone, colTrack)
        ui.stripes(zone, colTextDisabled)
        if x0 + w * frac > lx:
          ui.stripes(rect(lx, zone.y, min(x0 + w * frac, rx) - lx, th), colAccent)
        skips.add (lx.float32, rx.float32, stripeOrigin(zone))
      at = max(at, be)
  if showWave:
    a.drawWave(wv, x0, endX, dur, cy, half, x0 + w * frac, skips)
    # Where each skipped stretch starts and ends, across the waveform.
    for (lx, rx, _) in skips:
      for bx in [lx, rx - 1]:
        ui.rect(rect(round(bx), cy - half, 1, half * 2), colTextDim)
  if pad > 0 and dur > 0 and p.loaded:
    # Past the "]" the audio has ended: stripes that fill as the delay runs.
    let zone = rect(endX, cy - th / 2, x0 + w - endX, th)
    ui.stripes(zone, colTextDisabled)
    if x0 + w * frac > endX:
      ui.stripes(rect(endX, zone.y, x0 + w * frac - endX, th), colAccent)
    ui.rect(rect(endX - 1, cy - 7, 2, 14), colText)
    ui.rect(rect(endX - 5, cy - 7, 4, 2), colText)
    ui.rect(rect(endX - 5, cy + 5, 4, 2), colText)

  # Marks span the waveform's height; without it, a little over the bar's.
  let markH = if showWave: half + 1 else: 0'f32
  # Show Marks off hides all but an active loop's.
  let marks = a.cfg.seekMarks
  let loopOn = a.abLoop and a.loopReady
  # A-B loop: the looped span when active, and each mark set.
  if dur > 0 and p.loaded:
    if loopOn:
      let (lx, rx) = (x0 + w * (a.loopA / span), x0 + w * (a.loopB / span))
      ui.rect(rect(lx, cy + max(th / 2, markH) + 2, rx - lx, 2), colLoop)
    if marks or loopOn:
      for (has, lt) in [(a.hasLoopA, a.loopA), (a.hasLoopB, a.loopB)]:
        if has:
          let lx = round(x0 + w * (lt / span))
          let lh = max(9'f32, markH)
          ui.rect(rect(lx - 1, cy - lh, 2, lh * 2), colLoop)

  # Markers: chapters, bookmarks and loop marks, all snapped to. Loop marks
  # are drawn above, and name the hover label only while snapped to. The
  # fifth field: it names the hover label up to the next one, as a chapter
  # does. The last: it's shown, so drawn and snapped to.
  var markers: seq[(float, string, ColorRGBX, bool, bool, bool)]
  for i, c in p.chapters:
    markers.add (c.time, (if c.title.len > 0: c.title else: &"Chapter {i + 1}"), colMarker, false, true, marks)
  for i, b in a.fileBookmarks:
    markers.add (b.time, b.label(i), colBookmark, false, a.cfg.bookmarksAsChapters, marks)
  if a.hasLoopA: markers.add (a.loopA, "Loop A", colLoop, true, false, marks or loopOn)
  if a.hasLoopB: markers.add (a.loopB, "Loop B", colLoop, true, false, marks or loopOn)
  markers.sort(proc (x, y: (float, string, ColorRGBX, bool, bool, bool)): int = cmp(x[0], y[0]))

  # While the seek bar's context menu is open, the hover label and thumbnail
  # stay where it was opened.
  let pinned = a.menus.contextOpen and a.ctxMenu == cmSeekBar and dur > 0 and p.loaded
  let mx = if pinned: a.menus.contextAnchor.x else: ui.mouse.x
  var t = 0.0
  var snapped = -1
  if hov or pinned:
    t = min(clamp((mx - x0) / w, 0, 1) * span, dur)
    if a.cfg.snapWithShift == a.window.shift:
      var best = a.cfg.snapDistance
      for i, m in markers:
        if not m[5]: continue
        let d = abs(x0 + w * (m[0] / span) - mx)
        if d <= best:
          best = d
          snapped = i
      if snapped >= 0: t = markers[snapped][0]

  for i, m in markers:
    if dur <= 0: break
    if not m[5]: continue
    let mx = round(x0 + w * (m[0] / span))
    let hl = i == snapped
    if m[3] and not hl: continue
    let mh = max(if hl: 8'f32 else: 6'f32, markH + (if hl: 1 else: 0))
    ui.rect(rect(mx - (if hl: 1.5 else: 1), cy - mh, (if hl: 3 else: 2), mh * 2),
      if hl: colWhite else: m[2])

  if dur > 0 and p.loaded:
    if showWave:
      # A playhead across the waveform for a knob.
      ui.rect(rect(round(x0 + w * frac) - 1, cy - half - 2, 2, half * 2 + 4), colWhite)
    else:
      ui.icon("knob16", vec2(x0 + w * frac, cy), colWhite)

  if hov and not active and ui.released(MouseRight):
    a.seekBarContext(ui.mouse)

  # Dragging / clicking
  if hov and ui.pressed() and not active:
    a.seekDragging = true
    ui.consumeClick()
    a.seekDragT = t
    p.stopped = false
    # Exact right away: a keyframe's seek would show that frame and its time,
    # and playing would go on from there, until the button is let go.
    (a.dragSought, a.dragExact, a.lastDragSeekAt) = (t, true, now())
    a.seekTo(t)
  if a.seekDragging:
    if ui.down():
      a.seekDragT = t
      if t != a.dragSought and now() - a.lastDragSeekAt > 0.06:
        # Quick ones between marks; one snapped to is a place to be at exactly.
        (a.dragSought, a.dragExact, a.lastDragSeekAt) = (t, snapped >= 0, now())
        a.seekTo(t, exact = a.dragExact)
    else:
      a.seekDragging = false
      # Played on from there while held: back to where the knob is.
      let playedOn = not p.paused and now() - a.lastDragSeekAt > SeekClickHold
      if t != a.dragSought or not a.dragExact or playedOn: a.seekTo(t)

  # Hover label and thumbnail
  a.showPreview = false
  if hov or pinned:
    var label = fmtTime(t, a.cfg.showMillis, a.player.duration)
    if snapped >= 0: label.add "  " & markers[snapped][1]
    else:
      # Not snapping: a bookmark under the pointer still names itself, by the
      # reach the context menu picks markers with. The chapter the time is in
      # names itself even with the marks hidden.
      var on = -1
      var best = max(a.cfg.snapDistance, 4)
      for i, m in markers:
        let d = abs(x0 + w * (m[0] / span) - mx)
        if m[5] and not m[3] and not m[4] and d <= best:
          best = d
          on = i
      if on < 0:
        for i in countdown(markers.high, 0):
          if markers[i][0] <= t and markers[i][4]:
            on = i
            break
      if on >= 0: label.add "  " & markers[on][1]
    let ts = ui.textSize(label, FontSmall)
    var boxW = max(ts.x + 16, 60)
    var imgH = 0'f32
    let wantPreview = a.cfg.seekPreview and p.hasRealVideo and a.preview != nil and
      fileExists(p.path)
    if wantPreview:
      let pw = 224'f32
      let asp = a.videoAspect
      imgH = round(pw / (if asp > 0: asp else: 16 / 9))
      boxW = max(boxW, pw + 8)
      a.preview.request(p.path, t)
      a.preview.target.ensureSize(int(pw * ui.scale), int(imgH * ui.scale))
    var haveFrame = wantPreview
    let board = if wantPreview: nil else: a.shownBoard
    if board != nil:
      # Once its sheet is in; the fetching goes left to right.
      let pw = 224'f32
      imgH = round(pw * board.board.height.float32 / board.board.width.float32)
      boxW = max(boxW, pw + 8)
      let (sheet, crop) = board.tile(t)
      haveFrame = sheet.len > 0
      if haveFrame:
        a.preview.showImage(sheet, crop)
        a.preview.target.ensureSize(int(pw * ui.scale), int(imgH * ui.scale))
    let boxH = ts.y + 8 + (if imgH > 0: imgH + 4 else: 0)
    var bx = clamp(mx - boxW / 2, 4, ui.size.x - boxW - 4)
    let by = r.y - boxH - 6
    if pinned:
      # Keep clear of the menu: beside it when they would overlap.
      let mr = a.menus.contextRect
      if mr.w > 0 and overlaps(rect(bx, by, boxW, boxH), mr):
        bx = if mr.x - boxW - 4 >= 4: mr.x - boxW - 4
             else: min(mr.x + mr.w + 4, ui.size.x - boxW - 4)
    ui.sk.pushLayer(PopupsLayer)
    ui.rect(rect(bx, by, boxW, boxH), colPopup)
    ui.border(rect(bx, by, boxW, boxH), colBorder)
    if imgH > 0:
      let q = rect(bx + (boxW - 224) / 2, by + 4, 224, imgH)
      if haveFrame and a.preview.hasFrame:
        a.previewQuad = q
        a.showPreview = true
      else:
        ui.rect(q, colVideoBg)
    ui.textIn(label, rect(bx, by + boxH - ts.y - 6, boxW, ts.y + 4), colText, FontSmall, h = CenterAlign)
    ui.sk.popLayer()

proc volumeSlider(a: App, r: Rect) =
  let ui = a.ui
  let v = a.player.volume
  let hov = ui.hover(r) or ui.activeId == "volume"
  let cy = r.y + r.h / 2
  ui.rect(rect(r.x, cy - 2, r.w, 4), colTrack)
  let frac = clamp(v / 100, 0, 1)
  ui.rect(rect(r.x, cy - 2, r.w * frac, 4),
    if a.player.muted: colTextDisabled elif v > 100: colMarker else: colAccent)
  ui.icon("knob16", vec2(r.x + r.w * frac, cy), if hov: colWhite else: colText)
  if ui.hover(r) and ui.pressed():
    ui.activeId = "volume"
    ui.consumeClick()
  if ui.activeId == "volume" and ui.down():
    a.player.setVolume(round(clamp((ui.mouse.x - r.x) / r.w, 0, 1) * 100))
  ui.tip(r, &"Volume {int(round(v))}%")

const
  CtlButtonW = 36'f32
  CtlStep = CtlButtonW + 2       ## a button and the gap after it
  CtlSepW = 10'f32               ## a divider between button groups
  CtlVolumeW = 100'f32           ## the volume slider
  CtlHintsMargin = 60'f32        ## room past the full controls the key hints want

proc controlsVolumeW(a: App): float32 =
  ## Width of the volume group at the right of the controls bar: the
  ## shield, the percentage, the mute button and the slider.
  let pct = &"{int(round(a.player.volume))}%"
  CtlButtonW + 6 + a.ui.textSize(pct, FontSmall).x + 6 + CtlButtonW + 6 + CtlVolumeW + 16

proc setShield(a: App, on: bool) =
  ## On, files opened from the file manager start a player of their own
  ## (whatever "Same player for each media file" says): this one stops
  ## listening, so a later launch finds nobody to hand them to. Off, it
  ## listens again, unless another player took over meanwhile.
  a.shielded = on
  if on:
    a.instance.close()
    a.instance = nil
  elif a.instance == nil and not a.scripted:
    var launch = lockLaunch(wait = 0.5)
    if launch.held: a.instance = startServer()
    launch.unlock()
    a.instanceRetry = now()
  a.osd(if on: "Shield on: files opened elsewhere start a new player"
        else: "Shield off")

proc trackerButton(a: App): bool =
  ## A tracker module plays, and libopenmpt is here to play it with settings.
  a.isModule and modstream.available()

proc controlsTier(a: App, w: float32): int =
  ## How much a controls bar w wide drops as the window narrows: 0 keeps
  ## everything, 1 hides the status bar's key hints, 2 the Repeat,
  ## Equalizer, Tracker and ReplayGain buttons (and a link's quality one),
  ## 3 the rate buttons, 4 previous/next.
  let quality = if a.player.path.isWebLink: CtlStep else: 0
  let tracker = if a.trackerButton: CtlSepW + CtlStep else: 0
  let rg = if a.rgButton: CtlSepW + CtlStep else: 0
  let need = [6 + 3 * CtlStep, CtlSepW + 2 * CtlStep, 2 * CtlStep,
              CtlSepW + 2 * CtlStep + quality + tracker + rg]
  var full = a.controlsVolumeW + 10
  for n in need: full += n
  if w >= full + CtlHintsMargin: return 0
  result = 1
  # Drop the groups from the right of the list until the rest fits.
  for i in countdown(need.high, 1):
    if w >= full: return
    full -= need[i]
    inc result

proc dragWindowFrom(a: App, area: Rect) =
  ## A press in area (an empty part of the window, not taken by something
  ## drawn before) that moves more than 4 pixels moves the window, as on the
  ## video frame; a click alone does nothing. Not in full screen.
  let ui = a.ui
  if not a.fullscreen and area.w > 0 and area.h > 0 and ui.hover(area) and ui.pressed():
    a.movePress = true
    a.movePressPos = ui.mouse
  if a.movePress:
    if not ui.down() or a.fullscreen: a.movePress = false
    elif (ui.mouse - a.movePressPos).length > 4:
      a.movePress = false
      a.window.startWindowDrag()

proc controls(a: App, r: Rect) =
  ## The playback buttons and the volume. A narrow bar drops buttons in
  ## the order controlsTier gives; past that, the volume clips at the right.
  let ui = a.ui
  let p = a.player
  ui.rect(r, colPanel)
  ui.sk.pushClipRect(r)
  let tier = a.controlsTier(r.w)
  let bw = CtlButtonW
  let bh = r.h - 8
  var x = r.x + 6
  let y = r.y + 4
  template btn(id, iconName, tipText: string, enabled: bool, toggled: bool,
               toggledCol: ColorRGBX, body: untyped) =
    if ui.iconButton(id, rect(x, y, bw, bh), iconName & "20", tipText, enabled, toggled, toggledCol):
      body
    x += CtlStep
  template btn(id, iconName, tipText: string, enabled: bool, toggled: bool, body: untyped) =
    btn(id, iconName, tipText, enabled, toggled, colAccent, body)
  template divider() =
    ui.rect(rect(x + 4, y + 6, 1, bh - 12), colBorder)
    x += CtlSepW
  # Mirrored and cyan while playing in reverse; right-click opens its menu.
  let playR = rect(x, y, bw, bh)
  let rev = p.loaded and a.heading  # a turn on its way shows already
  let playTip =
    if rev: "Playing in reverse (click to play forward)"
    elif a.cfg.reversePlayback: "Play (while playing: reverse)"
    else: "Play"
  btn("play", if rev: "playrev" else: "play", playTip & " (right-click for options)",
      p.loaded or a.cfg.recentFiles.len > 0, rev or p.playing or a.padRunning,
      if rev: colLoop else: colAccent):
    a.playButton()
  if ui.hover(playR) and ui.released(MouseRight):
    a.ctxMenu = cmPlay
    a.menus.openContext(ui.mouse)
  # Right-click on Pause or Stop opens its "... after current" menu; a white
  # dot at the top right of the symbol shows it on. Not greyed out with
  # nothing open: it can be set before playing.
  template afterCurrentMark(br: Rect, mode: AfterCurrent, menu: ContextMenu, corner: Vec2) =
    if ui.hover(br) and ui.released(MouseRight):
      a.ctxMenu = menu
      a.menus.openContext(ui.mouse)
    if a.afterCurrent == mode:
      # corner: the symbol's top right in its 20 px icon; the dot sits just past it.
      # White when it goes off once used, indigo when preserved.
      let origin = (br.xy + br.wh / 2 - vec2(10, 10)).floor
      ui.icon("dot6", origin + corner + vec2(3, -3),
              if a.afterCurrentKept: colAccent else: colWhite)
  let afterTip = " (right-click for options)"
  let pauseR = rect(x, y, bw, bh)
  btn("pause", "pause",
      (if a.afterCurrent == acPause: "Pause: pausing after current" else: "Pause") & afterTip,
      p.loaded, p.loaded and p.paused and not p.stopped and not a.padRunning): a.pause()
  afterCurrentMark(pauseR, acPause, cmPause, vec2(15, 4))
  let stopR = rect(x, y, bw, bh)
  btn("stop", "stop",
      (if a.afterCurrent == acStop: "Stop: stopping after current" else: "Stop") & afterTip,
      p.loaded, p.stopped): a.stop()
  afterCurrentMark(stopR, acStop, cmStop, vec2(15, 5))
  if tier < 4:
    divider()
    let navOk = p.loaded and not a.playlistLocked
    btn("prev", "prev", "Previous", navOk, false): a.navigate(-1)
    if tier < 3:
      btn("slower", "slower", "Slow down", p.loaded, false): a.changeRate(-1)
      btn("faster", "faster", "Fast-forward", p.loaded, false): a.changeRate(1)
    btn("next", "next", "Next", navOk, false): a.navigate(1)
  if tier < 2:
    divider()
    # Click cycles off, Repeat and Loop A-B (with both marks set); right-click
    # opens the Repeat menu. Cyan like the marks while the A-B loop runs.
    let loopR = rect(x, y, bw, bh)
    let abOn = a.abLoop and a.loopReady
    let tipText =
      if abOn: "Loop A-B"
      elif a.cfg.repeatForever: "Repeat: on"
      else: "Repeat: off"
    btn("loop", "loop", tipText & " (click to cycle, right-click for options)",
        true, a.cfg.repeatForever or abOn, if abOn: colLoop else: colAccent):
      a.cycleLoop()
    if ui.hover(loopR) and ui.released(MouseRight):
      a.ctxMenu = cmRepeat
      a.menus.openContext(ui.mouse)
    # Lit while its window is open, blue while it's on.
    let eqOn = a.equalizer.on
    btn("equalizer", "equalizer", "Equalizer", true, eqOn or a.eqWin != nil and a.eqWin.visible,
        if eqOn: colEqualizer else: colAccent):
      a.toggleEqualizer()
    # A link's video and audio quality, picked from what it offers.
    if p.path.isWebLink:
      let gearR = rect(x, y, bw, bh)
      a.qualityRect = gearR
      let shown = a.menus.contextOpen and a.ctxMenu == cmQuality
      btn("quality", "gear", "Quality", p.loaded, shown):
        a.ctxMenu = cmQuality
        a.menus.openContext(gearR.xy, sticky = true, keep = gearR, above = true)
    # A module's pitch and how its samples follow the speed (trackerPanel).
    if a.trackerButton:
      divider()
      a.tkButton = rect(x, y, bw, bh)
      let custom = a.trackerCustom
      btn("tracker", "tracker", "Tracker playback", true, a.tkOpen or custom,
          if custom: colEqualizer else: colAccent):
        a.setTrackerPanel(not a.tkOpen)
    # ReplayGain: purple while on for a file without values, blue while the
    # file's values apply; lit while its menu is open.
    if a.rgButton:
      divider()
      let rgR = rect(x, y, bw, bh)
      a.rgRect = rgR
      let on = a.cfg.replayGain != rgOff
      let applied = on and a.currentRg.known
      let shown = a.menus.contextOpen and a.ctxMenu == cmReplayGain
      let tipText =
        if not on: "ReplayGain: off"
        elif applied: "ReplayGain: " & fmtDb(a.currentRg.applied(a.cfg.replayGain == rgAlbum,
          a.cfg.replayGainPreamp, a.cfg.replayGainNoClip), 2) & " applied"
        else: "ReplayGain: no values in this file"
      btn("replaygain", "replaygain", tipText, true, on or shown,
          if applied: colEqualizer else: colAccent):
        a.ctxMenu = cmReplayGain
        a.menus.openContext(rgR.xy, sticky = true, keep = rgR, above = true)

  # Volume on the right, never over the buttons.
  let vx = max(r.x + r.w - a.controlsVolumeW, x + 4)
  let sr = rect(vx + a.controlsVolumeW - CtlVolumeW - 16, r.y, CtlVolumeW, r.h)
  a.volumeSlider(sr)
  let vb = rect(sr.x - bw - 6, y, bw, bh)
  let volIcon = if p.muted: "nosound20" else: "volume20"
  if ui.iconButton("mute", vb, volIcon, if p.muted: "Unmute" else: "Mute"):
    a.setMute(not p.muted)
  let pct = &"{int(round(p.volume))}%"
  let pw = ui.textSize(pct, FontSmall).x
  ui.textIn(pct, rect(vb.x - pw - 6, r.y, pw + 2, r.h), colTextDim, FontSmall)
  let shieldTip =
    if a.shielded: "Shield on: files opened from the file manager start a new player"
    else: "Shield: make files opened from the file manager start a new player"
  let shieldX = vb.x - pw - 6 - 6 - bw
  if ui.iconButton("shield", rect(shieldX, y, bw, bh), "shield20",
                   shieldTip, true, a.shielded, colAccent):
    a.setShield(not a.shielded)
  ui.sk.popClipRect()
  # The empty stretch between the buttons and the volume moves the window
  # when dragged, like the video frame (not in full screen).
  a.dragWindowFrom(rect(x + 2, r.y, shieldX - 2 - (x + 2), r.h))

type KeyHint = tuple[key, label: string]

proc modifierHints(a: App): seq[seq[KeyHint]] =
  ## Shortcuts reachable with the modifiers currently held, in groups: the
  ## keys set in Options > Player > Keys, one group per command group, then
  ## the mouse gestures.
  let w = a.window
  var (c, s, al) = (w.ctrl, w.shift, w.alt)
  if a.fakeMods.len > 0:
    (c, s, al) = ("ctrl" in a.fakeMods, "shift" in a.fakeMods, "alt" in a.fakeMods)
  var mods: set[KeyMod]
  if c: mods.incl kmCtrl
  if s: mods.incl kmShift
  if al: mods.incl kmAlt
  if mods == {}: return
  let rot = &"{a.cfg.rotateStep:g}°"
  # View toggles and pan/rotate/scale only show with "Show all shortcuts".
  let all = a.cfg.showAllShortcuts
  let viewToggles = {kaCompact, kaSeekBar, kaControls, kaStatus, kaCycleBars, kaCycleBarsBack, kaPlaylist, kaSubEditor, kaRunLog, kaLibrary, kaShowOsd}
  # Ctrl+C copies the run log's selected text while there is some (handleKeys).
  let logSel = a.cfg.showRunLog and a.rlSelection.len > 0
  # Keys the subtitle editor takes while it has them (subEditorKeys): not
  # their commands' then.
  let seTyping = a.ui.focusId.startsWith("se-")
  let seKeys = a.cfg.showSubEditor and (a.seFocused or seTyping)
  let seTaken: set[Button] =
    if not seKeys: {}
    elif mods == {kmCtrl}: (if seTyping: {KeyS, KeyZ, KeyY, KeyF, KeyH}
                            else: {KeyS, KeyZ, KeyY, KeyF, KeyH, KeyD, KeyK, KeyJ})
    elif mods == {kmCtrl, kmShift}: {KeyS, KeyZ, KeyY, KeyF, KeyH}
    elif mods == {kmShift} and not seTyping: {KeyInsert}
    else: {}
  for g in KeyGroup:
    if g == kgPan and not all: continue
    var hints: seq[KeyHint]
    var done: set[KeyAction]
    # Clusters still on their default keys share one hint.
    for (acts, key, label) in [(@SubAlignActions, "Num1-9", "Align Subtitles"),
                               (@SubMoveActions, "Arrows", "Move Subtitles")]:
      if Actions[acts[0]].group == g and acts.allIt(a.cfg.isDefault(it)) and
         a.cfg.combos(acts[0]).len > 0 and a.cfg.combos(acts[0])[0].mods == mods:
        hints.add (key, label)
        for x in acts: done.incl x
    for act in KeyAction:
      if Actions[act].group != g or act in done: continue
      if act in viewToggles and not all: continue
      let ks = a.cfg.combos(act).filterIt(it.mods == mods and it.key notin seTaken)
      if ks.len == 0: continue
      let label =
        case act
        of kaRotateCw: "Rotate " & rot & " CW"
        of kaRotateCcw: "Rotate " & rot & " CCW"
        of kaCopyClipboard:
          if logSel and mods == {kmCtrl} and ks.anyIt(it.key == KeyC): "Copy Selected Text"
          else: Actions[act].hint
        of kaOpenClipboard:  # a picture becomes the quick cover
          if a.quickCoverAllowed: "Open / Paste Cover" else: Actions[act].hint
        else: Actions[act].hint
      hints.add (ks.mapIt(shortKeyName(it.key)).join("/"), label)
    if hints.len > 0: result.add hints
  if logSel and mods == {kmCtrl} and not result.anyIt(it.anyIt(it[1] == "Copy Selected Text")):
    result.add @[("C", "Copy Selected Text")]
  # The playlist's own keys while it has the focus (playlistKeys).
  if a.plFocused and a.cfg.showPlaylist and not a.playlistLocked:
    if mods == {kmCtrl}: result.add @[("A", "Select All Entries"), ("D", "Duplicate Entries")]
    elif mods == {kmCtrl, kmShift}:
      result.add @[("Up/Down", "Move Entries"), ("Home/End", "Move Entries To Top/Bottom")]
  # Shift+Enter on the playlist's arrows: the selection's Properties (playlistKeys).
  if a.plArrows and a.cfg.showPlaylist and a.playlist.len > 0 and mods == {kmShift} and
      a.ui.focusId != "pl-find":
    result.add @[("Enter", "Properties")]
  # The library's own keys while it has the focus (libraryKeys).
  if a.libFocused and a.cfg.showLibrary:
    if mods == {kmCtrl}: result.add @[("A", "Select All Files"), ("F", "Search Library")]
    elif mods == {kmShift} and a.libArrows:
      result.add @[("Up/Down", "Extend Library Selection"), ("Enter", "Play In New Player")]
  # The subtitle editor's own keys while it has them (subEditorKeys).
  if seKeys:
    if mods == {kmCtrl}:
      var h = @[("S", "Save Subtitles"), ("Z/Y", "Undo/Redo Subtitles"), ("F", "Find In Subtitles"),
                ("H", "Replace In Subtitles")]
      if not seTyping:
        h.add @[("D", "Duplicate Line"), ("K", "Split Line At Video Time"), ("J", "Join With Next Line")]
      result.add h
    elif mods == {kmCtrl, kmShift}: result.add @[("S", "Save Subtitles As"), ("Z", "Redo Subtitles")]
    elif mods == {kmShift} and not seTyping:
      result.add @[("Insert", "Insert Line After")]
      if a.seFind.len > 0: result.add @[("F3", "Previous Match")]
    elif mods == {kmShift} and a.ui.focusId == "se-find": result.add @[("Enter/F3", "Previous Match")]
    elif mods == {kmShift} and a.ui.focusId == "se-cell":
      result.add @[("Tab", "Previous Cell")]
      if a.seEditCol == "Text": result.add @[("Enter", "Line Break")]
  # Tab's way back through the panels' columns and lists (panelTab), unless a command has Shift+Tab.
  if mods == {kmShift} and a.panelStops.len > 0 and not KeyAction.toSeq.anyIt(
      a.cfg.combos(it).anyIt(it.key == KeyTab and it.mods == {kmShift})):
    result.add @[("Tab", "Previous Column Or List")]
  # Shift+Menu: the video's menu with the menu bar's menus (menuKey), while no list has the keys.
  if mods == {kmShift} and a.typingStop == psNone and not seKeys and not KeyAction.toSeq.anyIt(
      a.cfg.combos(it).anyIt(it.key == KeyMenu and it.mods == {kmShift})):
    result.add @[("Menu", "Menu Bar's Menus")]
  # The playlist search's way back (handleKeys); Enter only while typing in it.
  if a.plFindOpen and mods == {kmShift}:
    result.add @[((if a.ui.focusId == "pl-find": "Enter/F3" else: "F3"), "Previous Match")]
  let plShown = a.cfg.showPlaylist and not a.playlistLocked and a.playlist.len > 0
  var mouse: seq[KeyHint]
  if mods == {kmCtrl}:
    if a.player.isSpherical:
      # 360° view: the wheel changes the field of view; Ctrl swaps what a drag does.
      mouse = @[("Wheel", "Field Of View"),
        ("Drag", if a.cfg.sphereDragMovesWindow: "Look Around" else: "Move Window"),
        ("MMB", "Reset View")]
    elif a.chartShown:
      mouse = @[("Wheel", "Zoom Chart"), ("Drag", "Pan Chart"), ("MMB", "Fit Chart")]
    else:
      mouse = @[("Wheel", "Zoom At Cursor"), ("Drag", "Pan Zoomed Video"),
                ("MMB", "Restore Zoom")]
    if plShown:
      mouse.add @[("LMB", if a.plGroups.len > 0: "Toggle Playlist Entry Or Group" else: "Toggle Playlist Entry"),
                  ("Drag", "Copy Playlist Entries")]
    if a.cfg.showLibrary and a.libRows.len > 0: mouse.add ("LMB", "Toggle Library File")
  elif mods == {kmAlt}: mouse = @[("MDrag", "Rotate Frame"), ("MMB", "Reset Rotation")]
  elif mods == {kmAlt, kmShift}: mouse = @[("MDrag", "Rotate In " & rot & " Steps")]
  elif mods == {kmCtrl, kmAlt}: mouse = @[("MDrag", "Rotate Around Cursor")]
  elif mods == {kmCtrl, kmAlt, kmShift}:
    mouse = @[("MDrag", "Rotate Around Cursor In " & rot & " Steps")]
  elif mods == {kmShift}:
    mouse = @[("Drag", if a.cfg.snapWithShift: "Seek Snapping To Markers" else: "Seek Without Snapping"),
              ("RMB", "Menu Bar's Menus")]
    if a.cfg.showRunLog and a.runLog.len > 0: mouse.add ("LMB", "Extend Log Selection")
    if plShown: mouse.add ("LMB", "Select Playlist Range")
    if a.cfg.showLibrary and a.libRows.len > 0: mouse.add ("LMB", "Select Library Range")
    if a.cfg.showLibrary: mouse.add ("LMB", "Toggle Library Folder With Subfolders")
    if plShown and a.tabs.len > 1: mouse.add ("Drag", "Move Entries To A Tab")
    if a.sideShown: mouse.add ("Drag", "Window Edge: Swap Video / Playlist Sizing")
  # Mouse shortcuts lead the bar, before any key group.
  if mouse.len > 0: result.insert(mouse, 0)

proc keyHintBar(a: App, r: Rect, groups: seq[seq[KeyHint]]) =
  ## Blender-style row of [key] label pairs; groups split by a divider.
  ## Hints that don't fit scroll sideways with the mouse wheel, with an
  ## arrow at each end that has more hidden past it.
  let ui = a.ui
  let capH = r.h - 8
  proc mouseIcon(key: string): string =
    ## Mouse inputs (LMB, RMB, MMB, Wheel, Drag) draw as an icon, not a key cap.
    for (k, spec) in mouseIcons:
      if k == key: return spec[0]
  proc capW(key: string): float32 =
    let icon = mouseIcon(key)
    if icon.len > 0: ui.sk.getImageSize(icon).x
    else: max(capH, ui.textSize(key, FontSmall).x + 10)
  proc pairW(h: KeyHint): float32 = capW(h.key) + 5 + ui.textSize(h.label, FontSmall).x
  const PairGap = 14'f32
  const GroupGap = 25'f32
  const Pad = 10'f32
  const ArrowW = 18'f32
  const WheelStep = 60'f32
  # Lay out first: x per pair from the start of the row, plus the dividers.
  var pos: seq[seq[float32]]
  var dividers: seq[float32]
  var x = 0'f32
  for gi, g in groups:
    if gi > 0:
      dividers.add x + GroupGap / 2
      x += GroupGap
    pos.add @[]
    for i, h in g:
      if i > 0: x += PairGap
      pos[^1].add x
      x += pairW(h)
  let view = rect(r.x + Pad, r.y, r.w - 2 * Pad, r.h)
  # Scrolled to the end, the left arrow takes room from the hints.
  let maxScroll = if x > view.w: x - view.w + ArrowW else: 0'f32
  # Other modifiers show other hints, which start from the left again.
  let key = $groups
  if key != a.hintScrollKey:
    a.hintScrollKey = key
    a.hintScroll = 0
  if ui.hover(r) and ui.scroll() != 0:
    a.hintScroll += ui.wheelNotches * WheelStep
    ui.scrollConsumed = true
  a.hintScroll = clamp(a.hintScroll, 0, maxScroll)
  let (moreLeft, moreRight) = (a.hintScroll > 0, a.hintScroll < maxScroll)
  let left = view.x - a.hintScroll + (if moreLeft: ArrowW else: 0)
  ui.rect(r, colPanel)
  ui.rect(rect(r.x, r.y, r.w, 1), colBorder)
  var clip = view
  if moreLeft: clip.x += ArrowW; clip.w -= ArrowW
  if moreRight: clip.w -= ArrowW
  ui.sk.pushClipRect(clip)
  for dx in dividers:
    ui.rect(rect(left + dx, r.y + 6, 1, r.h - 12), colBorder)
  for gi, g in groups:
    for i, h in g:
      let cap = rect(left + pos[gi][i], r.y + (r.h - capH) / 2, capW(h.key), capH)
      if cap.x > clip.x + clip.w or cap.x + pairW(h) < clip.x: continue
      let icon = mouseIcon(h.key)
      if icon.len > 0:
        ui.icon(icon, cap.xy + cap.wh / 2, colText)
      else:
        ui.rect(cap, colPanelRaised)
        ui.border(cap, colBorder)
        ui.textIn(h.key, cap, colText, FontSmall, h = CenterAlign)
      let lw = ui.textSize(h.label, FontSmall).x
      ui.textIn(h.label, rect(cap.x + cap.w + 5, r.y, lw + 2, r.h), colTextDim, FontSmall)
  ui.sk.popClipRect()
  # More hints past an end: an arrow there pointing that way.
  if moreLeft:
    ui.rect(rect(clip.x - 1, r.y + 6, 1, r.h - 12), colBorder)
    ui.icon("arrowleft16", vec2(r.x + (Pad + ArrowW) / 2, r.y + r.h / 2), colAccent)
  if moreRight:
    ui.rect(rect(clip.x + clip.w, r.y + 6, 1, r.h - 12), colBorder)
    ui.icon("arrow16", vec2(r.x + r.w - (Pad + ArrowW) / 2, r.y + r.h / 2), colAccent)

proc busyStatus(a: App): string =
  ## Work the status bar says instead of the player's state: yt-dlp or
  ## MKVToolNix got, an update downloaded. Empty when there's none.
  if a.ytStatus.len > 0: a.ytStatus
  elif a.mkvStatus.len > 0: a.mkvStatus
  else: a.upStatus

proc playState(a: App): tuple[text: string, waiting: bool] =
  ## The player's state, as the status bar says it when nothing's busy
  ## (busyStatus): Playing, Paused, Stopped... waiting: the file isn't
  ## playing yet, still on its way (opening, buffering).
  let p = a.player
  if p.opening: ("Opening...", true)
  elif not p.loaded or p.stopped: ("Stopped", false)
  elif p.paused and not a.padRunning: ("Paused", false)
  elif p.buffering: ("Buffering", true)
  else: ("Playing", false)

proc stateOsd(a: App) =
  ## With the status bar out of sight (hidden, or full screen's bottom
  ## layout away), the OSD says its state as it changes: Playing, Paused...
  ## While the file is on its way (opening, buffering, yt-dlp or MKVToolNix
  ## got first), it stays up till it plays; then it goes as any message does.
  const Secs = 1.5
  let p = a.player
  let busy = a.busyStatus
  # Busy with something else during playback: the status bar's business.
  let (s, waiting) = if busy.len > 0 and (not p.loaded or p.stopped) and not p.opening: (busy & "...", true)
                     else: a.playState
  let prev = a.seenState
  a.seenState = s
  if not a.statusAway: return
  let t = now()
  if s != prev:
    if prev.len == 0 and not waiting: return  # just started, with nothing to open
    # A message shown with the change (Paused, Playing in reverse, Stopped
    # after current) or one outlasting this one (an error) says more.
    if t < a.osdEnds and a.osdLast != prev and (t - a.osdAt < 0.5 or a.osdEnds > t + Secs): return
    a.osd(s, Secs, redraw = not waiting)
  elif waiting and t >= a.osdEnds - (if a.osdLast == s: 0.5 else: 0):
    # Shown again before it goes, or once whatever replaced it has gone.
    a.osd(s, Secs, redraw = false)

proc status(a: App, r: Rect) =
  let ui = a.ui
  let p = a.player
  # A window too narrow for all the controls drops the key hints first.
  if (a.window.focused or a.fakeMods.len > 0) and a.overlay == ovNone and not a.menus.isOpen and
     a.controlsTier(r.w) == 0:
    let hints = a.modifierHints()
    if hints.len > 0:
      a.keyHintBar(r, hints)
      if ui.hover(r) and ui.released(MouseRight):
        a.ctxMenu = cmStatus
        a.menus.openContext(ui.mouse)
      return
  ui.rect(r, colPanel)
  ui.rect(rect(r.x, r.y, r.w, 1), colBorder)
  let fileIcon =
    if not p.loaded: "nofile16"
    elif p.hasRealVideo: "film16"
    else: "music16"
  ui.icon(fileIcon, vec2(r.x + 16, r.y + r.h / 2), if p.loaded: colAccent else: colTextDim)
  let yt = a.busyStatus
  let state = if yt.len > 0: yt & "..." else: a.playState.text
  var sw = ui.textSize(state, FontSmall).x
  ui.textIn(state, rect(r.x + 30, r.y, sw + 4, r.h), colText, FontSmall)
  if yt.len == 0 and not p.opening and p.loaded and not p.stopped and p.cacheAhead >= 0:
    # Seconds read ahead of the position, dim beside the state.
    let ahead = &"{p.cacheAhead:.1f}s"
    let ar = rect(r.x + 30 + sw + 8, r.y, ui.textSize(ahead, FontSmall).x + 4, r.h)
    ui.textIn(ahead, ar, colTextDim, FontSmall)
    ui.tip(ar, "Buffered ahead")
    sw += ar.w + 4
  if a.ytStyling.loading and a.ytStyling.link == p.path:
    let note = "Loading styled subtitles"
    let nr = rect(r.x + 30 + sw + 8, r.y, ui.textSize(note, FontSmall).x + 4, r.h)
    ui.textIn(note, nr, colTextDim, FontSmall)
    ui.tip(nr, "The plain subtitles are shown until they're in")
    sw += nr.w + 4
  if a.saveJob.running:
    let pc = a.saveJob.progress
    let (done, total) = a.saveJob.bytes
    let (unit, scale) = if total >= 1 shl 30: ("GB", float(1 shl 30)) else: ("MB", float(1 shl 20))
    let (step, steps) = a.saveJob.stage
    var saving = if steps > 0: &"Saving ({step}/{steps})" else: "Saving"
    saving.add(if pc >= 0: &" {pc:.2f}%" else: "...")
    if total > 0: saving.add &" ({done.float / scale:.1f} of {total.float / scale:.1f} {unit})"
    let sr = rect(r.x + 30 + sw + 8, r.y, ui.textSize(saving, FontSmall).x + 4, r.h)
    ui.textIn(saving, sr, colTextDim, FontSmall)
    ui.tip(sr, "Saving to " & a.saveJob.dest)
    sw += sr.w + 4
  if a.rgJob.running:
    let (i, _, _, _) = a.rgJob.progress
    let n = a.rgJob.paths.len
    let w = a.rgJob.writing
    let text = a.rgProgressText
    let gr = rect(r.x + 30 + sw + 8, r.y, ui.textSize(text, FontSmall).x + 4, r.h)
    ui.textIn(text, gr, colTextDim, FontSmall)
    ui.tip(gr, (if w: "Writing the tags of " else: "Analyzing ") & a.rgJob.paths[min(i, n - 1)].extractFilename)
    sw += gr.w + 4
  let err = if a.ytError.len > 0: a.ytError
            elif yt.len > 0 or a.overlay == ovYtdlp or p.opening: ""
            elif p.loadError.len > 0 and a.midiErrorFor == p.path and a.midiError.len > 0: a.midiError
            else: p.loadError
  if err.len > 0:
    ui.textIn("Error: " & err, rect(r.x + 30 + max(sw + 16, 70), r.y, r.w / 2, r.h),
      colMarker, FontSmall)

  # Right side: audio icon, time.
  let audioIcon =
    if not p.loaded or p.audioChannels == 0 or p.muted or p.selectedTrack("audio") == 0: "nosound16"
    elif p.audioChannels == 1: "mono16"
    else: "stereo16"
  let iw = ui.sk.getImageSize(audioIcon).x
  let ix = r.x + r.w - iw / 2 - 12
  ui.icon(audioIcon, vec2(ix, r.y + r.h / 2), colText)
  let audioTip =
    case audioIcon
    of "stereo16": &"{p.audioChannels} channels"
    of "mono16": "Mono"
    else: "No sound"
  ui.tip(rect(ix - iw / 2, r.y, iw, r.h), audioTip)
  let ms = a.cfg.showMillis
  let pos = if a.seekDragging: a.seekDragT else: p.shownPos
  let timeText = a.framePrefix(pos) &
    (if a.cfg.showRemaining: "-" & fmtTime(max(0.0, p.duration - pos), ms, p.clockDur)
     else: fmtTime(pos, ms, p.clockDur)) &
    " / " & fmtTime(p.duration, ms, p.clockDur)
  let tw = ui.textSize(timeText, FontSmall).x
  let timeRect = rect(ix - iw / 2 - tw - 14, r.y, tw + 4, r.h)
  ui.textIn(timeText, timeRect, colText, FontSmall)
  var besideX = timeRect.x
  proc besideTime(text: string, color: ColorRGBX, gap: float32): Rect =
    let w = ui.textSize(text, FontSmall).x
    besideX -= w + gap
    result = rect(besideX, r.y, w + 4, r.h)
    ui.textIn(text, result, color, FontSmall)
  let offset = a.offsetLabel
  if offset.len > 0:
    ui.tip(besideTime(offset, groupColor(a.syncMaster), 10), "Offset from the synchronized master")
  if p.loaded and abs(a.baseSpeed - 1) > 0.001: discard besideTime(&"{a.baseSpeed:g}x", colText, 14)
  if cpuWanted:
    # Rendering on the CPU (gpumem): said beside the time.
    let cw = ui.textSize("CPU", FontSmall).x
    let cr = rect(besideX - cw - 14, r.y, cw + 4, r.h)
    ui.textIn("CPU", cr, colTextDim, FontSmall)
    ui.tip(cr, if not softwareGl: "Decoding on the CPU (no software renderer installed)"
               elif a.rdForNow: "Rendering on the CPU until the GPU's memory frees up"
               else: "Rendering on the CPU (Options > System > Rendering)")
  if ui.hover(timeRect) and ui.released():
    a.cfg.showRemaining = not a.cfg.showRemaining
    a.cfg.save()
  if ui.hover(timeRect) and ui.released(MouseRight):
    a.ctxMenu = cmTime
    a.menus.openContext(ui.mouse)
  elif ui.hover(r) and ui.released(MouseRight):
    a.ctxMenu = cmStatus
    a.menus.openContext(ui.mouse)

proc fmtSize(bytes: int64): string =
  if bytes < 1000: return &"{bytes} B"
  var v = bytes.float / 1024
  var unit = 0
  while v >= 1000 and unit < 3:
    v /= 1024
    inc unit
  &"{v:.1f} " & ["KB", "MB", "GB", "TB"][unit]

proc columnTitle(field: PlaylistField): string =
  ## A column's header. Track and disc number's labels would be far wider than
  ## their values.
  case field
  of pfTrack: "#"
  of pfDisc: "Disc"
  else: PlaylistFields[field].label

proc elastic(field: PlaylistField): bool =
  ## A text column (Name, Filename, Artist, Album): it shares the width the
  ## number columns leave with the other text columns, by its weight. The
  ## number columns (Duration, Size, Track...) keep their widths, whatever the
  ## panel's width.
  PlaylistFields[field].sample.len == 0

proc columnWeight(sized: Table[string, float], field: PlaylistField): float32 =
  ## A text column's share of the width the number columns leave, against the
  ## others' (sized: the widths set by hand, a text column's as its weight).
  if $field in sized: max(1'f32, sized[$field].float32)
  elif field in {pfName, pfFilename}: 240
  else: 120

proc columnFloor(i: int): float32 =
  ## The narrowest column i gets in a panel too narrow for the columns.
  if i == 0: PlaylistIconW + PlaylistMinColW else: PlaylistMinColW

proc columnMin(field: PlaylistField, i: int): float32 =
  ## The narrowest a resize (a drag, a fit) makes column i.
  if field.elastic: max(PlaylistMinTextW, columnFloor(i)) else: columnFloor(i)

proc spreadWeights(weights, mins: seq[float32], room: float32): (seq[float32], float32) =
  ## Widths for columns of these weights sharing room: in proportion, none
  ## narrower than its min (those leave the rest to the others), and the width
  ## per unit of weight, 0 when room is less than the mins (then the mins).
  var widths = mins
  if weights.len == 0 or room <= mins.sum: return (widths, 0'f32)
  var atMin = newSeq[bool](weights.len)
  var scale = 0'f32
  while true:
    var (free, wsum) = (room, 0'f32)
    for j in 0 .. weights.high:
      if atMin[j]: free -= mins[j] else: wsum += weights[j]
    scale = free / wsum
    var more = false
    for j in 0 .. weights.high:
      if not atMin[j] and weights[j] * scale < mins[j]:
        atMin[j] = true
        more = true
    if not more: break
  for j in 0 .. weights.high:
    widths[j] = if atMin[j]: mins[j] else: weights[j] * scale
  (widths, scale)

proc columnWidths(cols: seq[PlaylistField], natural: seq[float32], sized: Table[string, float],
                  panelW: float32): (seq[float32], float32) =
  ## Columns cols' widths in a panel panelW wide, and the text columns' width
  ## per unit of weight (0: none shown, or squeezed to their narrowest). A
  ## number column is as wide as set by hand, else natural (its widest text);
  ## the text columns share what those leave by their weights (columnWeight),
  ## each at least PlaylistMinTextW. Without text columns, the room the number
  ## columns don't need stays empty. Only a panel too narrow for that narrows
  ## the text columns further, down to columnFloor, and only then the number
  ## columns, each giving the same share of what it has above it.
  var widths = newSeq[float32](cols.len)
  var ew, em: seq[float32]
  var fixedW = 0'f32
  for i, f in cols:
    if f.elastic:
      ew.add sized.columnWeight(f)
      em.add columnMin(f, i)
    else:
      widths[i] = if $f in sized: sized[$f].float32 else: natural[i]
      fixedW += widths[i]
  let (spread, scale) = spreadWeights(ew, em, panelW - fixedW)
  var k = 0
  for i, f in cols:
    if f.elastic:
      widths[i] = spread[k]
      inc k
  var excess = widths.sum - panelW
  if excess <= 0: return (widths, scale)
  var give = 0'f32
  for i, f in cols:
    if f.elastic: give += max(0'f32, widths[i] - columnFloor(i))
  if give > 0:
    let part = min(1'f32, excess / give)
    for i, f in cols:
      if f.elastic:
        let g = max(0'f32, widths[i] - columnFloor(i)) * part
        widths[i] -= g
        excess -= g
  if excess <= 0: return (widths, 0'f32)
  give = 0
  for i in 0 .. cols.high: give += max(0'f32, widths[i] - columnFloor(i))
  if give > 0:
    let part = min(1'f32, excess / give)
    for i in 0 .. cols.high: widths[i] -= max(0'f32, widths[i] - columnFloor(i)) * part
  (widths, 0'f32)

proc layoutCells(a: App, hdr: Rect, cols: seq[PlaylistField], sized: Table[string, float],
                 longDur: bool): seq[(Rect, PlaylistField)] =
  ## Columns cols left to right in hdr (the playlist's or the library's), as
  ## columnWidths has them, a number column's natural width fitting its
  ## widest text. longDur: Duration shows milliseconds.
  let ui = a.ui
  var natural = newSeq[float32](cols.len)
  for i, f in cols:
    if f.elastic: continue
    let sample = PlaylistFields[f].sample
    let text = if f == pfDuration and longDur: sample & ".000" else: sample
    natural[i] = max(ui.textSize(f.columnTitle, FontSmall).x, ui.textSize(text, FontSmall).x) + 18
    if i == 0: natural[i] += PlaylistIconW
  let (widths, _) = columnWidths(cols, natural, sized, hdr.w)
  var x = hdr.x
  for i, f in cols:
    result.add (rect(x, hdr.y, widths[i], hdr.h), f)
    x += widths[i]

proc textScale(sized: Table[string, float], cells: seq[(Rect, PlaylistField)]): float32 =
  ## The text columns' width per unit of weight as cells are drawn (see
  ## columnWidths), 0 when they're all at their narrowest (or none shown).
  for j, (cr, f) in cells:
    if f.elastic and cr.w > columnMin(f, j) + 0.01: return cr.w / sized.columnWeight(f)

proc setWidths(sized: var Table[string, float], cells: seq[(Rect, PlaylistField)],
               widths: seq[float32], changed: seq[bool], scale: float32) =
  ## Writes the columns changed as widths: a number column's as its width, a
  ## text column's as the weight that lays it out that wide (scale: the text
  ## columns' width per unit of weight as drawn). The others keep theirs, so
  ## laid out again in the same panel every column is as wide as widths says.
  ## Text columns all at their narrowest (scale 0) have every one written as
  ## its width.
  let all = scale <= 0 and toSeq(0 .. cells.high).anyIt(changed[it] and cells[it][1].elastic)
  for j, (_, f) in cells:
    if f.elastic:
      if all or changed[j]: sized[$f] = float(if scale > 0: widths[j] / scale else: widths[j])
    elif changed[j]: sized[$f] = widths[j].float

proc startColumnDrag(sized: Table[string, float], cells: seq[(Rect, PlaylistField)],
                     edge: int, x: float32, panelW: float32): ColumnDrag =
  ## A press on column edge's right edge.
  result = ColumnDrag(index: edge, x: x, panelW: panelW, sizedAt: sized,
    scale: sized.textScale(cells))
  for j, (cr, f) in cells:
    result.widths.add cr.w
    result.mins.add columnMin(f, j)

proc dragWidths(fields: seq[PlaylistField], d: ColumnDrag, dx: float32): seq[float32] =
  ## The widths for column d.index's right edge dragged by dx from the press:
  ## that column takes dx and the ones left of it keep their widths, so the
  ## edge follows the pointer. The text columns right of it give or take it,
  ## in proportion to their widths; without any, the room the columns leave
  ## empty does (with no text columns shown), then the number columns right of
  ## it, the next one first, each down to its narrowest, and narrowing, the
  ## next column takes the width it leaves.
  let (w, m, e) = (d.widths, d.mins, d.index)
  result = w
  if e notin 0 .. w.high: return
  let anyText = fields.anyIt(it.elastic)
  if e == w.high and anyText: return  # the panel's edge
  var right: seq[int]
  for j in e + 1 .. w.high:
    if fields[j].elastic: right.add j
  let least = min(0'f32, m[e] - w[e])
  if right.len > 0:
    var room = 0'f32
    for j in right: room += max(0'f32, w[j] - m[j])
    let dx = clamp(dx, least, room)
    result[e] = w[e] + dx
    var rw, rm: seq[float32]
    for j in right:
      rw.add w[j]
      rm.add m[j]
    let (spread, _) = spreadWeights(rw, rm, rw.sum - dx)
    for k, j in right: result[j] = spread[k]
    return
  let blank = if anyText: 0'f32 else: max(0'f32, d.panelW - w.sum)
  var room = blank
  for j in e + 1 .. w.high: room += max(0'f32, w[j] - m[j])
  let dx = clamp(dx, least, room)
  result[e] = w[e] + dx
  if dx > 0:
    var take = dx - blank
    var j = e + 1
    while take > 0 and j <= w.high:
      let t = min(take, max(0'f32, w[j] - m[j]))
      result[j] -= t
      take -= t
      inc j
  elif dx < 0 and anyText: result[e + 1] -= dx  # (e < w.high: see above)

proc dragColumn(sized: var Table[string, float], cells: seq[(Rect, PlaylistField)],
                d: var ColumnDrag, x: float32) =
  ## The widths for the pointer at x (dragWidths), from those at the press:
  ## only the columns it changes are written (setWidths), so a click alone
  ## changes nothing and no column keeps a width a panel too narrow cut.
  if d.widths.len != cells.len: return
  if not d.moved:
    if x == d.x: return
    d.moved = true
  let fields = cells.mapIt(it[1])
  let widths = dragWidths(fields, d, x - d.x)
  sized = d.sizedAt
  var changed = newSeq[bool](cells.len)
  for j in 0 .. cells.high: changed[j] = abs(widths[j] - d.widths[j]) > 0.01
  changed[d.index] = true
  sized.setWidths(cells, widths, changed, d.scale)

proc fitWidths(sized: var Table[string, float], cells: seq[(Rect, PlaylistField)], i: int,
               want: float32, panelW: float32) =
  ## Column i made want wide (a double-click on its edge), as far as the
  ## others let it. A number column takes the width from the text columns, or
  ## gives it to them, all of them in proportion (the other number columns
  ## keep their widths); with no text columns shown, from the room the columns
  ## leave empty. A text column takes it from the other text columns, or gives
  ## it to them; one alone is as wide as the number columns leave.
  if i notin 0 .. cells.high: return
  let f = cells[i][1]
  var w, m: seq[float32]
  for j, (cr, g) in cells:
    w.add cr.w
    m.add columnMin(g, j)
  var others: seq[int]  # the text columns other than i
  for j, (_, g) in cells:
    if j != i and g.elastic: others.add j
  var room = 0'f32  # what i can take
  if others.len > 0:
    for j in others: room += max(0'f32, w[j] - m[j])
  elif f.elastic: return
  else: room = max(0'f32, panelW - w.sum)
  let nw = clamp(want, min(m[i], w[i]), w[i] + room)
  if abs(nw - w[i]) < 0.01: return
  if not f.elastic:
    sized[$f] = nw.float  # the text columns share the rest by their weights
    return
  var ow, om: seq[float32]
  for j in others:
    ow.add w[j]
    om.add m[j]
  let (spread, _) = spreadWeights(ow, om, ow.sum - (nw - w[i]))
  var widths = w
  widths[i] = nw
  for k, j in others: widths[j] = spread[k]
  var changed = newSeq[bool](cells.len)
  changed[i] = true
  for j in others: changed[j] = true
  sized.setWidths(cells, widths, changed, sized.textScale(cells))

proc playlistCells(a: App, hdr: Rect): seq[(Rect, PlaylistField)] =
  ## The shown playlist's columns (see layoutCells).
  let cols = a.plColumns
  a.plDurSeconds = pfDuration in cols and
    not a.playlist.anyIt(it in a.mediaInfo and a.mediaInfo[it].duration > 60)
  a.layoutCells(hdr, cols, a.plColumnWidths, a.cfg.playlistShowMillis and not a.plDurSeconds)

proc cellText(a: App, path: string, field: PlaylistField): string =
  let m = a.mediaInfo.getOrDefault(path)
  case field
  of pfName: a.rowName(path)
  of pfFilename: path.extractFilename
  of pfDuration:
    let millis = a.cfg.playlistShowMillis
    if m.duration <= 0: ""
    elif a.plDurSeconds:
      let ms = int(m.duration * 1000)
      if millis: &"{ms div 1000}.{ms mod 1000:03}" else: $(ms div 1000)
    else: fmtTime(m.duration, millis, m.duration)
  of pfSize:
    let b = a.fileSize(path)
    if b >= 0: fmtSize(b) else: ""
  of pfDimensions:
    if m.width > 0: &"{m.width}×{m.height}" else: ""
  of pfAudioBitrate:
    if m.audioBitrate > 0: fmtBitrate(m.audioBitrate) else: ""
  of pfTrack:
    if m.track > 0: $m.track else: ""
  of pfDisc:
    if m.disc > 0: $m.disc else: ""
  of pfArtist: m.artist
  of pfYear:
    if m.year > 0: $m.year else: ""
  of pfAlbum: m.album

proc cellFont(field: PlaylistField): string =
  ## Name and Filename read like the row's title, the rest as its details.
  if field in {pfName, pfFilename}: FontMain else: FontSmall

proc fitColumn(a: App, cells: seq[(Rect, PlaylistField)], i: int, visible: Slice[int],
               panelW: float32) =
  ## Column i as wide as the values in the rows in view (its header's text when
  ## they have none), as far as the others let it (see fitWidths); panelW: the
  ## width the columns are laid out in.
  let ui = a.ui
  if cells.len == 0: return
  let field = cells[i][1]
  var want = 0'f32
  for k in visible:
    let text = a.cellText(a.playlist[k], field)
    if text.len > 0: want = max(want, ui.textSize(text, field.cellFont).x)
  if want == 0: want = ui.textSize(field.columnTitle, FontSmall).x
  want += 18
  if i == 0: want += PlaylistIconW
  a.plColumnWidths.fitWidths(cells, i, want, panelW)
  a.saveColumns()

proc playlistCell(a: App, s: string, cell: Rect, field: PlaylistField, first: bool,
                  color: ColorRGBX, font: string, shift = 0'f32) =
  ## A column's text, in the header or a row: text columns start at its left
  ## edge, past the playing icon in the first column; the others end at its right.
  ## shift moves a text column's start further right (past a long queue label).
  let ui = a.ui
  if PlaylistFields[field].sample.len == 0:
    let pad = (if first: PlaylistIconW else: 9'f32) + min(shift, max(0'f32, cell.w - 40))
    let w = cell.w - pad - 4
    ui.textIn(ui.ellipsize(s, w, font), rect(cell.x + pad, cell.y, w, cell.h), color, font)
  else:
    ui.textIn(ui.ellipsize(s, cell.w - 13, font), rect(cell.x, cell.y, cell.w - 9, cell.h),
      color, font, h = RightAlign)

# --- the playlist's groups -------------------------------------------------------
# With groups shown (the column header's menu), a header goes over each run of
# entries whose group pattern reads the same, foobar2000's way: the rows drawn
# are then plLines, the entries and those headers, rather than the entries.

proc plGroupLabel(a: App, path, pattern: string): tuple[label: string, known: bool] =
  ## The group text of path's entry; not known while its file is still to be
  ## probed for its tags.
  if path notin a.mediaInfo and not path.contains("://"): return ("", false)
  let m = a.mediaInfo.getOrDefault(path)
  let key = (m.artist, m.album, m.title, m.year, m.track, m.disc)
  a.plGroupLabels.withValue(path, c):
    if c.key == key: return (c.label, true)
  var tags = initTable[string, string]()
  if m.artist.len > 0: tags["artist"] = m.artist
  if m.album.len > 0: tags["album"] = m.album
  if m.title.len > 0: tags["title"] = m.title
  if m.year > 0: tags["date"] = $m.year
  if m.track > 0: tags["tracknumber"] = $m.track
  if m.disc > 0: tags["discnumber"] = $m.disc
  result = (formatTitle(pattern, fileFields(path, tags)).strip, true)
  a.plGroupLabels[path] = (key, result.label)

proc buildPlaylistView(a: App) =
  ## The rows to draw with groups shown: a header over each run of entries
  ## reading the same. An entry still being probed stays in the run above it
  ## (the first run takes the text of its first entry known).
  a.plLines.setLen 0
  a.plLineOf.setLen 0
  a.plGroups.setLen 0
  if not a.cfg.playlistGroups or a.playlist.len == 0: return
  let pattern = if a.cfg.playlistGroupPattern.strip.len > 0: a.cfg.playlistGroupPattern
                else: DefaultGroupPattern
  if pattern != a.plGroupPattern:
    a.plGroupLabels.clear()
    a.plGroupPattern = pattern
  a.plLineOf.setLen a.playlist.len
  var named = false  # the last group's text is an entry's
  for i, p in a.playlist:
    let (label, known) = a.plGroupLabel(p, pattern)
    if a.plGroups.len == 0 or (known and named and label != a.plGroups[^1].label):
      a.plGroups.add (label, i, 0)
      a.plLines.add int32(-a.plGroups.len)
      named = known
    elif known and not named:
      a.plGroups[^1].label = label
      named = true
    inc a.plGroups[^1].count
    a.plLineOf[i] = int32(a.plLines.len)
    a.plLines.add int32(i)

proc plGrouped(a: App): bool =
  ## Groups are shown, as built for the playlist as it is.
  a.plGroups.len > 0 and a.plLineOf.len == a.playlist.len

proc plLineCount(a: App): int =
  ## The rows the list is tall.
  if a.plGrouped: a.plLines.len else: a.playlist.len

proc plEntryLine(a: App, i: int): int =
  ## The row entry i is drawn on.
  if a.plGrouped and i in 0 ..< a.plLineOf.len: a.plLineOf[i].int else: i

proc plLineEntry(a: App, line: int): int =
  ## The entry drawn on row line; -(g + 1) for group g's header.
  if a.plGrouped and line in 0 ..< a.plLines.len: a.plLines[line].int else: line

proc plGapLine(a: App, gap: int): int =
  ## The boundary between rows where entries dropped before entry gap go: a
  ## group's first entry, above its header.
  if not a.plGrouped: return gap
  if gap >= a.playlist.len: return a.plLines.len
  result = a.plLineOf[max(0, gap)]
  if result > 0 and a.plLines[result - 1] < 0: dec result

proc plGapAt(a: App, y: float32): int =
  ## The entry that rows dropped y pixels down the list (scrolled) go before;
  ## the playlist's length for its end.
  let k = clamp(int(y / PlaylistRowH + 0.5), 0, a.plLineCount)
  if not a.plGrouped: return k
  for line in k ..< a.plLines.len:
    if a.plLines[line] >= 0: return a.plLines[line].int
  a.playlist.len

proc plVisible(a: App, first, last: int): Slice[int] =
  ## The entries on rows first to last (headers aside).
  let last = min(last, a.plLineCount - 1)
  if not a.plGrouped: return max(0, first) .. last
  result = 0 .. -1
  for line in max(0, first) .. last:
    let i = a.plLines[line]
    if i < 0: continue
    if result.b < result.a: result = i.int .. i.int
    else: result.b = i

proc selectEntries(a: App, first, last: int) =
  ## Entries first to last, the selection moving from first.
  a.plSelected = first
  a.plMarks = if last > first: toSeq(first .. last) else: @[]

proc plGroupSelected(a: App, g: int): bool =
  let grp = a.plGroups[g]
  (grp.first ..< grp.first + grp.count).toSeq.allIt(a.plIsSelected(it))

proc playlistGroupRow(a: App, row: Rect, g: int, hov: bool) =
  ## Group g's header: its text, a line on to its entries' count. A click
  ## selects its entries (Ctrl+click adds or drops them, Shift+click selects
  ## up to them), a drag moves them, a double-click plays the first.
  let ui = a.ui
  let grp = a.plGroups[g]
  let last = grp.first + grp.count - 1
  let selected = a.plGroupSelected(g)
  ui.rect(row, if selected: colPressed elif hov: colHover else: colPanel)  # a shade over the rows
  let playing = a.plIndex in grp.first .. last
  let count = $grp.count
  let right = row.x + row.w - 9
  let cw = ui.textSize(count, FontSmall).x
  ui.textIn(count, rect(right - cw, row.y, cw, row.h), colTextDisabled, FontSmall, h = RightAlign)
  let x = row.x + 9
  let label = ui.ellipsize(grp.label, max(0'f32, right - cw - 12 - x))
  let lw = ui.textSize(label).x
  ui.textIn(label, rect(x, row.y, lw + 1, row.h), if playing: colAccent else: colText)
  let lx = x + lw + (if lw > 0: 8 else: 0)
  if right - cw - 8 > lx: ui.rect(rect(lx, floor(row.y + row.h / 2), right - cw - 8 - lx, 1), colBorder)
  if not hov: return
  if ui.pressed():
    let w = a.window
    let anchor = a.plSelected
    if w.ctrl:
      var sel = a.plSelection
      if selected: sel = sel.filterIt(it notin grp.first .. last)
      else: sel = (sel & toSeq(grp.first .. last)).deduplicate.sorted
      a.plSelected = if sel.len > 0: (if selected: sel[0] else: grp.first) else: -1
      a.plMarks = if sel.len > 1: sel else: @[]
    elif w.shiftDown and anchor in 0 ..< a.playlist.len:
      a.plMarks = toSeq(min(anchor, grp.first) .. max(anchor, last))
    elif not selected: a.selectEntries(grp.first, last)
    ui.consumeClick()
    # Dragging moves the selection, as from a row.
    if a.plGroupSelected(g):
      ui.activeId = "plrow"
      a.plRowFrom = (grp.first, ui.mouse.y, false, false, now())
      a.rowDragTab = a.shownId
      a.rowDragPaths = a.plSelection.mapIt(a.playlist[it])
      a.rowDragOver = (0, 0.0)
  if a.window.buttonPressed[DoubleClick]:
    a.playIndex(grp.first)

proc plainBar(a: App, id: string, gutter: Rect, maxScroll: float32,
    scroll: var float32, grab: var (float32, float32), blocked = false) =
  ## ui.scrollBar in the main window.
  a.ui.scrollBar(id, gutter, maxScroll, scroll, grab, blocked)

proc playlistBar(a: App, gutter: Rect): float32 =
  ## Scroll bar beside the rows: drag the thumb, or click the track to jump
  ## there. It widens and lights up under the pointer. The track marks the
  ## selected rows and the playing one, inside the thumb while they're in view.
  ## Returns the thumb's middle.
  let ui = a.ui
  let track = rect(gutter.x, gutter.y + 3, gutter.w, max(0'f32, gutter.h - 6))
  let lines = a.plLineCount.float32
  let content = lines * PlaylistRowH
  let maxScroll = max(1'f32, content - gutter.h)
  let thumbH = max(28'f32, track.h * gutter.h / content).min(track.h)
  let span = track.h - thumbH
  proc thumbY(scroll: float32): float32 = track.y + span * scroll / maxScroll
  if ui.hover(gutter) and ui.pressed():
    ui.consumeClick()
    if span > 0 and not ui.hover(rect(track.x, thumbY(a.plScroll), track.w, thumbH)):
      # Center the thumb on the pointer, then keep dragging from there.
      a.plScroll = clamp((ui.mouse.y - track.y - thumbH / 2) / span * maxScroll, 0, maxScroll)
    ui.activeId = "plscroll"
    a.plThumbFrom = (ui.mouse.y, a.plScroll)
  let dragging = ui.activeId == "plscroll"
  if dragging and span > 0:
    let (y0, s0) = a.plThumbFrom
    a.plScroll = clamp(s0 + (ui.mouse.y - y0) / span * maxScroll, 0, maxScroll)

  # The easing runs on the redraws that the pointer's movement already schedules.
  let t = now()
  let lift = if dragging or ui.hover(gutter): 1'f32
             elif ui.hover(a.plListRect): 0.35'f32 else: 0'f32
  a.plBarLift += (lift - a.plBarLift) * float32(1 - exp(-(t - a.plBarAt) * 16))
  a.plBarAt = t
  let w = PlaylistBarThin + (PlaylistBarWide - PlaylistBarThin) * a.plBarLift
  let x = gutter.x + (gutter.w - w) / 2
  proc rowY(i: int): float32 =
    floor(track.y + track.h * (a.plEntryLine(i).float32 + 0.5) / lines)

  let groove = blend(colPanelRaised, colTrack, a.plBarLift)
  ui.pill(rect(x, track.y, w, track.h), groove, groove)
  var above = float32.low  # rows sharing a pixel row need just one mark
  for i in a.plSelection:
    let y = rowY(i)
    if y != above: ui.rect(rect(x, y - 1, w, 2), colTextDim)
    above = y
  let thumb = rect(x, thumbY(a.plScroll), w, thumbH)
  if dragging:
    ui.pill(rect(x - 3, thumb.y - 3, w + 6, thumbH + 6), colAccentDim, colAccentDim, feather = 5)
  ui.pill(thumb, blend(colTextDisabled, colAccentHover, a.plBarLift),
    blend(colTextDisabled, colAccent, a.plBarLift))
  if a.plIndex in 0 ..< a.playlist.len:
    ui.rect(rect(x - 1, rowY(a.plIndex) - 1, w + 2, 2), blend(colAccent, colWhite, a.plBarLift))
  thumb.y + thumbH / 2

proc tabSummary(a: App, i: int): string =
  ## A tab's tooltip: its name, entries and how long they last (those known).
  let entries = a.tabEntries(i)
  var total = 0.0
  var unknown = false
  for e in entries:
    let d = a.mediaInfo.getOrDefault(e).duration
    if d > 0: total += d else: unknown = true
  result = a.tabs[i].name & ": " & countLabel(entries.len)
  if total > 0: result.add ", " & fmtTime(total, dur = total) & (if unknown: "+" else: "")
  if i == a.tabPlaying: result.add ", playing"
  result.add ". Double-click to rename, middle-click to close, drag to move"

proc dropRows(a: App, at: int) =
  ## Rows dragged from another playlist dropped on the shown one, before
  ## entry `at`: copies, or with Shift held moved out of theirs.
  let src = a.tabAt(a.rowDragTab)
  let paths = a.rowDragPaths
  if paths.len == 0 or a.editLocked: return
  let move = a.window.shiftDown and src >= 0
  let first = a.insertEntries(paths, at, if move: "Move" else: "Add")
  a.plSelected = first
  a.plMarks = if paths.len > 1: toSeq(first ..< first + paths.len) else: @[]
  if move:
    a.inTab(src): a.removeEntries(a.plSelection, "Move")
  a.osd((if move: "Moved " else: "Copied ") & countLabel(paths.len) & " to " & a.tabs[a.tabView].name)

proc playlistTabs(a: App, x, y, w: float32): float32 =
  ## The playlists' tabs, wrapping onto more rows as they need; returns
  ## their height. A click shows one, a drag moves it, a double-click
  ## renames it, a middle-click closes it; the wheel steps through them, a
  ## double-click beside them or + makes a new one. Rows dragged onto a tab
  ## go there (copied; moved with Shift), and show it when held there.
  let ui = a.ui
  let pad = 4'f32
  let th = PlaylistTabH - 3
  var rects: seq[Rect]
  var cx = x + pad
  var cy = y + 3
  for i, t in a.tabs:
    var tw = ui.textSize(t.name, FontSmall).x + 20
    if i == a.tabPlaying: tw += 14
    tw = clamp(tw, PlaylistTabMinW, PlaylistTabMaxW)
    if t.id == a.tabRename: tw = max(tw, PlaylistTabRenameW)
    tw = min(tw, w - pad * 2)
    if cx + tw > x + w - pad and cx > x + pad:
      cx = x + pad
      cy += PlaylistTabH
    rects.add rect(cx, cy, tw, th)
    cx += tw + 2
  if cx + 24 > x + w - pad and cx > x + pad:
    cx = x + pad
    cy += PlaylistTabH
  let plus = rect(cx, cy, 24, th)
  result = cy + PlaylistTabH - y
  let strip = rect(x, y, w, result)
  (a.tabRects, a.tabPlus, a.tabNew, a.tabStrip) = (rects, plus, plus, strip)
  ui.rect(strip, colPanelRaised)
  ui.rect(rect(x, y + result - 1, w, 1), colBorder)

  let rowDrag = ui.activeId == "plrow" and a.plRowFrom.moved or a.libDragging  # rowDragTab 0 for the library's
  let tabDrag = ui.activeId == "pltab" and a.tabFrom.moved
  var over = -1
  for i, tr in rects:
    if ui.hover(tr): over = i
  for i, tr in rects:
    let t = addr a.tabs[i]
    let shown = i == a.tabView
    if t.id == a.tabRename:
      let ev = ui.textField("pl-tabname", tr, a.tabRenameText)
      if eeCommitted in ev:
        a.renameTab(i, a.tabRenameText)
        a.tabRename = 0
      continue
    let target = rowDrag and over == i and t.id != a.rowDragTab
    if shown or target: ui.rect(tr, colPanel)
    elif over == i and not tabDrag: ui.rect(tr, colHover)
    if target: ui.border(tr, colAccent)
    elif shown: ui.rect(rect(tr.x, tr.y, tr.w, 2), colAccent)
    var tx = tr.x + 10
    if i == a.tabPlaying:
      ui.icon("play16", vec2(tr.x + 13, tr.y + tr.h / 2), colAccent)
      tx += 12
    let tw = tr.x + tr.w - 8 - tx
    ui.textIn(ui.ellipsize(t.name, tw, FontSmall), rect(tx, tr.y, tw, tr.h),
      if shown: colText else: colTextDim, FontSmall)
  if a.tabRename != 0 and a.tabAt(a.tabRename) < 0: a.tabRename = 0
  if not rowDrag and not tabDrag and over >= 0: ui.tip(rects[over], a.tabSummary(over))
  let newKey = a.cfg.keyText(kaNewPlaylist)
  if not a.playlistLocked and ui.iconButton("pl-tabnew", plus, "plus16",
      "New playlist" & (if newKey.len > 0: " (" & newKey & ")" else: "")):
    discard a.newPlaylist()
  let w0 = a.window
  let renaming = over >= 0 and a.tabs[over].id == a.tabRename
  if over >= 0 and not renaming:
    if w0.buttonPressed[DoubleClick]:  # on the press or, on X11, its release
      ui.consumeClick()
      a.startRename(over)
    elif ui.pressed():
      ui.consumeClick()
      a.showTab(over)
      ui.activeId = "pltab"
      a.tabFrom = (over, ui.mouse.x, false)
    elif ui.released(MouseMiddle): a.closeTab(over)
  elif over < 0 and ui.hover(strip) and not ui.hover(plus):
    if w0.buttonPressed[DoubleClick]:
      ui.consumeClick()
      if not a.editLocked: discard a.newPlaylist()
    elif ui.pressed(): ui.consumeClick()
  if ui.hover(strip) and ui.released(MouseRight):
    if over >= 0: a.showTab(over)
    a.ctxTab = over
    a.ctxMenu = cmPlaylistTab
    a.menus.openContext(ui.mouse)
  if ui.hover(strip) and ui.scroll() != 0 and not rowDrag:
    a.stepTab(if ui.wheelNotches > 0: 1 else: -1)
    ui.scrollConsumed = true

  # Dragging a tab: the gap it drops into, before the tab under the pointer
  # or after it, past its middle.
  if ui.activeId == "pltab":
    if abs(ui.mouse.x - a.tabFrom.x) >= PlaylistTabDrag: a.tabFrom.moved = true
    var gap = -1
    var gx, gy: float32
    if a.tabFrom.moved:
      for i, tr in rects:
        if ui.mouse.y >= tr.y and ui.mouse.y < tr.y + PlaylistTabH:
          if ui.mouse.x < tr.x + tr.w / 2:
            if gap < 0: (gap, gx, gy) = (i, tr.x - 1, tr.y)
          else: (gap, gx, gy) = (i + 1, tr.x + tr.w + 1, tr.y)
      if gap < 0 and ui.mouse.y >= y + result and rects.len > 0:
        (gap, gx, gy) = (rects.len, rects[^1].x + rects[^1].w + 1, rects[^1].y)
      if gap >= 0: ui.rect(rect(gx - 1, gy, 2, th), colAccent)
    if ui.released() and gap >= 0: a.moveTab(a.tabFrom.index, gap)

  # Rows dragged here: held over a tab, it's shown; let go on one, they go
  # to its end.
  if rowDrag:
    let id = if over >= 0: a.tabs[over].id else: 0
    if id == 0 or id == a.shownId: a.rowDragOver = (0, 0.0)
    elif a.rowDragOver.tab != id: a.rowDragOver = (id, now())
    elif now() - a.rowDragOver.since >= PlaylistTabHover:
      a.showTab(over)
      a.rowDragOver = (0, 0.0)
    if id != 0: a.dirtyUntil = max(a.dirtyUntil, now() + 0.1)
    if ui.released() and ui.hover(strip):
      if over >= 0 and id != a.rowDragTab:
        if over != a.tabView:
          a.inTab(over): a.dropRows(-1)
        else: a.dropRows(-1)
      elif over < 0 and ui.hover(plus) and not a.editLocked:
        let ti = a.newPlaylist(show = false)
        a.inTab(ti): a.dropRows(-1)
      ui.activeId = ""  # not dropped on the rows too

proc playlistSide(a: App, x, y, w, h: float32, blocked: bool) =
  ## The playlists as a column left of the shown one's entries (Playlists in
  ## a Side Column), top to bottom with + after the last: a click shows one,
  ## a drag moves it, a double-click renames it, a middle-click closes it, a
  ## double-click below them makes a new one. Rows dragged onto one go there
  ## (copied; moved with Shift), and show it when held there. The wheel
  ## scrolls the column when it overflows, else steps through the playlists.
  ## blocked: the pointer is on an edge that resizes, not on a playlist.
  let ui = a.ui
  let rowH = PlaylistTabH
  let n = a.tabs.len
  let strip = rect(x, y, w, h)
  let top = y + 2
  # A gap between the playlists and + after them, a line across its middle.
  let gapH = if n > 0: PlaylistPlusGap else: 0'f32
  let maxScroll = max(0'f32, (n + 1).float32 * rowH + gapH + 4 - h)
  let rowDrag = ui.activeId == "plrow" and a.plRowFrom.moved or a.libDragging  # rowDragTab 0 for the library's
  let tabDrag = ui.activeId == "pltab" and a.tabFrom.moved
  if a.tabSeen != a.tabView:  # shown some other way (Ctrl+Tab, Show Playing): into view
    a.tabSeen = a.tabView
    let ty = 2 + a.tabView.float32 * rowH
    a.tabScroll = clamp(a.tabScroll, ty + rowH + 2 - h, ty - 2)
  if ui.hover(strip) and ui.scroll() != 0:
    if maxScroll > 0: a.tabScroll += ui.wheelNotches * rowH * PlaylistWheelRows
    elif not rowDrag: a.stepTab(if ui.wheelNotches > 0: 1 else: -1)
    ui.scrollConsumed = true
  a.tabScroll = clamp(a.tabScroll, 0, maxScroll)
  ui.rect(strip, colPanel)  # body-dark, under the lighter header
  # Its scroll bar, when the playlists overflow it, at its right.
  let barW = if maxScroll > 0: LibraryBarW else: 0'f32
  let bar = rect(x + w - barW, y, barW, h)
  let onBar = barW > 0 and ui.hover(bar)
  a.plainBar("tabscroll", bar, maxScroll, a.tabScroll, a.tabThumbFrom, blocked)
  var rects: seq[Rect]
  for i in 0 ..< n: rects.add rect(x, top + i.float32 * rowH - a.tabScroll, w - barW, rowH)
  let plus = rect(x, top + n.float32 * rowH + gapH - a.tabScroll, w - barW, rowH)
  # Rows or files dropped anywhere below the separator make a new playlist.
  let newTop = max(y, floor(plus.y - gapH / 2))
  let newZone = rect(x, newTop, w - barW, max(0'f32, y + h - newTop))
  (a.tabRects, a.tabPlus, a.tabNew, a.tabStrip) = (rects, plus, newZone, strip)

  var over = -1
  if ui.hover(strip) and not blocked:
    for i, tr in rects:
      if ui.hover(tr): over = i
  ui.sk.pushClipRect(strip)
  for i, tr in rects:
    if tr.y + tr.h < y or tr.y > y + h: continue
    let t = addr a.tabs[i]
    let shown = i == a.tabView
    if t.id == a.tabRename:
      let ev = ui.textField("pl-tabname", rect(tr.x + 3, tr.y + 1, tr.w - 6, tr.h - 2), a.tabRenameText)
      if eeCommitted in ev:
        a.renameTab(i, a.tabRenameText)
        a.tabRename = 0
      continue
    let target = rowDrag and over == i and t.id != a.rowDragTab
    if shown or target: ui.rect(tr, colPanelRaised)
    elif over == i and not tabDrag: ui.rect(tr, colHover)
    if target: ui.border(tr, colAccent)
    elif shown: ui.rect(rect(tr.x, tr.y, 2, tr.h), colAccent)
    var tx = tr.x + 10
    if i == a.tabPlaying:
      ui.icon("play16", vec2(tr.x + 15, tr.y + tr.h / 2), colAccent)
      tx += 14
    # The entry count at the right, when there's room left for the name.
    let count = $a.tabLen(i)
    let cw = ui.textSize(count, FontSmall).x
    let room = tr.x + tr.w - 8 - tx
    let showCount = room - cw - 8 >= 40
    let nw = if showCount: room - cw - 8 else: room
    ui.textIn(ui.ellipsize(t.name, nw, FontSmall), rect(tx, tr.y, nw, tr.h),
      if shown: colText else: colTextDim, FontSmall)
    if showCount:
      ui.textIn(count, rect(tr.x + tr.w - 8 - cw, tr.y, cw, tr.h), colTextDisabled, FontSmall)
  # +: a new playlist, and where rows or files dropped make one.
  if not a.playlistLocked:
    let newKey = a.cfg.keyText(kaNewPlaylist)
    let onPlus = ui.hover(strip) and ui.hover(plus) and not blocked
    let plusTarget = rowDrag and ui.hover(strip) and ui.hover(newZone) and not blocked
    if onPlus and not plusTarget and not tabDrag: ui.rect(plus, colHover)
    if n > 0:  # the separator, in the gap above it
      ui.rect(rect(plus.x + 8, floor(plus.y - gapH / 2), max(0'f32, plus.w - 16), 1), colBorder)
    if plusTarget: ui.border(newZone, colAccent)  # after the separator, not under it
    ui.icon("plus16", vec2(plus.x + 15, plus.y + plus.h / 2), if onPlus: colText else: colTextDim)
    ui.textIn(ui.ellipsize("New playlist", plus.w - 34, FontSmall),
      rect(plus.x + 26, plus.y, max(0'f32, plus.w - 34), plus.h),
      if onPlus: colText else: colTextDim, FontSmall)
    if onPlus and not rowDrag and not tabDrag:
      ui.tip(plus, "New playlist" & (if newKey.len > 0: " (" & newKey & ")" else: ""))
      if ui.pressed():
        ui.consumeClick()
        discard a.newPlaylist()
  if a.tabRename != 0 and a.tabAt(a.tabRename) < 0: a.tabRename = 0
  if not rowDrag and not tabDrag and over >= 0: ui.tip(rects[over], a.tabSummary(over))
  let w0 = a.window
  let renaming = over >= 0 and a.tabs[over].id == a.tabRename
  if over >= 0 and not renaming:
    if w0.buttonPressed[DoubleClick]:  # on the press or, on X11, its release
      ui.consumeClick()
      a.startRename(over)
    elif ui.pressed():
      ui.consumeClick()
      a.showTab(over)
      ui.activeId = "pltab"
      a.tabFrom = (over, ui.mouse.y, false)
    elif ui.released(MouseMiddle): a.closeTab(over)
  elif over < 0 and not blocked and ui.hover(strip) and not ui.hover(plus) and not onBar:
    if w0.buttonPressed[DoubleClick]:
      ui.consumeClick()
      if not a.editLocked: discard a.newPlaylist()
    elif ui.pressed(): ui.consumeClick()
  if ui.hover(strip) and not onBar and ui.released(MouseRight):
    if over >= 0: a.showTab(over)
    a.ctxTab = over
    a.ctxMenu = cmPlaylistTab
    a.menus.openContext(ui.mouse)

  # Dragging a playlist: the gap it drops into, nearest the pointer.
  if ui.activeId == "pltab":
    if abs(ui.mouse.y - a.tabFrom.x) >= PlaylistTabDrag: a.tabFrom.moved = true
    if a.tabFrom.moved and n > 0:
      let gap = clamp(int((ui.mouse.y - top + a.tabScroll) / rowH + 0.5), 0, n)
      let gy = clamp(top + gap.float32 * rowH - a.tabScroll - 1, y, y + h - 2)
      ui.rect(rect(x + 2, gy, w - 4, 2), colAccent)
      if ui.released(): a.moveTab(a.tabFrom.index, gap)
  ui.sk.popClipRect()

  # Rows dragged here: held over a playlist, it's shown; let go on one, they
  # go to its end.
  if rowDrag:
    let id = if over >= 0: a.tabs[over].id else: 0
    if id == 0 or id == a.shownId: a.rowDragOver = (0, 0.0)
    elif a.rowDragOver.tab != id: a.rowDragOver = (id, now())
    elif now() - a.rowDragOver.since >= PlaylistTabHover:
      a.showTab(over)
      a.tabSeen = a.tabView  # stays where it is under the pointer
      a.rowDragOver = (0, 0.0)
    if id != 0: a.dirtyUntil = max(a.dirtyUntil, now() + 0.1)
    if ui.released() and ui.hover(strip):
      if over >= 0 and id != a.rowDragTab:
        if over != a.tabView:
          a.inTab(over): a.dropRows(-1)
        else: a.dropRows(-1)
      elif over < 0 and ui.hover(newZone) and not a.editLocked:
        let ti = a.newPlaylist(show = false)
        a.inTab(ti): a.dropRows(-1)
      ui.activeId = ""  # not dropped on the rows too

proc restoreArrow(a: App) =
  ## The arrow on the playlist panel's left edge while the Playlist Manager
  ## is collapsed, over the rows: a click restores it. playlistPanel takes
  ## its press before the rows can.
  let ui = a.ui
  let r = a.plRestoreRect
  if r.w <= 0: return
  let hov = ui.hover(r) and a.overlay == ovNone and not a.menus.isOpen
  ui.rect(r, if hov and ui.pressId == "pl-restore" and ui.down(): colPressed
             elif hov: colHover else: colPanelRaised)
  ui.rect(rect(r.x + r.w - 1, r.y, 1, r.h), colBorder)
  ui.rect(rect(r.x, r.y, r.w, 1), colBorder)
  ui.rect(rect(r.x, r.y + r.h - 1, r.w, 1), colBorder)
  ui.icon("arrow16", vec2(r.x + r.w / 2, r.y + r.h / 2), if hov: colWhite else: colTextDim)
  if hov:
    ui.tip(r, "Restore the Playlist Manager")
    if ui.window.buttonReleased[MouseLeft] and ui.pressId == "pl-restore": a.setSideCollapsed(false)

proc selectionLine(n: int, total: float, unknown: bool, what: string): string =
  ## A panel's bottom line about its selection: how many, and how long they
  ## last together, with a + while some of their lengths aren't known yet.
  if n == 0: return "Nothing selected"
  result = countLabel(n, what) & " selected"
  if total > 0: result.add ", " & fmtTime(total, dur = total) & (if unknown: "+" else: "")

proc plSelectionLine(a: App): string =
  ## The playlist's bottom line: its selected entries, each copy of a file
  ## counted, their lengths as the Duration column shows them.
  var (n, total, unknown) = (0, 0.0, false)
  for i in a.plSelection:
    inc n
    a.mediaInfo.withValue(a.playlist[i], m):
      total += max(0.0, m.duration)
    do: unknown = true  # not probed yet
  selectionLine(n, total, unknown, "item")

proc playlistPanel(a: App, r: Rect) =
  let ui = a.ui
  a.plOverEdge = false
  a.plSelRect = Rect()  # set by the rows drawn below
  # The Playlist Manager (the playlists' side column) collapsed: a border
  # thicker by a pixel, lit while hovered, with an arrow in its middle that
  # restores it. A double-click on the edge or the header collapses or
  # restores it.
  let collapsed = a.sideCollapsed and not a.playlistLocked
  let foldable = a.cfg.playlistTabsSide and not a.playlistLocked
  let border = if collapsed: 2'f32 else: 1'f32
  let grip = rect(r.x, r.y, PlaylistGripW, r.h)
  a.plRestoreRect = if collapsed: rect(r.x + border, round(r.y + r.h / 2 - 18), 12, 36) else: Rect()
  let onRestore = collapsed and ui.hover(a.plRestoreRect)
  ui.rect(r, colPanel)
  ui.rect(rect(r.x, r.y, r.w, 30), colPanelRaised)  # the header: lighter than the body
  ui.rect(rect(r.x, r.y, border, r.h), if collapsed and (ui.hover(grip) or onRestore) and
    ui.activeId != "plresize": colBorderHover else: colBorder)
  # A double-click's second press, just after the column came back, isn't
  # one on the playlist that's now under the pointer.
  let restoreDouble = a.window.buttonPressed[DoubleClick] and now() - a.sideRestoredAt < 0.8
  if onRestore and ui.pressed():  # the arrow, drawn over the rows by restoreArrow
    ui.pressId = "pl-restore"
    ui.consumeClick()
  if foldable and ui.hover(grip) and not onRestore and a.window.buttonPressed[DoubleClick]:
    ui.consumeClick()  # on the press or, on X11, its release
    a.setSideCollapsed(not collapsed)
  # Dragging the left edge resizes the panel; the video frame takes the rest.
  if ui.hover(grip) and not onRestore and ui.pressed():
    ui.activeId = "plresize"
    a.plResizeFrom = (ui.mouse.x, r.w)
    ui.consumeClick()
  if ui.activeId == "plresize":
    let (x0, w0) = a.plResizeFrom
    a.setPanelWidth(clamp(w0 + x0 - ui.mouse.x, PlaylistMinWidth,
      max(PlaylistMinWidth, ui.size.x - MinWindow.x.float32 / 2)))
  let header = rect(r.x, r.y, r.w, 30)
  ui.icon("playlist16", vec2(r.x + 18, header.y + 15), colAccent)
  # Autosave: on, every change goes to the playlist's file. A new playlist
  # asks for one first; one still the site's (YouTube) or in a read-only
  # file can't be autosaved until saved to a file of its own.
  let asW = 24 + ui.textSize("Autosave").x
  let asPos = vec2(r.x + r.w - 32 - asW, header.y + 4)
  let online = a.plFile.len == 0 and a.plOnline
  let asEnabled = not a.playlistLocked and not online and
    (a.plFile.len == 0 or a.plFileWritable)
  var asOn = a.playlistAutosaves
  if ui.checkbox("pl-autosave", asPos, "Autosave", asOn, asEnabled):
    a.setPlaylistAutosave(asOn)
  let name = a.plFile.extractFilename
  ui.tip(rect(asPos.x, asPos.y, asW, 22),
    if a.playlistLocked: "Locked while synchronized"
    elif online: "An online playlist: save it to a file to autosave it"
    elif a.plFile.len == 0: "Save the playlist to a file, then save every change to it"
    elif not a.plFileWritable: name & " is read-only"
    else: "Save every change to " & name)
  let titleW = asPos.x - 4 - (r.x + 32)
  var title = &"Playlist ({a.playlist.len})"
  if ui.textSize(title).x > titleW: title = &"({a.playlist.len})"  # narrow: the count alone
  ui.textIn(ui.ellipsize(title, titleW), rect(r.x + 32, header.y, titleW, 30), colText)
  let closeR = rect(r.x + r.w - 30, header.y + 3, 24, 24)
  if ui.iconButton("pl-close", closeR, "close16", a.closeTip(kaPlaylist)):
    a.setPlaylistShown(false)
  if foldable and ui.hover(header) and not ui.hover(grip) and not ui.hover(closeR) and
      not ui.hover(rect(asPos.x, asPos.y, asW, 22)) and a.window.buttonPressed[DoubleClick]:
    ui.consumeClick()
    a.setSideCollapsed(not collapsed)
  ui.rect(rect(r.x + border, header.y + 29, r.w - border, 1), colBorder)
  if a.playlistLocked:
    a.plListRect = Rect()
    a.plGroups.setLen 0
    (a.tabStrip, a.tabRects, a.tabPlus, a.tabNew) = (Rect(), newSeq[Rect](), Rect(), Rect())
    if a.plFindOpen: a.closePlaylistFind()
    ui.textIn("Locked while synchronized", rect(r.x, header.y + 30, r.w, r.h - 30),
      colTextDim, FontSmall, h = CenterAlign)
    return

  # The bottom line, across the panel: the selection. Drawn last, once this
  # frame's clicks and keys have changed it.
  let status = rect(r.x + 1, r.y + r.h - LibraryStatusH, r.w - 1, LibraryStatusH)
  proc drawStatus() =
    ui.rect(status, colPanel)  # the body's shade, darker than the header
    ui.rect(rect(status.x, status.y, status.w, 1), colBorder)
    ui.textIn(ui.ellipsize(a.plSelectionLine, status.w - 16, FontSmall),
      rect(status.x + 8, status.y, status.w - 16, status.h), colTextDim, FontSmall)
  var top = 30'f32
  let bodyH = r.h - LibraryStatusH  # the panel above the bottom line
  # The entries' column: the whole panel under the tabs, or right of the
  # playlists' side column, whose right edge drags to resize it.
  var (cx, cw) = (r.x + border, r.w - border)
  var sideEdge = false
  if a.cfg.playlistTabsSide and (not collapsed or ui.activeId == "plside"):
    let most = max(PlaylistSideMinW, cw - PlaylistSideRest)
    var sw = clamp(round(a.cfg.playlistSideWidth).float32, PlaylistSideMinW, most)
    let sideGrip = rect(cx + sw - 2, r.y + top, 5, bodyH - top)
    sideEdge = not collapsed and ui.hover(sideGrip) and not ui.hover(grip)
    if sideEdge and ui.pressed():
      ui.activeId = "plside"
      a.sideResizeFrom = (ui.mouse.x, sw)
      ui.consumeClick()
    if ui.activeId == "plside":
      # Dragged to less than half its narrowest, it collapses, keeping the
      # width it had; dragged back out, it's back.
      let (x0, w0) = a.sideResizeFrom
      let want = w0 + ui.mouse.x - x0
      let fold = want < PlaylistSideMinW / 2
      a.setSideCollapsed(fold, save = false)
      a.cfg.playlistSideWidth = if fold: w0 else: clamp(want, PlaylistSideMinW, most)
      sw = round(a.cfg.playlistSideWidth).float32
      if ui.released(): a.cfg.save()
    if not a.cfg.playlistSideCollapsed:
      a.playlistSide(cx, r.y + top, sw, bodyH - top, sideEdge or ui.hover(grip) or restoreDouble)
      ui.rect(rect(cx + sw, r.y + top, 1, bodyH - top), colBorder)
      cx += sw + 1
      cw -= sw + 1
    else: (a.tabStrip, a.tabRects, a.tabPlus, a.tabNew) = (Rect(), newSeq[Rect](), Rect(), Rect())
  elif collapsed:
    (a.tabStrip, a.tabRects, a.tabPlus, a.tabNew) = (Rect(), newSeq[Rect](), Rect(), Rect())
  else:
    top += a.playlistTabs(cx, r.y + top, cw)
  # The search bar (Ctrl+F): typing selects the first match from where the
  # search began, Enter and the arrows step through them; matches are tinted.
  if a.plFindOpen:
    let bar = rect(cx, r.y + top, cw, PlaylistFindH)
    let bx = bar.x + bar.w - 30
    if ui.iconButton("pl-find-close", rect(bx, bar.y + 3, 24, 24), "close16", "Close search (Esc)"):
      a.closePlaylistFind()
    let some = a.plFindHits.len > 0
    if ui.iconButton("pl-find-next", rect(bx - 26, bar.y + 3, 24, 24), "chevdown16",
        "Next match (Enter, F3)", enabled = some):
      a.plFindGo(1)
    if ui.iconButton("pl-find-prev", rect(bx - 52, bar.y + 3, 24, 24), "chevup16",
        "Previous match (Shift+Enter, Shift+F3)", enabled = some):
      a.plFindGo(-1)
    # The count goes beside the field, which takes the rest of the bar.
    let hitAt = a.plFindHits.find(a.plSelected)
    let count =
      if a.plFind.strip.len == 0: ""
      elif not some: "No matches"
      elif hitAt >= 0: &"{hitAt + 1} of {a.plFindHits.len}"
      else: &"{a.plFindHits.len} found"
    let countW = if count.len > 0: ui.textSize(count, FontSmall).x + 10 else: 0'f32
    let fx = bar.x + 26
    let field = rect(fx, bar.y + 3, max(40'f32, bx - 56 - countW - fx), 24)
    ui.icon("search16", vec2(bar.x + 14, bar.y + bar.h / 2), colTextDim)
    if a.plFindOpen:  # not closed by its button just now
      let ev = ui.textField("pl-find", field, a.plFind, "Find in playlist")
      if a.plFindKeep:  # Enter stepped: keep typing
        a.plFindKeep = false
        ui.focusId = "pl-find"
      if eeChanged in ev: a.plFindGo(0)
      ui.textIn(count, rect(field.x + field.w, bar.y, countW, bar.h),
        if some: colTextDim else: colError, FontSmall, h = CenterAlign)
    a.plFindHits = if a.plFindOpen: a.plFindMatches else: @[]
    ui.rect(rect(bar.x, bar.y + bar.h - 1, bar.w, 1), colBorder)
    top += PlaylistFindH

  # Column headers: a click sorts by the column, a drag moves it. A drag of its
  # right edge resizes it, a double-click there fits it to the rows in view.
  let colHdr = rect(cx, r.y + top, cw, PlaylistHeaderH)
  let list = rect(cx, colHdr.y + colHdr.h, cw, max(0'f32, bodyH - top - colHdr.h))
  let rowH = PlaylistRowH
  a.buildPlaylistView()
  let maxScroll = max(0'f32, a.plLineCount.float32 * rowH - list.h)
  # Only a list that overflows gives up its right edge to the scroll bar.
  let barW = if maxScroll > 0: PlaylistBarW else: 0'f32
  let rows = rect(list.x, list.y, list.w - barW, list.h)
  let cells = a.playlistCells(rect(colHdr.x, colHdr.y, colHdr.w - barW, colHdr.h))
  a.plCellsShown = cells
  let dragging = ui.activeId == "plcolumn"
  var edge = -1
  if not ui.hover(grip):
    for i, (cr, f) in cells:
      if ui.hover(rect(cr.x + cr.w - PlaylistColumnGrip, cr.y, PlaylistColumnGrip * 2, cr.h)): edge = i
  a.plOverEdge = edge >= 0 or sideEdge
  if edge >= 0 and a.window.buttonPressed[DoubleClick]:  # on the press or, on X11, its release
    ui.consumeClick()
    let top = int(a.plScroll / rowH)
    a.fitColumn(cells, edge, a.plVisible(top, top + int(list.h / rowH) + 1), colHdr.w - barW)
  elif edge >= 0 and ui.pressed():
    ui.consumeClick()
    # The last column's edge is the panel's while text columns fill it: it only fits.
    if edge < cells.high or not cells.anyIt(it[1].elastic):
      ui.activeId = "plwidth"
      a.plWidthFrom = startColumnDrag(a.plColumnWidths, cells, edge, ui.mouse.x, colHdr.w - barW)
  if ui.activeId == "plwidth":
    dragColumn(a.plColumnWidths, cells, a.plWidthFrom, ui.mouse.x)
    if ui.released() and a.plWidthFrom.moved: a.saveColumns()
  ui.rect(colHdr, colPanelRaised)
  ui.sk.pushClipRect(colHdr)
  for i, (cr, f) in cells:
    let label = PlaylistFields[f].label
    if dragging:
      if i == a.plColumnFrom.index: ui.rect(cr, colPressed)
    elif edge >= 0:
      if edge == i: ui.tip(cr, "Drag to resize the column. Double-click to fit it to the rows shown")
    elif ui.hover(cr) and not ui.hover(grip):
      ui.rect(cr, colHover)
      ui.tip(cr, &"Sort by {label}. Drag to move the column")
      if ui.pressed():
        ui.consumeClick()
        ui.activeId = "plcolumn"
        a.plColumnFrom = (i, ui.mouse.x, false)
    if i > 0: ui.rect(rect(cr.x, cr.y + 4, 1, cr.h - 8), colBorder)
    a.playlistCell(f.columnTitle, cr, f, i == 0, colTextDim, FontSmall)
  if ui.activeId == "plcolumn":
    if abs(ui.mouse.x - a.plColumnFrom.x) >= PlaylistColumnDrag: a.plColumnFrom.moved = true
    # The gap the column would drop into: past every column whose middle it passed.
    let to = cells.countIt(ui.mouse.x > it[0].x + it[0].w / 2)
    if a.plColumnFrom.moved:
      let gap = if to < cells.len: cells[to][0].x else: cells[^1][0].x + cells[^1][0].w
      ui.rect(rect(clamp(gap - 1, colHdr.x, colHdr.x + colHdr.w - 2), colHdr.y, 2, colHdr.h), colAccent)
    if ui.released():
      let from0 = a.plColumnFrom.index
      if not a.plColumnFrom.moved: a.sortPlaylist(cells[from0][1])
      else:
        var (order, shown) = (a.plColumnOrder, a.plColumns)
        moveColumn(order, shown, cells[from0][1], if to > from0: to - 1 else: to)  # the menu follows
        (a.plColumnOrder, a.plColumns) = (order, shown)
        a.saveColumns()
  ui.sk.popClipRect()
  ui.rect(rect(colHdr.x, colHdr.y + colHdr.h - 1, colHdr.w, 1), colBorder)

  a.plListRect = list
  ui.rect(list, colBackground)  # the rows as dark as the search field
  if ui.hover(colHdr) and ui.released(MouseRight):
    for (cr, f) in cells:
      if ui.hover(cr): a.ctxColumn = f
    a.ctxMenu = cmPlaylistColumns
    a.menus.openContext(ui.mouse)
  elif ui.hover(r) and not ui.hover(a.tabStrip) and not ui.hover(status) and ui.released(MouseRight):
    # Right-click selects the row under the pointer (none below the last one).
    # A row already in the selection keeps the selection for the menu.
    # A group's header: its entries.
    let line = int((ui.mouse.y - list.y + a.plScroll) / rowH)
    let i = a.plLineEntry(line)
    if ui.mouse.y < list.y or line >= a.plLineCount: a.selectOnly(-1)
    elif i < 0:
      let g = -i - 1
      if not a.plGroupSelected(g):
        a.selectEntries(a.plGroups[g].first, a.plGroups[g].first + a.plGroups[g].count - 1)
    elif not a.plIsSelected(i): a.selectOnly(i)
    a.ctxMenu = cmPlaylist
    a.menus.openContext(ui.mouse)
  if a.playlist.len == 0:
    ui.textIn(ui.ellipsize(if a.tabs[a.tabView].scratch: "Empty. Use File > Open File..."
              else: "Empty. Drop files or rows from another playlist here", list.w - 16, FontSmall),
      list, colTextDim, FontSmall, h = CenterAlign)
    if ui.activeId == "plrow" and a.plRowFrom.moved and a.shownId != a.rowDragTab:
      ui.border(list, colAccent)
      if ui.released() and ui.hover(list): a.dropRows(0)
    a.dragWindowFrom(list)  # like the video frame: dragged, it moves the window
    drawStatus()
    return
  if ui.activeId == "plscroll":  # the drag wins over playback moving on
    a.plReveal = false
    a.plFollow = false
  if a.plReveal or a.plFollow:
    if a.plSelected >= 0:
      # A group's first entry comes into view with its header.
      let y = a.plEntryLine(a.plSelected).float32 * rowH
      let top = min(y, a.plGapLine(a.plSelected).float32 * rowH)
      a.plScroll = clamp(a.plScroll, y + rowH - list.h, top)
      # On the last whole row: page on, so that what plays next stays in view.
      if a.plFollow and y + rowH * 2 > a.plScroll + list.h:
        a.plScroll = clamp(a.plScroll + list.h * PlaylistFollowPage, y + rowH - list.h, top)
    a.plReveal = false
    a.plFollow = false
  if ui.hover(list) and ui.scroll() != 0:
    a.plScroll += ui.wheelNotches * rowH * PlaylistWheelRows
    ui.scrollConsumed = true
  a.plScroll = clamp(a.plScroll, 0, maxScroll)
  let thumbMid = if barW > 0: a.playlistBar(rect(rows.x + rows.w, list.y, barW, list.h)) else: 0'f32
  ui.sk.pushClipRect(rows)
  let first = int(a.plScroll / rowH)
  let last = min(a.plLineCount, first + int(list.h / rowH) + 2) - 1
  for line in first .. last:
    let row = rect(rows.x, rows.y + line.float32 * rowH - a.plScroll, rows.w, rowH)
    let hov = ui.hover(row) and ui.hover(list) and not ui.hover(grip) and
      not (ui.activeId == "plrow" and a.plRowFrom.moved)
    let i = a.plLineEntry(line)
    if i < 0:
      a.playlistGroupRow(row, -i - 1, hov)
      continue
    if i >= a.playlist.len: continue  # changed since the rows were laid out
    if a.plIsSelected(i): ui.rect(row, colPressed)
    elif hov: ui.rect(row, colHover)
    elif a.plFindOpen and a.plFindHits.binarySearch(i) >= 0: ui.rect(row, colFindHit)
    if i == a.plSelected: a.plSelRect = row  # where the context menu key opens its menu
    if a.plArrows and i == a.plSelected: ui.border(row, colAccent)  # where Up/Down go from
    let current = i == a.plIndex
    var shift = 0'f32  # the first column's text moves past a long queue label
    if current: ui.icon("play16", vec2(row.x + 14, row.y + rowH / 2), colAccent)
    else:
      # Its places in the playback queue, one for each time it was queued.
      let qs = a.queuePositions(i)
      if qs.len == 1:
        ui.textIn(if qs[0] < 100: $qs[0] else: "+", rect(row.x + 2, row.y, PlaylistIconW - 6, rowH),
          colAccent, FontSmall, h = CenterAlign)
      elif qs.len > 1:
        let firstW = if cells.len > 0: cells[0][0].w else: row.w
        let label = ui.ellipsize(qs.mapIt(if it < 100: $it else: "+").join(","),
          max(PlaylistIconW - 6, firstW / 2), FontSmall)
        let w = ui.textSize(label, FontSmall).x
        if w <= PlaylistIconW - 6:
          ui.textIn(label, rect(row.x + 2, row.y, PlaylistIconW - 6, rowH),
            colAccent, FontSmall, h = CenterAlign)
        else:
          ui.textIn(label, rect(row.x + 4, row.y, w + 1, rowH), colAccent, FontSmall)
          shift = w + 10 - PlaylistIconW
    let path = a.playlist[i]
    let timed = a.hasRememberedTime(path)  # opens where it was left off
    for j, (cr, f) in cells:
      a.playlistCell(a.cellText(path, f), rect(cr.x, row.y, cr.w, rowH), f, j == 0,
        if current: colAccent
        elif f.cellFont == FontMain: (if timed: colRemembered else: colText)
        elif timed: colRememberedDim else: colTextDim, f.cellFont,
        if j == 0: shift else: 0)
    if hov and ui.pressed():
      # Ctrl+click adds or drops a row, Shift+click selects up to it.
      let w = a.window
      let anchor = a.plSelected
      if w.ctrl:
        var sel = a.plSelection
        let at = sel.find(i)
        if at >= 0: sel.delete(at)
        else: sel.insert(i, sel.lowerBound(i))
        a.plSelected = if at < 0: i elif sel.len > 0: sel[min(at, sel.high)] else: -1
        a.plMarks = sel
      elif w.shiftDown and anchor in 0 ..< a.playlist.len:
        a.plMarks = toSeq(min(anchor, i) .. max(anchor, i))
      elif a.plMarks.len > 0 and a.plIsSelected(i):
        a.plSelected = i  # kept for a drag; a click alone selects only it
      else: a.selectOnly(i)
      ui.consumeClick()
      # Dragging a selected row moves the whole selection.
      if a.plIsSelected(i):
        ui.activeId = "plrow"
        a.plRowFrom = (i, ui.mouse.y, false, a.plMarks.len > 0 and not (w.ctrl or w.shiftDown), now())
        a.rowDragTab = a.shownId
        a.rowDragPaths = a.plSelection.mapIt(a.playlist[it])
        a.rowDragOver = (0, 0.0)
    if hov and a.window.buttonPressed[DoubleClick]:
      a.playIndex(i)
  if ui.activeId == "plrow":
    let n = a.playlist.len
    if abs(ui.mouse.y - a.plRowFrom.y) >= PlaylistRowDrag: a.plRowFrom.moved = true
    # The boundary the rows would drop on, as for files dropped on the list.
    let gap = a.plGapAt(ui.mouse.y - list.y + a.plScroll)
    if a.plRowFrom.moved:
      # Near or past the list's top or bottom edge it scrolls, faster further out.
      let t = now()
      let dt = min(0.1, t - a.plRowFrom.at)
      a.plRowFrom.at = t
      let edge = rowH / 2
      let over = if ui.hover(a.tabStrip): 0'f32  # over the tabs, for one of them
                 elif ui.mouse.y < list.y + edge: ui.mouse.y - (list.y + edge)
                 elif ui.mouse.y > list.y + list.h - edge: ui.mouse.y - (list.y + list.h - edge)
                 else: 0'f32
      if over != 0:
        a.plScroll = clamp(a.plScroll + clamp(over, -rowH * 4, rowH * 4) * 12 * dt.float32, 0, maxScroll)
        a.dirtyUntil = max(a.dirtyUntil, t + 0.1)
      let y = clamp(rows.y + a.plGapLine(gap).float32 * rowH - a.plScroll - 1, rows.y, rows.y + rows.h - 2)
      ui.rect(rect(rows.x, y, rows.w, 2), colAccent)
    if ui.released():
      if a.plRowFrom.moved and a.shownId != a.rowDragTab:
        a.dropRows(gap)  # from another playlist, shown while they were dragged
      elif a.plRowFrom.moved and a.window.ctrl:
        # Ctrl: copies go there, the selection.
        let sel = a.plSelection
        let first = a.insertEntries(sel.mapIt(a.playlist[it]), gap, "Copy")
        a.plSelected = first
        a.plMarks = if sel.len > 1: toSeq(first ..< first + sel.len) else: @[]
      elif a.plRowFrom.moved:
        let sel = a.plSelection
        var picked = newSeq[bool](n)
        for i in sel: picked[i] = true
        let order = toSeq(0 ..< gap).filterIt(not picked[it]) & sel &
          toSeq(gap ..< n).filterIt(not picked[it])
        if order != toSeq(0 ..< n): a.reorderPlaylist(order)
      elif a.plRowFrom.reselect: a.selectOnly(a.plRowFrom.index)
  ui.sk.popClipRect()
  # Below the last row, the list is like the video frame: dragged, it moves the window.
  let rowsEnd = max(rows.y, rows.y + a.plLineCount.float32 * rowH - a.plScroll)
  a.dragWindowFrom(rect(rows.x, rowsEnd, rows.w, rows.y + rows.h - rowsEnd))
  if ui.activeId == "plscroll":
    # Which rows the thumb has reached, beside it.
    let seen = a.plVisible(first, first + int(list.h / rowH) - 1)
    let s = &"{seen.a + 1}-{seen.b + 1} of {a.playlist.len}"
    let sz = ui.textSize(s, FontSmall) + vec2(14, 8)
    let bubble = rect(max(r.x + 4, rows.x + rows.w - sz.x - 4),
      clamp(thumbMid - sz.y / 2, list.y + 2, max(list.y + 2, list.y + list.h - sz.y - 2)), sz.x, sz.y)
    ui.rect(bubble, colPopup)
    ui.border(bubble, colBorder)
    ui.textIn(s, bubble, colText, FontSmall, h = CenterAlign)
  let shown = a.plVisible(first, last)
  a.probeNext(shown)
  a.infoNext(shown)
  drawStatus()


# --- the Library panel --------------------------------------------------------

proc pollLibrary(a: App) =
  ## Follows the libraries as set (Options edits them live), tells the
  ## workers whether something plays, and takes in what they found.
  let ix = a.library
  if a.cfg.libraries != a.libConfigured:
    a.libConfigured = a.cfg.libraries
    ix.configure(a.cfg.libraries)
  let p = a.player
  let busy = p.loaded and not p.stopped and not (p.paused and p.eofReached)
  if busy != a.libBusy:
    a.libBusy = busy
    ix.setBusy(busy)
  if ix.poll(a.libVisible) and (a.cfg.showLibrary or a.overlay == ovOptions):
    a.dirtyUntil = max(a.dirtyUntil, now() + 0.05)
  if a.libBarSliding and a.cfg.showLibrary:
    # The sliding bar moves at 30 frames a second, not at the screen's rate.
    let t = now()
    if t - a.libBarDrawn >= 1 / 30: a.dirtyUntil = max(a.dirtyUntil, t + 0.001)
  if ix.dropGen != a.libRowsDrop:
    # Files left the index (a rescan not finding them, a path no library
    # lists anymore) and the last ones took their places, so the rows'
    # indices are stale: they're made again now, before the keys and the
    # right-click menu (both read them ahead of the panel) can reach past
    # the end of the index.
    if a.cfg.showLibrary: a.refreshLibraryRows(force = true)
    else:
      # Made again once the panel shows.
      a.libRows.setLen 0
      a.libView.setLen 0
      a.libGroups.setLen 0
      a.libRowsKey = ""
      a.libRowsDrop = ix.dropGen
  ix.maybeSave(busy)

proc libSuggestions(a: App): seq[tuple[label, insert: string, value: bool]] =
  ## What the search's suggestions offer for the tag the caret is in: the
  ## libraries for within: and exclude: (hidden ones with the hidden tag),
  ## the folders of the libraries searched for in:, the tag names for a tag
  ## being started. value: the insert replaces what's
  ## typed after the colon, else the whole tag.
  if a.ui.focusId != "lib-search": return
  let text = a.cfg.librarySearch
  let (key, value, start) = completing(text, a.ui.caret)
  if start >= 0:
    let q = parseQuery(text)
    let hidden = q.hidden
    let v = unicode.toLower(value.strip)
    if key == "in":
      var libs: seq[string]
      for w in q.within:
        for i in libraryNamed(a.cfg.libraries, w, hidden): libs.add a.cfg.libraries[i].name
      if libs.len == 0:
        for l in a.cfg.libraries:
          if not l.hidden or hidden: libs.add l.name
      a.refreshLibraryTrees()
      var seen = initHashSet[string]()
      for name in libs:
        let t = a.libTrees.getOrDefault(name)
        for d in t.allFolders:
          let tag = t.folderTag(d)
          let lt = unicode.toLower(tag)
          if (v.len == 0 or v in lt) and lt != v and lt notin seen:
            seen.incl lt
            result.add (tag, tag, true)
            if result.len >= 500: return
      return
    if key notin ["within", "exclude"]: return
    for l in a.cfg.libraries:
      if l.hidden and not hidden: continue
      let n = unicode.toLower(l.name)
      if v.len == 0 or n.startsWith(v) or v in n:
        if n != v: result.add (l.name, l.name, true)
  elif key.len > 0:
    for t in LibrarySearchTags:
      if t.squash.startsWith(key) and t.squash != key: result.add (t, t, false)

proc libSearchChip(tag: string): ChipKind =
  ## How the Library search draws one of its parts: `hidden` and a key with
  ## a value as chips (within: ones as the libraries searched, after which a
  ## double-click selects), the rest as typed.
  if tag.squash == "hidden": return ckTag
  let colon = tag.find(':')
  if colon < 0 or tag[0 ..< colon].squash.len == 0 or tag[colon + 1 .. ^1].strip.len == 0:
    return ckText
  if tag[0 ..< colon].squash == "within": ckScope else: ckTag

proc libTakeSuggestion(a: App, s: tuple[label, insert: string, value: bool]) =
  ## Puts a suggestion in the search, the caret after it (and after a comma
  ## when it ends the tag), the field keeping the keyboard.
  var text = a.cfg.librarySearch
  let caret = clamp(a.ui.caret, 0, text.len)
  let (_, _, start) = completing(text, caret)
  var a0 = caret
  while a0 > 0 and text[a0 - 1] != ',': dec a0
  while a0 < caret and text[a0] == ' ': inc a0
  var b = caret
  while b < text.len and text[b] != ',': inc b
  let from0 = if s.value and start >= 0: start else: a0
  let ends = s.value or not s.insert.endsWith(":")
  let ins = s.insert & (if ends and b >= text.len: ", " else: "")
  text = text[0 ..< from0] & ins & text[b .. ^1]
  a.cfg.librarySearch = text
  let at = from0 + ins.len
  a.libSuggestKeep = at
  a.libSuggest = 0
  a.dirtyUntil = max(a.dirtyUntil, now() + 0.1)

proc libraryKeys(a: App): bool =
  ## The Library panel's keys: its search field's while it's typed in
  ## (Up/Down/Enter/Tab for the suggestions, Escape to clear it), and while
  ## the pointer stays where its list was clicked, Up/Down/Page Up/Page Down/
  ## Home/End, Enter to play, Ctrl+A, Ctrl+F for the search.
  let w = a.window
  let pressed = w.buttonPressed
  if a.ui.focusId == "lib-search":
    let sugg = a.libSuggestions
    if pressed[KeyEscape]:
      if sugg.len > 0 and not a.libSuggestOff: a.libSuggestOff = true
      elif a.cfg.librarySearch.len > 0:
        a.clearLibrarySearch()
        a.libSuggestKeep = a.cfg.librarySearch.len  # stays in the field, at the end
      else:
        a.ui.focusId = ""
        a.libSuggestKeep = -2
    elif sugg.len > 0 and not a.libSuggestOff and (pressed[KeyUp] or pressed[KeyDown]):
      a.libSuggest = (a.libSuggest + (if pressed[KeyUp]: sugg.len - 1 else: 1)) mod sugg.len
    elif sugg.len > 0 and not a.libSuggestOff and
        (pressed[KeyEnter] or pressed[NumpadEnter] or pressed[KeyTab]):
      a.libTakeSuggestion(sugg[clamp(a.libSuggest, 0, sugg.high)])
    elif pressed[KeyDown] or pressed[KeyEnter] or pressed[NumpadEnter]:
      # Into the list.
      a.ui.focusId = ""
      a.libFocused = true
      a.libArrows = true
      a.libCatKeys = false
      if a.libCursorRow < 0: a.libSelectRow(a.libFileRow(0, 1))
    return true
  if not (a.libFocused and a.cfg.showLibrary): return
  let ctrlOnly = w.ctrl and not w.alt
  if ctrlOnly and pressed[KeyF]:
    a.ui.focusId = "lib-search"
    a.ui.focusFresh = true
    return true
  if ctrlOnly and not w.shiftDown and pressed[KeyA] and a.libArrows:
    a.libSelectShown()
    return true
  let plain = not (w.ctrl or w.alt or w.shiftDown)
  # F2 renames the library listed, from its column only: elsewhere in the
  # panel it does nothing (not Rename Playlist either).
  if plain and pressed[KeyF2]:
    if a.libCatKeys: a.startLibRename()
    return true
  # The libraries' column: Up/Down/Home/End pick a library or folder,
  # Right expands it (again: its first folder), Left collapses it (again:
  # up to the one holding it), Enter goes on to its files.
  if a.libCatKeys and plain:
    let nodes = a.libTreeRows
    let at = max(0, a.libNodeIndex(nodes))
    let nd = nodes[min(at, nodes.high)]
    var to = -1
    if pressed[KeyUp]: to = max(0, at - 1)
    elif pressed[KeyDown]: to = min(nodes.high, at + 1)
    elif pressed[KeyHome]: to = 0
    elif pressed[KeyEnd]: to = nodes.high
    elif pressed[KeyRight]:
      if nd.kids and not nd.open: a.libSetExpanded(nd.lib, nd.folder, true)
      elif nd.open: to = at + 1
      return true
    elif pressed[KeyLeft]:
      if nd.open: a.libSetExpanded(nd.lib, nd.folder, false)
      else:
        for j in countdown(at - 1, 0):
          if nodes[j].depth < nd.depth:
            to = j
            break
      if to < 0: return true
    elif pressed[KeyEnter] or pressed[NumpadEnter]:
      a.focusPanel(psFiles)
      if a.libCursorRow < 0: a.libSelectRow(a.libFileRow(0, 1))
      return true
    if to >= 0:
      a.libPick(nodes[to].lib, nodes[to].folder)
      a.libCatReveal = true
      return true
  if not a.libArrows or w.ctrl or w.alt: return
  let n = a.libView.len
  let page = max(1, int(a.libListRect.h / PlaylistRowH) - 1)
  let cur = a.libCursorRow
  var to = -2
  if pressed[KeyUp]: to = a.libFileRow(cur - 1, -1)
  elif pressed[KeyDown]: to = a.libFileRow(cur + 1, 1)
  elif pressed[KeyPageUp]: to = a.libFileRow(cur - page, -1)
  elif pressed[KeyPageDown]: to = a.libFileRow(cur + page, 1)
  elif pressed[KeyHome]: to = a.libFileRow(0, 1)
  elif pressed[KeyEnd]: to = a.libFileRow(n - 1, -1)
  elif pressed[KeyEnter] or pressed[NumpadEnter]:
    if w.shiftDown: a.libPlayNew(a.libSelectedPaths)
    else: a.libPlay(a.libSelectedPaths)
    return true
  else: return
  if n > 0: a.libSelectRow(max(0, to), w.shiftDown)
  true

const LibNoBar = -2.0  ## libraryStatus's progress: no bar

proc libTimeLeft(a: App, kind: int, progress: float): string =
  ## The bottom line's estimate of the time left for the scan (kind 1) or the
  ## tag reading (kind 2) at progress 0..1, from how fast it went since first
  ## seen; "" for the first two seconds, or when how far it is isn't known.
  ## Made again once a second, so it doesn't flicker.
  let t = now()
  if progress < 0 or progress >= 1 or kind != a.libEta.kind or progress < a.libEta.p0:
    a.libEta = (kind: (if progress < 0 or progress >= 1: 0 else: kind), t0: t, p0: progress, at: 0.0, text: "")
    return
  if t - a.libEta.at < 1: return a.libEta.text
  a.libEta.at = t
  let (spent, done) = (t - a.libEta.t0, progress - a.libEta.p0)
  a.libEta.text =
    if spent < 2 or done < 0.005: ""
    else:
      let left = spent * (1 - progress) / done
      if left < 60: $max(5, int(ceil(left / 5)) * 5) & " s left"
      elif left < 3600: $int(ceil(left / 60)) & " min left"
      else:
        let m = int(ceil(left / 60))
        $(m div 60) & " h " & $(m mod 60) & " min left"
  a.libEta.text

proc libraryStatus(a: App): tuple[text: string, color: ColorRGBX, progress: float] =
  ## The panel's bottom line: what the scan is doing, what doesn't answer;
  ## progress: how far the scan or the tag reading is, 0..1 (-1: not known,
  ## LibNoBar: neither under way).
  let ix = a.library
  let scanning = ix.scanning
  let left = if scanning or ix.stopped: 0 else: ix.unread
  result.progress = if scanning: ix.scanProgress elif left > 0: ix.readProgress else: LibNoBar
  for p, r in ix.roots:
    if r.state == rsStuck:
      return (p.extractFilename & " is not responding", colWarning, result.progress)
  if scanning:
    var found = 0
    for r in ix.roots.values: found += r.found
    return ("Scanning... " & countLabel(max(found, ix.files.len), "file"), colTextDim, result.progress)
  if left > 0: return ("Reading tags... " & $left & " left", colTextDim, result.progress)
  var total = 0.0
  for id in a.libRows: total += ix.files[id].duration
  result.text = countLabel(a.libRows.len, "file")
  if total > 0: result.text.add ", " & fmtTime(total, dur = total)
  result.color = colTextDim

proc libSelectionLine(a: App): string =
  ## The bottom line's left side: the selected files, their lengths as the
  ## Duration column shows them.
  let ix = a.library
  var (n, total, unknown) = (0, 0.0, false)
  for p in a.libSel:
    let id = ix.find(p)
    if id < 0: continue  # gone from the index since
    inc n
    if ix.files[id].probed: total += max(0.0, ix.files[id].duration)
    else: unknown = true
  selectionLine(n, total, unknown, "file")

proc libCellText(a: App, f: LibFile, field: PlaylistField): string =
  ## A library row's text in a column, from the index alone (never the disk).
  case field
  of pfName: f.displayName
  of pfFilename: f.path.extractFilename
  of pfDuration:
    let millis = a.cfg.libraryShowMillis
    if not f.probed or f.duration <= 0: ""
    elif a.libDurSeconds:
      let ms = int(f.duration * 1000)
      if millis: &"{ms div 1000}.{ms mod 1000:03}" else: $(ms div 1000)
    else: fmtTime(f.duration, millis, f.duration)
  of pfSize: fmtSize(f.size)
  of pfDimensions:
    if f.width > 0: &"{f.width}×{f.height}" else: ""
  of pfAudioBitrate:
    if f.bitrate > 0: fmtBitrate(f.bitrate) else: ""
  of pfTrack:
    let t = f.trackOf
    if t > 0: $t else: ""
  of pfDisc:
    let d = f.discOf
    if d > 0: $d else: ""
  of pfArtist: f.artist
  of pfYear:
    let y = f.yearOf
    if y > 0: $y else: ""
  of pfAlbum: f.album

proc libFitColumn(a: App, cells: seq[(Rect, PlaylistField)], i: int, ids: seq[int32],
                  panelW: float32) =
  ## Column i as wide as the values of the files in view (as the playlist's
  ## fitColumn), as far as the others let it (see fitWidths).
  let ui = a.ui
  if cells.len == 0: return
  let field = cells[i][1]
  var want = 0'f32
  for id in ids:
    let text = a.libCellText(a.library.files[id], field)
    if text.len > 0: want = max(want, ui.textSize(text, field.cellFont).x)
  if want == 0: want = ui.textSize(field.columnTitle, FontSmall).x
  want += 18
  if i == 0: want += PlaylistIconW
  a.cfg.libraryColumnWidths.fitWidths(cells, i, want, panelW)
  a.cfg.save()

proc libraryPanel(a: App, r: Rect, under: bool) =
  ## The libraries on the left (All first), the files of the one picked on
  ## the right, a search above both. under: below the playlist, its top
  ## edge dragged to share the column.
  let ui = a.ui
  let ix = a.library
  let w = a.window
  (a.libCursorRect, a.libPickedRect) = (Rect(), Rect())  # set by the rows drawn below
  ui.rect(r, colPanel)
  ui.rect(rect(r.x, r.y, r.w, 30), colPanelRaised)  # the header: lighter than the body
  ui.rect(rect(r.x, r.y, 1, r.h), colBorder)
  # Edges: the left one widens the column (when it's the library's alone),
  # the top one moves the line between it and the playlist.
  let grip = rect(r.x, r.y, PlaylistGripW, r.h)
  if ui.hover(grip) and ui.pressed():
    ui.activeId = "plresize"
    a.plResizeFrom = (ui.mouse.x, r.w)
    ui.consumeClick()
  if not a.cfg.showPlaylist:  # else the playlist follows the drag
    if ui.activeId == "plresize":
      let (x0, w0) = a.plResizeFrom
      a.setPanelWidth(clamp(w0 + x0 - ui.mouse.x, PlaylistMinWidth,
        max(PlaylistMinWidth, ui.size.x - MinWindow.x.float32 / 2)))
  let split = rect(r.x, r.y - 2, r.w, LibrarySplitGrip)
  if under:
    ui.rect(rect(r.x, r.y, r.w, 1), colBorder)
    if ui.hover(split) and ui.pressed():
      ui.activeId = "libsplit"
      a.libSplitFrom = (ui.mouse.y, r.h)
      ui.consumeClick()
    if ui.activeId == "libsplit":
      let (y0, h0) = a.libSplitFrom
      a.cfg.libraryHeight = h0 + y0 - ui.mouse.y  # clamped by the layout
      if ui.released(): a.cfg.save()
  a.libOverEdge = ui.hover(grip) or (under and ui.hover(split))

  # Header.
  let header = rect(r.x, r.y, r.w, 30)
  ui.icon("library16", vec2(r.x + 18, header.y + 15), colAccent)
  a.refreshLibraryRows()
  let titleW = r.w - 32 - 60
  var title = "Library (" & $a.libRows.len & ")"
  if ui.textSize(title).x > titleW: title = "(" & $a.libRows.len & ")"
  ui.textIn(ui.ellipsize(title, titleW), rect(r.x + 32, header.y, titleW, 30), colText)
  if ui.iconButton("lib-rescan", rect(r.x + r.w - 56, header.y + 3, 24, 24), "refresh16",
      "Rescan the libraries", enabled = a.cfg.libraries.len > 0 and not ix.scanning):
    ix.activate()
    ix.rescan()
  if ui.iconButton("lib-close", rect(r.x + r.w - 30, header.y + 3, 24, 24), "close16", a.closeTip(kaLibrary)):
    a.setLibraryShown(false)
    return
  ui.rect(rect(r.x + 1, header.y + 29, r.w - 1, 1), colBorder)

  # The search, with its suggestions.
  let bar = rect(r.x + 1, header.y + 30, r.w - 1, LibrarySearchH)
  let field = rect(bar.x + 26, bar.y + 3, bar.w - 58, 24)
  ui.icon("search16", vec2(bar.x + 14, bar.y + bar.h / 2), colTextDim)
  # The clear button, at the field's end; the field keeps the keyboard so a
  # new search can be typed straight away.
  let clearTip =
    if a.cfg.libraryShown.len == 0: "Clear the search (Esc)"
    elif a.libSearchIsLibraryOnly: "Clear the search, back to All (Esc)"
    else: "Clear the search to within:" & a.cfg.libraryShown &
      (if a.cfg.libraryFolder.len > 0: ", in:" & a.libFolderTag(a.cfg.libraryShown, a.cfg.libraryFolder)
       else: "") & " (Esc again: All)"
  if ui.iconButton("lib-search-clear", rect(field.x + field.w + 2, field.y, 24, 24), "close16",
      clearTip, enabled = a.cfg.librarySearch.len > 0):
    a.clearLibrarySearch()
    a.libFocused = true
    a.libArrows = false
    a.libCatKeys = false
    a.libSuggestKeep = a.cfg.librarySearch.len
  # The suggestions hang under the field, over the list; a click on one is
  # taken before the field sees it (it would end the typing).
  let sugg = if a.libSuggestOff: @[] else: a.libSuggestions
  a.libSuggestBox = Rect()
  if sugg.len > 0:
    let shown = min(sugg.len, 8)
    a.libSuggest = clamp(a.libSuggest, 0, sugg.high)
    let top = clamp(a.libSuggest - shown + 1, 0, max(0, sugg.len - shown))
    let box = rect(field.x, field.y + field.h + 2, field.w, shown.float32 * 22 + 4)
    a.libSuggestBox = box
    ui.sk.pushLayer(PopupsLayer)
    ui.rect(rect(box.x + 2, box.y + 3, box.w, box.h), colShadow)
    ui.rect(box, colPopup)
    ui.border(box, colBorder)
    for k in 0 ..< shown:
      let s = sugg[top + k]
      let row = rect(box.x + 2, box.y + 2 + k.float32 * 22, box.w - 4, 22)
      let hov = ui.hover(row)
      if top + k == a.libSuggest or hov: ui.rect(row, if hov: colHover else: colPressed)
      ui.textIn(ui.ellipsize(s.label, row.w - 16), rect(row.x + 8, row.y, row.w - 16, 22), colText)
      if hov and ui.pressed():
        ui.consumeClick()
        a.libTakeSuggestion(s)
    ui.sk.popLayer()
    if ui.mouse.inside(box) and ui.pressed(): ui.consumeClick()
  let before = a.cfg.librarySearch
  let ev = ui.textField("lib-search", field, a.cfg.librarySearch,
    "Search: words, artist:x, within:Music, in:Folder, size biggerthan:1GB, ...", chips = libSearchChip)
  if a.libSuggestKeep >= -2 and a.libSuggestKeep != -1:
    # A suggestion taken, or Escape: the field keeps the keyboard.
    ui.focusId = "lib-search"
    if a.libSuggestKeep >= 0:
      ui.caret = a.libSuggestKeep
      ui.selAnchor = a.libSuggestKeep
    a.libSuggestKeep = -1
  if eeFocused in ev:
    a.libFocused = true
    a.libArrows = false
    a.libCatKeys = false
  if a.cfg.librarySearch != before:
    a.libSuggestOff = false
    a.libSuggest = 0
    a.libScroll = 0
  if eeCommitted in ev: a.cfg.save()
  ui.tip(field, "Tags between commas: within:Library, in:Folder (or Folder/Subfolder), exclude:Library, hidden, format:mkv, " &
    "filename contains:x, size biggerthan:1GB, dc:2025-10 (created; dc:>2025, dc:<2026-05), artist:x... " &
    "Words are found where a word begins (oni finds Oni, not Electronic); filename contains:x finds any part.")
  ui.rect(rect(bar.x, bar.y + bar.h - 1, bar.w, 1), colBorder)

  let body = rect(r.x + 1, bar.y + bar.h, r.w - 1, r.h - (bar.y + bar.h - r.y) - LibraryStatusH)
  # The libraries' column; its right edge resizes it.
  let most = max(LibraryListMinW, body.w - LibraryListRest)
  let cw = clamp(round(a.cfg.libraryListWidth).float32, LibraryListMinW, most)
  let colEdge = rect(body.x + cw - 2, body.y, 5, body.h)
  let overColEdge = ui.hover(colEdge) and not ui.hover(grip)
  if overColEdge and ui.pressed():
    ui.activeId = "libcol"
    a.libCatFrom = (ui.mouse.x, cw)
    ui.consumeClick()
  if ui.activeId == "libcol":
    let (x0, w0) = a.libCatFrom
    a.cfg.libraryListWidth = clamp(w0 + ui.mouse.x - x0, LibraryListMinW, most)
    if ui.released(): a.cfg.save()
  a.libOverEdge = a.libOverEdge or overColEdge
  let cats = rect(body.x, body.y, cw, body.h)
  ui.rect(cats, colPanel)
  ui.rect(rect(cats.x + cats.w, body.y, 1, body.h), colBorder)
  a.libCatRect = cats
  if a.libraryIndexOf(a.cfg.libraryShown) < 0:
    a.cfg.libraryShown = ""
    a.cfg.libraryFolder = ""
  let nodes = a.libTreeRows(drawn = true)
  let catRowH = 24'f32
  var cm = FoldMap(at: -1)
  if a.libFoldTree.folding:
    for k, nd in nodes:
      if libNodeKey(nd.lib, nd.folder) == a.libFoldTree.key:
        var e = k
        while e + 1 < nodes.len and nodes[e + 1].depth > nd.depth: inc e
        if e > k: cm = FoldMap(at: k, last: e, open: a.libFoldTree.foldOpen)
        break
  let catMax = max(0'f32, cm.rowY(nodes.len, catRowH) - cats.h)
  if ui.hover(cats) and ui.scroll() != 0:
    a.libCatScroll += ui.wheelNotches * catRowH
    ui.scrollConsumed = true
  if a.libCatReveal:  # picked or renamed from the keyboard: into view
    a.libCatReveal = false
    let ty = max(0, a.libNodeIndex(nodes)).float32 * catRowH
    a.libCatScroll = clamp(a.libCatScroll, ty + catRowH - cats.h, ty)
  a.libCatScroll = clamp(a.libCatScroll, 0, catMax)
  # Its scroll bar, when the rows overflow it, at its right.
  let catBarW = if catMax > 0: LibraryBarW else: 0'f32
  a.plainBar("libcatscroll", rect(cats.x + cats.w - catBarW, cats.y, catBarW, cats.h), catMax,
    a.libCatScroll, a.libCatThumbFrom, blocked = overColEdge)
  # A library being renamed (F2) that's gone, or with a window over the panel: left as it was.
  if a.libRename.len > 0 and (a.libraryIndexOf(a.libRename) < 0 or a.overlay != ovNone):
    a.libRename = ""
    if ui.focusId == "lib-rename": ui.focusId = ""
  ui.sk.pushClipRect(cats)
  var onCat = false
  var catPick, catToggle = -1  # after the loop: the rows change
  var catDeep = false  # the toggle with Shift: the folders under it too
  # The folders unfolding show as far as it's open.
  let catFold = if cm.at < 0: Rect() else: rect(cats.x, cats.y + (cm.at + 1).float32 * catRowH -
    a.libCatScroll, cats.w, cm.foldBottom(catRowH) - (cm.at + 1).float32 * catRowH)
  for k, nd in nodes:
    let name = nd.lib
    let isLib = name.len > 0 and nd.folder.len == 0
    let ry = cm.rowY(k, catRowH)
    let row = rect(cats.x, cats.y + ry - a.libCatScroll, cats.w - catBarW, catRowH)
    if cm.folded(k) and ry >= cm.foldBottom(catRowH): continue
    # Out of view, but not the one being renamed: its field keeps the keyboard.
    if (row.y + catRowH < cats.y or row.y > cats.y + cats.h) and
        not (isLib and name == a.libRename): continue
    let i = a.libraryIndexOf(name)
    let x0 = row.x + 2 + nd.depth.float32 * LibraryTreeIndent
    if isLib and name == a.libRename:
      # F2: its name typed over; Enter or a click elsewhere keeps it, Escape doesn't.
      let ev = ui.textField("lib-rename", rect(x0 + 18, row.y + 1, row.x + row.w - x0 - 21, row.h - 2),
        a.libRenameText)
      if eeCommitted in ev: a.endLibRename()
      continue
    let clipped = cm.folded(k)
    if clipped: ui.sk.pushClipRect(catFold)
    let hov = ui.hover(row) and ui.hover(cats) and not overColEdge and
      (not clipped or ui.mouse.inside(catFold))
    let hidden = i >= 0 and a.cfg.libraries[i].hidden
    let picked = name == a.cfg.libraryShown and nd.folder == a.cfg.libraryFolder
    if picked: a.libPickedRect = row  # where the context menu key opens its menu
    if picked: ui.rect(row, colPressed)
    elif hov: ui.rect(row, colHover)
    # The arrow: a click on it expands or collapses, as a double-click on the row does.
    let arrow = rect(x0, row.y, 18, catRowH)
    let onArrow = nd.kids and ui.mouse.inside(arrow)
    if nd.kids:
      let open = if k == cm.at: cm.open elif nd.open: 1'f32 else: 0'f32
      ui.icon(foldArrow(open), vec2(x0 + 9, row.y + catRowH / 2),
        if onArrow and hov: colText else: colTextDim)
    let label = if name.len == 0: "All" elif isLib: name else: nd.folder.lastPathPart
    let fg = if picked: colAccent elif hidden: colTextDim else: colText
    let tx = x0 + 19
    ui.textIn(ui.ellipsize(label, row.x + row.w - tx - 4), rect(tx, row.y, row.x + row.w - tx - 2, catRowH), fg)
    if hov:
      onCat = true
      if onArrow: ui.tip(arrow, (if nd.open: "Collapse" else: "Expand") &
        (if a.libTrees.getOrDefault(name).children(nd.folder).anyIt(
          a.libTrees.getOrDefault(name).children(it).len > 0): ". Shift+click: with its subfolders" else: ""))
      elif not isLib and name.len > 0:
        ui.tip(row, nd.folder & ": " &
          countLabel(a.libTrees.getOrDefault(name).count.getOrDefault(nd.folder), "file") &
          ". Right-click to play it")
      elif i >= 0:
        let l = a.cfg.libraries[i]
        ui.tip(row, l.name & (if hidden: " (hidden)" else: "") & ": " &
          (if l.paths.len == 0: "no folders yet" else: ui.ellipsize(
            l.paths.mapIt(it.lastPathPart).join(", "), 400, FontSmall)) & ". Right-click to edit or hide")
      else: ui.tip(row, "Every library" & (if a.cfg.libraries.anyIt(it.hidden): " not hidden" else: ""))
      if ui.pressed():
        ui.consumeClick()
        if onArrow: catToggle = k
        else: catPick = k
      if nd.kids and not onArrow and w.buttonPressed[DoubleClick]: catToggle = k  # on the press or, on X11, its release
      if catToggle == k: catDeep = w.shiftDown
      if ui.released(MouseRight):
        a.libCtx = if isLib or name.len == 0: lcLibrary else: lcFolder
        a.libCtxName = name
        a.libCtxFolder = nd.folder
        a.ctxMenu = cmLibrary
        a.menus.openContext(ui.mouse)
    if clipped: ui.sk.popClipRect()
  if not a.libFoldTree.folding: a.libFoldTree.key = ""
  if catPick >= 0: a.libPick(nodes[catPick].lib, nodes[catPick].folder)
  if catToggle >= 0:
    let nd = nodes[catToggle]
    a.libSetExpanded(nd.lib, nd.folder, not nd.open, catDeep)
  ui.sk.popClipRect()
  if not onCat and ui.hover(cats) and not overColEdge and ui.released(MouseRight):
    a.libCtx = lcBlank
    a.ctxMenu = cmLibrary
    a.menus.openContext(ui.mouse)

  # The files: column headers as the playlist's (a click sorts, a drag moves
  # the column, its right edge resizes it, a double-click there fits it),
  # then the rows.
  let fx = cats.x + cats.w + 1
  let fw = body.x + body.w - fx
  let hdr = rect(fx, body.y, fw, PlaylistHeaderH)
  let list = rect(fx, hdr.y + hdr.h, fw, body.h - hdr.h)
  let rowH = PlaylistRowH
  # A folder opening or closing (Group by Folder): its files unfold under it.
  if a.libFoldFiles.key.len > 0 and not a.libFoldFiles.folding:
    let closed = not a.libFoldFiles.opening
    a.libFoldFiles.key = ""
    if closed: a.buildLibraryView()  # its rows go now
  let n = a.libView.len
  var fm = FoldMap(at: -1)
  if a.libFoldFiles.key.len > 0:
    for i, id in a.libView:
      if id < 0 and a.libGroups[-id - 1].label == a.libFoldFiles.key:
        var e = i
        while e + 1 < n and a.libView[e + 1] >= 0: inc e
        if e > i: fm = FoldMap(at: i, last: e, open: a.libFoldFiles.foldOpen)
        break
  let maxScroll = max(0'f32, fm.rowY(n, rowH) - list.h)
  let barW = if maxScroll > 0: LibraryBarW else: 0'f32
  let rows = rect(list.x, list.y, list.w - barW, list.h)
  let sortKey = try: parseEnum[PlaylistField](a.cfg.librarySort) except ValueError: pfName
  let cells = a.layoutCells(rect(hdr.x, hdr.y, hdr.w - barW, hdr.h), a.cfg.libraryColumns,
    a.cfg.libraryColumnWidths, a.cfg.libraryShowMillis and not a.libDurSeconds)
  let sized = a.cfg.libraryColumnWidths
  a.libCellsShown = cells
  let first = int(a.libScroll / rowH)
  let last = min(n, first + int(list.h / rowH) + 2) - 1
  let dragging = ui.activeId == "libcolumn"
  var edge = -1
  if not ui.hover(grip) and not overColEdge:
    for i, (cr, f) in cells:
      if ui.hover(rect(cr.x + cr.w - PlaylistColumnGrip, cr.y, PlaylistColumnGrip * 2, cr.h)): edge = i
  a.libOverEdge = a.libOverEdge or edge >= 0
  if edge >= 0 and w.buttonPressed[DoubleClick]:  # on the press or, on X11, its release
    ui.consumeClick()
    var shownIds: seq[int32]
    for i in first .. last:
      if a.libView[i] >= 0: shownIds.add a.libView[i]
    a.libFitColumn(cells, edge, shownIds, hdr.w - barW)
  elif edge >= 0 and ui.pressed():
    ui.consumeClick()
    # The last column's edge is the panel's while text columns fill it: it only fits.
    if edge < cells.high or not cells.anyIt(it[1].elastic):
      ui.activeId = "libwidth"
      a.libWidthFrom = startColumnDrag(sized, cells, edge, ui.mouse.x, hdr.w - barW)
  if ui.activeId == "libwidth":
    dragColumn(a.cfg.libraryColumnWidths, cells, a.libWidthFrom, ui.mouse.x)
    if ui.released() and a.libWidthFrom.moved: a.cfg.save()
  ui.rect(hdr, colPanelRaised)
  ui.sk.pushClipRect(hdr)
  for i, (cr, f) in cells:
    let label = PlaylistFields[f].label
    if dragging:
      if i == a.libColumnFrom.index: ui.rect(cr, colPressed)
    elif edge >= 0:
      if edge == i: ui.tip(cr, "Drag to resize the column. Double-click to fit it to the rows shown")
    elif ui.hover(cr) and not ui.hover(grip) and not overColEdge:
      ui.rect(cr, colHover)
      ui.tip(cr, &"Sort by {label} (again: the other way). Drag to move the column")
      if ui.pressed():
        ui.consumeClick()
        ui.activeId = "libcolumn"
        a.libColumnFrom = (i, ui.mouse.x, false)
    if i > 0: ui.rect(rect(cr.x, cr.y + 4, 1, cr.h - 8), colBorder)
    let sorted = f == sortKey
    # The sorted column shows which way, at its right end, its title left of it.
    let tr = if sorted: rect(cr.x, cr.y, max(0'f32, cr.w - 14), cr.h) else: cr
    a.playlistCell(f.columnTitle, tr, f, i == 0, if sorted: colText else: colTextDim, FontSmall)
    if sorted:
      ui.icon(if a.cfg.librarySortDescending: "chevdown16" else: "chevup16",
        vec2(cr.x + cr.w - 10, cr.y + cr.h / 2), colTextDim)
  if ui.activeId == "libcolumn":
    if abs(ui.mouse.x - a.libColumnFrom.x) >= PlaylistColumnDrag: a.libColumnFrom.moved = true
    # The gap the column would drop into: past every column whose middle it passed.
    let to = cells.countIt(ui.mouse.x > it[0].x + it[0].w / 2)
    if a.libColumnFrom.moved:
      let gap = if to < cells.len: cells[to][0].x else: cells[^1][0].x + cells[^1][0].w
      ui.rect(rect(clamp(gap - 1, hdr.x, hdr.x + hdr.w - 2), hdr.y, 2, hdr.h), colAccent)
    if ui.released():
      let from0 = a.libColumnFrom.index
      if from0 < cells.len:
        let f = cells[from0][1]
        if not a.libColumnFrom.moved:
          if sortKey == f: a.cfg.librarySortDescending = not a.cfg.librarySortDescending
          else: (a.cfg.librarySort, a.cfg.librarySortDescending) = ($f, false)
        else:
          moveColumn(a.cfg.libraryColumnOrder, a.cfg.libraryColumns, f,
            if to > from0: to - 1 else: to)  # the menu follows
        a.cfg.save()
  ui.sk.popClipRect()
  ui.rect(rect(hdr.x, hdr.y + hdr.h - 1, hdr.w, 1), colBorder)
  if ui.hover(hdr) and ui.released(MouseRight):
    a.libCtxColumn = cells[0][1]
    for (cr, f) in cells:
      if ui.hover(cr): a.libCtxColumn = f
    a.libCtx = lcHeader
    a.ctxMenu = cmLibrary
    a.menus.openContext(ui.mouse)

  a.libListRect = list
  ui.rect(list, colBackground)  # the rows as dark as the search field
  if n == 0:
    let msg =
      if a.cfg.libraries.len == 0: "No libraries. Right-click on the left to create one"
      elif not ix.active or ix.scanning: "Scanning..."
      elif a.cfg.librarySearch.strip.len > 0: "Nothing found"
      else: "No media found. Right-click a library to edit it"
    ui.textIn(ui.ellipsize(msg, list.w - 16, FontSmall), list, colTextDim, FontSmall, h = CenterAlign)
  if a.libReveal:
    let row = a.libCursorRow
    if row >= 0:
      let y = row.float32 * rowH
      # Grouped, the folder's header sticks to the top: the row goes under it.
      let top = if a.libGroups.len > 0: y - rowH else: y
      a.libScroll = clamp(a.libScroll, y + rowH - list.h, top)
    a.libReveal = false
  if ui.hover(list) and ui.scroll() != 0:
    a.libScroll += ui.wheelNotches * rowH * PlaylistWheelRows
    ui.scrollConsumed = true
  a.libScroll = clamp(a.libScroll, 0, maxScroll)
  if barW > 0:
    a.plainBar("libscroll", rect(rows.x + rows.w, list.y, barW, list.h), maxScroll,
      a.libScroll, a.libThumbFrom)
  ui.sk.pushClipRect(rows)
  let first2 = max(0, min(fm.rowAt(a.libScroll, rowH), n - 1))
  var visible: seq[int]
  let playing = if a.player.loaded: a.player.path else: ""
  var toggle = ""  # the folder header clicked
  var toggled = false
  var toggleDeep = false  # with Shift: its subfolders too
  var toggledRow = -1  # its row, when clicked stuck to the top
  # The header of the folder at the top, scrolled past: it sticks to the top
  # of the list, pushed up by the next folder's header as that comes.
  var pinned = Rect()
  var pinnedAt = -1
  if a.libGroups.len > 0 and n > 0:
    var h = min(first2, n - 1)
    while h >= 0 and a.libView[h] >= 0: dec h
    if h >= 0 and rows.y + fm.rowY(h, rowH) - a.libScroll < rows.y:
      var y = rows.y
      var nh = h + 1
      while nh < n and a.libView[nh] >= 0: inc nh
      if nh < n: y = min(y, rows.y + fm.rowY(nh, rowH) - a.libScroll - rowH)
      pinned = rect(rows.x, y, rows.w, rowH)
      pinnedAt = h
  let underPin = pinnedAt >= 0 and ui.mouse.inside(pinned)
  var crumbGo = ""  # the breadcrumb clicked: its folder
  proc groupHeader(row: Rect, i: int, hovH: bool) =
    ## A folder's header (Group by Folder): its path as breadcrumbs, the
    ## folder picked in the libraries' column lit; a click on one goes to
    ## its folder, elsewhere collapses or expands it.
    let g = a.libGroups[-a.libView[i] - 1]
    let shut = a.libGroupCollapsed(g.label)
    let bg = if hovH: colHover else: colPanel  # a shade over the rows' colBackground
    ui.rect(row, bg)
    let open = if i == fm.at: fm.open elif shut: 0'f32 else: 1'f32
    ui.icon(foldArrow(open), vec2(row.x + 12, row.y + rowH / 2), colTextDim)
    ui.icon("folder16", vec2(row.x + 30, row.y + rowH / 2), colTextDim)
    let count = $g.count
    let cw = ui.textSize(count, FontSmall).x + 12
    ui.textIn(count, rect(row.x + row.w - cw, row.y, cw - 8, rowH), colTextDisabled, FontSmall,
      h = RightAlign)
    # The crumbs: each pointed at its end, the next one's notch fitting it.
    # Too many for the room: the first ones go into a "…" crumb.
    const Pad = 6'f32
    const Gap = 2'f32
    let tipW = CrumbTip.float32
    let all = libCrumbs(g.label, g.dir)
    let room = row.x + row.w - cw - 4 - (row.x + 44) - tipW
    var skip = 0
    var shown: seq[tuple[name, folder: string, w: float32]]
    while true:
      shown.setLen 0
      if skip > 0: shown.add ("…", all[skip - 1].folder, 0'f32)
      for k in skip .. all.high: shown.add (all[k].name, all[k].folder, 0'f32)
      var total = 0'f32
      for k in 0 .. shown.high:
        shown[k].w = ceil(ui.textSize(shown[k].name, FontSmall).x + 2 * Pad + (if k > 0: tipW else: 0))
        total += shown[k].w + Gap
      if total <= room or skip >= all.high: break
      inc skip
    let cy = floor(row.y + (rowH - CrumbH.float32) / 2)
    var x = floor(row.x + 44)
    var spots: seq[(Rect, int)]
    for k, c in shown:
      let w = floor(min(c.w, max(0'f32, row.x + row.w - cw - 4 - tipW - x)))
      if w < 2 * Pad: break
      spots.add (rect(x, cy, w, CrumbH.float32), k)
      x += w + Gap
    var over = -1
    if hovH:
      for (r, k) in spots:
        if ui.mouse.inside(rect(r.x, r.y, r.w + tipW, r.h)): over = k
    var fills: seq[ColorRGBX]
    for (r, k) in spots:
      # "…" is lit for the folder picked among those it stands for.
      let cur = if skip > 0 and k == 0: toSeq(0 ..< skip).anyIt(a.libCrumbCurrent(all[it].folder))
                else: a.libCrumbCurrent(shown[k].folder)
      let fill = if cur: (if k == over: colCrumbCurrentHover else: colCrumbCurrent)
                 elif k == over: colCrumbHover else: colCrumb
      fills.add fill
      ui.rect(r, fill)
      if k > 0: ui.sk.drawImage("crumbtip", vec2(r.x, r.y), bg)  # the notch
      let tx = r.x + Pad + (if k > 0: tipW else: 0)
      let tw = r.x + r.w - tx - Pad + 4
      ui.textIn(ui.ellipsize(shown[k].name, tw, FontSmall), rect(tx, r.y, tw, r.h),
        if cur: colWhite elif k == over: colText else: colTextDim, FontSmall)
    # The pointed ends last, over the next crumb's notch.
    for j, (r, k) in spots: ui.sk.drawImage("crumbtip", vec2(r.x + r.w, r.y), fills[j])
    if hovH:
      if over >= 0:
        ui.tip(row, "Go to " & shown[over].folder)
      else:
        let sub = g.label & " / "
        ui.tip(row, g.label & ": " & countLabel(g.count, "file") &
          (if shut: ". Click to expand" else: ". Click to collapse") &
          (if a.libGroups.anyIt(it.label.startsWith(sub)): ", Shift+click with its subfolders" else: ""))
      if ui.pressed():
        ui.consumeClick()
        a.libFocused = true
        a.libArrows = true
        a.libCatKeys = false
        if a.ui.focusId == "lib-search": a.ui.focusId = ""
        if over >= 0: crumbGo = shown[over].folder
        else: (toggle, toggled, toggleDeep) = (g.label, true, w.shiftDown)  # after the loop: the rows it draws change
  # The files unfolding show as far as their folder is open.
  let fileFold = if fm.at < 0: Rect() else: rect(rows.x, rows.y + (fm.at + 1).float32 * rowH -
    a.libScroll, rows.w, fm.foldBottom(rowH) - (fm.at + 1).float32 * rowH)
  var i = first2 - 1
  while i + 1 < n:
    inc i
    let id = a.libView[i]
    let ry = fm.rowY(i, rowH)
    if fm.folded(i) and ry >= fm.foldBottom(rowH):
      i = fm.last  # past its edge: on to the rows after it
      continue
    if ry > a.libScroll + list.h: break
    let row = rect(rows.x, rows.y + ry - a.libScroll, rows.w, rowH)
    if id < 0:
      groupHeader(row, i, ui.hover(row) and ui.hover(list) and not overColEdge and edge < 0 and
        not ui.mouse.inside(a.libSuggestBox) and ui.activeId != "librow" and not underPin)
      continue
    visible.add id.int
    let f = ix.files[id].addr
    let clipped = fm.folded(i)
    if clipped: ui.sk.pushClipRect(fileFold)
    let hov = ui.hover(row) and ui.hover(list) and not overColEdge and edge < 0 and not underPin and
      (not clipped or ui.mouse.inside(fileFold)) and
      not ui.mouse.inside(a.libSuggestBox) and not (ui.activeId == "librow" and a.libDrag.moved)
    let sel = f.path in a.libSel
    if sel: ui.rect(row, colPressed)
    elif hov: ui.rect(row, colHover)
    if f.path == a.libCursor: a.libCursorRect = row  # where the context menu key opens its menu
    if a.libArrows and f.path == a.libCursor: ui.border(row, colAccent)  # where Up/Down go from
    let cur = f.path == playing
    if cur: ui.icon("play16", vec2(row.x + 14, row.y + rowH / 2), colAccent)
    let timed = a.hasRememberedTime(f.path, f.duration)  # opens where it was left off
    for j, (cr, fld) in cells:
      a.playlistCell(a.libCellText(f[], fld), rect(cr.x, row.y, cr.w, rowH), fld, j == 0,
        if cur: colAccent
        elif fld.cellFont == FontMain: (if timed: colRemembered else: colText)
        elif timed: colRememberedDim else: colTextDim, fld.cellFont)
    if hov:
      var facts = @[f.path]
      if f.title.len > 0:
        facts.add f.title & (if f.artist.len > 0: " - " & f.artist else: "")
      if f.width > 0: facts.add &"{f.width}×{f.height}"
      if f.bitrate > 0: facts.add fmtBitrate(f.bitrate)
      facts.add fmtBytes(f.size.float)
      ui.tip(row, facts.join("  ·  "))
    if hov and ui.pressed():
      ui.consumeClick()
      a.libFocused = true
      a.libArrows = true
      a.libCatKeys = false
      if a.ui.focusId == "lib-search": a.ui.focusId = ""
      if w.ctrl:
        if a.libSel.containsOrIncl(f.path): a.libSel.excl f.path
        a.libAnchor = f.path
        a.libCursor = f.path
      elif w.shiftDown: a.libSelectRow(i, true)
      elif not sel: a.libSelectRow(i)
      else: a.libCursor = f.path
      # A press on a selected row may drag the selection to the playlist (its
      # tabs taking it as rows from another playlist) or to the video frame.
      if f.path in a.libSel:
        ui.activeId = "librow"
        a.libDrag = (ui.mouse.y, false, i, not (w.ctrl or w.shiftDown) and sel)
        a.rowDragTab = 0
        a.rowDragPaths = a.libSelectedPaths
        a.rowDragOver = (0, 0.0)
    if hov and w.buttonPressed[DoubleClick]:
      a.libPlay(@[f.path])
    if hov and ui.pressed(MouseRight):
      a.libFocused = true
      if not sel: a.libSelectRow(i)
    if clipped: ui.sk.popClipRect()
  if pinnedAt >= 0:
    # Over the rows it covers, a line under it.
    let before = toggled
    groupHeader(pinned, pinnedAt, underPin and ui.hover(list) and not overColEdge and edge < 0 and
      not ui.mouse.inside(a.libSuggestBox) and ui.activeId != "librow")
    ui.rect(rect(pinned.x, pinned.y + rowH - 1, pinned.w, 1), colBorder)
    if toggled and not before: toggledRow = pinnedAt
  ui.sk.popClipRect()
  if crumbGo.len > 0: a.libGoToFolder(crumbGo)
  if toggled:
    a.libToggleGroup(toggle, toggleDeep)
    # Collapsed from the top: its header stays there, the next folder under it.
    if toggledRow >= 0: a.libScroll = toggledRow.float32 * rowH
  if ui.hover(list) and ui.released(MouseRight):
    a.libCtx = lcFiles
    a.ctxMenu = cmLibrary
    a.menus.openContext(ui.mouse)
  if ui.hover(list) and ui.pressed() and not ui.clickConsumed:
    a.libFocused = true
    a.libArrows = true
    a.libCatKeys = false
  # Rows dragged onto the playlist go in where they're dropped (above its rows
  # at the top, below them at the end; its tabs take them themselves, as rows
  # from another playlist). On the video frame they play, as a double-click
  # plays them.
  if ui.activeId == "librow":
    if (ui.mouse.y - a.libDrag.y).abs >= PlaylistRowDrag or not ui.mouse.inside(list):
      a.libDrag.moved = true
    let dragging = a.libDragging
    let pl = a.plListRect
    let overPl = dragging and ui.mouse.inside(a.plPanelRect) and not ui.mouse.inside(a.tabStrip)
    let overVideo = dragging and not overPl and ui.mouse.inside(a.videoClearRect)
    var gap = a.playlist.len
    if overPl and pl.w > 0 and ui.mouse.y < pl.y + pl.h:  # under the rows (its bottom line): the end
      gap = a.plGapAt(ui.mouse.y - pl.y + a.plScroll)
    if overPl or overVideo:
      ui.sk.pushLayer(PopupsLayer)
      if overVideo:
        let v = a.videoClearRect
        ui.border(v, colAccent, 2)
        let s = "Play " & countLabel(a.rowDragPaths.len, "file")
        let sz = ui.textSize(s) + vec2(24, 12)
        let bubble = rect(v.x + (v.w - sz.x) / 2, v.y + (v.h - sz.y) / 2, sz.x, sz.y)
        ui.rect(bubble, colPopup)
        ui.border(bubble, colAccent)
        ui.textIn(s, bubble, colText, h = CenterAlign)
      elif a.playlist.len == 0: ui.border(pl, colAccent)  # an empty list: anywhere in it
      elif pl.w > 0:
        let y = clamp(pl.y + a.plGapLine(gap).float32 * PlaylistRowH - a.plScroll - 1, pl.y, pl.y + pl.h - 2)
        ui.rect(rect(pl.x, y, pl.w, 2), colAccent)
      ui.sk.popLayer()
    if ui.released():
      if overPl: a.libAddToPlaylist(a.rowDragPaths, gap)
      elif overVideo: a.libPlay(a.rowDragPaths)
      elif not a.libDrag.moved and a.libDrag.reselect: a.libSelectRow(a.libDrag.row)
  a.libVisible = visible

  # The bottom line.
  let st = rect(r.x + 1, r.y + r.h - LibraryStatusH, r.w - 1, LibraryStatusH)
  ui.rect(rect(st.x, st.y, st.w, 1), colBorder)
  let (text, col, progress) = a.libraryStatus
  var textW = st.w - 16
  a.libBarSliding = false
  var barRight = st.x + st.w - 8
  if progress != LibNoBar:
    # Stops the scan (or the tag reading); Rescan starts it again.
    let scanning = ix.scanning
    let tipText = if scanning: "Stop scanning (Rescan starts it again)" else: "Stop reading tags (Rescan starts it again)"
    if ui.iconButton("lib-cancel", rect(st.x + st.w - 23, st.y + 1, 20, 20), "close16", tipText):
      ix.cancelScan()
    barRight = st.x + st.w - 28
    textW -= 20
    let eta = a.libTimeLeft(if scanning: 1 else: 2, progress)
    if progress >= 0 and st.w >= 220:
      # How far it is, and the time left, beside the bar (dropped when narrow).
      let pct = $int(clamp(progress, 0, 1) * 100) & "%"
      let pw = ui.textSize("100%", FontSmall).x
      let bw = clamp(st.w * 0.35, 60, 140) + 10  # the bar and its gap
      let right = barRight - bw
      ui.textIn(pct, rect(right - pw, st.y, pw, st.h), colTextDim, FontSmall, h = RightAlign)
      textW -= pw + 8
      if eta.len > 0:
        let ew = ui.textSize(eta, FontSmall).x
        if textW - ew - 8 - bw >= 90:
          ui.textIn(eta, rect(right - pw - 8 - ew, st.y, ew, st.h), colTextDim, FontSmall)
          textW -= ew + 8
  else:
    a.libEta.kind = 0
  if progress != LibNoBar and st.w >= 160:
    # How far the scan (or the tag reading) is, on the right; sliding back
    # and forth when that isn't known (a folder never walked before).
    let bw = clamp(st.w * 0.35, 60, 140)
    let bar = rect(barRight - bw, st.y + st.h / 2 - 3, bw, 6)
    textW -= bw + 10
    ui.rect(bar, colTrack)
    if progress < 0:
      let seg = bw * 0.3
      let t = now()
      let k = (1 - cos(t mod 1.6 / 1.6 * 2 * PI)) / 2
      ui.rect(rect(bar.x + (bw - seg) * k, bar.y, seg, bar.h), colAccent)
      a.libBarSliding = true
      a.libBarDrawn = t
    else:
      ui.rect(rect(bar.x, bar.y, bw * clamp(progress, 0, 1), bar.h), colAccent)
  # The selection on the left, what's listed (or the scan) on the right; short
  # of room, each keeps half, or what the other leaves of it.
  textW = max(0'f32, textW)
  let sel = a.libSelectionLine
  let gap = 16'f32
  let (selW, textW0) = (ui.textSize(sel, FontSmall).x, ui.textSize(text, FontSmall).x)
  var (sw, tw) = (selW, textW0)
  if selW + gap + textW0 > textW:
    sw = max(0'f32, min(selW, max((textW - gap) / 2, textW - gap - textW0)))
    tw = max(0'f32, textW - gap - sw)
  ui.textIn(ui.ellipsize(sel, sw, FontSmall), rect(st.x + 8, st.y, sw, st.h), colTextDim, FontSmall)
  ui.textIn(ui.ellipsize(text, tw, FontSmall), rect(st.x + 8 + textW - tw, st.y, tw, st.h), col,
    FontSmall, h = RightAlign)


proc seButton(ui: Ui, id: string, r: Rect, label, tip: string, enabled = true): bool =
  ## A small flat button with a label, as in the panels' headers.
  let hov = enabled and ui.hover(r)
  if hov and ui.pressed():
    ui.pressId = id
    ui.consumeClick()
  ui.rect(r, if hov and ui.down() and ui.pressId == id: colPressed
             elif hov: colHover else: colPanelRaised)
  ui.border(r, colBorder)
  ui.textIn(label, r, if enabled: colText else: colTextDisabled, FontSmall, h = CenterAlign)
  if tip.len > 0: ui.tip(r, tip)
  hov and ui.window.buttonReleased[MouseLeft] and ui.pressId == id

proc seCellText(a: App, l: SubLine, col: string): string =
  ## What a cell shows to be typed over: times as H:MM:SS.mmm, the text's
  ## line breaks as SeBreak.
  case col
  of "Start": editTime(l.start)
  of "End": editTime(l.stop)
  of "Duration": editTime(max(0.0, l.stop - l.start))
  of "Style": a.seDoc.style(l)
  of "Actor": a.seDoc.actor(l)
  else: l.text.replace("\n", SeBreak)

proc seApplyCell(a: App, l: var SubLine, col, buf: string): bool =
  ## buf typed in line l's cell col, into l. False when it doesn't read as
  ## one (a time not finished yet).
  case col
  of "Start", "End", "Duration":
    var t: float
    try: t = parseTime(buf)
    except ValueError: return false
    if col == "Start":
      l.start = t
      if l.stop < t: l.stop = t
    elif col == "End":
      l.stop = t
      if l.start > t: l.start = t
    else: l.stop = l.start + t
  of "Style": a.seDoc.setField(l, "Style", buf.strip)
  of "Actor": a.seDoc.setField(l, (if a.seDoc.fieldIndex("Name") >= 0: "Name" else: "Actor"), buf.strip)
  else: l.text = buf.replace(SeBreak, "\n")
  true

proc subEditorPanel(a: App, r: Rect) =
  ## The subtitle editor, Aegisub's way: a search bar, the selected line's
  ## times and text, and every line in a grid under them.
  let ui = a.ui
  a.seSelRect = Rect()  # set by the rows drawn below
  ui.rect(r, colPanel)
  ui.rect(rect(r.x, r.y, r.w, SeHeaderH), colPanelRaised)  # the header: lighter than the body
  ui.rect(rect(r.x, r.y + r.h - 1, r.w, 1), colBorder)
  # Dragging the bottom edge resizes the panel; the video frame takes the rest.
  let grip = rect(r.x, r.y + r.h - SeGripH, r.w, SeGripH)
  if ui.hover(grip) and ui.pressed():
    ui.activeId = "seresize"
    a.seResizeFrom = (ui.mouse.y, r.h)
    ui.consumeClick()
  if ui.activeId == "seresize":
    let (y0, h0) = a.seResizeFrom
    let below = (if a.fullscreen: 0'f32 else: a.menuBarHeight + a.bottomHeight +
      (if a.cfg.showRunLog: a.runLogHeight else: 0)) + MinWindow.y.float32 / 2
    a.cfg.subEditorHeight = clamp(h0 + ui.mouse.y - y0, SubEditorMinHeight,
      max(SubEditorMinHeight, ui.size.y - below))
  let ls = a.seDoc.lines
  if a.seSel >= ls.len: a.seSel = ls.high
  let sel = a.seSel
  let has = sel in 0 ..< ls.len
  let ass = a.seDoc.format == sfAss

  # Header: what's edited; New, Open..., Save, Save As... and Close on the right.
  let header = rect(r.x, r.y, r.w, SeHeaderH)
  if ui.iconButton("se-close", rect(r.x + r.w - 30, header.y + 2, 24, 24), "close16", a.closeTip(kaSubEditor)):
    a.setSubEditorShown(false)
    return
  var bx = r.x + r.w - 38
  proc headerButton(id, label, tip: string, w = 64'f32, enabled = true): bool =
    let b = rect(bx - w, header.y + 4, w, header.h - 8)
    bx -= w + 6
    ui.seButton(id, b, label, tip, enabled)
  let saveKey = a.cfg.keyText(kaSave)
  if headerButton("se-saveas", "Save As...", "Save the subtitles as another file (.srt, .ass, .vtt)", 74):
    a.seSaveAs()
  if headerButton("se-save", "Save", "Save the subtitles" & (if a.sePath.len > 0: " to " & a.sePath.extractFilename else: "") &
      (if saveKey.len > 0: " (" & saveKey & ")" else: ""), 52, a.seDirty or a.sePath.len == 0 and ls.len > 0):
    a.seSave()
  if headerButton("se-open", "Open...", "Edit a subtitle file (shown over the video)", 64):
    a.seConfirmDiscard("Open another file without saving them?", proc () =
      a.ask(dkOpenFile, "subopen", "Edit Subtitles", exts = @SeTextExtensions, filterName = "Subtitles"))
  if headerButton("se-new", "New", "Start new subtitles", 48):
    a.seConfirmDiscard("Start new subtitles without saving them?", proc () = a.seNew())
  # Tied to playback (lit): selecting a line seeks the video there.
  let tied = a.cfg.subEditorSeek
  if ui.iconButton("se-tie", rect(bx - 24, header.y + 2, 24, 24), "link16",
      if tied: "Tied to playback: selecting a line goes there (click to untie)"
      else: "Untied from playback: selecting a line leaves the video where it is (click to tie)",
      toggled = tied):
    a.setSubEditorSeek(not tied)
  bx -= 30
  ui.icon("subtitles16", vec2(r.x + 18, header.y + header.h / 2), colAccent)
  let name = if a.seName.len > 0: a.seName else: "New subtitles"
  let title = "Subtitle editor  —  " & name & "  (" & $a.seDoc.format & ", " &
    (if ls.len == 1: "1 line" else: $ls.len & " lines") & ")"
  let titleR = rect(r.x + 32, header.y, max(0'f32, bx - r.x - 32), header.h)
  let shown = ui.ellipsize(title, titleR.w - (if a.seDirty: 70 else: 0))
  ui.textIn(shown, titleR, colText)
  if a.seDirty:
    let tw = ui.textSize(shown).x
    ui.textIn("modified", rect(titleR.x + tw + 10, header.y, 70, header.h), colWarning, FontSmall)
  ui.rect(rect(r.x, header.y + header.h - 1, r.w, 1), colBorder)

  # The search bar: matches tinted in the grid; Enter, F3 and the arrows step
  # through them. Replace swaps them in the selected line, then goes on.
  let bar = rect(r.x, header.y + header.h, r.w, SeFindH)
  let hits = a.seHits
  block:
    let y = bar.y + 3
    var x = bar.x + r.w - 8
    proc rightButton(id, label, tip: string, w: float32, enabled = true): bool =
      x -= w
      result = ui.seButton(id, rect(x, y + 1, w, 22), label, tip, enabled)
      x -= 4
    let some = hits.len > 0
    if rightButton("se-replall", "Replace All", "Replace every match", 80, some): a.seReplaceAll()
    if rightButton("se-repl", "Replace", "Replace the matches in the selected line, then go to the next line with some (Enter in the Replace field)", 60, some):
      a.seReplaceOne()
    let fieldsW = max(0'f32, x - (bar.x + 26) - 24 * 2 - 30 - 4 - 8)
    let findW = clamp(fieldsW * 0.55, 60, 340)
    let replW = max(40'f32, fieldsW - findW - 8)
    x -= replW
    discard ui.textField("se-replace", rect(x, y, replW, 24), a.seReplace, "Replace with")
    x -= 8
    # Match case: Aa, lit while on.
    x -= 30
    let cb = rect(x, y, 30, 24)
    if ui.seButton("se-case", cb, "", "Match case: " & (if a.cfg.subFindCase: "on" else: "off")):
      a.cfg.subFindCase = not a.cfg.subFindCase
    ui.textIn("Aa", cb, if a.cfg.subFindCase: colAccent else: colTextDim, FontSmall, h = CenterAlign)
    if a.cfg.subFindCase: ui.border(cb, colAccent)
    x -= 4
    x -= 24
    if ui.iconButton("se-find-next", rect(x, y, 24, 24), "chevdown16", "Next match (Enter, F3)", enabled = some):
      a.seFindGo(1)
    x -= 26
    if ui.iconButton("se-find-prev", rect(x, y, 24, 24), "chevup16",
        "Previous match (Shift+Enter, Shift+F3)", enabled = some):
      a.seFindGo(-1)
    let hitAt = hits.find(sel)
    let count =
      if a.seFind.len == 0: ""
      elif not some: "No matches"
      elif hitAt >= 0: &"{hitAt + 1} of {hits.len}"
      else: &"{hits.len} found"
    let countW = if count.len > 0: ui.textSize(count, FontSmall).x + 12 else: 0'f32
    let fx = bar.x + 26
    let field = rect(fx, y, max(40'f32, min(findW, x - 4 - countW - fx)), 24)
    ui.icon("search16", vec2(bar.x + 14, bar.y + bar.h / 2), colTextDim)
    let ev = ui.textField("se-find", field, a.seFind, "Find in subtitles")
    if a.seFindKeep:  # Enter stepped: keep typing
      a.seFindKeep = false
      ui.focusId = "se-find"
    if eeChanged in ev: a.seFindGo(0)
    ui.textIn(count, rect(field.x + field.w, bar.y, countW, bar.h),
      if some: colTextDim else: colError, FontSmall, h = CenterAlign)
  ui.rect(rect(r.x, bar.y + bar.h - 1, r.w, 1), colBorder)

  # The grid: a row per line, and where they're edited. A click selects a
  # line and seeks there, a double-click edits the cell; the lines on screen
  # now are marked.
  let ls2 = a.seDoc.lines
  let cols = block:
    var c = @[("#", 46'f32, true), ("Start", 100'f32, false), ("End", 100'f32, false),
              ("Duration", 92'f32, false), ("CPS", 44'f32, true)]
    if ass:
      c.add ("Style", 110'f32, false)
      if ls2.anyIt(a.seDoc.actor(it).len > 0): c.add ("Actor", 90'f32, false)
    c.add ("Text", 0'f32, false)
    c
  let gh = rect(r.x, bar.y + bar.h, r.w, SeGridHeaderH)
  let list = rect(r.x, gh.y + gh.h, r.w, max(0'f32, r.y + r.h - SeGripH - gh.y - gh.h))
  let rowH = SeRowH
  let contentH = ls2.len.float32 * rowH
  let maxScroll = max(0'f32, contentH - list.h)
  let barW = if maxScroll > 0: RunLogBarW + 4 else: 0'f32
  let rows = rect(list.x, list.y, list.w - barW, list.h)
  ui.rect(list, colBackground)
  ui.rect(gh, colPanel)
  ui.rect(rect(gh.x, gh.y + gh.h - 1, gh.w, 1), colBorder)
  block:
    var x = gh.x + 6
    for (name, w, right) in cols:
      let cw = if w > 0: w else: max(0'f32, rows.x + rows.w - x - 6)
      ui.textIn(name, rect(x + 4, gh.y, cw - 8, gh.h), colTextDim, FontSmall,
        h = if right: RightAlign else: LeftAlign)
      x += cw
  if ls2.len == 0:
    let subs = if a.player.loaded and a.sePath.len == 0 and a.seKey.endsWith("|none"):
                 a.player.tracks.countIt(it.kind == "sub" and it.file != a.sePreview) else: 0
    let msg =
      if a.seNote.len > 0: a.seNote
      elif subs > 0:
        (if subs == 1: "The file has a subtitle track" else: &"The file has {subs} subtitle tracks") &
          ": pick one in Play > Subtitle Track to edit it, or Insert to start new ones."
      else: "No lines. Insert adds one at the video's time; Open... edits a subtitle file."
    ui.textIn(msg, list, if a.seNote.len > 0 and a.seExtract == nil: colWarning else: colTextDim,
      FontSmall, h = CenterAlign)
    a.seRows = list
    if ui.hover(list) and ui.released(MouseRight):
      a.ctxMenu = cmSubEditor
      a.menus.openContext(ui.mouse)
    return
  if ui.hover(list) and ui.scroll() != 0:
    a.seScroll = clamp(a.seScroll + ui.wheelNotches * rowH * 3, 0, maxScroll)
    ui.scrollConsumed = true
  if a.seReveal and has:
    a.seReveal = false
    let y = sel.float32 * rowH
    if y < a.seScroll: a.seScroll = y
    elif y + rowH > a.seScroll + list.h: a.seScroll = y + rowH - list.h
  # The scroll bar: drag the thumb, or click the track to jump there.
  let track = rect(list.x + list.w - RunLogBarW - 2, list.y + 2, RunLogBarW, max(0'f32, list.h - 4))
  if maxScroll > 0 and track.h > 0:
    let thumbH = max(24'f32, track.h * list.h / contentH).min(track.h)
    let span = track.h - thumbH
    if ui.hover(track) and ui.pressed():
      ui.consumeClick()
      var thumb = rect(track.x, track.y + span * a.seScroll / maxScroll, track.w, thumbH)
      if not ui.hover(thumb):
        a.seScroll = clamp((ui.mouse.y - track.y - thumbH / 2) / span * maxScroll, 0, maxScroll)
      ui.activeId = "sescroll"
      a.seThumbFrom = (ui.mouse.y, a.seScroll)
    if ui.activeId == "sescroll" and span > 0:
      let (y0, s0) = a.seThumbFrom
      a.seScroll = clamp(s0 + (ui.mouse.y - y0) / span * maxScroll, 0, maxScroll)
    a.seScroll = clamp(a.seScroll, 0, maxScroll)
    let thumb = rect(track.x, track.y + span * a.seScroll / maxScroll, track.w, thumbH)
    ui.rect(track, colTrack)
    ui.rect(thumb, if ui.activeId == "sescroll": colAccent
      elif ui.hover(thumb): colTextDim else: colTextDisabled)
  a.seScroll = clamp(a.seScroll, 0, maxScroll)
  a.seRows = rows

  let now = a.player.posNow - a.seDelay
  var editDrawn = false
  let editBefore = a.seEditLine  # not one a click starts below, drawn from the next frame on
  ui.sk.pushClipRect(rows)
  let first = max(0, int(a.seScroll / rowH))
  let last = min(ls2.len, first + int(list.h / rowH) + 2) - 1
  for i in first .. last:
    let row = rect(rows.x, rows.y + i.float32 * rowH - a.seScroll, rows.w, rowH)
    let l = ls2[i]
    let hov = ui.hover(row) and ui.hover(rows)
    if i == sel: ui.rect(row, colPressed)
    elif hov: ui.rect(row, colHover)
    elif hits.binarySearch(i) >= 0: ui.rect(row, colFindHit)
    if i == sel: a.seSelRect = row  # where the context menu key opens its menu
    if a.seFocused and ui.focusId.len == 0 and i == sel: ui.border(row, colAccent)  # where Up/Down go from
    let onNow = a.player.loaded and not l.comment and now >= l.start and now < l.stop
    if onNow: ui.rect(rect(row.x, row.y + 2, 3, rowH - 4), colAccent)
    # Overlapping lines show together; in ASS that's normal unless they share a style.
    let overlap = i > 0 and not l.comment and not ls2[i - 1].comment and l.start < ls2[i - 1].stop - 0.0005 and
      (not ass or a.seDoc.style(l) == a.seDoc.style(ls2[i - 1]))
    let dim = if l.comment: colTextDisabled else: colTextDim
    var x = row.x + 6
    var hovCol = ""
    for (name, w, right) in cols:
      let cw = if w > 0: w else: max(0'f32, row.x + row.w - x - 6)
      let cell = rect(x + 4, row.y, cw - 8, rowH)
      if hov and ui.mouse.x >= x and ui.mouse.x < x + cw: hovCol = name
      if i == a.seEditLine and name == a.seEditCol:
        # Being typed in: every change shows on the video as it's typed.
        editDrawn = true
        let ev = ui.textField("se-cell", rect(x + 1, row.y + 1, cw - 2, rowH - 2), a.seEditBuf,
          shiftEnter = if name == "Text": SeBreak else: "")
        if eeChanged in ev:
          var nl = a.seDoc.lines[i]
          if a.seApplyCell(nl, name, a.seEditBuf) and nl != a.seDoc.lines[i]:
            if not a.seEditSnapped:
              a.seSnap()
              a.seEditSnapped = true
            a.seDoc.lines[i] = nl
            a.seChanged()
        if eeCommitted in ev or ui.focusId != "se-cell" or a.seEditKey in ["up", "down"]:
          let (key, col) = (a.seEditKey, a.seEditCol)
          a.seEndEdit(cancel = key == "esc")
          # Tab goes on to the next cell, the arrows to the line above or below.
          if key in ["tab", "backtab"]:
            let ed = cols.filterIt(it[0] in SeEditCols).mapIt(it[0])
            let k = ed.find(col)
            if k >= 0: a.seEditCell(i, ed[(k + (if key == "tab": 1 else: ed.len - 1)) mod ed.len])
          elif key in ["up", "down"]:
            let j = i + (if key == "down": 1 else: -1)
            if j in 0 ..< a.seDoc.lines.len: a.seEditCell(j, col)
        x += cw
        continue
      case name
      of "#": ui.textIn($(i + 1), cell, if onNow: colAccent else: dim, FontSmall, h = RightAlign)
      of "Start":
        ui.textIn(editTime(l.start), cell, if overlap: colWarning else: dim, FontSmall)
        if overlap: ui.tip(cell, "Starts before the line above ends")
      of "End": ui.textIn(editTime(l.stop), cell,
        if l.stop < l.start: colError else: dim, FontSmall)
      of "Duration": ui.textIn(editTime(max(0.0, l.stop - l.start)), cell, dim, FontSmall)
      of "CPS":
        let c = a.seDoc.cps(l)
        ui.textIn($int(round(c)), cell, if l.comment: colTextDisabled elif c >= 20: colError
          elif c >= 15: colWarning else: colTextDim, FontSmall, h = RightAlign)
      of "Style": ui.textIn(ui.ellipsize(a.seDoc.style(l), cell.w, FontSmall), cell, dim, FontSmall)
      of "Actor": ui.textIn(ui.ellipsize(a.seDoc.actor(l), cell.w, FontSmall), cell, dim, FontSmall)
      else:
        let t = a.seDoc.plain(l.text).replace("\n", " " & SeBreak & " ")
        ui.textIn(ui.ellipsize(t, cell.w, FontSmall), cell,
          if l.comment: colTextDisabled else: colText, FontSmall)
      x += cw
    if hov and ui.pressed():
      ui.consumeClick()
      if ui.countClick("serow") >= 2 and i == sel:
        a.seEditCell(i, if hovCol in SeEditCols: hovCol else: "Text")
      else: a.seSelect(i)
    if hov and ui.released(MouseRight):
      if i != sel: a.seSelect(i, seek = false)
      a.ctxMenu = cmSubEditor
      a.menus.openContext(ui.mouse)
  ui.sk.popClipRect()
  # A cell being edited that went out of view (or away) keeps what was typed.
  if editBefore >= 0 and a.seEditLine == editBefore and not editDrawn:
    a.seEndEdit(cancel = false)
    if ui.focusId == "se-cell": ui.focusId = ""
  # Under the last row: the menu too.
  if ui.hover(rows) and ui.released(MouseRight) and ui.mouse.y >= rows.y + contentH - a.seScroll:
    a.ctxMenu = cmSubEditor
    a.menus.openContext(ui.mouse)

proc runLogPanel(a: App, r: Rect) =
  ## The Run menu's command lines and what they printed, newest at the bottom.
  let ui = a.ui
  ui.rect(r, colPanel)
  ui.rect(rect(r.x, r.y, r.w, RunLogHeaderH), colPanelRaised)  # the header: lighter than the body
  ui.rect(rect(r.x, r.y + r.h - 1, r.w, 1), colBorder)
  # Dragging the bottom edge resizes the panel; the video frame takes the rest.
  let grip = rect(r.x, r.y + r.h - RunLogGripH, r.w, RunLogGripH)
  if ui.hover(grip) and ui.pressed():
    ui.activeId = "rlresize"
    a.rlResizeFrom = (ui.mouse.y, r.h)
    ui.consumeClick()
  if ui.activeId == "rlresize":
    let (y0, h0) = a.rlResizeFrom
    let below = (if a.fullscreen: 0'f32 else: a.menuBarHeight + a.bottomHeight +
      (if a.cfg.showSubEditor: a.subEditorHeight else: 0)) + MinWindow.y.float32 / 2
    a.cfg.runLogHeight = clamp(h0 + ui.mouse.y - y0, RunLogMinHeight,
      max(RunLogMinHeight, ui.size.y - below))

  # One row per line: each run's heading, its output, then how it ended.
  var rows: seq[(string, ColorRGBX)]
  for i, e in a.runLog:
    if i > 0: rows.add ("", colText)
    rows.add (e.started.format("HH:mm:ss") & "  " & e.title & "  —  " & e.dir, colAccent)
    for line in e.output: rows.add (line, colText)
    if e.error.len > 0: rows.add (e.error, colError)
    elif e.running: rows.add ((if e.stopped: "Stopping…" else: "Running…"), colMarker)
    elif e.stopped: rows.add ("Stopped", colMarker)
    elif e.code == 0: rows.add ("Finished", colTextDim)
    else: rows.add (&"Failed (exit code {e.code})", colError)
  a.rlRows = rows.mapIt(it[0])

  let header = rect(r.x, r.y, r.w, RunLogHeaderH)
  let running = a.runLog.countIt(it.running)
  # Header buttons, right to left: Close, Copy all, Clear (finished runs), Stop (running ones).
  if ui.iconButton("rl-close", rect(r.x + r.w - 30, header.y + 2, 24, 24), "close16", a.closeTip(kaRunLog)):
    a.setRunLogShown(false)
  var bx = r.x + r.w - 38
  let headerButton = proc (label, tip: string): bool =
    let b = rect(bx - 60, header.y + 4, 60, header.h - 8)
    bx -= 66
    let hov = ui.hover(b)
    ui.rect(b, if hov: colHover else: colPanelRaised)
    ui.border(b, colBorder)
    ui.textIn(label, b, colText, FontSmall, h = CenterAlign)
    ui.tip(b, tip)
    if hov and ui.pressed():
      ui.consumeClick()
      return true
  if rows.len > 0 and headerButton("Copy all", "Copy the whole log to the clipboard"):
    setClipboardString(a.rlRows.join("\n"))
    a.osd("Copied the run log")
  if a.runLog.len > running and headerButton("Clear", "Remove the finished runs"):
    a.runLog.keepItIf(it.running)
    a.rlSelFrom = (0, 0)
    a.rlSelTo = (0, 0)
  if running > 0 and headerButton("Stop", "Stop the running command lines"):
    for e in a.runLog: e.stop()
  ui.icon("terminal16", vec2(r.x + 18, header.y + header.h / 2), colAccent)
  ui.textIn(if running > 0: &"Run log ({running} running)" else: "Run log",
    rect(r.x + 32, header.y, max(0'f32, bx - r.x - 32), header.h), colText)
  ui.rect(rect(r.x, header.y + header.h - 1, r.w, 1), colBorder)

  let list = rect(r.x, header.y + header.h, r.w, max(0'f32, r.h - header.h - RunLogGripH))
  if a.runLog.len == 0:
    ui.textIn("Nothing has run yet. Command lines run from the Run menu show their output here.",
      list, colTextDim, FontSmall, h = CenterAlign)
    return

  let rowH = RunLogRowH
  let pad = 6'f32
  let contentH = rows.len.float32 * rowH + 2 * pad
  let maxScroll = max(0'f32, contentH - list.h)
  if ui.hover(list) and ui.scroll() != 0:
    a.rlScroll += ui.wheelNotches * rowH * RunLogWheelRows
    a.rlScroll = clamp(a.rlScroll, 0, maxScroll)
    a.rlFollow = a.rlScroll >= maxScroll
    ui.scrollConsumed = true

  # Scroll bar: drag the thumb, or click the track to jump there.
  let track = rect(list.x + list.w - RunLogBarW - 2, list.y + 2, RunLogBarW, max(0'f32, list.h - 4))
  if maxScroll > 0 and track.h > 0:
    let thumbH = max(24'f32, track.h * list.h / contentH).min(track.h)
    let span = track.h - thumbH
    var thumb = rect(track.x, track.y + span * a.rlScroll / maxScroll, track.w, thumbH)
    if ui.hover(track) and ui.pressed():
      ui.consumeClick()
      if not ui.hover(thumb):
        # Center the thumb on the pointer, then keep dragging from there.
        a.rlScroll = clamp((ui.mouse.y - track.y - thumbH / 2) / span * maxScroll, 0, maxScroll)
      ui.activeId = "rlscroll"
      a.rlThumbFrom = (ui.mouse.y, a.rlScroll)
    if ui.activeId == "rlscroll":
      let (y0, s0) = a.rlThumbFrom
      if span > 0:
        a.rlScroll = clamp(s0 + (ui.mouse.y - y0) / span * maxScroll, 0, maxScroll)
      a.rlFollow = a.rlScroll >= maxScroll
    a.rlScroll = clamp(a.rlScroll, 0, maxScroll)
    thumb.y = track.y + span * a.rlScroll / maxScroll
    ui.rect(track, colTrack)
    ui.rect(thumb, if ui.activeId == "rlscroll": colAccent
      elif ui.hover(thumb): colTextDim else: colTextDisabled)
  if a.rlFollow: a.rlScroll = maxScroll
  a.rlScroll = clamp(a.rlScroll, 0, maxScroll)

  # Selecting text: drag over it (scrolling when the pointer leaves the
  # list), Shift+click extends, a double-click takes a word and a triple-click
  # the whole log. Ctrl+C copies it (handleKeys); a click elsewhere drops it.
  let textX = list.x + 12
  let textArea = rect(list.x, list.y, list.w - RunLogBarW - 4, list.h)
  proc hitAt(p: Vec2, nearest = true): (int, int) =
    ## (row, byte offset) of the character boundary nearest to p, or with
    ## nearest off, where the character under p starts.
    let i = int(floor((p.y - list.y - pad + a.rlScroll) / rowH))
    if i < 0: return (0, 0)
    if i >= rows.len: return (rows.len - 1, rows[^1][0].len)
    let s = rows[i][0]
    let x = p.x - textX
    var lo = 0  # longest prefix not wider than x
    var hi = s.len
    while lo < hi:
      let mid = (lo + hi + 1) div 2
      if ui.textSize(s[0 ..< mid], FontSmall).x <= x: lo = mid
      else: hi = mid - 1
    while lo > 0 and lo < s.len and (s[lo].ord and 0xC0) == 0x80: dec lo
    if nearest and lo < s.len:
      var j = lo + 1
      while j < s.len and (s[j].ord and 0xC0) == 0x80: inc j
      if x > (ui.textSize(s[0 ..< lo], FontSmall).x + ui.textSize(s[0 ..< j], FontSmall).x) / 2:
        lo = j
    (i, lo)
  if ui.window.buttonPressed[MouseLeft] and not ui.mouse.inside(list):
    a.rlSelTo = a.rlSelFrom
  if ui.hover(textArea) and ui.released(MouseRight):
    a.ctxMenu = cmRunLog
    a.menus.openContext(ui.mouse)
  if ui.hover(textArea) and ui.pressed():
    ui.consumeClick()
    ui.activeId = "rlselect"
    let p = hitAt(ui.mouse)
    let clicks = ui.countClick("rlselect")
    if clicks == 2:
      let (row, col) = hitAt(ui.mouse, false)
      let (w0, w1) = wordAround(rows[row][0].classes, col)
      (a.rlSelFrom, a.rlSelTo) = ((row, w0), (row, w1))
    elif clicks >= 3:
      (a.rlSelFrom, a.rlSelTo) = ((0, 0), (rows.len - 1, rows[^1][0].len))
    else:
      if not ui.window.shiftDown: a.rlSelFrom = p
      a.rlSelTo = p
  if ui.activeId == "rlselect" and ui.down() and ui.clickCount == 1:
    if ui.mouse.y < list.y or ui.mouse.y >= list.y + list.h:
      a.rlScroll = clamp(a.rlScroll + (if ui.mouse.y < list.y: -rowH else: rowH), 0, maxScroll)
      a.rlFollow = a.rlScroll >= maxScroll
      a.dirtyUntil = max(a.dirtyUntil, now() + 0.05)
    a.rlSelTo = hitAt(ui.mouse)
  var (selA, selB) = (a.rlSelFrom, a.rlSelTo)
  if selB < selA: swap(selA, selB)

  let textW = list.w - 24 - (if maxScroll > 0: RunLogBarW + 4 else: 0)
  ui.sk.pushClipRect(textArea)
  let first = max(0, int((a.rlScroll - pad) / rowH))
  let last = min(rows.len, first + int(list.h / rowH) + 2) - 1
  for i in first .. last:
    let y = list.y + pad + i.float32 * rowH - a.rlScroll
    let row = rows[i][0]
    if selA != selB and i >= selA[0] and i <= selB[0]:
      let x0 = if i == selA[0]: ui.textSize(row[0 ..< min(selA[1], row.len)], FontSmall).x else: 0
      let x1 = if i == selB[0]: ui.textSize(row[0 ..< min(selB[1], row.len)], FontSmall).x
               else: ui.textSize(row, FontSmall).x + 4  # the line break
      if x1 > x0: ui.rect(rect(textX + x0, y, x1 - x0, rowH), colAccentDim)
    ui.textIn(row, rect(textX, y, textW, rowH), rows[i][1], FontSmall)
  ui.sk.popClipRect()

proc dropFiles(a: App, dropped: seq[string]) =
  ## Dropped on the playlist: insert at the row boundary under the pointer and
  ## keep playing. Anywhere else: replace the playlist and play. Files, links
  ## (from a browser) and text holding them (a dragged selection) alike.
  let paths = dropped.mapIt(pathOrLink(it)).filterIt(it.len > 0)
  let list = a.plListRect
  # On a tab: the end of that playlist, shown; on +, a new one.
  if list.w > 0 and a.dropAt.inside(a.tabStrip):
    for i, tr in a.tabRects:
      if a.dropAt.inside(tr):
        a.showTab(i)
        a.addToPlaylist(paths)
        return
    if a.dropAt.inside(a.tabNew) and not a.editLocked:
      discard a.newPlaylist()
      a.addToPlaylist(paths)
    return
  if list.w > 0 and a.dropAt.inside(list):
    let at = a.plGapAt(a.dropAt.y - list.y + a.plScroll)
    a.addToPlaylist(paths, at)
  elif list.w > 0 and a.dropAt.inside(a.plPanelRect) and a.dropAt.y >= list.y + list.h:
    a.addToPlaylist(paths)  # on the bottom line, under the rows: the end
  elif paths.len == 1 and paths[0].isImageFile and not paths[0].contains("://") and
       fileExists(paths[0]) and a.dropAt.inside(a.videoRect) and a.quickCoverAllowed:
    a.setQuickCover(paths[0].absolutePath)  # on a file showing no picture: its cover
  else:
    a.openPaths(paths)

proc idleScreen(a: App, area: Rect) =
  if a.holding or a.thumbShown: return  # a frame is up (another quality opening)
  if a.qcBridge and a.qcTex != 0: return  # the quick cover's snapshot is
  let ui = a.ui
  let c = area.xy + area.wh / 2
  if a.chartShown:
    let t = now()
    a.chartT = a.chart.clock(a.player.timePos, a.player.speed, a.player.playing, a.player.jumps, t)
    a.chart.draw(ui, area, a.chartT, a.playingSide)
    a.chartDrawn = t
  elif a.chartHeld:
    a.chart.draw(ui, area, a.chartT, a.heldSide)  # the file before's, until the next one's
  elif a.avsShown and a.avs != nil and a.avs.hasFrame:
    discard  # the visualizer fills the frame (drawVideo)
  elif a.soundOnly:
    ui.icon("music96", c - vec2(0, 30), colAccentDim)
    let name = ui.ellipsize(a.player.path.fileTitle, area.w - 40)
    ui.textIn(name, rect(area.x, c.y + 30, area.w, 30), colTextDim, h = CenterAlign)
  elif (not a.player.loaded or a.player.stopped) and area.h > 140:
    ui.icon("crown96", c - vec2(0, 24), colAccentDim)
    ui.textIn(AppName, rect(area.x, c.y + 34, area.w, 30), colTextDim, FontTitle, h = CenterAlign)

proc ownOsdMsg(a: App, area: Rect) =
  ## The OSD message mpv can't show (ownOsd), top left of the frame.
  if not a.ownOsd or now() >= a.osdUntil or a.osdMsg.len == 0: return
  let ui = a.ui
  let sz = ui.textSize(a.osdMsg, FontTitle)
  let r = rect(area.x + 16, area.y + 16, sz.x + 20, sz.y + 10)
  ui.rect(r, rgbx(0, 0, 0, 170))
  ui.text(a.osdMsg, r.xy + vec2(10, 5), colText, FontTitle)

proc compactOutline(a: App, r: Rect) =
  ## Compact mode has no window frame: a faint 1 pixel line marks the
  ## window's edge, drawn over its content so it takes no room.
  if not a.cfg.compactMode or a.fullscreen or a.window.maximized: return
  a.ui.border(r, colOutline, 1 / a.sk.uiScale)

proc syncOutline(a: App, r: Rect) =
  ## Synchronized players are framed in their group's color: solid around the
  ## master, dashed around the others.
  if not a.synced: return
  let ui = a.ui
  let col = groupColor(a.syncMaster)
  let t = 1 / a.sk.uiScale  # one pixel at any UI scale
  if a.isSyncMaster:
    ui.border(r, col, t)
    return
  ui.dashedBorder(r, col, 14, 8, t)

# --- overlays ---------------------------------------------------------------

proc overlayFrame(a: App, title: string, size: Vec2): Rect =
  let ui = a.ui
  ui.rect(rect(vec2(0, 0), ui.size), colScrim)
  let r = rect(((ui.size - size) / 2).floor, size)
  ui.rect(rect(r.xy + vec2(4, 6), r.wh), colShadow)
  ui.rect(r, colPanel)
  ui.border(r, colBorder)
  ui.textIn(title, rect(r.x + 20, r.y + 12, r.w - 60, 30), colText, FontTitle)
  if ui.iconButton("ov-close", rect(r.x + r.w - 40, r.y + 10, 30, 30), "close20", "Close"):
    a.overlay = ovNone
  ui.rect(rect(r.x + 1, r.y + 50, r.w - 2, 1), colBorder)
  # A press on the scrim dismisses it, without reaching anything beneath.
  if (ui.pressed() or ui.pressed(MouseRight)) and not ui.mouse.inside(r):
    a.overlay = ovNone
    ui.consumeClick()
  r

proc beginDialogDraw(a: App, w: Window, sk: Silky, size: IVec2): bool =
  ## Starts drawing a dialog window's frame (after the main window's swap).
  ## On X11 it is drawn in the main window's buffer and put into the dialog
  ## by X, so it needs no GL buffers of its own (see xwin_x11's putPixelsOn).
  when defined(windows): w.beginDrawOn()
  else:
    sk.beginOffscreen(a.window.size, size, colPanel)
    true

proc dialogImage(size: IVec2): Image =
  ## The dialog frame just drawn (for screenshots).
  when defined(windows): readFramebuffer(size) else: offscreenImage(size)

proc endDialogDraw(a: App, w: Window, sk: Silky, size: IVec2) =
  ## Presents the dialog frame begun by beginDialogDraw.
  when defined(windows): w.endDrawOn(a.window)
  else:
    sk.endOffscreen()
    w.putPixels(size, offscreenPixels())

proc libStartDir(a: App, path: string): string =
  ## Where a file dialog for a library path starts: the path's folder once
  ## it was found there, else home (the dialog checks the folder it's
  ## given, which a silent share would hold up).
  let r = a.library.roots.getOrDefault(path.normPath)
  if path.len == 0 or r.state != rsReady: getHomeDir()
  elif r.isFile: path.normPath.parentDir
  else: path.normPath

proc libAskFolder(a: App, purpose, title: string) =
  a.ask(dkOpenDir, purpose, title, a.libStartDir(a.optionsDlg.libItemPath(a.cfg)))

proc libAskFiles(a: App, purpose, title: string) =
  let start = a.optionsDlg.libItemPath(a.cfg)
  let lib = a.optionsDlg.selectedLibrary(a.cfg)
  let exts = if lib >= 0: a.cfg.libraries[lib].libraryExts else: MediaExtensions
  let dir = a.libStartDir(start)
  a.ask(if purpose == "libchange": dkOpenFile else: dkOpenFiles, purpose, title, dir,
    exts = exts, filterName = "Media files")

proc libAskChange(a: App) =
  ## Change...: another folder, or another file, for the selected one.
  let path = a.optionsDlg.libItemPath(a.cfg)
  if path.len == 0: return
  if a.optionsDlg.libItemInfo(path).isFile: a.libAskFiles("libchange", "Change File")
  else: a.libAskFolder("libchange", "Change Folder")

proc buildOptMenu(a: App): MenuNode =
  ## Options > Libraries' menu on its folders and files (or under them).
  result = newMenuRoot()
  let d = a.optionsDlg
  if d.page == opWeb:
    # Media Cache's list: the link right-clicked, then the ones checked.
    let urls = d.webCtx
    if urls.len == 0: return
    result.item("Play", enabled = not a.editLocked, action = proc () = a.libPlay(urls))
    result.item("Add to Playlist", enabled = not a.editLocked, action = proc () =
      a.libAddToPlaylist(urls))
    result.sep()
    result.item("Open Containing Folder", action = proc () =
      var files: seq[string]
      for it in a.optionsDlg.web.items:
        if it.url in urls:
          for f in it.files:
            if fileExists(f): files.add f
      if files.len > 0: a.showInFolder(files) else: a.openFolder(saveDir()))
    return
  let lib = d.selectedLibrary(a.cfg)
  if lib < 0 or d.page != opLibraries: return
  let n = a.cfg.libraries[lib].paths.len
  let j = d.libItem
  if j in 0 ..< n:
    let move = proc (m: ItemMove) = a.optionsDlg.libMoveItem(a.cfg, m)
    result.item("Change...", "F2", action = proc () = a.libAskChange())
    result.sep()
    result.item("Move To Top", "Ctrl+Shift+Home", enabled = j > 0, action = bindAct(move, imTop))
    result.item("Move Up", "Ctrl+Shift+Up", enabled = j > 0, action = bindAct(move, imUp))
    result.item("Move Down", "Ctrl+Shift+Down", enabled = j < n - 1, action = bindAct(move, imDown))
    result.item("Move To Bottom", "Ctrl+Shift+End", enabled = j < n - 1, action = bindAct(move, imBottom))
    result.sep()
    result.item("Remove", "Delete", action = proc () = a.optionsDlg.libRemoveItem(a.cfg))
  else:
    result.item("Add Folder...", "Insert", action = proc () = a.libAskFolder("libaddfolder", "Add Folder"))
    result.item("Add Files...", action = proc () = a.libAskFiles("libaddfiles", "Add Files"))

proc openTypes(a: App) =
  ## Options > Libraries > Custom...: the selected library's types, in a
  ## window over Options.
  let lib = a.optionsDlg.selectedLibrary(a.cfg)
  if lib < 0: return
  a.optMenus.close()
  let l = a.cfg.libraries[lib]
  if a.typesDlg == nil: a.typesDlg = TypesDialog()
  if a.typesWin == nil:
    (a.typesWin, a.typesSk, a.typesUi) = a.newDialogWindow("Custom File Types", TypesSize,
      parent = a.optWin)
  var mimes = initTable[string, seq[string]]()
  for it in loadAssocItems(): mimes[it.ext] = it.mimes
  # Starting from the types the library lists now, whichever kind it is.
  a.typesDlg.open(lib, l.name, l.libraryExts, mimes)
  a.typesBefore = (l.kind, l.exts)
  a.typesUi.focusId = ""
  let size = a.px(TypesSize)
  let pos = a.optWin.framePos + (a.optWin.size - size) div 2
  a.typesWin.placeDialog(pos, size)
  a.typesWin.visible = true
  a.typesWin.activate()

proc closeTypes(a: App, ok: bool) =
  ## OK: the library lists the types checked, as Custom.
  let d = a.typesDlg
  if ok and d.library in 0 ..< a.cfg.libraries.len:
    a.cfg.libraries[d.library].kind = lkCustom
    a.cfg.libraries[d.library].exts = d.chosen
  a.typesUi.focusId = ""
  a.typesWin.visible = false
  if a.optWin != nil and a.optWin.visible: a.optWin.activate()

proc renderTypes(a: App, shot: string) =
  ## Draws the Custom File Types window; like the others, after the main
  ## window's swap.
  let w = a.typesWin
  if w == nil or not w.visible: return
  if a.overlay != ovOptions:
    w.visible = false
    return
  let ui = a.typesUi
  if w.closeRequested:
    w.closeRequested = false
    a.closeTypes(false)
    return
  let size = w.size
  if size.x <= 0 or size.y <= 0: return
  if not a.beginDialogDraw(w, a.typesSk, size): return
  ui.beginFrame()
  a.typesSk.beginUi(w, size)
  glViewport(0, 0, size.x, size.y)
  glClearColor(colPanel.r.float32 / 255, colPanel.g.float32 / 255,
    colPanel.b.float32 / 255, 1)
  glClear(GL_COLOR_BUFFER_BIT)
  let action = a.typesDlg.draw(ui, rect(vec2(0, 0), ui.size))
  ui.drawTooltip()
  a.typesSk.endUi()
  ui.endFrame()
  if shot.len > 0: dialogImage(size).writeFile(shot.changeFileExt("") & "-types.png")
  a.endDialogDraw(w, a.typesSk, size)
  case action
  of taOk: a.closeTypes(true)
  of taCancel: a.closeTypes(false)
  of taNone: discard

proc renderOptions(a: App, shot: string) =
  ## Draws the Options window. Like the menu popups, call after the main
  ## window's swap.
  if a.overlay != ovOptions: return
  let w = a.optWin
  let ui = a.optUi
  if w.closeRequested:  # its title bar's close button, Alt+F4
    w.closeRequested = false
    a.closeOptions(false)
    return
  a.applyUiScale()
  let size = w.size
  if size.x <= 0 or size.y <= 0: return
  # A text field being edited takes Escape itself; the Custom... window, over
  # it, takes everything.
  let typesUp = a.typesWin != nil and a.typesWin.visible
  let esc = w.buttonPressed[KeyEscape] and ui.focusId.len == 0 and not a.optionsDlg.searching and
    not typesUp and not a.optMenus.isOpen
  if not a.beginDialogDraw(w, a.optSk, size): return  # retried next frame
  ui.beginFrame()
  a.optSk.beginUi(w, size)
  glViewport(0, 0, size.x, size.y)
  glClearColor(colPanel.r.float32 / 255, colPanel.g.float32 / 255,
    colPanel.b.float32 / 255, 1)
  glClear(GL_COLOR_BUFFER_BIT)
  # The Media Cache page's list follows links being saved.
  if a.optionsDlg.page == opWeb and now() - a.webInfoAt > 2: a.refreshWebInfo()
  # Libraries: the paths are checked (and walked) to say which are missing.
  if a.optionsDlg.page == opLibraries: a.library.activate()
  if typesUp:
    if ui.pressed() or ui.pressed(MouseRight): a.typesWin.activate()
    ui.captured = true
  else: a.optMenus.captureInput(ui)
  let action = if typesUp: (discard a.optionsDlg.draw(ui, a.cfg, a.cfgBefore, rect(vec2(0, 0), ui.size)); oaNone)
               else: a.optionsDlg.draw(ui, a.cfg, a.cfgBefore, rect(vec2(0, 0), ui.size))
  ui.captured = false
  if not typesUp: a.optMenus.updatePopups(ui, newMenuRoot(), a.buildOptMenu())
  if not a.optMenus.isOpen: ui.drawTooltip()
  a.optSk.endUi()
  ui.endFrame()
  if shot.len > 0: dialogImage(size).writeFile(shot.changeFileExt("") & "-options.png")
  a.endDialogDraw(w, a.optSk, size)
  a.optMenus.renderPopups(ui, if shot.len == 0: nil else:
    proc (level: int, image: Image) =
      image.writeFile(shot.changeFileExt("") & &"-optmenu{level}.png"),
    main = a.window)
  case action
  of oaOk: a.closeOptions(true)
  of oaCancel: a.closeOptions(false)
  of oaNone:
    if esc: a.closeOptions(false)
  let req = a.optionsDlg.request
  a.optionsDlg.request = prNone
  case req
  of prNone: discard
  of prBrowseScreenshots:
    a.ask(dkOpenDir, "optshotdir", "Screenshot Folder", a.cfg.screenshotFolder)
  of prBrowseOpen:
    let d = a.cfg.openDir.expandPath
    a.ask(dkOpenDir, "optopendir", "Start Folder",
      if d.len > 0 and dirExists(d): d else: a.startDir)
  of prShowSettings: a.openFolder(configDir())
  of prDesktopKeys:
    if not a.globalKeys.configure(): a.osd("The desktop can't show its key settings")
  of prBrowseMkvpropedit:
    let f = findMkvpropedit(a.cfg.mkvpropedit)
    a.ask(dkOpenFile, "optmkvpe", "mkvpropedit", if f.len > 0: f.parentDir else: "",
      exts = (when defined(windows): @["exe"] else: @[]), filterName = "Programs")
  of prBrowseYtdlp:
    let f = findYtdlp(a.cfg.ytdlp)
    a.ask(dkOpenFile, "optytdlp", "yt-dlp", if f.len > 0: f.parentDir else: "",
      exts = (when defined(windows): @["exe"] else: @[]), filterName = "Programs")
  of prBrowseSoundFont:
    let f = a.cfg.soundFont.expandPath
    a.ask(dkOpenFile, "optsoundfont", "SoundFont",
      if f.len > 0 and fileExists(f): f.parentDir else: a.startDir,
      exts = @["sf2", "sf3"], filterName = "SoundFonts")
  of prLibAddFolder: a.libAskFolder("libaddfolder", "Add Folder")
  of prLibAddFiles: a.libAskFiles("libaddfiles", "Add Files")
  of prLibChange: a.libAskChange()
  of prLibCustom: a.openTypes()
  of prLibContext: a.optMenus.openContext(a.optionsDlg.ctxPos)
  of prWebContext: a.optMenus.openContext(a.optionsDlg.ctxPos)
  of prBrowseWeb:
    let d = a.cfg.webDir.expandPath
    a.ask(dkOpenDir, "optwebdir", "Media Cache Folder",
      if d.len > 0 and dirExists(d): d else: saveDir())
  of prOpenWebDir:  # the folder set in the field, applied or not
    let d = a.cfg.webDir.expandPath
    a.openFolder(if d.len > 0: d else: defaultSaveDir())
  of prClearWeb:
    a.dropSaved(toSeq(a.saved.keys))
    a.saved.removeStray(initDuration())
    a.linkInfos.clear()
    a.linkInfosChanged = true
    a.saveLinkInfos()
    a.optionsDlg.webPicked = @[]
    a.refreshWebInfo()
  of prDeleteWeb:
    a.dropSaved(a.optionsDlg.webPicked)
    a.optionsDlg.webPicked = @[]
    a.refreshWebInfo()
  if a.optionsDlg.assocApplied:
    a.optionsDlg.assocApplied = false
    # Let KDE's service cache notice the new defaults right away.
    if findExe("kbuildsycoca6").len > 0: a.spawn("kbuildsycoca6")

proc renDuration(a: App): float =
  if a.renPath == a.player.path: a.player.duration else: -1.0

proc renMoveTo(a: App, t: float) =
  ## The bookmark being edited moves to the frame nearest t.
  let t = a.snapToFrame(a.renPath, t)
  if t != a.renTime and a.moveBookmark(a.renPath, a.renTime, t):
    a.renTime = t
    a.previewBookmark()
  a.renTimeText = fmtTime(a.renTime, true, a.renDuration)

proc renderRename(a: App, shot: string) =
  ## Draws the Edit Bookmark window; Enter does what Save does, Escape what
  ## Cancel does. Leaving the Time field moves the bookmark there, onto the
  ## nearest frame, so the seek bar shows it right away; the wheel over it
  ## (Up/Down in it) moves it a frame. With Preview, playback follows it.
  if a.overlay != ovRename: return
  let w = a.renWin
  let ui = a.renUi
  if w.closeRequested:
    w.closeRequested = false
    a.closeRename()
    return
  let size = w.size
  if size.x <= 0 or size.y <= 0: return
  let enter = w.buttonPressed[KeyEnter] or w.buttonPressed[NumpadEnter]
  let esc = w.buttonPressed[KeyEscape]
  if not a.beginDialogDraw(w, a.renSk, size): return  # retried next frame
  ui.beginFrame()
  a.renSk.beginUi(w, size)
  glViewport(0, 0, size.x, size.y)
  glClearColor(colPanel.r.float32 / 255, colPanel.g.float32 / 255,
    colPanel.b.float32 / 255, 1)
  glClear(GL_COLOR_BUFFER_BIT)
  let W = ui.size.x
  let dur = a.renDuration
  proc commitTime() =
    ## The Time field was left without it seeing so.
    if esc: return  # Cancel puts it back anyway
    try: a.renMoveTo(parseTime(a.renTimeText))
    except ValueError: a.renTimeText = fmtTime(a.renTime, true, dur)
  # Switching to another window leaves the field too.
  if ui.focusId == "ren-time" and not w.focused:
    ui.focusId = ""
    commitTime()
  let wasTime = ui.focusId == "ren-time"
  ui.textIn("Name", rect(16, 10, W - 32, 22), colTextDim, FontSmall)
  discard ui.textField("ren-name", rect(16, 34, W - 32, 28), a.renText, a.renPlaceholder)
  # Clicking the Name field takes the focus before the Time field sees the click.
  if wasTime and ui.focusId != "ren-time": commitTime()
  ui.textIn("Time", rect(16, 72, W - 32, 22), colTextDim, FontSmall)
  # A frame a step; without video, a tenth of a second.
  let fps = a.frameRate(a.renPath)
  var t = a.renTime
  if ui.timeField("ren-time", rect(16, 96, W - 32, 28), a.renTimeText, t,
                  if fps > 0: 1 / fps else: 0.1, hi = (if dur > 0: dur else: Inf), dur = dur) and
     not esc:
    a.renMoveTo(t)
  if ui.checkbox("ren-preview", vec2(16, 139), "Preview", a.cfg.bookmarkPreview):
    a.cfg.save()
    a.previewBookmark()
  ui.tip(rect(16, 139, 90, 22), "Jump to the bookmark's time as it changes")
  let cancel = ui.textButton("ren-cancel", rect(W - 224, 136, 100, 28), "Cancel")
  let ok = ui.textButton("ren-ok", rect(W - 116, 136, 100, 28), "Save", primary = true)
  ui.drawTooltip()
  a.renSk.endUi()
  ui.endFrame()
  if shot.len > 0: dialogImage(size).writeFile(shot.changeFileExt("") & "-rename.png")
  a.endDialogDraw(w, a.renSk, size)
  if ok or enter:
    a.renameBookmark(a.renPath, a.renTime, a.renText.strip)
    a.closeRename(keep = true)
  elif esc or cancel:
    a.closeRename()

proc renderJumpTo(a: App, shot: string) =
  ## Draws the Jump To window: Enter does what Jump does, Escape what Cancel
  ## does. Up/Down in the Time field (the wheel over it) step it a frame.
  if a.overlay != ovJumpTo: return
  let w = a.jmpWin
  let ui = a.jmpUi
  if w.closeRequested:
    w.closeRequested = false
    a.closeJumpTo()
    return
  if not a.player.loaded:  # closed under it
    a.closeJumpTo()
    return
  let size = w.size
  if size.x <= 0 or size.y <= 0: return
  let enter = w.buttonPressed[KeyEnter] or w.buttonPressed[NumpadEnter]
  let esc = w.buttonPressed[KeyEscape]
  if not a.beginDialogDraw(w, a.jmpSk, size): return  # retried next frame
  ui.beginFrame()
  a.jmpSk.beginUi(w, size)
  glViewport(0, 0, size.x, size.y)
  glClearColor(colPanel.r.float32 / 255, colPanel.g.float32 / 255,
    colPanel.b.float32 / 255, 1)
  glClear(GL_COLOR_BUFFER_BIT)
  let W = ui.size.x
  let dur = a.player.duration
  ui.textIn("Time", rect(16, 10, W - 32, 22), colTextDim, FontSmall)
  let fr = rect(16, 34, W - 32, 28)
  let ev = ui.textField("jmp-time", fr, a.jmpText, "HH:MM:SS")
  if eeChanged in ev: a.jmpBad = false
  ui.tip(fr, "HH:MM:SS, MM:SS or seconds, each with an optional fraction")
  # A frame a step; without video, a tenth of a second.
  let fps = a.frameRate(a.player.path)
  let step = if fps > 0: 1 / fps else: 0.1
  var delta = 0.0
  if ui.focusId == "jmp-time":
    if w.buttonPressed[KeyUp]: delta = step
    if w.buttonPressed[KeyDown]: delta = -step
  elif ui.hover(fr) and ui.scroll() != 0:
    delta = if ui.scroll() < 0: step else: -step
    ui.scrollConsumed = true
  if delta != 0:
    var t = a.player.timePos
    try: t = parseTime(a.jmpText)
    except ValueError: discard
    t = clamp(t + delta, 0, if dur > 0: dur else: Inf)
    a.jmpText = fmtTime(t, true, dur)
    a.jmpBad = false
    if ui.focusId == "jmp-time":
      ui.selAnchor = 0
      ui.caret = a.jmpText.len
  if a.jmpBad:
    ui.textIn("Not a time", rect(16, 82, W - 248, 22), colError, FontSmall)
  let cancel = ui.textButton("jmp-cancel", rect(W - 224, 78, 100, 28), "Cancel")
  let ok = ui.textButton("jmp-ok", rect(W - 116, 78, 100, 28), "Jump", primary = true)
  ui.drawTooltip()
  a.jmpSk.endUi()
  ui.endFrame()
  if shot.len > 0: dialogImage(size).writeFile(shot.changeFileExt("") & "-jumpto.png")
  a.endDialogDraw(w, a.jmpSk, size)
  if ok or enter:
    if a.jumpTo(a.jmpText): a.closeJumpTo()
    else:
      a.jmpBad = true
      # Back in the field, to type it again.
      ui.focusId = "jmp-time"
      ui.focusFresh = true
  elif esc or cancel:
    a.closeJumpTo()

proc renderEmbed(a: App, shot: string) =
  ## Draws the Embed As MKV Chapters window: embed and keep the bookmarks,
  ## embed and clear them, or cancel. Enter keeps them.
  if a.overlay != ovEmbed: return
  let w = a.embWin
  let ui = a.embUi
  if w.closeRequested:
    w.closeRequested = false
    a.closeEmbed()
    return
  let size = w.size
  if size.x <= 0 or size.y <= 0: return
  let enter = w.buttonPressed[KeyEnter] or w.buttonPressed[NumpadEnter]
  let esc = w.buttonPressed[KeyEscape]
  if not a.beginDialogDraw(w, a.embSk, size): return  # retried next frame
  ui.beginFrame()
  a.embSk.beginUi(w, size)
  glViewport(0, 0, size.x, size.y)
  glClearColor(colPanel.r.float32 / 255, colPanel.g.float32 / 255,
    colPanel.b.float32 / 255, 1)
  glClear(GL_COLOR_BUFFER_BIT)
  let W = ui.size.x
  let H = ui.size.y
  let n = a.fileBookmarks.len
  let text = case a.embMode
    of emAsk:
      &"Write {n} bookmark" & (if n == 1: "" else: "s") & " into " &
        a.embPath.extractFilename & " as chapters? The file is changed in place; " &
        "the chapters it has are kept. Keep the bookmarks afterwards, or clear them?"
    of emInstall:
      "Embedding chapters needs MKVToolNix's mkvpropedit, which wasn't found. " &
        "Install it? Its latest release goes to " &
        (when defined(windows): shortPath(mkvManagedPath().parentDir) & "."
         else: shortPath(getDataDir() / "majestic-media-player" / "mkvtoolnix") &
           ", run through " & shortPath(mkvManagedPath()) & ".")
    of emBusy, emFailed: a.embMsg
  var y = 14'f32
  for line in ui.wrapText(text, W - 32, 5):
    ui.textIn(line, rect(16, y, W - 32, 22), colText)
    y += 22
  let j = a.mkvJob
  if a.embMode == emBusy and j.running:
    let r = rect(16, min(y + 10, H - 56), W - 32, 6)
    ui.rect(r, colTrack)
    if j.stage == mkDownload and j.progress >= 0:
      ui.rect(rect(r.x, r.y, r.w * clamp(j.progress / 100, 0, 1), r.h), colAccent)
  let bw = if a.embMode == emAsk: 130'f32 else: 100'f32
  let br = rect(W - 16 - bw, H - 44, bw, 28)
  var ok, clear, cancel = false
  case a.embMode
  of emAsk:
    ok = ui.textButton("emb-keep", br, "Keep Bookmarks", primary = true)
    clear = ui.textButton("emb-clear", rect(br.x - bw - 8, br.y, bw, br.h), "Clear Bookmarks")
    cancel = ui.textButton("emb-cancel", rect(br.x - 2 * (bw + 8), br.y, bw, br.h), "Cancel")
  of emInstall:
    ok = ui.textButton("emb-install", br, "Install", primary = true)
    cancel = ui.textButton("emb-cancel", rect(br.x - bw - 8, br.y, bw, br.h), "Cancel")
  of emBusy: cancel = ui.textButton("emb-hide", br, "Hide")
  of emFailed: cancel = ui.textButton("emb-close", br, "Close", primary = true)
  ui.drawTooltip()
  a.embSk.endUi()
  ui.endFrame()
  if shot.len > 0: dialogImage(size).writeFile(shot.changeFileExt("") & "-embed.png")
  a.endDialogDraw(w, a.embSk, size)
  if (ok or clear or enter) and a.embMode in {emAsk, emInstall}: a.embAnswer(true, clear)
  elif cancel or esc or (enter and a.embMode == emFailed): a.embAnswer(false)

proc renderConfirm(a: App, shot: string) =
  ## Draws the Yes/Cancel question window: Enter says Yes, Escape and its
  ## close button Cancel.
  if a.overlay != ovConfirm: return
  let w = a.cfmWin
  let ui = a.cfmUi
  if w.closeRequested:
    w.closeRequested = false
    a.confirmAnswer(false)
    return
  let size = w.size
  if size.x <= 0 or size.y <= 0: return
  let enter = w.buttonPressed[KeyEnter] or w.buttonPressed[NumpadEnter]
  let esc = w.buttonPressed[KeyEscape]
  if not a.beginDialogDraw(w, a.cfmSk, size): return  # retried next frame
  ui.beginFrame()
  a.cfmSk.beginUi(w, size)
  glViewport(0, 0, size.x, size.y)
  glClearColor(colPanel.r.float32 / 255, colPanel.g.float32 / 255,
    colPanel.b.float32 / 255, 1)
  glClear(GL_COLOR_BUFFER_BIT)
  let W = ui.size.x
  let H = ui.size.y
  for (s, x, y, dot) in confirmLayout(ui, a.cfmText, a.cfmQuestion, W).lines:
    if dot: ui.roundRect(rect(x - 12, y + 9, 5, 5), colText, 2.5)
    ui.textIn(s, rect(x, y, W - 16 - x, 22), colText)
  let bw = 100'f32
  let br = rect(W - 16 - bw, H - 44, bw, 28)
  let yes = ui.textButton("cfm-yes", br, "Yes", primary = true)
  let cancel = ui.textButton("cfm-cancel", rect(br.x - bw - 8, br.y, bw, br.h), "Cancel")
  ui.drawTooltip()
  a.cfmSk.endUi()
  ui.endFrame()
  if shot.len > 0: dialogImage(size).writeFile(shot.changeFileExt("") & "-confirm.png")
  a.endDialogDraw(w, a.cfmSk, size)
  if yes or enter: a.confirmAnswer(true)
  elif cancel or esc: a.confirmAnswer(false)

proc renderEqualizer(a: App, shot: string) =
  ## Draws the Equalizer window: its changes are heard as they are made,
  ## on or off (on only has the gains apply). Escape hides it, like its
  ## close button.
  let w = a.eqWin
  if w == nil or not w.visible: return
  let ui = a.eqUi
  if w.closeRequested or w.buttonPressed[KeyEscape]:
    w.closeRequested = false
    a.toggleEqualizer()
    return
  let size = w.size
  if size.x <= 0 or size.y <= 0: return
  if not a.beginDialogDraw(w, a.eqSk, size): return  # retried next frame
  ui.beginFrame()
  a.eqSk.beginUi(w, size)
  glViewport(0, 0, size.x, size.y)
  glClearColor(colPanel.r.float32 / 255, colPanel.g.float32 / 255,
    colPanel.b.float32 / 255, 1)
  glClear(GL_COLOR_BUFFER_BIT)
  let W = ui.size.x
  let H = ui.size.y
  let was = a.equalizer
  var (on, gains) = was
  discard ui.checkbox("eq-on", vec2(16, 12), "Enable Equalizer", on)
  var saved = a.eqSaved
  let saveX = 16 + 24 + ui.textSize("Enable Equalizer").x + 18
  let saveChanged = ui.checkbox("eq-save", vec2(saveX, 12), "Save for this media", saved,
    enabled = a.player.path.len > 0)
  ui.tip(rect(saveX, 12, 24 + ui.textSize("Save for this media").x, 22),
    "Reopening this media file brings these settings back")
  let normR = rect(W - 184, 10, 86, 26)
  if ui.textButton("eq-norm", normR, "Normalize"):
    # The highest band goes to 0 dB, the others with it by as much, so none
    # is above 0; what passes the bottom of the range stops there.
    let top = max(gains)
    for g in gains.mitems: g = clamp(g - top, a.eqMinGain, EqMaxGain)
  ui.tip(normR, "Move the highest band to 0 dB, and the others by as much")
  if ui.textButton("eq-reset", rect(W - 90, 10, 74, 26), "Reset"):
    gains = newSeq[float](EqFreqs.len)
  ui.rect(rect(0, 46, W, 1), colBorder)
  # The bands: their gains above, sliders, frequencies below; the dB scale
  # on the left.
  const ScaleW = 52'f32
  let lo = a.eqMinGain
  let (top, bottom) = (84'f32, H - 76)
  let x0 = 16 + ScaleW + 8
  let colW = (W - 16 - x0) / EqFreqs.len.float32
  let zeroY = top + (bottom - top) * float32(EqMaxGain / (EqMaxGain - lo))
  for (label, y) in [(&"+{EqMaxGain:g} dB", top), ("0 dB", zeroY), (&"{lo:g} dB", bottom)]:
    ui.textIn(label, rect(8, y - 10, ScaleW, 20), colTextDim, FontSmall, h = RightAlign)
  ui.rect(rect(16 + ScaleW, zeroY, W - 32 - ScaleW, 1), colBorder)
  # The arrow keys move the slider under the pointer, else the one with
  # keyboard focus.
  let pointed = ui.mouse.x >= x0 and ui.mouse.x < x0 + colW * EqFreqs.len.float32 and
    ui.mouse.y >= top - 8 and ui.mouse.y <= bottom + 8
  if pointed and ui.focusId.len == 0 and
     [KeyUp, KeyDown, KeyLeft, KeyRight, KeyHome, KeyEnd].anyIt(w.buttonPressed[it]):
    ui.navId = &"eq-band{int(floor((ui.mouse.x - x0) / colW))}"
  # Dragging from a slider across the others sets each one passed to the
  # pointer's height, as if drawn: the bands skipped by a fast move in
  # between, along the line from where it was. Near 0 it lands on 0, as
  # the sliders do, unless Shift is held.
  if ui.activeId.startsWith("eq-band") and ui.down():
    let j = clamp(int(floor((ui.mouse.x - x0) / colW)), 0, EqFreqs.high)
    var v = round(EqMaxGain - clamp((ui.mouse.y - top) / (bottom - top), 0, 1) * (EqMaxGain - lo))
    if not w.shiftDown and abs(ui.mouse.y - zeroY) <= 5: v = 0
    let (pj, pv) = if a.eqDragging: a.eqDragAt else: (j, v)
    for k in min(pj, j) .. max(pj, j):
      let t = if j == pj: 1.0 else: (k - pj) / (j - pj)
      gains[k] = round(pv + (v - pv) * t)
    (a.eqDragging, a.eqDragAt) = (true, (j, v))
    ui.activeId = &"eq-band{j}"
  else:
    a.eqDragging = false
  # A line per dB, fewer when they would crowd.
  var ticks = 1.0
  for t in [1.0, 2, 3, 6, 12]:
    ticks = t
    if (bottom - top) * float32(t / (EqMaxGain - lo)) >= 5: break
  proc dB(g: float): string = (if g == 0: "0" else: &"{g:+g}") & " dB"
  for i, f in EqFreqs:
    let x = x0 + colW * i.float32
    let g = gains[i]
    ui.textIn(if g == 0: "0" else: &"{g:+g}", rect(x, 56, colW, 20),
      if g == 0: colTextDim else: colText, FontSmall, h = CenterAlign)
    let id = &"eq-band{i}"
    let sr = rect(x, top, colW, bottom - top)
    if ui.vSlider(id, sr, gains[i], lo, EqMaxGain, 1, origin = 0,
                  fill = if on: colAccent else: colTextDisabled, ticks = ticks, snapTo = 0) and
       ui.activeId != id:
      (a.eqTipBand, a.eqTipUntil) = (i, now() + 1.0)
    if not (a.eqTipBand == i and now() < a.eqTipUntil):
      ui.tip(sr, dB(gains[i]))
    let name = if f >= 1000: &"{f / 1000:g}K" else: &"{f:g}"
    ui.textIn(name, rect(x, bottom + 12, colW, 20), colTextDim, FontSmall, h = CenterAlign)
  # The bottom of the sliders' range.
  ui.rect(rect(0, H - 46, W, 1), colBorder)
  let minW = ui.textSize("Minimum").x
  ui.textIn("Minimum", rect(16, H - 36, minW + 2, 26), colText)
  var minGain = lo
  if ui.numberField("eq-min", rect(16 + minW + 10, H - 36, 120, 26), minGain, 1, EqMinGainLimit, -1):
    a.cfg.equalizerMinGain = minGain
  ui.textIn("dB", rect(16 + minW + 138, H - 36, 30, 26), colTextDim)
  discard ui.tabNavigate()
  ui.drawTooltip()
  # A band moved by key or wheel: its value by its cap for a moment.
  if now() < a.eqTipUntil:
    let i = a.eqTipBand
    let text = dB(gains[i])
    let sz = ui.textSize(text, FontSmall) + vec2(14, 8)
    let ky = top + (bottom - top) * float32((EqMaxGain - gains[i]) / (EqMaxGain - lo))
    var p = vec2(x0 + colW * (i.float32 + 0.5) + 14, ky - sz.y / 2)
    if p.x + sz.x > W - 4: p.x = x0 + colW * (i.float32 + 0.5) - 14 - sz.x
    ui.sk.pushLayer(PopupsLayer)
    ui.rect(rect(p, sz), colPopup)
    ui.border(rect(p, sz), colBorder)
    ui.text(text, p + vec2(7, 4), colText, FontSmall)
    ui.sk.popLayer()
  a.eqSk.endUi()
  ui.endFrame()
  if shot.len > 0: dialogImage(size).writeFile(shot.changeFileExt("") & "-equalizer.png")
  a.endDialogDraw(w, a.eqSk, size)
  if saveChanged: a.rememberEqualizer(saved)
  elif (on, gains) != was: a.changeEqualizer(on, gains)

proc renderSyncProps(a: App, shot: string) =
  ## Draws Synchronize > Properties; its changes apply as they are made.
  if a.overlay != ovSync: return
  let w = a.syncWin
  let ui = a.syncUi
  if w.closeRequested:
    w.closeRequested = false
    a.closeSyncProps()
    return
  let size = w.size
  if size.x <= 0 or size.y <= 0: return
  let all = a.syncInstances
  if not a.beginDialogDraw(w, a.syncSk, size): return  # retried next frame
  ui.beginFrame()
  a.syncSk.beginUi(w, size)
  glViewport(0, 0, size.x, size.y)
  glClearColor(colPanel.r.float32 / 255, colPanel.g.float32 / 255,
    colPanel.b.float32 / 255, 1)
  glClear(GL_COLOR_BUFFER_BIT)
  let d = a.syncDlg
  let action = d.draw(ui, rect(vec2(0, 0), ui.size), all)
  ui.drawTooltip()
  a.syncSk.endUi()
  ui.endFrame()
  if shot.len > 0: dialogImage(size).writeFile(shot.changeFileExt("") & "-sync.png")
  a.endDialogDraw(w, a.syncSk, size)
  let sel = all.filterIt(it.pid == d.selected)
  case action
  of saNone: discard
  of saClose: a.closeSyncProps()
  of saMaster: a.setMasterOf(d.selected, d.newMaster)
  of saOffset:
    if sel.len > 0: a.setFollowOf(d.selected, d.newOffset, sel[0].loop)
  of saLoop:
    if sel.len > 0: a.setFollowOf(d.selected, sel[0].offset, d.newLoop)
  of saSeconds:
    a.cfg.syncOffsetSeconds = d.useSeconds
    a.cfg.save()

proc renderTagProps(a: App, shot: string) =
  ## Draws the playlist's Properties; OK and Apply write its edits.
  if a.overlay != ovTags: return
  let w = a.tagWin
  let ui = a.tagUi
  if w.closeRequested:
    w.closeRequested = false
    a.closeTagProps()
    return
  let size = w.size
  if size.x <= 0 or size.y <= 0: return
  if not a.beginDialogDraw(w, a.tagSk, size): return  # retried next frame
  ui.beginFrame()
  a.tagSk.beginUi(w, size)
  glViewport(0, 0, size.x, size.y)
  glClearColor(colPanel.r.float32 / 255, colPanel.g.float32 / 255,
    colPanel.b.float32 / 255, 1)
  glClear(GL_COLOR_BUFFER_BIT)
  let d = a.tagDlg
  let action = d.draw(ui, rect(vec2(0, 0), ui.size))
  ui.drawTooltip()
  a.tagSk.endUi()
  ui.endFrame()
  if shot.len > 0: dialogImage(size).writeFile(shot.changeFileExt("") & "-tags.png")
  a.endDialogDraw(w, a.tagSk, size)
  case action
  of taNone: discard
  of taCancel: a.closeTagProps()
  of taApply: discard a.applyTags()
  of taOk:
    if a.applyTags(): a.closeTagProps()
  of taPattern: a.rememberPattern(d.pattern)
  of taPrefs:
    (a.cfg.tagPatterns, a.cfg.tagColumnWidths) = (d.patterns, d.colWidths)
    a.cfg.save()

proc renderAvsList(a: App, shot: string) =
  ## Draws Visualizers...; its changes apply as they're made.
  let w = a.avsWin
  if w == nil or not w.visible or a.avs == nil: return
  let ui = a.avsUi
  if w.closeRequested:
    w.closeRequested = false
    a.closeAvsList()
    return
  let size = w.size
  if size.x <= 0 or size.y <= 0: return
  if not a.beginDialogDraw(w, a.avsSk, size): return  # retried next frame
  ui.beginFrame()
  a.avsSk.beginUi(w, size)
  glViewport(0, 0, size.x, size.y)
  glClearColor(colPanel.r.float32 / 255, colPanel.g.float32 / 255,
    colPanel.b.float32 / 255, 1)
  glClear(GL_COLOR_BUFFER_BIT)
  let d = a.avsDlg
  a.avsMenus.captureInput(ui)
  (d.beatThreshold, d.beatSensitivity) = (a.cfg.avsBeatThreshold, a.cfg.avsBeatSensitivity)  # Options may have changed them
  (d.cycle, d.cycleOrder, d.cyclePerSong, d.cycleSeconds, d.cycleFollow) = (a.cfg.avsCycle,
    a.cfg.avsCycleOrder, a.cfg.avsCyclePerSong, a.cfg.avsCycleSeconds,
    a.cfg.avsCycleFollow)  # and the menu Cycle Presets
  let action = d.draw(ui, rect(vec2(0, 0), ui.size), a.avs)
  if d.nudgeUntil > now(): a.dirtyUntil = max(a.dirtyUntil, d.nudgeUntil + 0.05)
  ui.captured = false
  a.avsMenus.updatePopups(ui, newMenuRoot(), a.buildAvsMenu())
  if not a.avsMenus.isOpen: ui.drawTooltip()
  a.avsSk.endUi()
  ui.endFrame()
  if shot.len > 0: dialogImage(size).writeFile(shot.changeFileExt("") & "-avs.png")
  a.endDialogDraw(w, a.avsSk, size)
  a.avsMenus.renderPopups(ui, if shot.len == 0: nil else:
    proc (level: int, image: Image) =
      image.writeFile(shot.changeFileExt("") & &"-avsmenu{level}.png"),
    main = a.window)
  case action
  of aaNone: discard
  of aaSelect: a.pickAvs(d.pick)
  of aaToggle: a.toggleAvs(d.toggled)
  of aaAdd: a.askAddAvs()
  of aaAddDir: a.askAddAvsDir()
  of aaRemove: a.removeAvs(d.sel)
  of aaContext: a.avsMenus.openContext(d.ctxPos)
  of aaPrefs:
    a.cfg.avsColumnWidths = d.colWidths
    (a.cfg.avsSort, a.cfg.avsSortDescending) = (d.sortKey, d.sortDesc)
    a.cfg.avsAddSubfolders = d.subfolders
    a.cfg.avsShowHidden = d.showHidden
    a.cfg.save()
  of aaRate:
    a.cfg.avsStarRatings = d.ratings
    a.cfg.save()
  of aaBeat:
    (a.cfg.avsBeatThreshold, a.cfg.avsBeatSensitivity) = (d.beatThreshold, d.beatSensitivity)
    a.cfg.save()
  of aaCycle:
    if d.cycle != a.cfg.avsCycle: a.setAvsCycle(d.cycle)
    (a.cfg.avsCycleOrder, a.cfg.avsCyclePerSong) = (d.cycleOrder, d.cyclePerSong)
    a.cfg.avsCycleFollow = d.cycleFollow
    a.cfg.avsCycleSeconds = clamp(d.cycleSeconds, CycleMinSeconds, CycleMaxSeconds)
    a.cfg.save()
  of aaClose: a.closeAvsList()

proc renderYtdlp(a: App, shot: string) =
  ## Draws the yt-dlp window: an install or update to agree to, or one going on.
  if a.overlay != ovYtdlp: return
  let w = a.ytWin
  let ui = a.ytUi
  if w.closeRequested:
    w.closeRequested = false
    a.closeYtdlp()
    return
  let size = w.size
  if size.x <= 0 or size.y <= 0: return
  let enter = w.buttonPressed[KeyEnter] or w.buttonPressed[NumpadEnter]
  let esc = w.buttonPressed[KeyEscape]
  if not a.beginDialogDraw(w, a.ytSk, size): return  # retried next frame
  ui.beginFrame()
  a.ytSk.beginUi(w, size)
  glViewport(0, 0, size.x, size.y)
  glClearColor(colPanel.r.float32 / 255, colPanel.g.float32 / 255,
    colPanel.b.float32 / 255, 1)
  glClear(GL_COLOR_BUFFER_BIT)
  let W = ui.size.x
  let H = ui.size.y
  let text = case a.ytMode
    of ymInstall:
      "Opening this link needs yt-dlp, which wasn't found on PATH. Install it? " &
        "Its standalone build goes to " & shortPath(managedPath()) &
        ", from where it keeps itself up to date (yt-dlp -U)."
    of ymUpdate:
      &"This link didn't open. A newer yt-dlp is out: {a.ytLatest} (you have " &
        &"{a.ytCurrent}). Update it now?"
    of ymBusy, ymFailed: a.ytMsg
  var y = 14'f32
  let j = a.ytJob
  let installing = a.ytMode == ymBusy and j.running and j.task == ytInstall
  for line in ui.wrapText(text, W - 32, if installing: 3 else: 5):
    ui.textIn(line, rect(16, y, W - 32, 22), colText)
    y += 22
  if a.ytMode == ymBusy and j.running:
    # Room under the bar for the install's sizes and speed.
    let r = rect(16, min(y + 10, H - (if installing: 82 else: 56)), W - 32, 6)
    ui.rect(r, colTrack)
    if j.progress >= 0: ui.rect(rect(r.x, r.y, r.w * clamp(j.progress / 100, 0, 1), r.h), colAccent)
    if j.task == ytInstall:
      # How much of how big a file, how fast; the percentage on the right.
      let tr = rect(16, r.y + 10, W - 32, 22)
      var info =
        if j.total > 0: fmtBytes(j.bytes.float) & " of " & fmtBytes(j.total.float)
        elif j.bytes > 0: fmtBytes(j.bytes.float)
        else: "Connecting..."
      if j.bytes > 0 and j.speed > 0: info.add " · " & fmtBytes(j.speed) & "/s"
      ui.textIn(info, tr, colTextDim)
      if j.progress >= 0: ui.textIn(&"{int(j.progress)}%", tr, colTextDim, h = RightAlign)
  let bw = 100'f32
  let br = rect(W - 16 - bw, H - 44, bw, 28)
  var ok, cancel = false
  case a.ytMode
  of ymInstall, ymUpdate:
    ok = ui.textButton("yt-ok", br, (if a.ytMode == ymInstall: "Install" else: "Update"),
      primary = true)
    cancel = ui.textButton("yt-cancel", rect(br.x - bw - 8, br.y, bw, br.h),
      if a.ytMode == ymInstall: "Cancel" else: "Not now")
  of ymBusy: cancel = ui.textButton("yt-hide", br, "Hide")
  of ymFailed: cancel = ui.textButton("yt-close", br, "Close", primary = true)
  ui.drawTooltip()
  a.ytSk.endUi()
  ui.endFrame()
  if shot.len > 0: dialogImage(size).writeFile(shot.changeFileExt("") & "-ytdlp.png")
  a.endDialogDraw(w, a.ytSk, size)
  if (ok or enter) and a.ytMode in {ymInstall, ymUpdate}: a.ytAnswer(true)
  elif cancel or esc or (enter and a.ytMode == ymFailed): a.ytAnswer(false)

proc renderUpdate(a: App, shot: string) =
  ## Draws the Check for Updates window: the check, an update to agree to
  ## (with its release notes), or getting it.
  if a.overlay != ovUpdate: return
  let w = a.upWin
  let ui = a.upUi
  if w.closeRequested:
    w.closeRequested = false
    a.closeUpdate()
    return
  let size = w.size
  if size.x <= 0 or size.y <= 0: return
  let enter = w.buttonPressed[KeyEnter] or w.buttonPressed[NumpadEnter]
  let esc = w.buttonPressed[KeyEscape]
  if not a.beginDialogDraw(w, a.upSk, size): return  # retried next frame
  ui.beginFrame()
  a.upSk.beginUi(w, size)
  glViewport(0, 0, size.x, size.y)
  glClearColor(colPanel.r.float32 / 255, colPanel.g.float32 / 255,
    colPanel.b.float32 / 255, 1)
  glClear(GL_COLOR_BUFFER_BIT)
  let W = ui.size.x
  let H = ui.size.y
  let j = a.upJob
  let version = if j != nil: j.version else: ""
  let text = case a.upMode
    of umChecking: "Looking up the latest release..."
    of umLatest: &"You have the latest version: {AppName} {AppVersion}."
    of umAsk:
      &"{AppName} {version} is out (you have {AppVersion}). Get it now? " &
        (when defined(windows): "" else: "It's built from its source, which takes a minute or two. ") &
        "Once it's ready the player restarts into it, playing what it was."
    of umBusy:
      if not j.running: ""
      else:
        case j.stage
        of upLatest: "Looking up the latest release..."
        of upDownload: &"Downloading {AppName} {version}..."
        of upExtract: &"Unpacking {AppName} {version}..."
        of upBuild: &"Building {AppName} {version}... " & j.lastLine
        of upInstall: &"Installing {AppName} {version}..."
    of umFailed: a.upMsg
  var y = 14'f32
  for line in ui.wrapText(text, W - 32, 4):
    ui.textIn(line, rect(16, y, W - 32, 22), colText)
    y += 22
  if a.upMode == umAsk and j.notes.len > 0:
    # Its release notes, as far as they fit: markdown's marks left out.
    y += 8
    for para in j.notes.splitLines:
      let l = para.strip(chars = {'#', ' ', '\t'})
      if l.len == 0: continue
      let room = int((H - 56 - y) / 20)
      if room <= 0: break
      for line in ui.wrapText(l, W - 32, room, FontSmall):
        ui.textIn(line, rect(16, y, W - 32, 20), colTextDim, FontSmall)
        y += 20
  if a.upMode == umBusy and j.running:
    let r = rect(16, H - 56, W - 32, 6)
    ui.rect(r, colTrack)
    if j.stage == upDownload and j.progress >= 0:
      ui.rect(rect(r.x, r.y, r.w * clamp(j.progress / 100, 0, 1), r.h), colAccent)
  let bw = 100'f32
  let br = rect(W - 16 - bw, H - 44, bw, 28)
  var ok, cancel = false
  case a.upMode
  of umAsk:
    ok = ui.textButton("up-ok", br, "Update", primary = true)
    cancel = ui.textButton("up-cancel", rect(br.x - bw - 8, br.y, bw, br.h), "Not now")
  of umChecking: cancel = ui.textButton("up-cancel", br, "Cancel")
  of umBusy:
    ok = ui.textButton("up-hide", br, "Hide", primary = true)
    cancel = ui.textButton("up-cancel", rect(br.x - bw - 8, br.y, bw, br.h), "Cancel")
  of umLatest, umFailed: ok = ui.textButton("up-close", br, "Close", primary = true)
  ui.drawTooltip()
  a.upSk.endUi()
  ui.endFrame()
  if shot.len > 0: dialogImage(size).writeFile(shot.changeFileExt("") & "-update.png")
  a.endDialogDraw(w, a.upSk, size)
  if a.upMode == umAsk and (ok or enter): a.upAnswer(true)
  elif cancel or (esc and a.upMode != umBusy): a.upAnswer(false)
  elif ok or esc or enter: a.closeUpdate()

proc renderCommands(a: App, shot: string) =
  ## Draws the Commands window window and carries out its buttons.
  if a.overlay != ovCommands: return
  let w = a.cmdWin
  let ui = a.cmdUi
  if w.closeRequested:
    w.closeRequested = false
    a.closeCommands()
    return
  let size = w.size
  if size.x <= 0 or size.y <= 0: return
  if not a.beginDialogDraw(w, a.cmdSk, size): return  # retried next frame
  ui.beginFrame()
  a.cmdSk.beginUi(w, size)
  glViewport(0, 0, size.x, size.y)
  glClearColor(colPanel.r.float32 / 255, colPanel.g.float32 / 255,
    colPanel.b.float32 / 255, 1)
  glClear(GL_COLOR_BUFFER_BIT)
  let path = if a.player.loaded: a.player.path else: ""
  let action = a.cmdDlg.draw(ui, rect(vec2(0, 0), ui.size), path)
  ui.drawTooltip()
  a.cmdSk.endUi()
  ui.endFrame()
  if shot.len > 0: dialogImage(size).writeFile(shot.changeFileExt("") & "-commands.png")
  a.endDialogDraw(w, a.cmdSk, size)
  let d = a.cmdDlg
  case action
  of caNone: discard
  of caCancel: a.closeCommands()
  of caApply, caOk:
    let (orig, c) = (d.origTitle, d.commandLine)
    a.editCommandLines(proc (cmds: var seq[CommandLine]) =
      let i = cmds.mapIt(it.title).find(orig)
      if orig.len > 0 and i >= 0: cmds[i] = c
      else: cmds.add c)
    if orig.len > 0: moveValues(orig, c.title)
    if action == caOk: a.closeCommands()
    else:
      # Keep editing, now as the saved entry.
      d.saved = a.commands
      d.origTitle = c.title
  of caDelete:
    let orig = d.origTitle
    a.editCommandLines(proc (cmds: var seq[CommandLine]) =
      cmds.keepItIf(it.title != orig))
    moveValues(orig, "")
    d.saved = a.commands
    d.load(a.latestCommandLine)

proc browsePickPath(a: App, i: int) =
  ## Save dialog for path row i of the Run window, starting at its path.
  let d = a.pickDlg
  if i < 0 or i >= d.rows.len: return
  var start = d.texts[i].strip
  if start.startsWith("~"): start = start.expandTilde
  if start.len == 0: start = a.runDir
  elif not start.isAbsolute: start = a.runDir / start
  a.ask(dkSaveFile, "pickpath", d.cmd.title & ": " & d.rows[i].name, start)

proc renderPick(a: App, shot: string) =
  ## Draws the Run window; Run executes the command line with the times and
  ## values chosen.
  if not a.pickOpen: return
  let w = a.pickWin
  let ui = a.pickUi
  if w.closeRequested:
    w.closeRequested = false
    a.closePick()
    return
  let size = w.size
  if size.x <= 0 or size.y <= 0: return
  let choices = a.timeChoices
  if a.pickDropped.len > 0:
    let d = a.pickDlg
    let (row, at) = d.dropTarget(rect(vec2(0, 0), ui.size), a.pickDropAt)
    d.addFiles(row, a.listablePaths(a.pickDropped.mapIt(pathOrLink(it))), at)
    a.pickDropped.setLen 0
    w.activate()
  if not a.beginDialogDraw(w, a.pickSk, size): return  # retried next frame
  ui.beginFrame()
  a.pickSk.beginUi(w, size)
  glViewport(0, 0, size.x, size.y)
  glClearColor(colPanel.r.float32 / 255, colPanel.g.float32 / 255,
    colPanel.b.float32 / 255, 1)
  glClear(GL_COLOR_BUFFER_BIT)
  let action = a.pickDlg.draw(ui, rect(vec2(0, 0), ui.size), choices,
    proc (path: string): ListedFile =
      # Probed in the background (probeNext), the list's first.
      if path notin a.mediaInfo: return
      let m = a.mediaInfo[path]
      (true, m.duration, m.shownW, m.shownH))
  if a.pickDlg.draggingFiles != a.pickGrabbing:
    a.pickGrabbing = a.pickDlg.draggingFiles
    w.cursor = Cursor(kind: if a.pickGrabbing: ClosedHandCursor else: ArrowCursor)
  ui.drawTooltip()
  a.pickSk.endUi()
  ui.endFrame()
  if shot.len > 0: dialogImage(size).writeFile(shot.changeFileExt("") & "-pick.png")
  a.endDialogDraw(w, a.pickSk, size)
  case action
  of paNone: discard
  of paCancel: a.closePick()
  of paDraw: a.beginRectDraw(a.pickDlg.drawRequest)
  of paBrowse: a.browsePickPath(a.pickDlg.browseRow)
  of paAddFiles:
    let d = a.pickDlg
    a.ask(dkOpenFiles, "pickfiles", d.cmd.title & ": " & d.rows[d.addRow].name,
      exts = @MediaExtensions, filterName = "Media files")
  of paRun:
    if a.dialog != nil and a.dialog.purpose == "pickpath": return  # its path is still to come
    let d = a.pickDlg
    # A file being made can't be one of those read: ffmpeg -y would write
    # over it while still reading it.
    for i, row in d.rows:
      if not row.isPath: continue
      var v = d.texts[i].strip
      if v.startsWith("~"): v = v.expandTilde
      if v.len == 0: continue
      let f = if v.isAbsolute: v else: a.runDir / v
      for j, other in d.rows:
        if not other.isList: continue
        for g in d.files[j]:
          var same = f.normalizedPath == g.normalizedPath
          if not same and f.fileExists:
            try: same = sameFile(f, g)
            except OSError: discard
          if same:
            d.error = "“" & row.name & "” is one of the files in “" & other.name & "”."
            return
    a.endRectDraw(true, refocus = false)
    var picks = a.extPicks
    var used = initTable[string, RunValue]()
    var plays = initTable[string, bool]()
    for i, row in d.rows:
      if row.isList:
        picks[row.name] = d.files[i].join("\n")
        used[row.name] = RunValue(value: picks[row.name])
        continue
      if row.kind == ckValue:
        picks[row.name] = d.texts[i]
        used[row.name] = RunValue(value: d.texts[i], crossed: d.crossed[i])
        if row.isPath:
          plays[row.name] = d.plays[i]
          used[row.name].play = d.plays[i]
          used[row.name].hasPlay = true
        continue
      if d.picks[i] < 0 or d.picks[i] >= choices.len: continue
      let ch = choices[d.picks[i]]
      if ch.time >= 0: picks[row.name] = fmtTime(ch.time, millis = true)
      used[row.name] = RunValue(which: ch.which, time: ch.time)
    d.cmd.rememberValues(used)
    a.closePick()
    a.execute(d.cmd, picks, plays)

proc propertiesOverlay(a: App) =
  ## Scrollable sections, two columns: field name and value.
  const
    RowH = 21'f32
    HeadH = 34'f32
    KeyW = 260'f32
    Pad = 24'f32
  let ui = a.ui
  var contentH = 0'f32
  for s in a.props: contentH += HeadH + s.rows.len.float32 * RowH
  let size = vec2(min(900'f32, ui.size.x - 40),
    min(64 + contentH + 8 + 56, ui.size.y - 40))
  let r = a.overlayFrame("Properties", size)
  let body = rect(r.x + 1, r.y + 52, r.w - 2, r.h - 52 - 51)
  a.propPageH = body.h
  let maxScroll = max(0'f32, contentH + 8 - body.h)
  if ui.hover(body) and ui.scroll() != 0:
    a.propScroll += ui.wheelNotches * RowH * RunLogWheelRows
    ui.scrollConsumed = true
  a.propScroll = clamp(a.propScroll, 0, maxScroll)

  # Scroll bar: drag the thumb, or click the track to jump there.
  let track = rect(r.x + r.w - RunLogBarW - 4, body.y + 2, RunLogBarW, max(0'f32, body.h - 4))
  if maxScroll > 0 and track.h > 0:
    let thumbH = max(24'f32, track.h * body.h / (contentH + 8)).min(track.h)
    let span = track.h - thumbH
    var thumb = rect(track.x, track.y + span * a.propScroll / maxScroll, track.w, thumbH)
    if ui.hover(track) and ui.pressed():
      ui.consumeClick()
      if not ui.hover(thumb):
        # Center the thumb on the pointer, then keep dragging from there.
        a.propScroll = clamp((ui.mouse.y - track.y - thumbH / 2) / span * maxScroll, 0, maxScroll)
      ui.activeId = "propscroll"
      a.propThumbFrom = (ui.mouse.y, a.propScroll)
    if ui.activeId == "propscroll" and span > 0:
      let (y0, s0) = a.propThumbFrom
      a.propScroll = clamp(s0 + (ui.mouse.y - y0) / span * maxScroll, 0, maxScroll)
    thumb.y = track.y + span * a.propScroll / maxScroll
    ui.rect(track, colTrack)
    ui.rect(thumb, if ui.activeId == "propscroll": colAccent
      elif ui.hover(thumb): colTextDim else: colTextDisabled)

  ui.sk.pushClipRect(body)
  let outerClip = ui.hitClip
  ui.hitClip = body
  let x = r.x + Pad
  let valW = r.w - Pad * 2 - KeyW - 12 - RunLogBarW
  var y = body.y + 4 - a.propScroll
  for s in a.props:
    if y + HeadH > body.y and y < body.y + body.h:
      ui.textIn(s.title, rect(x, y + 4, r.w - Pad * 2, 24), colAccent)
      ui.rect(rect(x, y + 29, r.w - Pad * 2, 1), colBorder)
    y += HeadH
    for (k, v) in s.rows:
      if y + RowH > body.y and y < body.y + body.h:
        ui.textIn(ui.ellipsize(k, KeyW - 8, FontSmall), rect(x, y, KeyW, RowH), colTextDim, FontSmall)
        let shown = ui.ellipsize(v, valW, FontSmall)
        let vr = rect(x + KeyW, y, valW, RowH)
        ui.textIn(shown, vr, colText, FontSmall)
        if shown != v: ui.tip(vr, v)
      y += RowH
  ui.hitClip = outerClip
  ui.sk.popClipRect()
  ui.rect(rect(r.x + 1, r.y + r.h - 50, r.w - 2, 1), colBorder)
  let by = r.y + r.h - 40
  if ui.textButton("prop-copy", rect(r.x + Pad, by, 150, 30), "Copy to Clipboard"):
    setClipboardString(a.props.toText)
    a.osd("Properties copied")
  if ui.textButton("prop-close", rect(r.x + r.w - 116, by, 92, 30), "Close", primary = true):
    a.overlay = ovNone
  ui.drawTooltip()

type ShortcutGroup = tuple[title: string, rows: seq[(string, string)]]

proc keysText(a: App, acts: openArray[KeyAction], whenDefault = ""): string =
  ## Keys of the commands on one row, "Up / Down"; whenDefault replaces them
  ## while they're all on their default keys ("0 ... 9"). Commands without a
  ## key are left out.
  if whenDefault.len > 0 and acts.allIt(a.cfg.isDefault(it)): return whenDefault
  acts.mapIt(a.cfg.keysText(it)).filterIt(it.len > 0).join(" / ")

proc shortcutColumns(a: App): array[2, seq[ShortcutGroup]] =
  ## The F1 window's rows, with the keys set in Options > Player > Keys.
  ## Rows whose commands have no key are left out.
  proc keyRows(a: App, title: string,
               rows: openArray[(string, seq[KeyAction], string)]): ShortcutGroup =
    result.title = title
    for (label, acts, whenDefault) in rows:
      let keys = a.keysText(acts, whenDefault)
      if keys.len > 0: result.rows.add (label, keys)
  result[0] = @[
    a.keyRows("File", [
      ("Open file", @[kaOpenFile], ""), ("Load subtitle file", @[kaLoadSubtitle], ""),
      ("Load audio file", @[kaLoadAudio], ""),
      ("Open from clipboard", @[kaOpenClipboard], ""),
      ("Paste a picture as the quick cover (music, video track off)", @[kaOpenClipboard], ""),
      ("Copy to clipboard", @[kaCopyClipboard], ""),
      ("Copy YouTube link at current time", @[kaCopyTimeLink], ""), ("Close", @[kaClose], ""),
      ("Save", @[kaSave], ""), ("Save screenshot", @[kaScreenshot], ""), ("Properties", @[kaProperties], ""),
      ("Exit", @[kaExit], "")]),
    a.keyRows("Playback", [
      ("Play / Pause", @[kaPlayPause], ""), ("Stop", @[kaStop], ""),
      ("Frame (sound only: samples) forward / back", @[kaFrameForward, kaFrameBack], ""),
      ("Fast-forward / slow down", @[kaFaster, kaSlower], "Shift+. / Shift+,"),
      ("Jump to a time", @[kaJumpTo], ""),
      ("Repeat forever", @[kaRepeatForever], ""),
      ("Repeat ping-pong", @[kaRepeatPingPong], ""),
      ("Volume up / down", @[kaVolumeUp, kaVolumeDown], ""), ("Mute", @[kaMute], ""),
      ("Next / previous audio track", @[kaNextAudio, kaPrevAudio], ""),
      ("Next / previous subtitle track", @[kaNextSub, kaPrevSub], "")]),
    a.keyRows("Navigate", [
      ("Jump forward / back", @[kaJumpForward, kaJumpBack], ""),
      ("Go to beginning", @[kaGoBeginning], ""),
      ("Go to last frame", @[kaGoEnd], ""),
      ("Jump to 10% ... 90%", @SeekActions, "1 ... 9"),
      ("Next / previous chapter", @[kaNextChapter, kaPrevChapter], ""),
      ("Next / previous file", @[kaNextFile, kaPrevFile],
        "Page Down / Page Up, Media Next / Media Previous"),
      ("Add bookmark", @[kaAddBookmark], ""),
      ("Remove bookmark at current frame / selected playlist item", @[kaRemoveFromPlaylist], "")]),
    a.keyRows("Subtitles", [
      ("Align (numpad as a 3x3 grid)",
        @[kaSubBottomLeft, kaSubBottom, kaSubBottomRight, kaSubLeft, kaSubCenter, kaSubRight,
          kaSubTopLeft, kaSubTop, kaSubTopRight], "Shift+Numpad 1 ... 9"),
      ("Move", @SubMoveActions, "Shift+Arrows"),
      ("Bigger / smaller", @[kaSubBigger, kaSubSmaller], "Shift+Numpad + / -"),
      ("Show earlier / later (delay)", @[kaSubEarlier, kaSubLater], "- / =")]),
    ("Text fields", @[
      ("Next / previous word", "Ctrl+Right / Ctrl+Left"),
      ("Select next / previous word", "Ctrl+Shift+Right / Left"),
      ("Timestamp: a frame later / earlier", "Up / Down")]),
    ("Drawing a rectangle (Run window)", @[
      ("Confirm / cancel", "Enter / Esc"),
      ("Move by one pixel", "Arrows")]),
    ("Run log", @[("Copy selected text", "Ctrl+C")]),
    ("Playlist (after clicking it or Tab)", @[
      ("Keyboard to the next / previous column or list shown", "Tab / Shift+Tab"),
      ("Side column: show the previous / next playlist", "Up / Down"),
      ("Side column: show the first / last playlist", "Home / End"),
      ("Side column: on to the playlist's entries", "Enter"),
      ("Select previous / next entry", "Up / Down"),
      ("Play the selected entry", "Enter"),
      ("Properties (tags) of the selected entries", "Shift+Enter"),
      ("Jump to the entry whose name begins with what's typed", "Type"),
      ("Side column: jump to the playlist typed", "Type"),
      ("The selection's menu (side column: the playlist's)", "Menu"),
      ("Give the keys back to their commands (letters, arrows...)", "Esc"),
      ("Select all entries", "Ctrl+A"),
      ("Duplicate selected entries", "Ctrl+D"),
      ("Move selected entries up / down", "Ctrl+Shift+Up / Down"),
      ("Move selected entries to top / bottom", "Ctrl+Shift+Home / End")]),
    a.keyRows("Playlists", [
      ("New playlist", @[kaNewPlaylist], ""), ("Close playlist", @[kaClosePlaylist], ""),
      ("Restore closed playlist", @[kaRestorePlaylist], ""),
      ("Rename playlist", @[kaRenamePlaylist], ""),
      ("Next / previous playlist", @[kaNextPlaylist, kaPrevPlaylist], ""),
      ("Show playing playlist", @[kaShowPlaying], ""),
      ("Undo / redo playlist change", @[kaUndoPlaylist, kaRedoPlaylist], "Ctrl+Z / Ctrl+Y"),
      ("Add / remove selection in playback queue", @[kaQueue, kaUnqueue], ""),
      ("Add clipboard to playlist", @[kaAddClipboardPlaylist], "")]),
    ("Playlist search", @[
      ("Next / previous match", "Enter / Shift+Enter"),
      ("Next / previous match (also after clicking a row)", "F3 / Shift+F3"),
      ("Previous / next match (typing in the search)", "Up / Down"),
      ("Close the search", "Esc")]),
    ("Visualizers window", @[
      ("Highlight and play the next / previous preset", "Down / Up"),
      ("Turn the highlighted presets on / off", "Space"),
      ("Remove the highlighted presets from the list", "Delete"),
      ("Highlight every preset", "Ctrl+A"),
      ("Highlight several / a range", "Ctrl+Click / Shift+Click"),
      ("Search by name, author, file name or rating", "Ctrl+F"),
      ("Search: go to the presets found", "Enter / Down"),
      ("Clear the search, then close the window", "Esc")]),
    ("Library (after clicking it or Tab)", @[
      ("Keyboard to the next / previous column or list shown", "Tab / Shift+Tab"),
      ("Libraries' column: pick the previous / next library or folder", "Up / Down"),
      ("Libraries' column: pick All / the last row", "Home / End"),
      ("Libraries' column: expand (again: first folder) / collapse (again: up a level)", "Right / Left"),
      ("Libraries' column: on to the files picked", "Enter"),
      ("Libraries' column: rename the library picked (Enter keeps, Esc doesn't)", "F2"),
      ("Select previous / next file", "Up / Down"),
      ("Select a page up / down, first / last file", "Page Up / Page Down, Home / End"),
      ("Extend the selection", "Shift+Up / Down"),
      ("Play the selected files", "Enter"),
      ("Play the selected files in a new player", "Shift+Enter"),
      ("Select all files", "Ctrl+A"),
      ("Search the libraries", "Ctrl+F"),
      ("Jump to the file whose name begins with what's typed", "Type"),
      ("Libraries' column: jump to the library or folder typed", "Type"),
      ("The selection's menu (libraries' column: the one picked)", "Menu"),
      ("Clear the search to the library or folder selected, then to All, then give the keys back", "Esc")]),
    ("Library search", @[
      ("Highlight the next / previous suggestion", "Down / Up"),
      ("Take the suggestion", "Enter / Tab"),
      ("Go to the files found", "Enter / Down"),
      ("Into a tag before / after the caret, to edit it", "Left / Right"),
      ("Select the tag before the caret (again: delete it)", "Backspace"),
      ("Hide suggestions, clear to the library or folder selected, then to All, then leave", "Esc")]),
    ("Options > Libraries", @[
      ("Create / remove / rename library", "Insert / Delete / F2"),
      ("Select the previous / next library or folder", "Up / Down"),
      ("Change the selected folder or file", "F2 / Enter"),
      ("Add a folder / remove the selected one", "Insert / Delete"),
      ("Move it up / down", "Ctrl+Shift+Up / Down"),
      ("Move it to the top / bottom", "Ctrl+Shift+Home / End")]),
    ("Menus", @[
      ("Context menu of the selection (else the video's)", "Menu"),
      ("Context menu with the menu bar's menus", "Shift+Menu"),
      ("Light the next / previous item", "Down / Up"),
      ("Light the first / last item", "Home / End"),
      ("Open a submenu / go back from it", "Right / Left"),
      ("Menu bar: the next / previous menu", "Right / Left"),
      ("Run the item lit", "Enter"),
      ("Close the menu", "Esc / Menu")])]
  var view = a.keyRows("View", [
    ("Compact mode", @[kaCompact], ""),
    ("Seek bar", @[kaSeekBar], ""), ("Controls", @[kaControls], ""),
    ("Status", @[kaStatus], ""),
    ("Cycle seek bar / controls / status combinations", @[kaCycleBars], ""),
    ("Cycle them in reverse", @[kaCycleBarsBack], ""), ("Playlist", @[kaPlaylist], ""),
    ("Find in playlist", @[kaFindPlaylist], ""),
    ("Library", @[kaLibrary], ""), ("Search library", @[kaSearchLibrary], ""),
    ("Subtitle editor", @[kaSubEditor], ""),
    ("Run log", @[kaRunLog], ""), ("Show OSD", @[kaShowOsd], ""),
    ("Full screen", @[kaFullScreen], "")])
  view.rows.add ("Leave full screen / close dialog", "Esc")
  view.rows.add a.keyRows("", [("Options", @[kaOptions], ""),
    ("Keyboard shortcuts", @[kaShortcuts], ""),
    ("Command palette", @[kaCommandPalette], "")]).rows
  let palKey = a.cfg.keyText(kaCommandPalette)
  let paletteKey = if palKey.len > 0: " / " & palKey else: ""
  result[1] = @[
    view,
    ("Command palette", @[
      ("Highlight the next / previous command", "Down / Up"),
      ("Highlight a page further / back", "Page Down / Page Up"),
      ("Run it (a check or radio item keeps the palette open)", "Enter / Click"),
      ("Open a submenu / go back from it", "Enter / Backspace"),
      ("Open Recent: remove the highlighted file from the list", "Delete"),
      ("Close the palette", "Esc" & paletteKey),
      ("Change Visualizer: play the next / previous preset", "Down / Up"),
      ("Change Visualizer: put back the preset it opened on", "Esc")]),
    a.keyRows("Pan, Rotate & Zoom", [
      ("Center", @[kaCenter], ""), ("Move up / down", @[kaMoveUp, kaMoveDown], "Numpad 8 / 2"),
      ("Move left / right", @[kaMoveLeft, kaMoveRight], "Numpad 4 / 6"),
      ("0 degrees", @[kaRotate0], ""),
      ("Rotate clockwise / counter-clockwise", @[kaRotateCw, kaRotateCcw], "Alt+Numpad 6 / 4"),
      ("Restore size", @[kaRestoreSize], ""),
      ("Increase / decrease size", @[kaSizeUp, kaSizeDown], "Ctrl+Numpad 9 / 3"),
      ("Increase / decrease width", @[kaWidthUp, kaWidthDown], "Ctrl+Numpad 6 / 4"),
      ("Increase / decrease height", @[kaHeightUp, kaHeightDown], "Ctrl+Numpad 8 / 2"),
      ("Reset", @[kaPanReset], "")]),
    ("Playlist Properties (tag grid)", @[
      ("Replace the selected value", "Type"),
      ("Edit the selected value", "Enter / F2 / Click it"),
      ("Keep the value and go down / up", "Enter or Tab / Shift+Tab"),
      ("Go down and edit the next field (also from the value box)", "Shift+Enter"),
      ("Cancel editing / close the window", "Esc"),
      ("Select the next / previous field", "Down / Up"),
      ("First / last field", "Ctrl+Home / Ctrl+End"),
      ("Clear the selected value", "Delete"),
      ("Copy / paste the selected value", "Ctrl+C / Ctrl+V")]),
    ("Subtitle editor (after clicking it)", @[
      ("Select the previous / next line (the video goes there)", "Up / Down"),
      ("Select a page up / down, first / last line", "Page Up / Page Down, Home / End"),
      ("Edit the selected line's text", "Enter / F2"),
      ("Cell: keep what's typed / put it back", "Enter / Esc"),
      ("Cell: line break in a text", "Shift+Enter"),
      ("Cell: on to the next / previous cell", "Tab / Shift+Tab"),
      ("Cell: on to the line above / below", "Up / Down"),
      ("Insert a line at the video's time / after the selected one", "Insert / Shift+Insert"),
      ("Delete the selected line", "Delete"),
      ("Duplicate the selected line", "Ctrl+D"),
      ("Split the selected line at the video's time", "Ctrl+K"),
      ("Join the selected line with the next", "Ctrl+J"),
      ("Start / end the selected line at the video's time", "[ / ]"),
      ("Undo / redo (also while typing)", "Ctrl+Z / Ctrl+Y"),
      ("Save / save as (also while typing)", "Ctrl+S / Ctrl+Shift+S"),
      ("Search / replace", "Ctrl+F / Ctrl+H"),
      ("Next / previous match", "Enter / Shift+Enter, F3 / Shift+F3"),
      ("Previous / next match (typing in the search)", "Up / Down"),
      ("Replace in the selected line, then go to the next", "Enter in Replace"),
      ("Give the keys back to their commands", "Esc")]),
    ("Run window file list (after clicking it or Tab)", @[
      ("Select previous / next file, first / last file", "Up / Down, Home / End"),
      ("Extend the selection", "Shift+Up / Down / Home / End"),
      ("Select all files", "Ctrl+A"),
      ("Move selected files up / down", "Ctrl+Shift+Up / Down"),
      ("Move selected files to top / bottom", "Ctrl+Shift+Home / End"),
      ("Remove selected files from the list", "Delete")]),
    ("Options > Keys (after clicking the list)", @[
      ("Add a key of your own (it can be global)", "Insert"),
      ("Press a new key for the selected row", "Enter / Space"),
      ("Remove its key", "Delete / Backspace"),
      ("Added key: pick another command", "F2"),
      ("Added key: make it global (works in other programs) or not", "G")]),
    ("Mouse", @[
      ("Play / Pause", "Click video"), ("Full screen", "Double-click / Middle-click video"),
      ("Move window", "Drag video, empty controls bar or empty playlist area"), ("Context menu", "Right-click"),
      ("Context menu with the menu bar's menus", "Shift+Right-click video"),
      ("Move playlist or library column", "Drag column header"),
      ("Resize playlist or library column", "Drag column edge"),
      ("Fit playlist or library column to the rows shown", "Double-click column edge"),
      ("Collapse / expand library folder", "Click folder header (not a breadcrumb)"),
      ("Collapse / expand library folder with its subfolders", "Shift+Click folder header"),
      ("Go to a folder of a library folder header", "Click its breadcrumb"),
      ("Expand / collapse a library or folder in the libraries' column", "Click its arrow / Double-click it"),
      ("Expand / collapse it with its subfolders", "Shift+Click its arrow / Shift+Double-click it"),
      ("Resize window (compact mode)", "Drag window edge"),
      ("Resize window: right edge sizes the playlist, left edge the video", "Drag window side edge"),
      ("Resize window: right edge sizes the video, left edge the playlist", "Shift+Drag window side edge"),
      ("Quick cover (music, video track off)", "Drop picture on video"),
      ("Run window file list: select several / a range", "Ctrl+Click / Shift+Click"),
      ("Run window file list: move the selected files", "Drag them"),
      ("Run window file list: add files or folders", "Drop them on it"),
      ("Volume", "Wheel"), ("Zoom at cursor", "Ctrl+Wheel"),
      ("Restore zoom / panning", "Ctrl+Middle-click video"),
      ("Pan zoomed video", "Ctrl+Drag video"),
      ("Rotate frame (Shift: in Rotate steps)", "Alt+Middle-drag video"),
      ("Reset rotation", "Alt+Middle-click video"),
      ("Rotate around cursor (Shift: in steps)", "Ctrl+Alt+Middle-drag video"),
      ("360° video: look around / move window", "Drag / Ctrl+Drag video"),
      ("360° video: field of view", "Ctrl+Wheel"),
      ("360° video: reset view", "Ctrl+Middle-click video"),
      ("Tracker chart: zoom at cursor", "Ctrl+Wheel"),
      ("Tracker chart: pan", "Ctrl+Drag video"),
      ("Tracker chart: fit to the frame", "Ctrl+Middle-click video"),
      ("Toggle seek snapping", "Shift+Drag seek bar"),
      ("Make the waveform seek bar taller", "Drag its top edge"),
      ("Repeat options", "Right-click loop button"),
      ("Select word / all in a text field", "Double / Triple-click"),
      ("Library search: select the words typed / edit the tag clicked", "Click search / Click a tag"),
      ("Library search: select all after within: / all", "Double / Triple-click search"),
      ("Step a timestamp field by one frame", "Wheel over it"),
      ("Select run log text / extend selection", "Drag / Shift+Click run log"),
      ("Subtitle editor: select a line and go to it / edit a cell", "Click line / Double-click cell"),
      ("Subtitle editor: line menu", "Right-click line"),
      ("Resize the subtitle editor or run log", "Drag its bottom edge"),
      ("Add or remove a playlist entry from the selection", "Ctrl+Click playlist"),
      ("Select playlist entries up to the clicked one", "Shift+Click playlist"),
      ("Move the selected playlist entries", "Drag playlist entry"),
      ("Copy the selected playlist entries there", "Ctrl+Drag playlist entry"),
      ("Select a playlist group's entries / play its first", "Click / Double-click group header"),
      ("Add or remove a playlist group from the selection", "Ctrl+Click group header"),
      ("Select playlist entries up to a group", "Shift+Click group header"),
      ("Move a playlist group's entries", "Drag group header"),
      ("Copy entries to a playlist (Shift: move)", "Drag entry onto tab"),
      ("Show a playlist while dragging entries", "Hold entry over tab"),
      ("Copy entries to a new playlist", "Drag entry onto +"),
      ("Rename / close playlist", "Double-click / Middle-click tab"),
      ("Move playlist tab", "Drag tab"),
      ("New playlist", "Double-click beside tabs"),
      ("Next / previous playlist", "Wheel over tabs"),
      ("Keyboard to the playlists' or libraries' column", "Click the column"),
      ("Collapse / restore the Playlist Manager (playlists' side column)", "Double-click playlist header or left edge"),
      ("Collapse the Playlist Manager", "Drag its right edge far left"),
      ("Restore the Playlist Manager", "Click edge arrow"),
      ("Play a library file", "Double-click library file"),
      ("Add library files to the playlist there", "Drag library file onto playlist"),
      ("Add library files to a playlist / a new one", "Drag library file onto tab / +"),
      ("Play library files", "Drag library file onto video"),
      ("Add or remove a library file from the selection", "Ctrl+Click library"),
      ("Select library files up to the clicked one", "Shift+Click library"),
      ("Resize the library under the playlist", "Drag library's top edge"),
      ("Resize the libraries' column", "Drag its right edge"),
      ("Rename a library (Options > Libraries)", "Double-click library"),
      ("Change a folder or file (Options > Libraries)", "Double-click it"),
      ("Select word / whole run log", "Double / Triple-click run log"),
      ("Draw on video / keep value (Run window)", "Click / Right-click rectangle icon"),
      ("Draw, resize or move the rectangle", "Drag video / its side / inside it")])]
  for col in result.mitems:
    col.keepItIf(it.rows.len > 0)

proc shortcutsOverlay(a: App) =
  let ui = a.ui
  const
    RowH = 21'f32
    HeadH = 32'f32
    ColW = 420'f32
    ColGap = 32'f32
    Pad = 24'f32
  let columns = a.shortcutColumns
  var colH = 0'f32
  for col in columns:
    var h = 0'f32
    for g in col: h += HeadH + g.rows.len.float32 * RowH
    colH = max(colH, h)
  let r = a.overlayFrame("Keyboard Shortcuts",
    vec2(Pad * 2 + ColW * 2 + ColGap, 60 + colH + Pad - 8))
  for ci, col in columns:
    let x = r.x + Pad + ci.float32 * (ColW + ColGap)
    var y = r.y + 58
    for g in col:
      ui.textIn(g.title, rect(x, y, ColW, 24), colAccent)
      ui.rect(rect(x, y + 25, ColW, 1), colBorder)
      y += HeadH
      for (k, v) in g.rows:
        let vw = ui.textSize(v, FontSmall).x
        ui.textIn(k, rect(x, y, ColW - vw - 12, RowH), colText, FontSmall)
        ui.textIn(v, rect(x + ColW - vw - 2, y, vw + 2, RowH), colTextDim, FontSmall, h = RightAlign)
        y += RowH

proc aboutOverlay(a: App) =
  let ui = a.ui
  let r = a.overlayFrame("About", vec2(420, 260))
  ui.icon("crown96", vec2(r.x + r.w / 2, r.y + 110), colAccent)
  ui.textIn(AppName & " " & AppVersion, rect(r.x, r.y + 160, r.w, 26), colText, h = CenterAlign)
  ui.textIn("Built with Nim, Silky and libmpv " & a.player.h.getStr("mpv-version").replace("mpv ", ""),
    rect(r.x, r.y + 188, r.w, 22), colTextDim, FontSmall, h = CenterAlign)

# --- frame ------------------------------------------------------------------

proc trackerCapture(a: App) =
  ## Call at the start of the frame, before other widgets: the tracker panel
  ## claims the mouse over it (as last drawn), and a click elsewhere, but on
  ## its button, closes it.
  let ui = a.ui
  if not a.tkOpen or ui.captured: return
  if ui.mouse.inside(a.tkPanel):
    ui.captured = true
  elif (ui.pressed() or ui.pressed(MouseRight)) and not ui.mouse.inside(a.tkButton):
    a.setTrackerPanel(false)
    if ui.pressed(): ui.consumeClick()

proc trackerPanel(a: App) =
  ## The tracker button's panel, above it: the pitch shift, and whether the
  ## samples stretch with the speed.
  let ui = a.ui
  if not a.tkOpen: return
  if a.tkButton.w <= 0 or not a.trackerButton:  # the button went (narrow bar, other file)
    a.setTrackerPanel(false)
    return
  const Pad = 12'f32
  const RowH = 26'f32
  let label = "Pitch shift"
  let lw = ui.textSize(label).x
  let stretch = "Stretch sample playback"
  let pw = max(lw + 10 + 120 + 8 + ui.textSize("semitones").x, 24 + ui.textSize(stretch).x) + 2 * Pad
  let ph = Pad + RowH + 10 + 22 + Pad
  let px = clamp(a.tkButton.x, 4, max(4'f32, ui.size.x - pw - 4))
  let py = a.tkButton.y - 4 - ph
  let r = rect(px, py, pw, ph)
  a.tkPanel = r
  let was = ui.captured
  ui.captured = was and not ui.mouse.inside(r)
  ui.sk.pushLayer(PopupsLayer)
  ui.rect(r, colPopup)
  ui.border(r, colBorder)
  var y = py + Pad
  ui.textIn(label, rect(px + Pad, y, lw + 2, RowH), colText)
  var pitch = a.cfg.trackerPitch
  if ui.numberField("tk-pitch", rect(px + Pad + lw + 10, y, 120, RowH), pitch, 1, -24, 24):
    a.cfg.trackerPitch = round(pitch)
    let v = a.cfg.trackerPitch
    a.osd(if v == 0: "Pitch shift: none"
          else: (if v > 0: "+" else: "") & $int(v) & " semitone" & (if abs(v) == 1: "" else: "s"))
  ui.textIn("semitones", rect(px + Pad + lw + 10 + 128, y, 80, RowH), colTextDim)
  y += RowH + 10
  var on = a.cfg.trackerStretch
  if ui.checkbox("tk-stretch", vec2(px + Pad, y), stretch, on):
    a.cfg.trackerStretch = on
    a.osd("Stretch sample playback: " & (if on: "on" else: "off"))
  ui.tip(rect(px + Pad, y, pw - 2 * Pad, 22),
    "Off: samples play at their own speed and pitch, only the tempo follows the playback speed")
  ui.sk.popLayer()
  # Clicks on the panel stay on it.
  if ui.mouse.inside(r) and ui.pressed(): ui.consumeClick()
  ui.captured = was

proc frame(a: App) =
  let w = a.window
  let ui = a.ui
  let fb = w.size
  if fb.x <= 0 or fb.y <= 0: return

  a.applyUiScale()
  a.flexPanel()
  ui.beginFrame()
  let (root, ctxRoot) = a.buildMenu()
  let opensBefore = a.menus.openCount

  # Layout
  let fs = a.fullscreen
  let bottomH = a.bottomHeight
  let menuH = a.menuBarHeight
  let W = ui.size.x
  let H = ui.size.y
  let plW = if a.sideShown: min(a.playlistWidth, W) else: 0
  # The subtitle editor and the run log under it span the window's width
  # under the menu bar (in full screen, over the top of the video).
  let seH = if a.cfg.showSubEditor: min(a.subEditorHeight, max(0'f32, H - menuH - bottomH)) else: 0
  let seRect = rect(0, menuH, W, seH)
  let rlH = if a.cfg.showRunLog: min(a.runLogHeight, max(0'f32, H - menuH - seH - bottomH)) else: 0
  let rlRect = rect(0, menuH + seH, W, rlH)
  let topH = seH + rlH  ## the panels at the top, together
  let top = menuH + topH
  let videoArea =
    if fs: rect(0, 0, W, H)
    else: rect(0, top, max(0'f32, W - plW), max(0'f32, H - top - bottomH))
  a.videoRect = videoArea
  let revealZone = H - bottomH - 48
  let mouseIn = ui.fakeMouse.x >= 0 or w.mouseInside
  let bottomVisible = not fs or ui.mouse.y >= revealZone and mouseIn or
    a.seekDragging or ui.activeId == "volume" or a.tkOpen or
    a.menus.contextOpen and a.ctxMenu in {cmQuality, cmReplayGain}  # over their buttons
  let bottomRect = rect(0, H - bottomH, W, bottomH)
  a.statusAway = not (a.cfg.showStatus and bottomVisible)
  # The column right of the video: the playlist, the library under it, or
  # either alone.
  let sideRect =
    if fs: rect(W - plW, topH, plW, (if bottomVisible: H - bottomH else: H) - topH)
    else: rect(W - plW, top, plW, H - top - bottomH)
  let both = a.cfg.showPlaylist and a.cfg.showLibrary
  let libH =
    if both: clamp(round(a.cfg.libraryHeight).float32, min(LibraryMinH, sideRect.h / 2),
                   max(min(LibraryMinH, sideRect.h / 2), sideRect.h - LibraryPlaylistMinH))
    elif a.cfg.showLibrary: sideRect.h
    else: 0
  let plRect = rect(sideRect.x, sideRect.y, sideRect.w, sideRect.h - libH)
  let libRect = rect(sideRect.x, sideRect.y + sideRect.h - libH, sideRect.w, libH)
  a.plPanelRect = if a.cfg.showPlaylist and plW > 0: plRect else: Rect()
  # In full screen the run log, the side column and the bottom bars lie over the frame.
  a.videoClearRect =
    if fs: rect(0, topH, max(0'f32, W - plW), max(0'f32, (if bottomVisible: H - bottomH else: H) - topH))
    else: videoArea
  let sideOn = a.sideShown

  # Input capture order: overlays and a Run window rectangle being drawn >
  # menus > everything else.
  if a.overlay != ovNone or a.rectEdit != nil:
    ui.captured = true
  else:
    a.menus.captureInput(ui)
    a.trackerCapture()

  # GL video pass (beneath the UI).
  a.sk.beginUi(w, fb)
  glViewport(0, 0, fb.x, fb.y)
  glClearColor(colBackground.r.float32 / 255, colBackground.g.float32 / 255,
    colBackground.b.float32 / 255, 1)
  glClear(GL_COLOR_BUFFER_BIT)
  a.drawVideo(a.px(videoArea), fb)
  a.idleScreen(videoArea)
  a.ownOsdMsg(videoArea)

  # Compact mode: dragging the window's outer pixels resizes it.
  let edge = if a.overlay == ovNone and not a.menus.isOpen and a.rectEdit == nil and
                ui.activeId == "" and w.mouseInside: a.frameEdgeAt(ui.mouse)
             else: {}
  for e in edge:
    if ui.pressed():
      ui.consumeClick()
      w.startWindowResize(e)

  # A Run window rectangle being drawn over the video.
  let overVideo = ui.mouse.inside(videoArea) and
    not (fs and bottomVisible and ui.mouse.y >= H - bottomH) and
    not (sideOn and ui.mouse.inside(sideRect)) and
    not (a.cfg.showRunLog and ui.mouse.inside(rlRect)) and
    not (a.cfg.showSubEditor and ui.mouse.inside(seRect))
  if a.rectEdit != nil:
    let err = a.rectBlocker
    if err.len > 0:
      a.osd(err)
      a.endRectDraw(false)
  if a.rectEdit != nil:
    let m = a.videoMap
    if a.rectEdit.update(m, ui.mouse, overVideo and w.buttonPressed[MouseLeft],
                         w.buttonDown[MouseLeft]):
      a.applyRect()
    ui.sk.pushClipRect(videoArea)
    a.rectEdit.draw(ui, m, videoArea, a.pickDlg.cmd.parts.rectNumber(a.rectEdit.rect))
    ui.sk.popClipRect()

  # Asks the system: unfocused, the key went to another window, and one
  # released there leaves Shift down in the window's own state.
  if w.buttonPressed[MouseRight]: a.ctxShift = shiftHeld()

  # Video-frame mouse handling: click = play/pause, drag = move window.
  if ui.hover(videoArea) and not (fs and bottomVisible and ui.mouse.y >= H - bottomH) and
     not (sideOn and ui.mouse.inside(sideRect)) and
     not (a.cfg.showRunLog and ui.mouse.inside(rlRect)) and
     not (a.cfg.showSubEditor and ui.mouse.inside(seRect)):
    if ui.pressed() and w.ctrl and a.chartShown and a.rectEdit == nil:
      a.chartPanDrag = true
      a.chartPanLast = ui.mouse
    elif ui.pressed() and w.ctrl and not a.player.isSpherical and
       a.rectEdit == nil and a.canPan(a.px(videoArea)):
      a.panDrag = true
      a.panFrom = ui.mouse * a.sk.uiScale
      a.panStart = a.xf.pan
    elif ui.pressed():
      a.videoPress = true
      a.videoPressPos = ui.mouse
    if a.window.buttonPressed[DoubleClick]:
      # Its first click played or paused: undo that, so going full screen
      # leaves playback as it was (and the "Paused" message gone).
      if a.videoClickAt > 0 and now() - a.videoClickAt < 1.0:
        a.togglePlay()
        a.osd("", 0)
      a.videoClickAt = 0
      a.setFullscreen(not a.fullscreen)
      a.videoPress = false
    if ui.released(MouseRight):
      a.ctxMenu = if a.ctxShift: cmVideoShift else: cmVideo
      a.ctxShift = false
      a.menus.openContext(ui.mouse)
    if ui.scroll() != 0 and not (sideOn and ui.mouse.inside(sideRect)):
      # Unfocused, the keyboard (and Ctrl) goes elsewhere: ask the system.
      let ctrl = w.ctrl or (not w.focused and ctrlHeld())
      if ctrl and a.player.isSpherical: a.changeFov(ui.wheelNotches)
      elif ctrl and a.chartShown:
        # Wheel up zooms in; smooth wheels add up to whole steps.
        a.chartZoomNotches -= ui.wheelNotches
        let steps = int(a.chartZoomNotches)
        if steps != 0:
          a.chartZoomNotches -= steps.float32
          let msg = a.chart.zoomBy(steps, ui.mouse)
          if msg.len > 0: a.osd(msg)
      elif ctrl: a.zoomAt(a.px(videoArea), ui.mouse * a.sk.uiScale, ui.wheelNotches)
      else: a.volumeStep(ui.scroll() < 0)
      ui.scrollConsumed = true
    # Middle-click: full screen. Alt turns the frame (Ctrl+Alt: around the
    # cursor); Ctrl resets the 360° view, the chart's zoom or the frame's.
    let sphereOrChart = a.player.isSpherical or a.chartShown
    if ui.pressed(MouseMiddle) and w.alt and not sphereOrChart:
      a.beginRotate(a.px(videoArea), ui.mouse * a.sk.uiScale, w.ctrl)
    elif ui.pressed(MouseMiddle) and (w.ctrl or w.alt):
      if a.player.isSpherical:
        a.resetLook(); a.osd("View reset")
      elif a.chartShown:
        if a.chart.zoomed: a.chart.resetView(); a.osd("Zoom: fit")
      elif a.xf.zoom != 1 or a.xf.pan != vec2(0, 0):
        a.xf.zoom = 1; a.xf.pan = vec2(0, 0); a.xfChanged("Zoom: 100%")
    elif ui.pressed(MouseMiddle):
      a.setFullscreen(not a.fullscreen)
  if a.rotDrag:
    if not ui.down(MouseMiddle):
      a.rotDrag = false
      if not a.rotMoved:  # Alt+Middle-click
        a.xf.rotation = 0; a.xfChanged("Rotation: 0°")
    else: a.rotateDrag(a.px(videoArea), ui.mouse * a.sk.uiScale, w.shift)
  if a.chartPanDrag:
    if not ui.down() or not a.chartShown: a.chartPanDrag = false
    elif ui.mouse != a.chartPanLast:
      a.chart.pan += ui.mouse - a.chartPanLast
      a.chartPanLast = ui.mouse
      a.dirtyUntil = max(a.dirtyUntil, now() + 0.02)
  if a.panDrag:
    if not ui.down(): a.panDrag = false
    else: a.panDragTo(a.px(videoArea), ui.mouse * a.sk.uiScale)
  if a.videoPress:
    if not ui.down():
      a.videoPress = false
      if ui.window.buttonReleased[MouseLeft]:
        # Stopped or at the end, playing starts over: a double-click leaves it playing.
        let p = a.player
        a.videoClickAt = if p.loaded and not p.stopped and not p.eofReached: now() else: 0.0
        a.togglePlay()
    elif (ui.mouse - a.videoPressPos).length > 4:
      a.videoPress = false
      # 360° view: a drag looks around, Ctrl+drag moves the window (or the
      # other way round, from the frame's context menu). Full screen only looks.
      if a.player.isSpherical and (fs or w.ctrl == a.cfg.sphereDragMovesWindow):
        a.lookDragging = true
        a.lookLast = a.videoPressPos
        a.lookDrag(ui.mouse)
      elif not fs: w.startWindowDrag()
  if a.lookDragging:
    if not ui.down() or not a.player.isSpherical: a.lookDragging = false
    else: a.lookDrag(ui.mouse)

  # Chrome
  # Chrome
  if w.buttonPressed[MouseLeft] or w.buttonPressed[MouseRight]:
    # A click in a panel's column of playlists or libraries gives the
    # keyboard to that column, elsewhere in it to its list.
    a.plFocused = a.cfg.showPlaylist and ui.mouse.inside(plRect)
    a.plSideKeys = a.plFocused and a.managerShown and ui.mouse.inside(a.tabStrip)
    a.plArrows = a.plFocused and not a.plSideKeys
    a.libFocused = a.cfg.showLibrary and ui.mouse.inside(libRect)
    a.libCatKeys = a.libFocused and ui.mouse.inside(a.libCatRect)
    if not a.libFocused or a.libCatKeys: a.libArrows = false
    a.seFocused = a.cfg.showSubEditor and ui.mouse.inside(seRect)
  if a.cfg.showLibrary and libRect.h > 0: a.libraryPanel(libRect, both)
  else:
    a.libListRect = Rect()
    a.libCatRect = Rect()
    a.libVisible.setLen 0
    a.libOverEdge = false
  if a.cfg.showPlaylist:
    a.playlistPanel(plRect)
    a.restoreArrow()
  else:
    a.plRestoreRect = Rect()
    a.plListRect = Rect()
    a.plGroups.setLen 0
    (a.tabStrip, a.tabRects, a.tabPlus, a.tabNew) = (Rect(), newSeq[Rect](), Rect(), Rect())
    if a.plFindOpen: a.closePlaylistFind()
  # The list or column holding the arrow keys (until Escape) shows it at its edge.
  if a.plArrows and a.cfg.showPlaylist and a.plListRect.w > 0:
    ui.border(a.plListRect, colAccentDim)
  if a.plSideKeys and a.cfg.showPlaylist and a.managerShown and a.tabStrip.w > 0:
    ui.border(a.tabStrip, colAccentDim)
  if a.libArrows and a.cfg.showLibrary and a.libListRect.w > 0 and ui.focusId != "lib-search":
    ui.border(a.libListRect, colAccentDim)
  if a.libCatKeys and a.cfg.showLibrary and a.libCatRect.w > 0 and ui.focusId != "lib-search":
    ui.border(a.libCatRect, colAccentDim)
  if a.cfg.showSubEditor and seH > 0: a.subEditorPanel(seRect)
  else: a.seRows = Rect()
  if a.cfg.showRunLog: a.runLogPanel(rlRect)
  a.tkButton = Rect()
  a.seekGrip = Rect()
  if bottomVisible and bottomH > 0:
    var y = H - bottomH
    if a.cfg.showSeekBar:
      a.seekBar(rect(0, y, W, a.seekBarH)); y += a.seekBarH
    if a.cfg.showControls:
      a.controls(rect(0, y, W, ControlsHeight)); y += ControlsHeight
    if a.cfg.showStatus:
      a.status(rect(0, y, W, StatusHeight))
    if bottomRect.h > 0 and ui.hover(bottomRect) and ui.scroll() != 0:
      a.volumeStep(ui.scroll() < 0)
      ui.scrollConsumed = true
  else:
    a.showPreview = false
    a.seekDragging = false
  a.trackerPanel()
  if menuH > 0:
    a.menus.drawBar(ui, root, rect(0, 0, W, MenuBarHeight))

  # Overlays draw on the popup layer with the mouse released to them.
  if a.overlay != ovNone:
    ui.captured = false
    ui.sk.pushLayer(PopupsLayer)
    case a.overlay
    of ovOptions:  # its own window; clicks here bring it back up
      if ui.pressed(): a.optWin.activate()
    of ovRename:
      if ui.pressed(): a.renWin.activate()
    of ovJumpTo:
      if ui.pressed(): a.jmpWin.activate()
    of ovCommands:
      if ui.pressed(): a.cmdWin.activate()
    of ovSync:
      if ui.pressed(): a.syncWin.activate()
    of ovTags:
      if ui.pressed(): a.tagWin.activate()
    of ovYtdlp:
      if ui.pressed(): a.ytWin.activate()
    of ovEmbed:
      if ui.pressed(): a.embWin.activate()
    of ovConfirm:
      if ui.pressed(): a.cfmWin.activate()
    of ovUpdate:
      if ui.pressed(): a.upWin.activate()
    of ovProperties: a.propertiesOverlay()
    of ovShortcuts: a.shortcutsOverlay()
    of ovAbout: a.aboutOverlay()
    of ovPalette: a.paletteOverlay()
    of ovNone: discard
    ui.sk.popLayer()
    if ui.pressed() and a.overlay != ovNone: ui.consumeClick()
  else:
    ui.captured = false
    # A context menu opened by this frame's widgets (a button, a right-click)
    # gets its own tree, not the one built above for the menu open before.
    a.menus.updatePopups(ui, root,
      if a.menus.openCount != opensBefore: a.buildMenu().context else: ctxRoot)
    ui.drawTooltip()
  ui.sk.pushLayer(PopupsLayer)
  a.compactOutline(rect(0, 0, W, H))
  a.syncOutline(rect(0, 0, W, H))
  ui.sk.popLayer()

  # Cursor auto-hide over playing video.
  if ui.mouse != a.lastMouse:
    a.lastMouse = ui.mouse
    a.lastMouseMove = now()
  let hide = a.player.playing and a.player.hasVideo and
    ui.mouse.inside(videoArea) and not a.menus.isOpen and a.overlay == ovNone and
    not (a.cfg.showRunLog and ui.mouse.inside(rlRect)) and
    not (a.cfg.showSubEditor and ui.mouse.inside(seRect)) and
    not (fs and bottomVisible) and now() - a.lastMouseMove > 1.0
  let resize = ui.activeId in ["plresize", "plwidth", "plside", "libcol", "libwidth"] or sideOn and
    (ui.hover(rect(sideRect.x, sideRect.y, PlaylistGripW, sideRect.h)) and not ui.hover(a.plRestoreRect) or
     (a.cfg.showPlaylist and a.plOverEdge) or
     (a.cfg.showLibrary and a.libOverEdge and ui.activeId != "libsplit" and
      not ui.hover(rect(libRect.x, libRect.y - 2, libRect.w, LibrarySplitGrip)))) and
    a.overlay == ovNone and not a.menus.isOpen
  let libSplitHover = ui.activeId == "libsplit" or both and
    ui.hover(rect(libRect.x, libRect.y - 2, libRect.w, LibrarySplitGrip)) and
    a.overlay == ovNone and not a.menus.isOpen
  let resizeV = ui.activeId in ["rlresize", "seekresize", "seresize"] or
    (a.cfg.showRunLog and ui.hover(rect(0, rlRect.y + rlRect.h - RunLogGripH, W, RunLogGripH)) or
     seH > 0 and ui.hover(rect(0, seRect.y + seRect.h - SeGripH, W, SeGripH)) or
     a.seekGrip.h > 0 and ui.hover(a.seekGrip) and not a.seekDragging) and
    a.overlay == ovNone and not a.menus.isOpen
  let overLog = ui.activeId == "rlselect" or a.cfg.showRunLog and a.runLog.len > 0 and
    ui.hover(rect(rlRect.x, rlRect.y + RunLogHeaderH, rlRect.w - RunLogBarW - 4,
      rlRect.h - RunLogHeaderH - RunLogGripH)) and a.overlay == ovNone and not a.menus.isOpen
  # Items dragged (playlist rows, Library rows, playlist tabs): a closed hand,
  # over whatever they pass, even a grip or the playing video.
  let itemDrag = ui.activeId == "plrow" and a.plRowFrom.moved or a.libDragging or
    ui.activeId == "pltab" and a.tabFrom.moved
  var shape = if edge * {weLeft, weRight} != {}: ptResize
              elif edge * {weTop, weBottom} != {}: ptResizeV
              elif edge * {weTopLeft, weBottomRight} != {}: ptResizeNWSE
              elif edge != {}: ptResizeNESW
              elif itemDrag: ptMoving
              elif hide: ptHidden elif libSplitHover: ptResizeV elif resize: ptResize
              elif resizeV: ptResizeV
              elif overLog: ptText
              elif ui.activeId == "plcolumn" and a.plColumnFrom.moved: ptMoving
              elif ui.activeId == "libcolumn" and a.libColumnFrom.moved: ptMoving
              else: ptArrow
  if a.rectEdit != nil and not itemDrag and (overVideo or w.buttonDown[MouseLeft]):
    shape = case a.rectEdit.cursorAt(a.videoMap, ui.mouse)
      of rcCross: ptCross
      of rcMove: ptMove
      of rcMoving: ptMoving
      of rcResizeH: ptResize
      of rcResizeV: ptResizeV
      of rcResizeNWSE: ptResizeNWSE
      of rcResizeNESW: ptResizeNESW
  if shape != a.pointerShape:
    a.pointerShape = shape
    if shape in {ptResizeNWSE, ptResizeNESW}:
      # Windy has no diagonal cursors.
      w.setDiagonalCursor(nwse = shape == ptResizeNWSE)
    else:
      w.clearDiagonalCursor()
      w.cursor = case shape
        of ptHidden: hiddenCursor()
        of ptResize: Cursor(kind: ResizeLeftRightCursor)
        of ptResizeV: Cursor(kind: ResizeUpDownCursor)
        of ptCross: Cursor(kind: CrosshairCursor)
        of ptMove: Cursor(kind: OpenHandCursor)
        of ptMoving: Cursor(kind: ClosedHandCursor)
        of ptText: Cursor(kind: IBeamCursor)
        of ptArrow, ptResizeNWSE, ptResizeNESW: Cursor(kind: ArrowCursor)

  a.sk.endUi()
  a.drawPreview(fb)
  ui.endFrame()
  let shot = a.shotPath
  if shot.len > 0:
    readFramebuffer(fb).writeFile(shot)
    a.shotPath = ""
  w.swapBuffers()
  a.player.render.reportSwap()
  # Menu popups live in their own windows. Draw them only after the main swap:
  # pointing the context at another drawable discards the main back buffer.
  a.menus.renderPopups(ui, if shot.len == 0: nil else:
    proc (level: int, image: Image) =
      image.writeFile(shot.changeFileExt("") & &"-menu{level}.png"))
  a.renderOptions(shot)
  a.renderRename(shot)
  a.renderJumpTo(shot)
  a.renderCommands(shot)
  a.renderPick(shot)
  a.renderSyncProps(shot)
  a.renderTagProps(shot)
  a.renderAvsList(shot)
  a.renderTypes(shot)
  a.renderYtdlp(shot)
  a.renderEmbed(shot)
  a.renderConfirm(shot)
  a.renderUpdate(shot)
  a.renderEqualizer(shot)

# --- setup & main loop --------------------------------------------------------

proc keyUi(a: App): Ui =
  ## The Ui of the window taking the keyboard.
  case a.overlay
  of ovOptions: a.optUi
  of ovRename: a.renUi
  of ovJumpTo: a.jmpUi
  of ovCommands: a.cmdUi
  of ovSync: a.syncUi
  of ovTags: a.tagUi
  of ovYtdlp: a.ytUi
  of ovEmbed: a.embUi
  of ovConfirm: a.cfmUi
  of ovUpdate: a.upUi
  else: (if a.pickOpen: a.pickUi else: a.ui)

proc runScriptStep(a: App, st: ScriptStep) =
  let arg = st.args.join(" ")
  case st.cmd
  of "open": a.openPaths(@[arg])
  of "menu":
    var path: seq[int]
    for x in st.args[1 .. ^1]: path.add parseInt(x)
    a.menus.openBar(parseInt(st.args[0]), path)
  of "drop":  # x y paths: dropped there, as a drag and drop would
    a.dropAt = vec2(parseFloat(st.args[0]), parseFloat(st.args[1]))
    a.dropped.add st.args[2 .. ^1]
  of "qcdump":  # the quick cover, and the picture shown
    let p = a.player
    stderr.writeLine "quickcover image=", a.qcImage, " track=", a.qcTrack.extractFilename,
      " for=", a.qcFor.extractFilename, " shown=", a.quickCoverShown, " saved=", a.quickCoverSaved,
      " prev=", a.qcPrevVid, " vid=", p.h.getStr("vid"), " allowed=", a.quickCoverAllowed,
      " video=", p.videoW, "x", p.videoH, " anim=",
      (if a.animOn: $a.anim.len & " frames " & $a.anim.w & "x" & $a.anim.h else: "-")
  of "palrun":  # Menu>Item: a command palette item by its labels, as running it
    var n = a.paletteRoot()
    for label in st.args.join(" ").split('>'):
      let i = n.children.mapIt(it.label).find(label)
      if i < 0: (n = nil; break)
      n = n.children[i]
    if n == nil or n.action == nil: stderr.writeLine "palrun: no ", st.args.join(" ")
    elif n.enabled: n.action()
  of "palopen":  # Label[>Label...]: the palette shown, its top-level submenu Label open (and those in it)
    a.showPalette()
    for label in st.args.join(" ").split('>'):
      for it in a.paletteFind():
        if it.kind == mkSub and it.label == label:
          a.paletteOpen(it)
          break
  of "paldump":  # what the palette lists, in order
    stderr.writeLine "palette ", $a.paletteFind().mapIt(it.label)
  of "trackdump":  # the audio, video and subtitle tracks picked (0: none)
    stderr.writeLine "tracks aid=", a.player.selectedTrack("audio"), " vid=",
      a.player.selectedTrack("video"), " sid=", a.player.selectedTrack("sub")
  of "ctxdump":  # the open context menu's top level, or Sub>Sub's
    var n = a.buildMenu().context
    if arg.len > 0:
      for label in arg.split('>'):
        let i = n.children.mapIt(it.label).find(label)
        if i >= 0: n = n.children[i]
    stderr.writeLine "ctxmenu ", $n.children.mapIt(if it.kind == mkSeparator: "-" else:
      (if it.checked and arg.len > 0: "*" else: "") & it.label)
  of "ctx":  # x y [seek]: the seek bar's menu, else the video's
    let pos = vec2(parseFloat(st.args[0]), parseFloat(st.args[1]))
    if st.args.len > 2: a.seekBarContext(pos)
    else: a.ctxMenu = cmVideo; a.menus.openContext(pos)
  of "plctx": a.ctxMenu = cmPlaylist; a.menus.openContext(vec2(parseFloat(st.args[0]), parseFloat(st.args[1])))
  of "colctx":  # x y field: the playlist header's menu, as right-clicking that column
    a.ctxColumn = parseEnum[PlaylistField](st.args[2])
    a.ctxMenu = cmPlaylistColumns
    a.menus.openContext(vec2(parseFloat(st.args[0]), parseFloat(st.args[1])))
  of "sbctx": a.seekBarContext(vec2(parseFloat(st.args[0]), parseFloat(st.args[1])))
  of "plselect": a.selectOnly(parseInt(arg))
  of "plselectall": a.selectAll()  # Ctrl+A in the playlist
  of "plaction":  # playlist context menu item by label
    a.ctxMenu = cmPlaylist
    for n in a.buildMenu().context.children:
      if n.label == arg and n.enabled and n.action != nil: n.action()
    a.ctxMenu = cmVideo
  of "posdump":  # the files with a remembered time
    stderr.writeLine "positions ", $toSeq(a.positions.keys).mapIt(it.extractFilename), " forgot=",
      a.forgotPath.extractFilename
  of "colaction":  # playlist header menu item by label, as clicking it
    a.ctxMenu = cmPlaylistColumns
    for n in a.buildMenu().context.children:
      if n.label == arg and n.enabled and n.action != nil: n.action()
    a.ctxMenu = cmVideo
  of "tabaction":  # the strip's tab menu item by label, as clicking it
    a.ctxTab = -1
    a.ctxMenu = cmPlaylistTab
    for n in a.buildMenu().context.children:
      if n.label == arg and n.enabled and n.action != nil: n.action()
    a.ctxMenu = cmVideo
  of "celldump":  # the columns as last drawn, the side column's width and the video frame's
    let cw = proc (c: seq[(Rect, PlaylistField)]): string = c.mapIt(&"{it[1]}={it[0].w:.1f}").join(" ")
    stderr.writeLine &"cells win={a.window.size.x} panel={a.playlistWidth:.1f} video={a.videoRect.w:.1f} ",
      &"max={a.maxPanelW:.1f} cfg={a.cfg.playlistWidth:.1f} pl=[", cw(a.plCellsShown), "] lib=[", cw(a.libCellsShown), "]",
      &" side={a.cfg.playlistSideWidth:.1f} collapsed={a.sideCollapsed} strip={a.tabStrip.w:.1f} ",
      &"restore=({a.plRestoreRect.x:.0f},{a.plRestoreRect.y:.0f},{a.plRestoreRect.w:.0f},{a.plRestoreRect.h:.0f})"
  of "coldump":  # the shown playlist's columns and widths, its own or shared, and the shared ones
    stderr.writeLine "columns ", (if a.ownColumns: "own " else: "shared "), $a.plColumns, " ",
      $a.plColumnWidths, " order=", $columnOrder(a.plColumnOrder, a.plColumns),
      " shared=", $a.cfg.playlistColumns, " ", $a.cfg.playlistColumnWidths
  of "sbaction":  # the seek bar menu's item by label (opened by sbctx first)
    a.ctxMenu = cmSeekBar
    let n = a.buildMenu().context
    let i = n.children.mapIt(it.label).find(arg)
    if i >= 0 and n.children[i].enabled and n.children[i].action != nil: n.children[i].action()
    else: stderr.writeLine "sbaction: no enabled item ", arg
  of "wavedump":  # the seek bar's waveform: what it's of and how far decoded
    let wv = a.wave
    stderr.writeLine "wave key=", a.waveKey.replace("\x00", "|"), " h=", a.seekBarH,
      " marks=", a.cfg.seekMarks, " cached=", a.waveCache.len,
      (if wv == nil: " none" else: &" buckets={wv.filled} bucket={wv.bucket:.4f} top={wv.top:.3f} done={wv.done} error={wv.error} file={wv.src.file} stream={wv.src.stream} start={wv.src.start} length={wv.src.length} at={wv.src.at:.2f} follow={wv.src.follow} reach={wv.reach:.2f} parts={wv.parts} covered=" & wv.covered.mapIt(&"{it[0]:.2f}..{it[1]:.2f}").join(",") & " tried=" & $a.waveTried.len)
  of "ctxaction":  # video frame context menu item by label, Sub>Item for a submenu's
    a.ctxMenu = cmVideo
    var n = a.buildMenu().context
    for label in arg.split('>'):
      let i = n.children.mapIt(it.label).find(label)
      if i < 0 or not n.children[i].enabled: n = nil; break
      n = n.children[i]
    if n != nil and n.action != nil: n.action()
    else: stderr.writeLine "ctxaction: no enabled item ", arg
  of "baraction":  # Top>Sub>Item: a menu bar item by its labels, as clicking it
    var n = a.buildMenu().bar
    for label in arg.split('>'):
      let i = n.children.mapIt(it.label).find(label)
      if i < 0 or not n.children[i].enabled: n = nil; break
      n = n.children[i]
    if n != nil and n.action != nil: n.action()
    else: stderr.writeLine "baraction: no enabled item ", arg
  of "viddump":  # the video track picked, and what mpv will pick for the next file
    stderr.writeLine "vid ", a.player.selectedTrack("video"), " option=", a.player.h.getStr("options/vid"),
      " standby=", (if a.standby != nil: a.standby.h.getStr("options/vid") else: "-"),
      " always=", a.cfg.noVideo, " path=", a.player.path.extractFilename,
      " anim=", (if a.animOn: $a.anim.len & " frames, at " & $a.animFrame else: "-")
    for n in a.buildMenu().bar.children:
      for m in n.children:
        if m.label == "Video Track": stderr.writeLine "  menu ", $m.children.mapIt((it.label, it.checked))
  of "playdump": stderr.writeLine "play paused=", a.player.paused, " stopped=", a.player.stopped,
    " fullscreen=", a.fullscreen, " t=", a.player.timePos.formatFloat(ffDecimal, 2)
  of "pldump": stderr.writeLine "playlist ", a.plIndex, " ", $a.playlist.mapIt(it.extractFilename)
  of "vgmdump":  # the file playing as a game audio stream (vgmstream) or not
    let p = a.player
    stderr.writeLine "vgm path=", p.path.extractFilename, " source=", p.source, " duration=",
      p.duration.formatFloat(ffDecimal, 3), " t=", p.timePos.formatFloat(ffDecimal, 2),
      " channels=", p.audioChannels, " rate=", p.audioRate, " title=", a.window.title,
      " entry=", p.path.fileTitle
  of "gkdump": stderr.writeLine a.globalKeys.dump  # the global keys held, and how each fares
  of "plgroupdump":  # the playlist's groups as last drawn: text, first entry, count
    stderr.writeLine "plgroups ", $a.plGroups, " lines=", $a.plLines, " sel=", $a.plSelection
  of "m2cdump":  # tags as the playlist's columns, the Library, the title and media controls have them
    for p in a.playlist:
      let m = a.mediaInfo.getOrDefault(p)
      stderr.writeLine "m2c pl ", p.extractFilename, " title=", m.title, " artist=", m.artist,
        " album=", m.album, " track=", m.track
    for f in a.library.files:
      stderr.writeLine "m2c lib ", f.path.extractFilename, " probed=", f.probed, " side=", f.sideTime > 0,
        " title=", f.title, " artist=", f.artist, " album=", f.album
    let s = a.mediaState
    stderr.writeLine "m2c now ", a.player.path.extractFilename, " window=\"", a.title,
      "\" media=", s.title, " / ", s.artist, " / ", s.album
  of "libshow": a.setLibraryShown(arg != "0")  # 1 shows the Library panel, 0 hides it
  of "libdump":  # the libraries and their paths' states, the list, the selection, the status
    let ix = a.library
    for l in a.cfg.libraries:
      stderr.writeLine "library ", l.name, (if l.hidden: " [hidden]" else: ""), " ", $l.kind,
        (if l.kind == lkCustom: " " & $l.exts else: ""), " ",
        $l.paths.mapIt(it & "=" & $ix.rootState(it))
    a.refreshLibraryRows(force = true)
    stderr.writeLine "libview shown=", (if a.cfg.libraryShown.len == 0: "All" else: a.cfg.libraryShown),
      (if a.cfg.libraryFolder.len > 0: " folder=" & a.cfg.libraryFolder else: ""),
      " search=\"", a.cfg.librarySearch, "\" sort=", a.cfg.librarySort,
      (if a.cfg.librarySortDescending: " desc" else: ""), " rows=", a.libRows.len,
      " files=", ix.files.len, " scanning=", ix.scanning, " unread=", ix.unread,
      " workers=", workerCount(), " status=\"", a.libraryStatus.text, "\""
    stderr.writeLine "librows ", $a.libRows[0 ..< min(a.libRows.len, 30)].mapIt(
      ix.files[it].path.extractFilename & (if ix.files[it].probed: "" else: "?"))
    stderr.writeLine "libcols ", $a.cfg.libraryColumns, " ", $a.cfg.libraryColumnWidths,
      " groups=", $a.libGroups, " collapsed=", $a.cfg.libraryCollapsed
    stderr.writeLine "libsel ", $a.libSelectedPaths.mapIt(it.extractFilename), " cursor=",
      a.libCursor.extractFilename, " list=", (a.libListRect.x.int, a.libListRect.y.int,
      a.libListRect.w.int, a.libListRect.h.int), " height=", a.cfg.libraryHeight.int
  of "libsearch": a.cfg.librarySearch = arg  # the search's text
  of "libpick": a.libShow(if arg == "All": "" else: arg)  # the library listed, its within: tag in the search
  of "libnode", "libtoggle", "libtoggledeep":  # Library|folder (folder optional): a tree row clicked, or its arrow (deep: with Shift)
    let bar = arg.find('|')
    let (lib, folder) = if bar < 0: (arg, "") else: (arg[0 ..< bar], arg[bar + 1 .. ^1])
    if st.cmd == "libnode": a.libPick(lib, folder)
    else: a.libSetExpanded(lib, folder, not a.libExpanded(lib, folder), st.cmd == "libtoggledeep")
  of "libtreedump":  # the libraries' column, as drawn: depth, arrow, the row listed *
    for n in a.libTreeRows:
      stderr.writeLine "libtree ", repeat("  ", n.depth),
        (if n.kids: (if n.open: "v " else: "> ") else: "  "),
        (if n.lib.len == 0: "All" elif n.folder.len == 0: n.lib else: n.folder.lastPathPart),
        (if n.lib == a.cfg.libraryShown and n.folder == a.cfg.libraryFolder: " *" else: "")
  of "libselect": a.libSelectRow(parseInt(st.args[0]), st.args.len > 1)  # selects row i (i +: from the anchor to it)
  of "libgroup": a.libToggleGroup(arg)  # label: a folder group's header clicked (Group by Folder)
  of "libgroupdeep": a.libToggleGroup(arg, true)  # label: the same, Shift held (its subfolders too)
  of "libscroll": a.libScroll = parseFloat(arg) * PlaylistRowH  # the files list scrolled down that many rows
  of "libctx", "libaction":  # ctx [label]: lib:NAME, blank, files or header; lists its menu or runs label
    let c = st.args[0]
    a.libCtx = if c.startsWith("lib"): lcLibrary elif c == "blank": lcBlank
               elif c == "files": lcFiles else: lcHeader
    if c.startsWith("lib:"): a.libCtxName = c[4 .. ^1]
    let m = a.libraryMenu()
    # A submenu's item as "ReplayGain > Analyze and Apply as Album"; listed, indented.
    let label = st.args[1 .. ^1].join(" ").split(" > ")
    proc walk(m: MenuNode, depth: int) =
      for n in m.children:
        if st.cmd == "libctx" and n.kind != mkSeparator:
          stderr.writeLine "libmenu ", repeat("  ", depth), n.label, (if n.enabled: "" else: " [off]"),
            (if n.checked: " [x]" else: "")
          walk(n, depth + 1)
        elif st.cmd == "libaction" and depth < label.len and n.label == label[depth] and n.enabled:
          if depth == label.high:
            if n.action != nil: n.action()
          else: walk(n, depth + 1)
    walk(m, 0)
  of "optlib": a.editLibraries(arg)  # Options > Libraries with that library selected
  of "optlibnew": a.editLibraries(create = true)
  of "optlibitem": a.optionsDlg.libItem = parseInt(arg)  # selects its folder or file i
  of "optlibadd": a.optionsDlg.libAddPaths(a.cfg, st.args)  # paths, as Add Folder... would
  of "optlibctx", "optlibaction":  # [label]: its folders' menu, listed or an item run
    for n in a.buildOptMenu().children:
      if st.cmd == "optlibctx" and n.kind != mkSeparator:
        stderr.writeLine "optlibmenu ", n.label, (if n.enabled: "" else: " [off]")
      elif n.label == arg and n.enabled and n.action != nil: n.action()
  of "optlibmenu": a.optMenus.openContext(vec2(parseFloat(st.args[0]), parseFloat(st.args[1])))
  of "libtypes": a.openTypes()  # Custom... for the library selected in Options
  of "libtypesclose": a.closeTypes(arg == "ok")
  of "tabdump":  # every playlist: shown *, playing >, its entries and the queue
    for i, t in a.tabs:
      let e = a.tabEntries(i)
      let ix = if i == a.tabPlaying: a.playingIndex else: -1
      stderr.writeLine "tab ", i, (if i == a.tabView: "*" else: " "), (if i == a.tabPlaying: ">" else: " "),
        " ", t.name, (if t.scratch: " [scratch]" else: ""), " index=", ix, " sel=",
        (if i == a.tabView: a.plSelected else: t.selected), " undo=", t.undo.len, " redo=", t.redo.len,
        " file=", (if i == a.tabView: a.plFile else: t.file).extractFilename, " ", $e.mapIt(it.extractFilename)
    stderr.writeLine "queue ", $a.queue.mapIt(it.path.extractFilename), " closed=", a.closedTabs.len
  of "tabrects":  # the tabs, + and the rows as last drawn, window coordinates
    stderr.writeLine "tabrects ", $a.tabRects.mapIt((it.x.int, it.y.int, it.w.int, it.h.int)),
      " plus=", (a.tabPlus.x.int, a.tabPlus.y.int), " rows=", (a.plListRect.x.int, a.plListRect.y.int),
      " panel=", (a.plPanelRect.x.int, a.plPanelRect.y.int, a.plPanelRect.w.int, a.plPanelRect.h.int),
      " lib=", (a.libListRect.x.int, a.libListRect.y.int, a.libListRect.w.int, a.libListRect.h.int),
      " video=", (a.videoClearRect.x.int, a.videoClearRect.y.int, a.videoClearRect.w.int, a.videoClearRect.h.int)
  of "tabnew": discard a.newPlaylist(arg)  # name, "" for New Playlist
  of "tabshow": a.showTab(parseInt(arg))
  of "tabclose": a.closeTab(parseInt(arg))
  of "tabrestore": a.restoreTab()
  of "tabrename": a.renameTab(parseInt(st.args[0]), st.args[1 .. ^1].join(" "))
  of "tabmove": a.moveTab(parseInt(st.args[0]), parseInt(st.args[1]))  # from, gap before
  of "tabsend": a.sendSelected(parseInt(st.args[0]), st.args.len > 1 and st.args[1] == "move")  # -1: a new one
  of "tabctx":  # x y index: a tab's menu, -1 for the strip's
    a.ctxTab = parseInt(st.args[2])
    a.ctxMenu = cmPlaylistTab
    a.menus.openContext(vec2(parseFloat(st.args[0]), parseFloat(st.args[1])))
  of "plmark": a.plMarks = st.args.mapIt(parseInt(it)); a.plSelected = a.plMarks[0]  # rows to select
  of "pladd": a.addToPlaylist(st.args)  # files into the shown playlist
  of "act": a.runAction(parseEnum[KeyAction](arg))  # a command by its id, as the config names it
  of "next": a.navigate(1)
  of "prev": a.navigate(-1)
  of "eof": a.afterEof()  # as when the file ends
  of "dlgresult": a.handleDialogResult(st.args[0], st.args[1 .. ^1])  # purpose path...: as a file dialog returns
  of "plautosave": a.setPlaylistAutosave(arg == "on")  # the playlist's Autosave checkbox
  of "plfiledump": stderr.writeLine "plfile ", a.plFile, " autosave=", a.playlistAutosaves,
    " writable=", a.plFileWritable, " online=", a.plOnline
  of "sedump":  # the subtitle editor: its document, selection and working copy
    stderr.writeLine "se lines=", a.seDoc.lines.len, " sel=", a.seSel, " dirty=", a.seDirty,
      " fmt=", a.seDoc.format, " name=", a.seName, " path=", a.sePath, " preview=", a.sePreviewId,
      " key=", a.seKey, " note=", a.seNote, " focused=", a.seFocused, " undo=", a.seUndo.len,
      " shown=", a.cfg.showSubEditor, " tied=", a.cfg.subEditorSeek, " pos=", a.player.timePos
    for i, l in a.seDoc.lines:
      stderr.writeLine "se[", i, "] ", editTime(l.start), " ", editTime(l.stop),
        (if l.comment: " comment" else: ""), " ", a.seDoc.style(l), " ", l.text.escape
    for t in a.player.tracks:
      if t.kind == "sub": stderr.writeLine "se track ", t.id, " sel=", t.selected, " ", t.title, " ", t.file
  of "seaction":  # a subtitle editor command, as its menu or keys run it
    case arg
    of "insert": a.seInsert(true)
    of "insertafter": a.seInsert(false)
    of "dup": a.seDuplicate()
    of "delete": a.seDelete()
    of "split": a.seSplit()
    of "join": a.seJoin()
    of "start": a.seSetTime(false)
    of "end": a.seSetTime(true)
    of "sort": a.seSort()
    of "undo": a.seUndoStep(false)
    of "redo": a.seUndoStep(true)
    of "save": a.seSave()
    of "new": a.seNew()
    of "reload": a.seLoadTrack()
    of "replace": a.seReplaceOne()
    of "replaceall": a.seReplaceAll()
    of "findnext": a.seFindGo(1)
    of "findprev": a.seFindGo(-1)
    else: stderr.writeLine "script: unknown seaction ", arg
  of "sefind": a.seFind = arg
  of "sereplace": a.seReplace = arg
  of "sesel": a.seSelect(parseInt(arg))
  of "setie": a.setSubEditorSeek(arg == "on")  # its header's link button
  of "setext":  # the selected line's text, \n for a line break
    if a.seSel in 0 ..< a.seDoc.lines.len:
      a.seSnap()
      a.seDoc.lines[a.seSel].text = arg.replace("\\n", "\n")
      a.seChanged()
  of "panelsdump":  # which panel has the keyboard (Tab, Escape), its cursor, the volume
    stderr.writeLine "panels pl=", a.plFocused, "/", a.plArrows, " lib=", a.libFocused, "/",
      a.libArrows, " plsel=", a.plSelected, " libcur=", a.libCursorRow, " playing=", a.plIndex, " vol=", a.player.volume,
      " side=", a.plSideKeys, " cat=", a.libCatKeys, " tab=", a.tabView, " shown=", a.cfg.libraryShown,
      " libs=", $a.cfg.libraries.mapIt(it.name), " search=", a.cfg.librarySearch, " focus=", a.ui.focusId,
      " sel=", a.ui.selAnchor, "..", a.ui.caret
  of "close": a.menus.close()
  of "mouse":
    a.ui.fakeMouse = if arg == "off": vec2(-1, -1)
                     else: vec2(parseFloat(st.args[0]), parseFloat(st.args[1]))
  of "mods": a.fakeMods = if arg == "off": "" else: arg
  of "moddump":  # the modifiers the window has held, and what the system says
    stderr.writeLine "mods focused=", a.window.focused, " held=", a.window.heldMods,
      " sys=", (if ctrlHeld(): "C" else: "-"), (if shiftHeld(): "S" else: "-"), (if altHeld(): "A" else: "-")
  of "hintscroll": a.hintScroll = parseFloat(arg)  # status bar key hints, clamped when drawn
  of "optfit":  # each Options page's height as last drawn, and the room it has
    for pg in OptionsPage:
      let f = a.optionsDlg.fit[pg]
      stderr.writeLine "optfit ", pg, " ", int(f.content), " / ", int(f.room),
        (if f.content > f.room + 0.5: " OVERFLOW" else: "")
  of "optpage":
    a.ensureOptionsWindow()
    for p in OptionsPage:
      if ($p).toLowerAscii.startsWith(arg.toLowerAscii): a.optionsDlg.selectPage(a.optUi, p)
  of "optkey":  # id [combo]: Options > Keys; gives the command combo ("none" clears), else asks for a key
    for act in KeyAction:
      if $act == st.args[0]:
        if st.args.len > 1:
          let k = if st.args[1] == "none": KeyCombo() else: parseCombo(st.args[1 .. ^1].join(" "))
          a.optionsDlg.assignKeys(a.cfg, act, if k.key == ButtonUnknown: @[] else: @[k])
        else: a.optionsDlg.startCapture(a.optUi, act)
  of "optok": a.closeOptions(true)  # the Options window's OK button
  of "keysdump": stderr.writeLine "keys ", $a.cfg.keys, " added ", $a.cfg.addedKeys
  of "optaddkey":  # id combo [global]: a key added in Options > Keys, as Add, picking and pressing make it
    a.cfg.addedKeys.add AddedKey(action: st.args[0], key: st.args[1], global: st.args.len > 2)
  of "key":  # combo: runs the command bound to it, as pressing it would
    let k = parseCombo(arg)
    for act in KeyAction:
      if k in a.cfg.combos(act):
        a.runAction(act)
        break
  of "focus": a.keyUi.focusId = arg
  of "stall": sleep(parseInt(arg))  # ms: one slow frame; input meanwhile arrives together
  of "type": a.keyUi.typedPending.add arg
  of "overlay":
    a.showOverlay(case arg
      of "options": ovOptions
      of "properties": ovProperties
      of "shortcuts": ovShortcuts
      of "about": ovAbout
      else: ovNone)
  of "commands": a.showCommands()
  of "equalizer": a.toggleEqualizer()  # the Equalizer window, shown or hidden
  of "eq":  # on | off | save | unsave | band gain: as the Equalizer window's controls do
    var (on, gains) = a.equalizer
    case arg
    of "on", "off": a.changeEqualizer(arg == "on", gains)
    of "save", "unsave": a.rememberEqualizer(arg == "save")
    else:
      gains[parseInt(st.args[0])] = parseFloat(st.args[1])
      a.changeEqualizer(on, gains)
  of "tracker": a.setTrackerPanel(arg == "1")  # the tracker button's panel, shown or hidden
  of "tkpitch": a.cfg.trackerPitch = parseFloat(arg)  # semitones, as typed in the panel
  of "tkstretch": a.cfg.trackerStretch = arg == "1"
  of "tkdump": stderr.writeLine "tk source=", a.player.source, " factor=", a.tkFactor,
    " correction=", a.player.h.getStr("audio-pitch-correction"), " speed=", a.player.speed,
    " pos=", a.player.timePos, " module=", a.isModule, " button=", a.tkButton, " panel=", a.tkPanel
  of "eqdump": stderr.writeLine "eq ", a.equalizer, " saved=", a.eqSaved, " af=", a.player.h.getStr("af")
  of "cmdcard":  # name [value|reference [content]]: a card at the caret
    let kind = if st.args.len > 1 and st.args[1] == "reference": ckReference else: ckValue
    a.cmdDlg.addCard(st.args[0], kind, if st.args.len > 2: st.args[2 .. ^1].join(" ") else: "")
  of "cmdrect":  # name rect dim [default]: a rectangle card at the caret
    a.cmdDlg.addCard(st.args[0], ckValue, if st.args.len > 3: st.args[3] else: "",
      parseInt(st.args[1]), parseEnum[RectDim](st.args[2]))
  of "cmdpath":  # name reveal(0|1) [default]: a path card at the caret
    a.cmdDlg.addCard(st.args[0], ckValue, if st.args.len > 2: st.args[2 .. ^1].join(" ") else: "",
      path = true, reveal = st.args[1] == "1")
  of "cmdfiles":  # name args|ffconcat|lines: a file list card at the caret
    a.cmdDlg.addCard(st.args[0], ckReference, "files",
      list = if st.args.len > 1: parseEnum[ListForm](st.args[1]) else: lfArgs)
  of "cmdplaypath":  # name play(0|1) [default]: a path card at the caret, played when done
    a.cmdDlg.addCard(st.args[0], ckValue, if st.args.len > 2: st.args[2 .. ^1].join(" ") else: "",
      path = true, play = st.args[1] == "1")
  of "cmdnew": a.cmdDlg.load(CommandLine(title: arg))  # title: a new, empty command line
  of "cmddup": a.cmdDlg.duplicate()  # the New button: a copy of the command line shown
  of "cmdtext": a.cmdDlg.addText(st.args.join(" "))  # text typed at the caret (spaces kept)
  of "cmdselect": a.cmdDlg.selectCard(arg)  # name: that card's properties shown
  of "cmdapply": a.cmdDlg.applyRequested = true
  of "run": a.runMenuPath(@["Run", arg])
  of "runstop": (for e in a.runLog: e.stop())  # the run log's Stop button
  of "pick":  # row index: choose a time (0-based, separators count) in the Run window
    a.pickDlg.choose(parseInt(st.args[0]), a.timeChoices, parseInt(st.args[1]))
  of "pickrun": a.pickDlg.runRequested = true
  of "picktext":  # row text: a value for this run
    a.pickDlg.texts[parseInt(st.args[0])] = st.args[1 .. ^1].join(" ")
  of "pickopen": a.pickDlg.openRow = parseInt(arg)
  of "pickdraw": a.beginRectDraw(a.pickDlg.rows[parseInt(arg)].rect)  # row: its rectangle icon
  of "pickbrowse": a.browsePickPath(parseInt(arg))  # row: its folder button
  of "pickcross": a.pickDlg.crossed[parseInt(arg)] = not a.pickDlg.crossed[parseInt(arg)]
  of "pickfiles", "pickmark", "pickmove", "pickstep", "picksort", "pickremove", "pickplay":
    # The Run window's file lists and play checkboxes:
    #   pickfiles row path|path|...  files added, as its Add... button would
    #   pickmark row k...            those files selected
    #   pickmove row at              the selected ones moved before file at
    #   pickstep row dir             moved a place up (-1) or down (1)
    #   picksort row / pickremove row
    #   pickplay row 0|1             a path row's "Open in a new player"
    let d = a.pickDlg
    let i = if st.args.len > 0: parseInt(st.args[0]) else: -1
    if not a.pickOpen or i < 0 or i >= d.rows.len:
      stderr.writeLine "script: ", st.cmd, ": no such row in an open Run window"
    else:
      case st.cmd
      of "pickfiles": d.addFiles(i, a.listablePaths(st.args[1 .. ^1].join(" ").split('|')))
      of "pickmark":
        d.marked[i] = newSeq[bool](d.files[i].len)
        for k in st.args[1 .. ^1]:
          if parseInt(k) in 0 ..< d.files[i].len: d.marked[i][parseInt(k)] = true
      of "pickmove": d.moveMarked(i, parseInt(st.args[1]))
      of "pickstep": d.stepMarked(i, parseInt(st.args[1]))
      of "picksort": d.sortFiles(i)
      of "pickremove": d.removeMarked(i)
      else: d.plays[i] = st.args[1] == "1"
  of "pickdropfiles":  # x y path|path|...: dropped on the Run window there
    a.pickDropAt = vec2(parseFloat(st.args[0]), parseFloat(st.args[1]))
    a.pickDropped = st.args[2 .. ^1].join(" ").split('|')
  of "pickdump":  # the Run window's rows, files and error
    let d = a.pickDlg
    stderr.writeLine "pick open=", a.pickOpen, " size=", d.size, " error=", d.error,
      " mouse=", (if a.pickUi != nil: $a.pickUi.mouse else: "")
    for i, row in d.rows:
      stderr.writeLine "pick row ", i, " ", row.name, " list=", row.isList, " path=", row.isPath,
        " play=", d.plays[i], " text=", d.texts[i]
      for k, f in d.files[i]:
        stderr.writeLine "pick file ", i, " ", k, (if d.marked[i][k]: " * " else: "   "), f
  of "rundump":  # the run log's entries
    for e in a.runLog:
      stderr.writeLine "run ", e.title, " running=", e.running, " code=", e.code, " error=", e.error,
        " play=", $e.play, " temps=", $e.temps, " reveal=", $e.reveal
      for line in e.output: stderr.writeLine "run | ", line
  of "rectset":  # x y w h: the rectangle being drawn
    if a.rectEdit != nil:
      a.rectEdit.seed(parseInt(st.args[0]), parseInt(st.args[1]), parseInt(st.args[2]),
        parseInt(st.args[3]), a.videoMap)
      a.applyRect()
  of "rectend": a.endRectDraw(arg == "1")  # 1 keeps the rectangle, 0 goes back
  of "action": a.runMenuPath(arg.split('/'))
  of "dialogresult": a.handleDialogResult(st.args[0], @[st.args[1 .. ^1].join(" ")])  # purpose path
  of "fs": a.setFullscreen(arg == "1")
  of "subs":  # alignX alignY dx dy scale
    a.subs = SubLayout(alignX: parseInt(st.args[0]), alignY: parseInt(st.args[1]),
      offset: vec2(parseFloat(st.args[2]), parseFloat(st.args[3])), scale: parseFloat(st.args[4]),
      delay: a.subs.delay)
  of "seek": a.seekTo(parseFloat(arg))
  of "bmadd": a.addBookmark(parseFloat(arg))
  of "bmedit": a.showRename(parseInt(arg))  # index: Edit Bookmark for the current file's nth bookmark
  of "bmpreview": a.cfg.bookmarkPreview = arg == "1"
  of "bmtime": a.renMoveTo(parseTime(arg))  # as if typed into Edit Bookmark's Time field
  of "bmstep":  # n: frames, as the wheel over Edit Bookmark's Time field steps
    let fps = a.frameRate(a.renPath)
    a.renMoveTo(a.renTime + parseFloat(arg) * (if fps > 0: 1 / fps else: 0.1))
  of "bmcancel": a.closeRename()
  of "jumpto": a.showJumpTo()  # Play > Jump To...
  of "jumptype":  # text: typed into Jump To's Time field, then Jump
    a.jmpText = arg
    a.jmpBad = false
    if a.jumpTo(arg): a.closeJumpTo()
    else: a.jmpBad = true
  of "jumpdump": stderr.writeLine "jumpto open=", a.overlay == ovJumpTo, " text=", a.jmpText,
    " bad=", a.jmpBad, " pos=", a.player.timePos
  of "osddump": stderr.writeLine "osd last=", a.osdLast, " left=", formatFloat(a.osdEnds - now(), ffDecimal, 2),
    " state=", a.seenState, " away=", a.statusAway, " own=", a.ownOsd,
    " drawn=", a.ownOsd and now() < a.osdUntil and a.osdMsg.len > 0
  of "bmdump": stderr.writeLine "bm ", a.fileBookmarks.mapIt(it.time), " ren=", a.renTime,
    " text=", a.renTimeText, " pos=", a.player.timePos
  of "abloop":  # a b: sets both loop marks, starting the loop
    a.setLoopMark(false, parseFloat(st.args[0]))
    a.setLoopMark(true, parseFloat(st.args[1]))
  of "aftercurrent":  # stop | pause: the Stop or Pause button's "... after current", toggled
    a.toggleAfterCurrent(if arg == "pause": acPause else: acStop)
  of "look":  # yaw pitch fov: the 360° camera, degrees
    (a.lookYaw, a.lookPitch, a.lookFov) = (parseFloat(st.args[0]).float32,
      parseFloat(st.args[1]).float32, parseFloat(st.args[2]).float32)
  of "pause": a.togglePlay()
  of "playbtn": a.playButton()  # the controls' Play button, as clicking it
  of "frame": a.frameStep(arg == "1")  # 1 forward, 0 back
  of "sync":  # all | none | add <pid> | remove <pid> | addany (first peer found)
    if arg == "addany":
      if a.peers != nil and a.peers.peers.len > 0: a.syncRequest("add", a.peers.peers[0].pid)
    else: a.syncRequest(st.args[0], if st.args.len > 1: parseInt(st.args[1]) else: 0)
  of "syncprops": a.showSyncProps()  # Synchronize > Properties
  of "tags": a.showTagProps()  # the playlist's Properties, for the selection
  of "avslist": a.showAvsList()  # Visualizer > Visualizers...
  of "avsclose": a.closeAvsList()  # as its Close button does
  of "avshi": (let id = a.avs.presets[parseInt(arg)]; a.avsDlg.sel = @[id]; a.pickAvs(id))  # highlight row i
  of "avstoggle": a.toggleAvs(@[a.avs.presets[parseInt(arg)]])  # row i's checkbox
  of "avsshowhidden": a.showHiddenAvs(arg != "0")  # 1|0: as Show hidden's checkbox
  of "avsadd": a.addAvs(st.args)  # paths: as Add... gives them
  of "avsremove": a.removeAvs(@[a.avs.presets[parseInt(arg)]])
  of "avssort":  # COLUMN [desc]: as a header click sorts
    a.sortAvs(st.args[0], st.args.len > 1 and st.args[1] == "desc")
  of "avsctx":  # rows|header|empty X Y: the context menu, for the highlighted rows
    a.avsDlg.ctx = case st.args[0]
      of "header": acHeader
      of "empty": acEmpty
      else: acRows
    a.avsMenus.openContext(vec2(parseFloat(st.args[1]), parseFloat(st.args[2])))
    stderr.writeLine "avsctx ", $a.buildAvsMenu().children.mapIt(if it.kind == mkSeparator: "-" else: it.label)
  of "avsrate":  # row i, quarters of a star (0 none): as its Rating cell sets it
    let id = a.avs.presets[parseInt(st.args[0])]
    let n = clamp(parseInt(st.args[1]), 0, 20)
    if n > 0: a.cfg.avsStarRatings[id] = n else: a.cfg.avsStarRatings.del id
    if a.avsDlg != nil: a.avsDlg.ratings = a.cfg.avsStarRatings
    a.cfg.save()
  of "avsfps":  # row i, steps a second (60: the default): as Frame Rate sets it
    a.rateAvsFps(@[a.avs.presets[parseInt(st.args[0])]], parseInt(st.args[1]))
  of "avsstep": a.avsStep(parseInt(arg))  # 1 next, -1 previous, 0 random
  of "avsfind": (if a.avsDlg != nil: a.avsDlg.search = st.args.join(" "))  # TEXT: as typed in the search
  of "avsdump":
    let v = a.avs
    stderr.writeLine "avs current=", (if v.current >= 0: presetName(v.presets[v.current]) else: "-"),
      " count=", v.presets.len, " on=", toSeq(0 ..< v.presets.len).countIt(v.enabled(it)),
      " disabled=", $a.cfg.avsDisabled.mapIt(presetName(it)), " added=", $a.cfg.avsAdded.len,
      " hidden=", $a.cfg.avsHidden.len,
      " showhidden=", a.cfg.avsShowHidden, " widths=", $a.cfg.avsColumnWidths,
      " ratings=", $toSeq(a.cfg.avsStarRatings.pairs).mapIt((presetName(it[0]), it[1])),
      " fps=", $toSeq(a.cfg.avsFrameRates.pairs).mapIt((presetName(it[0]), it[1])),
      " aslisted=", $(a.avsDlg != nil and a.avsDlg.rows == v.presets),
      " sort=", a.cfg.avsSort, (if a.cfg.avsSortDescending: " desc" else: ""),
      " beat=", a.cfg.avsBeatThreshold, " sensitivity=", a.cfg.avsBeatSensitivity,
      " cycle=", a.cfg.avsCycle, "/", a.cfg.avsCycleOrder, "/",
      (if a.cfg.avsCyclePerSong: "song" else: $a.cfg.avsCycleSeconds),
      (if a.cfg.avsCycleFollow: "/follow" else: ""), " shuffled=", a.avsShuffled.len,
      " back=", $a.avsBack.mapIt(presetName(it)), " forward=", $a.avsForward.mapIt(presetName(it)),
      " sel=", (if a.avsDlg != nil: $a.avsDlg.sel.mapIt(presetName(it)) else: "-"),
      " clock=", a.avsCycleClock.formatFloat(ffDecimal, 1), " paused=", a.player.paused,
      " open=", $(a.avsWin != nil and a.avsWin.visible),
      " search=", (if a.avsDlg != nil: "\"" & a.avsDlg.search & "\"" else: "-"),
      " rows=", (if a.avsDlg != nil: $a.avsDlg.rows.mapIt(presetName(it)) else: "-")
  of "tagtab": a.tagDlg.tab = parseEnum[TagTab](arg)  # Metadata | Autofill | Details
  of "tagset": a.tagDlg.setField(st.args[0], st.args[1 .. ^1].join(" "))  # FIELD value: as typed in its cell
  of "tagpattern": a.tagDlg.pattern = st.args.join(" ")  # Autofill's pattern, as typed
  of "tagfill": discard a.tagDlg.fill(); a.rememberPattern(a.tagDlg.pattern)  # its Fill button
  of "tagnumber": discard a.tagDlg.number()  # Autofill track numbers' Number button
  of "tagapply": discard a.applyTags()
  of "tagok": (if a.applyTags(): a.closeTagProps())
  of "tagdetail": a.tagDlg.detailFile = parseInt(arg)  # the Details tab's file, 0-based
  of "tagdump":
    let d = a.tagDlg
    for e in d.files:
      stderr.writeLine "tag ", e.path.extractFilename, " editable=", e.editable, " side=", e.side,
        " changed=", e.changed, " ", $e.tags
    stderr.writeLine "tagstatus ", d.status, " patterns=", $a.cfg.tagPatterns
    let p = a.player
    for f in d.files:
      stderr.writeLine "tagrow ", a.rowName(f.path), " | ", a.mediaInfo.getOrDefault(f.path).artist,
        " | ", a.mediaInfo.getOrDefault(f.path).track
    stderr.writeLine "tagtitle ", a.title, " widths=", $d.colWidths
    stderr.writeLine "tagplayer ", p.path.extractFilename, " loaded=", p.loaded, " paused=", p.paused,
      " time=", p.timePos.formatFloat(ffDecimal, 2), " title=", p.h.getStr("media-title")
  of "syncmaster":  # pid master: the Properties window's Master (pid 0: this player; p: the first peer)
    let v = st.args.mapIt(if it == "p": a.peers.peers[0].pid else: parseInt(it))
    a.setMasterOf(if v[0] == 0: a.peers.pid else: v[0], v[1])
  of "syncselect":  # index [open]: select the Properties window's nth player, opening its Master list
    let all = a.syncInstances
    a.syncDlg.selected = all[parseInt(st.args[0])].pid
    a.syncDlg.listOpen = st.args.len > 1
  of "syncfollow":  # offset loop: this player's settings as a slave
    a.setFollow(parseFloat(st.args[0]), st.args[1] == "1")
  of "syncdump":
    if a.peers == nil: return
    stderr.writeLine "sync ", a.peers.pid, " master=", a.syncMaster, " members=", $a.syncMembers,
      " offset=", a.followOffset, " loop=", a.followLoop, " clock=", a.masterNow,
      " peers=", $a.peers.peers.mapIt((it.pid, it.title, it.master, it.offset, it.loop)),
      " playlist=", $a.playlist.mapIt(it.extractFilename), " index=", a.plIndex,
      " path=", a.player.path.extractFilename, " t=", a.player.timePos,
      " paused=", a.player.paused, " stopped=", a.player.stopped, " speed=", a.player.speed
  of "size": a.window.setClientSize(ivec2(parseInt(st.args[0]).int32, parseInt(st.args[1]).int32))
  of "shot": a.shotPath = arg
  of "quit": a.window.closeRequested = true
  of "uiscale": a.cfg.uiScale = parseFloat(arg)  # percent, as Options sets it
  of "set": a.player.h.setProp(st.args[0], st.args[1 .. ^1].join(" "))
  of "ytdlp": a.ytAnswer(arg == "1")  # 1 | 0: the yt-dlp window's Install/Update or Cancel
  of "embed":  # keep | clear | install | 0: the Embed As MKV Chapters window's buttons
    if arg == "show": a.showEmbed()
    else: a.embAnswer(arg != "0", arg == "clear")
  of "update": a.checkForUpdates()  # Help > Check for Updates
  of "updanswer": a.upAnswer(arg == "1")  # 1 | 0: its Update or Not now/Cancel/Close
  of "updump":
    let p = a.player
    stderr.writeLine "update version=", AppVersion, " mode=", a.upMode, " overlay=", a.overlay,
      " status=", a.upStatus, " latest=", (if a.upJob != nil: a.upJob.version else: ""),
      " msg=", a.upMsg, " playlist=", a.playlist.len, " index=", a.plIndex,
      " selected=", a.plSelected, " path=", p.path, " time=", p.timePos.formatFloat(ffDecimal, 1),
      " paused=", p.paused, " stopped=", p.stopped, " speed=", p.speed,
      " aid=", p.selectedTrack("audio"), " sid=", p.selectedTrack("sub"),
      " loop=", a.hasLoopA, "/", a.hasLoopB, "/", a.abLoop, " ", a.loopA, "-", a.loopB,
      " fs=", a.fullscreen, " zoom=", a.xf.zoom, " size=", a.window.size
  of "cfmdump":  # the Yes/Cancel question shown, and the reverse playback settings
    stderr.writeLine "confirm overlay=", a.overlay, " question=", a.cfmQuestion,
      " reverse=", a.cfg.reversePlayback, " always=", a.cfg.reversePlaybackAlways
  of "cfmanswer": a.confirmAnswer(arg == "yes")  # yes or cancel, as clicking its button
  of "embdump":
    stderr.writeLine "embed mode=", a.embMode, " overlay=", a.overlay, " msg=", a.embMsg,
      " status=", a.mkvStatus, " exe=", findMkvpropedit(a.cfg.mkvpropedit), " marks=", a.fileBookmarks.len,
      " chapters=", a.player.chapters.len, " running=", a.embProc != nil
  of "rg":  # the ReplayGain button's menu, as clicking it opens it
    a.ctxMenu = cmReplayGain
    a.menus.openContext(a.rgRect.xy, sticky = true, keep = a.rgRect, above = true)
  of "acmenu", "acaction":  # play|stop|pause [Label]: the Play, Stop or Pause button's menu, listed or an item run
    let parts = arg.split(' ', 1)
    a.ctxMenu = if parts[0] == "stop": cmStop elif parts[0] == "play": cmPlay else: cmPause
    for ch in a.buildMenu().context.children:
      if st.cmd == "acmenu": stderr.writeLine "acmenu ", ch.label, " checked=", ch.checked
      elif parts.len > 1 and ch.label == parts[1] and ch.action != nil: ch.action()
    a.ctxMenu = cmVideo
  of "acdump":
    let p = a.player
    stderr.writeLine "acdump mode=", a.afterCurrent, " keepStop=", a.cfg.stopAfterKeep,
      " keepPause=", a.cfg.pauseAfterKeep, " path=", p.path.extractFilename,
      " paused=", p.paused, " stopped=", p.stopped, " eof=", p.eofReached,
      " t=", formatFloat(p.timePos, ffDecimal, 2), " loop-file=", p.h.getStr("loop-file"),
      " held=", a.pauseOnLoad
  of "rgaction":  # Label/Sub label...: runs a ReplayGain menu item (the button's, or with
                  # "playlist/" first, the playlist's submenu)
    var path = arg.split('/')
    var node: MenuNode
    if path[0] == "playlist":
      a.ctxMenu = cmPlaylist
      node = a.buildMenu().context
      path[0] = "ReplayGain"
    else:
      a.ctxMenu = cmReplayGain
      node = a.buildMenu().context
    for name in path:
      var found: MenuNode
      for ch in node.children:
        if ch.label == name: found = ch
      if found == nil:
        stderr.writeLine "rgaction: not found: ", name, " in ", $node.children.mapIt(it.label & "|" & it.shortcut)
        node = nil
        break
      node = found
    if node != nil and node.action != nil and node.enabled: node.action()
    a.ctxMenu = cmVideo
  of "rgmenu":  # the ReplayGain menu's items (playlist: the playlist's submenu)
    a.ctxMenu = if arg == "playlist": cmPlaylist else: cmReplayGain
    var m = a.buildMenu().context
    if arg == "playlist":
      for ch in m.children.filterIt(it.label == "ReplayGain"): m = ch
    for ch in m.children:
      if ch.kind == mkSeparator: stderr.writeLine "rgmenu -"
      else: stderr.writeLine "rgmenu ", ch.kind, " ", ch.label, " | ", ch.shortcut,
        " checked=", ch.checked, " enabled=", ch.enabled, " contextual=", ch.contextual,
        (if ch.kind == mkSub: " [" & ch.children.mapIt((if it.checked: "*" else: "") & it.label).join(", ") & "]" else: "")
    a.ctxMenu = cmVideo
  of "rgdump":
    let c = a.cfg
    stderr.writeLine "rg cfg=", c.replayGain, " preamp=", c.replayGainPreamp, " fallback=",
      c.replayGainFallback, " noclip=", c.replayGainNoClip, " file=", a.currentRg,
      " button=", a.rgButton, " rect=", a.rgRect,
      (if a.rgJob.running: " job=\"" & a.rgProgressText & "\"" else: "")
    for (name, p) in [("player", a.player), ("standby", a.standby), ("lsound", a.lsound)]:
      if p != nil:
        stderr.writeLine "rg ", name, " ", ["replaygain", "replaygain-preamp", "replaygain-clip",
          "replaygain-fallback"].mapIt(it & "=" & p.h.getStr(it)).join(" ")
  of "quality":  # the quality button's menu, as clicking it opens it
    a.ctxMenu = cmQuality
    a.menus.openContext(a.qualityRect.xy, sticky = true, keep = a.qualityRect, above = true)
  of "qpick":  # video audio: the quality menu's picks, format ids ("-": Auto)
    let f = st.args.mapIt(if it == "-": "" else: it)
    a.pickQuality(a.player.path, f[0], f[1])
  of "qlang":  # a language's code: Audio Track's pick of it
    a.pickLang(a.player.path, arg)
  of "qlock":  # Video|Audio label: clicks the lock of the quality menu's item
    let was = a.ctxMenu
    a.ctxMenu = cmQuality
    let (_, qm) = a.buildMenu()
    a.ctxMenu = was
    let label = st.args[1 .. ^1].join(" ")
    for col in qm.children:
      if col.label == st.args[0]:
        for it in col.children:
          if it.label == label and it.lock != nil: it.lock()
  of "qdump":
    stderr.writeLine "quality open=", a.menus.contextOpen and a.ctxMenu == cmQuality,
      " pick=", a.ytPick.getOrDefault(a.player.path),
      " found=", a.ytQualities.getOrDefault(a.player.path),
      " format=", a.player.h.getStr("ytdl-format"), " h=", a.player.videoH,
      " acodec=", a.player.h.getStr("audio-codec-name"),
      " pos=", a.player.timePos, " paused=", a.player.paused,
      " button=", a.qualityRect, " menu=", a.menus.contextRect,
      " playing=", a.playFormat.getOrDefault(a.player.path), " auto=", a.ytAuto.getOrDefault(a.player.path),
      " wants=", a.wants(a.player.path), " rows=", $a.audioRows(a.player.path).mapIt(it.label),
      " aid=", a.player.selectedTrack("audio"), " locks=", (a.cfg.streamLockVideo, a.cfg.streamLockAudio),
      " holding=", a.holding, " opening=", a.player.opening, " source=", a.player.source.len > 0,
      " sphere=", (a.player.sphere.projection, a.player.sphere.stereo, a.player.isSpherical),
      " segs=", $a.saved.lookup(a.player.path).segs.mapIt(&"{it.start:.0f}..{it.stop:.0f}:{it.format}")
  of "ytdump":
    stderr.writeLine "ytdlp status=", a.ytStatus, " mode=", a.ytMode, " overlay=", a.overlay,
      " opening=", a.player.opening, " loaded=", a.player.loaded, " path=", a.player.path,
      " err=", a.player.loadError, " yterr=", a.ytError, " tries=", a.ytTries,
      " hooked=", a.ytHooked,
      " versions=", a.ytCurrent, "/", a.ytLatest, " msg=", a.ytMsg,
      " buffered=", a.player.buffered, " chapters=", a.player.chapters.len,
      " subs=", a.player.tracks.countIt(it.kind == "sub")
  of "saveto":  # path: File > Save, the dialog answered
    a.saveSrc = a.player.path
    a.startSave(arg)
  of "webdump":  # the open link's saved part, its saving and the standby going online
    let p = a.player
    let s = a.saved.lookup(a.ytCurrentLink)
    stderr.writeLine "web t=", p.timePos.formatFloat(ffDecimal, 3), " dur=", p.duration,
      " source=", p.source.len > 0, " part=", p.partStart, "..", p.partEnd,
      " stopped=", p.stopped, " paused=", p.paused, " dumping=", p.dumping,
      " rec=", (if a.recUrl.len > 0: $a.rec.start & ".." & $a.rec.stop else: "-"),
      " sb=", a.sbState, " handoff=", a.sbHandoff, " saved=", s.covered, "/", s.duration,
      " segs=", s.segs.len, " subs=", s.subs.len, " subsDone=", s.subsDone,
      " tracks=", p.tracks.mapIt(it.kind & $it.id & (if it.selected: "*" else: "")).join(",")
  of "dump":
    for prop in st.args:
      stderr.writeLine "dump ", prop, " = ", a.player.h.getStr(prop)
  else: stderr.writeLine "script: unknown command ", st.cmd

proc crashState(a: App): string =
  ## What crash.log tells about the moment of a crash (see crashlog). Release
  ## builds have no stack trace, so this is what points at the code: the
  ## keys of the frame that crashed and the control taking them.
  if a.player != nil: result.add "File: " & a.player.path & "\n"
  result.add "Shown: overlay " & $a.overlay & ", playlist " & $a.cfg.showPlaylist &
    ", library " & $a.cfg.showLibrary & ", subtitle editor " & $a.cfg.showSubEditor &
    ", run log " & $a.cfg.showRunLog & "\n"
  if a.menus != nil and a.menus.isOpen: result.add "A menu was open (context menu " & $a.ctxMenu & ")\n"
  let ui = a.keyUi
  if ui != nil:
    result.add "Focused control: " & ui.focusId & "\n"
    if ui.window != nil:
      var pressed, held: seq[string]
      for b in Button:
        if ui.window.buttonPressed[b]: pressed.add $b
        elif ui.window.buttonDown[b]: held.add $b
      result.add "Keys and buttons pressed in that frame: " & pressed.join(" ") &
        "; held from before: " & held.join(" ") & "\n"

proc main() =
  installCrashLog(configDir(), AppName & " " & AppVersion)
  discard setlocale(LC_NUMERIC, "C")
  when defined(windows): attachStdio()
  let a = App(plIndex: -1, plSelected: -1, tabs: @[newTab(DefaultName, scratch = true)],
    optionsDlg: newOptionsDialog(),
    cmdDlg: newCmdDialog(), pickDlg: newPickDialog(), tkCorrection: true)
  crashlog.snapshot = proc (): string = a.crashState
  a.cfg = loadConfig()
  # Enable reverse playback starts off, whatever the last session left,
  # unless its Always is on.
  if not a.cfg.reversePlaybackAlways: a.cfg.reversePlayback = false
  # Hidden libraries start out of sight: Show Hidden Libraries off, a hidden
  # library left listed giving way to All, and the search's hidden tag and
  # within: tags naming one dropped.
  block:
    let shown = a.cfg.libraries.filterIt(it.name == a.cfg.libraryShown)
    if shown.len > 0 and shown[0].hidden:
      a.cfg.libraryShown = ""
      a.cfg.libraryFolder = ""
    a.cfg.libraryShowHidden = false
    if not a.cfg.librarySearchWithin:
      # in: named libraries before it named folders.
      a.cfg.librarySearch = withinFromIn(a.cfg.librarySearch, a.cfg.libraries)
      a.cfg.librarySearchWithin = true
    a.cfg.librarySearch = withoutHidden(a.cfg.librarySearch, a.cfg.libraries)
  discard a.cfg.reloadRecent()
  a.script = loadScript()
  randomize()
  let params = commandLineParams()
  let files = params.stripRenderArgs.filterIt(it notin [ResumeArg, NewPlayerArg]).mapIt(
    if it.contains("://"): it else: it.absolutePath)
  # Restarted into an update: what it was doing comes back.
  let (resumed, rs) = if ResumeArg in params: takeResume() else: (false, ResumeState())
  removeOld()
  # An AppImage's launcher entry follows it when it's moved or renamed.
  when defined(linux): discard integrate(always = false)
  # Debug scripts must not hand their files to (or take files from) a real
  # player the user has open.
  # (MMP_INSTANCE_DIR lets them share among themselves.)
  let scripted = a.script.steps.len > 0
  let shares = not scripted or existsEnv("MMP_INSTANCE_DIR")
  # One launch at a time looks for a running player and, finding none,
  # becomes it: files selected together in a file manager can start a
  # player each at once, and the first must be listening when the others look.
  var launch = if shares: lockLaunch() else: LaunchLock()
  if files.len > 0 and a.cfg.openMode == omSamePlayer and shares and
     NewPlayerArg notin params and forwardToRunning(files):
    launch.unlock()
    return
  a.scripted = not shares
  if shares: a.instance = startServer()
  launch.unlock()
  if not scripted: updateRegistration()
  # Debug scripts only see other players in a folder of their own.
  if not scripted or existsEnv("MMP_SYNC_DIR"): a.peers = startPeerNet()
  a.positions = loadPositions()
  a.positionsAt = positionsStamp()
  a.subScales = loadSubScales()
  a.subDelays = loadSubDelays()
  a.bookmarks = loadBookmarks()
  a.equalizers = loadEqualizers()
  if a.cfg.seedPresets(): a.cfg.save()
  a.commands = loadCommandLines()
  if a.cfg.rememberTransform:
    let t = a.cfg.transform
    a.xf = VideoTransform(pan: vec2(t.panX, t.panY), rotation: t.rotation,
      zoom: t.zoom, scaleX: t.scaleX, scaleY: t.scaleY)
  # vsync off: under XWayland the NVIDIA driver can block glXSwapBuffers for
  # whole seconds when KWin withholds frame callbacks (hidden/occluded window),
  # freezing UI and video. The compositor presents our buffers tear-free, mpv
  # paces video frames, and UI-only redraws are rate-capped in the main loop.
  # The run log always starts closed. A window saved with it open was taller
  # by its height: that comes off, so the video keeps its size.
  let logH = if a.cfg.showRunLog: int32(round(a.runLogHeight * a.uiScale)) else: 0'i32
  a.cfg.showRunLog = false
  let c = a.cfg
  let minSize = if c.compactMode: MinCompactWindow else: MinWindow
  let startSize =
    if c.rememberWindowSize and c.windowW >= minSize.x and c.windowH >= minSize.y:
      ivec2(c.windowW.int32, max(minSize.y, c.windowH.int32 - logH))
    else: ivec2(1024, 640)
  # Ties the window to majestic-media-player.desktop (taskbar icon, audio
  # stream matching), whatever the binary is called.
  when defined(linux): x11ClassName = "majestic-media-player"
  try:
    a.window = newWindow(AppName, startSize, vsync = false)
    makeContextCurrent(a.window)
    loadExtensions()
    if glGetString(GL_VERSION) == nil: raise newException(ValueError, "no OpenGL context")
  except CatchableError as e:
    # The GPU couldn't open the window (its memory full, say): the CPU can.
    if cpuWanted: raise
    stderr.writeLine "GPU rendering failed (", e.msg, "): starting on the CPU"
    if resumed: rs.save()  # taken: for the restart to take
    a.instance.close()
    a.peers.close()
    try:
      startProcess(selfExe(), args = params.stripRenderArgs & (RenderArg & "cpu"),
        options = {poParentStreams, poDaemon}).close()
    except OSError as e: stderr.writeLine "cannot restart: ", e.msg
    return
  a.window.icon = appIcon()
  a.window.initMainWindow()
  a.media = newMediaControls(a.window)
  a.globalKeys = newGlobalKeys(a.window)
  if c.compactMode: a.window.setDecorated(false)
  when defined(windows): setDialogOwner(a.window.getHWND)
  else:
    let window = a.window
    setDialogOwner(window.windowId, proc (pid: int): bool = window.adoptDialog(pid))
  a.window.disableVsync()
  if c.rememberWindowPos and c.windowW > 0:
    # Only onto a monitor that still exists.
    let p = ivec2(c.windowX.int32, c.windowY.int32)
    let m = monitorAt(p + ivec2(40, 40))
    if p.x + 40 >= m.pos.x and p.y + 40 >= m.pos.y and
       p.x + 40 < m.pos.x + m.size.x and p.y + 40 < m.pos.y + m.size.y:
      a.window.moveFrame(p)
  if resumed:
    if rs.windowW >= minSize.x and rs.windowH >= minSize.y:
      let size = ivec2(rs.windowW.int32, max(minSize.y, rs.windowH.int32 - logH))
      # Maximized next, which the side column takes as a resize, as it did.
      if rs.maximized: a.window.setClientSize(size) else: a.ownResize(size)
      a.window.moveFrame(ivec2(rs.windowX.int32, rs.windowY.int32))
    if rs.maximized: a.window.maximized = true
    let t = rs.transform
    a.xf = VideoTransform(pan: vec2(t.panX, t.panY), rotation: t.rotation,
      zoom: t.zoom, scaleX: t.scaleX, scaleY: t.scaleY)

  let scale = a.uiScale
  let (img, atlas) = buildAtlas(scale)
  (a.atlasImg, a.atlas) = (img, atlas)
  a.sk = newSilky(a.window, img, atlas)
  a.sk.uiScale = scale
  a.sk.atlasScale = scale
  a.ui = newUi(a.sk, a.window)
  a.window.setAspectHints(0, ivec2(0, 0), a.minWindow)
  a.menus = newMenuSystem()
  a.avsMenus = newMenuSystem()
  a.optMenus = newMenuSystem()
  a.library = newLibIndex()
  a.cfg.seedLibraries()
  a.libConfigured = a.cfg.libraries
  a.library.configure(a.cfg.libraries)
  if a.cfg.showLibrary: a.library.activate()
  a.quad = newQuadRenderer()

  a.player = newPlayer(a.cfg.volume, a.cfg.muted, a.cfg.showOsd)
  removeDownloads()
  setSaveDir(a.cfg.webDir.expandPath)
  a.saved = loadSaveIndex()
  a.linkInfos = loadLinkInfos()
  a.pruneSaved()
  a.applyLoop()
  try:
    a.standby = newPlayer(a.cfg.volume, true, a.cfg.showOsd)
    a.standby.hidden = true
  except MpvError as e:
    stderr.writeLine "seamless loops disabled: ", e.msg
    a.standby = nil
  # Saved quick covers, added as files open (the standby's, once it plays).
  a.sweepQuickCovers()
  let quickFor = proc (path: string): string = a.quickCoverHook(path)
  a.player.quickCoverFor = quickFor
  if a.standby != nil: a.standby.quickCoverFor = quickFor
  a.applyNoVideo()
  a.hookYtdlp()
  try:
    a.lsound = newLoopSound(a.cfg.volume)
  except MpvError as e:
    stderr.writeLine "seamless loop sound disabled: ", e.msg
    a.lsound = nil
  # After the standby and the loop sound exist: their ReplayGain must match.
  a.syncSettings()
  try:
    a.preview = newPreview()
  except MpvError as e:
    stderr.writeLine "seek preview disabled: ", e.msg
    a.preview = nil
  try:
    a.osdLayer = newOsdLayer()
    a.osdLayer.initRender()
  except MpvError as e:
    stderr.writeLine "OSD layer disabled (OSD follows pan/rotate/zoom): ", e.msg
    a.osdLayer = nil

  # Any input schedules redraws for a short while (hover effects, tooltips).
  let touch = proc () = a.dirtyUntil = now() + 1.2
  a.window.onMouseMove = touch
  a.window.onScroll = proc () =
    touch()
    a.inputPending = true
  a.window.onButtonPress = proc (b: Button) =
    touch()
    a.inputPending = true
  a.window.onButtonRelease = proc (b: Button) =
    touch()
    a.inputPending = true
  a.window.onResize = proc () = touch()
  a.window.onRune = proc (r: Rune) =
    touch()
    a.ui.typedPending.add $r
    a.inputPending = true
  # Windy reports a drop one file at a time; gather them so the whole drop
  # becomes one playlist (or one insertion when dropped on the playlist).
  a.window.onFileDrop = proc (path: string, data: string) =
    touch()
    if a.dropped.len == 0: a.dropAt = a.window.mousePos.vec2 / a.sk.uiScale
    a.dropped.add path
  a.window.onFocusChange = proc () =
    touch()
    # Popups take no focus, so focus moving elsewhere means a click outside
    # the app (or Alt+Tab): dismiss menus like a toolkit would. Checked a bit
    # later in the loop, since activating the window by clicking the menu bar
    # can produce a brief focus-out that must not close the menu just opened.
    a.focusLostAt = if a.window.focused: 0.0 else: now()
    a.dirtyUntil = now() + 0.5

  a.rdForNow = startedLow
  a.rdStart = now()
  a.rdNote = rendererNote()
  # The playlists, without playing: Play starts the entry that was current.
  a.loadTabs()
  if resumed: a.resumeState(rs)
  elif files.len > 0: a.openFromOutside(@[files])

  var lastFrame = 0.0
  proc enableRunes() =
    # Silky's own text-input layer (unused here) switches rune input off at
    # the end of every UI frame and on focus changes; without it Windy drops
    # typed characters, so turn it back on before reading events.
    a.window.runeInputEnabled = true
    if a.optWin != nil: a.optWin.runeInputEnabled = true
    if a.renWin != nil: a.renWin.runeInputEnabled = true
    if a.jmpWin != nil: a.jmpWin.runeInputEnabled = true
    if a.cmdWin != nil: a.cmdWin.runeInputEnabled = true
    if a.pickWin != nil: a.pickWin.runeInputEnabled = true
    if a.syncWin != nil: a.syncWin.runeInputEnabled = true
    if a.tagWin != nil: a.tagWin.runeInputEnabled = true
    if a.avsWin != nil: a.avsWin.runeInputEnabled = true
    if a.ytWin != nil: a.ytWin.runeInputEnabled = true
    if a.embWin != nil: a.embWin.runeInputEnabled = true
    if a.cfmWin != nil: a.cfmWin.runeInputEnabled = true
    if a.upWin != nil: a.upWin.runeInputEnabled = true
    if a.eqWin != nil: a.eqWin.runeInputEnabled = true

  proc step(): bool =
    ## One pass of the main loop after reading events; false when there was
    ## nothing to draw.
    if a.dropped.len > 0:
      a.dropFiles(a.dropped)
      a.dropped.setLen 0
    # Unshielded but deaf (another player listened when we tried): take
    # over once it's gone.
    if a.instance == nil and not a.shielded and not a.scripted and
       now() - a.instanceRetry > 2:
      a.instanceRetry = now()
      var launch = lockLaunch(wait = 0)  # a launch deciding meanwhile: next time
      if launch.held: a.instance = startServer()
      launch.unlock()
    let incoming = a.instance.poll().mapIt(
      it.mapIt(if it.contains("://"): it else: it.absolutePath))
    if incoming.len > 0 and a.playlistLocked:
      # The master's playlist rules; the files go there.
      a.peers.send(a.syncMaster, @["open"] & incoming.concat)
      a.osd("Opening in the synchronization master")
    elif incoming.len > 0:
      a.closeDialogs()
      a.ui.focusId = ""
      a.openFromOutside(incoming)
      a.window.activate()
      a.dirtyUntil = now() + 0.5
    if a.menus.pollInput(): a.dirtyUntil = now() + 1.2
    if a.avsMenus.pollInput(): a.dirtyUntil = now() + 1.2
    if a.optMenus.pollInput(): a.dirtyUntil = now() + 1.2
    if takeFrameReady(): a.frameFlag = true
    if takePreviewReady(): a.previewFlag = true
    if takeOsdReady(): a.osdFlag = true
    let peerNews = a.pollPeers()
    let changed = a.player.pollEvents() or peerNews
    a.adoptGapless()
    a.seamlessLoop()
    a.loopSound()
    a.placeLoopEnd()
    a.pingPong()
    a.keepLoneLoop()
    a.turnTick()
    a.loopFrames()
    a.stepFrames()
    a.bridgeFrames()
    a.releaseStandby()
    a.pollProbe()
    a.pollWaveform()
    a.probePickFiles()
    a.pollMediaKey()
    a.syncEqualizer()
    a.preview.pollEvents()
    a.preview.releaseIdle()
    a.pollDialog()
    a.reportShots()
    a.pollJobs()
    a.pollYtdlp()
    a.pollWebSave()
    a.pollSave()
    a.pollReplayGain()
    a.autosavePlaylist()
    a.pollEmbed()
    a.pollUpdate()
    a.pollThumbnail()
    a.pollBoard()
    a.watchVram()
    for st in a.script.due: a.runScriptStep(st)
    if a.script.next < a.script.steps.len: a.dirtyUntil = now() + 0.5

    if a.player.justLoaded and a.reopening:
      # The same file again (pingPong, or its tags saved): its added tracks
      # and choices back, and its title as it may be now.
      a.player.justLoaded = false
      a.reopening = false
      a.updateTitle()
      let have = a.player.externalFiles
      for t in a.reopenTracks:
        if t.file notin have: a.player.h.command(t.kind & "-add", t.file, "auto")
      for (prop, id) in a.reopenSel:
        a.player.h.setProp(trackProp(prop), if id == 0: "no" else: $id)
    if a.player.justLoaded and a.resuming:
      # Restarted into an update: the file as it was left.
      a.resuming = false
      let r = a.resume
      let have = a.player.externalFiles  # found by mpv itself (sub-auto...)
      for t in r.tracks:
        if t.file notin have: a.player.h.command(t.kind & "-add", t.file, "auto")
      for (prop, id) in [("aid", r.aid), ("sid", r.sid), ("vid", r.vid)]:
        a.player.h.setProp(trackProp(prop), if id == 0: "no" else: $id)
      if r.speed != 1: a.player.h.setProp("speed", r.speed)
      if r.stopped: a.player.stop()
      (a.loopA, a.hasLoopA, a.loopB, a.hasLoopB) = (r.loopA, r.hasLoopA, r.loopB, r.hasLoopB)
      a.abLoop = r.abLoop and a.loopReady
      a.applyAbLoop()
    if a.player.justLoaded and a.qualitySwitch:
      # The same link in another quality: as it was, window and all.
      a.player.justLoaded = false
      a.qualitySwitch = false
      if a.stopOnLoad:
        a.stopOnLoad = false
        a.player.stop()
    if a.player.justLoaded:
      a.player.justLoaded = false
      a.forgotPath = ""  # opened again: remembered again
      if a.player.resumeDropped:
        # Its remembered time, of before Options left out files this short:
        # it started from the beginning instead, forgotten.
        a.player.resumeDropped = false
        a.resumedAt = 0
        a.positions = loadPositions()
        a.positions.del(a.player.path)
        a.positions.save()
        a.positionsAt = positionsStamp()
      if a.stopOnLoad:  # gone online at Stop
        a.stopOnLoad = false
        a.player.stop()
      let held = a.pauseOnLoad  # Pause after current
      if held:
        a.pauseOnLoad = false
        a.player.h.setProp("pause", true)
      a.resetLook()
      a.lookDragging = false
      a.updateTitle()
      # The master moved to another file: the group follows to its start time.
      if not a.isSlave:
        a.syncSend("seek", $a.resumedAt, "true")
        if held: a.syncSend("pause", $a.resumedAt)
        else: a.syncSend("play")
      if a.resumedAt > 0:
        a.osd("Resumed at " & fmtTime(a.resumedAt, dur = a.player.duration))
        a.resumedAt = 0
      a.hintsKey = ""
      if a.cfg.autoFitWindow: a.fitPending = true
    if a.fitPending and a.player.hasVideo:
      a.fitPending = false
      a.fitWindowToVideo()
    a.queueGapless()
    a.handleEof()
    a.settleEnd()
    # Re-checked every iteration while unfocused, so menus opened or kept
    # open after the focus left still close. The grace period also counts
    # from the opening, as the click that opens a menu on an inactive window
    # activates it a moment later. A press held on a popup is spared, so a
    # focus blip from clicking it can't swallow the item.
    if not a.menus.isOpen: a.menuOpenedAt = 0
    elif a.menuOpenedAt == 0: a.menuOpenedAt = now()
    if a.focusLostAt > 0 and now() - max(a.focusLostAt, a.menuOpenedAt) > 0.15 and
       not a.window.focused and a.menus.isOpen and
       not (pointerButtonsDown() and a.menus.pointerOverPopup(a.ui)):
      a.menus.close()
      a.dirtyUntil = now() + 0.5
    # Visualizers' menus: the same, for its window.
    if not a.avsMenus.isOpen: a.avsMenuOpenedAt = 0
    elif a.avsMenuOpenedAt == 0: a.avsMenuOpenedAt = now()
    if a.avsMenus.isOpen and a.avsWin != nil and not a.avsWin.focused and
       now() - a.avsMenuOpenedAt > 0.15 and
       not (pointerButtonsDown() and a.avsMenus.pointerOverPopup(a.avsUi)):
      a.avsMenus.close()
      a.dirtyUntil = now() + 0.5
    # Options' menus: the same, for its window.
    if not a.optMenus.isOpen: a.optMenuOpenedAt = 0
    elif a.optMenuOpenedAt == 0: a.optMenuOpenedAt = now()
    if a.optMenus.isOpen and a.optWin != nil and not a.optWin.focused and
       now() - a.optMenuOpenedAt > 0.15 and
       not (pointerButtonsDown() and a.optMenus.pointerOverPopup(a.optUi)):
      a.optMenus.close()
      a.dirtyUntil = now() + 0.5
    # Ctrl, Shift and Alt held as a window gains focus, and their release.
    if now() - a.modSyncAt >= 0.03:
      a.modSyncAt = now()
      for w in [a.window, a.optWin, a.renWin, a.jmpWin, a.cmdWin, a.pickWin, a.syncWin, a.ytWin, a.embWin,
                a.cfmWin, a.upWin, a.eqWin, a.tagWin, a.avsWin, a.typesWin]:
        if w != nil and w.focused and w.syncModifiers():
          a.inputPending = true
          a.dirtyUntil = max(a.dirtyUntil, now() + 0.1)
    a.pollLibrary()
    a.pollSubEditor()
    a.applyOnTop()
    a.applyKeepAwake()
    a.syncMediaControls()
    a.syncGlobalKeys()
    a.updateAspectHints()
    a.autosave()

    let t = now()
    a.pollVideoFrame()
    a.pollTracker()
    a.pollAvs()
    a.pollQuickCover()
    a.pollAnimCover()
    a.updateOsdApart()
    a.stateOsd()
    let wantDraw = a.renderNow or a.lfDue or a.previewFlag or a.osdFlag or changed or t < a.dirtyUntil or
      t - lastFrame > 0.25 or a.dialog != nil and t - lastFrame > 0.1
    # Due video frames and input draw immediately (a skipped frame would lose
    # the press); other UI-only redraws are capped at ~240 fps.
    let needDraw = wantDraw and
      (a.renderNow or a.lfDue or a.inputPending or t - lastFrame >= 1 / 240)
    if needDraw:
      a.inputPending = false
      a.handleKeys()
      a.frame()
      a.syncSettings()
      lastFrame = t
    needDraw

  var polling, stepping = false
  var pollAt = 0.0
  when defined(windows):
    # Dragging a title bar or a border holds the thread in Windows' own loop,
    # inside pollEvents: step from there, so video and drawing carry on.
    whileModal(proc () =
      if not polling or stepping or now() - pollAt < 0.008: return
      stepping = true
      discard step()
      # Handled: the main loop mustn't handle it again once pollEvents returns.
      for w in [a.window, a.optWin, a.renWin, a.jmpWin, a.cmdWin, a.pickWin, a.syncWin, a.ytWin, a.embWin,
                a.cfmWin, a.upWin, a.eqWin, a.tagWin, a.avsWin]:
        if w != nil: w.clearFrameInput()
      enableRunes()
      stepping = false)

  while true:
    # Unsaved subtitles: asked about first.
    if a.window.closeRequested and a.seQuitBlocked(): a.window.closeRequested = false
    if a.window.closeRequested: break
    enableRunes()
    polling = true
    pollAt = now()
    pollEvents()
    polling = false
    if not step(): sleep(1)

  if a.overlay == ovOptions: a.closeOptions(false)
  if a.ytCaps.running: a.ytCaps.stop()
  a.board.cancel()
  a.ytStyling.cancel()
  if a.ytSubs.running: a.ytSubs.stop()
  if a.ytList.running: a.ytList.stop()
  if a.ytInfo.running: a.ytInfo.stop()
  if a.upJob.running: a.upJob.stop()
  a.cancelSave()
  a.recordEnd()  # mpv closes the file as it shuts down
  # The waveform's ffmpeg goes: following a file, its worker waits in a read
  # that holds its stream's lock, which exit() waits for (to flush it).
  waveform.cancel()
  if a.eqUnsaved.len > 0: a.saveEqualizer()
  a.saved.save()
  a.saveLinkInfos()
  a.savePosition()
  a.autosavePlaylist(force = true)
  a.rememberState()
  # Ping-Pong goes off with Repeat off when Majestic closes, so the next
  # session doesn't start with it on unseen; a restart (an update, another
  # renderer) keeps the session as it was.
  if not a.cfg.repeatForever and not (a.upRestart or a.rdRestart.len > 0):
    a.cfg.repeatPingPong = false
  a.cfg.save()
  a.library.save()
  if a.upRestart or a.rdRestart.len > 0: a.saveResume()
  a.instance.close()
  a.peers.close()
  a.globalKeys.close()
  for c in a.children: c.close()
  if a.avs != nil: a.avs.close()
  if a.preview != nil:
    if a.preview.render != nil: mpv_render_context_free(a.preview.render)
    mpv_terminate_destroy(a.preview.h)
  for p in [a.player, a.standby, a.rb]:
    if p != nil:
      if p.render != nil: mpv_render_context_free(p.render)
      mpv_terminate_destroy(p.h)
  if a.lsound != nil: mpv_terminate_destroy(a.lsound.h)
  if a.osdLayer != nil:
    mpv_render_context_free(a.osdLayer.render)
    mpv_terminate_destroy(a.osdLayer.h)
  # The windows go now, not when the process is gone: a library thread
  # waiting on a share that never answers keeps the process (and the
  # windows with it, frozen) around until the share does.
  for w in [a.window, a.optWin, a.renWin, a.jmpWin, a.cmdWin, a.pickWin, a.syncWin, a.ytWin, a.embWin,
            a.cfmWin, a.upWin, a.eqWin, a.tagWin, a.avsWin, a.typesWin]:
    if w != nil and w.visible: w.visible = false
  pollEvents()
  if a.upRestart: relaunch()
  elif a.rdRestart.len > 0: relaunch(RenderArg & a.rdRestart)

when isMainModule:
  main()
