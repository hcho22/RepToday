#!/bin/bash

# Runs the app's built unit tests on the simulators tools/ci-simulator.sh started on a GitHub Mac: all of
# them on one, or half of them on each of two at the same time.
#
# Xcode can split tests over copies of a simulator itself, but it makes and starts the copies during the run, so
# their push service cannot be stopped first (tools/ci-simulator.sh), and beside it a StoreKit test never ended.

set -euo pipefail

# About half of the suite's time. The second half is every suite not named here, so a new or renamed suite
# always runs, and only the balance suffers when these change.
readonly first_half=(
    TrainerPoseEvidenceTests PlayerLargeTextFitEvidenceTests AccountScreensEvidenceTests FoundationsEvidenceTests
    SaveBarLargeTextLayoutTests PushLegsCardEvidenceTests CompletionStatWrapEvidenceTests
)
readonly tests=("$DERIVED_DATA_PATH"/Build/Products/RepToday_*.xctestrun)

# A test still running after five minutes is stopped, named as failed, and the rest go on. Without a limit
# one hung test holds the Mac until the job is stopped. The slowest test took 88 seconds when this was set.
run() {
    local simulator=$1
    shift
    xcodebuild test-without-building -xctestrun "${tests[0]}" -destination "platform=iOS Simulator,id=$simulator" \
        -derivedDataPath "$DERIVED_DATA_PATH/on-$simulator" -test-timeouts-enabled YES \
        -default-test-execution-time-allowance 300 -maximum-test-execution-time-allowance 600 "$@"
}

if [[ -z ${SECOND_SIMULATOR:-} ]]; then
    run "$SIMULATOR"
    exit
fi

readonly log="$DERIVED_DATA_PATH/first-half.log"
run "$SECOND_SIMULATOR" "${first_half[@]/#/-only-testing:RepTodayTests/}" > "$log" 2>&1 &
first=$!
status=0
run "$SIMULATOR" "${first_half[@]/#/-skip-testing:RepTodayTests/}" || status=$?
wait "$first" || status=$?
echo 'The half that ran on the second simulator:'
cat "$log"
exit "$status"
