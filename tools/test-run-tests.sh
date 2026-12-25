#!/usr/bin/env bash
# tools/run-tests.sh against a pretend Lua: a pass is a pass, and a failing case, a crash, a
# file that never ends and an interpreter that is not there each fail the run and are named.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
bad=0
cat > "$tmp/lua" <<'LUA'
#!/usr/bin/env bash
# called as: lua tests/run.lua test_x:
case "$2" in
  "$FAKE_BAD:")
    case "$FAKE_HOW" in
      fails) echo "  FAIL $2 a case"; echo; echo "3 passed, 1 failed, 4 run (0.1s)"; exit 1 ;;
      crashes) echo "lua: out of memory"; exit 1 ;;
      silent) exit 0 ;;
      hangs) echo "  run  $2 a case"; sleep 30 ;;
    esac ;;
esac
echo "4 passed, 0 failed, 4 run (0.1s)"
LUA
chmod +x "$tmp/lua"
try() {     # <what> <expected exit> <text the output must have>
  local got; got="$(LUA="${WITH:-$tmp/lua}" TEST_FILE_S=1 TEST_JOBS=2 tools/run-tests.sh ${ONLY:-} 2>&1)"; local rc=$?
  if [ "$rc" = "$2" ] && grep -qF -- "$3" <<< "$got"; then echo "ok   $1"
  else echo "FAIL $1: exit $rc, wanted $2 and '$3'"; sed 's/^/     /' <<< "$got"; bad=1; fi
}
all=$(ls tests/test_*.lua | wc -l)
export FAKE_BAD=none FAKE_HOW=
try "every file passes" 0 "$all test files, 0 failed"
ONLY="city trains" try "only the files asked for" 0 "2 test files, 0 failed"
ONLY="nosuchfile" try "a name that matches nothing is an error" 2 "no test file matches"
export FAKE_BAD=test_city
FAKE_HOW=fails try "a failing case" 1 "FAIL test_city: 3 passed, 1 failed, 4 run"
FAKE_HOW=crashes try "a crash" 1 "FAIL test_city: ended without a summary (exit 1)"
FAKE_HOW=silent try "an exit that says nothing" 1 "FAIL test_city: ended without a summary"
FAKE_HOW=hangs try "a file that never ends" 1 "FAIL test_city: stopped after 1s, in: test_city: a case"

# stopped from outside (a cancelled job): the tests it had started end with it
cat > "$tmp/slow" <<LUA
#!/usr/bin/env bash
echo \$\$ > "$tmp/pid"
exec sleep 60
LUA
chmod +x "$tmp/slow"
LUA="$tmp/slow" tools/run-tests.sh city > /dev/null 2>&1 & run=$!
for _ in $(seq 100); do [ -s "$tmp/pid" ] && break; sleep 0.1; done
kill -TERM "$run"; wait "$run"; rc=$?
for _ in $(seq 50); do kill -0 "$(cat "$tmp/pid")" 2>/dev/null || break; sleep 0.1; done
if [ -s "$tmp/pid" ] && [ "$rc" = 143 ] && ! kill -0 "$(cat "$tmp/pid")" 2>/dev/null; then echo "ok   stopped: nothing left running"
else echo "FAIL stopped: exit $rc, or its test lives on"; kill "$(cat "$tmp/pid")" 2>/dev/null; bad=1; fi

WITH=/nonexistent/lua ONLY=city try "no such interpreter" 1 "1 test files, 1 failed"
exit "$bad"
