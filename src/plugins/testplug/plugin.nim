## A plugin for the test kits alone (built with -d:mmpTestPlugin, never in a
## release): one command, which says so on screen, to show plugin commands
## work end to end (Options > Keys, keys and global keys, the palette, F1).

import ../../hostapi

proc newTestPlugin*(host: Host): Plugin =
  Plugin(id: "testplug", commands: @[PluginCommand(id: "hello", label: "Say hello (test plugin)",
    hint: "Say Hello", run: proc () =
      stderr.writeLine "testplug hello"  # counted by the kit
      host.osd("Test plugin: hello", 2))])
