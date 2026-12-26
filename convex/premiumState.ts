import type { Doc } from "./_generated/dataModel";
import type { QueryCtx } from "./_generated/server";

/**
 * Whether an account has Premium, read from the rows `convex/entitlements.ts` keeps (ADR-0017).
 *
 * This is apart from that file because Convex loads everything a function's file imports before it runs
 * the function, and `entitlements.ts` imports the certificate library that checks Apple's signatures. A
 * Coach call needs only this read, so nothing here may import `./appStore` or `./entitlements`
 * (`convex/coachLoad.test.ts`).
 */

/** Whether an entitlement row grants Premium at `now`. */
export function entitlementIsActive(row: Pick<Doc<"entitlements">, "expiresAt" | "gracePeriodExpiresAt" | "revokedAt">, now: number): boolean {
  if (row.revokedAt !== undefined) {
    return false;
  }
  return Math.max(row.expiresAt, row.gracePeriodExpiresAt ?? 0) > now;
}

async function ownerEntitlements(ctx: QueryCtx, ownerId: string): Promise<Doc<"entitlements">[]> {
  return await ctx.db
    .query("entitlements")
    .withIndex("by_ownerId", (q) => q.eq("ownerId", ownerId))
    .take(20);
}

/** The owner's Premium state at `now`: active, and until when. */
export async function premiumState(ctx: QueryCtx, ownerId: string, now: number): Promise<{ premium: boolean; expiresAt: number | null; productId: string | null }> {
  const active = (await ownerEntitlements(ctx, ownerId)).filter((row) => entitlementIsActive(row, now));
  if (active.length === 0) {
    return { premium: false, expiresAt: null, productId: null };
  }
  const longest = active.reduce((best, row) =>
    Math.max(row.expiresAt, row.gracePeriodExpiresAt ?? 0) > Math.max(best.expiresAt, best.gracePeriodExpiresAt ?? 0) ? row : best,
  );
  return { premium: true, expiresAt: Math.max(longest.expiresAt, longest.gracePeriodExpiresAt ?? 0), productId: longest.productId };
}
