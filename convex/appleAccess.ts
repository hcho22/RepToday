/**
 * Ends Rep Today's access to a person's Apple account when they delete their Rep Today account (ADR-0025).
 *
 * Clerk signs people in with Apple but never holds what Apple's revoke call needs, so the app asks the
 * person to confirm with Apple once more at deletion and sends the authorization code Apple returns. That
 * code works once, for five minutes. This module:
 *
 * 1. signs a short-lived client secret with the deployment's Sign in with Apple key,
 * 2. trades the code for tokens (`POST /auth/token`),
 * 3. checks that the tokens belong to the Apple account Clerk has linked to this very user, and
 * 4. revokes them (`POST /auth/revoke`), which ends the permission.
 *
 * Every failure is an ordinary answer, never a throw: account deletion goes on whatever happens here, and
 * the app shows the manual steps unless the answer was `ended`. The code, the tokens and the key are used
 * inside this one call and never stored, logged, scheduled or passed to another function; only the fixed
 * label of the answer is logged.
 *
 * Apple's contract, read 2026-12-03: "Generate and validate tokens", "Revoke tokens" (both under
 * developer.apple.com/documentation/signinwithapplerestapi) and "Creating a client secret"
 * (developer.apple.com/documentation/accountorganizationaldatasharing/creating-a-client-secret).
 */

/** The native app's bundle id: what a Sign in with Apple code from the app was issued to. */
export const APPLE_CLIENT_ID = "com.reptoday.app";

/**
 * How long the whole Apple step may take, Clerk's lookup included. With the two Clerk deletion calls that
 * follow it (8 seconds each), the action still answers inside the app's 30-second request limit.
 */
export const APPLE_STEP_TIMEOUT_MS = 8 * 1000;

/** The longest authorization code accepted; Apple's are well under a hundred characters. */
export const MAX_AUTHORIZATION_CODE_LENGTH = 1024;

const APPLE_ORIGIN = "https://appleid.apple.com";
/** Apple allows six months; this secret is used once, within seconds. */
const CLIENT_SECRET_LIFETIME_SECONDS = 5 * 60;

declare const process: { readonly env: Readonly<Record<string, string | undefined>> };

/**
 * What came of the Apple step. `ended` is the only confirmed answer; every other one leaves the person the
 * manual steps.
 */
export type AppleAccessOutcome =
  /** Apple confirmed that Rep Today's access is ended. */
  | "ended"
  /** The Apple key, Key ID or Team ID is missing or unusable on this deployment. */
  | "not_configured"
  /** The code is empty or far too long to be one. */
  | "invalid_code"
  /** Clerk could not say which Apple account is linked. */
  | "account_lookup_failed"
  /** Clerk has no Apple account linked to this user. */
  | "apple_not_linked"
  /** Apple refused the code (or the client secret). */
  | "exchange_refused"
  /** The confirmed Apple account is not the one linked to this user. */
  | "different_apple_account"
  /** Apple refused to revoke. */
  | "revoke_refused"
  /** Apple or Clerk did not answer in time. */
  | "timed_out"
  /** Apple could not be reached, or answered something unreadable. */
  | "apple_unreachable";

/** The three values the owner sets on the deployment. */
type AppleKey = { teamId: string; keyId: string; privateKey: CryptoKey };

/**
 * Trades `code` and ends the Apple access it belongs to, if it belongs to the person deleting.
 *
 * `linkedAppleUserIds` reads the Apple user ids Clerk has linked to that person, or `null` when Clerk
 * could not say.
 */
export async function endAppleAccess(
  code: string,
  linkedAppleUserIds: (signal: AbortSignal) => Promise<string[] | null>,
): Promise<AppleAccessOutcome> {
  const controller = new AbortController();
  let timer: ReturnType<typeof setTimeout> | undefined;
  const deadline = new Promise<AppleAccessOutcome>((resolve) => {
    timer = setTimeout(() => {
      // Settled first, so the abort's own failure cannot answer before it.
      resolve("timed_out");
      controller.abort();
    }, APPLE_STEP_TIMEOUT_MS);
  });
  try {
    const attempt = attemptEnd(code, linkedAppleUserIds, controller.signal).catch(
      (): AppleAccessOutcome => "apple_unreachable",
    );
    return await Promise.race([attempt, deadline]);
  } finally {
    clearTimeout(timer);
  }
}

async function attemptEnd(
  code: string,
  linkedAppleUserIds: (signal: AbortSignal) => Promise<string[] | null>,
  signal: AbortSignal,
): Promise<AppleAccessOutcome> {
  if (code.length === 0 || code.length > MAX_AUTHORIZATION_CODE_LENGTH) {
    return "invalid_code";
  }
  const key = await appleKey();
  if (key === undefined) {
    return "not_configured";
  }
  // Read before anything is asked of Apple, while the Clerk user still exists.
  const linked = await linkedAppleUserIds(signal);
  if (linked === null) {
    return "account_lookup_failed";
  }
  if (linked.length === 0) {
    return "apple_not_linked";
  }
  const clientSecret = await signClientSecret(key);

  const exchange = await postForm(
    "/auth/token",
    { client_id: APPLE_CLIENT_ID, client_secret: clientSecret, code, grant_type: "authorization_code" },
    signal,
  );
  if (!exchange.ok) {
    return "exchange_refused";
  }
  const tokens = asObject(await exchange.json());
  const subject = verifiedSubject(tokens.id_token);
  if (subject === undefined) {
    return "apple_unreachable";
  }
  if (!linked.includes(subject)) {
    return "different_apple_account";
  }
  // Revoking either kind ends the permission; Apple returns a refresh token for a code.
  const revocable = nonEmptyString(tokens.refresh_token);
  const token = revocable ?? nonEmptyString(tokens.access_token);
  if (token === undefined) {
    return "apple_unreachable";
  }
  if (signal.aborted) {
    return "timed_out";
  }

  const revocation = await postForm(
    "/auth/revoke",
    {
      client_id: APPLE_CLIENT_ID,
      client_secret: clientSecret,
      token,
      token_type_hint: revocable === undefined ? "access_token" : "refresh_token",
    },
    signal,
  );
  return revocation.status === 200 ? "ended" : "revoke_refused";
}

/** One form POST to Apple. Never follows a redirect: the body carries a secret. */
async function postForm(path: string, form: Record<string, string>, signal: AbortSignal): Promise<Response> {
  return await fetch(`${APPLE_ORIGIN}${path}`, {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams(form).toString(),
    redirect: "error",
    signal,
  });
}

/**
 * The subject (Apple user id) of an identity token Apple's token endpoint returned, after checking that
 * it is Apple's, for this app, and not expired.
 *
 * The signature is not checked again: the token comes straight from Apple's token endpoint over TLS, in
 * answer to this deployment's own signed request, which OpenID Connect accepts in its place (Core 1.0,
 * section 3.1.3.7). A token from anywhere else is never read here.
 */
function verifiedSubject(idToken: unknown): string | undefined {
  if (typeof idToken !== "string") {
    return undefined;
  }
  const parts = idToken.split(".");
  if (parts.length !== 3) {
    return undefined;
  }
  let claims: Record<string, unknown>;
  try {
    claims = asObject(JSON.parse(new TextDecoder().decode(bytesFromBase64Url(parts[1]))));
  } catch {
    return undefined;
  }
  const isCurrent = typeof claims.exp === "number" && claims.exp * 1000 > Date.now();
  if (claims.iss !== APPLE_ORIGIN || claims.aud !== APPLE_CLIENT_ID || !isCurrent) {
    return undefined;
  }
  return nonEmptyString(claims.sub);
}

/** The deployment's Apple key, or `undefined` when any of the three values is missing or malformed. */
async function appleKey(): Promise<AppleKey | undefined> {
  const teamId = process.env.APPLE_SIGN_IN_TEAM_ID?.trim() ?? "";
  const keyId = process.env.APPLE_SIGN_IN_KEY_ID?.trim() ?? "";
  const pem = process.env.APPLE_SIGN_IN_PRIVATE_KEY ?? "";
  if (!/^[A-Z0-9]{10}$/.test(teamId) || !/^[A-Z0-9]{10}$/.test(keyId)) {
    return undefined;
  }
  // The `.p8` file's text, with real line breaks or the two-character `\n` some tools turn them into.
  const body = pem.replace(/\\n/g, "\n").replace(/-----(BEGIN|END) PRIVATE KEY-----/g, "").replace(/\s+/g, "");
  if (body.length === 0) {
    return undefined;
  }
  try {
    const privateKey = await crypto.subtle.importKey(
      "pkcs8",
      bytesFromBase64(body),
      { name: "ECDSA", namedCurve: "P-256" },
      false,
      ["sign"],
    );
    return { teamId, keyId, privateKey };
  } catch {
    return undefined;
  }
}

/** The client secret Apple asks for: an ES256 JWT naming the team, the key and the app. */
async function signClientSecret(key: AppleKey): Promise<string> {
  const issuedAt = Math.floor(Date.now() / 1000);
  const header = base64UrlJson({ alg: "ES256", kid: key.keyId });
  const payload = base64UrlJson({
    iss: key.teamId,
    iat: issuedAt,
    exp: issuedAt + CLIENT_SECRET_LIFETIME_SECONDS,
    aud: APPLE_ORIGIN,
    sub: APPLE_CLIENT_ID,
  });
  const signed = new TextEncoder().encode(`${header}.${payload}`);
  const signature = await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, key.privateKey, signed);
  return `${header}.${payload}.${base64Url(new Uint8Array(signature))}`;
}

// MARK: - Helpers

function asObject(value: unknown): Record<string, unknown> {
  return value !== null && typeof value === "object" && !Array.isArray(value) ? (value as Record<string, unknown>) : {};
}

function nonEmptyString(value: unknown): string | undefined {
  return typeof value === "string" && value.length > 0 ? value : undefined;
}

function base64UrlJson(value: unknown): string {
  return base64Url(new TextEncoder().encode(JSON.stringify(value)));
}

function base64Url(bytes: Uint8Array): string {
  let binary = "";
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

function bytesFromBase64Url(value: string): Uint8Array<ArrayBuffer> {
  return bytesFromBase64(value.replace(/-/g, "+").replace(/_/g, "/").padEnd(Math.ceil(value.length / 4) * 4, "="));
}

function bytesFromBase64(value: string): Uint8Array<ArrayBuffer> {
  const binary = atob(value);
  const bytes = new Uint8Array(binary.length);
  for (let index = 0; index < binary.length; index++) {
    bytes[index] = binary.charCodeAt(index);
  }
  return bytes;
}
