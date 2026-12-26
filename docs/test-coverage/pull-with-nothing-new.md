# A pull with nothing new (`convex/sync.test.ts`)

A pull whose cursor is at the owner's change counter answers with an empty list and its own cursor after one index lookup, the account row's.
The lookups are counted by `convex-test`, not timed.
Each kind of synced change, a Focus Areas change made on its own and a deletion included, still reaches a device that was up to date, and so does a change made after a Coach turn, which takes numbers from the same counter.
An account being deleted refuses a device with nothing new to pull as it refuses any other.
The cases fail when the early answer is missing, when it comes one number too soon, when `sync:push` stops raising the counter, and when the early answer comes before the deletion refusal.
