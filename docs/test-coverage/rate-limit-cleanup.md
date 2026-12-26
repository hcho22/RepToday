# The rate-limit cleanup and its timer (`convex/http.test.ts`)

`npm test`, in process with `convex-test` and a fake clock, no deployment.
A backlog of two batches and 25 rows: the first run deletes exactly one batch, and the runs it schedules clear the rest and stop, two of them.
An hour of the registered timer, with one address sending a request in every minute and the timer firing just before a window closes: 12 calls in all, follow-ups included, and no address kept for the ten minutes the privacy page gives.
Each case was seen to fail: with the timer at one minute (60 calls), with it at 15 minutes (an address kept too long), without the follow-up run (2,025 rows left), and with a follow-up after every batch (24 calls).
That only expired windows are deleted, and that a request touches no row but its own, is covered by the cases beside them, which [`docs/test-coverage.md`](../test-coverage.md) lists under the telemetry sink abuse guard.
