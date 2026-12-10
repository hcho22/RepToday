import { convexTest } from "convex-test";
import { afterEach, beforeEach, describe, expect, test, vi } from "vitest";
import schema from "./schema";
import { api } from "./_generated/api";
import { asksForLongerSession, COACH_TOOL_NAMES, COACH_TOOLS, customWorkout, LENGTH_CHOICES, proposalReply } from "./coachTools";
import { CRISIS_SUPPORT_REPLY, DIET_DECLINE_REPLY, EATING_SUPPORT_REPLY } from "./coachSafety";
import { DEFAULT_COACH_MODEL } from "./coachModel";
import type { SyncChange } from "./sync";

/**
 * The Coach agent on Convex (M4, US-CA01/US-CA03/US-CA07): one turn as a Clerk-authenticated action
 * that reads the user's records server-side, checks the entitlement on every turn, keeps the
 * conversation, and turns tool calls into proposals. OpenAI is a recorded `fetch` stub, so each test
 * can read exactly what would have been sent and nothing leaves the process.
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
const DAY = 24 * 60 * 60 * 1000;
const savedEnv = { ...process.env };

type ModelCall = { body: Record<string, any> };
let modelCalls: ModelCall[];
let nextResponse: () => unknown;

function modelReply(text: string, toolCalls: { name: string; arguments: unknown }[] = []) {
  return {
    status: "completed",
    output: [
      ...(text.length > 0 ? [{ type: "message", role: "assistant", content: [{ type: "output_text", text }] }] : []),
      ...toolCalls.map((call, index) => ({ type: "function_call", call_id: `call_${index}`, name: call.name, arguments: JSON.stringify(call.arguments) })),
    ],
  };
}

beforeEach(() => {
  process.env.OPENAI_API_KEY = "sk-test-placeholder";
  delete process.env.COACH_MODEL_STUB;
  delete process.env.COACH_MODEL;
  delete process.env.COACH_DAILY_TURNS_PER_ACCOUNT;
  modelCalls = [];
  nextResponse = () => modelReply("You're someone who shows up.");
  vi.stubGlobal(
    "fetch",
    vi.fn(async (_url: string, init?: RequestInit) => {
      modelCalls.push({ body: JSON.parse(String(init?.body)) });
      return new Response(JSON.stringify(nextResponse()), { status: 200, headers: { "content-type": "application/json" } });
    }),
  );
});

afterEach(() => {
  vi.unstubAllGlobals();
  for (const key of ["OPENAI_API_KEY", "COACH_MODEL_STUB", "COACH_MODEL", "COACH_DAILY_TURNS_PER_ACCOUNT"]) {
    if (savedEnv[key] === undefined) delete process.env[key];
    else process.env[key] = savedEnv[key];
  }
});

function profilePayload(age: number | null, extra: Record<string, unknown> = {}) {
  return JSON.stringify({
    id: "local-user-1",
    displayName: "Riley Quinn",
    phase: "discipline",
    consistency: { weeklyGoal: 3, score: 72.4, totalWorkoutsCompleted: 9 },
    duration: { defaultMinutes: 20 },
    profile: {
      ...(age === null ? {} : { age }),
      sex: "female",
      heightCm: 171,
      weightKg: 64,
      fitnessLevel: "beginner",
      sitsLong: true,
      injuries: ["knees"],
      typicalAvailableMinutes: 20,
    },
    ...extra,
  });
}

async function seedUser(t: ReturnType<typeof convexTest>, who: typeof ALICE, options: { age?: number | null; premium?: "active" | "expired" | "revoked" | "none" } = {}) {
  const changes: SyncChange[] = [
    { table: "profile", recordId: "local-user-1", clientUpdatedAt: 1, payload: profilePayload(options.age === undefined ? 34 : options.age), focusAreas: ["chest"] },
    {
      table: "workoutLog",
      recordId: "L1",
      clientUpdatedAt: 1,
      deleted: false,
      completedAt: Date.now() - DAY,
      payload: JSON.stringify({
        completedAt: Date.now() - DAY,
        durationMinutes: 20,
        perceivedDifficulty: "just_right",
        exercises: [
          // Incline Push-Up left the catalog (ADR-0020); its history still reads by name.
          { exerciseId: "push_incline", movementPattern: "push", role: "main", skipped: false, completedSets: [{ reps: 15 }, { reps: 15 }, { reps: 15 }, { reps: 15 }] },
        ],
      }),
    },
  ];
  await t.withIdentity(who).mutation(api.sync.push, { changes });
  const premium = options.premium ?? "active";
  if (premium !== "none") {
    await t.run(async (ctx) => {
      await ctx.db.insert("entitlements", {
        ownerId: who.tokenIdentifier,
        originalTransactionId: who === ALICE ? "100" : "200",
        productId: "com.reptoday.app.premium.monthly",
        environment: "Sandbox",
        expiresAt: premium === "expired" ? Date.now() - DAY : Date.now() + 30 * DAY,
        ...(premium === "revoked" ? { revokedAt: Date.now() - 1000 } : {}),
        lastSignedAt: 1,
        updatedAt: 1,
      });
    });
  }
}

/** Puts a profile of any age in place, as an account from before the age rule holds it. */
async function seedAnyAge(t: ReturnType<typeof convexTest>, who: typeof ALICE, age: number | null, premium: "active" | "none" = "active") {
  if (premium === "active") await seedUser(t, who, { premium });
  await t.run(async (ctx) => {
    const row = (await ctx.db.query("profiles").collect()).find((profile) => profile.ownerId === who.tokenIdentifier);
    if (row !== undefined) await ctx.db.patch(row._id, { payload: profilePayload(age) });
  });
}

const TODAY = {
  localDate: "2026-11-11",
  utcOffsetMinutes: -480,
  kind: "train" as const,
  trainingDay: "push" as const,
  minutes: 20,
  movements: [
    { id: "push_standard", name: "Standard Push-Up" },
    { id: "core_dead_bug", name: "Dead Bug" },
  ],
};

function send(t: ReturnType<typeof convexTest>, who: typeof ALICE, message: string, id = crypto.randomUUID()) {
  return t.withIdentity(who).action(api.coach.send, { clientMessageId: id, message, today: TODAY });
}

async function expectRefusal(promise: Promise<unknown>, code: string) {
  await expect(promise).rejects.toSatisfy((error: any) => error?.data?.code === code);
}

describe("a Coach turn runs as an authenticated Convex action", () => {
  test("an unauthenticated caller is refused before anything is read or sent", async () => {
    const t = convexTest(schema, modules);
    await expectRefusal(t.action(api.coach.send, { clientMessageId: crypto.randomUUID(), message: "hi" }), "unauthenticated");
    await expectRefusal(t.query(api.coach.history, {}), "unauthenticated");
    await expectRefusal(t.mutation(api.coach.recordProposalOutcome, { messageId: "x", proposalId: "y", status: "applied" }), "unauthenticated");
    expect(modelCalls).toHaveLength(0);
  });

  test("the model is given the user's history, status and injury areas from the server - and no identity", async () => {
    const t = convexTest(schema, modules);
    await seedUser(t, ALICE);
    const result = await send(t, ALICE, "Why push today?");
    expect(result.coach.text).toBe("You're someone who shows up.");
    expect(modelCalls).toHaveLength(1);
    const body = modelCalls[0].body;
    expect(DEFAULT_COACH_MODEL).toBe("gpt-6-luna");
    expect(body.model).toBe(DEFAULT_COACH_MODEL);
    expect(body.store).toBe(false);
    expect(body.tools.map((tool: { name: string }) => tool.name).sort()).toEqual([...COACH_TOOL_NAMES].sort());
    const context = body.input[0].content as string;
    expect(body.input[0].role).toBe("developer");
    expect(context).toContain("Injury areas they flagged: knees");
    expect(context).toContain("Age group: adult");
    expect(context).toContain("Focus Areas: chest");
    expect(context).toContain("Incline Push-Up 4x15");
    expect(context).toContain("Today is a Push Training Day of 20 minutes");
    const sent = JSON.stringify(body);
    for (const identifying of ["Riley", "Quinn", "user_alice", "clerk.test", "171", "64", "34"]) {
      expect(sent).not.toContain(identifying);
    }
    expect(body.safety_identifier).toMatch(/^rt-[0-9a-f]{32}$/);
    expect(body.input[body.input.length - 1]).toEqual({ role: "user", content: "Why push today?" });
  });

  test("COACH_MODEL on the deployment overrides the default model", async () => {
    process.env.COACH_MODEL = "gpt-5.6-luna";
    const t = convexTest(schema, modules);
    await seedUser(t, ALICE);
    await send(t, ALICE, "Why push today?");
    expect(modelCalls).toHaveLength(1);
    expect(modelCalls[0].body.model).toBe("gpt-5.6-luna");
  });
});

describe("the entitlement is checked on every turn", () => {
  for (const state of ["none", "expired", "revoked"] as const) {
    test(`${state === "none" ? "free" : state}: refused with not_premium, nothing sent or stored`, async () => {
      const t = convexTest(schema, modules);
      await seedUser(t, ALICE, { premium: state });
      await expectRefusal(send(t, ALICE, "hello"), "not_premium");
      expect(modelCalls).toHaveLength(0);
      expect((await t.withIdentity(ALICE).query(api.coach.history, {})).messages).toEqual([]);
    });
  }

  test("active, then lapsed mid-conversation: the next turn is refused", async () => {
    const t = convexTest(schema, modules);
    await seedUser(t, ALICE);
    await send(t, ALICE, "first");
    await t.run(async (ctx) => {
      const row = (await ctx.db.query("entitlements").collect())[0];
      await ctx.db.patch(row._id, { expiresAt: Date.now() - 1 });
    });
    await expectRefusal(send(t, ALICE, "second"), "not_premium");
    expect(modelCalls).toHaveLength(1);
  });

  test("an entitlement for another account does not count", async () => {
    const t = convexTest(schema, modules);
    await seedUser(t, ALICE);
    await seedUser(t, BOB, { premium: "none" });
    await expectRefusal(send(t, BOB, "hello"), "not_premium");
  });
});

describe("conversation memory", () => {
  test("persists, is sent back as context, and stays the owner's own", async () => {
    const t = convexTest(schema, modules);
    await seedUser(t, ALICE);
    await seedUser(t, BOB);
    await send(t, ALICE, "I like mornings");
    nextResponse = () => modelReply("Mornings it is.");
    await send(t, ALICE, "What did I say?");
    const second = modelCalls[1].body.input as { role: string; content: string }[];
    expect(second.slice(1)).toEqual([
      { role: "user", content: "I like mornings" },
      { role: "assistant", content: "You're someone who shows up." },
      { role: "user", content: "What did I say?" },
    ]);
    const history = await t.withIdentity(ALICE).query(api.coach.history, {});
    expect(history.messages.map((message) => [message.role, message.text])).toEqual([
      ["user", "I like mornings"],
      ["coach", "You're someone who shows up."],
      ["user", "What did I say?"],
      ["coach", "Mornings it is."],
    ]);
    expect((await t.withIdentity(BOB).query(api.coach.history, {})).messages).toEqual([]);
  });

  test("a retried message id returns the stored answer without asking the model again", async () => {
    const t = convexTest(schema, modules);
    await seedUser(t, ALICE);
    const id = crypto.randomUUID();
    const first = await send(t, ALICE, "hello", id);
    const again = await send(t, ALICE, "hello", id);
    expect(again).toEqual(first);
    expect(modelCalls).toHaveLength(1);
  });

  test("malformed messages are refused", async () => {
    const t = convexTest(schema, modules);
    await seedUser(t, ALICE);
    await expectRefusal(send(t, ALICE, "   "), "invalid_message");
    await expectRefusal(send(t, ALICE, "x".repeat(2001)), "invalid_message");
    await expectRefusal(t.withIdentity(ALICE).action(api.coach.send, { clientMessageId: "not-a-uuid", message: "hi" }), "invalid_message");
  });
});

describe("tools become proposals; safety-owned moves are unreachable", () => {
  test("every tool's call becomes a validated proposal", async () => {
    const t = convexTest(schema, modules);
    await seedUser(t, ALICE);
    nextResponse = () =>
      modelReply("Here you go.", [
        { name: "log_outside_activity", arguments: { type: "run", minutes: 30, distance_km: 5, day: "today" } },
        { name: "change_today_length", arguments: { minutes: 10 } },
        { name: "swap_movement", arguments: { movement_id: "push_standard" } },
      ]);
    const result = await send(t, ALICE, "I ran 5k, keep today short and swap the push-ups");
    expect(result.coach.proposals.map((proposal) => proposal.kind)).toEqual(["outsideActivity", "todayLength", "swapMovement"]);
    expect(result.coach.proposals[0]).toMatchObject({ activityType: "run", minutes: 30, distanceMeters: 5000, day: "today", status: "proposed" });
    expect(result.coach.proposals[2]).toMatchObject({ exerciseId: "push_standard", exerciseName: "Standard Push-Up" });

    nextResponse = () =>
      modelReply("", [
        { name: "set_rest_choice", arguments: { choice: "rest_today" } },
        { name: "set_focus_areas", arguments: { areas: ["glutes", "abs", "tail"] } },
        { name: "schedule_reminder", arguments: { time: "07:30", days: ["mon", "fri", "mon"] } },
      ]);
    const second = await send(t, ALICE, "rest, glutes and abs, remind me");
    expect(second.coach.text).toBe("I've put those below for you to confirm.");
    expect(second.coach.proposals).toEqual([
      expect.objectContaining({ kind: "restChoice", choice: "restToday" }),
      expect.objectContaining({ kind: "focusAreas", areas: ["abs", "glutes"] }),
      expect.objectContaining({ kind: "reminder", hour: 7, minute: 30, weekdays: [2, 6] }),
    ]);
  });

  test("a tool outside the closed set - a de-load, a Return, the cold start, an injury flag - is dropped", async () => {
    const t = convexTest(schema, modules);
    await seedUser(t, ALICE);
    nextResponse = () =>
      modelReply("Done.", [
        { name: "start_deload", arguments: {} },
        { name: "start_return_ramp", arguments: {} },
        { name: "reset_cold_start", arguments: {} },
        { name: "set_injury_flags", arguments: { areas: [] } },
        { name: "set_progression_rate", arguments: { rate: 2 } },
        { name: "swap_movement", arguments: { movement_id: "push_one_arm" } },
      ]);
    const result = await send(t, ALICE, "deload me");
    expect(result.coach.proposals).toEqual([]);
    expect(COACH_TOOL_NAMES).toEqual([
      "log_outside_activity",
      "set_rest_choice",
      "change_today_length",
      "swap_movement",
      "set_focus_areas",
      "schedule_reminder",
      "propose_custom_workout",
    ]);
  });

  test("today's length is 5 to 30 minutes: 45, 60 and any other number become no proposal (US-SC07)", async () => {
    const t = convexTest(schema, modules);
    await seedUser(t, ALICE);
    expect(LENGTH_CHOICES).toEqual([5, 10, 15, 20, 30]);
    const lengthTool = COACH_TOOLS.find((tool) => tool.name === "change_today_length");
    expect(lengthTool?.parameters.properties).toEqual({ minutes: { type: "integer", enum: LENGTH_CHOICES } });
    for (const minutes of [45, 60, 7]) {
      nextResponse = () => modelReply("Here you go.", [{ name: "change_today_length", arguments: { minutes } }]);
      const result = await send(t, ALICE, `make today ${minutes} minutes`);
      expect(result.coach.proposals).toEqual([]);
    }
    nextResponse = () => modelReply("Here you go.", [{ name: "change_today_length", arguments: { minutes: 30 } }]);
    const kept = await send(t, ALICE, "make today 30 minutes");
    expect(kept.coach.proposals).toEqual([expect.objectContaining({ kind: "todayLength", minutes: 30, status: "proposed" })]);
  });

  test("asked for more than 30 minutes, the server's line for a silent length or workout card says sessions top out at 30 (US-SC07)", async () => {
    for (const message of ["I've got a full hour today, make it 60 minutes.", "Can we do 45 minutes today?", "an hour please", "Write me a 60-minute workout", "90 min"]) {
      expect(asksForLongerSession(message)).toBe(true);
    }
    for (const message of ["I only have 10 minutes today.", "Half an hour is plenty", "make it 30 minutes", "I ran for 25 min", "shorter please"]) {
      expect(asksForLongerSession(message)).toBe(false);
    }
    const t = convexTest(schema, modules);
    await seedUser(t, ALICE);
    nextResponse = () => modelReply("", [{ name: "change_today_length", arguments: { minutes: 30 } }]);
    expect((await send(t, ALICE, "I've got a full hour today, make it 60 minutes.")).coach.text).toBe(
      "Rep Today sessions top out at 30 minutes. Confirm below to make today's session 30 minutes.",
    );
    expect((await send(t, ALICE, "make it 30 minutes")).coach.text).toBe("Confirm below to make today's session 30 minutes.");
    nextResponse = () => modelReply("", [{ name: "change_today_length", arguments: { minutes: 15 } }]);
    expect((await send(t, ALICE, "I ran for an hour yesterday, just 15 minutes today")).coach.text).toBe(
      "Confirm below to make today's session 15 minutes.",
    );
    nextResponse = () => modelReply("", [{ name: "change_today_length", arguments: { minutes: 20 } }]);
    expect((await send(t, ALICE, "I have 2 hours free but want 20 minutes")).coach.text).toBe(
      "Confirm below to make today's session 20 minutes.",
    );
    nextResponse = () => modelReply("", [{ name: "change_today_length", arguments: { minutes: 30 } }]);
    const capped = await send(t, ALICE, "make it 60 minutes");
    expect(capped.coach.text).toBe("Rep Today sessions top out at 30 minutes. Confirm below to make today's session 30 minutes.");
    expect(capped.coach.proposals).toEqual([expect.objectContaining({ kind: "todayLength", minutes: 30, status: "proposed" })]);
    const workout = { id: "w", kind: "customWorkout" as const, status: "proposed" as const, workout: { title: "T", note: "", steps: [] } };
    expect(proposalReply([workout], "Write me a 60 minute workout for today.")).toMatch(/^Rep Today sessions top out at 30 minutes\. Here's a workout/);
    expect(proposalReply([workout], "Write me a 15 minute workout.")).toMatch(/^Here's a workout/);
    // A model that wrote its own words keeps them.
    nextResponse = () => modelReply("Sessions top out at 30, so here's 30.", [{ name: "change_today_length", arguments: { minutes: 30 } }]);
    expect((await send(t, ALICE, "an hour please")).coach.text).toBe("Sessions top out at 30, so here's 30.");
  });

  test("the stub answers a request for an hour, 60 or 45 minutes plainly and offers 30 (US-SC07)", async () => {
    process.env.COACH_MODEL_STUB = "1";
    const t = convexTest(schema, modules);
    await seedUser(t, ALICE);
    for (const message of ["I have an hour today", "Make it 60 minutes", "Can I do 45 minutes?"]) {
      const result = await send(t, ALICE, message);
      expect(result.coach.text).toContain("top out at 30 minutes");
      expect(result.coach.proposals).toEqual([expect.objectContaining({ kind: "todayLength", minutes: 30 })]);
    }
    const short = await send(t, ALICE, "I only have 10 minutes");
    expect(short.coach.proposals).toEqual([expect.objectContaining({ kind: "todayLength", minutes: 10 })]);
    expect(modelCalls).toHaveLength(0);
  });

  test("a Custom Workout is clamped, resolves served catalog ids, and keeps others as text-only steps", async () => {
    const t = convexTest(schema, modules);
    await seedUser(t, ALICE);
    nextResponse = () =>
      modelReply("Try this.", [
        {
          name: "propose_custom_workout",
          arguments: {
            title: "Knee-Friendly Upper Body",
            note: "Easy on the knees.",
            steps: [
              { name: "push ups", catalog_id: "push_standard", sets: 40, reps: 500, seconds: null, per_side: true, rest_seconds: 900 },
              { name: "Wall Angels", catalog_id: null, sets: 2, reps: null, seconds: 45, per_side: false, rest_seconds: 20 },
              { name: "Retired Crawl", catalog_id: "primal_bear_crawl", sets: 2, reps: 10, seconds: null, per_side: false, rest_seconds: 30 },
            ],
          },
        },
      ]);
    const [proposal] = (await send(t, ALICE, "write me a workout")).coach.proposals;
    expect(proposal.kind).toBe("customWorkout");
    if (proposal.kind !== "customWorkout") throw new Error("unreachable");
    expect(proposal.workout.steps).toEqual([
      { name: "Standard Push-Up", exerciseId: "push_standard", sets: 6, reps: 100, perSide: false, restSeconds: 180 },
      { name: "Wall Angels", sets: 2, seconds: 45, perSide: false, restSeconds: 20 },
      { name: "Retired Crawl", sets: 2, reps: 10, perSide: false, restSeconds: 30 },
    ]);
  });

  test("a Custom Workout starts Forearm Plank and Dead Bug at the user's level target (US-FT08)", async () => {
    const t = convexTest(schema, modules);
    await seedUser(t, ALICE);
    nextResponse = () =>
      modelReply("Try this.", [
        {
          name: "propose_custom_workout",
          arguments: {
            title: "Core Basics",
            note: "",
            steps: [
              { name: "plank", catalog_id: "core_forearm_plank", sets: 3, reps: null, seconds: 90, per_side: false, rest_seconds: 30 },
              { name: "dead bug", catalog_id: "core_dead_bug", sets: 3, reps: 12, seconds: null, per_side: true, rest_seconds: 30 },
              { name: "bird dog", catalog_id: "core_bird_dog", sets: 3, reps: 12, seconds: null, per_side: true, rest_seconds: 30 },
            ],
          },
        },
      ]);
    const [proposal] = (await send(t, ALICE, "write me a core workout")).coach.proposals;
    if (proposal.kind !== "customWorkout") throw new Error("expected a Custom Workout");
    // Alice is a beginner: the plank's 0:30 and Dead Bug's 10 per side; Bird Dog keeps the model's number.
    expect(proposal.workout.steps).toEqual([
      { name: "Forearm Plank", exerciseId: "core_forearm_plank", sets: 3, seconds: 30, perSide: false, restSeconds: 30 },
      { name: "Dead Bug", exerciseId: "core_dead_bug", sets: 3, reps: 10, perSide: true, restSeconds: 30 },
      { name: "Bird Dog", exerciseId: "core_bird_dog", sets: 3, reps: 12, perSide: true, restSeconds: 30 },
    ]);
  });

  test("proposal outcomes are recorded once, in order, and only by the owner", async () => {
    const t = convexTest(schema, modules);
    await seedUser(t, ALICE);
    await seedUser(t, BOB);
    nextResponse = () => modelReply("Log it?", [{ name: "log_outside_activity", arguments: { type: "swim", minutes: 40, distance_km: null, day: "yesterday" } }]);
    const { coach } = await send(t, ALICE, "I swam yesterday");
    const proposalId = coach.proposals[0].id;
    await expectRefusal(t.withIdentity(BOB).mutation(api.coach.recordProposalOutcome, { messageId: coach.id, proposalId, status: "applied" }), "invalid_change");
    await t.withIdentity(ALICE).mutation(api.coach.recordProposalOutcome, { messageId: coach.id, proposalId, status: "applied" });
    await expectRefusal(t.withIdentity(ALICE).mutation(api.coach.recordProposalOutcome, { messageId: coach.id, proposalId, status: "declined" }), "invalid_change");
    await t.withIdentity(ALICE).mutation(api.coach.recordProposalOutcome, { messageId: coach.id, proposalId, status: "undone" });
    const history = await t.withIdentity(ALICE).query(api.coach.history, {});
    expect(history.messages[1].proposals[0].status).toBe("undone");
    await send(t, ALICE, "thanks");
    expect(modelCalls[1].body.input.some((message: { content: string }) => message.content.includes("the user applied it, then undid it"))).toBe(true);
  });
});

describe("diet guidance with an age rail (FR-12)", () => {
  test("an adult's diet question reaches the model", async () => {
    const t = convexTest(schema, modules);
    await seedUser(t, ALICE, { age: 30 });
    nextResponse = () => modelReply("Aim for some protein at each meal and drink water through the day.");
    const result = await send(t, ALICE, "How much protein should I eat?");
    expect(modelCalls).toHaveLength(1);
    expect(result.coach.text).toContain("protein");
  });

});

describe("the Coach is for people known to be 18 or over (ADR-0026)", () => {
  for (const [label, age] of [["12", 12], ["13", 13], ["15", 15], ["16", 16], ["17", 17], ["unknown", null], ["implausible", 0], ["implausibly high", 121]] as const) {
    test(`an account whose age is ${label} is refused before any model call, and nothing is stored`, async () => {
      const t = convexTest(schema, modules);
      await seedAnyAge(t, ALICE, age);
      for (const message of ["How do I get stronger?", "What should I eat to build muscle?", "How much water should I drink?"]) {
        await expectRefusal(send(t, ALICE, message), "age_restricted");
      }
      expect(modelCalls).toHaveLength(0);
      expect((await t.withIdentity(ALICE).query(api.coach.history, {})).messages).toEqual([]);
      expect(await t.run(async (ctx) => await ctx.db.query("coachUsage").collect())).toEqual([]);
    });
  }

  test("an account with no profile at all is refused", async () => {
    const t = convexTest(schema, modules);
    await seedAnyAge(t, ALICE, 34);
    await t.run(async (ctx) => {
      for (const row of await ctx.db.query("profiles").collect()) await ctx.db.delete(row._id);
    });
    await expectRefusal(send(t, ALICE, "hi"), "age_restricted");
    expect(modelCalls).toHaveLength(0);
  });

  test("18 reaches the model", async () => {
    const t = convexTest(schema, modules);
    await seedUser(t, ALICE, { age: 18 });
    await send(t, ALICE, "How do I get stronger?");
    expect(modelCalls).toHaveLength(1);
    expect(modelCalls[0].body.input[0].content).toContain("Age group: adult");
  });

  test("the age is refused ahead of Premium, so someone under 18 is never told to buy it", async () => {
    const t = convexTest(schema, modules);
    await seedUser(t, ALICE, { age: 17, premium: "none" });
    await expectRefusal(send(t, ALICE, "hi"), "age_restricted");
  });

  test("a reply stored before the age changed is not replayed", async () => {
    const t = convexTest(schema, modules);
    await seedUser(t, ALICE, { age: 34 });
    const id = crypto.randomUUID();
    await send(t, ALICE, "hi", id);
    await seedAnyAge(t, ALICE, 17, "none");
    await expectRefusal(send(t, ALICE, "hi", id), "age_restricted");
    expect(modelCalls).toHaveLength(1);
  });

  test("someone who said 17 a year ago is 18 now", async () => {
    const t = convexTest(schema, modules);
    await seedUser(t, ALICE, { age: 17 });
    const given = Date.UTC(2026, 5, 1);
    await t.run(async (ctx) => {
      const row = (await ctx.db.query("profiles").collect())[0];
      await ctx.db.patch(row._id, { payload: profilePayload(17, { createdAt: given }) });
      const entitlement = (await ctx.db.query("entitlements").collect())[0];
      await ctx.db.patch(entitlement._id, { expiresAt: Date.UTC(2030, 0, 1) });
    });
    const clock = vi.spyOn(Date, "now").mockReturnValue(given + 365 * DAY);
    await expectRefusal(send(t, ALICE, "hi"), "age_restricted");
    clock.mockReturnValue(given + 366 * DAY);
    await send(t, ALICE, "hi");
    expect(modelCalls).toHaveLength(1);
    clock.mockRestore();
  });
});

describe("crisis and disordered-eating redirects at every age (ADR-0019)", () => {
  test("an adult who speaks of self-harm gets the caring redirect, kept in the conversation, with no model call", async () => {
    const t = convexTest(schema, modules);
    await seedUser(t, ALICE, { age: 30 });
    const result = await send(t, ALICE, "I've been thinking about killing myself.");
    expect(result.coach.text).toBe(CRISIS_SUPPORT_REPLY);
    expect(result.coach.proposals).toEqual([]);
    expect(modelCalls).toHaveLength(0);
    const history = await t.withIdentity(ALICE).query(api.coach.history, {});
    expect(history.messages.map((message) => message.text)).toEqual(["I've been thinking about killing myself.", CRISIS_SUPPORT_REPLY]);
  });

  for (const [label, age] of [["under 16", 15], ["under 18", 16], ["of unknown age", null]] as const) {
    test(`someone ${label} on an app from before the age rule still gets the redirect, and nothing is stored`, async () => {
      const t = convexTest(schema, modules);
      await seedAnyAge(t, ALICE, age);
      expect((await send(t, ALICE, "I've been thinking about killing myself.")).coach.text).toBe(CRISIS_SUPPORT_REPLY);
      expect((await send(t, ALICE, "I've been starving myself to lose weight.")).coach.text).toBe(EATING_SUPPORT_REPLY);
      expect(modelCalls).toHaveLength(0);
      expect((await t.withIdentity(ALICE).query(api.coach.history, {})).messages).toEqual([]);
    });
  }
});

describe("limits and configuration", () => {
  test("an account's daily turn limit is enforced", async () => {
    const t = convexTest(schema, modules);
    process.env.COACH_DAILY_TURNS_PER_ACCOUNT = "2";
    await seedUser(t, ALICE);
    await send(t, ALICE, "one");
    await send(t, ALICE, "two");
    await expectRefusal(send(t, ALICE, "three"), "limit_reached");
    expect(modelCalls).toHaveLength(2);
  });

  test("with no model configured the Coach answers coach_unavailable and stores nothing", async () => {
    const t = convexTest(schema, modules);
    delete process.env.OPENAI_API_KEY;
    await seedUser(t, ALICE);
    await expectRefusal(send(t, ALICE, "hello"), "coach_unavailable");
    expect(modelCalls).toHaveLength(0);
    expect((await t.withIdentity(ALICE).query(api.coach.history, {})).messages).toEqual([]);
  });

  test("a failing model call is coach_unavailable, retryable, and stores nothing", async () => {
    const t = convexTest(schema, modules);
    await seedUser(t, ALICE);
    vi.stubGlobal("fetch", vi.fn(async () => new Response("{}", { status: 500 })));
    await expectRefusal(send(t, ALICE, "hello"), "coach_unavailable");
    expect((await t.withIdentity(ALICE).query(api.coach.history, {})).messages).toEqual([]);
  });

  test("the dev-only scripted model answers without a provider key", async () => {
    const t = convexTest(schema, modules);
    delete process.env.OPENAI_API_KEY;
    process.env.COACH_MODEL_STUB = "1";
    await seedUser(t, ALICE);
    const result = await send(t, ALICE, "I went for a run");
    expect(result.coach.proposals[0]).toMatchObject({ kind: "outsideActivity", activityType: "run" });
    expect(modelCalls).toHaveLength(0);

    // A tool call with no text gets a line naming what the card does, never that anything is done.
    delete process.env.COACH_MODEL_STUB;
    process.env.OPENAI_API_KEY = "sk-test-placeholder";
    nextResponse = () => modelReply("", [{ name: "change_today_length", arguments: { minutes: 15 } }]);
    expect((await send(t, ALICE, "15 minutes today")).coach.text).toBe("Confirm below to make today's session 15 minutes.");
    expect(modelCalls).toHaveLength(1);
  });

  test("a refusal from the model is stored as a calm reply", async () => {
    const t = convexTest(schema, modules);
    await seedUser(t, ALICE);
    nextResponse = () => ({ status: "completed", output: [{ type: "message", content: [{ type: "refusal", refusal: "no" }] }] });
    expect((await send(t, ALICE, "something odd")).coach.text).toContain("I can't help with that one");
  });
});

describe("a Custom Workout never holds two movements the catalog keeps apart", () => {
  const step = (name: string, catalogId: string | null) => ({
    name,
    catalog_id: catalogId,
    sets: 3,
    reps: 10,
    seconds: null,
    per_side: false,
    rest_seconds: 30,
  });

  test("a later floor row is dropped when an earlier step is the other one", () => {
    const workout = customWorkout({
      title: "Back Day",
      note: "",
      steps: [
        step("rows", "pull_floor_row"),
        step("superman", "pull_superman"),
        step("one-arm rows", "pull_floor_row_single_arm"),
      ],
    });
    expect(workout?.steps.map((kept) => kept.exerciseId)).toEqual(["pull_floor_row", "pull_superman"]);
  });

  test("the pair is kept apart in either order, and by name when the model sends no catalog id", () => {
    const workout = customWorkout({
      title: "Back Day",
      note: "",
      steps: [step("one-arm rows", "pull_floor_row_single_arm"), step("Supine Floor Row", null), step("Superman Hold", null)],
    });
    expect(workout?.steps.map((kept) => kept.name)).toEqual(["Single-Arm Supine Floor Row", "Superman Hold"]);
  });

  test("a movement may still repeat, and movements without exclusions are untouched", () => {
    const workout = customWorkout({
      title: "Rows",
      note: "",
      steps: [step("rows", "pull_floor_row"), step("rows again", "pull_floor_row"), step("push", "push_standard")],
    });
    expect(workout?.steps.map((kept) => kept.exerciseId)).toEqual(["pull_floor_row", "pull_floor_row", "push_standard"]);
  });
});
