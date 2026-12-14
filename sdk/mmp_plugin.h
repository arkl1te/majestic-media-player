/* mmp_plugin.h: the contract between Majestic Media Player and a plugin
 * library (.so on Linux, .dll on Windows). Interface 0.1.
 *
 * Versions. MMP_API_MAJOR 0: anything may change from one minor to the
 * next; the player loads only plugins built for exactly its 0.minor (from
 * 1.0 on: the same major, a minor up to its own). Structs only grow at the
 * end, each starting with its size; messages (below) only gain verbs, hooks
 * and fields, a side ignoring those it doesn't know.
 *
 * Entry point. A plugin library exports one symbol:
 *
 *     const MmpPlugin* mmp_plugin_init(const MmpHost* host);
 *
 * called once, on the player's main thread, as the player loads it (as it
 * starts, or as the plugin is first turned on); NULL refuses (a version it
 * wasn't built for). The host table and the plugin's stay valid until the
 * process ends: a plugin is never unloaded. A plugin keeps no signal
 * handlers of its own (the player's crash log has them) and lets no
 * exception, longjmp or the like out of any call.
 *
 * Text is UTF-8 and NUL-terminated. Given to a call, it's valid during that
 * call; returned by a call, until the next call into the same side by the
 * same plugin: copy what's kept. Structured data travels as JSON text.
 *
 * Threads. `call`, both ways, on the player's main thread only. The
 * decoder's procs on any thread, several at once (mpv's, which the
 * plugin's runtime knows nothing of; the Library's probers...): open,
 * render, seek and close use no memory of the plugin's runtime, probe fills
 * the struct given.
 */
#ifndef MMP_PLUGIN_H
#define MMP_PLUGIN_H

#include <stdbool.h>
#include <stdint.h>

#define MMP_API_MAJOR 0
#define MMP_API_MINOR 1

/* --- the player ---------------------------------------------------------- */

typedef struct MmpHost {
  uint32_t size;
  uint32_t apiMajor, apiMinor;
  void* ctx;  /* the player's: give it back with every call */
  /* A verb of the player's, its arguments as a JSON object ("" or "{}" for
   * none); its answer as JSON ("null" for none), NULL for a verb it doesn't
   * know. Verbs (arguments -> answer):
   *   osd {text, secs}; osdErrorSecs -> number; openExternally {target}
   *   log {text} (a line in the Run Log, under Plugins)
   *   player -> {loaded, playing, stopped, fileLoops, path, entry, entryTitle,
   *     source, timePos, duration, speed, channels, rate, title}
   *   place -> {tab, defaultTab, inDefault, index, count, queued}
   *   playlistLocked -> bool; editLocked -> bool (saying so on screen)
   *   entries {tab} -> [path]; playlistCount -> int
   *   addToDefault {path, undoLabel, play}; clearDefault {undoLabel}
   *   fileMoved {was, path}; savePlaylists; tagsChanged {path}; askDelete {paths}
   *   readTags {path} -> {exists, tags: {field: [value]}, cleared: [field]}
   *   writeTags {path, tags, cleared} -> error ("" for none); tagsPath {path} -> path
   *   moduleTags {path} -> {artist, date}
   *   libraryListing {folder} -> name; addLibrary {name, paths, flat} -> name
   *   removeLibrary {name}; walkAgain {path}
   *   replayGainMissing {path} -> bool; analyzeReplayGain {path} -> job;
   *     cancelReplayGain {job} (the plugin hears replayGainStarted, replayGainDone)
   *   setting {key} -> value or null; setSetting {key, value}; legacySetting {key}
   *   timer {after} -> id (the plugin hears `timer` {id}); cancelTimer {id}
   *   isOn -> bool; pluginsOn -> [id]
   */
  const char* (*call)(void* ctx, const char* verb, const char* args);
} MmpHost;

/* --- a decoder (formats the plugin plays) ---------------------------------- */

typedef struct MmpDecodedInfo {   /* what probe says of a song */
  uint32_t size;                  /* set by the player */
  bool ok;
  int32_t rate, channels, song, songs;  /* song from 1; songs 0: none of its own */
  int64_t samples, played;        /* frames: its own length, as it plays (loops, fade) */
  bool loops;
  int64_t loopStart, loopEnd;
  int32_t bitrate;                /* bits a second, 0 unknown */
  char codec[128], layout[128], format[128], name[256];
} MmpDecodedInfo;

typedef struct MmpDecodedFormat { /* a song opened, as it plays */
  uint32_t size;                  /* set by the player */
  int32_t rate, channels;
  uint32_t layout;                /* channel mask (WAVE_FORMAT_EXTENSIBLE), 0 unknown */
  int64_t frames;                 /* loops and fade included */
} MmpDecodedFormat;

typedef struct MmpDecoderProcs {
  uint32_t size;
  bool (*probe)(const char* file, int32_t song, MmpDecodedInfo* info);  /* song 0: the first */
  void* (*open)(const char* file, int32_t song, MmpDecodedFormat* fmt); /* NULL: can't */
  int64_t (*render)(void* h, void** buf); /* next float frames in its own buffer, till the
                                             next call: their bytes; 0 none now; < 0 its end */
  void (*seek)(void* h, int64_t frame, bool ended);  /* ended: its end was reached */
  void (*close)(void* h);
  int64_t (*stamp)(void);         /* its settings' version: what's known of a song holds
                                     while it's the same */
} MmpDecoderProcs;

/* --- the plugin ------------------------------------------------------------ */

typedef struct MmpPlugin {
  uint32_t size;
  uint32_t apiMajor, apiMinor;    /* the interface it was built for */
  /* A hook of the plugin's, as `MmpHost.call`. Hooks (arguments -> answer):
   *   describe -> {id, hooks: [hook], decoder: {name, kind, exts, scanExts,
   *     usualExts, available} or null, options: {title, under, after} or null,
   *     commands: [{id, label, hint}]}
   *   runMenu, videoMenu -> menu; playlistMenu {paths} -> menu; menuAction {id}
   *     (menu: [{kind: "item" | "check" | "sep" | "sub", label, enabled, checked,
   *      action: id, children: menu}], its actions good till the next menu)
   *   optionItems -> [{kind, label, key, value, default, step, lo, hi, decimals}]
   *   runCommand {id}
   *   next {reason: "nrNext" | "nrEnded" | "nrDeleted", path} -> bool
   *   takeLinks {links} -> [link left]
   *   owns {path} -> bool; deleteOwned {path}; deleteNote {owned, total} -> text
   *   locate {path} -> bool
   *   playbackChanged; settingsChanged; tick; turnedOn; turnedOff
   *   scriptStep {cmd, args} -> bool
   *   timer {id}; replayGainStarted {job}; replayGainDone {job}
   */
  const char* (*call)(const char* hook, const char* args);
  const MmpDecoderProcs* decoder; /* NULL: none */
} MmpPlugin;

#ifdef _WIN32
#define MMP_EXPORT __declspec(dllexport)
#else
#define MMP_EXPORT __attribute__((visibility("default")))
#endif

MMP_EXPORT const MmpPlugin* mmp_plugin_init(const MmpHost* host);

#endif
