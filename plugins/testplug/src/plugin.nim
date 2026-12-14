## A plugin for the test kits alone (its library built by them alone, never
## in a release; its manifest beside it): two commands, each saying so on
## screen and on stderr, to show plugin commands work end to end (Options >
## Keys, keys and global keys, the palette, F1), each running its own.

import hostapi

proc say(host: Host, what: string): proc () =
  result = proc () =
    stderr.writeLine "testplug ", what  # counted by the kit
    host.osd("Test plugin: " & what, 2)

proc newTestPlugin*(host: Host): Plugin =
  Plugin(id: "testplug", commands: @[
    PluginCommand(id: "hello", label: "Say hello (test plugin)", hint: "Say Hello", run: say(host, "hello")),
    PluginCommand(id: "bye", label: "Say bye (test plugin)", hint: "Say Bye", run: say(host, "bye"))])
