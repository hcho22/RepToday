import { internalMutation } from "./_generated/server";
import { v } from "convex/values";
import { checkAndBump } from "./rateLimit";

/**
 * The 13 pre-registered in-app event names.
 *
 * These are a wire contract fixed by US-T02: they are the exact raw values of
 * `AnalyticsEventName` in `ios/RepToday/RepToday/Models/AnalyticsEvent.swift`, which in turn come
 * verbatim from the anonymous funnel event-metric schema. The two web-side events
 * (`landing_page_view`, `waitlist_signup`) are deliberately absent: they arrive on the separate
 * `POST /webEvent` route and its own closed union in `webEvents.ts` (US-WL05).
 *
 * Adding a name here without adding the matching Swift case (or vice versa) breaks the contract.
 */
export const EVENT_NAMES = [
  "app_install",
  "onboarding_started",
  "onboarding_completed",
  "ready_screen_shown",
  "session_started",
  "session_completed",
  "session_abandoned",
  "day7_return",
  "day30_return",
  "week_active",
  "paywall_shown",
  "trial_started",
  "subscribe",
] as const;

/** The compile-time form of the same closed vocabulary. */
export type AnalyticsEventName = (typeof EVENT_NAMES)[number];

/**
 * Property-bag limits.
 *
 * The largest real bag in the pre-registered schema is `session_completed` with four small scalar
 * keys (~120 bytes serialized), so these caps sit roughly two orders of magnitude above anything
 * the app legitimately sends: they exist only to stop a malformed or hostile client from poisoning
 * the table, not to police shape. Per the story's "basic input validation only" criterion, an
 * unknown event name and an oversized bag are the *only* two input rejections **this mutation**
 * makes. The boundary checks live in `http.ts`, where untrusted input actually enters: field
 * presence and kind, plus the two size caps US-T04 added once a real client existed to need them.
 *
 * An oversized bag is **returned** as `rejected`, never thrown. A throw rolls back the whole
 * mutation, the rate-limit count included, so a caller could send oversized bags without ever
 * reaching its ceiling. It also keeps the HTTP action's split simple: a returned rejection is the
 * caller's `400`, and anything thrown is a failure of ours and a `5xx`.
 */
export const MAX_PROPS_BYTES = 4096;
export const MAX_PROPS_KEYS = 32;

/**
 * Count one telemetry event against its caller's rate limit and insert it idempotently.
 *
 * The throttle runs first, in this same transaction (US-T14): a caller over a ceiling is answered
 * with `limitedBy` before the evidence table is read or written.
 *
 * Existing rows are never mutated. A retry carrying an `eventId` already in the evidence table is
 * accepted without a second insert; otherwise this validates, stamps `serverTs`, and inserts exactly
 * one row. The indexed check and insert run in one serializable Convex mutation, so concurrent
 * replays cannot both win. No aggregation, funnel modelling, or cohort math happens here.
 *
 * `internalMutation`, not `mutation`: a public Convex function is callable directly on the
 * deployment's own `.convex.cloud/api/mutation` endpoint, which shares its slug with the
 * `.convex.site` route a shipped client already carries. That second entry point skipped every
 * boundary check in `http.ts`: a direct call was observed inserting a row with an empty
 * `installId`, which is exactly what the action's non-empty-string check keeps out of the column
 * K4 counts unique installs by. Internal makes the HTTP action the single entry point the story
 * says it is.
 */
export const logEvent = internalMutation({
  args: {
    // Optional at the internal boundary only for already-shipped clients that predate durable
    // replay. The current iOS client always supplies it; present ids are idempotent.
    eventId: v.optional(v.string()),
    name: v.union(...EVENT_NAMES.map((name) => v.literal(name))),
    installId: v.string(),
    clientTs: v.number(),
    props: v.any(),
    /** For the throttle only, never stored on the event: see `checkAndBump`. */
    sourceIp: v.union(v.string(), v.null()),
    nowMs: v.number(),
  },
  handler: async (
    ctx,
    args,
  ): Promise<{ limitedBy: "install" | "ip" | null; rejected: string | null }> => {
    const { allowed, limitedBy } = await checkAndBump(ctx, args);
    if (!allowed) return { limitedBy, rejected: null };

    if (args.eventId !== undefined) {
      const existing = await ctx.db
        .query("events")
        .withIndex("by_eventId", (q) => q.eq("eventId", args.eventId))
        .unique();
      if (existing) return { limitedBy: null, rejected: null };
    }

    const props = args.props ?? {};

    // Not a third rule: a bag that is not a bag has no size, so this is the precondition the
    // size check below is measured against rather than a shape check of its own.
    if (typeof props !== "object" || props === null || Array.isArray(props)) {
      return { limitedBy: null, rejected: "props must be an object" };
    }

    const keyCount = Object.keys(props).length;
    if (keyCount > MAX_PROPS_KEYS) {
      return {
        limitedBy: null,
        rejected: `props has ${keyCount} keys, over the ${MAX_PROPS_KEYS}-key limit`,
      };
    }

    // UTF-8 bytes, not `String.length` - the latter counts UTF-16 code units, so a bag full of
    // non-ASCII would be undercounted by up to a factor of three against a limit called "bytes".
    const serializedBytes = new TextEncoder().encode(JSON.stringify(props)).length;
    if (serializedBytes > MAX_PROPS_BYTES) {
      return {
        limitedBy: null,
        rejected: `props is ${serializedBytes} bytes, over the ${MAX_PROPS_BYTES}-byte limit`,
      };
    }

    const event = {
      name: args.name,
      installId: args.installId,
      clientTs: args.clientTs,
      serverTs: Date.now(),
      props,
    };
    await ctx.db.insert(
      "events",
      args.eventId === undefined ? event : { ...event, eventId: args.eventId },
    );
    return { limitedBy: null, rejected: null };
  },
});
