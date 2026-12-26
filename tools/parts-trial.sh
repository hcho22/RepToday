#!/bin/bash
# usage: parts-trial.sh <N> <out> <products dir> <udid>...   runs the unit suite in N parts, each on its own started simulator.
n=$1; out=$2; products=$3; shift 3; mkdir -p "$out"
run=$(ls "$products"/*.xctestrun | head -1)
two=(TrainerPoseEvidenceTests PerSideSwapEvidenceTests HandsFreeBookendEvidenceTests StatusBarBackingEvidenceTests OnboardingStoryEvidenceTests MyWorkoutsEvidenceTests ScreenStillnessTests VisualWorkWindowEvidenceTests DarkAccentContrastEvidenceTests PaywallResultMessageLayoutTests SpokenCoachingControlsTests GroupRowLayoutTests MoreTimeAccessibilityEvidenceTests FixedTargetFinishCheckEvidenceTests PhaseProgressEvidenceTests)
three1=(TrainerPoseEvidenceTests CoachViewEvidenceTests PaywallResultMessageLayoutTests TelemetryConsentSurfaceTests ProgressTabSnapshotTests StrengthGraduationEvidenceTests PhaseProgressEvidenceTests ScreenStillnessTests)
three2=(PlayerLargeTextFitEvidenceTests FoundationsEvidenceTests CompletionStatWrapEvidenceTests TodayOnboardingVisualDirectionTests GoalPlanEvidenceTests MyWorkoutsEvidenceTests VisualWorkWindowEvidenceTests ProfileRowAlignmentEvidenceTests MoreTimeAccessibilityEvidenceTests FixedTargetFinishCheckEvidenceTests CycleStripLayoutEvidenceTests OnboardingStoryEvidenceTests)
only() { for s in "$@"; do echo "-only-testing:RepTodayTests/$s"; done; }
skip() { for s in "$@"; do echo "-skip-testing:RepTodayTests/$s"; done; }
case $n in
  1) args=("") ;;
  2) args=("$(only "${two[@]}")" "$(skip "${two[@]}")") ;;
  3) args=("$(only "${three1[@]}")" "$(only "${three2[@]}")" "$(skip "${three1[@]}" "${three2[@]}")") ;;
esac
s=$(date +%s); pids=()
for ((i = 0; i < n; i++)); do
  j=$((i + 1)); udid=${!j}
  # shellcheck disable=SC2086
  ( xcodebuild test-without-building -xctestrun "$run" -destination "platform=iOS Simulator,id=$udid" \
      -derivedDataPath "$out/dd-$n-$i" ${args[$i]} > "$out/tests-$n-$i.log" 2>&1
    echo "part $((i + 1)) of $n: exit=$? $(( $(date +%s) - s ))s first test $(grep -m1 -oE "started at [0-9: -]+" "$out/tests-$n-$i.log") $(grep -E 'Executed [0-9]+ tests' "$out/tests-$n-$i.log" | tail -1)"
  ) & pids+=($!)
done
for p in "${pids[@]}"; do wait "$p"; done
echo "$n parts together: $(( $(date +%s) - s ))s"
