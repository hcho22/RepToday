import { cronJobs } from "convex/server";
import { internal } from "./_generated/api";

/**
 * US-T14's rate-limit maintenance, moved off the request path.
 *
 * `checkAndBump` used to reclaim expired counter rows opportunistically on every request, which made
 * concurrent requests from different installs contend on a shared `by_windowStart` range under
 * Convex's optimistic concurrency and fail closed under load. Reclamation now runs here instead, on
 * a fixed schedule, in bounded batches (`RECLAIM_BATCH`), so the throttle's hot path does only point
 * operations on the caller's own bucket. A backlog larger than a batch does not wait for the timer:
 * `reclaimExpired` schedules its own next run.
 *
 * Every run is a billed function call whether or not it finds a row, and a longer interval keeps a
 * source IP longer: up to one rate-limit window plus one interval. `gtm/03-site/privacy.html`
 * (section 7) says how long that normally is, so publish the page before deploying a longer interval.
 */
const crons = cronJobs();

crons.interval(
  "reclaim expired rate-limit rows",
  { minutes: 5 },
  internal.rateLimit.reclaimExpired,
  {},
);

/**
 * M4 account-side housekeeping: processed App Store notification ids past their retry window, and
 * Coach turn counters for days that can no longer be counted against.
 */
crons.interval("reclaim processed App Store notifications", { hours: 6 }, internal.entitlements.reclaimNotifications, {});
crons.interval("reclaim old Coach turn counters", { hours: 6 }, internal.coach.reclaimUsage, {});

export default crons;
