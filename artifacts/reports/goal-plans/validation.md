# Goal plans (M5) - validation

This records the checks the PRD lists after milestone M5 (`.claude/agent/tasks/prd-goal-plans-own-workouts-spoken-coaching_261214.md`, VT-5.1 to VT-5.7).
ADR-0029 owns the decision and `CONTEXT.md` the terms.

## How to run it

```sh
cd ios/RepToday && xcodegen generate && cd ../..
xcodebuild -project ios/RepToday/RepToday.xcodeproj -scheme RepToday \
  -destination 'platform=iOS Simulator,name=iPhone 16' test \
  -only-testing:RepTodayTests/GoalPlanTests -only-testing:RepTodayTests/GoalPlanEvidenceTests
xcodebuild -project ios/RepToday/RepToday.xcodeproj -scheme RepTodayUITests \
  -destination 'platform=iOS Simulator,name=iPhone 16' test \
  -only-testing:RepTodayUITests/GoalPlanUITests
```

Add `REPTODAY_WRITE_EVIDENCE=1` to the first test command to regenerate the pictures in this folder.

## Results

| Check | What was seen | Result |
| --- | --- | --- |
| VT-5.1 Engine untouched | The same history with and without a goal builds identical sessions at 5, 10, 15, 20 and 30 minutes on every day of the rotation. | Pass |
| VT-5.2 Reached | The move as a Practice Movement, skipped, marked "couldn't finish" or replayed in a Custom Workout leaves the goal open. The first session with it as the user's own rung reaches it, on that session's date. | Pass |
| VT-5.3 Date | Dates match ones worked out by hand, move later after a missed week, and never fall before the Strength Phase can be earned when the goal needs it. | Pass |
| VT-5.4 Levels | Beginner, intermediate and advanced users each see their own rungs to a one-arm push-up, with the Strength Phase step before the first locked rung. | Pass |
| VT-5.5 Surface | A free or lapsed user sees the Premium invitation and a Premium user the goal, with and without history. Today reads the same for all three. | Pass |
| VT-5.6 Sync | A goal set, changed or removed on one device reaches the other with the profile. A profile stored before goals still opens. | Pass |
| VT-5.7 Views | The plan and the picker are whole and readable at the default and largest text sizes, and VoiceOver reads them in order. | Pass |

Each new test was also run once against a copy of the app with the behavior it guards broken, and each failed there.

## Pictures

- `plan-default.png`, `plan-largest-text.png`: the plan.
- `picker-default.png`, `picker-largest-text.png`: the goal picker.
- `reached.png`, `paused.png`: a reached goal, and a goal paused by a flagged area.
- `premium-empty-invitation.png`, `premium-history-invitation.png`: Premium, no goal picked yet.
- `free-empty.png`: a free user with no sessions yet.

## Known limit: dates behind the Strength Phase

The plan follows the app's own rules, and under the session engine as it stands those rules do not lead to the Strength Phase.
In 24 simulated runs of 200 days (three levels, 10 to 30 minutes, two difficulty ratings, every set completed, three sessions a week), no user earned it.
So a date for a goal that needs the Strength Phase will not come true until the engine is fixed, which is separate work.
The date rule needs no change when that lands.

## Not covered here

- A real purchase or lapse: the UI test sets the subscription with a Debug-only launch argument, because StoreKit test sessions do not reach an app launched by XCUITest.
- VoiceOver on a device: the order and words are read from the live accessibility tree in the Simulator.
- Two physical devices: VT-5.6 passes the profile through the same encoded form the account sync sends.
