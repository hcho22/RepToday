# Signing out with everything saved no longer waits for a sync (2026-12-25)

Confirming Sign Out ran a full sync before it looked at what was waiting to upload.
With nothing waiting, that was one download whose records the erase then deleted, while the person watched "Saving your workouts".

`AccountSignOutService.uploadPendingChanges` now asks the outbox and the profile photo's record first, and answers "all saved" at once when neither holds a change.
The same question, `everythingIsSaved()`, decides after an upload too, so the two answers cannot differ.
Everything else goes the way it did: a waiting workout or photo is uploaded within the 15-second bound and warned about when it cannot be, an outbox that cannot be read counts as unsaved, and a move from before accounts that has not queued its history still comes first and counts as unsaved.

A record leaves the outbox only once the account confirmed it, and each change is queued in the same save as the record, so an empty outbox means the account has everything.
A sync already running when someone signs out is still waited for by the erase (`eraseThisDevice`), so nothing it brings down stays on the phone.

One rare answer changes.
When a second phone has put an older Strength Phase on the account since this phone's last sync, the download could queue this phone's phase again and show the unsaved warning; now the person signs out without it, as already happened whenever that download failed.
The phase is worked out again from the saved history on a later app open, if the history still qualifies.

Measured with the app's own sign-out, erase, sync and Core Data code in a Mac build against the test suite's in-memory account, with nothing waiting.
The round trips are stand-ins, one for the sync and one for the sign-in provider's own sign-out, which stays; none was measured on a phone.

| Round trip | Downloads before | Downloads after | Whole sign-out before | Whole sign-out after |
| --- | --- | --- | --- | --- |
| 0.15 s | 1 | 0 | 0.312 s | 0.153 s |
| 0.3 s | 1 | 0 | 0.623 s | 0.320 s |
| 1 s | 1 | 0 | 2.034 s | 1.045 s |
| Sync hangs to its 30 s limit, provider answers at once | 1 | 0 | 31.189 s | 0.001 s |
