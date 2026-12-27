#!/bin/bash

# Starts the simulators a GitHub Mac runs the app's tests on from the files another one kept, which takes
# about 15 seconds each. A new simulator's first start keeps all three of the Mac's cores busy for minutes:
# it moves its data into place and indexes it, and goes on doing so while the first tests run.
#
#   tools/ci-simulator.sh choose <iOS major> <device>   makes the simulator and names the files to fetch for it
#   tools/ci-simulator.sh start [pair]                  starts it from those files, or as new when there are none
#   tools/ci-simulator.sh keep                          starts it as new and packs the files it leaves
#
# .github/workflows/kept-simulators.yml keeps the files in GitHub's cache; the iOS jobs in ci.yml use them.
# `choose` hands the rest of the job SIMULATOR, DESTINATION and SIMULATOR_FILES, the name in the cache, and
# `start pair` also starts a copy, SECOND_SIMULATOR. There is no copy without the files: two first starts at
# once are slower than one simulator running every test.

set -euo pipefail

readonly devices="$HOME/Library/Developer/CoreSimulator/Devices"
readonly files=kept-simulator.tar.zst

tell_job() { echo "$1" | tee -a "$GITHUB_ENV"; }

# Ends a command that has not finished after some seconds. macOS has no `timeout`.
within() {
    local seconds=$1 command timer status=0
    shift
    "$@" &
    command=$!
    { sleep "$seconds"; kill "$command"; } > /dev/null 2>&1 &
    timer=$!
    wait "$command" || status=$?
    pkill -P "$timer" || true
    return "$status"
}

# Stops a simulator's push notification service, which no test uses. On GitHub's Macs it cannot reach Apple: it
# tries again without a pause and logs every try, which took a third of the Mac's processor for as long as the
# iOS 18 tests ran and made StoreKit tests wait for minutes. Disabled as well, so that nothing loads it again.
stop_push_service() {
    local step
    for step in disable bootout; do
        within 60 xcrun simctl spawn "$1" launchctl "$step" system/com.apple.apsd ||
            echo "::warning::The push service of simulator $1 may still run (launchctl $step), which slows the tests."
    done
}

case "${1:-}" in
    choose)
        # The newest runtime of that major version, so a point update on GitHub's image needs no change here.
        read -r runtime build < <(xcrun simctl list runtimes available -j | jq -r --arg major "iOS-$2-" '
            [.runtimes[] | select(.identifier | contains($major))]
            | sort_by(.version | split(".") | map(tonumber)) | last | "\(.identifier) \(.buildversion)"')
        [[ $runtime == *iOS-$2-* ]] || { echo "::error::No iOS $2 simulator runtime on this image"; exit 1; }
        udid=$(xcrun simctl create "$3" "$3" "$runtime")
        tell_job "SIMULATOR=$udid"
        tell_job "DESTINATION=platform=iOS Simulator,id=$udid"
        # The files fit only the runtime and the device they come from.
        tell_job "SIMULATOR_FILES=simulator-$build-${3// /-}"
        ;;
    start)
        if [[ -f $files ]]; then
            rm -rf "${devices:?}/$SIMULATOR/data"
            if tar -C "$devices/$SIMULATOR" -xf "$files"; then
                # Copied before the first one starts: only a simulator that is shut down can be.
                if [[ ${2:-} == pair ]]; then second=$(xcrun simctl clone "$SIMULATOR" "$SIMULATOR copy") || true; fi
                if within 180 xcrun simctl bootstatus "$SIMULATOR" -b; then
                    stop_push_service "$SIMULATOR"
                    [[ ${2:-} == pair ]] || exit 0
                    if within 180 xcrun simctl bootstatus "$second" -b; then
                        stop_push_service "$second"
                        tell_job "SECOND_SIMULATOR=$second"
                    else
                        echo '::warning::The second simulator did not start, so one runs every test.'
                        xcrun simctl shutdown "$second" || true
                    fi
                    exit 0
                fi
            fi
            echo '::warning::The kept simulator did not start, so a new one starts instead.'
            xcrun simctl shutdown "$SIMULATOR" || true
            xcrun simctl erase "$SIMULATOR"
        fi
        xcrun simctl bootstatus "$SIMULATOR" -b
        stop_push_service "$SIMULATOR"
        ;;
    keep)
        xcrun simctl bootstatus "$SIMULATOR" -b
        # `bootstatus` returns long before the simulator is done with its first start. Nothing tells when it
        # is, and this runs only when GitHub's image brings a new runtime, so it gets plenty of time.
        sleep 600
        xcrun simctl shutdown "$SIMULATOR"
        # Not left to the cache action, whose GNU tar drops the extended attributes the simulator reads.
        tar -C "$devices/$SIMULATOR" --zstd -cf "$files" data
        ls -lh "$files"
        ;;
    *) sed -n '7,9s/^# \{0,1\}//p' "$0" >&2; exit 64 ;;
esac
