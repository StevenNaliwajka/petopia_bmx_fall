#!/usr/bin/env bash
# Run the map's offline suite, a process per test file (tests/run.lua on the BMX addon's
# harness; it says where it looks for the addon). What .gitlab-ci.yml's validate job runs.
#
#   tools/run-tests.sh                 every test file
#   tools/run-tests.sh city trains     only the files whose name contains one of these
#
# A process each, so a file's memory goes back when it is done, and one that never ends is
# stopped after TEST_FILE_S seconds (900) and named instead of holding the job until its own
# limit. TEST_JOBS of them side by side (default 1; test_skategm is as long as the rest
# together, so 2 is as many as help). LUA= picks the interpreter: luajit if there is one (what
# the game runs, and several times faster here), else lua5.1.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2

LUA="${LUA:-$(command -v luajit || command -v lua5.1)}"
[ -n "$LUA" ] || { echo "no luajit or lua5.1 here: install one, or set LUA=" >&2; exit 2; }

# the slow one first, so it is not left to run alone at the end
files=()
for f in tests/test_skategm.lua tests/test_*.lua; do
  n="$(basename "$f" .lua)"
  case " ${files[*]-} " in *" $n "*) continue ;; esac
  want=$(( $# == 0 ))
  for a in "$@"; do case "$n" in *"$a"*) want=1 ;; esac; done
  [ "$want" = 1 ] && files+=("$n")
done
[ "${#files[@]}" -gt 0 ] || { echo "no test file matches: $*" >&2; exit 2; }

out="$(mktemp -d)"
export LUA out LIMIT="${TEST_FILE_S:-900}"
one() {
  local t rc s; t=$(date +%s)
  # "name:" is how a case's label starts, so this is that file's cases and no other's.
  # BMX_TEST_FILE has the harness load that file alone and say which case it is on, so one
  # that is stopped can be named.
  BMX_TEST_FILE="$1" timeout --foreground -k 10 "$LIMIT" "$LUA" tests/run.lua "$1:" > "$out/$1" 2>&1; rc=$?
  s=$(grep -E '^[0-9]+ passed, [0-9]+ failed, [0-9]+ run' "$out/$1" | tail -1)
  case "$rc" in
    0) [ -n "$s" ] || { s="ended without a summary"; rc=1; } ;;
    124|137) s="stopped after ${LIMIT}s, in: $(grep '^  run  ' "$out/$1" | tail -1 | cut -c8-)" ;;
    *) [ -n "$s" ] || s="ended without a summary (exit $rc)" ;;
  esac
  if [ "$rc" = 0 ]; then
    echo "ok   $1: $s, $(( $(date +%s) - t ))s in all"
  else
    touch "$out/$1.bad"
    { echo "FAIL $1: $s"; grep -vE '^  (run|ok) ' "$out/$1" | tail -60 | sed 's/^/     /'; } > "$out/$1.say"
    cat "$out/$1.say"
  fi
}
export -f one
printf '%s\n' "${files[@]}" > "$out/.files"
# All of them in a process group of their own (timeout --foreground stays in it), so that when
# this script is stopped, a cancelled job say, one signal ends every test it had started.
setsid xargs -P "${TEST_JOBS:-1}" -I{} bash -c 'one "$1"' _ {} < "$out/.files" &
pool=$!
trap 'kill -TERM -- "-$pool" 2>/dev/null; rm -rf "$out"' EXIT
trap 'exit 143' TERM INT HUP
wait "$pool"

# counted by what is there, so a file that never got to run is a failure too
bad=0
for n in "${files[@]}"; do { [ -s "$out/$n" ] && [ ! -e "$out/$n.bad" ]; } || bad=$((bad + 1)); done
echo "${#files[@]} test files, $bad failed"
[ "$bad" = 0 ]
