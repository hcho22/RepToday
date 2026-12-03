import { convexTest } from "convex-test";
import { afterEach, beforeEach, describe, expect, test, vi } from "vitest";
import schema from "./schema";
import { api } from "./_generated/api";
import { CLERK_REQUEST_TIMEOUT_MS, CLERK_RETRY_DELAYS_MS, DELETION_GRACE_MS } from "./accounts";
import { APPLE_STEP_TIMEOUT_MS, MAX_AUTHORIZATION_CODE_LENGTH } from "./appleAccess";
import { base64, base64Url } from "./appStoreFixtures.testkit";

/**
 * Behavioural coverage of ending Apple access at account deletion (ADR-0025), through the public
 * `accounts:deleteAccount`. Apple and Clerk are a recorded `fetch` stub, so nothing leaves the process, and
 * the Apple key is generated here for one run and never written anywhere.
 *
 * Whatever Apple or Clerk does, every test also checks that the account is deleted.
 */

declare const process: { env: Record<string, string | undefined> };

const modules: Record<string, () => Promise<any>> = Object.fromEntries(
  Object.entries({
    ...import.meta.glob("./**/*.ts"),
    ...import.meta.glob("./**/*.js"),
  }).filter(([path]) => !path.endsWith(".d.ts") && !path.endsWith(".test.ts")),
);

const ALICE = { subject: "user_alice", tokenIdentifier: "https://clerk.test|user_alice", issuer: "https://clerk.test" };
const ALICE_APPLE_ID = "001234.alice.0001";
const SOMEONE_ELSES_APPLE_ID = "001234.bob.0002";
const TEST_CODE = "c-test-authorization-code";
const CLERK_USER_URL = "https://api.clerk.com/v1/users/user_alice";
const TOKEN_URL = "https://appleid.apple.com/auth/token";
const REVOKE_URL = "https://appleid.apple.com/auth/revoke";

const ENVIRONMENT = ["CLERK_SECRET_KEY", "APPLE_SIGN_IN_TEAM_ID", "APPLE_SIGN_IN_KEY_ID", "APPLE_SIGN_IN_PRIVATE_KEY"];

type Sent = { method: string; url: string; form: URLSearchParams; redirect: RequestRedirect | undefined };
type Answer = () => Response | Promise<Response>;

let sent: Sent[];
let logged: string;
let originalEnvironment: Record<string, string | undefined>;
let publicKey: CryptoKey;
let privateKeyPem: string;
/** What each endpoint answers; a test replaces the one it is about. */
let clerkLookup: Answer;
let clerkDelete: Answer;
let appleToken: Answer;
let appleRevoke: Answer;

beforeEach(async () => {
  const pair = (await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"])) as CryptoKeyPair;
  publicKey = pair.publicKey;
  const der = new Uint8Array((await crypto.subtle.exportKey("pkcs8", pair.privateKey)) as ArrayBuffer);
  const label = "PRIVATE KEY";
  privateKeyPem = `-----BEGIN ${label}-----\n${(base64(der).match(/.{1,64}/g) ?? []).join("\n")}\n-----END ${label}-----\n`;

  vi.useFakeTimers();
  originalEnvironment = Object.fromEntries(ENVIRONMENT.map((name) => [name, process.env[name]]));
  process.env.CLERK_SECRET_KEY = "sk_test_stand_in_value";
  process.env.APPLE_SIGN_IN_TEAM_ID = "TESTTEAM01";
  process.env.APPLE_SIGN_IN_KEY_ID = "TESTKEY001";
  process.env.APPLE_SIGN_IN_PRIVATE_KEY = privateKeyPem;

  sent = [];
  logged = "";
  clerkLookup = () => clerkUser([{ provider: "oauth_apple", provider_user_id: ALICE_APPLE_ID, verification: { status: "verified" } }]);
  clerkDelete = () => new Response(null, { status: 200 });
  appleToken = () => Response.json(tokens());
  appleRevoke = () => new Response(null, { status: 200 });
  vi.stubGlobal(
    "fetch",
    vi.fn(async (url: string, init?: RequestInit) => {
      const method = init?.method ?? "GET";
      sent.push({ method, url, form: new URLSearchParams(String(init?.body ?? "")), redirect: init?.redirect });
      const answer =
        url === TOKEN_URL ? appleToken : url === REVOKE_URL ? appleRevoke : method === "DELETE" ? clerkDelete : clerkLookup;
      return await Promise.race([
        answer(),
        new Promise<Response>((_resolve, reject) => {
          init?.signal?.addEventListener("abort", () => reject(new DOMException("aborted", "AbortError")));
        }),
      ]);
    }),
  );
  for (const level of ["log", "warn", "error", "info", "debug"] as const) {
    vi.spyOn(console, level).mockImplementation((...parts: unknown[]) => {
      logged += `${parts.map(String).join(" ")}\n`;
    });
  }
});

afterEach(() => {
  vi.unstubAllGlobals();
  vi.restoreAllMocks();
  vi.useRealTimers();
  for (const name of ENVIRONMENT) {
    if (originalEnvironment[name] === undefined) {
      delete process.env[name];
    } else {
      process.env[name] = originalEnvironment[name];
    }
  }
});

function clerkUser(externalAccounts: unknown): Response {
  return Response.json({ id: "user_alice", external_accounts: externalAccounts });
}

function idToken(claims: Record<string, unknown> = {}): string {
  const segment = (value: unknown) => base64Url(new TextEncoder().encode(JSON.stringify(value)));
  const payload = {
    iss: "https://appleid.apple.com",
    aud: "com.reptoday.app",
    sub: ALICE_APPLE_ID,
    exp: Math.floor(Date.now() / 1000) + 600,
    ...claims,
  };
  return `${segment({ alg: "RS256", kid: "test" })}.${segment(payload)}.${base64Url(new Uint8Array(8))}`;
}

function tokens(overrides: Record<string, unknown> = {}): Record<string, unknown> {
  return {
    access_token: "test-access-token",
    refresh_token: "test-refresh-token",
    token_type: "bearer",
    expires_in: 3600,
    id_token: idToken(),
    ...overrides,
  };
}

function fields(form: URLSearchParams): Record<string, string> {
  const result: Record<string, string> = {};
  form.forEach((value, name) => {
    result[name] = value;
  });
  return result;
}

const never: Answer = () => new Promise<Response>(() => {});
const unreachable: Answer = () => Promise.reject(new TypeError("network down"));

function requests(): string[] {
  return sent.map((request) => `${request.method} ${request.url}`);
}

async function setUp() {
  const t = convexTest(schema, modules);
  await t.withIdentity(ALICE).mutation(api.sync.push, {
    changes: [{ table: "profile", recordId: "local-user-1", clientUpdatedAt: 1, payload: "{}", focusAreas: [] }],
  });
  return t;
}

async function deleteAlice(t: Awaited<ReturnType<typeof setUp>>, args: { appleAuthorizationCode?: string } = { appleAuthorizationCode: TEST_CODE }) {
  return await t.withIdentity(ALICE).action(api.accounts.deleteAccount, args);
}

/** Everything the deployment holds, so a test can look for what must never be in it. */
async function everythingStored(t: Awaited<ReturnType<typeof setUp>>): Promise<string> {
  return await t.run(async (ctx) =>
    JSON.stringify([
      await ctx.db.query("users").collect(),
      await ctx.db.query("profiles").collect(),
      await ctx.db.system.query("_scheduled_functions").collect(),
    ]),
  );
}

async function expectDeleted(t: Awaited<ReturnType<typeof setUp>>) {
  expect(await t.run(async (ctx) => (await ctx.db.query("profiles").collect()).length)).toBe(0);
  expect(requests()).toContain(`DELETE ${CLERK_USER_URL}`);
  const stored = await everythingStored(t);
  for (const secret of [TEST_CODE, "test-refresh-token", "test-access-token", "BEGIN PRIVATE"]) {
    expect(stored).not.toContain(secret);
    expect(logged).not.toContain(secret);
  }
  expect(logged).not.toContain(ALICE_APPLE_ID);
}

const ENDED = { deleted: true, clerkUserDeleted: true, appleAccessEnded: true };
const NOT_ENDED = { deleted: true, clerkUserDeleted: true, appleAccessEnded: false };

describe("Apple access at account deletion", () => {
  test("ends it, and only then deletes the Clerk user", async () => {
    const t = await setUp();

    expect(await deleteAlice(t)).toEqual(ENDED);

    expect(requests()).toEqual([
      `GET ${CLERK_USER_URL}`,
      `POST ${TOKEN_URL}`,
      `POST ${REVOKE_URL}`,
      `DELETE ${CLERK_USER_URL}`,
    ]);
    await expectDeleted(t);
    expect(logged).toContain("Apple access at account deletion: ended");
  });

  test("sends Apple exactly what it documents", async () => {
    const t = await setUp();
    await deleteAlice(t);

    const [, exchange, revocation] = sent;
    expect(fields(exchange.form)).toEqual({
      client_id: "com.reptoday.app",
      client_secret: expect.any(String),
      code: TEST_CODE,
      grant_type: "authorization_code",
    });
    expect(fields(revocation.form)).toEqual({
      client_id: "com.reptoday.app",
      client_secret: expect.any(String),
      token: "test-refresh-token",
      token_type_hint: "refresh_token",
    });
    expect([exchange.redirect, revocation.redirect]).toEqual(["error", "error"]);

    const [header, payload, signature] = exchange.form.get("client_secret")!.split(".");
    const decode = (segment: string) => atob(segment.replace(/-/g, "+").replace(/_/g, "/"));
    const now = Math.floor(Date.now() / 1000);
    expect(JSON.parse(decode(header))).toEqual({ alg: "ES256", kid: "TESTKEY001" });
    expect(JSON.parse(decode(payload))).toEqual({
      iss: "TESTTEAM01",
      iat: now,
      exp: now + 300,
      aud: "https://appleid.apple.com",
      sub: "com.reptoday.app",
    });
    const signatureBytes = Uint8Array.from(decode(signature), (character) => character.charCodeAt(0));
    expect(signatureBytes).toHaveLength(64);
    expect(
      await crypto.subtle.verify(
        { name: "ECDSA", hash: "SHA-256" },
        publicKey,
        signatureBytes,
        new TextEncoder().encode(`${header}.${payload}`),
      ),
    ).toBe(true);
  });

  test("reads the key file with no newline at its end", async () => {
    const t = await setUp();
    process.env.APPLE_SIGN_IN_PRIVATE_KEY = privateKeyPem.trimEnd();
    expect(await deleteAlice(t)).toEqual(ENDED);
  });

  test.each([
    ["Windows line endings", (pem: string) => pem.replace(/\n/g, "\r\n")],
    ["line breaks written as \\n", (pem: string) => pem.replace(/\n/g, "\\n")],
    ["spaces for line breaks", (pem: string) => pem.replace(/\n/g, " ")],
    ["only the key's own text", (pem: string) => pem.split("\n").slice(1, -2).join("")],
    ["no END line", (pem: string) => pem.split("\n").slice(0, -2).join("\n")],
    ["text before the BEGIN line", (pem: string) => `key:\n${pem}`],
    ["its text cut short", (pem: string) => pem.split("\n").filter((_line, index) => index !== 1).join("\n")],
  ])("deletes without asking Apple when the key has %s", async (_name, reshape) => {
    const t = await setUp();
    process.env.APPLE_SIGN_IN_PRIVATE_KEY = reshape(privateKeyPem);
    expect(await deleteAlice(t)).toEqual(NOT_ENDED);
    expect(requests()).toEqual([`DELETE ${CLERK_USER_URL}`]);
    await expectDeleted(t);
    expect(logged).toContain("not_configured");
  });

  test("an older app, or someone who cancelled, sends no code: nothing is asked of Apple", async () => {
    const t = await setUp();
    expect(await deleteAlice(t, {})).toEqual(NOT_ENDED);
    expect(requests()).toEqual([`DELETE ${CLERK_USER_URL}`]);
    await expectDeleted(t);
    expect(logged).toBe("");
  });

  test.each([
    ["the key is missing", { APPLE_SIGN_IN_PRIVATE_KEY: undefined }],
    ["the key is empty", { APPLE_SIGN_IN_PRIVATE_KEY: "  \n" }],
    ["the key is not a key", { APPLE_SIGN_IN_PRIVATE_KEY: "not a key" }],
    ["the Key ID is missing", { APPLE_SIGN_IN_KEY_ID: undefined }],
    ["the Key ID is malformed", { APPLE_SIGN_IN_KEY_ID: "short" }],
    ["the Team ID is missing", { APPLE_SIGN_IN_TEAM_ID: undefined }],
    ["the Team ID is malformed", { APPLE_SIGN_IN_TEAM_ID: "TEAM WITH SPACES" }],
  ])("deletes without asking Apple when %s", async (_name, environment) => {
    const t = await setUp();
    for (const [name, value] of Object.entries(environment)) {
      if (value === undefined) delete process.env[name];
      else process.env[name] = value;
    }
    expect(await deleteAlice(t)).toEqual(NOT_ENDED);
    expect(requests()).toEqual([`DELETE ${CLERK_USER_URL}`]);
    await expectDeleted(t);
    expect(logged).toContain("not_configured");
  });

  test.each([
    ["empty", ""],
    ["far too long", "c".repeat(MAX_AUTHORIZATION_CODE_LENGTH + 1)],
  ])("deletes without asking Apple when the code is %s", async (_name, code) => {
    const t = await setUp();
    expect(await deleteAlice(t, { appleAuthorizationCode: code })).toEqual(NOT_ENDED);
    expect(requests()).toEqual([`DELETE ${CLERK_USER_URL}`]);
    await expectDeleted(t);
  });

  test("never revokes an Apple account that is not the one linked to this person", async () => {
    const t = await setUp();
    appleToken = () => Response.json(tokens({ id_token: idToken({ sub: SOMEONE_ELSES_APPLE_ID }) }));
    expect(await deleteAlice(t)).toEqual(NOT_ENDED);
    expect(requests()).not.toContain(`POST ${REVOKE_URL}`);
    await expectDeleted(t);
    expect(logged).toContain("different_apple_account");
  });

  test.each([
    ["only Google is linked", [{ provider: "oauth_google", provider_user_id: ALICE_APPLE_ID, verification: { status: "verified" } }]],
    ["nothing is linked", []],
    ["the Apple link was never verified", [{ provider: "oauth_apple", provider_user_id: ALICE_APPLE_ID, verification: { status: "unverified" } }]],
    ["the Apple link has no user id", [{ provider: "oauth_apple", provider_user_id: "", verification: null }]],
  ])("deletes without asking Apple when %s", async (_name, accounts) => {
    const t = await setUp();
    clerkLookup = () => clerkUser(accounts);
    expect(await deleteAlice(t)).toEqual(NOT_ENDED);
    expect(requests()).toEqual([`GET ${CLERK_USER_URL}`, `DELETE ${CLERK_USER_URL}`]);
    await expectDeleted(t);
    expect(logged).toContain("apple_not_linked");
  });

  test("finds the Apple account among several sign-in methods, however Clerk names it", async () => {
    const t = await setUp();
    clerkLookup = () =>
      clerkUser([
        null,
        { provider: "oauth_google", provider_user_id: "google-1", verification: { status: "verified" } },
        { provider: "apple", provider_user_id: ALICE_APPLE_ID, verification: null },
      ]);
    expect(await deleteAlice(t)).toEqual(ENDED);
  });

  test.each<[string, Answer, string]>([
    ["refuses the code", () => Response.json({ error: "invalid_grant" }, { status: 400 }), "exchange_refused"],
    ["refuses the client secret", () => Response.json({ error: "invalid_client" }, { status: 400 }), "exchange_refused"],
    ["fails", () => new Response("<html>", { status: 503 }), "exchange_refused"],
    ["cannot be reached", unreachable, "apple_unreachable"],
    ["answers something unreadable", () => new Response("<html>", { status: 200 }), "apple_unreachable"],
    ["answers with no tokens", () => Response.json({ id_token: idToken() }), "apple_unreachable"],
    ["answers with no refresh token", () => Response.json(tokens({ refresh_token: undefined })), "apple_unreachable"],
    ["answers with no identity token", () => Response.json(tokens({ id_token: undefined })), "apple_unreachable"],
    ["answers with a token that is not one", () => Response.json(tokens({ id_token: "a.b.c" })), "apple_unreachable"],
    ["answers with a token for another app", () => Response.json(tokens({ id_token: idToken({ aud: "com.example.other" }) })), "apple_unreachable"],
    ["answers with a token from somewhere else", () => Response.json(tokens({ id_token: idToken({ iss: "https://example.com" }) })), "apple_unreachable"],
    ["answers with an expired token", () => Response.json(tokens({ id_token: idToken({ exp: 1 }) })), "apple_unreachable"],
    ["answers with a token naming nobody", () => Response.json(tokens({ id_token: idToken({ sub: undefined }) })), "apple_unreachable"],
  ])("deletes, and revokes nothing, when Apple's token endpoint %s", async (_name, answer, label) => {
    const t = await setUp();
    appleToken = answer;
    expect(await deleteAlice(t)).toEqual(NOT_ENDED);
    expect(requests()).not.toContain(`POST ${REVOKE_URL}`);
    await expectDeleted(t);
    expect(logged).toContain(label);
  });

  test.each<[string, Answer, string]>([
    ["refuses", () => Response.json({ error: "invalid_client" }, { status: 400 }), "revoke_refused"],
    ["fails", () => new Response(null, { status: 500 }), "revoke_refused"],
    ["cannot be reached", unreachable, "apple_unreachable"],
  ])("deletes, and does not claim success, when Apple's revoke endpoint %s", async (_name, answer, label) => {
    const t = await setUp();
    appleRevoke = answer;
    expect(await deleteAlice(t)).toEqual(NOT_ENDED);
    await expectDeleted(t);
    expect(logged).toContain(label);
  });

  test.each<[string, () => void]>([
    ["Clerk's lookup", () => { clerkLookup = never; }],
    ["Apple's token endpoint", () => { appleToken = never; }],
    ["Apple's revoke endpoint", () => { appleRevoke = never; }],
    ["the body of Apple's token answer", () => { appleToken = () => new Response(new ReadableStream({ start() {} }), { status: 200 }); }],
  ])("gives up on a hanging %s and deletes", async (_name, hang) => {
    const t = await setUp();
    hang();
    const answer = deleteAlice(t);
    await vi.advanceTimersByTimeAsync(APPLE_STEP_TIMEOUT_MS);
    expect(await answer).toEqual(NOT_ENDED);
    await expectDeleted(t);
    expect(logged).toContain("Apple access at account deletion: ");
    expect(logged).not.toContain("deletion: ended");
  });

  test("Apple and Clerk both hanging still answers inside the app's request limit", async () => {
    const t = await setUp();
    appleToken = never;
    clerkDelete = never;
    clerkLookup = () =>
      requests().includes(`DELETE ${CLERK_USER_URL}`)
        ? never()
        : clerkUser([{ provider: "oauth_apple", provider_user_id: ALICE_APPLE_ID, verification: { status: "verified" } }]);

    const longest = APPLE_STEP_TIMEOUT_MS + 2 * CLERK_REQUEST_TIMEOUT_MS;
    expect(longest).toBeLessThan(30_000);
    const answer = deleteAlice(t);
    await vi.advanceTimersByTimeAsync(longest);
    expect(await answer).toEqual({ deleted: true, clerkUserDeleted: false, appleAccessEnded: false });
    await expectDeleted(t);
  });

  test("Clerk unreachable: nothing is asked of Apple, the code is not kept, and the deletion finishes later", async () => {
    const t = await setUp();
    clerkLookup = unreachable;
    clerkDelete = unreachable;
    expect(await deleteAlice(t)).toEqual({ deleted: true, clerkUserDeleted: false, appleAccessEnded: false });
    expect(requests().filter((request) => request.includes("apple"))).toEqual([]);
    await expectDeleted(t);
    expect(logged).toContain("account_lookup_failed");

    clerkDelete = () => new Response(null, { status: 200 });
    vi.advanceTimersByTime(CLERK_RETRY_DELAYS_MS[0]);
    await t.finishInProgressScheduledFunctions();
    vi.advanceTimersByTime(DELETION_GRACE_MS);
    await t.finishAllScheduledFunctions(vi.runAllTimers);
    expect(requests().filter((request) => request.includes("apple"))).toEqual([]);
    expect(await t.run(async (ctx) => (await ctx.db.query("users").collect()).length)).toBe(0);
  });

  test("a repeated request with the used code still completes and does not claim success", async () => {
    const t = await setUp();
    expect(await deleteAlice(t)).toEqual(ENDED);

    // The code is spent and the Clerk user is gone.
    appleToken = () => Response.json({ error: "invalid_grant" }, { status: 400 });
    clerkLookup = () => new Response(null, { status: 404 });
    clerkDelete = () => new Response(null, { status: 404 });
    expect(await deleteAlice(t)).toEqual(NOT_ENDED);
    expect(requests().filter((request) => request === `POST ${REVOKE_URL}`)).toHaveLength(1);
    await expectDeleted(t);
  });

  test("a deployment that cannot delete asks nothing of Apple either", async () => {
    const t = await setUp();
    delete process.env.CLERK_SECRET_KEY;
    await expect(deleteAlice(t)).rejects.toSatisfy((error: any) => error?.data?.code === "deletion_unavailable");
    expect(sent).toEqual([]);
  });
});
