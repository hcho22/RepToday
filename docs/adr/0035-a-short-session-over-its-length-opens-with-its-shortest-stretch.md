# ADR-0035: A session over its length opens with its shortest warm-up stretch

- Status: Accepted (2026-12-16); implemented 2026-12-16 (`Services/Engine/SessionAssembly.swift`).
- Date: 2026-12-16
- Deciders: captain, choosing this rule and the 2-minute bound for 5- and 10-minute sessions over the options priced below (2026-12-16).
- Amends: [ADR-0034](0034-a-session-over-its-length-gives-up-bookend-stretches.md) - the warm-up stretch a session keeps once it is still over its length.
- Amends: [ADR-0027](0027-thirty-minute-session-cap.md) - how far a session may stay over its length: up to 2 minutes at 5 and 10 minutes, still 90 seconds at 15 and 20.
- Relates to: [ADR-0033](0033-every-finished-session-climbs-the-ladder.md) (the climb that took ladders to harder rungs); [ADR-0018](0018-session-sizing-and-day-matched-bookends.md) (day-matched bookends); `CONTEXT.md` -> "Training Day".

## Context

ADR-0034 trimmed the 15- and 20-minute overruns by giving up bookend stretches, but kept the one warm-up stretch every session opens with, and 5- and 10-minute sessions have nothing else to give.
Played through the engine three times a week for 35 weeks (105 sessions per level and length), 5-minute sessions ran over by up to 58, 75 and 119 seconds (beginner, intermediate, advanced) and 10-minute sessions by up to 37, 50 and 179 seconds.
21 advanced 10-minute sessions and 19 advanced 5-minute sessions ran more than 90 seconds over, past the bound ADR-0027 records; that bound had held only on the seeded histories the tests use.
The kept warm-up stretch was whichever the variety order picked: often a rep-based move such as the World's Greatest Stretch (91 seconds) or Arm Circles (49), where a held stretch plans 30.
The worst case is an advanced 10-minute Push Day at the 10-rep floor: Burpee with Push-Up and Pike Push-Up alone plan 673 seconds, 73 over before any warm-up.

## Decision

**A session still over its length once its warm-up is down to one stretch swaps that stretch for the shortest stretch that complements the day, and keeps it; a 5- or 10-minute session may then stay over by up to 2 minutes.**

1. The fit is unchanged up to the last warm-up stretch: it cuts reps toward the short-session floor, then gives up the Abs extra Core Sprinkle, a Practice Movement, the cooldown stretches and every warm-up stretch but one (ADR-0027, ADR-0034).
2. Still over, it replaces that warm-up stretch with the shortest stretch that complements the day's group, when that one plans shorter (`SessionPlan.shortestWarmupStretch`).
   Among equally short stretches the variety order's first wins, so the swap keeps rotating through the day's holds.
   On the shipped catalog every Training Day has at least two 30-second holds that complement it, and no rep-based stretch plans under 49 seconds, so the swap brings in a 30-second hold whenever one is left in the pool.
3. It never gives up the last warm-up stretch, a ladder's rung or the base Core Sprinkle, so every session still opens with a warm-up and trains every ladder.
4. A session that fits its length is built exactly as before, and so is one that fits once the cooldown and the other warm-up stretches are gone.
5. The bound a session may stay over by is up to 2 minutes at 5 and 10 minutes and 90 seconds at 15 and 20; no 30-minute session runs over.
   Today's headline still shows the length picked, never more (ADR-0027).

## Considered Options

- Swap in the shortest stretch, then give it up too if still over - rejected: 5-minute sessions would end within 13 seconds and 10-minute ones within 73, but 30, 31 and 60 of 105 5-minute sessions per level and 35, 35 and 47 10-minute sessions would start with no warm-up.
  Every beginner 10-minute Push Day (Standard Push-Up and Floor Dips, 573 seconds at the floor) would lose its warm-up from the first one, where this rule keeps a 30-second hold and runs 18 seconds over.
- Give up the last warm-up stretch without swapping first - rejected: the same bounds, with more sessions starting cold (36, 58 and 71 of 105 at 5 minutes, 35, 65 and 72 at 10).
- Keep the warm-up stretch as picked and allow up to 3 minutes over - rejected: it leaves the worst session at 179 seconds over for a 10-minute pick.
- Train one ladder on a short Push Day that runs over - not offered: the captain kept every ladder for the 30-minute cap on 2026-12-08 (ADR-0027).
- Fewer than 4 rounds, shorter rests or pauses, or a rep floor under 10 - not taken: each reverses an earlier decision ([ADR-0010](0010-short-rests-stretched-work-windows.md), [ADR-0013](0013-fixed-four-sets-five-step-reps.md), ADR-0033).

## Consequences

- Played the same way after this change, 5-minute sessions run over by up to 58 seconds at every level (30, 31 and 60 of 105 over), and 10-minute sessions by up to 18, 50 and 118 seconds (35, 35 and 47 of 105 over); no session starts without a warm-up.
- The only sessions over by more than 90 seconds are 8 of 105 advanced 10-minute Push Days at Burpee with Push-Up and Pike Push-Up, 118 seconds over: their ladders, the pause after the warm-up and a 30-second hold.
- A beginner's 5-minute Push Day on the Standard Push-Up plans 313 seconds before its warm-up, so it runs over under any rule that keeps a ladder; with its hold it runs 58 seconds over.
- 15-minute sessions over their length fall from 3, 8 and 9 of 105 to 3, 5 and 6, still by up to 22, 86 and 62 seconds; no 20- or 30-minute session runs over.
- A session over its length opens with a held stretch on the day's muscles, such as Downward Dog, Cobra or a wall chest opener on a Push Day, rather than a rep-based move.
- The shortest stretch is picked before either bookend claims one, so it can be a stretch the cooldown holds; the fit swaps it in only once the cooldown is gone, so a session never lists one stretch twice.
- On the seeded histories the tests use, the worst session over its length is 58 seconds at 5 minutes and 86 at 10, within the 90 seconds `SessionCapGuardTests` and `TrainingDayFitHarnessTests` pin.
  `SteadyTrainingTests` pins this rule and the 2-minute and 90-second bounds while every ladder climbs, at 5, 10, 15 and 20 minutes, and `SessionAssemblyTests` pins the swap.
