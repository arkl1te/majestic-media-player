#!/usr/bin/env bash
# Builds libvgmstream (vendor/vgmstream, pinned in deps.lock), the decoder of
# game audio formats (plugins/gameaudio/src/vgm.nim), as a static library Game Audio's
# library links in: vendor/vgmstream-build. Sourced by tools/build.sh, which builds it
# again only when the pinned commit or this script changes.
#
# Its codecs come from the system's libraries (mpg123, libvorbis, FFmpeg,
# speex, found by vgmstream's CMake: a missing one leaves its formats out)
# and the two CELT versions FSB files use, which vgmstream's CMake fetches
# from xiph.org and builds itself (static, their symbols renamed apart).
# vendor/vgmstream-build/link.txt holds the linker flags for what was built;
# without it (no cmake, a failed build) Game Audio builds without vgmstream,
# unless MMP_REQUIRE_VGMSTREAM is set (CI): then that stops the build, the
# end of vgmstream's build log shown.
#
# On Windows (tools/windows.sh) MSVC builds it (the newest Visual Studio
# cmake finds: CI's moved from 2022 to 2026), linking the codec DLLs
# vgmstream ships in ext_libs/dll-x64 through import libraries made from
# their .def files.

VGM_SRC=vendor/vgmstream
VGM_OUT=vendor/vgmstream-build

# vgm_skip WHY: said, and the build goes on without vgmstream, unless it's
# required (MMP_REQUIRE_VGMSTREAM): then it stops, with the build log's end.
vgm_skip() {
  pb_log "WARNING: $1"
  if [[ -n ${MMP_REQUIRE_VGMSTREAM:-} ]]; then
    if [[ -f $VGM_OUT.log ]]; then tail -n 60 "$VGM_OUT.log" >&2; fi
    echo "vgmstream is required here (MMP_REQUIRE_VGMSTREAM)" >&2
    exit 1
  fi
}

# vgm_flag NAME -> ON/OFF, as vgmstream's CMake settled the option.
vgm_flag() { sed -n "s/^$1:BOOL=//p" "$VGM_OUT/CMakeCache.txt" | head -1; }

# vgm_cmake: cmake, or Visual Studio's own copy on Windows.
vgm_cmake() {
  if command -v cmake >/dev/null 2>&1; then echo cmake; return; fi
  local vswhere="${PROGRAMFILES_X86:-/c/Program Files (x86)}/Microsoft Visual Studio/Installer/vswhere.exe" vs
  [[ -x $vswhere ]] || return 1
  vs=$("$vswhere" -latest -products '*' -property installationPath 2>/dev/null | tr -d '\r')
  vs=$(cygpath -u "$vs" 2>/dev/null || echo "$vs")
  [[ -x "$vs/Common7/IDE/CommonExtensions/Microsoft/CMake/CMake/bin/cmake.exe" ]] || return 1
  echo "$vs/Common7/IDE/CommonExtensions/Microsoft/CMake/CMake/bin/cmake.exe"
}

# vgm_run LABEL PCT CMD...: runs a build step, its output kept for when it fails.
vgm_run() {
  local label=$1 pct=$2
  shift 2
  pb_task "vgmstream" "$pct" "$label"
  "$@" > "$VGM_OUT.log" 2>&1
}

build_vgmstream() {
  local rev cm stamp jobs
  [[ -d $VGM_SRC/.git ]] || return 0
  rev=$(git -C "$VGM_SRC" rev-parse HEAD)
  stamp="$rev $(cksum < tools/vgmstream.sh | cut -d' ' -f1)"
  [[ -f $VGM_OUT/link.txt && $(cat "$VGM_OUT/.stamp" 2>/dev/null) == "$stamp" ]] && return 0
  rm -rf "$VGM_OUT"
  mkdir -p "$VGM_OUT"
  if ! cm=$(vgm_cmake); then
    vgm_skip "cmake not found: building without vgmstream (game audio formats won't play)."
    return 0
  fi
  jobs=$(nproc 2>/dev/null || echo 4)
  local common=(-DBUILD_CLI=OFF -DBUILD_V123=OFF -DBUILD_AUDACIOUS=OFF -DBUILD_FB2K=OFF
                -DBUILD_WINAMP=OFF -DBUILD_XMPLAY=OFF -DBUILD_SHARED_LIBS=OFF)
  if [[ ${OS:-} == Windows_NT ]]; then
    # FFMPEG_PATH set: vgmstream's own FFmpeg (ext_includes, ext_libs' DLLs), where
    # it would look for one installed and, finding none, build without FFmpeg. The
    # static C runtime (/MT), as Nim links Game Audio's DLL: CMake's default (/MD)
    # leaves the C runtime's imports unresolved there.
    if ! vgm_run "configuring" 10 "$cm" -S "$VGM_SRC" -B "$VGM_OUT" -A x64 "${common[@]}" \
           -DFFMPEG_PATH="$(cygpath -m "$PWD/$VGM_SRC/ext_includes/ffmpeg")" \
           -DCMAKE_POLICY_DEFAULT_CMP0091=NEW -DCMAKE_MSVC_RUNTIME_LIBRARY=MultiThreaded ||
       ! vgm_run "compiling" 40 "$cm" --build "$VGM_OUT" --config Release -j "$jobs" \
           --target libvgmstream libmpg123 libvorbis ffmpeg libcelt libspeex; then
      vgm_skip "vgmstream failed to build ($VGM_OUT.log): building without it."
      return 0
    fi
    # Import libraries for the DLLs the player then ships beside itself.
    local libs=("$VGM_OUT/src/Release/libvgmstream.lib") l
    for l in libmpg123-0 libvorbis avcodec avformat avutil swresample libcelt-0061 libcelt-0110 libspeex-1; do
      [[ -f $VGM_OUT/ext_libs/$l.lib ]] && libs+=("$VGM_OUT/ext_libs/$l.lib")
    done
    for l in "${libs[@]}"; do printf '"%s" ' "$(cygpath -w "$PWD/$l")"; done > "$VGM_OUT/link.txt"
  else
    local gen=()
    command -v ninja >/dev/null 2>&1 && gen=(-G Ninja)
    if ! vgm_run "configuring" 10 "$cm" -S "$VGM_SRC" -B "$VGM_OUT" "${gen[@]}" -DCMAKE_BUILD_TYPE=Release "${common[@]}"; then
      vgm_skip "vgmstream failed to configure ($VGM_OUT.log): building without it."
      return 0
    fi
    local targets=(libvgmstream)
    [[ $(vgm_flag USE_CELT) == ON ]] && targets+=(CELT_0061_MAKE CELT_0110_MAKE)
    if ! vgm_run "compiling" 40 "$cm" --build "$VGM_OUT" -j "$jobs" --target "${targets[@]}"; then
      if [[ $(vgm_flag USE_CELT) == ON ]] &&  # CELT's download failed, say: without it
         vgm_run "configuring (no CELT)" 60 "$cm" -S "$VGM_SRC" -B "$VGM_OUT" -DUSE_CELT=OFF &&
         vgm_run "compiling (no CELT)" 70 "$cm" --build "$VGM_OUT" -j "$jobs" --target libvgmstream; then
        pb_log "WARNING: vgmstream built without CELT (some FSB files won't play): see $VGM_OUT.log."
      else
        vgm_skip "vgmstream failed to build ($VGM_OUT.log): building without it."
        return 0
      fi
    fi
    # What was built, in link order: vgmstream before the libraries it calls.
    local flags=("\"$PWD/$VGM_OUT/src/libvgmstream.a\"")
    if [[ $(vgm_flag USE_CELT) == ON ]]; then
      flags+=("\"$PWD/$VGM_OUT/dependencies/celt-0061/libcelt/.libs/libcelt.a\""
              "\"$PWD/$VGM_OUT/dependencies/celt-0110/libcelt/.libs/libcelt0.a\"")
    fi
    [[ $(vgm_flag USE_MPEG) == ON ]] && flags+=(-lmpg123)
    [[ $(vgm_flag USE_VORBIS) == ON ]] && flags+=(-lvorbisfile -lvorbis -logg)
    [[ $(vgm_flag USE_FFMPEG) == ON ]] && flags+=(-lavformat -lavcodec -lavutil -lswresample)
    [[ $(vgm_flag USE_SPEEX) == ON ]] && flags+=(-lspeex)
    flags+=(-lm)
    echo "${flags[*]}" > "$VGM_OUT/link.txt"
  fi
  echo "$stamp" > "$VGM_OUT/.stamp"
  rm -f "$VGM_OUT.log"
  pb_task "vgmstream" 100 "built"
  pb_close_task
}
