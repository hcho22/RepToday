# ADR-0037: Two sessions make a full week

- Status: Accepted (2026-12-17, with the change that implements it in `Services/Consistency/ConsistencyScore.swift`).
- Date: 2026-12-17
- Deciders: captain, choosing "two sessions count as a full week, everywhere" over counting two only for the Strength Phase or keeping three
- Amends: the weekly goal of US-H01 in `.claude/agent/tasks/prd-fitsnack-mvp-v6_0702.md` ("`weeklyGoal` default 3", from the strategic PRD's data model), now 2 for every account.
- Relates to: `CONTEXT.md` -> "Foundation"; [ADR-0036](0036-a-return-is-a-break-from-the-users-own-rhythm.md) (once a week stays below twice a week, and the bar it left unchanged); [ADR-0033](0033-every-finished-session-climbs-the-ladder.md) (how a rung clears); [ADR-0012](0012-push-pull-legs-rotation-with-rest-day.md) (the weekly goal stays below the sessions the rotation allows).

## Context

The Consistency Score counts a week as full when it holds the weekly goal, and every account was given a goal of 3 at onboarding.
No screen showed or changed it.
The Strength Phase needs a score of at least 80 on Rep Today sessions once 8 weeks of history exist, plus the four foundations cleared.
Someone who trains steadily twice a week scored 52 on a Sunday, 59 after their first session and 67 after their second, every week.
Played through the production engine for 52 weeks, they cleared all four foundations by week 8 to 13 depending on level, and never earned the Strength Phase.
Three sessions a week earned it in week 8 or 9.
The 3 and the 80 both came from the strategic PRD, and no decision ever chose what twice a week should get.
Progress told this user their consistency was "building toward 80+", and the Goal Plan dated the Strength Phase as if they trained three times a week, a date their rhythm never reached.
Adult activity guidelines ask for muscle-strengthening work on 2 or more days a week (WHO 2020, <https://bjsm.bmj.com/content/54/24/1451>).

## Decision

**Two sessions make a full week, for everyone: the weekly goal is 2.**

1. **New accounts** get a weekly goal of 2 (`ConsistencyScore.defaultWeeklyGoal`, written at onboarding).
2. **Stored goals of 3 move to 2.**
   A record saved before this change carries no `weeklyGoalRevision`, and its goal of 3 reads as 2 the moment it is decoded (`Consistency.init(from:)`), so the score, the phase gate and the Goal Plan all read 2 at once.
   The next completed session saves the record under the current rule with its score recounted, so the copy on the account moves then.
   Nothing saves it at app open: that runs beside the launch sync, and a save there would let a less-used device's stale profile overwrite the account's newer one.
   The Coach reads records on the server by the same rule (`convex/coachPrompt.ts`), since an older app may still save a 3.
   A goal saved with the revision is kept as it is, so a weekly-goal setting added later can offer 3.
3. **The bar is unchanged**: a score of 80 once 8 weeks of history exist, plus the four foundations.
   Steady twice a week now reads 78 on a Sunday, 89 after the first session and 100 after the second, so it earns the Strength Phase the day the four foundations clear.
4. **Progress's Strength card and the Goal Plan** say "2 sessions a week holds the bar.", and the Goal Plan's Strength date assumes the user meets the new goal.
5. **An existing user who qualifies** earns the phase on their next open, through the reconciliation that already promotes any qualifying history, because their goal reads as 2 when it is decoded.

## Considered Options

- **Count two only for the Strength Phase.**
  The Consistency Score would keep asking for 3, so Today would show 67 beside a met Strength bar, two numbers about one habit that disagree.
- **Keep three, and say so.**
  Progress and the Goal Plan would say it takes about three a week, and the Goal Plan would stop dating a Strength Phase twice a week never reaches.
  This keeps the Strength Phase from the rhythm the guidelines recommend.
- **Lower the bar to 65 at a goal of 3.**
  Twice a week would pass only on the evening of its second session, with no room for one missed session.
- **A weekly-goal setting.**
  The PRD meant the goal to be the user's own, but no setting was asked for here; the revision marker leaves room for one.

## Consequences

- The score no longer tells two sessions a week from three: both read 100 after the week's second session.
- Twice a week earns the Strength Phase in week 8 to 13, depending on level and length, where three a week earned it in week 8 or 9; it earns it by week 13 at every level, at 15 and 30 minutes (`TwiceAWeekStrengthTests`).
- Once a week still stays below twice a week (ADR-0036): it peaks at 50, never reaches the bar, and never scores above twice a week on any day (`OnceAWeekTrainingTests`, `TwiceAWeekStrengthTests`).
- The bar still asks for steady practice: weeks of two, two and one in turn read about 88, but weeks of two and one in turn read about 78, under it.
- The stored score on an existing account rises at its next completed session, and the Coach reads the old score until then; an earned Strength Phase is never revoked, so nothing goes down.
- `longestChain`, the run of on-goal weeks, counts weeks of two sessions as on goal from now on, recounted from the whole history at the next completed session.
