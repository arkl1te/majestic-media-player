# Majestic Media Player — build with `make`, run with `make run`.
# Requires: nim >= 2.2, git, mpv (libmpv), mesa/libGL, libX11, libXrandr; and what
# the plugins need (Game Audio: cmake, mpg123, libvorbis, FFmpeg and speex for vgmstream,
# built without it when cmake is missing; see its README).

NIM      ?= nim
BIN      := majestic-media-player
SRC      := src/majestic.nim
NIMFLAGS ?= -d:release

.PHONY: all deps run debug clean plugins plugin-libs

all: $(BIN) plugins

# Plugins: each its own repository in plugins/<id> (ignored here), its library
# built in place (plugins/<id>/<id>.so) by its own build.sh against this tree's
# sdk/ (tools/plugins.sh): plugins.lock pins the ones releases bundle, a missing
# one cloned at its pin; a folder already there is built as it is, said how it
# stands against its pin. Each library has its own Nim runtime: no main, no
# signal handlers of its own (the player's crash log keeps its), malloc for
# memory (threads of the player's call in), mmp_plugin_init the only symbol it
# shows. The list is read after the fetch, by a second make.
PLUGIN_EXT := so
PLUGINS     = $(patsubst plugins/%/build.sh,%,$(wildcard plugins/*/build.sh))

plugins:
	@./tools/plugins.sh fetch
	@./tools/plugins.sh status
	@$(MAKE) --no-print-directory plugin-libs

plugin-libs: $(foreach p,$(PLUGINS),plugins/$(p)/$(p).$(PLUGIN_EXT))

define plugin_rule
plugins/$(1)/$(1).$(PLUGIN_EXT): $$(wildcard plugins/$(1)/build.sh plugins/$(1)/deps.lock plugins/$(1)/src/*.nim plugins/$(1)/tools/*.sh) $$(wildcard sdk/*)
	@NIM=$$(NIM) ./tools/plugins.sh build $(1)
endef
$(foreach p,$(PLUGINS),$(eval $(call plugin_rule,$(p))))

# The test plugin (the kits'; tracked here, never in a release), built with the
# player's own settings (config.nims: sdk/ and vendor/ found). A Nim cache of
# its own: every plugin's main module is lib.nim.
PLUGIN_FLAGS := -d:release --app:lib --noMain -d:useMalloc -d:noSignalHandler --hints:off \
                --passC:-fvisibility=hidden --passL:-Wl,--version-script=$(CURDIR)/sdk/exports.map
PLUGIN_CACHE := $(or $(XDG_CACHE_HOME),$(HOME)/.cache)/nim
plugins/testplug/testplug.$(PLUGIN_EXT): $(wildcard plugins/testplug/src/*.nim) $(wildcard sdk/*)
	$(NIM) c $(PLUGIN_FLAGS) --nimcache:$(PLUGIN_CACHE)/mmp-plugin-testplug_r -o:$@ plugins/testplug/src/lib.nim

# AddressSanitizer build for plugin work: a plugin's memory bugs show where
# they happen (they share the player's heap). Run it with the plugins it built:
#   MMP_PLUGINS=build-asan/plugins ASAN_OPTIONS=detect_leaks=0 ./majestic-media-player-asan
ASAN_FLAGS := -d:useMalloc --debugger:native --passC:-fsanitize=address --passL:-fsanitize=address \
              --passC:-fno-omit-frame-pointer
.PHONY: asan
# (The plugins built first: Game Audio's vgmstream comes from its own build.)
asan: plugins
	@./tools/build.sh $(NIM) c -d:release $(ASAN_FLAGS) --nimcache:build-asan/cache/player -o:$(BIN)-asan $(SRC)
	for f in plugins/*/build.sh plugins/testplug/manifest.json; do \
	  p=$${f#plugins/}; p=$${p%%/*}; \
	  $(NIM) c $(PLUGIN_FLAGS) $(ASAN_FLAGS) --nimcache:build-asan/cache/$$p -o:build-asan/plugins/$$p/$$p.$(PLUGIN_EXT) plugins/$$p/src/lib.nim || exit 1; \
	  cp plugins/$$p/manifest.json build-asan/plugins/$$p/; \
	done

# tools/build.sh fetches deps when deps.lock changed, then compiles, showing a
# progress bar per package / build phase plus an overall bar.
deps:
	./tools/fetch_deps.sh
	touch vendor/.stamp

$(BIN): VERSION deps.lock $(wildcard sdk/*.nim) $(wildcard tools/*.sh) $(wildcard patches/*.patch) $(wildcard src/*.nim) $(wildcard src/*/*.nim) $(wildcard src/*/*/*.nim) $(wildcard assets/presets/*) assets/fonts/IBMPlexSans-Regular.ttf
	@./tools/build.sh $(NIM) c $(NIMFLAGS) -o:$(BIN) $(SRC)

debug:
	@./tools/build.sh $(NIM) c -d:debug -o:$(BIN) $(SRC)

run: $(BIN)
	./$(BIN)

clean:
	rm -f $(BIN)

# Install. Default is per-user (~/.local); `sudo make install PREFIX=/usr/local`
# installs system-wide. DESTDIR is honoured for packaging. The launcher entry's
# Exec/TryExec are rewritten to the absolute binary path, so the app starts from
# the application launcher even when $(PREFIX)/bin isn't on the session's PATH.
PREFIX  ?= $(HOME)/.local
DESTDIR ?=
BINDIR  := $(PREFIX)/bin
APPDIR  := $(PREFIX)/share/applications
ICONDIR := $(PREFIX)/share/icons/hicolor
DESKTOP := majestic-media-player.desktop

PLUGINDIR := $(PREFIX)/share/majestic-media-player/plugins

.PHONY: install uninstall
install: $(BIN) plugins
	install -Dm755 $(BIN) $(DESTDIR)$(BINDIR)/$(BIN)
	for f in plugins/*/build.sh; do \
	  p=$${f#plugins/}; p=$${p%%/*}; \
	  install -Dm644 plugins/$$p/$$p.$(PLUGIN_EXT) $(DESTDIR)$(PLUGINDIR)/$$p/$$p.$(PLUGIN_EXT) || exit 1; \
	  install -Dm644 plugins/$$p/manifest.json $(DESTDIR)$(PLUGINDIR)/$$p/manifest.json || exit 1; \
	done
	install -dm755 $(DESTDIR)$(APPDIR)
	sed -e 's|^Exec=majestic-media-player|Exec=$(BINDIR)/$(BIN)|' \
	    -e '/^Exec=/i TryExec=$(BINDIR)/$(BIN)' \
	    assets/desktop/$(DESKTOP) > $(DESTDIR)$(APPDIR)/$(DESKTOP)
	chmod 644 $(DESTDIR)$(APPDIR)/$(DESKTOP)
	install -Dm644 assets/desktop/majestic-media-player.svg $(DESTDIR)$(ICONDIR)/scalable/apps/majestic-media-player.svg
ifeq ($(DESTDIR),)
	@$(MAKE) --no-print-directory refresh-caches
	@echo "Installed $(BINDIR)/$(BIN) — find it in the application launcher as 'Majestic Media Player'."
endif

uninstall:
	rm -f $(DESTDIR)$(BINDIR)/$(BIN) $(DESTDIR)$(APPDIR)/$(DESKTOP) \
	      $(DESTDIR)$(ICONDIR)/scalable/apps/majestic-media-player.svg
ifeq ($(DESTDIR),)
	@$(MAKE) --no-print-directory refresh-caches
endif

# Best effort: lets the launcher, "Open With" and the icon theme notice the
# change without logging out. Missing tools are skipped silently.
.PHONY: refresh-caches
refresh-caches:
	-@command -v update-desktop-database >/dev/null && update-desktop-database -q $(APPDIR) || true
	-@command -v gtk-update-icon-cache >/dev/null && [ -f $(ICONDIR)/index.theme ] && gtk-update-icon-cache -qtf $(ICONDIR) || true
	-@[ "$$(id -u)" != 0 ] && command -v kbuildsycoca6 >/dev/null && kbuildsycoca6 --noincremental >/dev/null 2>&1 || true
