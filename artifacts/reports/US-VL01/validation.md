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
| VT-3.6 Review | A release step: submit a TestFlight build with the audio background mode for external review. Done in the second round below. |

The log of VT-3.1 also exposed a defect, fixed before merge: a session that ended while locked kept its off-screen clock running, so returning to the completion screen read the suspended time as iOS stopping a live session.
`LockedSessionTests` now asserts the clock stops at the end.

VT-3.2, VT-3.3 with nothing playing and VT-3.4 were owed before release, on a build whose log shows them; the second round below shows them.

## Second round on build 10

Run on the same iPhone 13 Pro, on iOS 27.2.1, with a Debug copy of build 10 installed beside the release app under its own name and bundle id, and Premium switched on through the Debug launch setting.
Its log also records the step, the set and the seconds left on the countdown at every lock, unlock, pause and resume, so a held remainder is read from the log rather than from the tester's report.

| Test | Result |
| --- | --- |
| VT-3.2 Voice off | Shown, passed. With the voice off, the phone was locked mid-set at 63 seconds left and the session let its audio go; it was unlocked 23 seconds later, still at 63. Locked again at 47, it was unlocked 7 seconds later at 47. The waits were shorter than the 60 seconds the check names; with the voice off the countdown stops the moment the app leaves the screen, so the length of the wait does not move it. |
| VT-3.3 Headphones, nothing playing | Shown, passed. Voiced and locked, with the app holding the audio alone, a play/pause press froze the set at 30 seconds left and stopped the tick. The phone was unlocked 8 seconds later, still at 30, and a second press 2 seconds after that resumed it at 30; the set ended exactly 30 seconds later. The log records the remote command, not whether the headphones or the Lock Screen controls sent it. |
| VT-3.4 Call | Shown with a call the iPhone placed, passed. iOS logged the call dialing and connecting while the voiced session was on screen mid-hold. iOS stopped the app's audio 8 seconds after the call connected, and the hold paused there, at 20 seconds left. It stayed paused at 20 through the call's end and the return to the screen, and nothing was spoken from the call's start to its end. The session pauses when iOS stops its audio, not when the call starts; no cue fell due in those 8 seconds. A received call, with its ringing, was not run; the release owner accepted the placed call as the call check. |
| VT-3.6 Review | Submitted on 2026-12-16: build 10, with the audio background mode, went to external beta review in a group with no testers, with review notes that say why the app plays audio in the background and how to hear it. Passed: App Store Connect listed build 10 as Approved, in that group, when checked later on 2026-12-16. |
