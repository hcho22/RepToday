/**
 * The one age policy (ADR-0025): the app from 13, an account from 16, the Coach from 18. The app's
 * copy of the same numbers and the same ageing rule is `Utilities/AgePolicy.swift`.
 *
 * The age is always the one in the caller's own synced profile, never anything sent with a request.
 */

/** The youngest age the app's setup offers. Nothing on the server depends on it. */
export const APP_MINIMUM_AGE = 13;
/** The youngest age that may have an account. Clerk's terms bar younger people's data. */
export const ACCOUNT_MINIMUM_AGE = 16;
/** The youngest age that may use the Coach. OpenAI's agreement bars minors. */
export const COACH_MINIMUM_AGE = 18;

/**
 * A year of the ageing rule, in ms: 366 days, so an age is never counted up too early.
 */
export const AGEING_YEAR_MS = 366 * 24 * 60 * 60 * 1000;
/** An answer dated before this was not given in Rep Today (2026-01-01), so it is never aged. */
const EARLIEST_RECORD_MS = Date.UTC(2026, 0, 1);

/** A whole, plausible age, or `null`: anything else counts as unknown. */
function readableAge(age: unknown): number | null {
  return typeof age === "number" && Number.isFinite(age) && age > 0 && age <= 120 ? age : null;
}

/**
 * The age a profile shows at `now`, or `null` when it shows none. The stored answer stays as it was
 * given, so the full years since then are added: someone who said 15 is 16 a year later.
 *
 * `payload` is the app's `User` as JSON (`profiles.payload`), already parsed.
 */
export function profileAge(payload: Record<string, unknown> | null, now: number): number | null {
  const profile = payload?.profile;
  if (profile === null || typeof profile !== "object") {
    return null;
  }
  const { age, ageRecordedAt } = profile as Record<string, unknown>;
  const recorded = readableAge(age);
  if (recorded === null) {
    return null;
  }
  const since = typeof ageRecordedAt === "number" ? ageRecordedAt : payload?.createdAt;
  if (typeof since !== "number" || !Number.isFinite(since) || since < EARLIEST_RECORD_MS || since > now) {
    return recorded;
  }
  return recorded + Math.floor((now - since) / AGEING_YEAR_MS);
}

/** `profileAge` of a stored or uploaded `profiles.payload`; unreadable JSON shows no age. */
export function payloadAge(payload: string | undefined, now: number): number | null {
  if (payload === undefined) return null;
  try {
    const value: unknown = JSON.parse(payload);
    return value !== null && typeof value === "object" && !Array.isArray(value) ? profileAge(value as Record<string, unknown>, now) : null;
  } catch {
    return null;
  }
}

/**
 * Whether account data may not be written: the recorded age is under 16. An unknown age is not
 * refused here, so an adult whose profile has not arrived yet is never locked out of their own data.
 */
export function isBelowAccountAge(age: number | null): boolean {
  return age !== null && age < ACCOUNT_MINIMUM_AGE;
}

export type AgeGroup = "adult" | "minor" | "unknown";

/** The group an age puts the user in for the Coach. Only `adult` may use it. */
export function ageGroup(age: unknown): AgeGroup {
  const known = readableAge(age);
  if (known === null) {
    return "unknown";
  }
  return known >= COACH_MINIMUM_AGE ? "adult" : "minor";
}
