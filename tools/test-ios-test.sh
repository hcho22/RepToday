#!/bin/bash

# Offline test of tools/ios-test.sh, which agents and people run on a Mac whose memory other work needs
# too. It runs the real script against the project's real test sources, with stand-ins for xcrun and
# xcodebuild that only record what they were asked, so it needs no Xcode and starts no simulator.

set -euo pipefail

readonly root=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/reptoday-ios-test.XXXXXX")
trap 'rm -rf "$work"' EXIT
readonly calls="$work/calls"
readonly sandbox="$work/repo"
readonly made=11111111-1111-1111-1111-111111111111
readonly left=22222222-2222-2222-2222-222222222222
readonly busy=33333333-3333-3333-3333-333333333333
export CALLS="$calls" MADE="$made"

mkdir -p "$work/bin" "$sandbox/tools" "$sandbox/ios/RepToday"
cp "$root/tools/ios-test.sh" "$sandbox/tools/"
cp -R "$root/ios/RepToday/RepTodayTests" "$root/ios/RepToday/RepTodayUITests" "$sandbox/ios/RepToday/"

failures=0
expect() {
    local description=$1
    shift
    if "$@"; then echo "ok    $description"; else echo "FAIL  $description"; failures=$((failures + 1)); fi
}
called() { grep -qE -- "$1" "$calls"; }
not_called() { ! called "$1"; }

cat > "$work/bin/xcrun" <<'STUB'
#!/bin/bash
echo "xcrun $*" >> "$CALLS"
case "$2" in
    create) echo "$MADE" ;;
    list) printf '%s\n' "${DEVICES:-}" ;;
esac
STUB

cat > "$work/bin/xcodebuild" <<'STUB'
#!/bin/bash
echo "xcodebuild $*" >> "$CALLS"
if [[ "$*" == *test-without-building* ]]; then
    if [[ -n "${HANG:-}" ]]; then sleep 60; fi
    echo "	 Executed ${EXECUTED:-7} tests, with 0 failures (0 unexpected) in 1.0 (1.1) seconds"
    exit "${TEST_STATUS:-0}"
fi
exit "${BUILD_STATUS:-0}"
STUB
chmod +x "$work/bin/xcrun" "$work/bin/xcodebuild"
export PATH="$work/bin:$PATH"

status=0
run() { : > "$calls"; status=0; "$sandbox/tools/ios-test.sh" "$@" > "$work/out" 2>&1 || status=$?; }
simulator_gone() { called "simctl shutdown $made" && called "simctl delete $made"; }

# --- no simulator is left booted, however a run ends ---
run full
expect 'a passing run succeeds' test "$status" -eq 0
expect 'a passing run leaves no simulator' simulator_gone
TEST_STATUS=65 run full
expect 'a failing test fails the run with its status' test "$status" -eq 65
expect 'a failing test leaves no simulator' simulator_gone
BUILD_STATUS=65 run full
expect 'a failing build fails the run' test "$status" -eq 65
expect 'a failing build boots no simulator' not_called 'simctl bootstatus'
expect 'a failing build leaves no simulator' simulator_gone

: > "$calls"
HANG=1 "$sandbox/tools/ios-test.sh" full > "$work/out" 2>&1 &
stopped=$!
until called test-without-building; do sleep 0.05; done
kill -TERM "$stopped"
status=0; wait "$stopped" || status=$?
expect 'a stopped run ends as stopped' test "$status" -eq 143
expect 'a stopped run leaves no simulator' simulator_gone

DEVICES="    RepToday tests, run 99999999 ($left) (Booted)
    RepToday tests, run $$ ($busy) (Booted)
    iPhone 16 (44444444-4444-4444-4444-444444444444) (Booted)" run full
expect 'a run killed outright is cleaned up by the next' called "simctl delete $left"
expect "a run still going keeps its simulator" not_called "$busy"
expect "nobody else's simulator is touched" not_called 44444444

# --- which tests run ---
run quick
expect 'quick skips a suite that puts a screen in a window' called 'skip-testing:RepTodayTests/PushLegsCardEvidenceTests '
expect 'quick runs a suite that does not' not_called 'skip-testing:RepTodayTests/SteadyTrainingTests '
cat > "$sandbox/ios/RepToday/RepTodayTests/NewScreenTests.swift" <<'SWIFT'
final class NewScreenTests: XCTestCase {
    func testIt() { _ = HostedSurface.host(EmptyView(), size: .zero) }
}
SWIFT
run quick PushLegsCardEvidenceTests
expect 'quick skips a new screen suite with no list to edit' called 'skip-testing:RepTodayTests/NewScreenTests '
expect 'quick runs the screen suite it is given' not_called 'skip-testing:RepTodayTests/PushLegsCardEvidenceTests '
run only SteadyTrainingTests ExcludedPairTests/testOne
expect 'only runs the named suite and test' called '-scheme RepToday .*only-testing:RepTodayTests/SteadyTrainingTests -only-testing:RepTodayTests/ExcludedPairTests/testOne '
run only WelcomePageUITests
expect 'only runs a UI suite in its own scheme' called '-scheme RepTodayUITests .*only-testing:RepTodayUITests/WelcomePageUITests '
run full
expect 'full leaves nothing out' not_called 'skip-testing|only-testing'

# --- a run that proves nothing does not pass ---
run only NoSuchTests
expect 'a name no suite has is refused before anything starts' test "$status" -ne 0 -a ! -s "$calls"
EXECUTED=0 run full
expect 'a run of no tests fails' test "$status" -ne 0

# --- what is passed on to xcodebuild ---
run only SteadyTrainingTests -- -test-iterations 10 REPTODAY_WRITE_EVIDENCE=1
expect 'a build setting reaches the build' called 'xcodebuild .*REPTODAY_WRITE_EVIDENCE=1 build-for-testing'
expect 'a test flag reaches the tests only' test "$(grep -c -- '-test-iterations 10' "$calls")" -eq 1
expect 'a test that hangs is stopped' called 'test-timeouts-enabled YES .*test-without-building'

[[ $failures -eq 0 ]] || { echo "$failures failed." >&2; exit 1; }
echo 'All passed.'
