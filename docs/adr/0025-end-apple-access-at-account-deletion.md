# ADR-0025: Deleting an account ends its Apple access

- Status: Accepted (decided 2026-12-03); implemented 2026-12-03. Not live: the server deploy, the Apple key and the app release each need separate approval.
- Date: 2026-12-03
- Deciders: captain (2026-12-03)
- Owns: account deletion. The rest of its contract is in `AccountDeletionService` and `convex/accounts.ts`.
- Replaces: US-AD05's choice of on-device guidance only, with no token revoke.
- Relates to: `CONTEXT.md` -> "Account"; [ADR-0016](0016-clerk-accounts-convex-local-first.md); [ADR-0024](0024-sign-in-is-optional.md); `convex/README.md` ("Ending Apple access").

## Context

Deleting a Rep Today account removed its data and its Clerk user, but Rep Today stayed in the person's list of apps that use their Apple Account.
Apple says apps with Sign in with Apple should end that access with its REST API when an account is deleted.

Ending it needs a token or a fresh authorization code from Apple.
Clerk's iPhone SDK gives Clerk only Apple's identity token, which cannot end access, so neither Clerk nor Rep Today's server holds anything that can.

## Decision

**At account deletion the person confirms once more with Apple, and the server uses the code Apple returns to end Rep Today's access.**

1. The order is: the person confirms the deletion, Apple asks, the account is deleted.
   Apple's sheet never opens before the confirmation, and the confirmation says it comes next.
2. Deletion never depends on Apple.
   If the person cancels, Apple fails, the code is bad or the server has no Apple key, the account is still deleted.
   The confirmation says that too.
3. Apple is asked whenever it is linked to the account, not only when it was the last way to sign in.
4. The server checks that the Apple account just confirmed is the one Clerk has linked to this person, before it ends anything and before the Clerk user is deleted.
   Otherwise one person's deletion could end another person's access.
5. The code is used for one request.
   The code, Apple's tokens and the key are never stored, logged or scheduled.
   The retries that finish a deletion when Clerk is unreachable never repeat the Apple step.
6. The whole Apple step has 8 seconds, so with the two Clerk calls the server still answers inside the app's 30 seconds.
7. The manual steps show only when Apple was used and the server did not confirm that access ended.
   They are Apple's own steps, they link to Apple's page, and they come back at each launch until they are answered.
   They also follow a deletion that finishes at the next launch.
8. The code is an optional field, so app versions from before this still delete.

The key is a Sign in with Apple key on the Convex deployment, with its Key ID and Team ID, and nowhere else.
Missing or malformed values leave deletion working, with the manual steps.

## Considered options

- Manual steps only, with better wording - rejected: App Review may not accept a manual step the app could do for the person.
- Save Apple's token at sign-in - rejected: it stores a secret for every user, and does nothing for people who already signed in.
- Wait for Clerk - rejected: Clerk has announced no plan.

## Consequences

- Someone with Apple linked sees one more Apple prompt when deleting.
- The server must be deployed before the app version that sends the code.
  An older server refuses the new field with an error the app has to treat as a deletion that may have started, so it would erase the phone while the account stays.
- An identifier kept from the optional Sign in with Apple of versions before accounts belongs to no account the server can check, so those people get the manual steps.
- Someone who confirms with a different Apple Account than the linked one gives Rep Today access to that account.
  The server ends neither, and the manual steps tell them how to remove it.
- Ended access cannot be given back by Rep Today; the person gives it again by signing in.
- The real exchange with Apple can only be tested on a phone with the owner's key.
