#!/usr/bin/env bash
# The plugins, each its own repository in plugins/<id> (ignored here; the test
# plugin aside, which stays tracked and has no build.sh: the Makefile builds it).
#   tools/plugins.sh fetch        clone each plugin plugins.lock pins that plugins/ lacks,
#                                 at its pinned commit
#   tools/plugins.sh status       say, for each plugin folder, where it's from: its commit,
#                                 branch, uncommitted changes; warn when it's behind its pin
#   tools/plugins.sh build [ID]   fetch, status, then build each plugin folder with a build.sh
#                                 with that build.sh, against this tree's sdk/ (ID: that one
#                                 alone, no fetch nor status)
#   tools/plugins.sh dist         the same, each also making its release folder,
#                                 plugins/<id>/dist/<id> (library, manifest, licenses): what
#                                 releases bundle
# A local folder always wins over the pin: work in progress is built as it is, and said so.
# NIM, NIMFLAGS and MMP_REQUIRE_VGMSTREAM go on to the plugins' build.sh.
set -euo pipefail
cd "$(dirname "$0")/.."

say() { echo "plugins: $*" >&2; }

# lock: "id url commit" per plugins.lock line.
lock() { sed -e 's/\r$//' -e 's/#.*//' plugins.lock | awk 'NF >= 3 { print $1, $2, $3 }'; }

fetch() {
  local id url rev
  while read -r id url rev; do
    [[ -e plugins/$id ]] && continue
    say "$id: cloning $url at ${rev:0:7} (its pin)"
    git clone -q "$url" "plugins/$id"
    git -C "plugins/$id" -c advice.detachedHead=false checkout -q "$rev"
  done < <(lock)
}

status() {
  local dir id pin head where dirty
  for dir in plugins/*/; do
    dir=${dir%/}
    id=${dir#plugins/}
    [[ $id == testplug ]] && continue  # the player's own (the Makefile builds it)
    pin=$(lock | awk -v id="$id" '$1 == id { print $3 }')
    [[ -f $dir/build.sh ]] || say "WARNING: $id: $dir has no build.sh: not built"
    if ! git -C "$dir" rev-parse --git-dir >/dev/null 2>&1 ||
       [[ $(git -C "$dir" rev-parse --show-toplevel) != "$(cd "$dir" && pwd -P)" ]]; then
      say "$id: $dir, not a clone of its own (built as it is)"
      continue
    fi
    head=$(git -C "$dir" rev-parse HEAD)
    where=$(git -C "$dir" symbolic-ref -q --short HEAD || echo "detached")
    dirty=""
    [[ -n $(git -C "$dir" status --porcelain) ]] && dirty=", with uncommitted changes"
    say "$id: $dir, $where @ ${head:0:7}$dirty${pin:+ (pinned: ${pin:0:7})}"
    [[ -z $pin || $head == "$pin" ]] && continue
    if ! git -C "$dir" cat-file -e "$pin^{commit}" 2>/dev/null; then
      say "WARNING: $id: its pin ${pin:0:7} isn't in $dir (git -C $dir fetch)"
    elif git -C "$dir" merge-base --is-ancestor "$head" "$pin"; then
      say "WARNING: $id: $dir is behind its pin ${pin:0:7}: older than what releases bundle"
    elif ! git -C "$dir" merge-base --is-ancestor "$pin" "$head"; then
      say "WARNING: $id: $dir and its pin ${pin:0:7} have parted ways"
    fi
  done
}

# build_all [dist] [ID]
build_all() {
  local mode=$1 only=${2:-} dir id
  if [[ -z $only ]]; then  # one alone: the Makefile's, after its own fetch and status
    fetch
    status
  fi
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
  fetch)  fetch ;;
  status) status ;;
  build)  build_all build "${2:-}" ;;
  dist)   build_all dist ;;
  *) sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
