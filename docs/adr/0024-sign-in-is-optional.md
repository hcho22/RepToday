# ADR-0024: Sign-in is optional

- Status: Accepted (decided 2026-12-02); implemented 2026-12-02.
- Date: 2026-12-02
- Deciders: captain (2026-12-02)
- Supersedes: the required-sign-in part of [ADR-0016](0016-clerk-accounts-convex-local-first.md). The rest of ADR-0016 stands.
- Amended by: [ADR-0026](0026-age-rules-for-accounts-coach-and-premium.md) (2026-12-03) - who is offered sign-in and Premium, and what signing out of a held account keeps.
- Relates to: `CONTEXT.md` -> "Account"; [ADR-0017](0017-coach-agent-on-convex.md); [ADR-0023](0023-remove-cloudkit-before-app-store-submission.md).

## Context

ADR-0016 made signing in the only way to finish onboarding, and the first thing an older install met after updating.
Apple often rejects apps that require an account for features that work on the device (App Review guideline 5.1.1(v)), and Rep Today's plan, sessions, history and progress all do.

## Decision

**People can skip signing in. The app asks for it only to save to an account, to buy Premium, and to use the Coach.**

1. "Save your plan" and the one-time offer an older install meets (`AccountOfferView`) both have "Skip for now".
   The choice is kept (`AppState.hasSkippedAccountSignIn`), so nobody is asked again at launch.
2. With no account linked, everything that runs on the phone works, and nothing is sent to the account backend, to Clerk or to the Coach.
   A session token is only ever handed out for the linked account (`sessionToken(forLinkedAccount:)`), and Clerk is not started until a sign-in attempt, because its SDK contacts its server as soon as it is configured.
3. Signing in later is offered on Profile > Account, in Settings, on the paywall when a plan is tapped, and on the Coach tab.
   Closing it returns to the same screen with nothing changed.
4. Buying Premium asks for sign-in first.
   If the account just signed in to already has Premium, the paywall says so instead of buying; tapping a plan again goes ahead.
   Restoring a purchase, or already owning one, never does: StoreKit still unlocks Premium on the phone by itself, and the purchase reaches the account when its owner signs in and opens the Coach.
5. The first link of a phone that already has a plan goes through `AccountLinker`:
   - An account that holds nothing gets the phone's history, uploaded once through the outbox.
   - An account that already has a plan links nothing until the user agrees to **combine**.
     The screen names the account and says which phone settings are replaced.
     "Use a different account" and "Not now" change nothing on either side.
   - If the account cannot be checked, nothing is linked.
6. Combining reads the account onto the phone before anything uploads, with the account's plan winning (`SyncEngine.combineWithAccount`, `SyncApplyRule.accountPlanWins`):
   - Every session, activity and Custom Workout from both is kept, matched by id.
   - The account's plan, settings, policy and photo replace the phone's, whatever their dates.
   - The phone's injury areas are added to the account's, and the higher phase is kept.
   - The consistency numbers are recounted from the combined history.
   Afterwards the ordinary newest-wins sync rules apply again.

Sign Out and Delete Account still end on the first onboarding screen.
With no account, Settings offers "Sign In" in place of "Sign Out", and "Delete My Data", which deletes what is on the phone and sends nothing.

## Considered options

For signing in to an account that already has a plan:

- The phone's plan wins - rejected: a plan made minutes ago would replace months of settings.
- The account replaces the phone, as onboarding's restore does - rejected: sessions done without an account would be lost.
- Newest wins, as ordinary sync does - rejected: every finished session rewrites the profile, so the phone is almost always newest, and nothing would guard against signing in to the wrong account.

For buying Premium without an account: letting people buy first and sign in later was considered, since part of Premium works without one.
The captain kept sign-in before buying, because Premium includes the Coach.

## Consequences

- The plan of someone who never signs in lives on one phone and goes with it.
- Reinstalling no longer offers back a Clerk session left in the Keychain, and signing in ends such a session first, so a phone's history cannot go to whoever was signed in before.
- The previous build reads everything this one writes; a skipped user who went back to it would meet its required sign-in, with their records in place.
- App Review may still question the sign-in before buying Premium; the Coach is the answer.
