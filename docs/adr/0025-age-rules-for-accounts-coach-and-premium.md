# ADR-0025: Age rules: the app from 13, an account from 16, the Coach and Premium from 18

- Status: Accepted (decided 2026-12-03); implemented 2026-12-03, not deployed.
- Date: 2026-12-03
- Deciders: captain (2026-12-03, "age option A")
- Amends: [ADR-0017](0017-coach-agent-on-convex.md) and [ADR-0019](0019-coach-answers-general-health-and-fitness.md) (who may use the Coach); [ADR-0024](0024-sign-in-is-optional.md) (who is offered sign-in and Premium).
- Relates to: `CONTEXT.md` -> "Account" and "Coach"; `docs/privacy-manifest.md`.

## Context

Clerk's terms bar storing personal data of anyone under 16 without proof of a parent's consent.
OpenAI's agreement bars minors without a parent's consent.
The app accepts people from 13 and has no parent permission step.
Anyone under 18 who bought Premium would pay without getting the Coach.

## Decision

| Age | The app without an account | An account | The Coach | Premium offered |
| --- | --- | --- | --- | --- |
| 13 to 15 | Yes | No | No | No |
| 16 and 17 | Yes | Yes | No | No |
| 18 and over | Yes | Yes | Yes | Yes |
| Not known | Yes | Asked first | Asked first | No |

The numbers live in one place on each side: `Utilities/AgePolicy.swift` and `convex/agePolicy.ts`.

1. **Setup asks for an age and fills none in.**
   It used to start at 35, so someone who skipped the row was recorded as an adult.
2. **Nothing is sent to Clerk before the age is known to be 16 or over.**
   `AccountSignInViewModel` is the only way to sign in, and it asks `AccountAgeGate` before every step that reaches Clerk.
   The first screen's "Sign in" asks the age first, with the same control as setup, and does not say which answer opens what.
3. **An answer under 16 is kept on the phone**, so going back or reopening the app does not give another try.
   Erasing the phone's data clears it.
4. **Under 16 everything without an account works**, and the sign-in screens say so with a way on.
5. **An account already signed in with a recorded age under 16 is held, never deleted by itself.**
   Sync and photo uploads stop, Clerk is not started at launch, and a note says once that signing out or deleting is in Settings.
   Signing out of a held account keeps the plan and history on the phone.
   The usual sign-out erases them, and here nobody could sign back in to get them.
6. **Under 18, the Coach tab says it is for people 18 and over and sells nothing.**
   It says so only for a recorded age under 18.
   When the server does not know an adult's age yet, or the profile cannot be read, the tab offers another try and keeps the message.
   Premium already owned keeps its other features, and it can be restored and managed from that tab.
7. **Premium is offered only from 18.**
   Both places that open the paywall check it, and the paywall checks again before it buys.
   Nothing is linked to the account for someone under 18 on the Coach tab.
8. **A recorded age grows with time.**
   The stored answer stays as given, and full years (366 days, so never early) are added since `ageRecordedAt`, or `createdAt` without one.
   Otherwise someone who said 15 could never have an account.
9. **The server enforces it.**
   - Every account write is refused with `age_restricted` while the recorded age is under 16, and so is a profile that would record one.
     A raised age does not reopen such an account.
   - `coach:send` refuses anyone not known to be 18 or over before the model is called and before a stored answer is returned.
     A crisis message still gets its fixed, caring redirect, which is not stored.
   - Reading and account deletion always work.
   - An unknown age may still write, so an adult is never locked out of their own data; the Coach is closed to it.
   - The minor diet rail stays as a second line.

## Considered options

- Raise the whole app to 16 or 18 - rejected: the app without an account sends neither company anything.
- A parent permission step - rejected for now: it needs proof of consent and its own records.
- Let 16 and 17 year olds buy Premium for the Progress features - rejected: they would pay for a Coach they cannot use.
- Erase the phone when a held account signs out, as usual - rejected: it destroys a young person's history for good.

## Consequences

- Adults answer the age question once in setup. One whose answer was wrong has no screen to change it; that existed before.
- A person whose stored age is the old pre-filled 35 is treated as 35. Nothing tells those records apart.
- An app from before this rule fails gently: its Coach says it could not answer, and its sync keeps waiting, with everything kept on the phone.
- People can still give a false age. The app asks, and does not check.
- Someone under 16 on a new phone cannot sign in to delete an account, so the screen points to the support page.
- The server must be deployed and the new privacy policy published with this build.
- The Coach disclosure is now version 5, so everyone who uses the Coach is asked to agree again.
