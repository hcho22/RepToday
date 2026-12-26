# `AGENTS.md` keeps only the rules in force (2026-12-26)

Every coding agent that works here loads `AGENTS.md` whole before it does anything, and again each time its conversation is folded.
More than half of the file was the landing story of four pieces of work, three of them finished, most of it told a second time in `docs/implementation-log.md`, and some of it replaced since.

| | Before | After |
| --- | --- | --- |
| Size of `AGENTS.md` | 150,332 bytes | 61,214 bytes |
| Longest single entry | 45,613 bytes | 4,805 bytes |

- **What went.** The story-by-story text of the usage-data, continuous-circuit, round-cap, and Strength Coach and analytics PRDs, and the amendments that corrected it.
- **What took its place.** For each piece of work: whether it is finished, who owns its current behavior, and the rules a later change can break without noticing.
  Every rule kept was read against the code as it is now, and a rule about code that is gone was dropped.
  A second reader then compared the old text with the new without knowing the reasons: it found three rules left out and nine sentences that were wrong or too broad, some of them carried over from the old text, and all are corrected.
- **Where the old text is.** `git show f526ba6:AGENTS.md` prints it whole.
  The stories themselves are in [`docs/implementation-log.md`](../implementation-log.md), their tests in [`docs/test-coverage.md`](../test-coverage.md).
- **Stories with no section in the older log.** US-RC01 to US-RC04 are in `.claude/agent/tasks/prd-round-cap-wide-circuits.md` and their four rows of `docs/test-coverage.md`.
  US-T13, still open, is in the funnel PRD, `convex/README.md` and `tools/reconcile/README.md`.
- **Names that only the old text gave.** `CountdownRing.compactDiameter` and `CountdownRing.flexibleDiameterRange` left the code with the ring itself.
  `proxy/vitest.config.js` is still there.
- **What does not change.** No code, test or check, and none of the sections on building and testing, CI, the engine and the conventions.
  Three pointers moved with the text: a comment in `tools/reconcile/funnel-schema.js`, the status line of the round-cap PRD, and `CONTEXT.md`, which still called the countdown by its old name.
