# ADR-0028: Pull Day takes turns between a posture and a stability ladder

- Status: Accepted (decided 2026-12-09); implemented 2026-12-09 (`Models/TrainingDay.swift`, `Services/Engine/SessionAssembly.swift`, `Resources/Exercises.json`, `Models/FocusArea.swift`, `tools/import-trainer-art.py`).
- Date: 2026-12-09
- Deciders: captain, after the Pull Day rotation scout report (2026-12-09): "pull day rotation - A", and for its follow-up questions "1. recommendated, 2. both to intermediate".
- Amends: [ADR-0007](0007-staple-movements-for-beginner-and-intermediate.md) - Reverse Snow Angel and Prone Y-T-W Raises become intermediate staples, and Prone Y-T-W Raises is no longer held for version 2.
- Relates to: [ADR-0015](0015-practice-movement-bypasses-staple-gate.md) and its amendment (the Practice fall-through and `Exercise.excludes`, which this reuses), [ADR-0006](0006-foundations-push-pull-legs-core.md) (the Pull foundation stays the row ladder alone), [ADR-0012](0012-push-pull-legs-rotation-with-rest-day.md), [ADR-0027](0027-thirty-minute-session-cap.md) (the Legs Day hinge rotation this follows, and the 90-second fit bound); `CONTEXT.md` -> "Training Day", "Practice Movement", "Staple movement", "Foundation", "Different workout", "Focus Area".

## Context

A Pull Day trained two ladders, the row ladder (Wall Scapular Pull, Supine Floor Row, Single-Arm Supine Floor Row) and the postural ladder (Superman Hold, Reverse Snow Angel), each at its current rung, plus a Practice Movement at 20-30 minutes.
A user who was not climbing therefore got the same two or three pull movements on every Pull Day.
In a 150-day simulation of new users on the engine, a beginner's Pull Day was Wall Scapular Pull and Superman Hold on all 38 Pull Days at 10 and 15 minutes, a Different workout press never changed a pull movement at 10-30 minutes, and 398 of 414 swap requests on a beginner's pull stations found no alternative.
Prone Y-T-W Raises had been withdrawn in M1 only because it had no Trainer art.
The captain asked to add Bird Dog, Prone Y-T-W Raises and Scapula Push-Up to Pull Day so it rotates, and supplied the Trainer art.

## Decision

**A Pull Day trains the row ladder and today's back accessory, which takes turns between a posture ladder and a stability ladder, the way a Legs Day alternates its hinge.**

1. **Three Pull ladders.**
   The row ladder `pull_horizontal` is unchanged.
   The posture ladder `pull_postural` is Superman Hold, Reverse Snow Angel, Prone Y-T-W Raises.
   The new stability ladder `pull_stability` is Bird Dog, then Scapula Push-Up.
2. **The back-accessory rotation.**
   Every Pull Day of 10 minutes or more trains the row ladder and **today's back accessory**: of the posture and stability ladders, the one more due (never worked first, then worked longer ago, posture on a tie).
   The row ladder is worked on every such Pull Day, so today's accessory leads the circuit and the two accessory ladders take turns, one per Pull Day.
   At 20-30 minutes the third slot is a Practice Movement, which follows ADR-0015's fall-through - every ladder's harder rung before any rung below - so it usually previews today's accessory.
   At 5 minutes the one slot goes to whichever of the three ladders is most due, so it cycles row, posture, stability.
   A Different workout press may hand the accessory turn to the other ladder (as it varies which squat-side ladder fills a Legs Day); it never drops the row ladder.
   This differs from the Legs Day hinge, which a press never changes, because no accessory ladder counts toward a foundation.
3. **Who gets each movement** (in the Discipline Phase; the Strength Phase opens them all, and none is Strength-Phase locked):
   Wall Scapular Pull, Superman Hold, Bird Dog and Scapula Push-Up for beginners and up; Supine Floor Row, Reverse Snow Angel and Prone Y-T-W Raises for intermediates and up; Single-Arm Supine Floor Row for advanced users.
4. **Bird Dog on Pull Day is its own catalog entry**, `pull_bird_dog`, a pull movement sharing the core Bird Dog's Trainer art (the importer bundles the drawing under both ids).
   A Pull Day cannot serve the core `core_bird_dog` as a main or Practice station: a log's Training Day is the one group all of its main and Practice stations belong to (`WorkoutLog.trainingDay`), so a core station there would make the session count as no Training Day and stall the Rotation.
   The two Bird Dogs never share a session: each lists the other in `Exercise.excludes`, so when the pull Bird Dog is a station the Core Sprinkle takes the next core ladder.
   They keep separate Earned Reps.
5. **Prone Y-T-W Raises counts every lift as one rep**, Y, T and W in turn, at 35 seconds per 10 reps - the same cost at the short-session floor as Reverse Snow Angel, so a Pull Day never runs further past its length than it did with Reverse Snow Angel and ADR-0027's 90-second bound is not widened.
   Counted per Y-T-W cycle (45 seconds per 10) it made an advanced 15-minute Pull Day plan 138 seconds over.
   Its card says so: "Lift your arms into a Y, lower, then a T, then pull your elbows down into a W. Every lift is one rep."
   Scapula Push-Up is priced the same way (35 seconds per 10 reps, about two and a half seconds a rep after setup).
6. **Back covers every Pull Day movement**; Arms still covers the two floor rows.
7. **The Pull foundation is unchanged**: it clears only on the row ladder's entry rung, and the posture and stability ladders never count.

## Considered Options

- **Add rungs to the two existing ladders** - rejected: each ladder still serves its current rung, so a user who is not climbing still repeats one session (the simulation's intermediate repeated the same three movements on 30 straight Pull Days).
- **A rotating accessory slot in place of the Practice Movement** - rejected: it rotates only at 20-30 minutes, the accessory never progresses, it needs a new stored station role an older build cannot decode, and it revives the slot ADR-0027 deleted with the Variation.
- **Bird Dog stays a core movement only** - rejected by the captain in favour of its own Pull Day entry.
- **Reverse Snow Angel and Prone Y-T-W Raises for advanced users only** - rejected by the captain: both open to intermediates, which gives an intermediate two more pull movements to rotate through.
- **Count a Y-T-W rep as a whole cycle** - rejected: honestly paced it overruns the 90-second bound on 15-minute Pull Days.

## Consequences

- Consecutive Pull Days differ at every length and level; a beginner's swap on a pull station now usually finds an alternative.
- During an advanced user's cold-start week the Start Seed band (difficulty 3-4) leaves the stability ladder no rung, so their first Pull Days train the row ladder and Prone Y-T-W Raises each time; the turns start once cold start hands off. Before this, those Pull Days held one pull station, Supine Floor Row.
- The catalog has 85 movements, of which the app serves 72; nothing is held for version 2.
- Each new movement opens at the bottom of its range and climbs on its own logs; an accessory ladder is worked every other Pull Day, so it climbs half as fast as the row ladder.
- A beginner's 20-30 minute Practice Movement usually previews the accessory ladder (Reverse Snow Angel, Scapula Push-Up, or Bird Dog at volume reps) instead of Supine Floor Row, unless Arms steers it to the row ladder.
- For a beginner, whose only core ladders are plank and stability, the per-Cycle Core Sprinkle rotation and the per-Pull-Day accessory rotation both have a period of two and lock in phase, so the Pull Day Core Sprinkle settles on Forearm Plank while Bird Dog arrives as a pull station.
- Injury areas still work by pattern: Back and Shoulders remove the whole Pull Day as before, and the pull Bird Dog with it, while the core Bird Dog stays; a Wrists flag removes push only, so Scapula Push-Up, a hands-and-toes plank, is still served to a wrist-flagged user, as Bird Dog and the plank already are.
- The Coach's catalog is read from `Exercises.json` at deploy, so the new movements reach it with the next Convex deploy, listing two "Bird Dog" entries with different patterns.
- A revert restores the old Pull Day; logs of the new movements stay readable only while the catalog keeps their ids.
