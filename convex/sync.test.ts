import { convexTest } from "convex-test";
import { describe, expect, test, vi } from "vitest";
import schema from "./schema";
import { api, internal } from "./_generated/api";
import { profileAge } from "./agePolicy";
import { MAX_CHANGES_PER_PUSH, MAX_PAYLOAD_BYTES, type SyncChange } from "./sync";

/**
 * Behavioural coverage of the account-data sync boundary (M3, US-AU01/US-AU03): `sync:push` and
 * `sync:pull`, run in process against an in-memory database by `convex-test`.
 *
 * The load-bearing assertions are ownership (a caller only ever reaches rows keyed by their own
 * verified identity) and idempotency (a replayed upload never duplicates a row), so most tests read
 * the tables back directly instead of trusting a function's return value.
 */

declare const process: { env: Record<string, string | undefined> };

const modules: Record<string, () => Promise<any>> = Object.fromEntries(
  Object.entries({
    ...import.meta.glob("./**/*.ts"),
    ...import.meta.glob("./**/*.js"),
  }).filter(([path]) => !path.endsWith(".d.ts") && !path.endsWith(".test.ts")),
);

const ALICE = { subject: "user_alice", tokenIdentifier: "https://clerk.test|user_alice", issuer: "https://clerk.test" };
const BOB = { subject: "user_bob", tokenIdentifier: "https://clerk.test|user_bob", issuer: "https://clerk.test" };

const LOG_ID = "7C9E6679-7425-40DE-944B-E07FC1F90AE7";

function log(recordId: string, clientUpdatedAt: number, payload = `{"id":"${recordId}"}`): SyncChange {
  return { table: "workoutLog", recordId, clientUpdatedAt, deleted: false, payload, completedAt: 1_790_000_000_000 };
}

function profile(clientUpdatedAt: number, payload = '{"displayName":"Riley"}', focusAreas = ["chest"]): SyncChange {
  return { table: "profile", recordId: "local-user-1", clientUpdatedAt, payload, focusAreas };
}

async function rows(t: ReturnType<typeof convexTest>, table: "workoutLogs" | "profiles" | "users" | "focusAreas" | "outsideActivities" | "sessionPolicies") {
  return await t.run(async (ctx) => await ctx.db.query(table).collect());
}

async function expectRefusal(promise: Promise<unknown>, code: string) {
  await expect(promise).rejects.toSatisfy((error: any) => error?.data?.code === code);
}

describe("ownership: every public account function checks the caller", () => {
  test("an unauthenticated push is refused and writes nothing", async () => {
    const t = convexTest(schema, modules);
    await expectRefusal(t.mutation(api.sync.push, { changes: [log(LOG_ID, 1)] }), "unauthenticated");
    expect(await rows(t, "workoutLogs")).toHaveLength(0);
    expect(await rows(t, "users")).toHaveLength(0);
  });

  test("an unauthenticated pull is refused", async () => {
    const t = convexTest(schema, modules);
    await t.withIdentity(ALICE).mutation(api.sync.push, { changes: [log(LOG_ID, 1)] });
    await expectRefusal(t.query(api.sync.pull, { since: 0 }), "unauthenticated");
  });

  test("an unauthenticated account deletion is refused", async () => {
    const t = convexTest(schema, modules);
    await expectRefusal(t.action(api.accounts.deleteAccount, {}), "unauthenticated");
  });

  test("the deployment's public API is exactly the account and Coach functions", async () => {
    // Each public function needs its own ownership check and a refusal test (here, in
    // `entitlements.test.ts` and in `coach.test.ts`). Every other function - deletion's steps, the
    // Coach's reads and writes, the entitlement updates, the telemetry sink - is internal, and the
    // telemetry routes are HTTP actions that never read an identity.
    const exported = await Promise.all(
      Object.keys(modules)
        .filter((path) => !path.includes("_generated"))
        .map(async (path) => [path, await modules[path]()] as const),
    );
    const publicFunctions = exported.flatMap(([path, module]) =>
      Object.entries(module as Record<string, unknown>)
        .filter(([, value]) => (value as { isPublic?: boolean })?.isPublic === true)
        .map(([name]) => `${path.replace("./", "").replace(".ts", "")}:${name}`),
    );
    expect(publicFunctions.sort()).toEqual([
      "accounts:deleteAccount",
      "coach:history",
      "coach:recordProposalOutcome",
      "coach:send",
      "entitlements:appAccountToken",
      "entitlements:linkTransaction",
      "entitlements:status",
      "sync:pull",
      "sync:push",
    ]);
  });

  test("two users with the same record id never see or overwrite each other's rows", async () => {
    const t = convexTest(schema, modules);
    await t.withIdentity(ALICE).mutation(api.sync.push, { changes: [log(LOG_ID, 10, '{"owner":"alice"}')] });
    // Bob writes the same record id later, with a newer timestamp: it must land on his own row.
    const bobPush = await t.withIdentity(BOB).mutation(api.sync.push, { changes: [log(LOG_ID, 20, '{"owner":"bob"}')] });
    expect(bobPush.results[0].outcome).toBe("applied");

    const stored = await rows(t, "workoutLogs");
    expect(stored).toHaveLength(2);
    expect(stored.find((row) => row.ownerId === ALICE.tokenIdentifier)?.payload).toBe('{"owner":"alice"}');
    expect(stored.find((row) => row.ownerId === BOB.tokenIdentifier)?.payload).toBe('{"owner":"bob"}');

    const alicePull = await t.withIdentity(ALICE).query(api.sync.pull, { since: 0 });
    expect(alicePull.changes).toHaveLength(1);
    expect(alicePull.changes[0]).toMatchObject({ recordId: LOG_ID, payload: '{"owner":"alice"}' });
    const bobPull = await t.withIdentity(BOB).query(api.sync.pull, { since: 0 });
    expect(bobPull.changes.map((change) => (change as any).payload)).toEqual(['{"owner":"bob"}']);
  });

  test("a caller cannot pass an owner: extra arguments are rejected by the validator", async () => {
    const t = convexTest(schema, modules);
    await expect(
      t.withIdentity(BOB).query(api.sync.pull, { since: 0, ownerId: ALICE.tokenIdentifier } as any),
    ).rejects.toThrow();
  });
});

describe("push: idempotent by record id, newest change wins", () => {
  test("a first push creates the account row and the record", async () => {
    const t = convexTest(schema, modules);
    const result = await t.withIdentity(ALICE).mutation(api.sync.push, { changes: [log(LOG_ID, 1)] });
    expect(result.results).toEqual([{ table: "workoutLog", recordId: LOG_ID, outcome: "applied" }]);
    expect(result.serverSeq).toBe(1);
    const [account] = await rows(t, "users");
    expect(account).toMatchObject({ ownerId: ALICE.tokenIdentifier, clerkUserId: ALICE.subject, changeSeq: 1 });
  });

  test("replaying the same push writes nothing new", async () => {
    const t = convexTest(schema, modules);
    const changes = [log(LOG_ID, 5), profile(5)];
    await t.withIdentity(ALICE).mutation(api.sync.push, { changes });
    const replay = await t.withIdentity(ALICE).mutation(api.sync.push, { changes });
    expect(replay.results.map((r) => r.outcome)).toEqual(["unchanged", "unchanged"]);
    expect(await rows(t, "workoutLogs")).toHaveLength(1);
    expect(await rows(t, "profiles")).toHaveLength(1);
    expect(await rows(t, "focusAreas")).toHaveLength(1);
    expect((await rows(t, "users"))[0].changeSeq).toBe(replay.serverSeq);
  });

  test("an older change is stale and leaves the newer row alone", async () => {
    const t = convexTest(schema, modules);
    await t.withIdentity(ALICE).mutation(api.sync.push, { changes: [log(LOG_ID, 20, '{"v":"new"}')] });
    const older = await t.withIdentity(ALICE).mutation(api.sync.push, { changes: [log(LOG_ID, 10, '{"v":"old"}')] });
    expect(older.results[0].outcome).toBe("stale");
    expect((await rows(t, "workoutLogs"))[0].payload).toBe('{"v":"new"}');
  });

  test("a newer change replaces the row in place", async () => {
    const t = convexTest(schema, modules);
    await t.withIdentity(ALICE).mutation(api.sync.push, { changes: [log(LOG_ID, 10, '{"v":1}')] });
    const newer = await t.withIdentity(ALICE).mutation(api.sync.push, { changes: [log(LOG_ID, 11, '{"v":2}')] });
    expect(newer.results[0].outcome).toBe("applied");
    const stored = await rows(t, "workoutLogs");
    expect(stored).toHaveLength(1);
    expect(stored[0]).toMatchObject({ payload: '{"v":2}', serverSeq: 2 });
  });

  test("a deletion leaves a tombstone without a payload", async () => {
    const t = convexTest(schema, modules);
    const activity: SyncChange = { table: "outsideActivity", recordId: "A1", clientUpdatedAt: 1, deleted: false, payload: "{}", date: 100 };
    await t.withIdentity(ALICE).mutation(api.sync.push, { changes: [activity] });
    await t.withIdentity(ALICE).mutation(api.sync.push, {
      changes: [{ table: "outsideActivity", recordId: "A1", clientUpdatedAt: 2, deleted: true }],
    });
    const [stored] = await rows(t, "outsideActivities");
    expect(stored).toMatchObject({ deleted: true, date: 100 });
    expect(stored.payload).toBeUndefined();
    const pulled = await t.withIdentity(ALICE).query(api.sync.pull, { since: 0 });
    expect(pulled.changes).toEqual([{ table: "outsideActivity", recordId: "A1", serverSeq: 2, clientUpdatedAt: 2, deleted: true, date: 100 }]);
  });

  test("an accepted Custom Workout syncs like any other record, owner-scoped and deletable (M4)", async () => {
    const t = convexTest(schema, modules);
    const workout: SyncChange = { table: "customWorkout", recordId: "W1", clientUpdatedAt: 1, deleted: false, payload: '{"title":"Desk Reset"}' };
    expect((await t.withIdentity(ALICE).mutation(api.sync.push, { changes: [workout] })).results[0].outcome).toBe("applied");
    expect((await t.withIdentity(ALICE).mutation(api.sync.push, { changes: [workout] })).results[0].outcome).toBe("unchanged");
    expect((await t.withIdentity(BOB).query(api.sync.pull, { since: 0 })).changes).toEqual([]);
    expect((await t.withIdentity(ALICE).query(api.sync.pull, { since: 0 })).changes).toEqual([
      { table: "customWorkout", recordId: "W1", serverSeq: 1, clientUpdatedAt: 1, deleted: false, payload: '{"title":"Desk Reset"}' },
    ]);
    await t.withIdentity(ALICE).mutation(api.sync.push, { changes: [{ table: "customWorkout", recordId: "W1", clientUpdatedAt: 2, deleted: true }] });
    const stored = await t.run(async (ctx) => await ctx.db.query("customWorkouts").collect());
    expect(stored).toHaveLength(1);
    expect(stored[0]).toMatchObject({ deleted: true, ownerId: ALICE.tokenIdentifier });
    expect(stored[0].payload).toBeUndefined();
    await expectRefusal(
      t.withIdentity(ALICE).mutation(api.sync.push, { changes: [{ table: "customWorkout", recordId: "W2", clientUpdatedAt: 3, deleted: false }] }),
      "invalid_change",
    );
  });

  test("the profile and its Focus Areas are one change per owner", async () => {
    const t = convexTest(schema, modules);
    await t.withIdentity(ALICE).mutation(api.sync.push, { changes: [profile(1, '{"n":1}', ["chest", "abs"])] });
    await t.withIdentity(ALICE).mutation(api.sync.push, { changes: [profile(2, '{"n":1}', ["legs"])] });
    expect(await rows(t, "profiles")).toHaveLength(1);
    expect((await rows(t, "focusAreas"))[0].areas).toEqual(["legs"]);
    const pulled = await t.withIdentity(ALICE).query(api.sync.pull, { since: 0 });
    expect(pulled.changes).toEqual([
      { table: "profile", recordId: "local-user-1", serverSeq: 2, clientUpdatedAt: 2, payload: '{"n":1}', focusAreas: ["legs"] },
    ]);
  });

  test("a session policy is one row per owner", async () => {
    const t = convexTest(schema, modules);
    const policy = (at: number, payload: string): SyncChange => ({ table: "sessionPolicy", recordId: "local-user-1", clientUpdatedAt: at, payload });
    await t.withIdentity(ALICE).mutation(api.sync.push, { changes: [policy(1, '{"version":1}')] });
    await t.withIdentity(ALICE).mutation(api.sync.push, { changes: [policy(2, '{"version":2}')] });
    const stored = await rows(t, "sessionPolicies");
    expect(stored).toHaveLength(1);
    expect(stored[0].payload).toBe('{"version":2}');
  });

  test("malformed changes are refused before anything is written", async () => {
    const t = convexTest(schema, modules);
    const alice = t.withIdentity(ALICE);
    const tooMany = Array.from({ length: MAX_CHANGES_PER_PUSH + 1 }, (_, i) => log(`L${i}`, 1));
    await expectRefusal(alice.mutation(api.sync.push, { changes: tooMany }), "invalid_change");
    await expectRefusal(alice.mutation(api.sync.push, { changes: [log("", 1)] }), "invalid_change");
    await expectRefusal(alice.mutation(api.sync.push, { changes: [log(LOG_ID, -1)] }), "invalid_change");
    await expectRefusal(alice.mutation(api.sync.push, { changes: [log(LOG_ID, 1, "x".repeat(MAX_PAYLOAD_BYTES + 1))] }), "invalid_change");
    await expectRefusal(
      alice.mutation(api.sync.push, { changes: [{ table: "workoutLog", recordId: LOG_ID, clientUpdatedAt: 1, deleted: true, payload: "{}" }] }),
      "invalid_change",
    );
    await expectRefusal(
      alice.mutation(api.sync.push, { changes: [{ table: "workoutLog", recordId: LOG_ID, clientUpdatedAt: 1, deleted: false, payload: "{}" }] }),
      "invalid_change",
    );
    await expectRefusal(
      alice.mutation(api.sync.push, { changes: [log("ok", 1), { table: "workoutLog", recordId: LOG_ID, clientUpdatedAt: 1, deleted: false }] }),
      "invalid_change",
    );
    expect(await rows(t, "workoutLogs")).toHaveLength(0);
    expect(await rows(t, "users")).toHaveLength(0);
  });
});

describe("the change counter: one number per applied change", () => {
  const everyTable = (clientUpdatedAt: number, payload: string, focusAreas: string[]): SyncChange[] => [
    profile(clientUpdatedAt, payload, focusAreas),
    { table: "sessionPolicy", recordId: "local-user-1", clientUpdatedAt, payload },
    log(LOG_ID, clientUpdatedAt, payload),
    { table: "outsideActivity", recordId: "A1", clientUpdatedAt, deleted: false, payload, date: 100 },
    { table: "customWorkout", recordId: "W1", clientUpdatedAt, deleted: false, payload },
  ];

  // Intent: the app skips the download after an upload when the answer's `serverSeq` minus its `applied`
  // outcomes equals the app's own cursor, because then nobody else wrote. An applied change that took no
  // number would hide another device's write, which this device would then skip for good. A number too many
  // would bring the needless download back.
  test("serverSeq rises by exactly the number of applied outcomes, in every table", async () => {
    const t = convexTest(schema, modules);
    const pushes: [name: string, changes: SyncChange[], outcomes: string[]][] = [
      ["a first write", everyTable(10, '{"v":1}', ["chest"]), Array(5).fill("applied")],
      ["a newer write, Focus Areas changed too", everyTable(20, '{"v":2}', ["abs", "legs"]), Array(5).fill("applied")],
      ["Focus Areas changed alone", [profile(20, '{"v":2}', ["chest"])], ["applied"]],
      ["a replay", everyTable(20, '{"v":2}', ["chest"]), Array(5).fill("unchanged")],
      ["an older write", everyTable(5, '{"v":0}', ["legs"]), Array(5).fill("stale")],
      [
        "all three outcomes in one push, with deletions",
        [
          log("L2", 30),
          log(LOG_ID, 20, '{"v":2}'),
          { table: "sessionPolicy", recordId: "local-user-1", clientUpdatedAt: 5, payload: '{"v":0}' },
          { table: "outsideActivity", recordId: "A1", clientUpdatedAt: 30, deleted: true },
          { table: "customWorkout", recordId: "W1", clientUpdatedAt: 30, deleted: true },
        ],
        ["applied", "unchanged", "stale", "applied", "applied"],
      ],
    ];
    let expected = 0;
    for (const [name, changes, outcomes] of pushes) {
      const answer = await t.withIdentity(ALICE).mutation(api.sync.push, { changes });
      expect(answer.results.map((result) => result.outcome), name).toEqual(outcomes);
      expected += outcomes.filter((outcome) => outcome === "applied").length;
      expect(answer.serverSeq, name).toBe(expected);
    }
  });
});

describe("pull: an ordered cursor over the owner's changes", () => {
  test("pages through every change exactly once, oldest first", async () => {
    const t = convexTest(schema, modules);
    const alice = t.withIdentity(ALICE);
    await alice.mutation(api.sync.push, { changes: [profile(1)] });
    await alice.mutation(api.sync.push, { changes: Array.from({ length: 6 }, (_, i) => log(`L${i}`, 2)) });
    await alice.mutation(api.sync.push, { changes: [{ table: "sessionPolicy", recordId: "local-user-1", clientUpdatedAt: 3, payload: "{}" }] });

    const seen: string[] = [];
    let since = 0;
    let pages = 0;
    for (;;) {
      const page = await alice.query(api.sync.pull, { since, limit: 3 });
      seen.push(...page.changes.map((change) => `${change.table}:${change.recordId}`));
      expect(page.changes.every((change) => change.serverSeq > since)).toBe(true);
      since = page.cursor;
      pages += 1;
      if (!page.hasMore) break;
    }
    expect(pages).toBe(3);
    expect(seen).toEqual([
      "profile:local-user-1",
      "workoutLog:L0",
      "workoutLog:L1",
      "workoutLog:L2",
      "workoutLog:L3",
      "workoutLog:L4",
      "workoutLog:L5",
      "sessionPolicy:local-user-1",
    ]);
    const after = await alice.query(api.sync.pull, { since });
    expect(after).toEqual({ changes: [], cursor: since, hasMore: false });
  });

  // Source: the maintainer's ask to cut database reads that nothing uses; most pulls find nothing new.
  test("a pull with nothing new looks up only the account row", async () => {
    const alice = convexTest(schema, modules).withIdentity(ALICE);
    await alice.mutation(api.sync.push, { changes: [profile(1), log(LOG_ID, 1)] });
    const { answer, lookups } = await alice.run(async (ctx) => {
      const before = (await ctx.meta.getTransactionMetrics()).databaseQueries.used;
      const answer = await ctx.runQuery(api.sync.pull, { since: 2 });
      return { answer, lookups: (await ctx.meta.getTransactionMetrics()).databaseQueries.used - before };
    });
    expect(answer).toEqual({ changes: [], cursor: 2, hasMore: false });
    expect(lookups).toBe(1);
  });

  // Source: ADR-0016, every change reaches the owner's other devices.
  test("every kind of change reaches a device that was up to date, after a Coach turn too", async () => {
    const alice = convexTest(schema, modules).withIdentity(ALICE);
    let since = 0;
    const expectArrival = async (change: SyncChange) => {
      expect((await alice.query(api.sync.pull, { since })).changes).toEqual([]);
      await alice.mutation(api.sync.push, { changes: [change] });
      const page = await alice.query(api.sync.pull, { since });
      expect(page.changes).toHaveLength(1);
      expect(page.changes[0]).toMatchObject(change);
      since = page.cursor;
    };
    await expectArrival(profile(1));
    await expectArrival(profile(2, undefined, ["legs"]));
    await expectArrival({ table: "sessionPolicy", recordId: "local-user-1", clientUpdatedAt: 1, payload: "{}" });
    await expectArrival(log(LOG_ID, 1));
    await expectArrival({ table: "workoutLog", recordId: LOG_ID, clientUpdatedAt: 2, deleted: true });
    await expectArrival({ table: "outsideActivity", recordId: "A1", clientUpdatedAt: 1, deleted: false, payload: "{}", date: 100 });
    await expectArrival({ table: "customWorkout", recordId: "W1", clientUpdatedAt: 1, deleted: false, payload: "{}" });

    // The turn takes the next two numbers for rows no pull returns.
    await alice.mutation(internal.coach.recordTurn, {
      ownerId: ALICE.tokenIdentifier,
      clerkUserId: ALICE.subject,
      clientMessageId: "turn-1",
      message: "Can I train legs today?",
      reply: "Yes.",
      proposals: "[]",
      day: "2026-12-25",
    });
    await expectArrival(log("L2", 3));
  });

  test("a caller with no account yet pulls nothing", async () => {
    const t = convexTest(schema, modules);
    expect(await t.withIdentity(ALICE).query(api.sync.pull, { since: 0 })).toEqual({ changes: [], cursor: 0, hasMore: false });
  });

  test("an account being deleted is neither pulled from nor pushed to", async () => {
    const t = convexTest(schema, modules);
    await t.withIdentity(ALICE).mutation(api.sync.push, { changes: [log(LOG_ID, 1)] });
    await t.run(async (ctx) => {
      const account = (await ctx.db.query("users").collect())[0];
      await ctx.db.patch(account._id, { deletionStartedAt: 1 });
    });
    await expectRefusal(t.withIdentity(ALICE).query(api.sync.pull, { since: 0 }), "account_deleting");
    // A device with nothing new to pull is refused too.
    await expectRefusal(t.withIdentity(ALICE).query(api.sync.pull, { since: 1 }), "account_deleting");
    await expectRefusal(t.withIdentity(ALICE).mutation(api.sync.push, { changes: [log("L2", 2)] }), "account_deleting");
    expect(await rows(t, "workoutLogs")).toHaveLength(1);
  });
});

describe("accounts are for people 16 and over (ADR-0026)", () => {
  const aged = (age: unknown, extra: Record<string, unknown> = {}) =>
    JSON.stringify({ displayName: "Riley", profile: { age, sex: "female" }, ...extra });

  /** The stored profile as an account from before the age rule holds it. */
  async function storedProfile(t: ReturnType<typeof convexTest>, payload: string) {
    await t.withIdentity(ALICE).mutation(api.sync.push, { changes: [profile(1, aged(34))] });
    await t.run(async (ctx) => {
      const row = (await ctx.db.query("profiles").collect())[0];
      await ctx.db.patch(row._id, { payload });
    });
  }

  for (const age of [12, 13, 15]) {
    test(`a new account's profile recording ${age} is refused and nothing is stored, not even the rest of the push`, async () => {
      const t = convexTest(schema, modules);
      await expectRefusal(t.withIdentity(ALICE).mutation(api.sync.push, { changes: [log(LOG_ID, 1), profile(1, aged(age))] }), "age_restricted");
      for (const table of ["users", "profiles", "focusAreas", "workoutLogs"] as const) {
        expect(await rows(t, table)).toHaveLength(0);
      }
    });

    test(`an account already recorded as ${age} may not write anything, may read, and may still be deleted`, async () => {
      const t = convexTest(schema, modules);
      await storedProfile(t, aged(age));
      const alice = t.withIdentity(ALICE);
      await expectRefusal(alice.mutation(api.sync.push, { changes: [log(LOG_ID, 2)] }), "age_restricted");
      await expectRefusal(alice.mutation(api.entitlements.appAccountToken, {}), "age_restricted");
      expect((await alice.query(api.sync.pull, { since: 0 })).changes).toHaveLength(1);

      vi.useFakeTimers();
      process.env.CLERK_SECRET_KEY = "sk_test_placeholder";
      vi.stubGlobal("fetch", vi.fn(async () => new Response(null, { status: 200 })));
      expect(await alice.action(api.accounts.deleteAccount, {})).toEqual({
        deleted: true,
        clerkUserDeleted: true,
        appleAccessEnded: false,
      });
      expect(await rows(t, "profiles")).toHaveLength(0);
      vi.unstubAllGlobals();
      vi.useRealTimers();
      delete process.env.CLERK_SECRET_KEY;
    });
  }

  test("a raised age does not reopen an account recorded as under 16", async () => {
    const t = convexTest(schema, modules);
    await storedProfile(t, aged(15));
    await expectRefusal(t.withIdentity(ALICE).mutation(api.sync.push, { changes: [profile(99, aged(30))] }), "age_restricted");
  });

  test("a lowered age is refused and the stored profile is kept", async () => {
    const t = convexTest(schema, modules);
    await t.withIdentity(ALICE).mutation(api.sync.push, { changes: [profile(1, aged(34))] });
    await expectRefusal(t.withIdentity(ALICE).mutation(api.sync.push, { changes: [profile(2, aged(15))] }), "age_restricted");
    expect((await rows(t, "profiles"))[0]).toMatchObject({ payload: aged(34) });
  });

  test("16, 17, 18 and an unknown age may write", async () => {
    for (const payload of [aged(16), aged(17), aged(18), aged(undefined), aged("15"), aged(0), "not json", '{"displayName":"Riley"}']) {
      const t = convexTest(schema, modules);
      const result = await t.withIdentity(ALICE).mutation(api.sync.push, { changes: [profile(1, payload), log(LOG_ID, 1)] });
      expect(result.results.map((change: { outcome: string }) => change.outcome)).toEqual(["applied", "applied"]);
    }
  });
});

describe("a recorded age grows with the years since it was given", () => {
  const given = Date.UTC(2026, 5, 1);
  const age = (recorded: unknown, now: number, extra: Record<string, unknown> = {}, profileExtra: Record<string, unknown> = {}) =>
    profileAge({ createdAt: given, profile: { age: recorded, ...profileExtra }, ...extra }, now);

  test("never early, and only by full years", () => {
    expect(age(15, given)).toBe(15);
    expect(age(15, given + 365 * 86_400_000)).toBe(15);
    expect(age(15, given + 366 * 86_400_000)).toBe(16);
    expect(age(15, given + 3 * 366 * 86_400_000)).toBe(18);
  });

  test("from when the age was given, when that is later than the profile", () => {
    const later = given + 2 * 366 * 86_400_000;
    expect(age(17, later, {}, { ageRecordedAt: later })).toBe(17);
  });

  test("never from a date before Rep Today, in the future, or missing", () => {
    const now = given + 10 * 366 * 86_400_000;
    for (const createdAt of [0, Date.UTC(2025, 11, 31), now + 1, undefined, "2026"]) {
      expect(age(15, now, { createdAt })).toBe(15);
    }
  });

  test("an age that is missing or implausible is unknown", () => {
    for (const recorded of [undefined, null, "15", 0, -1, 121, Number.NaN]) {
      expect(age(recorded, given)).toBeNull();
    }
    expect(profileAge(null, given)).toBeNull();
    expect(profileAge({ profile: null }, given)).toBeNull();
  });
});
