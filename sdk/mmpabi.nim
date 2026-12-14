## (sdk/) mmp_plugin.h's structs in Nim, field for field: the plugin side
## (mmpsdk) and the player's (pluginload) both build on these. The decoder's
## structs are hostapi's (CDecodedInfo, DecodedFormat), its procs Decoder's.

import hostapi

const
  ApiMajor* = 0'u32
  ApiMinor* = 1'u32
  InitSymbol* = "mmp_plugin_init"

type
  MmpHost* {.bycopy.} = object
    size*: uint32
    apiMajor*, apiMinor*: uint32
    ctx*: pointer
    call*: proc (ctx: pointer, verb, args: cstring): cstring {.cdecl, gcsafe.}

  MmpDecoderProcs* {.bycopy.} = object
    size*: uint32
    probe*: proc (file: cstring, song: int32, info: ptr CDecodedInfo): bool {.cdecl, gcsafe.}
    open*: proc (file: cstring, song: int32, fmt: ptr DecodedFormat): pointer {.cdecl, gcsafe.}
    render*: proc (h: pointer, buf: ptr pointer): int64 {.cdecl, gcsafe.}
    seek*: proc (h: pointer, frame: int64, ended: bool) {.cdecl, gcsafe.}
    close*: proc (h: pointer) {.cdecl, gcsafe.}
    stamp*: proc (): int64 {.cdecl, gcsafe.}

  MmpPlugin* {.bycopy.} = object
    size*: uint32
    apiMajor*, apiMinor*: uint32
    call*: proc (hook, args: cstring): cstring {.cdecl, gcsafe.}
    decoder*: ptr MmpDecoderProcs

  MmpInit* = proc (host: ptr MmpHost): ptr MmpPlugin {.cdecl, gcsafe.}

proc compatible*(major, minor: uint32): bool =
  ## A plugin built for major.minor works with this player: under 1.0 the
  ## same minor exactly, from 1.0 the same major and a minor up to ours.
  if major != ApiMajor: false
  elif major == 0: minor == ApiMinor
  else: minor <= ApiMinor
