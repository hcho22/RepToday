# An upload is no longer downloaded again (2026-12-25)

After every upload the app pulled the account's changes since its cursor, and with nobody else writing those were exactly the records it had just sent.
A date in a record comes back from the wire under a microsecond off, so about half of the workout logs also counted as another phone's change and rebuilt Today for nothing.
- **The rule.** `sync:push` answers one outcome per change and the account's change counter (`serverSeq`), and each `applied` change takes exactly one number.
  When `serverSeq` minus the `applied` outcomes equals the phone's cursor, everything after the cursor is what it just sent, so `SyncEngine` moves the cursor past it and skips the pull.
- **When it still pulls.** A sync with nothing to upload (launch, returning to the app), another phone's write before or between uploads, a Coach turn, a replay after a lost answer, and an answer without `results`.
  Those pulls can still bring the phone's own records back, as before.
- **What it depends on.** An `applied` change that took no number would hide another phone's write for good, so `convex/sync.test.ts` holds the counter to one number per applied change in every table.
- **What it gives up.** A change another phone makes between this phone's upload and the pull that used to follow arrives at the next launch, return or upload.
- **No backend change.** `sync:push` has answered both numbers since its first version, so either side can ship first.
