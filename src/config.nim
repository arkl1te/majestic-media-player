## Persistent settings, stored at ~/.config/majestic-media-player/config.json.

import std/[os, strutils, tables, sequtils, math, algorithm, times, json]
import jsony, crunchy/sha256
import vgmexts
export vgmexts

const DefaultGroupPattern* = "%artist% - [%year% - ]%album%"
  ## the playlist's groups: the year only when the file has one

type
  FrameMode* = enum
    fmHalf, fmFull, fmDouble, fmStretch, fmFit

  OnTopMode* = enum
    otDefault, otAlways, otWhilePlaying, otWhilePlayingVideo

  RepeatMode* = enum
    rmFile, rmPlaylist

  PlaylistField* = enum
    ## A playlist column, and what sorting by it goes by.
    pfName, pfFilename, pfDuration, pfSize, pfDimensions, pfAudioBitrate,
    pfTrack, pfDisc, pfArtist, pfYear, pfAlbum

  OpenMode* = enum
    omSamePlayer, omNewPlayer

  StreamQuality* = enum
    ## Options > Playback > Online > Bandwidth: what yt-dlp fetches of a link.
    sqBest, sqLimit, sqLowest, sqAudioOnly

  RenderMode* = enum
    ## Options > System > Rendering: GPU or CPU (the software renderer).
    rdPreferGpu   ## the GPU; the CPU while it has too little memory to start on
    rdAdaptive    ## back and forth, as the GPU's memory runs short and frees up
    rdCpu         ## the CPU, always

  ReplayGainMode* = enum
    ## Options > Playback > ReplayGain: which of a file's gains is applied.
    rgOff, rgTrack, rgAlbum

  AvsCycleOrder* = enum
    ## Visualizers' Cycle presets: which preset comes next.
    acShuffle = "shuffle"         ## each preset turned on once, in a random order, then again
    acIncremental = "incremental" ## Next's order (the menu's list)
    acDecremental = "decremental" ## Previous's

  AfterPlayback* = enum
    apNothing, apNextInFolder, apMonitorOff, apExit, apSleep, apHibernate,
    apShutdown, apLogOff, apLock

  LibraryKind* = enum
    ## Options > Libraries: the file types a library lists.
    lkAudio = "audio", lkVideo = "video", lkAll = "all", lkCustom = "custom"

  LibraryGrouping* = enum
    ## Group by Folder as last ticked or unticked with the library shown;
    ## never: as All's (libraryGroupFolders).
    lgAsAll = "asAll", lgFolders = "folders", lgFlat = "flat"

  Library* = object
    ## A library of the Library panel: folders (walked with their subfolders)
    ## and files, in the order Options lists them.
    name*: string
    paths*: seq[string]
    kind*: LibraryKind = lkAll
    exts*: seq[string]             # lkCustom's types, lower case, no dot
    hidden*: bool                  # left out of the panel's list, of All and of searches
    nameParents*: Table[string, int]  # a listed folder's (normPath) parent named beside it, as
                                      # folders up (Name After); not there: automatic
    grouping*: LibraryGrouping     # its files under a header per folder or not (Group by Folder)

  SavedTransform* = object
    ## Pan, rotate & zoom state, kept when "Remember last pan, rotation
    ## and zoom" is on.
    panX*, panY*, rotation*: float
    zoom*: float = 1
    scaleX*: float = 1
    scaleY*: float = 1

  AddedKey* = object
    ## Options > Keys: a key the user added (Add) to a command, besides the
    ## command's own keys. Only these can be global.
    action*: string                # command id, "" until one is picked
    key*: string                   # "Ctrl+Alt+P", "" until one is pressed
    global*: bool                  # works while other programs have the keyboard

  Config* = object
    recentFiles*: seq[string]
    recentTitles*: Table[string, string]  # its links' titles
    lastDir*: string
    volume*: float = 100
    muted*: bool
    equalizerOn*: bool = false     # its gains apply; they're kept and edited either way
    equalizerGains*: seq[float]    # dB per band (player.EqFreqs); missing bands are 0
    equalizerMinGain*: float = -12 # dB at the bottom of its sliders (the top is +12)
    compactMode*: bool = false     # no window frame and no menu bar
    showSeekBar*: bool = true
    seekWaveform*: bool = false    # the seek bar shows the sound's waveform
    waveformHeight*: float = 64    # pixels, the seek bar's height with it, dragged up by its top edge
    seekMarks*: bool = true        # chapters, bookmarks and loop marks drawn on the seek bar
    loopSnapBookmarks*: bool = true  # Edit Loop's Snap to: loop marks dragged snap to bookmarks,
    loopSnapChapters*: bool = true   # to chapters,
    loopSnapKeyframes*: bool = false # to the video's I-frames (keyframes),
    loopSnapZero*: bool = false      # to the sound's zero crossings,
    loopSnapEnds*: bool = false      # and to the file's start and end
    bmSnapLoop*: bool = true         # Edit Bookmark's Snap to: the bookmark dragged snaps to loop marks,
    bmSnapChapters*: bool = true     # to chapters,
    bmSnapKeyframes*: bool = false   # to the video's I-frames,
    bmSnapZero*: bool = false        # to the sound's zero crossings,
    bmSnapEnds*: bool = false        # and to the file's start and end
    showControls*: bool = true
    showStatus*: bool = true
    showPlaylist*: bool = false
    playlistWidth*: float = 300    # pixels, changed by dragging its left edge
    playlistTabsSide*: bool = false # the playlists in a column left of the entries, not tabs above them
    playlistSideWidth*: float = 150 # pixels, that column's width, changed by dragging its right edge
    playlistSideCollapsed*: bool = false # that column hidden; the arrow on the panel's left edge restores it
    playlistColumns*: seq[PlaylistField]   # shown, left to right; set by loadConfig when empty
    playlistColumnWidths*: Table[string, float]  # pixels, by field name: the columns resized by hand
    playlistColumnOrder*: seq[PlaylistField]  # every column, hidden ones too, as the header's menu lists them
    playlistShowSize*: bool = false        # older versions' columns, read once into playlistColumns
    playlistShowDimensions*: bool = false
    playlistCursorFollows*: bool = true    # the selection moves to the entry that plays
    playlistShowMillis*: bool = false      # the Duration column as HH:MM:SS.mmm
    playlistGroups*: bool = false          # a header over each run of entries whose playlistGroupPattern reads the same
    playlistGroupPattern*: string = DefaultGroupPattern  # foobar2000 title formatting (folderpics.formatTitle)
    playlistGroupPatterns*: seq[string] = @[DefaultGroupPattern]  # kept for the Grouping pattern's dropdown, each one an item of the playlist header's Groups menu
    showRunLog*: bool = false
    plugins*: Table[string, bool]  # View > Plugins...: on or off by plugin id; not there: its default
    pluginSettings*: Table[string, JsonNode]  # each plugin's own settings (an object), by plugin id
    showSubEditor*: bool = false
    subEditorHeight*: float = 300  # pixels, changed by dragging its bottom edge
    subFindCase*: bool = false     # the subtitle editor's search matches case
    subEditorSeek*: bool = true    # selecting a line in the subtitle editor seeks the video there
    seededPresets*: seq[string]    # preset command lines already offered once
    runLogHeight*: float = 200     # pixels, changed by dragging its bottom edge
    libraries*: seq[Library]       # Options > Libraries, in its order
    librariesSeeded*: bool         # the default libraries were added once
    showLibrary*: bool = false
    libraryHeight*: float = 280    # pixels, the panel's height under the playlist, dragged by its top edge
    libraryListWidth*: float = 110 # pixels, the libraries' column, dragged by its right edge
    libraryShowHidden*: bool = false
    libraryShown*: string = ""     # the library listed ("" = All)
    libraryFolder*: string = ""    # of it, the folder listed (its tree's), "" for the whole library
    libraryExpanded*: seq[string]  # the tree's nodes shown expanded: "<library>\n<folder>", folder "" for the library
    librarySort*: string = "pfName"  # the PlaylistField the Library panel is sorted by
    libraryColumns*: seq[PlaylistField]  # its columns, left to right; set by loadConfig when empty
    libraryColumnWidths*: Table[string, float]  # pixels, by field name: the columns resized by hand
    libraryColumnOrder*: seq[PlaylistField]  # every column, hidden ones too, as the header's menu lists them
    numberWidthsDropped*: bool  # the number columns' widths older versions saved (the last column's
                                # stretched to fill the panel, others cut by it) were dropped, once
    libraryShowMillis*: bool = false # its Duration column as HH:MM:SS.mmm
    libraryGroupFolders*: bool = false  # its files under a header per folder
    libraryCollapsed*: seq[string]  # the folder groups shown collapsed, by their headers' labels
    librarySortDescending*: bool = false
    librarySearch*: string = ""
    librarySearchWithin*: bool = false  # its in: tags naming libraries were made within: (once, as in: names folders since)
    libraryAskTrash*: bool = true  # Delete in the Library asks before moving its selected files to the trash
    libraryCursorFollows*: bool = false  # the Library's selection moves to the file that plays, when it lists it
    showOsd*: bool = true
    frameMode*: FrameMode = fmFit
    aspectOverride*: string = ""   # "" = original, else "4:3", "16:9", ...
    preserveAspect*: bool = true
    onTop*: OnTopMode = otDefault
    repeatForever*: bool = false
    repeatPingPong*: bool = false  # loops turn around at either end
    reversePlayback*: bool = false # the Play button turns playback around while playing
    reversePlaybackAlways*: bool = false # reversePlayback kept on at start (else off at every start)
    repeatMode*: RepeatMode = rmPlaylist
    stopAfterKeep*: bool = false   # Stop after current stays on once it has stopped
    pauseAfterKeep*: bool = false  # Pause after current stays on once it has paused
    # Options > Player
    uiScale*: float = 100          # percent
    openMode*: OpenMode = omSamePlayer
    osdTimestamp*: bool = false
    osdScale*: float = 1           # OSD text size multiplier
    osdScaleByWindow*: bool = true # OSD text grows and shrinks with the video frame
    showMillis*: bool = false      # timestamps as HH:MM:SS.mmm
    showRemaining*: bool = false   # status/OSD time as -remaining / duration
    showFrames*: bool = false      # the frame number left of the status/OSD time
    syncOffsetSeconds*: bool = false  # Synchronize > Properties: the offset in seconds, not frames
    tagPatterns*: seq[string]          # playlist Properties > Autofill: patterns used, latest first
    tagNumberTotal*: bool = true       # Autofill track numbers: set Total Tracks too
    tagNumberPad*: bool = true         # and write them with two digits
    tagColumnWidths*: Table[string, float]  # Autofill's preview columns resized by hand, by field
    showAllShortcuts*: bool = false  # status bar hints include view toggles and pan/rotate/scale
    paletteRecent*: seq[string]      # command palette: commands run, latest first ("View › Seek Bar")
    autoFitWindow*: bool = true
    sphereDragMovesWindow*: bool = false  # 360° video: drag moves the window, Ctrl+drag looks around
    rememberTime*: bool = false
    rememberTimeLimit*: bool = true    # and then only for files longer than rememberTimeMinutes:
    rememberTimeMinutes*: int = 10     # songs skimmed through always start from the beginning
    rememberWindowPos*: bool = false
    rememberWindowSize*: bool = false
    rememberTransform*: bool = false
    rememberPlaylist*: bool = false
    bookmarksAsChapters*: bool = false  # chapter steps also stop at bookmarks
    bookmarkPreview*: bool = false # Edit Bookmark seeks to the time it shows
    titleFullPath*: bool = false
    titleUseMediaTitle*: bool = true
    # Options > Player > Paths
    screenshotDir*: string = ""    # "" = ~/Pictures (or home)
    screenshotNoAsk*: bool = false # save straight into screenshotDir
    openDir*: string = ""          # "" = the playing file's folder, else lastDir
    assocShowAll*: bool = false    # Options > Formats lists every type the player opens,
                                   # those the MIME database lacks too (given its own)
    assocBuiltInOnly*: bool = false  # Options > Formats lists the player's own types alone,
                                     # none a plugin adds
    mkvpropedit*: string = ""      # "" = found automatically (mkvtoolnix.findMkvpropedit)
    ytdlp*: string = ""            # "" = found automatically (ytdlp.findYtdlp)
    # Options > Player > Keys
    keys*: Table[string, string]   # command id -> "Home|0" ("" = none); only changed keys
    addedKeys*: seq[AddedKey]      # keys added with Add, in their order
    # Options > Playback
    keepDisplayOn*: bool = true    # inhibit screen blanking while video plays
    rateStep*: float = 0.25
    seekStep*: float = 5           # seconds (set in milliseconds in Options)
    sampleStep*: int = 1000        # samples the frame keys step without a picture
    volumeStep*: float = 5
    seekPreview*: bool = true
    snapWithShift*: bool = false   # off: snap unless Shift; on: only with Shift
    snapDistance*: float = 8       # pixels
    subLangs*: string = ""         # "eng, jpn": preferred subtitle languages
    audioLangs*: string = ""
    signInCookies*: string = "auto"  # browser yt-dlp signs in with for links that ask to:
                                     # "auto" (each installed in turn), "none", or a
                                     # --cookies-from-browser value ("brave", "firefox:...")
    streamQuality*: StreamQuality = sqBest
    streamMaxHeight*: int = 1080   # sqLimit: tallest video fetched, in lines
    streamMaxFps30*: bool = false  # skip 60 fps formats
    streamSmallAudio*: bool = false  # the lowest-bitrate audio instead of the best
    streamOnSave*: bool = true     # File > Save and command lines download alike
    streamLockVideo*: string = ""  # the quality menu's locks, for every link: the video
                                   # quality ("1080p60", when offered) or "auto"; "" none
    streamLockAudio*: string = ""  # the audio row by rank: "auto", "highest", "mid",
                                   # "lowest" (ytdlp.AudioRanks); "" none
    ytThumbnail*: bool = true      # a YouTube link's thumbnail while no video track shows
    ytSeekPreview*: bool = true    # seek bar previews on YouTube links, from its storyboards
    showCover*: bool = true        # an audio file's front cover in the video frame
    showFileCover*: bool = true    # Show Front Cover (file): a picture named after the audio
                                   # file is its cover, over the one inside it and the folder's;
                                   # off, it's never shown
    noVideo*: bool                 # Video Track > Always Disable: files open without their video
    showTrackerChart*: bool = true # a tracker module's patterns in the video frame
    showVisualizer*: bool = true   # an AVS preset playing to audio without a picture (avsview)
    avsPreset*: string = ""        # its preset: builtin:NAME or a file's path, "" random
    avsBeatThreshold*: float = 100 # the level beats need, % of Winamp's (an average of 16/128); 0: any sound
    avsBeatSensitivity*: float = 100 # how readily beats come, % of Winamp's: 200 about twice the beats
    avsDisabled*: seq[string]      # Visualizers...: presets turned off (not in the menu, never stepped to)
    avsAdded*: seq[string]         # preset files listed where they are: ones Add... couldn't copy
                                   # into the presets folder (and, before it copied, every one)
    avsHidden*: seq[string]        # the folder's preset files removed from the list
    avsShowHidden*: bool = false   # Visualizers' Show hidden: presets turned off listed too
    avsColumnWidths*: Table[string, float]  # Visualizers' columns resized by hand, by column
    avsStarRatings*: Table[string, int]  # Visualizers' Rating column, by preset: quarters
    avsFrameRates*: Table[string, int]  # Visualizers' Frame Rate column: presets stepped
                                        # slower than 60 times a second (avsview's rates)
                                     # of a star, 1 to 20 (unrated presets are left out)
    avsAddedDates*: Table[string, float]  # Visualizers' Added column, by preset file: when
                                     # it was first listed, seconds since 1970
    avsSort*: string = "added"     # the column Visualizers sorts by (avsdlg's keys)
    avsSortDescending*: bool = false
    avsRatings*: Table[string, int]  # the same in fifths of a star, from before quarters:
                                     # read once into avsStarRatings, then emptied
    avsLastDir*: string            # where Visualizers' Add... last took presets from
    avsAddSubfolders*: bool = true # Visualizers' Add Folder... also lists its subfolders' presets
    avsWindowW*, avsWindowH*: int = 0  # Visualizers' window as last resized, UI units; 0: AvsSize
    avsCycle*: bool = false        # Visualizer > Cycle Presets: the preset changes by itself
    avsCycleOrder*: AvsCycleOrder = acShuffle  # Visualizers' Cycle presets: to which
    avsCyclePerSong*: bool = false # once per song (as one starts), else every avsCycleSeconds
    avsCycleSeconds*: float = 30   # seconds a preset plays (paused time not counted)
    avsCycleFollow*: bool = false  # Visualizers' Follow: the grid's highlight jumps to each
                                   # preset cycling switches to
    soundFont*: string = ""        # the SoundFont MIDI files play with when their folder
                                   # has none (midistream.soundFontFor)
    gameLoopCount*: float = 2      # Options > Game Audio: times a game song's loop plays
                                   # (vgmstream), then
    gameFadeSeconds*: float = 10   # this long a fade out,
    gameFadeDelay*: float = 0      # this long after the last loop;
    gameIgnoreLoops*: bool = false # played straight through instead, its loop points ignored
    trackerPitch*: float = 0       # the tracker button's pitch shift, semitones
    trackerStretch*: bool = true   # samples stretched with the speed (mpv's time
                                   # stretching); off, they play as written, only the
                                   # tempo following the speed (modstream)
    coverNames*: string = "folder\nalbum"  # pictures beside an audio file taken as its
                                   # cover when it has none in it: foobar2000-style
                                   # patterns, one per line, the first line finding
                                   # a picture wins (folderpics)
    shortAudioDelay*: bool = true  # silence after a very short audio file, before the next
    shortAudioMs*: float = 500     # how short, and how much silence: milliseconds
    # Options > Playback > ReplayGain
    replayGain*: ReplayGainMode = rgOff
    replayGainPreamp*: float = 0   # dB added to a file's gain
    replayGainFallback*: float = 0 # dB for files without ReplayGain values (while on)
    replayGainNoClip*: bool = true # lower the gain so the file's peak doesn't clip
    # Options > Playback > Media Cache
    webDir*: string = ""           # "" = the cache folder's "streams"
    webKeepOn*: bool = true        # forget links not opened for webKeepHours
    webKeepHours*: int = 168
    webCountOn*: bool = false      # keep at most webCount links
    webCount*: int = 50
    webSizeOn*: bool = true        # keep at most webSizeGB (GiB) of streams
    webSizeGB*: int = 20
    # Options > Subtitles
    subDelay*: float = 0           # milliseconds
    subDelayStep*: float = 50      # milliseconds the - and = keys shift it by
    subPaths*: string = ""         # extra subtitle folders, ';'-separated
    subFont*: string = ""          # font family, "" = mpv's sans-serif
    subBold*: bool = false
    subItalic*: bool = false
    subSize*: float = 38           # mpv's sub-font-size, scaled pixels at 720 lines
    subSpacing*: float = 0         # mpv's sub-spacing (kerning), same scaled pixels
    subLineSpacing*: float = 0     # mpv's sub-line-spacing, same scaled pixels
    subColor*: string = "#FFFFFF"  # colors as #RRGGBB, opacity apart in percent
    subOpacity*: float = 100
    subOutlineSize*: float = 1.65
    subOutlineColor*: string = "#000000"
    subOutlineOpacity*: float = 100
    subShadowOffset*: float = 0
    subShadowColor*: string = "#000000"
    subShadowOpacity*: float = 69
    subStyleAss*: bool = false     # restyle ASS/SSA subtitles too (sub-ass-override=force)
    colorSwatches*: seq[string]    # the color picker's saved colors, newest first
    # Options > Miscellaneous
    panStep*: float = 10           # pixels
    rotateStep*: float = 5         # degrees
    sizeStep*: float = 5           # percent
    # Options > System
    loopFramesMB*: int = 768       # short loops' frames held in video memory, MB
    renderMode*: RenderMode = rdPreferGpu
    # Remembered state
    windowX*, windowY*: int
    windowW*, windowH*: int        # 0 = never saved
    transform*: SavedTransform
    # The playlist before there were several (playlists.json): read once into
    # the Default playlist, then left empty.
    playlist*: seq[string]
    playlistIndex*: int = -1
    playlistTitles*: Table[string, string]  # its links' titles
    playlistListed*: seq[string]   # its YouTube playlist links already listed
    playlistFile*: string          # the playlist file it was loaded from or saved to
    playlistAutosave*: seq[string] # playlist files with Autosave on

const
  MaxRecent = 50                   ## kept; the menu shows MenuRecent, the palette all
  MenuRecent* = 15
  LoopFramesMaxMB* = 4096          ## hard cap of loopFramesMB (4 GB)
  OsdScaleMin* = 0.25             ## range of osdScale
  OsdScaleMax* = 8.0

proc columnOrder*(order, shown: seq[PlaylistField]): seq[PlaylistField] =
  ## Every column, as a header's menu lists them: the shown ones left to right,
  ## each hidden one after the column it followed when last shown (`order`).
  result = shown
  var all = order
  for f in PlaylistField:
    if f notin all: all.add f
  for i, f in all:
    if f in result: continue
    var at = 0
    for j in countdown(i - 1, 0):
      let k = result.find(all[j])
      if k >= 0:
        at = k + 1
        break
    result.insert(f, at)

proc toggleColumn*(order, shown: var seq[PlaylistField], f: PlaylistField) =
  ## Hides a shown column, keeping its place in `order`, or shows a hidden one
  ## back where it was.
  order = columnOrder(order, shown)
  let at = shown.find(f)
  if at >= 0: shown.delete(at)
  else:
    let i = order.find(f)
    shown.insert(f, shown.countIt(order.find(it) < i))

proc moveColumn*(order, shown: var seq[PlaylistField], f: PlaylistField, to: int) =
  ## A shown column dragged to `to` in `shown`: moved in `order` too, before
  ## the column it now precedes, the hidden ones staying where they are.
  order = columnOrder(order, shown)
  shown.delete(shown.find(f))
  shown.insert(f, to)
  order.delete(order.find(f))
  let at = if to + 1 < shown.len: order.find(shown[to + 1])
           elif to > 0: order.find(shown[to - 1]) + 1
           else: 0
  order.insert(f, at)

proc sameScan*(x, y: seq[Library]): bool =
  ## The libraries alike but for their grouping, which changes how the panel
  ## lists them, not what is scanned (nor what Options > Libraries shows).
  if x.len != y.len: return false
  for i in 0 ..< x.len:
    var l = x[i]
    l.grouping = y[i].grouping
    if l != y[i]: return false
  true

proc validColor*(hex: string): bool =
  ## "#RRGGBB" (or "RRGGBB") as typed in Options.
  let h = hex.strip.strip(trailing = false, chars = {'#'})
  h.len == 6 and h.allIt(it in HexDigits)

proc mpvColor*(hex: string, opacity: float, fallback: string): string =
  ## An Options color and opacity (percent) in mpv's "#AARRGGBB"; fallback
  ## ("#RRGGBB") when the typed color isn't one.
  let h = (if hex.validColor: hex else: fallback).strip.strip(trailing = false, chars = {'#'})
  "#" & toHex(int(round(clamp(opacity, 0, 100) * 2.55)), 2) & h.toUpperAscii

proc resetSubStyle*(c: var Config) =
  ## Options > Subtitles > Default > Reset style: the style fields back to their defaults.
  let d = Config()
  c.subFont = d.subFont
  c.subBold = d.subBold
  c.subItalic = d.subItalic
  c.subSize = d.subSize
  c.subSpacing = d.subSpacing
  c.subLineSpacing = d.subLineSpacing
  c.subColor = d.subColor
  c.subOpacity = d.subOpacity
  c.subOutlineSize = d.subOutlineSize
  c.subOutlineColor = d.subOutlineColor
  c.subOutlineOpacity = d.subOutlineOpacity
  c.subShadowOffset = d.subShadowOffset
  c.subShadowColor = d.subShadowColor
  c.subShadowOpacity = d.subShadowOpacity
  c.subStyleAss = d.subStyleAss

proc expandPath*(p: string): string =
  ## A folder typed in Options: trimmed, with ~ expanded.
  result = p.strip
  if result.len > 0: result = result.expandTilde

proc defaultScreenshotDir*(): string =
  result = getHomeDir() / "Pictures"
  if not dirExists(result): result = getHomeDir()

proc screenshotFolder*(c: Config): string =
  let d = c.screenshotDir.expandPath
  if d.len > 0: d else: defaultScreenshotDir()

proc newHook*(c: var Config) =
  c = Config()

proc keepGroupPattern*(c: var Config) =
  ## The grouping pattern in use joins the ones kept, at their end, unless
  ## it's there already (or empty: the default then).
  let p = c.playlistGroupPattern.strip
  if p.len > 0 and p notin c.playlistGroupPatterns: c.playlistGroupPatterns.add p

proc enumHook*(s: string, v: var FrameMode) =
  ## By name, taking the one older versions wrote for Fit too.
  v = if s == "fmTouchInside": fmFit else: parseEnum[FrameMode](s, fmFit)

proc configDir*(): string = getConfigDir() / "majestic-media-player"

proc configPath(): string = configDir() / "config.json"

proc writeAtomic*(path, data: string) =
  ## Saved through a temporary file, so a crash mid-write (now that state is
  ## saved while playing) can't leave a truncated file behind.
  let tmp = path & ".tmp"
  writeFile(tmp, data)
  moveFile(tmp, path)

proc dropOldKeys(keys: var Table[string, string]) =
  ## Keys saved before 0 joined Home on Go To Beginning, when 0 had its own command.
  if "seek-0" in keys:
    keys.del("seek-0")
    keys.del("go-to-beginning")

proc pluginSetting*(c: Config, id, key: string): JsonNode =
  ## A plugin's setting (hostapi's Host.setting); nil when not set.
  let o = c.pluginSettings.getOrDefault(id)
  if o != nil and o.kind == JObject: o{key} else: nil

proc setPluginSetting*(c: var Config, id, key: string, value: JsonNode) =
  var o = c.pluginSettings.getOrDefault(id)
  if o == nil or o.kind != JObject:
    o = newJObject()
    c.pluginSettings[id] = o
  o[key] = value

var loadedJson: JsonNode  ## the config file as loadConfig read it, before this version saved it

proc legacyConfigKey*(key: string): JsonNode =
  ## A key of the config file as loaded, older versions' keys included (a
  ## plugin's settings were keys of the config itself then); nil when it's
  ## not there. Read from the file as it was then: saving drops such keys.
  if loadedJson != nil and loadedJson.kind == JObject: loadedJson{key} else: nil

proc loadConfig*(): Config =
  result = Config()
  let path = configPath()
  if fileExists(path):
    try:
      let text = readFile(path)
      result = text.fromJson(Config)
      loadedJson = try: parseJson(text) except CatchableError: nil
    except CatchableError as e:
      stderr.writeLine "config: ignoring unreadable ", path, ": ", e.msg
  if result.libraryColumns.len == 0: result.libraryColumns = @[pfName, pfDuration]
  if result.playlistColumns.len == 0:
    result.playlistColumns = @[pfName, pfDuration]
    if result.playlistShowSize: result.playlistColumns.add pfSize
    if result.playlistShowDimensions: result.playlistColumns.add pfDimensions
  dropOldKeys(result.keys)
  for id, fifths in result.avsRatings:
    if id notin result.avsStarRatings:
      result.avsStarRatings[id] = clamp(int(round(fifths * 4 / 5)), 1, 20)
  result.avsRatings.clear()

proc readKeys(keys: var Table[string, string], added: var seq[AddedKey]): bool =
  ## The file's keys and the keys added; false, leaving them as they are,
  ## when it can't be read.
  try:
    let file = readFile(configPath()).fromJson(Config)
    keys = file.keys
    added = file.addedKeys
    dropOldKeys(keys)
    true
  except CatchableError:
    false

proc save*(c: Config, ownKeys = false) =
  ## Every running player saves the whole config, so the keys go by the file
  ## unless this one's Options changed them (ownKeys): a player still holding
  ## the old keys mustn't undo that.
  let path = configPath()
  var c = c
  if not ownKeys: discard readKeys(c.keys, c.addedKeys)
  try:
    createDir(path.parentDir)
    writeAtomic(path, c.toJson)
  except CatchableError as e:
    stderr.writeLine "config: cannot save ", path, ": ", e.msg

var keysStamp: Time  # the config file as last checked for keys

proc reloadKeys*(c: var Config) =
  ## Takes the keys another player saved since.
  let t = try: getLastModificationTime(configPath()) except OSError: Time()
  if t != keysStamp:
    keysStamp = t
    discard readKeys(c.keys, c.addedKeys)

# --- Open Recent, shared by every running player -----------------------------
# Kept apart from the config, which each player saves whole (the last one to
# save would win): every change reloads it first, and players pick up the
# others' changes as the file changes.

type RecentList = object
  files: seq[string]
  titles: Table[string, string]

var recentStamp: Time  # the file as last read or written here

proc recentPath(): string = configDir() / "recent.json"

proc recentTime(): Time =
  try: getLastModificationTime(recentPath()) except OSError: Time()

proc saveRecent*(c: Config) =
  let path = recentPath()
  try:
    createDir(path.parentDir)
    writeAtomic(path, RecentList(files: c.recentFiles, titles: c.recentTitles).toJson)
    recentStamp = recentTime()
  except CatchableError as e:
    stderr.writeLine "config: cannot save ", path, ": ", e.msg

proc reloadRecent*(c: var Config, force = false): bool =
  ## Takes the list another player saved since; true when it changed. Without
  ## the file yet, it starts from the list older versions kept in the config.
  let t = recentTime()
  if t == Time():
    c.saveRecent()
    return false
  if t == recentStamp and not force: return false
  recentStamp = t
  try:
    let r = readFile(recentPath()).fromJson(RecentList)
    if r.files == c.recentFiles and r.titles == c.recentTitles: return false
    (c.recentFiles, c.recentTitles) = (r.files, r.titles)
    result = true
  except CatchableError as e:
    stderr.writeLine "config: ignoring unreadable ", recentPath(), ": ", e.msg

proc addRecent*(c: var Config, path: string) =
  discard c.reloadRecent(force = true)
  let i = c.recentFiles.find(path)
  if i >= 0: c.recentFiles.delete(i)
  c.recentFiles.insert(path, 0)
  if c.recentFiles.len > MaxRecent:
    c.recentFiles.setLen(MaxRecent)
  c.saveRecent()

proc removeRecent*(c: var Config, path: string) =
  discard c.reloadRecent(force = true)
  let i = c.recentFiles.find(path)
  if i >= 0: c.recentFiles.delete(i)
  c.recentTitles.del path
  c.saveRecent()

proc clearRecent*(c: var Config) =
  c.recentFiles.setLen 0
  c.recentTitles.clear()
  c.saveRecent()

# --- state brought back after restarting into an update ----------------------

type
  ResumeState* = object
    ## What the player was doing as it restarted into an update (Help >
    ## Check for Updates), whatever the Remember options say.
    playlist*: seq[string]
    titles*: Table[string, string]  # its links' titles
    listed*: seq[string]           # its YouTube playlist links already listed
    playlistFile*: string          # the playlist file it was loaded from or saved to
    playlistTab*: int              # that playlist's id (playlists.json), 0 for none
    shownTab*: int                 # the id of the playlist shown
    index*: int = -1               # the entry open, else -1
    selected*: int = -1            # the entry selected
    time*: float
    paused*, stopped*: bool
    speed*: float = 1
    tracks*: seq[tuple[kind, file: string]]  # tracks added from files
    aid*, sid*, vid*: int          # selected tracks, 0 for none
    loopA*, loopB*: float
    hasLoopA*, hasLoopB*, abLoop*: bool
    windowX*, windowY*, windowW*, windowH*: int  # the frame unmaximized, windowed
    maximized*, fullscreen*: bool
    transform*: SavedTransform

proc resumePath(): string = configDir() / "resume.json"

proc save*(r: ResumeState) =
  try:
    createDir(configDir())
    writeAtomic(resumePath(), r.toJson)
  except CatchableError as e:
    stderr.writeLine "config: cannot save ", resumePath(), ": ", e.msg

proc takeResume*(): tuple[ok: bool, state: ResumeState] =
  ## The state saved for this start, once: the file is removed.
  let path = resumePath()
  if not fileExists(path): return
  try:
    result = (true, readFile(path).fromJson(ResumeState))
  except CatchableError as e:
    stderr.writeLine "config: ignoring unreadable ", path, ": ", e.msg
  try: removeFile(path)
  except OSError: discard

# --- remembered playback positions -------------------------------------------

type Positions* = OrderedTable[string, float]

const MaxPositions = 500

proc positionsPath(): string = configDir() / "positions.json"

proc loadPositions*(): Positions =
  let path = positionsPath()
  if fileExists(path):
    try:
      result = readFile(path).fromJson(Positions)
    except CatchableError as e:
      stderr.writeLine "config: ignoring unreadable ", path, ": ", e.msg

proc positionsStamp*(): Time =
  ## When positions.json last changed, by this player or another one.
  try: getLastModificationTime(positionsPath()) except OSError: Time()

proc save*(p: Positions) =
  let path = positionsPath()
  try:
    createDir(path.parentDir)
    writeAtomic(path, p.toJson)
  except CatchableError as e:
    stderr.writeLine "config: cannot save ", path, ": ", e.msg

proc remember*[T](p: var OrderedTable[string, T], path: string, v: T) =
  ## Most recent last, so the oldest entries go first when trimming.
  p.del(path)
  p[path] = v
  while p.len > MaxPositions:
    for k in p.keys:
      p.del(k)
      break

# --- remembered subtitle sizes -----------------------------------------------

type SubScales* = OrderedTable[string, float32]  ## path -> sub scale

proc subScalesPath(): string = configDir() / "subscales.json"

proc loadSubScales*(): SubScales =
  let path = subScalesPath()
  if fileExists(path):
    try:
      result = readFile(path).fromJson(SubScales)
    except CatchableError as e:
      stderr.writeLine "config: ignoring unreadable ", path, ": ", e.msg

proc save*(s: SubScales) =
  let path = subScalesPath()
  try:
    createDir(path.parentDir)
    writeAtomic(path, s.toJson)
  except CatchableError as e:
    stderr.writeLine "config: cannot save ", path, ": ", e.msg

# --- remembered subtitle delays ------------------------------------------------

type SubDelays* = OrderedTable[string, float]
  ## path -> milliseconds the - and = keys shifted its subtitles by, on top of
  ## Options' delay

proc subDelaysPath(): string = configDir() / "subdelays.json"

proc loadSubDelays*(): SubDelays =
  let path = subDelaysPath()
  if fileExists(path):
    try:
      result = readFile(path).fromJson(SubDelays)
    except CatchableError as e:
      stderr.writeLine "config: ignoring unreadable ", path, ": ", e.msg

proc saveSubDelays*(s: SubDelays) =
  let path = subDelaysPath()
  try:
    createDir(path.parentDir)
    writeAtomic(path, s.toJson)
  except CatchableError as e:
    stderr.writeLine "config: cannot save ", path, ": ", e.msg

# --- saved quick covers --------------------------------------------------------

type QuickCovers* = OrderedTable[string, string]
  ## file -> the picture dropped or pasted on it, shown whenever it opens

proc quickCoversPath(): string = configDir() / "quickcovers.json"

proc quickCoverDir*(): string =
  ## Pasted pictures: they have no file of their own.
  configDir() / "quickcovers"

proc loadQuickCovers*(): QuickCovers =
  let path = quickCoversPath()
  if fileExists(path):
    try:
      result = readFile(path).fromJson(QuickCovers)
    except CatchableError as e:
      stderr.writeLine "config: ignoring unreadable ", path, ": ", e.msg

proc save*(q: QuickCovers) =
  let path = quickCoversPath()
  try:
    createDir(path.parentDir)
    writeAtomic(path, q.toJson)
  except CatchableError as e:
    stderr.writeLine "config: cannot save ", path, ": ", e.msg

# --- bookmarks ---------------------------------------------------------------

type
  Bookmark* = object
    time*: float
    name*: string                 ## "" shows as "Bookmark N"

  BookmarkJson = object
    time: float
    name: string

  BookmarkEntry* = object
    path*: string                 ## where the file was last seen, for people
    marks*: seq[Bookmark]         ## sorted by time

  BookmarkEntryJson = object
    path: string
    marks: seq[Bookmark]

  Bookmarks* = OrderedTable[string, BookmarkEntry]  ## mediaKey -> entry

proc parseHook*(s: string, i: var int, v: var Bookmark) =
  ## Objects, or the bare times that older versions wrote.
  eatSpace(s, i)
  if i < s.len and s[i] == '{':
    var o: BookmarkJson
    parseHook(s, i, o)
    v = Bookmark(time: o.time, name: o.name)
  else:
    v = Bookmark()
    parseHook(s, i, v.time)

proc parseHook*(s: string, i: var int, v: var BookmarkEntry) =
  ## Entries, or the bare bookmark lists that older versions wrote (keyed by
  ## path, so the path is filled in from the key once loaded).
  eatSpace(s, i)
  if i < s.len and s[i] == '{':
    var o: BookmarkEntryJson
    parseHook(s, i, o)
    v = BookmarkEntry(path: o.path, marks: o.marks)
  else:
    v = BookmarkEntry()
    parseHook(s, i, v.marks)

proc mediaKey*(path: string): string =
  ## Identifies a media file by its contents, so bookmarks follow it when it
  ## is moved or renamed: its size and a SHA-256 of its first and last 64 KiB
  ## (which mpv reads anyway, so they're usually cached). Streams and
  ## unreadable files fall back to their path.
  const chunk = 65536
  if path.len == 0 or path.contains("://"): return path
  var f: File
  if not f.open(path): return path
  defer: f.close()
  try:
    let size = f.getFileSize
    var data = newString(min(size, 2 * chunk))
    if size <= 2 * chunk:
      if data.len > 0 and f.readBuffer(data[0].addr, data.len) != data.len: return path
    else:
      for n, pos in [0'i64, size - chunk]:
        f.setFilePos(pos)
        if f.readBuffer(data[n * chunk].addr, chunk) != chunk: return path
    let digest = sha256(data)
    result = toHex(size, 12).toLowerAscii & "-"
    for b in digest[0 ..< 16]: result.add toHex(b, 2).toLowerAscii
  except CatchableError:
    result = path

# mediaKey on a thread of its own: a cold file on a spinning or network disk
# can take a few hundred ms to read.
var keyRequests: Channel[string]
var keyResults: Channel[(string, string)]
var keyWorker: Thread[void]

proc keyLoop() {.thread.} =
  while true:
    let path = keyRequests.recv()
    keyResults.send((path, mediaKey(path)))

proc requestMediaKey*(path: string) =
  ## Works out path's mediaKey in the background; see takeMediaKey.
  if not keyWorker.running:
    keyRequests.open()
    keyResults.open()
    createThread(keyWorker, keyLoop)
  keyRequests.send(path)

proc takeMediaKey*(): tuple[ok: bool, path, key: string] =
  ## A finished requestMediaKey, if any: the path and its key.
  if not keyWorker.running: return
  let (ok, r) = keyResults.tryRecv()
  if ok: result = (true, r[0], r[1])

proc label*(b: Bookmark, i: int): string =
  if b.name.len > 0: b.name else: "Bookmark " & $(i + 1)

proc toSimpleChapters*(marks: seq[Bookmark]): string =
  ## Matroska simple-chapter format (OGM style), which mkvmerge, mkvpropedit
  ## --chapters and mpv --chapters-file read:
  ##   CHAPTER01=00:51:32.881
  ##   CHAPTER01NAME=Gun Kata 1
  let digits = max(2, len($marks.len))
  for i, b in marks:
    let n = intToStr(i + 1, digits)
    let ms = max(0, int(round(b.time * 1000)))
    let s = ms div 1000
    result.add "CHAPTER" & n & "=" & intToStr(s div 3600, 2) & ":" &
      intToStr((s mod 3600) div 60, 2) & ":" & intToStr(s mod 60, 2) & "." &
      intToStr(ms mod 1000, 3) & "\n"
    result.add "CHAPTER" & n & "NAME=" & b.label(i) & "\n"

proc parseSimpleChapters*(text: string): seq[Bookmark] =
  ## Reads toSimpleChapters' format, sorted by time. Lines that aren't
  ## chapters are skipped; names like "Bookmark 3" (the default label) come
  ## back as unnamed. Raises ValueError when no chapter is found.
  var byNum: OrderedTable[string, Bookmark]
  for raw in text.splitLines:
    let line = (if raw.startsWith("\xEF\xBB\xBF"): raw[3 .. ^1] else: raw).strip
    let eq = line.find('=')
    if eq < 0 or not line.toUpperAscii.startsWith("CHAPTER"): continue
    var key = line[7 ..< eq].toUpperAscii
    let value = line[eq + 1 .. ^1]
    if key.endsWith("NAME"):
      key.setLen key.len - 4
      if key.len > 0 and key.allCharsInSet(Digits):
        byNum.mgetOrPut(key.strip(trailing = false, chars = {'0'}), Bookmark()).name = value.strip
    elif key.len > 0 and key.allCharsInSet(Digits):
      let parts = value.strip.split(':')
      if parts.len != 3: continue
      try:
        let t = float(parseInt(parts[0]) * 3600 + parseInt(parts[1]) * 60) + parseFloat(parts[2])
        byNum.mgetOrPut(key.strip(trailing = false, chars = {'0'}), Bookmark()).time = t
      except ValueError: discard
  for k, b in byNum: result.add b
  if result.len == 0: raise newException(ValueError, "no chapters found")
  result.sort(proc (x, y: Bookmark): int = cmp(x.time, y.time))
  for i, b in result.mpairs:
    if b.name == "Bookmark " & $(i + 1): b.name = ""

proc bookmarksPath(): string = configDir() / "bookmarks.json"

proc loadBookmarks*(): Bookmarks =
  let path = bookmarksPath()
  if fileExists(path):
    try:
      result = readFile(path).fromJson(Bookmarks)
      for k, e in result.mpairs:
        if e.path.len == 0: e.path = k
    except CatchableError as e:
      stderr.writeLine "config: ignoring unreadable ", path, ": ", e.msg

proc save*(b: Bookmarks) =
  let path = bookmarksPath()
  try:
    createDir(path.parentDir)
    writeAtomic(path, b.toJson)
  except CatchableError as e:
    stderr.writeLine "config: cannot save ", path, ": ", e.msg

# --- equalizer saved for a media file ------------------------------------------

type
  EqEntry* = object
    path*: string                 ## where the file was last seen, for people
    on*: bool
    gains*: seq[float]

  Equalizers* = OrderedTable[string, EqEntry]  ## mediaKey -> entry, as bookmarks

proc equalizersPath(): string = configDir() / "equalizers.json"

proc loadEqualizers*(): Equalizers =
  let path = equalizersPath()
  if fileExists(path):
    try:
      result = readFile(path).fromJson(Equalizers)
    except CatchableError as e:
      stderr.writeLine "config: ignoring unreadable ", path, ": ", e.msg

proc save*(e: Equalizers) =
  let path = equalizersPath()
  try:
    createDir(path.parentDir)
    writeAtomic(path, e.toJson)
  except CatchableError as e:
    stderr.writeLine "config: cannot save ", path, ": ", e.msg

# --- command lines (Run menu) --------------------------------------------------

type
  CardKind* = enum
    ckValue = "value"             ## content is the text itself
    ckReference = "reference"     ## content is a key: "file", "timestamp", "external" or "files"

  ListForm* = enum
    ## How a file list card (reference "files") reaches the command line.
    lfArgs = "args"               ## a bash array: "${name[@]}", a word per file
    lfConcat = "ffconcat"         ## the path of an ffmpeg concat list (ffconcat) file
    lfLines = "lines"             ## the path of a text file, a path per line

  RectDim* = enum
    ## Which number of a rectangle a value card holds.
    rdNone = "none", rdWidth = "width", rdHeight = "height", rdX = "x", rdY = "y"

  CmdPart* = object
    ## Literal text, or a card: a variable placed in the command line.
    text*: string
    card*: bool
    name*: string
    kind*: CardKind
    content*: string
    rect*: int                    ## value cards: the rectangle drawn on run (1, 2, ...),
    dim*: RectDim                 ## and which of its numbers; 0 for text
    path*: bool                   ## value cards: a file path, browsed for with a save dialog on run,
    reveal*: bool                 ## and its folder opened once the command succeeds,
    play*: bool                   ## and it played in a new player once the command succeeds
    list*: ListForm               ## file list cards: how the files are passed

  CommandLine* = object
    title*: string
    parts*: seq[CmdPart]

proc commandLinesPath(): string = configDir() / "commandlines.json"

proc loadCommandLines*(): seq[CommandLine] =
  let path = commandLinesPath()
  if fileExists(path):
    try:
      result = readFile(path).fromJson(seq[CommandLine])
    except CatchableError as e:
      stderr.writeLine "config: ignoring unreadable ", path, ": ", e.msg

proc save*(cmds: seq[CommandLine]) =
  let path = commandLinesPath()
  try:
    createDir(path.parentDir)
    writeAtomic(path, cmds.toJson)
  except CatchableError as e:
    stderr.writeLine "config: cannot save ", path, ": ", e.msg

# --- last values given in the Run window ------------------------------------

type
  RunValue* = object
    default*: string              ## the card's own content when this was given
    value*: string                ## value cards: the value
    which*: string                ## timestamp cards: "start", "current", "end", "loopA"
                                  ## or "loopB" chosen,
    time*: float                  ## else the time of the bookmark or chapter chosen
    crossed*: bool                ## rectangle cards: a drawn rectangle leaves it alone
    play*: bool                   ## path cards: the result played in a new player,
    playDefault*: bool            ## while the card's own setting was this
    hasPlay*: bool                ## (false in values kept before there was a choice)

  RunValues* = Table[string, Table[string, RunValue]]  ## title -> card name -> value

proc newHook*(v: var RunValue) =
  v = RunValue()

proc runValuesPath(): string = configDir() / "runvalues.json"

proc loadRunValues*(): RunValues =
  let path = runValuesPath()
  if fileExists(path):
    try:
      result = readFile(path).fromJson(RunValues)
    except CatchableError as e:
      stderr.writeLine "config: ignoring unreadable ", path, ": ", e.msg

proc save*(v: RunValues) =
  let path = runValuesPath()
  try:
    createDir(path.parentDir)
    writeAtomic(path, v.toJson)
  except CatchableError as e:
    stderr.writeLine "config: cannot save ", path, ": ", e.msg

proc lastValues*(c: CommandLine): Table[string, RunValue] =
  ## What c's cards were last run with, skipping cards whose own content has
  ## been changed in the Commands window since.
  for name, v in loadRunValues().getOrDefault(c.title):
    for p in c.parts:
      if p.card and p.name == name and p.content == v.default:
        result[name] = v
        break

proc moveValues*(oldTitle, newTitle: string) =
  ## Carries the values remembered for a command line over to its new title,
  ## or forgets them when newTitle is "" (deleted).
  var all = loadRunValues()
  if oldTitle notin all or oldTitle == newTitle: return
  if newTitle.len > 0: all[newTitle] = all[oldTitle]
  all.del(oldTitle)
  all.save()

proc rememberValues*(c: CommandLine, values: Table[string, RunValue]) =
  ## Keeps what c's cards ran with, for its next run.
  var all = loadRunValues()
  var mine = all.getOrDefault(c.title)
  for p in c.parts:
    if p.card and p.name in values:
      var v = values[p.name]
      v.default = p.content
      v.playDefault = p.play
      mine[p.name] = v
  all[c.title] = mine
  all.save()

# Bytes, not a string: MSVC refuses a C string literal past 16 KB.
const PresetCommandLineBytes = block:
  const s = staticRead("../assets/presets/commandlines.json")
  var bytes: array[s.len, byte]
  for i, c in s: bytes[i] = byte(c)
  bytes

proc presetCommandLines(): seq[CommandLine] =
  var s = newString(PresetCommandLineBytes.len)
  for i, b in PresetCommandLineBytes: s[i] = char(b)
  s.fromJson(seq[CommandLine])

let presetTitles = presetCommandLines().mapIt(it.title)

proc isPreset*(c: CommandLine): bool =
  ## True when c carries the title of a shipped command line.
  c.title in presetTitles

proc seedPresets*(c: var Config): bool =
  ## Adds the shipped command lines the user hasn't been offered yet, each
  ## once, so deleting one sticks. True when c changed and needs saving.
  var cmds = loadCommandLines()
  var added = false
  for p in presetCommandLines():
    if p.title in c.seededPresets: continue
    c.seededPresets.add p.title
    result = true
    if not cmds.anyIt(it.title == p.title):
      cmds.add p
      added = true
  if added: cmds.save()

const VideoExtensions* = [
  "mkv", "mp4", "m4v", "webm", "avi", "mov", "wmv", "flv", "mpg", "mpeg", "ts",
  "m2ts", "mts", "3gp", "ogv", "vob", "rmvb", "divx", "f4v", "asf"]

const AudioExtensions* = [
  "mp3", "flac", "ogg", "opus", "m4a", "aac", "wav", "wma", "alac", "ape",
  "wv", "mka", "aiff", "dts", "ac3",
  "aud"]  # Westwood's game sound (wsaud)

const TrackerExtensions* = [
  ## Music modules, played by FFmpeg's libopenmpt demuxer: libopenmpt's own
  ## list, minus extensions other common formats use (.ppm images, .stp CAD,
  ## .amf and .mdl 3D models, .sfx archives, .etx text, .fmt, .mus, .xmf).
  "mptm", "mod", "s3m", "xm", "it", "667", "669", "ams", "c67", "cba",
  "dbm", "digi", "dmf", "dsm", "dsym", "dtm", "far", "fc", "fc13", "fc14",
  "fst", "ftm", "imf", "ims", "ice", "j2b", "m15", "med", "mms", "mt2", "mtm",
  "nst", "okt", "plm", "psm", "pt36", "ptm", "puma", "rtm", "sfx2", "smod",
  "st26", "stk", "stm", "stx", "symmod", "tcb", "gmc", "gtk", "gt2", "ult",
  "unic", "wow", "gdm", "mo3", "oxm", "umx", "xpk", "mmcmp"]

const AssocTrackerExtensions* = [
  ## The tracker types offered in File Associations: the common ones, not
  ## dozens of rarities (on Linux most aren't in the MIME database anyway).
  "mptm", "mod", "s3m", "xm", "it", "mo3", "669", "mtm", "med", "stm", "ult",
  "okt", "umx"]

const MidiExtensions* = [
  ## MIDI songs, played through FluidSynth with a SoundFont (midistream):
  ## standard MIDI files, RIFF-wrapped ones, karaoke files, HMI and XMI songs.
  "mid", "midi", "rmi", "kar", "hmi", "xmi"]

const GameAudioExtensions* = block:
  ## Game audio (vgmstream) a folder's files are gathered with: VgmExtensions
  ## but the names other files use too (VgmNoScanExtensions).
  var s: seq[string]
  for e in VgmExtensions:
    if e notin VgmNoScanExtensions: s.add e
  s

const OtherMediaExtensions = @VideoExtensions & @AudioExtensions & @TrackerExtensions &
  @MidiExtensions
const MediaExtensions = OtherMediaExtensions & GameAudioExtensions

proc gameAudioExtensions*(): seq[string] =
  ## GameAudioExtensions while the Game Audio plugin is on, else none.
  if gameAudioOn(): @GameAudioExtensions else: @[]

proc mediaExtensions*(): seq[string] =
  ## The files the player gathers and offers: game audio's only while the
  ## Game Audio plugin is on (gameAudioOn).
  if gameAudioOn(): MediaExtensions else: OtherMediaExtensions

const SubtitleExtensions* = ["srt", "ass", "ssa", "vtt", "sub", "sup", "idx", "smi"]

const ImageExtensions* = [
  ## Pictures a quick cover can be: what mpv shows as a cover (animated GIF,
  ## APNG and WebP moving through animpic).
  "jpg", "jpeg", "jfif", "png", "apng", "gif", "webp", "bmp", "tif", "tiff", "avif", "jxl"]

proc isImageFile*(path: string): bool =
  path.splitFile.ext.toLowerAscii.strip(chars = {'.'}) in ImageExtensions

proc isMediaFile*(path: string): bool =
  ## A file a folder's files are gathered with (mediaExtensions).
  let ext = path.splitFile.ext.toLowerAscii.strip(chars = {'.'})
  if gameAudioOn(): ext in MediaExtensions else: ext in OtherMediaExtensions
