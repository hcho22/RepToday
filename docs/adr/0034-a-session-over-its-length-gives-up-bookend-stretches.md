# ADR-0034: A session over its length gives up bookend stretches

- Status: Accepted (2026-12-15); implemented 2026-12-15 (`Services/Engine/SessionAssembly.swift`).
- Amended by: [ADR-0035](0035-a-short-session-over-its-length-opens-with-its-shortest-stretch.md) (2026-12-16) - a session still over once its warm-up is down to one stretch swaps that stretch for the shortest one that complements the day, and a 5- or 10-minute session may stay over by up to 2 minutes, so the 5- and 10-minute overruns below record this ADR's landing state.
- Date: 2026-12-15
- Deciders: captain (to trim the overruns ADR-0033 brought, once it merged); the rule below was chosen in implementation and reviewed with the change.
- Amends: [ADR-0027](0027-thirty-minute-session-cap.md) - what a session still over its length gives up, and so what it may stay over by.
- Amends: [ADR-0018](0018-session-sizing-and-day-matched-bookends.md) - its movement counts by length, which a session still over its length now falls below; the counts a session is built with are unchanged.
- Relates to: [ADR-0033](0033-every-finished-session-climbs-the-ladder.md) (the climb that made 15- and 20-minute sessions run over); `CONTEXT.md` -> "Training Day".

## Context

Since ADR-0033 every finished session climbs, so ladders reach harder rungs sooner, and a harder rung takes longer per set at its short-session floor: a One-Arm Push-Up plans 96 seconds a set at 5 per side, a Pike Push-Up 67 at 10.
ADR-0027's fit gave up only the Abs Focus Area's extra Core Sprinkle and then a Practice Movement; a 15- or 20-minute session kept its two warm-up stretches and its cooldown stretch however far over it ran.
Played through the engine three times a week for 35 weeks, 15-minute sessions ran over on 30 to 48 of 105 sessions per level, by up to 232 seconds, and 20-minute sessions on 5 to 14 of 105, by up to 153 seconds, past the 90 seconds ADR-0027 records.
Most of that was the bookends: each stretch plans 30 to 91 seconds, plus the 15-second pause after it.

## Decision

**A session still over its length once its extras are gone gives up its cooldown stretches, then its warm-up stretches down to one; it never gives up a ladder's rung, the base Core Sprinkle or its last warm-up stretch.**

1. The fit is unchanged up to the extras: it cuts reps toward the short-session floor, then gives up the Abs extra Core Sprinkle, then a Practice Movement (ADR-0027).
2. Still over, it gives up the cooldown stretches, then the warm-up stretches, one at a time, fitting again after each, so a stretch goes only while the session is over.
3. Within a bookend the stretch that plans longest goes first (the later one on a tie), so each bookend loses the fewest stretches it can.
4. A session keeps as many warm-up stretches as a 5- or 10-minute session opens with, one (`SessionAssembly.keptWarmupStretches`), so every Training Day still starts with a warm-up.
5. A session that fits its length is built exactly as before.
   5- and 10-minute sessions are unchanged too: they have no cooldown and one warm-up stretch.

## Considered Options

- Give up every bookend stretch, the last warm-up stretch included - rejected: priced on the sessions as built before this change, 15- and 20-minute sessions would end within 17 seconds of their length, but about 1 in 13 advanced 15-minute sessions would start with no warm-up, and every 5- and 10-minute session over its length would lose its only warm-up stretch.
- Give up the last-listed stretch first rather than the longest - rejected: it keeps the long stretches and so gives up more of them.
  Priced on the 15-minute sessions as built before this change, it leaves 6, 8 and 11 of 105 per level over, by up to 123 seconds, against 3, 3 and 8, by up to 81.
- Shorter round rests, pauses or bookend holds, fewer sets, or a ladder given up - not taken: each reverses an earlier decision ([ADR-0010](0010-short-rests-stretched-work-windows.md), [ADR-0013](0013-fixed-four-sets-five-step-reps.md), [ADR-0022](0022-fixed-targets-for-forearm-plank-and-dead-bug.md), ADR-0027).

## Consequences

- Played the same way after this change, no 20-minute session runs over, and 3, 8 and 9 of 105 15-minute sessions per level (beginner, intermediate, advanced) do, by up to 22, 86 and 62 seconds; no 15- or 20-minute session ends more than 14 seconds early.
- The two 15-minute sessions still over by more than a minute are both Push Days at the One-Arm Push-Up, whose circuit alone at its floor plans more than 15 minutes (941 and 917 seconds), so only its last warm-up stretch is left to give up.
  Landing them within a minute would take a ladder's rung, the base Core Sprinkle or that stretch.
- The longest warm-up stretches are the rep-based moves (World's Greatest Stretch, Hip Circles, Cat-Cow), so a session over its length usually opens with a held stretch.
- A **Different workout** press offers other stretches, which can plan longer or shorter than the default session's, so a press can give up a cooldown the default keeps, or keep one the default gave up.
  Over the press sequences `DifferentWorkoutTests` folds, that happens only at 15 minutes, and no press differs from its default in any other block.
- 5- and 10-minute sessions still run over by their ladders' floor and their one warm-up stretch: played the same way, by up to 119 seconds at 5 minutes and 179 at 10 for an advanced user, past ADR-0027's 90 seconds.
  Trimming them needs a choice this decision does not make.
- `SessionAssembly.hasNothingLeftToGiveUp` replaces `isOverOnlyByItsLaddersFloor`.
  `SessionCapGuardTests` and `TrainingDayFitHarnessTests` pin the rule and the 90-second bound on their seeded histories at every length, `SessionAssemblyTests` pins the order stretches go in, and `SteadyTrainingTests` pins the rule and the bound on 15- and 20-minute sessions while every ladder climbs.
  `DifferentWorkoutTests` compares a press's shape with the default session's apart from its cooldown.
