# Majestic Media Player — build with `make`, run with `make run`.
# Requires: nim >= 2.2, git, mpv (libmpv), mesa/libGL, libX11, libXrandr; cmake, mpg123,
# libvorbis and speex for vgmstream (game audio; built without it when cmake is missing).

NIM      ?= nim
BIN      := majestic-media-player
SRC      := src/majestic.nim
NIMFLAGS ?= -d:release

.PHONY: all deps run debug clean plugins

all: $(BIN) plugins

# Plugins: libraries built in place (plugins/<id>/<id>.so), loaded by the
# player through the plugin interface (sdk/mmp_plugin.h). Built with their own
# Nim runtime: no main, no signal handlers of their own (the player's crash
# log keeps its), malloc for memory (threads of the player's call in), and
# mmp_plugin_init the only symbol they show.
PLUGINS      := gameaudio modarchive
PLUGIN_EXT   := so
PLUGIN_FLAGS := -d:release --app:lib --noMain -d:useMalloc -d:noSignalHandler --hints:off \
                --passC:-fvisibility=hidden --passL:-Wl,--version-script=$(CURDIR)/sdk/exports.map
PLUGIN_LIBS  := $(foreach p,$(PLUGINS),plugins/$(p)/$(p).$(PLUGIN_EXT))
# A Nim cache each: every main module is lib.nim, which would share one (two
# built at once, make -j, would spoil each other's).
PLUGIN_CACHE := $(or $(XDG_CACHE_HOME),$(HOME)/.cache)/nim

plugins: $(PLUGIN_LIBS)

# Each one after the player (vgmstream, Game Audio's, is built with it).
define plugin_rule
plugins/$(1)/$(1).$(PLUGIN_EXT): $$(wildcard plugins/$(1)/src/*.nim) $$(wildcard sdk/*) deps.lock | $(BIN)
	$$(NIM) c $$(PLUGIN_FLAGS) --nimcache:$(PLUGIN_CACHE)/mmp-plugin-$(1)_r -o:$$@ plugins/$(1)/src/lib.nim
endef
$(foreach p,$(PLUGINS) testplug,$(eval $(call plugin_rule,$(p))))

# AddressSanitizer build for plugin work: a plugin's memory bugs show where
# they happen (they share the player's heap). Run it with the plugins it built:
#   MMP_PLUGINS=build-asan/plugins ASAN_OPTIONS=detect_leaks=0 ./majestic-media-player-asan
ASAN_FLAGS := -d:useMalloc --debugger:native --passC:-fsanitize=address --passL:-fsanitize=address \
              --passC:-fno-omit-frame-pointer
.PHONY: asan
asan:
	@./tools/build.sh $(NIM) c -d:release $(ASAN_FLAGS) --nimcache:build-asan/cache/player -o:$(BIN)-asan $(SRC)
	for p in $(PLUGINS) testplug; do \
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
	for p in $(PLUGINS); do \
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
