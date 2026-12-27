# Signing out when the sign-in provider is slow or silent (`AccountSignOutServiceTests`)

Over the real Core Data stores, the real erase and `FakeAccountServer`, with a stand-in provider (`SlowSignOutAuthService`), beside the Sign Out row of [`docs/test-coverage.md`](../test-coverage.md).

A provider that never answers is cancelled at the limit, and its request has ended by the time the erase returns.
Everything else of the account is gone, the account is unlinked and the app is back at the first screen; only the session the provider did not end is left, as after any failed sign-out.
The same holds for a session left on a phone with no account linked.
A provider that answers late, inside the app's own limit, is not cancelled and the session is ended.
No test sends a real request: how long one takes is in [the implementation log](../implementation-log/2026-12-26-sign-out-on-a-silent-network.md).
