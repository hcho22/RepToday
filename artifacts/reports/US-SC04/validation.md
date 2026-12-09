# US-SC04: Delete the 45/60 engine paths - validation

The engine holds only what a 5-30 minute session uses ([ADR-0027](../../../docs/adr/0027-thirty-minute-session-cap.md)), and a session never runs past the length picked except by the floor of the day's ladders (the captain's decision of 2026-12-08).
What was built is in `docs/implementation-log.md` ("The 30-minute session cap: engine, Variation retirement and the hinge rotation"); the unit coverage is the matching rows of `docs/test-coverage.md`.

## Fit harness at 5-30

`fit-harness-transcript.txt` is the `FIT HARNESS` output of `TrainingDayFitHarnessTests` on this branch (lane-owned iPhone 16 Simulator, iOS 18.6, 2026-12-08): every length 5-30 x level x Training Day x Focus Area set (none, each area, all) x history (fresh, cold start, seasoned), 1,215 sessions.

| Outcome | Sessions | Meaning |
| --- | --- | --- |
| ok | 897 | at or under the length, within `toleranceSeconds` (180s) of it |
| honest shortfall | 28 | more than 180s under with every lever spent (`SessionPlan.isSaturated`); all at 30 minutes - cold-start beginner and intermediate Pull Days, cold-start beginner Legs Days, fresh beginner Legs Days - the largest 330s |
| over by the ladders' floor | 290 | over the length only because its ladders' rungs and the base Core Sprinkle, every one at its short-session floor, run past it (`SessionAssembly.isOverOnlyByItsLaddersFloor`): 173 at 5 minutes, 90 at 10, 27 at 15; the largest +90s |
| overrun | 0 | over the length with reps left to cut or an extra left to drop |

No session plans past its length with a Practice Movement or the Abs extra Core Sprinkle left, and none by more than 90 seconds.
`SessionCapGuardTests` asserts the same over the assembled sessions of every length x level x day x Focus Area set x regime (steady, cold start, Return) and adds the capped shape: at most 3 main or Practice stations, at most 1 Core Sprinkle (2 with Abs), a 15-second pause and at most a 60-second round rest.

## How the rule was chosen

A strict "never over" was priced first with a throwaway probe over the same grid (not committed): dropping whatever it takes would have taken a ladder from 117 sessions - every 10-minute Push Day would train one ladder to save 18-86 seconds - and 173 five-minute sessions still could not fit with their only ladder at its floor.
The captain chose to keep the ladders: the fit gives up only the Abs extra Core Sprinkle and then a Practice Movement, and the rest stays over by its ladders' floor.
Today's headline keeps showing the length picked (the display cap is a separate change).

## Saved 45/60 sessions

`SavedLongSessionResumeTests` (the committed 45- and 60-minute snapshots from M1) passes unchanged: `WorkoutBlock.transitionSeconds`, `.primal` circuits and `SessionAssembly.maxRestSeconds = 120` stay for them.
