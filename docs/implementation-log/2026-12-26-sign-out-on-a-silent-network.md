# Signing out no longer waits a minute for a silent sign-in provider (2026-12-26)

Sign Out, erasing this phone and Delete Account share one erase, and near its end it asks the sign-in provider to end the session.
That request had no limit of its own, so on a network that never answers the person waited for the system's 60-second timeout with their data already deleted.
The account is forgotten only after that wait, so closing the app during it left the phone set up and linked but empty, and the next sync could bring the history back and undo the sign-out (read from the code, not run).

`AccountDeletionService.endSession` now gives the provider 10 seconds, then cancels the request and goes on exactly as it does after a sign-out that failed.
It waits for the cancelled request to end, so no request of an old sign-out is still open when someone signs in again.
Ten seconds rather than five: a first connection at one second a round trip already needs about four, so one lost packet passes five.
The limit covers a session left with no account linked too, and nothing else about the erase or its order changed.

When the provider would have answered after 10 to 60 seconds, the session now stays on the phone, as it already did after an offline or timed-out sign-out.
Nothing syncs with it, but the sign-in panel then opens on "Signed in as ..." with Continue, so whoever holds the phone could bring that account's history back until a new sign-in ends the session.

The limit is for the provider step only.
A sync already running is still waited for first, before anything is erased, and on the same network that can take another minute.

Both measurements are stand-ins on a Mac; none was taken on a phone or with the real provider.
The first row is the app's own erase in the Simulator, with no sync running and one request to a local socket that accepts and never answers.
The second is a small Mac program with a copy of the provider SDK's request settings and retry rule, against a local server that never answers.

| A provider that never answers | Before | After |
| --- | --- | --- |
| The whole erase, in the Simulator | 60.1 s | 10.1 s |
| The provider step alone, in the Mac program | 61.0 s | 10.2 s |
