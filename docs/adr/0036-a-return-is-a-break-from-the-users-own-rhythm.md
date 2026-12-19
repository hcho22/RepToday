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
2. **A rhythm takes three session days** (`rhythmMinimumGaps`, two gaps).
   Amended 2026-12-17: when the 70 days hold fewer, the usual gap is read the same way from the three latest session days in the whole history, and only with fewer than three in the whole history does the 7-day floor alone decide.
   Amended 2026-12-18: the time since the last session is measured over the whole history, so a last session older than the 70 days still makes a Return.
3. **The gap that makes a Return** (`ReturnOverride.returnGapDays`) is the larger of 7 days and 1.5 times the usual gap.
   Every rhythm of two or more sessions a week keeps 7 days, a steady once-a-week rhythm needs 11, and once every two weeks needs 21.
4. **What a Return does is unchanged**: the difficulty cap, the eased volume, no Practice Movement, the three-session Re-entry Ramp, no climb on a held session, the `wasReturn` stamp, the Programmer's `return` trigger, and the score's rule that a Return week is a full show-up and excuses the empty weeks it closed.
   They now apply only to a real break.
   ([ADR-0038](0038-a-break-neither-costs-nor-earns-consistency.md) later changed the score's rule: a Return's week counts as the score the user left with, and the weeks it closed take no place among the 8 weeks the score reads.)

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
- Twice a week still scores under the 80 the Strength Phase needs; that bar is not changed here. ([ADR-0037](0037-two-sessions-make-a-full-week.md) later made two sessions a full week, so twice a week now reaches it.)
- A user with fewer than three session days in the last 70 days, who trains less often than about every three weeks, has their rhythm read from their three latest session days in the whole history (amended 2026-12-17).
  As first decided, such a user had no rhythm on record, so every session after 7 days or more was a Return, eased, held and scored as a full show-up: at 15 minutes and a weekly goal of 3, steady every 23 days scored 12 to 14 on a session day, while every 24, 28 or 35 days scored 100 and an intermediate user moved up no ladder in a year.
  Now a steady rhythm of 24 to 56 days is never a Return after cold start and scores as it is: 11 on a session day every 28 days with a goal of 3, 17 with a goal of 2 (`RareRhythmTrainingTests`).
  A break from a faster rhythm is still a Return, because the lower middle of the two gaps is the faster one: three sessions a week, nine weeks away, then a session back and another three weeks later are both Returns, and someone who slows from three a week to every 28 days has two Returns and then ordinary sessions.
  Everyone with three or more session days in the 70 days is unchanged.
- The first session after more than 70 days away is a Return (amended 2026-12-18).
  As first decided, the time since the last session was measured inside the 70 days, so a last session older than them read as none: the first session back was served as an ordinary one, with a Practice Movement, and scored as one session after empty weeks (11 with a weekly goal of 2), and a second session a week or more after it became the Return instead.
  Now three sessions a week for 12 weeks, then 12 weeks away, makes the first session back a Return for the engine and the Programmer, and the sessions after it ordinary (`LongBreakTrainingTests`).
  Its score follows [ADR-0038](0038-a-break-neither-costs-nor-earns-consistency.md): full weeks before the break come back to 100, and Mondays for 30 weeks, 12 weeks away, then Mondays again come back to 50 and earn no Strength Phase.
  A steady rhythm slower than the 70 days keeps its own Return gap: every 80 days is a Return only from 120 days.
- A burst of sessions after a real break still scores high, because the break is a Return and its empty weeks are excused, as US-H01 intends.
  ([ADR-0038](0038-a-break-neither-costs-nor-earns-consistency.md) later kept that burst from scoring above the weeks before the break.)
- A once-a-week user who updates keeps the Return stamps already logged.
  Their next session is not a Return, but the latest stamp still holds up to three more sessions in its Re-entry Ramp, and their score falls from 100 to the once-a-week level over the 8 weeks it reads, as those Return weeks leave it.
- The Programmer's `return` trigger reads the same rule, so for a once-a-week user it fires only after a real break.
