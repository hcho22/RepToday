# Signing out with everything saved sends nothing first (`AccountSignOutServiceTests`, `ProfilePhotoTeardownTests`)

Over the real Core Data stores, the real erase and `FakeAccountServer`, beside the Sign Out row of [`docs/test-coverage.md`](../test-coverage.md).

With nothing in the outbox and no photo owed, the check before signing out answers "all saved" with no pull and no push.
An outbox that cannot be read counts as unsaved, so the person is warned before anything is erased.
Signing out while a sync is bringing down another phone's workout waits for that sync and leaves nothing of the account on the phone.
A profile photo waiting while the outbox is empty is still uploaded first.
