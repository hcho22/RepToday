# US-SC03: a saved 45/60 session plays out as built - validation

A session paused at 45 minutes on an earlier build is offered back after the upgrade, resumes where it stopped, plays its stored stations, pauses and rests, and is logged as a 45-minute session.
`SessionAssembly.maxRestSeconds` stays 120, the player's ceiling for saved sessions and Custom Workouts.
What was built is in `docs/implementation-log.md` ("The 30-minute session cap: lengths and clamps"); the unit coverage is the matching row of `docs/test-coverage.md`.

## Environment

The same lane-owned Simulator run as `../US-SC02/` (iPhone 16, iOS 18.6, `main` at `a232244` installed first, this branch installed over it without erasing; `../US-SC02/simctl-installs.log`), observed 2026-12-08.
On `main` the walk chose 45 minutes, pressed Start, played the warm-up and two stations of round one with Done, then went to the home screen and terminated the app.

## What `main` stored

`paused-session-stored-by-main.txt` is read from the paused snapshot in the Simulator's store before the upgrade.
For this fresh (cold-start) user `main` built a 45-minute Push Day of two main stations, one Practice Movement and two Core Sprinkles, with the pause between stations grown to 0:35 and round rests of 0:25.
On `main` no 45-minute Push Day for a new user reaches the two-minute beginner round rest (the fit fills with reps first), so the two-minute rest is pinned by the committed 60-minute beginner Pull Day snapshot in `SavedLongSessionResumeTests`.

## Scenarios

| Requirement | Observed | Result | Evidence |
| --- | --- | --- | --- |
| Resume offer after the upgrade | "Pick up where you left off - You're on Wide Push-Up, exercise 5 of 9", Resume and Discard | Pass | `03-after-upgrade-resume-offer.png` |
| Resumes where it stopped | Wide Push-Up, round 1 of 4, as paused | Pass | `xcuitest-log.txt` |
| Pauses between stations as stored | Every pause opened at 0:35 (read at 0:34-0:35), none at 0:15 | Pass | `04-pause-between-stations-0-35.png`, `xcuitest-log.txt` |
| Round rests as stored | Every round rest opened at 0:25 (read at 0:24-0:25), none shortened | Pass | `05-round-rest-0-25.png`, `xcuitest-log.txt` |
| Plays to completion | "You showed up.", 24 sets (5 stations x 4 + 4 stretches) | Pass | `06-completion.png` |
| Logged as played | The log records `requestedMinutes` 45 (2 minutes played with Done taps); the paused snapshot is cleared | Pass | `../US-SC02/simctl-installs.log`, `07-progress.png` |
| Two-minute round rest plays in full | The committed 60-minute snapshot plays every 2:00 round rest and 1:00 pause as stored | Pass (unit) | `SavedLongSessionResumeTests` |
| 45-minute snapshot replays | The committed 45-minute beginner Push Day snapshot (four main and Practice stations, two Core Sprinkles) plays to the end with every station logged at full sets and `requestedMinutes` 45 | Pass (unit) | `SavedLongSessionResumeTests` |
| Discard still reports it | Discarding the saved 45-minute session emits `session_abandoned` | Pass (unit) | `SavedLongSessionResumeTests` |
| No branch discards it | Nothing in the change reads a saved session's length | Pass (code) | `ReadyViewModel`, `ActiveSessionViewModel` unchanged in behavior |

The Progress tab shows totals (sessions, minutes moved), not each session's requested length, so the 45 is read from the stored log rather than from that screen.
