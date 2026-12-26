# The rate-limit cleanup runs every 5 minutes, and clears a flood in one go (2026-12-25)

A timer on each Convex deployment deletes the request counters of past one-minute windows.
It ran every minute, day and night, whether or not anyone had sent a request, and Convex counts every scheduled run as a function call.
It was also too slow for a flood: one run deletes at most 2,000 rows, and the rest waited for the next minute.

| Counted in memory with `convex-test` | Before | After |
| --- | --- | --- |
| Runs in 30 days with nobody using the app, one deployment | 43,200 | 8,640 |
| The same on production and development together | 86,400 | 17,280 |
| Rows left after one timer run on 12,000 expired rows | 10,000 | 0 |
| Longest an address is kept, with the timer at its worst moment | 1 min 59 s | 5 min 59 s |

- **Where.** `convex/crons.ts` sets the interval, and `reclaimExpired` in `convex/rateLimit.ts` schedules its own next run when it deletes a full batch.
  Clearing 12,000 rows takes 7 runs: six full batches, and one that finds nothing and ends the chain.
- **Why the follow-up is needed.** The batch size was meant to outpace one address, on the reasoning that an address can write at most 600 rows a minute.
  It can write more: a refused request has still written its own install row, so 2,500 requests from one address with a fresh install id each are answered 600 times and leave 2,501 rows.
- **What it saves.** 69,120 calls in 30 days over two deployments, at any number of users.
  Convex's smaller plans include 1,000,000 calls a month, so this is room in the allowance, and money only for a month that goes past it.
- **What does not change.** The ceilings, the one-minute window and every answer of the two routes: a counter is found by its own minute, and rows of past minutes are never read again.
  Cleaning up stays off the request path, where it once made requests block each other.
- **What it gives up.** An IP address is kept for up to about 6 minutes instead of about 2, and a run that fails is made up for 5 minutes later instead of one.
- **Order of release.** The privacy page said the cleanup runs about once a minute, and now says every few minutes, with an address normally deleted less than ten minutes after a request.
  That is true of the old timer too, so publish the page first and deploy the backend after it.
