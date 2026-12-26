# A usage event is one database call (2026-12-25)

Every usage event the app sends ran three billed Convex calls: the HTTP action, a mutation for the rate limit and a mutation for the insert.
The rate limit is now the first step of the insert's mutation, so an event is two.
- **Where.** `checkAndBump` (`convex/rateLimit.ts`) is a plain function that `logEvent` (`convex/events.ts`) calls before it reads or writes the `events` table; `convex/http.ts` makes one `runMutation` and maps its answer to the same `204`, `400`, `429` and `500`.
- **What stays.** The keys, ceilings and order of the limit, every check and message of `POST /logEvent`, the rows stored and the bytes written.
  A request over a ceiling still never reaches the `events` table, which is what US-T14 asked for when it put the limit before the mutation.
- **Why the refusals are returned.** An oversized property bag used to be thrown as a `ConvexError`.
  Thrown from the shared transaction it would undo its own count, and a caller could send such bags forever without a `429`.
- **What differs, for requests the app never sends.** A `props` field name Convex cannot store, or a bag nested more than 64 levels deep, is refused before the mutation runs and so is no longer counted; it still stores nothing.
- **What also differs.** If the insert fails, its count is undone with it, so a retry after a `500` is counted once.
- **Not changed.** `POST /webEvent` keeps its two mutations.
- **Worth.** At 90,000 events a month, 180,000 calls instead of 270,000 of the million Convex includes.
- **Deploy.** The backend alone; every app version sends the same request and gets the same answers.
