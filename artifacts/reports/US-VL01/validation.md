# US-VL01 and US-VL02 - the voice with the phone locked

This file records how the locked-phone voice (milestone M3 of the goal plans, own workouts and spoken coaching PRD) was checked.
The decision is ADR-0030; the feasibility check it builds on is `artifacts/reports/US-LC01/validation.md`.

## Automated checks

| Check | Result |
| --- | --- |
| `LockedSessionTests` (13 unit tests, `RepToday` scheme) | Pass, and pass 10 times in a row with no retries (130 of 130). |
| Each test can fail | Three deliberate breaks, each restored afterwards: switching off off-screen running fails 5 tests; inverting the headphone toggle fails the headphone test; disabling the suspension check fails the late-call and iOS-stopped tests. |
| `LockedSessionUITests` (2 XCUITests, `RepTodayUITests` scheme, iOS Simulator) | Pass, and pass 10 times in a row (20 of 20). With the voice on, the workout counts down while the app is in the background; with the voice off, it waits. Switching off off-screen running fails the voice-on test. |
| Full `RepToday` unit suite | Pass. |

The Simulator never suspends a background app, so the UI test shows the session keeps counting off screen but cannot show iOS letting it run; that needs a real iPhone.

## Real-iPhone checks (VT-3.1 to VT-3.5)

Run on a Debug check copy installed beside the release app under a separate bundle id, with Premium switched on through the Debug launch setting.
The Debug build writes `Documents/session-audio-log.jsonl` (each line spoken, iOS stopping the app, and each call's start and end), which is read back after each run.

| Test | Result |
| --- | --- |
| VT-3.1 Pocket session | Pending. |
| VT-3.2 Voice off | Pending. |
| VT-3.3 Headphones, nothing playing | Pending. |
| VT-3.3 Headphones, music playing | Pending. |
| VT-3.4 Call | Pending. |
| VT-3.5 Kill | Pending. |
| VT-3.6 Review | A release step after merge: submit a TestFlight build with the audio background mode for external review. |
