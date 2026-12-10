# ADR-0015: A Practice Movement bypasses the staple gate

- Status: Accepted (decided 2026-11-10); implemented in M1 (2026-11-10, `US-TD02`, `US-TD04`).
- Date: 2026-11-10
- Deciders: captain, via the Push/Pull/Legs design grill (2026-11-09 to 2026-11-10)
- Spec: `.claude/agent/tasks/prd-ppl-rest-accounts-coach-agent_261110.md`
- Amends: [ADR-0007](0007-staple-movements-for-beginner-and-intermediate.md) - one narrow exception to "the only kind a beginner or intermediate user is offered".
- Relates to: `CONTEXT.md` -> "Practice Movement", "Staple movement".

## Context

A 60-minute Push or Pull Day serves four main movements, but each group has only two progression ladders, and progression wins over variety (each ladder contributes its current rung).
The captain chose to fill slots 3 and 4 with the next harder rung at low reps.
For many users that rung sits above their staple level (Diamond for a beginner, Pike for an intermediate), so the staple gate would empty the slot.

## Decision

**A Practice Movement - the next harder rung, at 4x10 (per side 4x5, holds 15s) - may be served above the user's staple level.**
The exception covers the staple gate only: injury exclusions, Strength-Phase locks and withdrawn movements still apply.
With no harder rung available, the rung below fills the slot at volume reps; with neither, the session has fewer movements.
A Practice Movement never advances the ladder, Earned Reps, or foundation clearing.

## Considered Options

- Rung below as a volume movement (default) - rejected by the captain in favor of previewing progression.
- Leaving the slot empty - rejected.

## Consequences

- The movement-access decision gains a second, practice-specific entry point; it remains decided in one place.
- When Variations get Trainer art they extend or replace Practice slots.

## Amendment (2026-12-09): movements that never share a session, and the Practice fall-through

The captain asked that Supine Floor Row and Single-Arm Supine Floor Row never be in the same workout.
They are adjacent rungs of the row ladder, so the Practice Movement put them together by design: a user on Supine Floor Row previewed Single-Arm, and a user at the top previewed Supine Floor Row as the rung below.
An advanced new user's first 20- and 30-minute Pull Day held both, and in simulation so did 34 of 38 Pull Days for an intermediate at 30 minutes and 37 of 38 for an advanced user.

**The catalog declares the pair, and every place that puts a movement into a session honors it.**
`Exercise.excludes` names the movements one never shares a session with; it is set on both floor rows, and load validation requires every id to resolve and to name the movement back.
No engine code names either movement, so a later pair is a catalog change alone.
It is honored where the Builder claims a movement (every main, Practice and core station), by the swap candidate filter (which the Coach's swap goes through), and by the Coach's Custom Workout validator, which drops a later step an earlier step excludes; the Coach's catalog tells the model which movements never share a workout.

**A Practice slot falls through to the next ladder.**
Each ladder in Practice order is asked for the rung above its current one first, and only then for the rung below, at most one Practice Movement per ladder.
So when a ladder's rung above cannot join the session (not eligible, or excluded by a movement already in it), the slot goes to the next ladder's rung above rather than to its own rung below: an intermediate on Supine Floor Row now previews Reverse Snow Angel instead of Single-Arm.
This also changes which Practice a user at the top of one ladder gets when another ladder has a rung above: the rung above is preferred over the rung below.
Two rules hold for the whole slot: a Return offers no Practice Movement from any ladder, and while cold start is in force a Practice Movement stays inside the Start Seed band as well as under its difficulty cap, so an advanced new user's 20- and 30-minute Pull Day takes no Practice rather than one below the band.
