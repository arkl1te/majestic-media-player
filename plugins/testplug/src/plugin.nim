## A plugin for the test kits alone (its library built by them alone, never
## in a release; its manifest beside it): commands that say so on screen and
## on stderr, to show plugin commands work end to end (Options > Keys, keys
## and global keys, the palette, F1), each running its own; and ones that
## misbehave on purpose, for the player's safety nets: slow (the Run Log
## says so), failing (an exception: the Run Log), crashing (crash.log names
## the plugin, the next start has it off), and a decoder for .mmpcrash files
## whose probe crashes.

import std/os
import hostapi

proc say(host: Host, what: string): proc () =
  result = proc () =
    stderr.writeLine "testplug ", what  # counted by the kit
    host.osd("Test plugin: " & what, 2)

proc crash() =
  let p = cast[ptr int](nil)
  stderr.writeLine "testplug crashing"
  p[] = 1

proc probe(file: cstring, song: int32, info: ptr CDecodedInfo): bool {.cdecl, gcsafe.} =
  {.cast(gcsafe).}: crash()

proc open(file: cstring, song: int32, fmt: ptr DecodedFormat): pointer {.cdecl, gcsafe.} = nil
proc render(h: pointer, buf: ptr pointer): int64 {.cdecl, gcsafe.} = -1
proc seek(h: pointer, frame: int64, ended: bool) {.cdecl, gcsafe.} = discard
proc close(h: pointer) {.cdecl, gcsafe.} = discard
proc stamp(): int64 {.cdecl, gcsafe.} = 0

proc newTestPlugin*(host: Host): Plugin =
  Plugin(id: "testplug", commands: @[
    PluginCommand(id: "hello", label: "Say hello (test plugin)", hint: "Say Hello", run: say(host, "hello")),
    PluginCommand(id: "bye", label: "Say bye (test plugin)", hint: "Say Bye", run: say(host, "bye")),
    PluginCommand(id: "slow", label: "Be slow (test plugin)", hint: "Be Slow", run: proc () =
      sleep(120)),
    PluginCommand(id: "fail", label: "Fail (test plugin)", hint: "Fail", run: proc () =
      raise newException(ValueError, "failed on purpose")),
    PluginCommand(id: "crash", label: "Crash (test plugin)", hint: "Crash", run: proc () = crash())],
    decoder: Decoder(name: "test crash", kind: "Test crash", exts: @["mmpcrash"], scanExts: @["mmpcrash"],
      available: true, probe: probe, open: open, render: render, seek: seek, close: close, stamp: stamp))
