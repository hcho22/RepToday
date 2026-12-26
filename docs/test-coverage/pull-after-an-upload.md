# When a sync pulls after an upload

`LocalFirstSyncTests` ("The download after an upload"), `ConvexSyncRemoteTests`, `convex/sync.test.ts` ("the change counter").

With nobody else writing, an upload in two batches makes no pull, reports no change and leaves the cursor after what it sent, with real clock times in the records.
A sync with nothing to upload pulls, and so does an upload when another device wrote before it or between its batches, when it replays one whose answer was lost, and when its answer has no results; the other device's record arrives each time and a stored upload is never sent twice.
Only `applied` outcomes count, and an answer whose results are missing or short is read as "cannot say", never as a failed upload.
On the backend, `serverSeq` rises by exactly the number of `applied` outcomes for every table, for a profile whose Focus Areas changed alone or with it, and for a push that mixes all three outcomes with deletions.
