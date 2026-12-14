# ADR-0029: Goal plans read progress and never steer a session

- Status: Accepted (decided 2026-12-14); not built.

A goal plan could have pushed today's session toward its goal, for example with an extra horizontal push station on a Push Day.
We decided it only reads: it shows the rungs still to climb, the next checkpoint and an estimated date, and the engine builds the same session whether or not a goal is on.
The free ladders already climb toward every goal a plan can name, so steering would trade the balance of the Rotation and an engine change for a faster single lift.

## Consequences

- A plan cannot open the Strength Phase. A goal above the user's Discipline Phase rungs, such as the one-arm push-up, therefore has earning that phase on its way.
- The date is an estimate from the user's own pace. A missed week moves it, and a plan never fails.
