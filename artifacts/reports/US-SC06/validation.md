# US-SC06: The Legs Day hinge rotation - validation

A 20-30 minute Legs Day trains the squat ladder, the lunge ladder and today's hinge, the bridge ladder one Legs Day and the hip-hinge ladder the next ([ADR-0027](../../../docs/adr/0027-thirty-minute-session-cap.md)).
What was built is in `docs/implementation-log.md` ("The 30-minute session cap: engine, Variation retirement and the hinge rotation"); the unit coverage is the matching row of `docs/test-coverage.md` (`LegsHingeRotationTests`, `FocusAreaTests`, `TrainingDaySessionTests`).

## Simulator walk (touch)

Environment: a lane-owned Simulator (iPhone 16, iOS 18.6), erased before the run, this branch's Debug build, observed 2026-12-08.
A throwaway XCUITest (not committed) launched through `TestApp`, onboarded with the shared flows (stub sign-in, code 424242), and on each Today picked the 20 minute chip, recorded the listed session, pressed Start and played it to completion with the player's own early-advance controls.

| # | Today | Circuit listed (main stations, then the Core Sprinkle) |
| --- | --- | --- |
| 1 | Push Day | Standard Push-Up, Floor Tricep Dips, Wide Push-Up (Practice), Forearm Plank |
| 2 | Pull Day | Wall Scapular Pull, Superman Hold, Forearm Plank |
| 3 | **Legs Day** | Wall Sit (squat), **Glute Bridge (bridge ladder)**, Reverse Lunge (lunge), Forearm Plank |
| 4 | Rest Day | **Train anyway** |
| 5 | Push Day | Standard Push-Up, Floor Tricep Dips, Wide Push-Up (Practice), Forearm Plank |
| 6 | Pull Day | Wall Scapular Pull, Superman Hold, Bird Dog |
| 7 | **Legs Day** | **Bodyweight Good Morning (hip-hinge ladder)**, Wall Sit (squat), Reverse Lunge (lunge), Bird Dog |

- `walk-legs-day-1-bridge.png` and `walk-legs-day-2-hip-hinge.png` are the two Legs Days' Today lists from that walk.
- Each Legs Day holds squat, lunge and exactly one hinge, and the hinge changed ladder from the first to the second: no failure indicator (two hinges or none, the same hinge twice running, squat or lunge missing) appeared.
- The Pull Days list two ladders and no Practice Movement because this new user is inside the cold-start window, whose difficulty cap leaves no eligible harder pull rung; that is unchanged by this story (the fit harness shows the same for a cold-start beginner).

## Hosted render (committed, re-runnable)

`LegsHingeRotationEvidenceTests` renders the production `ReadyView` over two seeded histories at 20 minutes and asserts the listed Legs ladders:

- `today-legs-day-1-bridge-dark.png`: Push and Pull done, no Legs Day yet - squat, lunge and the bridge ladder.
- `today-legs-day-2-hip-hinge-dark.png`: a whole Cycle (ending with squat, lunge and the bridge ladder), a Rest Day, then Push and Pull - squat, lunge and the hip-hinge ladder.

The PRD asks for light and dark renders; the app is dark only (`DesignSystem/Theme.swift`, `UIUserInterfaceStyle` Dark), so a light render is the same image and each screen is rendered once.
Regenerate with `REPTODAY_WRITE_EVIDENCE=1`.
