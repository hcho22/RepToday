#!/bin/bash

# Runs the app's tests on a simulator made for this run, and shuts it down and deletes it however the
# run ends. A simulator left booted keeps several gigabytes of memory with nothing running in it.
#
#   tools/ios-test.sh quick [<suite> ...]         every unit suite that shows no screen, plus the named ones
#   tools/ios-test.sh only <suite>[/<test>] ...   only the named suites or tests, unit or UI
#   tools/ios-test.sh full                        every unit suite, as GitHub runs them for a pull request
#
# What follows -- goes to xcodebuild: -- -test-iterations 10 -run-tests-until-failure, or
# -- REPTODAY_WRITE_EVIDENCE=1. IOS_TEST_DEVICE names another phone than the iPhone 16.

set -euo pipefail

readonly root=$(cd "$(dirname "$0")/.." && pwd)
readonly app="$root/ios/RepToday"
readonly unit="$app/RepTodayTests"
readonly ui="$app/RepTodayUITests"
readonly device="${IOS_TEST_DEVICE:-iPhone 16}"
# Spotlight indexes a build's thousands of files as they are written unless a folder above them ends in .noindex.
readonly work="$root/build/ios-test.noindex"
readonly name_prefix='RepToday tests, run '

usage() { sed -n '6,11s/^# \{0,1\}//p' "$0" >&2; exit 64; }

# The unit suites that put a screen in a window, read from their sources so a new one needs no list.
# They take most of the whole run's time, and GitHub runs them on every pull request that changes the app.
screen_suites() {
    grep -lE 'HostedSurface\.|UIHostingController\(|UIWindow\(' "$unit"/*.swift \
        | tr '\n' '\0' | xargs -0 sed -nE 's/^.*class ([A-Za-z0-9_]+) *: *[A-Za-z]*TestCase.*$/\1/p' | sort -u
}

# Which test bundle a suite is in. xcodebuild runs nothing, and succeeds, for a name it does not know.
bundle_of() {
    local declared="class $1 *: *[A-Za-z]*TestCase"
    if grep -qE "$declared" "$unit"/*.swift; then echo RepTodayTests
    elif grep -qE "$declared" "$ui"/*.swift; then echo RepTodayUITests
    else echo "No test suite is named $1." >&2; return 1
    fi
}

[[ $# -gt 0 ]] || usage
readonly mode=$1
shift
names=()
while [[ $# -gt 0 && $1 != -- ]]; do names+=("$1"); shift; done
[[ $# -eq 0 ]] || shift
# A build setting reaches the tests through the scheme, which xcodebuild reads while building.
settings=()
flags=()
for argument in "$@"; do
    if [[ $argument =~ ^[A-Z_]+= ]]; then settings+=("$argument"); else flags+=("$argument"); fi
done

scheme=RepToday
selection=()
case "$mode" in
    full)
        [[ ${#names[@]} -eq 0 ]] || usage
        ;;
    quick)
        for name in ${names[@]+"${names[@]}"}; do
            bundle=$(bundle_of "$name")
            [[ $bundle == RepTodayTests ]] || { echo "$name is a UI suite; run it with only." >&2; exit 64; }
        done
        while read -r suite; do
            [[ " ${names[*]-} " == *" $suite "* ]] || selection+=("-skip-testing:RepTodayTests/$suite")
        done < <(screen_suites)
        ;;
    only)
        [[ ${#names[@]} -gt 0 ]] || usage
        for name in "${names[@]}"; do
            bundle=$(bundle_of "${name%%/*}")
            [[ ${#selection[@]} -eq 0 || $bundle == "$bundle_before" ]] || { echo 'Run unit and UI suites separately.' >&2; exit 64; }
            bundle_before=$bundle
            [[ $bundle == RepTodayTests ]] || scheme=RepTodayUITests
            selection+=("-only-testing:$bundle/$name")
        done
        ;;
    *) usage ;;
esac

udid=''
child=''
finish() {
    local status=$?
    trap - EXIT
    [[ -z "$child" ]] || kill "$child" 2>/dev/null || true
    if [[ -n "$udid" ]]; then
        xcrun simctl shutdown "$udid" >/dev/null 2>&1 || true
        xcrun simctl delete "$udid" >/dev/null 2>&1 || true
    fi
    exit "$status"
}
trap finish EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP

# A run that was killed outright could not clean up. Its simulator's name carries its process id.
xcrun simctl list devices | sed -nE "s/^ *$name_prefix([0-9]+) \(([0-9A-F-]{36})\).*$/\1 \2/p" | while read -r pid left; do
    kill -0 "$pid" 2>/dev/null && continue
    xcrun simctl shutdown "$left" >/dev/null 2>&1 || true
    xcrun simctl delete "$left" >/dev/null 2>&1 || true
done

mkdir -p "$work"
readonly log="$work/$mode.log"
: > "$log"

# In the background and waited for, so a stop request ends the run at once instead of after xcodebuild.
xcodebuild_logged() {
    xcodebuild -project "$app/RepToday.xcodeproj" -scheme "$scheme" -destination "platform=iOS Simulator,id=$udid" \
        -derivedDataPath "$work/DerivedData" ${selection[@]+"${selection[@]}"} ${settings[@]+"${settings[@]}"} "$@" >> "$log" 2>&1 &
    child=$!
    local status=0
    wait "$child" || status=$?
    child=''
    return "$status"
}

failed() {
    grep -E 'error:|Failing tests:|^\*\* ' "$log" | sort -u | head -40 >&2 || true
    echo "Whole log: $log" >&2
    exit "$1"
}

udid=$(xcrun simctl create "$name_prefix$$" "$device")
echo "Building ($scheme)..."
xcodebuild_logged build-for-testing || failed $?
echo "Testing on a new $device..."
xcrun simctl bootstatus "$udid" -b >> "$log" 2>&1 || true
xcodebuild_logged -test-timeouts-enabled YES -default-test-execution-time-allowance 300 \
    -maximum-test-execution-time-allowance 600 ${flags[@]+"${flags[@]}"} test-without-building || failed $?

ran=$(sed -nE 's/^.*Executed ([0-9]+) tests?, with .*$/\1/p' "$log" | tail -1)
if [[ -z "$ran" || "$ran" -eq 0 ]]; then
    echo "No test ran." >&2
    failed 1
fi
grep -E 'Executed [0-9]+ tests?, with ' "$log" | tail -1 | sed 's/^[[:space:]]*//'
