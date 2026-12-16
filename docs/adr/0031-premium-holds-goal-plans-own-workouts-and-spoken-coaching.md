# ADR-0031: Premium holds goal plans, building your own workouts and spoken coaching

- Status: Accepted (decided 2026-12-14).
  All three are built, and the Premium screen and the public site list them (US-PW01).

Premium held the Coach and the deeper Progress charts.
We decided that goal plans, building and saving your own workouts without the Coach, and spoken coaching are Premium too, so that Premium has value for someone who does not want an AI chat.
Spoken coaching could have been free, since it changes no workout, but it gives Premium one more thing to offer.

## Consequences

- The daily session, every ladder, the progression map and the tones and vibrations stay free.
- Premium is offered only to people 18 or over with an account ([ADR-0026](0026-age-rules-for-accounts-coach-and-premium.md)), so these three are too.
- A workout a user builds is a Custom Workout like a Coach-written one: it counts as showing up and never advances a ladder.
- The public site says building a workout from scratch is not offered, which has to change when this ships.
- When Premium ends, saved workouts still play and can be deleted, but none can be built or changed. Goal plans are hidden and return on renewal, and the voice stops.
- Today shows the saved-workouts row to Premium members and to anyone who has a saved workout, so a free user with none sees Today as before.
