# ADR-0038: A break neither costs nor earns consistency

- Status: Accepted (2026-12-18, with the change that implements it in `Services/Consistency/ConsistencyScore.swift` and `Services/Consistency/PhaseEvaluator.swift`).
- Date: 2026-12-18
- Deciders: captain, on merging that change
- Amends: US-H01 in `.claude/agent/tasks/prd-fitsnack-mvp-v6_0702.md` (a comeback week counts as a full show-up), and the score's rule that [ADR-0036](0036-a-return-is-a-break-from-the-users-own-rhythm.md) kept unchanged (Decision, item 4).
- Relates to: `CONTEXT.md` -> "Return" and "Foundation"; [ADR-0036](0036-a-return-is-a-break-from-the-users-own-rhythm.md) (which gaps are Returns, unchanged); [ADR-0037](0037-two-sessions-make-a-full-week.md) (two sessions make a full week, and the bar of 80 over 8 weeks, unchanged).

## Context

The Consistency Score is a weighted average of the 8 most recent calendar weeks.
The empty weeks a Return closed were left out of the average but kept their places among those 8 weeks, and the week of the Return counted as a full show-up.
So after a break of several weeks the score read the comeback week and only the one or two weeks before the break still inside the 8, and after a break of 8 weeks or more it read the comeback week alone.
The Strength Phase's 8 weeks counted the calendar weeks since the first session, the weeks away included.

Played through the production engine at 15 minutes and a weekly goal of 2:

- Someone training every Monday scores 50 and never earns the Strength Phase.
  Mondays for 30 weeks, six weeks away, then Mondays again scored 94 on the Return session and earned the Strength Phase that day, at intermediate and advanced.
- Steady three sessions a week earns the Strength Phase at intermediate on day 49, after eight weeks of practice.
  Six weeks of it, three weeks away, then the same again earned it on day 63, the first session back, after seven weeks of practice, because the gate counted the weeks away among its eight.

A first proposal counted the week of a Return as the user's last active week before the break.
Played through, it still let a once-a-week trainer who did two sessions in the week back score 94 and earn the phase, because that week is full on its own count, and with only two weeks left in the window it outweighed the rhythm before the break.

## Decision

**A break neither costs nor earns: the score reads the weeks the user trained as if the break had not happened.**

1. **The weeks away take no place in the score.**
   The empty weeks a Return closed are left out of the 8 weeks the score reads, which reach back past them, however long the break, to the weeks before it, with the same weights (8 for the newest week down to 1).
2. **The week of a Return counts as the score the user left with**: the score as of the last week before the break, or what the week holds when that is more.
   With no earlier week in the history it counts as a full week.
3. **The Strength Phase's 8 weeks are weeks of practice**: the calendar weeks since the first session, less the empty weeks a Return closed (`ConsistencyScore.weeksOfPractice`).
   Progress's "Steady practice: N of 8 weeks" and the Goal Plan read the same number.
4. **Unchanged**: a Return still never lowers the score, an empty week that no Return closed is still a miss, a history with no Return reads exactly as before, which gaps are Returns is still ADR-0036's rule, and `longestChain` still counts a Return's week as on goal.

## Considered Options

- **Apply it only in the Strength gate.**
  Today's Consistency Score and Progress's session consistency are one number for anyone without Outside Activities, so the Return session would show 94 beside a bar the gate reads as unmet.
- **Count the Return's week as the last active week before the break, inside the 8 calendar weeks** (the first proposal).
  A comeback week of two sessions still read 94 and earned the phase, and a break that followed an unusually full week still lifted the score.
  When the last active week lies outside the 8 weeks, as after a longer break, it finds nothing.
- **Count the Return's week at its real count.**
  Someone training three times a week who comes back with one session would score less than before the break, against US-H01's promise that a comeback never costs anything.
- **Count the weeks away as misses.**
  Every break would cost the user the weeks they were away, against US-H01.

## Consequences

- Played through the engine (`BreakStrengthTrainingTests`), Mondays for 30 weeks, six or nine weeks away, then Mondays again scores 50 on the Return session, as every week of that rhythm does, and never earns the Strength Phase.
  With two sessions in the week back it scores 61, drifting back to the once-a-week level as that week ages, and never earns it.
  Three a week with three weeks away earns the Strength Phase three weeks after steady three a week does (intermediate day 70 against 49, advanced day 79 against 58).
- A user whose weeks were full before the break comes back to a full week and keeps 100, as before.
- After a break the score reads weeks from before it, up to 8 weeks the user trained, so it reflects the rhythm they kept rather than only the comeback.
- A Return whose week follows an active week, as when ADR-0036 reads a fast week as the usual rhythm, counts as the score of the weeks before it, never above them.
- Progress's steady-practice count no longer counts weeks away, so a user back from a break may see it lower than before; an earned Strength Phase is never revoked, so nothing earned goes away.
- The score saved on the account is recounted at the next completed session, and the Coach reads the saved score until then.
