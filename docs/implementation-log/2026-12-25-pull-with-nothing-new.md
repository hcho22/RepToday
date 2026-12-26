# A pull with nothing new reads only the account row (2026-12-25)

The app pulls at every launch and every return to the foreground, and with one phone it usually finds nothing new.
`sync:pull` had already read the account row, which holds the number of the owner's newest change (`changeSeq`), but still read the profile and the Focus Areas and looked through four more tables before answering with an empty list.
Now a cursor at or past `changeSeq` gets the same empty answer at once.

| One pull with nothing new, in the in-memory tests | Before | After |
| --- | --- | --- |
| Documents read | 3 | 1 |
| Index lookups | 7 | 1 |
| Bytes of documents read | 1,386 | 215 |

The numbers are the same with 0, 36 and 500 workout logs.
The number of function calls does not change, and nobody waits less: a pull is background work.

This is safe because every row a pull returns takes its `serverSeq` from `changeSeq` in the transaction that writes it, so no row can lie past it.
`sync:push` and the Coach's `recordTurn` are the only two that raise it, and a new writer of a synced row must do the same.
An account being deleted is still refused first.

A Coach turn takes two numbers for messages no pull returns.
A device then reads as much as before until its next synced change, because the cursor stays the number of the last row the device was given.

The old and the new version gave the same answer to all 18,388 pulls tried, at every cursor of 100 random accounts.
