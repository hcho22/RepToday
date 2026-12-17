# ADR-0036: A Return is a break from the user's own rhythm

- Status: Accepted (2026-12-16, with the change that implements it in `Services/Engine/ReturnOverride.swift`).
- Date: 2026-12-16
- Deciders: captain, on merging that change
- Amends: the Return threshold of US-E06 in `.claude/agent/tasks/prd-fitsnack-mvp-v6_0702.md` (a gap of 7 days or more), which stays the floor.
- Relates to: `CONTEXT.md` -> "Return"; US-H01 (the Return-protected Consistency Score, unchanged); [ADR-0033](0033-every-finished-session-climbs-the-ladder.md) (a session eased by a Return does not climb, unchanged); [ADR-0015](0015-practice-movement-bypasses-staple-gate.md) (a Return offers no Practice Movement, unchanged).

## Context

A session was a Return when 7 or more days had passed since the last one.
Someone who trains every Monday has a gap of exactly 7 days, so every session they did was a Return.
The Consistency Score counts the week of a Return as a full show-up, so that person scored 100, while someone training on Mondays and Thursdays scored about 59.
Every Return also served easy work (difficulty capped at 2, volume eased to 0.7, no Practice Movement) and held the three sessions after it, and a held session does not climb a ladder.
With every session a Return, the once-a-week user never moved up a rung.

## Decision

**A gap is a Return when it breaks the user's own rhythm: at least 7 days, and at least one and a half times their usual gap between session days.**

1. **The usual gap** (`ReturnOverride.usualGapDays`) is the median of the gaps between consecutive days that hold a session, in the 70 days of logs the engine and the Programmer already read.
   Several sessions on one day are one session day, and a Recovery flow is none.
   With an even number of gaps it is the lower of the two middle ones.
2. **A rhythm takes three session days** (`rhythmMinimumGaps`, two gaps); with fewer, the 7-day floor alone decides.
3. **The gap that makes a Return** (`ReturnOverride.returnGapDays`) is the larger of 7 days and 1.5 times the usual gap.
   Every rhythm of two or more sessions a week keeps 7 days, a steady once-a-week rhythm needs 11, and once every two weeks needs 21.
4. **What a Return does is unchanged**: the difficulty cap, the eased volume, no Practice Movement, the three-session Re-entry Ramp, no climb on a held session, the `wasReturn` stamp, the Programmer's `return` trigger, and the score's rule that a Return week is a full show-up and excuses the empty weeks it closed.
   They now apply only to a real break.

## Considered Options

- **Twice the usual gap.** Twice a week has a usual gap of 3 or 4 days, so its Return gap would be 7 or 8 days depending on how the week falls in the logs.
  One and a half keeps every rhythm of two or more sessions a week on the 7-day floor.
- **The mean gap.** One long break stretches the mean: two weeks of three sessions a week either side of 40 days off have a mean gap over 5 days, which would need 9 days for a Return, against 7 with the median.
- **Two session days for a rhythm.** One gap is not a rhythm: someone back for one session after a month would set a month-long rhythm, and three weeks away after it would not be a Return.
- **A fixed longer threshold, such as 8 or 14 days.** 8 days fixes Mondays only until someone trains every 8 days, and 14 days stops easing someone who trained three times a week and then stopped for 10 days.
- **Changing the score rule instead**, such as counting a Return week at its real count.
  Every weekly session would still be eased, capped and held, so the user would still never climb, and the comeback forgiveness US-H01 promises would go.
  The score was wrong because the Return was wrong.

## Consequences

- Played through the engine, a once-a-week user at every level scores no higher than a Monday-and-Thursday user on any day of 40 weeks, and moves up rungs (`OnceAWeekTrainingTests`).
  At 15 minutes the once-a-week user scores 33 after each session and 26 by the end of its week, against 59 and 52 for Mondays and Thursdays; under the old rule they passed that from week 7 and scored 100 from week 13.
  They move up rungs on 3 to 8 ladders in 40 weeks, depending on level; under the old rule beginners and intermediates never moved and advanced users were served easier rungs, under the Return's difficulty cap.
- Twice a week still scores under the 80 the Strength Phase needs; that bar is not changed here.
- A user with fewer than three session days in the last 70 days, who trains less often than about every three weeks, has no rhythm on record, so each session after 7 days or more is still a Return: eased, held, and scored as a full show-up with its empty weeks excused.
  That keeps the comeback promise for someone coming back after a long time away.
- A burst of sessions after a real break still scores high, because the break is a Return and its empty weeks are excused, as US-H01 intends.
- A once-a-week user who updates keeps the Return stamps already logged.
  Their next session is not a Return, but the latest stamp still holds up to three more sessions in its Re-entry Ramp, and their score falls from 100 to the once-a-week level over the 8 weeks it reads, as those Return weeks leave it.
- The Programmer's `return` trigger reads the same rule, so for a once-a-week user it fires only after a real break.
