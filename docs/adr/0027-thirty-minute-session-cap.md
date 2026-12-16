# ADR-0027: Thirty minutes is the longest session

- Status: Accepted (decided 2026-12-08); app lengths and clamps implemented 2026-12-08 (`US-SC01`...`US-SC03`, `Services/Engine/SessionLength.swift`, `Models/User.swift`), the engine removal, Variation retirement and hinge rotation implemented 2026-12-08 (`US-SC04`...`US-SC06`, `Services/Engine/SessionAssembly.swift`, `Services/Engine/SessionShapeSelection.swift`, `Models/TrainingDay.swift`); the Coach's lengths (`US-SC07`, `US-SC08`, `convex/coachTools.ts`) land separately.
- Amended by: [ADR-0034](0034-a-session-over-its-length-gives-up-bookend-stretches.md) (2026-12-15) - a session still over once its extras are gone gives up its cooldown stretches, then its warm-up stretches down to one, so the 90-second bound and the overruns below record this ADR's landing state.
- Amended by: [ADR-0035](0035-a-short-session-over-its-length-opens-with-its-shortest-stretch.md) (2026-12-16) - a session still over once its warm-up is down to one stretch opens with the shortest stretch that complements the day, and the captain set the bound for 5- and 10-minute sessions at 2 minutes over; 15- and 20-minute sessions keep 90 seconds.
- Date: 2026-12-08
- Deciders: captain, via the 30-minute cap design grill (2026-12-08)
- Spec: `.claude/agent/tasks/prd-30-minute-session-cap_261208.md`
- Supersedes: [ADR-0018](0018-session-sizing-and-day-matched-bookends.md)'s 45 and 60 minute sizing - the fourth and fifth main slots, two Core Sprinkles at 45-60 minutes (three with Abs), and the Variation slot.
- Supersedes: [ADR-0013](0013-fixed-four-sets-five-step-reps.md)'s 45/60 rest rules - the pause between movements growing to 60 seconds and the round rest growing to the level cap.
- Relates to: `CONTEXT.md` -> "Training Day", "Core Sprinkle", "Variation" (retired), "Focus Area", "Rest"; [ADR-0012](0012-push-pull-legs-rotation-with-rest-day.md); [ADR-0006](0006-foundations-push-pull-legs-core.md).

## Context

Rep Today is for busy, desk-bound adults who can give exercise 5 to 30 minutes, with no equipment.
The app also offered 45 and 60 minutes, and the engine carried machinery that only those lengths used: a fourth and fifth main slot, a Variation slot that never had content, a longer pause between movements, level-capped round rests up to two minutes, and a second Core Sprinkle tier.
Someone with 45 minutes or more is not the person Rep Today is for: they could have a home gym or go to an actual gym.
Marketing from here on is about 5- to 30-minute workouts with no equipment, and the product should say the same thing.

## Decision

**Sessions are 5, 10, 15, 20 or 30 minutes, and nothing in Rep Today offers, stores, proposes or builds a longer one.**

- Main slots are 1 (5 min), 2 (10-15) and 3 (20-30); Core Sprinkles are 0 (5-10) and 1 (15-30), plus one with Abs.
- The round rest grows to at most 60 seconds; the pause between movements stays 15 seconds.
- **A session never runs past the length picked, except by the floor of the day's ladders** (the captain's decision of 2026-12-08).
  The fit cuts reps toward the short-session floor while a session is over, and pads reps or grows the round rest only while it stays at or under the length.
  A session still over with every rep at its floor gives up its extras - the Abs Focus Area's extra Core Sprinkle, then a Practice Movement - but never a ladder's rung or the base Core Sprinkle.
  So a session whose ladders alone run past the length at their floors stays over by that much: at most 90 seconds on the shipped catalog, at 5 minutes and on some 10-15 minute Push and Legs Days.
  (Amended by [ADR-0034](0034-a-session-over-its-length-gives-up-bookend-stretches.md): it then gives up its cooldown stretches and every warm-up stretch but one, and once ladders climb a 5- or 10-minute session can stay over by more than 90 seconds.
  Amended by [ADR-0035](0035-a-short-session-over-its-length-opens-with-its-shortest-stretch.md): it then swaps that warm-up stretch for the shortest one that complements the day, and a 5- or 10-minute session may stay over by up to 2 minutes.)
  Today's headline still shows the length picked, never more.
- The extended blend shape, the 45/60 slots, the 45/60 rest and pause caps, the 45-60 Core Sprinkle tier and the Variation (role, field, slot, validation) are deleted, not hidden.
- A stored 45 or 60 (onboarding seed, learned default, today's choice, a Coach proposal) snaps to 30 silently; the engine clamps any request to 30.
- A session saved at 45 or 60 before this change resumes and plays as it was built; the player keeps its 2:00 rest ceiling for that and for Custom Workouts.
- **The Legs Day hinge rotation.** A 20-30 minute Legs Day trains the squat ladder, the lunge ladder and one hinge ladder, which alternates: the bridge ladder one Legs Day, the hip-hinge ladder the next, per Legs Day completed (today's hinge is the hinge ladder worked longer ago, never worked first, the bridge ladder on a tie).
  Push and Pull Days keep their one Practice Movement in slot 3; a Legs Day has none.
- The rotation is fixed for everyone: a Focus Area only orders and pads (Glutes puts today's hinge first and pads it first, and never adds the other hinge ladder), and a Different workout press never changes today's hinge.
- At every length a Focus Area only orders and pads the Legs ladders the day would train anyway: a 10-15 minute Legs Day is the stalest squat-side ladder plus today's hinge, whatever the focus, and at 5 minutes the focused side takes the one slot.
  Before this, Glutes gave two hinges and no squat-side ladder at 10-15 minutes and Legs gave no hinge, so a user who kept those lengths could never clear the Legs Foundation.
- When today's hinge ladder has no eligible rung (an injury, movement access), the other hinge ladder takes its place; with neither the slot stays empty and the fit fills the time.
- The Coach proposes only 5-30 minutes; asked for 45 or 60 it says plainly that Rep Today sessions top out at 30 and offers 30, without suggesting stacking sessions or going elsewhere.
- A Custom Workout the Coach writes fits the time asked for, up to 30 minutes.

## Considered Options

- Hide 45 and 60 behind the UI and keep the engine paths - rejected: code that no user can reach is cost without benefit, and the marketing should not promise what the product hides.
- Keep the staleness order on a Legs Day - rejected: it gives squat, lunge and an alternating hinge only through a tie-break on a uniform history; one 5-minute or pressed Legs Day can give two hinges and no squat the next time.
- Let Glutes put both hinge ladders into a Legs Day - rejected: a Focus Area is emphasis, never the Rotation.
- Discard a saved 45/60 session on upgrade - not needed: resume replays the stored session and needs none of the deleted logic.
- Never over, by dropping whatever it takes - rejected: across every length, level, day, Focus Area set and history it would take a ladder from 117 of 1,215 sessions (every 10-minute Push Day would train one ladder to save 18-86 seconds), and 5-minute sessions still could not fit with their only ladder at its floor.
- Keep the three-minute tolerance over the length - rejected: a 5-minute pick could plan about 8 minutes.

## Consequences

- Movement counts per session (warm-up + main + core + cooldown) top out at 8 at 30 minutes, 9 with Abs.
- A session that used to plan up to three minutes over its length now lands at or under it, or over only by its ladders' floor; some 15-20 minute sessions give up the Abs extra Core Sprinkle or a Practice Movement to do so. `SessionCapGuardTests` and `TrainingDayFitHarnessTests` pin it, the overrun bound at 90 seconds. (ADR-0034 adds the bookend stretches to what a session over its length gives up.)
- On 20-30 minute Legs Days every user trains squat and lunge every time and each hinge ladder every other time, whatever their history, Focus Areas or presses; for a default user with only 20-30 minute Legs Days that is the sequence they already got, while a Glutes user trades a second hinge for squat and lunge every time.
  Either hinge chain clears the Hinge side of the Legs Foundation, so the Strength Phase stays reachable.
- Users who used 45 or 60 minutes get 30; their history keeps its 45/60 logs.
- `StationRole.variation` disappears; no stored log carries it, because no Variation ever shipped.
- `SessionAssembly.maxRestSeconds` stays 120 only for saved sessions and Custom Workouts; a future cleanup must not lower it while either can carry a 2:00 rest.
- `WorkoutBlock.transitionSeconds`, `PrescribedExercise.stretchSeconds` and `.primal` blocks stay decodable for saved sessions.
- The landing pages, README, CONTEXT.md and the GTM package say 5 to 30 minutes.
