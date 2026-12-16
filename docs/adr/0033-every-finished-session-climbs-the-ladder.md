# ADR-0033: Every finished session climbs the ladder

- Status: Accepted (decided 2026-12-14, before launch); implemented 2026-12-14 (`Services/Engine/RepGrammar.swift`, `Services/Consistency/PhaseEvaluator.swift`, `Services/Engine/SessionAssembly.swift`, `Services/Progress/GoalPlan.swift`).
- Date: 2026-12-14
- Deciders: captain
- Amends: [ADR-0013](0013-fixed-four-sets-five-step-reps.md) - its advancement bar; [ADR-0006](0006-foundations-push-pull-legs-core.md) - which rung of a counting chain clears a Foundation line.
- Relates to: `CONTEXT.md` -> "Foundation", "Earned Reps / Rep Ramp", "Fixed Target"; [ADR-0022](0022-fixed-targets-for-forearm-plank-and-dead-bug.md) (Fixed Targets: the numbers and the one-session bar unchanged, the station now cut last); [ADR-0027](0027-thirty-minute-session-cap.md) (the 30-minute cap, unchanged); [ADR-0029](0029-goal-plans-read-progress-and-never-steer.md) (goal plans).

## Context

Since ADR-0013 a rung cleared only on one session of four clean sets at the top of the range, at Earned Reps.
The timing fit cuts reps on every session of 30 minutes or less once a ladder climbs, so the served number rarely reached the top.
Played through the engine, a user who trained three times a week and finished every set never earned the Strength Phase at 15, 20 or 30 minutes, at any level, in a year.
A Foundation line also cleared only on its counting chains' entry rung, so someone placed past the entry rung could not clear it at all.

## Decision

**A rung clears by climbing: each finished session moves its count up one step, and the next finished session at the top of the range clears it.**

1. **The count** (`RepGrammar.climb(on:in:level:progressionRate:since:)`) replays the full history after any step-down cutoff.
   It starts at the first log's Earned Reps and never falls below a later log's.
2. **A finished station** has four sets above zero, a rating of just right, too easy or none, a role that advances progression, no "couldn't finish" mark, and was not eased by a Return.
   It counts at any session length, whatever the fit served.
3. **"Too hard", skips and "couldn't finish"** step back or hold as before; a run of skips steps back once.
4. **A session that met the old bar still clears**, so nothing cleared before this change is lost.
5. **A Fixed Target is not climbed**: it still clears only on four clean sets at its target in one session, and the fit cuts its station last.
6. **Ladders use the policy's pace** (`qualifyingSessionsToClimb(progressionRate:)`); Foundations and the Strength Phase use the neutral pace, so the Programmer cannot move the gate.
7. **Any rung of a counting chain clears its Foundation line**, not only the entry rung.
8. **The count exposes both "cleared" and "sessions left"**, and every reader uses it: the next rung served (`ProgressionChainSelection`, which also puts the user on a rung on the Progress tab and the goal card through `LadderStanding`), the Strength Phase (`PhaseEvaluator`), plateau diagnosis (`PlateauDiagnosis`, over its 70-day window) and goal dates (`GoalPlan`).
9. **Core comes only in sessions of 15 minutes or longer** (`SessionAssembly.shortestCoreSessionMinutes`).
   The Progress tab's Core row says so until Core clears, and the goal plan gives no date while recent sessions held no core work.

From the bottom of the range a rung takes 4 finished sessions for reps (advanced 8), 3 per side, 9 for holds (advanced 15) and 1 for a Fixed Target.
Earned Reps, the number served, the rotation, four sets, the rep ranges, the Fixed Target numbers, the 30-minute cap, the consistency bar and Returns are unchanged, and an earned phase is never taken back.

## Consequences

- Playing three sessions a week through the engine, every level earns the Strength Phase by day 49 (advanced 58) at 15, 20 and 30 minutes, and first does a One-Arm Push-Up by day 231 (advanced 224); `SteadyTrainingTests` holds the bar at week 9 and week 35.
- Someone who trained 120 days under the old bar earns the Strength Phase within three weeks of the update, and each ladder moves up at most one rung at the update.
- Someone on only 5- or 10-minute sessions never clears Core and is told why.
- Because a Fixed Target is cut last, a session that runs long gives up the other stations' reps first: an advanced user's 4 x 3:00 Forearm Plank can leave the day's push-ups at the short-session floor. That costs no climb, since every finished session counts at any length, while a cut plank would never clear.
  On a 15-minute session the advanced plank now runs 0:30, up from 0:10 to 0:20 (`FixedTargetSessionSweepTests`).
- No 30-minute session runs over. Shorter sessions run over more often than before because ladders now climb: a 15-minute session ran over on about half of the sessions played, by up to about 4 minutes, and a 20-minute one on about a sixth, by up to about 3 minutes. [ADR-0034](0034-a-session-over-its-length-gives-up-bookend-stretches.md) trims them by giving up bookend stretches.
- A ladder waiting on a locked rung now reads as stalled once two finished sessions clear its top, so the Programmer re-programs more often. Its note names only what sessions will show: a raised pace is named only when a step takes fewer finished sessions (`PolicyNote`), so a stall at the neutral pace speaks of fresher movement and never of a stepped-up challenge.
- Goal dates read the same count: asked on days 30, 65, 121, 184 and 240, each date lands within two weeks of the day the move first comes up.
