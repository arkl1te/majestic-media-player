#!/usr/bin/env bash
# Plugins being worked on, each its own repository cloned into plugins/<id>
# (ignored here; the test plugin aside, which stays tracked and has no build.sh:
# the Makefile builds it). No release of the player comes with plugins: people
# install them from View > Plugins... (the plugin index, plugin-index.json).
#   tools/plugins.sh status       say, for each plugin folder, where it stands: its
#                                 branch, commit, uncommitted changes
#   tools/plugins.sh build [ID]   status, then build each plugin folder with a build.sh
#                                 with that build.sh, against this tree's sdk/ (ID: that one
#                                 alone, no status)
#   tools/plugins.sh dist         the same, each also making its release folder and zip
#                                 (plugins/<id>/dist/)
# NIM, NIMFLAGS and MMP_REQUIRE_VGMSTREAM go on to the plugins' build.sh.
set -euo pipefail
cd "$(dirname "$0")/.."

say() { echo "plugins: $*" >&2; }

status() {
  local dir id head where dirty
  for dir in plugins/*/; do
    dir=${dir%/}
    id=${dir#plugins/}
    [[ $id == testplug ]] && continue  # the player's own (the Makefile builds it)
    if [[ ! -f $dir/build.sh ]]; then
      say "WARNING: $id: $dir has no build.sh: not built"
      continue
    fi
    if ! git -C "$dir" rev-parse --git-dir >/dev/null 2>&1 ||
       [[ $(git -C "$dir" rev-parse --show-toplevel) != "$(cd "$dir" && pwd -P)" ]]; then
      say "$id: $dir, not a clone of its own (built as it is)"
      continue
    fi
    head=$(git -C "$dir" rev-parse HEAD)
    where=$(git -C "$dir" symbolic-ref -q --short HEAD || echo "detached")
    dirty=""
    [[ -n $(git -C "$dir" status --porcelain) ]] && dirty=", with uncommitted changes"
    say "$id: $dir, $where @ ${head:0:7}$dirty"
  done
}

# build_all build|dist [ID]
build_all() {
  local mode=$1 only=${2:-} dir id
  [[ -z $only ]] && status  # one alone: the Makefile's, after its own status
  for dir in plugins/*/; do
    dir=${dir%/}
    id=${dir#plugins/}
    [[ -f $dir/build.sh ]] || continue
    [[ -z $only || $only == "$id" ]] || continue
    say "$id: building"
    if [[ $mode == dist ]]; then MMP_SDK=$PWD/sdk "$dir/build.sh" dist
    else MMP_SDK=$PWD/sdk "$dir/build.sh"; fi
  done
}

case "${1:-}" in
  status) status ;;
  build)  build_all build "${2:-}" ;;
  dist)   build_all dist ;;
  *) sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
