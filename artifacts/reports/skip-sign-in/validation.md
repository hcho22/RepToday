# Skipping sign-in (ADR-0024): validation

Date: 2026-12-02.
Environment: iOS 18.6 and iOS 26.5 simulators, iPhone 16 and iPhone SE (3rd generation), Debug, the on-device stub sign-in and an in-memory stand-in for the account backend.

| Scenario | Result | Evidence |
| --- | --- | --- |
| Skip on a fresh install completes onboarding exactly once, with no new event | Pass | `OnboardingViewModelTests`, `SkipSignInUITests` |
| Skip on an install from before accounts | Pass | `UsingWithoutAnAccountTests`, `SkipSignInUITests` |
| A relaunch never asks again | Pass | `UsingWithoutAnAccountTests`, `SkipSignInUITests` |
| A whole session and Progress with no account | Pass | `SkipSignInUITests` |
| No sync, Coach or entitlement request with no account; a leftover session is never used; Clerk is not started | Pass | `UsingWithoutAnAccountTests`, `ConvexSyncRemoteTests` |
| Later sign-in to an empty account uploads once | Pass | `UsingWithoutAnAccountTests` |
| Later sign-in to an account with a plan: nothing linked before the answer; combining keeps every session, the account's plan and photo, both sides' injury areas and the higher phase | Pass | `UsingWithoutAnAccountTests` |
| Combining interrupted while reading or uploading resumes with nothing lost or doubled | Pass | `UsingWithoutAnAccountTests` |
| An account that cannot be checked is not linked | Pass | `UsingWithoutAnAccountTests` |
| Closing each ask returns to the same place | Pass | `UsingWithoutAnAccountTests` (paywall, combine), `SkipSignInUITests` (Account) |
| Buying asks for sign-in; restoring does not | Pass, with StoreKit stood in for | `UsingWithoutAnAccountTests` |
| Sign out and account deletion unchanged | Pass | `SignOutUITests`, `AccountDeletionUITests`, the unit suites |
| Delete with no account clears the phone and sends nothing | Pass | `UsingWithoutAnAccountTests`, `SkipSignInUITests` |
| Screens at iPhone SE size and at the largest text size | Pass | `AccountScreensEvidenceTests`, `SkipSignInUITests` on both iOS versions |

The full unit suite passed on iOS 18.6 (2,023 tests, 1 skipped).
The first full run on iOS 26.5 had four failing tests, each an outdated or mistaken check; all four pass since.
Two layout fixes came after those full runs (the Coach preview at the largest text sizes, and the sign-in heading stepping aside for the keyboard); the account, sign-in and Coach suites and the app walk were re-run after them.

## Not tested here

- Real Clerk sign-in, the real account backend and a network capture on a device.
- A real App Store purchase and restore.
- VoiceOver on a device.
- Going back to the previous build on a phone that skipped: the stored state it reads is covered by a test, not by an install.

## Limits

- A sign-in attempt starts Clerk for the rest of that launch, so its SDK may refresh itself until the app is closed even if the user then skips.
- Recovery is reverting the change before release. Records written with no account are the ordinary ones; the previous build would ask for its required sign-in and then move them. A combine that has finished cannot be undone.
