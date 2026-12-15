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

Run on an iPhone 13 Pro, with a Debug check copy installed beside the release app under a separate bundle id and Premium switched on through the Debug launch setting.
The Debug build writes `Documents/session-audio-log.jsonl`, which was read back after each run.
It records each line spoken, the clock tick, the audio held and let go, iOS stopping the app, button presses, audio interruptions and each call's start and end.
The screen leaving and returning were added to it partway through.
The check copy first carried the release app's name on the Home Screen, so some runs may have gone to the release app instead; it was then renamed.
A result counts as shown only where the check copy's own log or saved data shows it.

| Test | Result |
| --- | --- |
| VT-3.1 Pocket session | Shown, passed. The phone locked 8 seconds in. The voice spoke 177 lines over 28 locked minutes, every halfway and countdown cue among them, with no gap where iOS stopped the app, and the audio was let go at the end. One 30-minute workout was saved with all 8 movements complete and none skipped, and no unfinished session was left. |
| VT-3.2 Voice off | Not shown. The tester reported it passed, but the log of the time could not record a voice-off run, and the run may have gone to the release app. |
| VT-3.3 Headphones, nothing playing | Not shown. The tester reported it passed, but the check copy's log has no locked voiced session with nothing playing and no button press. |
| VT-3.3 Headphones, music playing | Shown in part. With music playing, the voice spoke over it while locked and the workout ran on for about a minute. The button press goes to the music app by design, so the app logs none; the tester reported the music paused and the workout kept going. |
| VT-3.4 Call | Not shown. The tester reported the workout paused during a call, but the check copy logged no call and no audio interruption in either attempt. |
| VT-3.5 Kill | Shown in part. After a voiced session, the check copy held a resumable session at the step the voice was on, and its process was gone. The tester reported that reopening offered to resume. |
| VT-3.6 Review | A release step after merge: submit a TestFlight build with the audio background mode for external review. |

The log of VT-3.1 also exposed a defect, fixed before merge: a session that ended while locked kept its off-screen clock running, so returning to the completion screen read the suspended time as iOS stopping a live session.
`LockedSessionTests` now asserts the clock stops at the end.

Owed before release: VT-3.2, VT-3.3 with nothing playing and VT-3.4, on a build whose log shows them.
