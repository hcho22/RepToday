# Coach runtime authentication and production migration

> **Superseded by M4 (ADR-0017, 2026-11-11).**
> The app no longer calls the Cloudflare Coach route: the Coach runs as Convex actions authenticated by the account, with a server-side Premium entitlement (`artifacts/reports/coach-agent-m4/validation.md`, `convex/README.md`).
> The iOS client this runbook describes (`CoachRuntimeAuthentication`, `CoachProxyClient`), its staging and QA lanes and their iOS tools were removed from the app. The Worker, its secrets and its operator tooling are unchanged and not redeployed; retiring the Worker's Coach route is a release step in the M4 validation record. Kept as the record of that work.

Worker `reptoday-variety-language-proxy` serves `https://coach.reptoday.app/coach`.
The operator confirmed deployment of Sandbox-capable revision `cad34528` on 2026-09-22.
Revision `b1b1156` (the Worker/Durable Object clock-skew tolerance below) was deployed through
the guarded `--stage`/`--release` on 2026-09-28 as version
`4b00c88e-3214-458c-af3d-4ba67b2e66b0`, and `--verify-restored` then passed; the version it
replaced was `f12edbeb-1ca1-4570-ba50-8418ae0eea46`.
A read-only listing of the Worker's deployments on 2026-10-13 shows the active version is
`2c622512-5dd8-4fdb-8a67-c6f30969049a`, deployed 2026-09-30 from revision `03b572a` (its
`COACH_AUTH_SOURCE_REV` binding).
Revision `fff7314` was then released on 2026-10-15 as version `ecc259b4`.
Production Coach now runs `main` revision `76c9f90` as version
`2ad4254b-1c54-48f3-92dd-e7bdcd4611a1`, released 2026-10-28.
Nothing merged after `76c9f90` is live until a later approved release.
This supersedes the historical Production-only `2952fab` release status. Deployment confirmation
is not genuine-device evidence: TestFlight App Attest/StoreKit admission and a live model response
remain unverified.

Ordinary Release now includes the approved public endpoint with `app-attest-storekit-v1`, an empty
Coach secret and synthetic QA disabled. Ordinary Debug remains unconfigured. `CoachDeviceQA`
retains its separate synthetic preparation route. `tools/archive-release.sh` injects only the
existing production telemetry token and requires the Release Coach contract through
`tools/inspect-coach-qa-build.py`: exact endpoint/mode, empty Coach secret, QA off, no bundled local
StoreKit fixture and a Release archive action without a StoreKit attachment. The ordinary Debug
launch scheme retains its local StoreKit fixture for simulator testing.

The gateway independently verifies Production or matched Apple Sandbox subscriptions and retains
bounded, content-free security metadata. It never trusts a local Premium boolean or a claimed
TestFlight channel. Native credential/deployment custody remains separate; the legacy deploy
helper cannot migrate or roll back the security binding. The hidden [proof-only preparation](coach-proof-only-qa.md)
requires device and Premium gates before `400 invalid_context` for exact `{}`, then checks replay
denial. Operator `{}` is excluded from that result. Its offline evidence does not prove installed
TestFlight, genuine Apple proof or model semantics. No paid-model validation accompanies this
Release configuration change.

`REPTODAY_COACH_AUTH_MODE` passes through `Info.plist` to `CoachProxyClient.configured`; the approved
production origin requires `app-attest-storekit-v1` and an empty `REPTODAY_COACH_SECRET`. The app
constructs real DeviceCheck/StoreKit authentication, never a binary-embedded production credential.

## Local availability and send-time failure

`CoachViewModel.localAvailability` describes local client inclusion only. Missing or invalid
configuration resolves to `notEnabledInBuild` and shows “Coach is not enabled in this build,”
asks the user to contact Rep Today support about a Coach-enabled build, and reassures them that
workouts are unaffected. The combined accessibility text includes that next step and reassurance.
Local availability is independent of Premium eligibility and disclosure consent. The screen does
not suggest another purchase, restore, wait or retry can enable the build, or claim an update exists. A configured
client stays `enabled` through device/proof/network/service failures; these preserve the
conversation and its existing retry behavior. Neither state claims live service health.

See the [purchase-to-chat regression evidence](../artifacts/reports/coach-purchase-chat/validation.md)
for coverage, hosted navigation/retry limitations and remaining device-only checks.

## Local connection diagnostics

Normal Coach failures emit a fixed `[RepTodayCoach]` prefix through OSLog `Logger.error`,
including in Release builds. The production factory shares the sink between the client and runtime
transport. These lines distinguish configuration, local purchase proof, challenge, enrollment,
assertion, final transport/HTTP and response failures; they do not establish a production root cause
or repair. Generic `nw_connection` endpoint/metadata warnings do not identify that cause.

[`CoachDiagnostics`](../ios/RepToday/RepToday/Services/Coach/CoachProxyClient.swift) owns the exact
closed output vocabulary, numeric allowlists and rendering. Route labels describe the selected
transport and configured endpoint, not proof of the responding server's identity. HTTP error
classification accepts only bounded, strict single-field JSON with an allowlisted error label;
unknown, malformed, extra-field or oversized content becomes `other`. This parser never makes an
authentication decision. A response rejected by the HTTP transport's redirect/origin/size guards
remains a transport failure with no invented HTTP status. A returned challenge/enrollment response
retains its bounded status/category; `unauthorized` does not identify which server guard rejected it.

No body, header, JWS, token, key identifier, user text, hash, account, URL or arbitrary error
description reaches output. Diagnostics add no correlation identifier, persistent app storage or
server logging. OSLog may retain the fixed local lines under OS policy. Runtime failures emit once
after the existing bounded wrapper fails, without changing outward errors, deadlines, recovery,
request ordering or key state. Late callbacks cannot emit another line. A winning outer deadline
overrides worker-cancellation suppression, while the caller's cancellation check still suppresses
output. Successful replies, recovered intermediate failures and provider safety refusals stay silent.
Configuration rejection emits a fixed line and returns no client without HTTP or Apple proof reads;
development routing remains Debug-only.

The [validation record](../artifacts/reports/coach-connection-diagnostics/validation.md) maps these
invariants to regression coverage and records execution limits. Removing diagnostics requires a
code revert, not a state reset; a revert cannot erase fixed lines already retained by the OS.

### Normal Release reproduction

Compile the ordinary Release app without launching it or reading signing credentials:

```sh
xcodebuild -project ios/RepToday/RepToday.xcodeproj -scheme RepToday \
  -configuration Release -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath "$PWD/build/connection-diagnostics/release-ios" CODE_SIGNING_ALLOWED=NO build
python3 tools/inspect-coach-qa-build.py \
  --app build/connection-diagnostics/release-ios/Build/Products/Release-iphonesimulator/RepToday.app \
  --configuration Release
```

This command compiles only: no StoreKit launch attachment is consumed. The processed bundle check
confirms ordinary Release configuration, QA off and no bundled local StoreKit fixture. It does not
assert that the scheme's Run action is already Release/None.

For an authorized phone reproduction: open `ios/RepToday/RepToday.xcodeproj`, select **RepToday**,
then **Product → Scheme → Edit Scheme → Run → Info → Build Configuration: Release** and
**Run → Options → StoreKit Configuration: None**. Keep the existing signing/entitlement and real
purchase state. Do not regenerate schemes. Run on the phone, enter the normal Coach conversation,
show Xcode's debug console with all message types, filter `RepTodayCoach`, and send **one** message.
Return only the matching fixed failure line and whether a reply arrived. No line plus no reply is
inconclusive, not evidence of service health. Do not switch to `RepTodayCoachDeviceQA`: it presents
a synthetic preparation screen and is not this reproduction. A simulator can compile/run injected
failures but cannot validate the real App Attest/purchase exchange.

## Verification boundary

For every user-triggered turn, the iOS transport obtains a StoreKit 2-verified Production or Apple
Sandbox premium transaction JWS. Xcode and unknown environments are not submitted. A genuine App
Attest key enrolls once against a server-issued 60-second HMAC
challenge. Enrollment verifies Apple's certificate chain/current validity, nonce, public-key
identifier, app identity, initial counter and production AAGUID. The registered key obtains a fresh
one-time challenge and generates an assertion over this exact UTF-8 JSON array:

```
["reptoday-coach-auth-v1","POST","https://coach.reptoday.app/coach",
 operation,keyId,challenge,sha256(rawRequestBody),sha256(transactionJws)]
```

Hashes are lowercase hexadecimal; JSON slashes are unescaped. App Attest signs the SHA-256 hash
of those bytes. The server checks the signature/app identity, then atomically consumes the pending
challenge and advances the monotonic counter. A consumed challenge cannot be reused with a later
counter. A higher counter without the current challenge also fails. Concurrent duplicates accept
exactly once. The chosen App Attest library uses signed 32-bit counters, so values above `2^31-1`
fail closed and require a new genuine key rather than wrapping or resetting an existing counter.

The Worker mints each challenge with its own clock, but the Durable Object that consumes it can run
on another machine. Current source therefore accepts an issue time up to
`CHALLENGE_CLOCK_SKEW_MS` (5 seconds, in
[`coach-auth-crypto.js`](../proxy/src/coach-auth-crypto.js)) ahead of the verifier's clock, while
expiry stays exact. Without that bound, a Durable Object trailing the Worker by a few milliseconds
denied every assertion challenge as `unauthorized`. `npm run test:runtime` pins this with the gateway
and its Durable Object in separate workerd isolates.

This clock-skew tolerance is deployed in `b1b1156`, recorded at the top of this runbook.

Apple's official App Store Server Library verifies the supplied JWS with pinned public Apple G2/G3
roots and online certificate checks. Selection begins with the Production verifier. Only its typed
`INVALID_ENVIRONMENT` result can cause a second, independent verification with the Sandbox verifier;
arbitrary verifier failures and every Production API failure stop without a Sandbox attempt. This is
safe evidence because the installed verifier authenticates the JWS certificate/signature and bundle
before reporting that environment mismatch. The Sandbox verifier is constructed without
`appAppleId`, exactly as Apple's library requires; Production supplies it. The authenticated status
response in either environment must report the configured bundle, and in Production the configured
`appAppleId`. In Sandbox, where Apple omits `appAppleId` and its library compares it only in
Production, the field may be absent, but a present value must still match. This Sandbox rule is
current source only; production keeps the stricter check until a separately approved deployment.

The selected environment is immutable for the remainder of the request: the server calls that
environment's authenticated subscription-status API, requires the response environment to match,
and verifies the returned latest signed transaction with the same verifier. Production uses
`https://api.storekit.apple.com`; Sandbox uses only
`https://api.storekit-sandbox.apple.com`; both permit the exact existing
`GET /inApps/v1/subscriptions/{numeric-id}` path. Known monthly/yearly products, one matching chain
row, active status, unexpired purchase, correct bundle/environment, freshness and no
revocation/upgrade are required for both environments. Xcode, `LocalTesting`, unknown and mixed
environments remain unauthorized. Client premium booleans, locally decoded claims,
assertion-only authentication and client-supplied status/fetch times cannot authorize a model
request. Failure of crypto, storage, Apple verification/API or configuration stops before the
provider.

The exact original Coach body reaches the existing model boundary only after these checks. Purchase
proofs/App Attest data never enter the OpenAI prompt. The operator-only bearer credential is retained
for trusted administration/native QA, independently of premium/device authentication; it must never
be distributed to an app or user. Missing/wrong bearer authorization is rejected by the existing
constant-time gate before provider access.

## Bounded security storage and privacy

The deployed runtime gateway uses one SQLite Durable Object per verified App Attest key in a
production/protocol namespace. A record is under 2 KiB and contains only:

| Field | Purpose / lifetime |
| --- | --- |
| Version, verified public key | App/key verification; up to 30 days without accepted assertion activity |
| Monotonic counter | Prevent assertion replay; same lifetime |
| Expiry timestamp and alarm | Delete inactive records after 30 days |
| One pending challenge hash and expiry | Consume exactly once within 60 seconds; replace on a new challenge |
| Deletion tombstone expiry | Replace other fields for 60 seconds after authenticated deletion |

There is no stored workout/message/reply, request/transaction hash, purchase identifier, JWS,
attestation object or receipt. Enrollment challenges for unknown keys create no stored record.
Full attestation verification occurs before enrollment writes. Duplicate enrollment cannot overwrite
a live key/counter. Expired/deleted records cannot be re-enrolled using the original captured proof
because its enrollment challenge expires; deletion's tombstone covers the remaining challenge lifetime.

Account deletion immediately unlinks the local key and invalidates pending iOS work. If the transport
is idle and supported it attempts device-authenticated server deletion within five seconds, without
requiring a current purchase. Offline/busy/failed cleanup leaves only bounded security metadata until
expiry. Local deletion and the core loop never wait for that network operation. The disclosure is
version 3 so prior acknowledgement does not silently authorize this new security-data contract.

An App Attest assertion that returns Apple's invalid-key domain and code clears only that unusable
local identifier and permits one fully verified fresh enrollment before a Coach request is sent.
Generic native or server failures do not rotate the key, and a second invalid-key result fails closed.

The service is **content stateless**, rather than entirely persistence free after migration. Request
and response body logs, persistent observability, tail-consumer bindings, development URLs and caching
remain disabled. Temporary content-free guard diagnostics and separately authorized transient capture
are governed by the [challenge diagnostic guide](coach-auth-guard-diagnostics.md) and
[final-request operation guide](coach-final-auth-diagnostics.md). Provider
standard abuse-monitoring retention remains as disclosed in `proxy/README.md`.

SQLite Durable Objects are supported on the [Workers Free plan](https://developers.cloudflare.com/durable-objects/platform/pricing/).
The deployed namespace required no paid-plan upgrade; account and namespace availability were
verified during the guarded stage/release and must be reconfirmed before any future operation.
Challenge/counter/alarm updates consume Free-plan storage operations; exceeding quotas must fail
closed. The existing zone-wide `/coach` WAF rate limit remains the upstream abuse boundary. A
genuine-device farm or a copied valid Apple purchase proof used by a genuine app can still abuse
service: there is no proof of the human Apple Account and no transaction/device exclusivity that
would break legitimate restores. App Attest does not make a compromised client or trusted operator
credential impossible to abuse.

## Apple prerequisites and secure intake

The following remain captain-verified prerequisites, not assumptions from the checked-in team or
bundle settings:

1. The existing Developer account's registered `com.reptoday.app` identifier supports App Attest;
   its actual App ID prefix is confirmed and the production signing profile includes the capability.
2. The existing App Store Connect production app's numeric app ID and canonical monthly/yearly
   auto-renewable subscription products are correct. A Production purchase/trial or TestFlight
   Sandbox purchase/trial can be restored on a capable physical iPhone for positive QA.
3. An existing authorized App Store Connect In-App Purchase API `.p8` private key, its key ID and
   issuer ID grant the required Production and Sandbox subscription-status operations. Do not
   create/search for credentials or a new paid account to fill an absence.
4. The existing authenticated Cloudflare account permits the SQLite namespace/migration while
   preserving the approved Worker, zone, domain and WAF controls. Missing authority blocks migration.

The prepared captain-only local command is `./tools/prepare-coach-runtime-keychain.sh`. It prompts
with hidden input for configuration identifiers and a native file picker for the **approved existing**
`.p8`; values go directly to macOS Security.framework. It preserves existing items, never searches
for a key, never prints values, never puts credentials in arguments/environment/files and performs no
deployment/API verification. `--check` checks item metadata only. Items use service
`com.reptoday.coach.production`, accounts `app-attest-app-prefix`, `app-store-app-id`,
`app-store-key-id`, `app-store-issuer-id`, and `app-store-private-key`, non-synchronizing and
device-local/unlocked. Intake is not platform authority, migration or live-QA evidence.

The deployed runtime has server-only `secret_text` bindings (`APP_ATTEST_APP_PREFIX`,
`APP_STORE_APP_ID`, `APP_STORE_KEY_ID`, `APP_STORE_ISSUER_ID`, `APP_STORE_PRIVATE_KEY`) through a
reviewed native Keychain boundary, preserving the provider/operator/WAF items. The migration config
contains no private values or account identifiers. Never insert them in the app, source, generated
Wrangler configuration, logs or status. The existing legacy deployment helper deliberately rejects
the new persistence binding; **do not use it to perform or roll back this migration**.

## Production, TestFlight and local QA

| Distribution | App Attest | Purchase environment | Current source | Operator-confirmed `cad34528` |
| --- | --- | --- | --- | --- |
| App Store, genuine capable device | Production | Production | Eligible after independent active-status verification | Eligible as before |
| TestFlight | Production | Sandbox | Eligible only through the matched Sandbox verification/status flow | Same matched Sandbox policy; device QA unverified |
| Xcode StoreKit configuration / Simulator | Unsupported or development attestation | Xcode / local testing | Fails closed | Fails closed |
| Development on a physical device | Development | Usually Sandbox | Fails the production App Attest gate | Fails closed |

Apple documents [production App Attest after distribution](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.devicecheck.appattest-environment)
and [Sandbox In-App Purchases in TestFlight](https://developer.apple.com/help/app-store-connect/test-a-beta-version/testing-subscriptions-and-in-app-purchases-in-testflight/).
The source uses the same public service and the same production App Attest verification for both
purchase environments. It does not trust a client-declared TestFlight channel and does not need a
client distribution boolean: Apple's signed transaction selects only Production or Sandbox, while
the existing App Attest verifier continues to reject development attestations. Broad fallback on an
API/verifier error, simulator bypass, Xcode/local evidence, local boolean grants and operator gates
in a binary remain prohibited. The separate schema probe remains diagnostic research and is not an
authorization input to this transaction-environment boundary.

Automated evidence uses offline verifier/API doubles, actual-library negative checks and local workerd
coverage. Deployment is operator-confirmed and ordinary Release is configured, but no signed
TestFlight build has proved its StoreKit JWS, production App Attest,
fresh Sandbox status, provider ordering or end-to-end model result. Do not claim live TestFlight
success until those distinct genuine-device checks are recorded against a matching deployed commit.

Active introductory free trials remain eligible without positive price checks; expired transactions,
billing retry and elapsed-expiry grace remain denied, consistent with the existing
`LiveStoreKitFacade.entitlement` rule. Restore/multiple-device access is preserved. Fresh online
verification can make Coach unavailable while cached on-device premium features continue offline.

## Local validation and migration plan

Final-request diagnostics, bounded filtering/readiness, and active-version **plus latest-settings**
restoration verification are covered by [the final-auth operation guide](coach-final-auth-diagnostics.md).
That guide is preparation only and grants no production authority.

Run `npm test`, `npm run typecheck` and `npm run test:runtime` inside `proxy/`, plus
`tools/test-coach-live-qa.sh`, `tools/test-coach-production-deploy.sh` and
`tools/test-coach-runtime-key-intake.sh`, `tools/test-coach-runtime-migration.sh` and
`tools/test-coach-runtime-client.sh`. Native tests use doubles and compile production entries
without executing credential/UI code. Real iOS client tests use explicit doubles; production
configuration constructs real Apple services and has no bypass switch.

The native shared-source harness executes the actual client/configuration/authentication and bounded
HTTP implementations with transport/Apple doubles. It symlinks actual AppState dependencies, rather
than replacing app behavior. It does not verify the iOS bundle's real configuration or DeviceCheck.
App-hosted Coach/view-model/context/gating/disclosure/deletion/configuration tests also run on iOS
Simulator. Follow `.github/workflows/ci.yml`: simulator app entitlements require certificate-free ad
hoc signing (`CODE_SIGNING_ALLOWED=YES CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY=-
DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER=`). Unsigned RepToday test hosts crash before
XCTest connects; an archived unchanged-source comparison reproduced that failure, then passed with
the CI flags. A minimal host without those entitlements passed unsigned. No app startup behavior
was changed to resolve this harness configuration issue.

Runtime tests run Wrangler-built bundles in installed Miniflare 5.20261217.1 (workerd 1.20261217.1) with actual SQLite atomic storage, at the compatibility date and flags production deploys with (2026-01-01, `nodejs_compat`).
`proxy/package.json` pins the same Miniflare release Wrangler 4.176.2 ships; the harness passes its Miniflare 4 style options through Miniflare's own `convertV4MiniflareOptions` and reads runtime console lines through `handleStructuredLogs`. A worker that hosts a Durable Object class declares it itself (`workerd-clock-skew.mjs`).
`proxy/test/workerd-auth.mjs` bundles its workerd scripts with the installed Wrangler (`deploy --dry-run`) and the same `coachWorkerBuild` settings (`tools/coach-runtime-migrate.mjs`) that production and staging deploy with, so the tests run the module graph that ships, `nodejs_compat` polyfills included.
The dry-run build uses a private Wrangler config home, so the operator login is never read, and points npm's registry at a closed local port; Wrangler 4.176.2's dry-run also completes with all outbound network denied.
Every outbound request from the runtime is intercepted by a local service; no external requests are allowed.
Apple's verifier dependency initializes randomness, so it imports inside a handler, never module scope.

**Native crypto in the Worker bundle.**
Wrangler 3.114.17's `nodejs_compat` preset passed only part of `node:crypto` through to workerd.
It replaced `createVerify`, `createSign`, `sign`, `verify` and the ciphers with stubs that throw `not implemented`.
node-app-attest verifies every assertion with `createVerify`, so every deployed Worker rejected every genuine assertion as `do_assertion/assertion_signature`.
The App Store Server API client signs its ES256 JWT through jwa's `createSign`, so the Premium check, which runs after the assertion, would have failed next.
The earlier esbuild test bundle resolved `node:crypto` natively, so the suite could not see either failure.
The first fix aliased `crypto` and `node:crypto` to a shim re-exporting workerd's native module.
The proxy now builds with Wrangler 4.176.2, whose preset (`@cloudflare/unenv-preset` 2.16.2) leaves `node:crypto` to workerd, so the alias and the shim are gone.
[`proxy/test/wrangler-bundles.mjs`](../proxy/test/wrangler-bundles.mjs) holds that line: `workerd-auth.mjs` first dry-runs every deployable configuration (`wrangler.toml`, `wrangler.runtime-auth.toml`, and the production, staging, staging-teardown and legacy configurations the operator tools generate).
It fails on any unenv `crypto.*` stub or bundled unenv crypto polyfill, and on a Coach bundle that does not import `createVerify` and the CommonJS module from the runtime's own `crypto`.
A negative control in the same run routes `node:crypto` back to unenv's polyfill through the real bundler and must be refused for `createVerify`, `createSign`, `sign` and `verify`.
The genuine-device fixture (`proxy/test/fixtures/device-assertion-2026-09-29.json`, staging key, no content) pins the enrolled certificate, credential and COSE key relationship in Node, then verifies the captured first-assertion signature primitive in both Node and the Wrangler-built bundle.
Every Wrangler build of the Coach Worker must take its settings from `coachWorkerBuild`; `proxy/wrangler.runtime-auth.toml` mirrors them for reference.
A deployed Worker gets the Wrangler 4 bundle only through a separately approved staging redeploy or production release, and returns to a Wrangler 3 bundle only by redeploying reverted source.

**Wrangler 4 deploy behavior.**
[`proxy/test/wrangler-deploy-contract.mjs`](../proxy/test/wrangler-deploy-contract.mjs) (part of `npm run test:runtime`) runs the installed Wrangler's real `deploy`, with the operator tools' own arguments, for the production, staging and teardown configurations against a local stand-in for the Cloudflare API, with synthetic logins and account, and pins what each sends.
Compared with Wrangler 3.114.17 on the same configurations:

- Wrangler 3 sent no Durable Object code update strategy; Wrangler 4 asks for deferred updates, keeping old code for up to 300 seconds, unless told otherwise.
  Every Coach configuration sets `durable_objects.code_update_strategy` to `immediate` (`DURABLE_OBJECT_CODE_UPDATE`), so a release's probes reach the code it released; that Cloudflare applies it at once is a live check.
- A version upload names `keep_bindings: ["secret_text", "secret_key"]`, so existing secrets are kept explicitly.
- The settings patch adds `tags: []`, and the `workers.dev` and preview state is always written, to the values each configuration already states.
- Wrangler also reads the script's secret names, settings and subdomain state before writing.
- Wrangler uploads the npm dependency list of a `package.json` that sits beside the deployed configuration.
  The operator tools write their configurations under `build/`, where there is none, so their uploads carry no list either way.
  `proxy/wrangler.runtime-auth.toml` does sit beside `proxy/package.json`, so its `dependencies_instrumentation` setting (off) is what keeps a hand deploy of it, which this runbook does not allow, from uploading the proxy's list.
  `coachWorkerBuild` carries the same setting, so a generated configuration matches that file and uploads no list wherever it is written.
  The contract places the production configuration beside a `package.json`: it uploads no list, and with the setting removed it uploads one.
- Wrangler 4 picks its login per directory: a profile bound (`wrangler auth activate`) to the configuration's directory or a parent wins over the default.
  The operator tools check the `config/default.toml` login, so every Wrangler deploy and tail they run passes `--profile default`; the contract binds another profile to a parent of every configuration and requires every request to carry the default login.
- Wrangler refuses a `deleted_classes` migration for a class the configuration never created, so the staging teardown configuration carries the full history.
  Against the deployed staging script it uploads the same single deletion step as before.
  With no staging script (the orphaned-namespace repair) Wrangler 4 can only send create-then-delete, where Wrangler 3 sent the deletion alone; which one Cloudflare accepts is a live check.

Wrangler 4 needs Node 22 or later, so the operator wrappers require Node 24 and CI's Coach job runs Node 24.

The official SDK API regression is resolved locally. The same pinned SDK, generated signing key,
bounded adapter and local response fixture passed in Node, while workerd initially failed before
service dispatch. Minimal responses passed with both Node and Miniflare Response classes. Isolated
request-option checks established that installed workerd rejects `redirect: "error"` during Request
construction; its [pinned implementation](https://github.com/cloudflare/workerd/blob/v1.20250718.0/src/workerd/api/http.c%2B%2B#L502)
specifies manual mode with a response-status check. The adapter now forces manual mode and rejects
all 3xx before reading/decoding the response, including when a caller asks to follow redirects.
The full runtime suite passes with actual SDK ES256 JWT verification, bounded local status transport,
foreign redirect rejection, negative Apple proofs and SQLite atomic replay. Re-run the bounded
Node/workerd comparison with `node test/workerd-auth.mjs --diagnose-apple-api` from `proxy/` using Node
24; output contains only observed phases and fixed local fixture counts.

The two environment origins follow Apple's
[App Store Server API documentation](https://developer.apple.com/documentation/appstoreserverapi)
and the installed library's pinned
[3.1.0 SDK source](https://github.com/apple/app-store-server-library-node/blob/v3.1.0/index.ts).
The native reviewed stage/release used the supported Wrangler deployment flow as recorded above.
Positive genuine Apple trust-chain/purchase checks remain unverified; any future server-source change
requires a matching newly reviewed held stage and release. Generated-key signatures and trusted
payload/API doubles do not prove a valid Apple production App Attest enrollment or Production/Sandbox
purchase.

The native migration boundary is `tools/migrate-coach-runtime.sh`, with a separate
[Keychain-only preflight](#keychain-only-preflight) and three production operations.
Current deployment status is recorded above; the commands below are a runbook,
not authority to repeat them. Before any future operation,
Firstmate must confirm captain authorization, reviewed committed source, Apple/account prerequisites,
existing Keychain items and production-device access; local compatibility checks do not grant that
authority or prove those prerequisites.
Use the installed Node 24 environment; the wrapper refuses other Node majors, dirty source or a
different task branch. Stage/release also require offline proxy unit/type/runtime checks to pass
before opening Keychain/UI or making a control-plane request. Hold-only rollback remains available
when runtime checks fail. The coordinator also refuses account/token overrides or OAuth expiry
within 20 minutes. It never refreshes or writes the shared Wrangler authentication file.

```sh
PATH="<installed Node 24 bin>:$PATH" ./tools/migrate-coach-runtime.sh --stage
PATH="<installed Node 24 bin>:$PATH" ./tools/migrate-coach-runtime.sh --release
PATH="<installed Node 24 bin>:$PATH" ./tools/migrate-coach-runtime.sh --hold
```

`--stage` confirms the sole authenticated account, existing active Free zone, explicit existing
Worker and already-attached approved domain before mutation. Existing hold/boundary/rate rules must
match; it never creates WAF capacity, attaches a hostname, edits DNS or purchases a plan. It enables
and verifies the hold first, then deploys through the installed supported Wrangler flow using only
public configuration. A public source revision binding pins subsequent release to the local
committed head. Only the approved SQLite class/binding/migration, server secrets, mode and public
revision are permitted, plus the explicit optional bindings described in the
[challenge diagnostic guide](coach-auth-guard-diagnostics.md) and
[final-request operation guide](coach-final-auth-diagnostics.md). It checks the official namespace API's `class`, `script` and `use_sqlite`
fields, exact migration tag, same namespace on repeat staging, disabled observability/tails/logpush,
and disabled development/preview URLs. Unknown/missing API fields stop rather than guessing.
The existing SQLite namespace was verified at stage/release. A future API/Free-quota refusal leaves
the hold; never create a replacement namespace or weaken the invariant.

Only the five **missing** Apple bindings are provisioned from the approved existing local items.
Provider/operator secrets must already exist and are preserved; no existing server secret is read,
replaced or rotated. It verifies all bindings again and **leaves the hostname held closed**. It
makes no endpoint/model request and performs no genuine Apple enrollment or purchase verification.
The native reader sends the enumerated items only through an anonymous child pipe, discards child
stderr, bounds input/output and accepts only the exact complete fixed transcript. Child stdout
containing any unexpected field/value is rejected in full. Secrets/configuration identifiers never
enter argv, environment, generated configuration, artifacts or status.

`--release` reads only the operator gate/WAF items, verifies the same committed source, complete
server bindings, SQLite namespace/migration and protections, then disables only the owned hold. It
executes bounded **no-model** probes: missing/wrong bearer -> 401, authorized malformed input -> 400,
and forged runtime proof -> 401. Failure immediately re-enables/verifies the hold; a failure to
re-hold is a distinct `rehold` blocker requiring immediate captain control-plane action. Success
means the protected origin was released; genuine Apple/model/semantic/shipped-client QA is pending.
Because the hold's removal can reach the edge after the API reports it, every release probe, including the forged proof, may absorb a hold-like edge denial (non-JSON 403, not redirected): at most four attempts per probe, 5 seconds apart, inside one shared 45-second deadline.
No expected status or body is relaxed, and any other mismatch stops at once.
A probe stop prints one fixed line before the usual stop, for example `gate: probe forged-proof failure json status 403 redirected no contract non-json`, naming the probe and safe response classes only.
The legacy deploy helper keeps its original first-probe-only retry.

`--hold` is the fail-closed rollback: read only the WAF item, reconfirm existing target/domain/rules,
enable/verify the hold, and preserve Worker code, namespace, enrolled keys/counters, bindings and
records. It can close an invalid Worker configuration without reading/uploading secrets or making
a model call. There is no raw legacy rollback, namespace/class deletion, data export, bulk erasure,
secret rotation or automatic fallback. A future code rollback must preserve the class/migration
and be reviewed independently. The legacy helper still rejects the persistence binding.

### Keychain-only preflight

For an explicitly authorized, attended check of local credential **read access**:

```sh
./tools/migrate-coach-runtime.sh --keychain-preflight
```

`--help` describes the modes and deadlines. Preflight accepts no additional arguments; combining it
with an operation, diagnostics, a second mode or credential arguments fails before any read.
It routes before the production branch/clean-tree gate, Node/OAuth checks, offline proxy tests or
coordinator construction. Only local Swift compilation and Python 3 supervision are needed.
Compilation writes the helper/module cache under `build/coach-runtime-migration`; the running
preflight has no persistent-write, coordinator, subprocess, network or deployment path.
The Python supervisor launches only the native helper's `--keychain-preflight` entry.

The original `RuntimeMigrationCredential.allCases` owns both selection and order. Each item goes
through the existing native Security/LAContext reader and AppKit presenter once, in normal order:
`openAI`, `clientGate`, `wafToken`, `appPrefix`, `appID`, `keyID`, `issuerID`, `privateKey`.
These are fixed category labels, not Keychain account names. Each returned value is reset and
released within a per-item autorelease pool before completion output or the next read. No bundle,
format validation, string conversion, credential length/hash, pipe or saved value is produced.
Best-effort reset does not establish forensic erasure of framework-managed or copy-on-write data.

The informational owner panel remains **Rep Today migration Keychain access**, now with the
preflight category and read-only purpose. macOS may separately identify the requester as
**coach-runtime-migrate**. The operator handles native consent; the tooling never automates
authorization, selects Always Allow, or changes credentials, ACLs or signing policy. Cancel on the
owner panel stops the entire run. The build path and signature/code identity matter: recompiling
or relocating this helper can change macOS's authorization decision. Success proves access only
for that built executable at that path in that attended session. It does not establish access for
another candidate/fallback binary, an earlier build, or a later production run.

Output has a closed schema: `preflight category=<fixed label|all> event=<fixed state>` plus
`elapsed_ms`, `read_elapsed_ms` and numeric `osstatus` or `unavailable`. Start/completion name the
item; a pending line appears every 5 seconds. No raw errors, accounts, OS logs or child stderr are
forwarded. A failure retains numeric Security OSStatus where available; a timeout never invents
one. Other modes retain their existing generic retrieval errors.

Native limits are **115 seconds per read and 585 seconds overall**, using monotonic time and a
100 ms watchdog on a queue independent of AppKit. On expiry or SIGINT/SIGTERM/SIGHUP, it invalidates
the pending LAContext, reports the stalled category, and exits even if Security has not returned.
The outer supervisor independently stops at **118 seconds per pending read or 595 seconds from
native launch**, sends TERM to its owned process group, waits at most 1 second, then KILL and
reaps with a further 1-second bound. Thus cancellation cleanup fits within 120 seconds for a
pending read and 597 seconds overall under a responsive OS. Compilation precedes these native
access budgets. The supervisor does not signal SecurityAgent or unrelated helpers. An OS that
cannot schedule or reap a killed process cannot offer a strict userspace wall-clock guarantee.
Exit codes: success `0`, invalid CLI `64`, read/protocol failure `78`, timeout `124`, cancellation
`130`. Any failure ends the run; there is no retry, fallthrough or resume into a production mode.

For a coordinated run requiring an exact already-built artifact, compile without accessing the
Keychain via `bash tools/test-coach-runtime-migration.sh`, record its source revision, executable
path and artifact hash, then invoke the same supervisor directly with the absolute helper path:
`python3 tools/coach-keychain-preflight.py /absolute/path/to/build/coach-runtime-migration/coach-runtime-migrate`.
This avoids rebuilding between the readiness notice and the attended check. It accepts only one
executable path and always supplies the single preflight flag. Keep live read outcomes in private
operator evidence; public change review should contain only synthetic results.

Synthetic verification: `bash tools/test-coach-runtime-migration.sh` exercises ordered/discarded
reads, all failure indices, closed output with nonsecret sentinels, both deadlines, the actual
AppKit presenter with injected readers, panel/signal cancellation, a blocked main queue, wrapper
isolation and unchanged deployment doubles. It compiles the real native entry without running it.
No CI test reads live credentials. Preflight does not verify credential validity at a provider,
resolve a production authentication failure, release an existing operational hold or authorize
deployment; those obligations retain their existing owner.

The explicit `CoachDeviceQA` preparation configuration now enables the public `/coach` origin
through per-configuration build settings with an empty binary secret and the production runtime
mode; see the ordinary build contract above. This preparation does not establish
signed-device readiness or service/model success. Follow `docs/coach-iphone-qa.md` for the
shared synthetic contexts, bounded local review and revision coordination. Only after separately
cleared signing/device readiness, verify on a genuine Production-purchase device or a genuine
TestFlight install with Sandbox Premium, against the matching deployed revision. At most
two paid prompts should cover why squats and pistol-squat form, using supplied non-identifying context
without fabricating or altering a workout; inspect their semantics locally without recording replies.
Also test copied proof/body/challenge/counter substitution, expired/revoked premium, concurrent
duplicates, metadata deletion, redirect rejection and offline/error UI recovery. Record only fixed
outcomes. A simulator cannot supply positive App Attest evidence.

The separate prepared operator command `./tools/validate-coach-live.sh` exercises the actual
`CoachProxyClient` and synthetic PRD contexts using the native operator gate, with at most two paid
calls and fixed-output validation. Its lexical signals are smoke evidence only; semantic correctness,
real shipped authentication and UI QA remain unverified. See `proxy/README.md` for the full boundary.

Local checkpoint (2026-09-16): 162 proxy unit tests, typecheck and the full actual-workerd suite
passed after the redirect-mode correction. The unchanged client/helper checks passed in the preceding
local phase: 38 actual shared-source native client tests passed; 145 selected app-hosted simulator tests passed, including actual
configured runtime-transport construction, invalid production-host variants, view-model/core/error
behavior, context/gating/disclosure, AppState and account-deletion cleanup. 57 legacy coordinator
checks, 37 runtime migration coordinator checks, native migration/intake/live-QA doubles and
production-entry compilation passed. Historical Debug app-host and Release simulator builds passed. At that checkpoint both built Info.plists had empty Coach endpoint
and binary secret and the exact runtime mode. Production App Attest is declared in the checked-in
entitlement source; signed entitlement extraction and genuine Developer account/profile authority
remain unverified. The official API regression is retained and passes against the local service;
it is not genuine Apple/model evidence. There were no real Security/UI, control-plane, endpoint or
paid model operations in these local continuations.

## Coach staging lane

The staging lane answers one question without a production outage: which server check rejects a genuine device's Coach request, or at which step it fails with `503 auth_unavailable`.
It is a separate, short-lived Worker, `reptoday-coach-staging`, at `https://reptoday-coach-staging.<account subdomain>.workers.dev/coach`, running the same `proxy/src/coach-auth-worker.js`.
It has no custom domain, route or WAF rule, and it never touches the production script, zone or domain.

**What differs from production:**
- **Storage:** its own SQLite `CoachAuthenticationState` namespace (same class and `coach-security-v1` migration), so production keys, counters and nonces are neither visible nor writable.
- **Gate secret:** a freshly generated `CLIENT_SHARED_SECRET`, used only here, so a staging challenge can never verify in production or the reverse.
- **Credentials:** only the five App Store items (`APP_ATTEST_APP_PREFIX`, `APP_STORE_APP_ID`, `APP_STORE_KEY_ID`, `APP_STORE_ISSUER_ID`, `APP_STORE_PRIVATE_KEY`), read through the existing native Keychain reader.
- **No model key:** a request that passes every check gets `500 {"error":"not_configured"}` from the Coach handler before any model call.
- **Rejection label:** `COACH_STAGING_LABELS=1` adds `X-RepToday-Coach-Diagnostic: <stage>/<reason>` to every `401 unauthorized`.
  The body stays exactly `{"error":"unauthorized"}`.
  The label is one pair from the closed final-auth and challenge vocabularies in [`coach-auth-diagnostics.js`](../proxy/src/coach-auth-diagnostics.js), and a Durable Object's inner label (for example `do_assertion/assertion_signature`) is passed back to the Worker.
- **Unavailable step label:** the same flag adds `X-RepToday-Coach-Diagnostic: worker_unavailable/<step>` to every `503 auth_unavailable`, naming the step that failed.
  The body stays exactly `{"error":"auth_unavailable"}`.
  The step is one of the closed `UNAVAILABLE_STEPS` in the same module:

  | Step | What failed |
  | --- | --- |
  | `config` | a required binding is missing or malformed, at the gateway or inside the Premium check |
  | `request` | reading or handling the request before any Durable Object call, such as a failed or stalled body stream |
  | `state` | the Durable Object call on a challenge, enrollment, reply or delete: it rejected, answered non-JSON, or answered `auth_unavailable` after an internal storage or parse failure |
  | `premium_verify` | loading Apple's library or verifying the presented transaction, including the Sandbox retry and its OCSP checks |
  | `premium_status` | the App Store Server API subscription status lookup, or reading its response |
  | `premium_current` | verifying the current `signedTransactionInfo` and evaluating the entitlement |
  | `deadline` | the 20-second gateway deadline, during the state call, during the Premium check, or found elapsed after it |
  | `handler` | the Coach handler (or the operator path's handler) threw |

  The Worker's own code sets the step as it enters each stage, and the Premium check names the live call it was in.
  Only that closed value is read: an exception's message, fields, Apple error text and request data never reach the header, and an unknown value adds no header.
  The vocabulary follows the 2026-09-29 production 503 diagnosis (`state`, `premium_verify`, `premium_status`, `premium_current`, `deadline`, `handler`) and adds `config` and `request` so that every 503 path names a step.
  It reuses the 401 header and its `<stage>/<reason>` shape, with the fixed stage `worker_unavailable`, so the staging app's existing closed-vocabulary check covers it.
  The Durable Object's own 503 carries no inner label; the gateway reports it as `state`.
- **Origin:** `COACH_STAGING_ORIGIN` makes the Worker serve only its own workers.dev URL; an unexpected value serves nothing.

**Why it cannot reach production:**
- Production `runtimeConfig` never emits `COACH_STAGING_*`, and `checkRuntimeSettings` rejects any unknown binding during stage, release and verification (`tools/coach-runtime-migrate.test.mjs` pins both staging names).
- Without the bindings, production responses are byte-identical: `proxy/test/coach-staging-labels.test.js` covers the 401 paths and `proxy/test/coach-unavailable-labels.test.js` every 503 path, also with invalid flag values.

**The iOS staging build:**
- The `RepTodayCoachStaging` scheme builds the release-optimized `CoachStaging` configuration with no local StoreKit file, so a real Sandbox purchase and production App Attest are used.
  Its archive action always produces Release.
- Client code for the lane exists only under `COACH_STAGING`; the native staging test harness sets that condition explicitly.
  It posts to the staging URL but still signs the production protocol origin, so App Attest payload bytes match production.
  It keeps its own key id (`coachStagingAppAttestKeyV2`), so the production key is untouched; this diagnostic capture version ignores the earlier V1 staging key and enrolls once before its first assertion.
  It appends the label to the existing line, for example `[RepTodayCoach] transport=runtime endpoint=other stage=http category=http status=401 error=unauthorized label=worker_premium/status_match`, or `... status=503 error=auth_unavailable label=worker_unavailable/premium_status` for an unavailable step.
- Release excludes all of it: `tools/archive-release.sh` archives only Release, and `tools/inspect-coach-qa-build.py` rejects a Release executable containing the staging markers.
- The account's workers.dev subdomain is not committed.
  After deploy, put `REPTODAY_COACH_STAGING_SUBDOMAIN = <subdomain>` in the untracked `ios/RepToday/Config/CoachStaging.local.xcconfig`.
  Without it the staging endpoint is invalid and the Coach stays unavailable.

**Operation:**
- `tools/coach-staging.sh --deploy` needs separate captain approval, a clean committed checkout, Node 24, a Wrangler login with more than 20 minutes left, the offline proxy gate, and five Keychain approvals.
  Deploy always starts from a fully torn-down staging state: before staging the Worker or writing any secret, it stops with `blocked: present` if the staging script, a namespace owned by it, or a custom domain targeting it already exists; run `tools/coach-staging.sh --teardown` first.
  It prints `confirmed`, the `deployed` line with the staging URL, and `verified` after checking exact bindings, its own namespace, no custom domain, and both labelled no-model probes.
- The captain runs `RepTodayCoachStaging` on the phone and sends one message.
  The first send enrolls a fresh staging key.
  The failure line then names the rejecting guard, or the failing step of a `503 auth_unavailable`, or the send gets `500 not_configured` because every check passed.
- `tools/coach-staging.sh --teardown` needs its own captain approval. It detaches any exact staging custom domain, removes the staging Durable Object namespace through a non-public deletion migration, force-deletes the staging script and secrets, then rechecks all three surfaces and confirms every production identity is unchanged. It also repairs an orphan namespace or domain when the staging script is already absent, and refuses any artifact that overlaps the production script, namespace or `coach.reptoday.app` before mutation.
  `--inspect` is read-only.
- A labelled 401 identifies the guard for this device and purchase.
  A staging pass points instead at production-only state such as the existing production key record.
  Staging cannot prove that production is healthy.

**Assertion digests:**
When staging rejects a final request at `do_assertion/*`, it also returns `X-RepToday-Coach-Assertion-Digest: payload=<16 hex> body=<16 hex> transaction=<16 hex> challenge=<8>`.
The payload value is a prefix of SHA-256 of the payload the server rebuilt; the body and transaction values are prefixes of the full SHA-256 digests received in the assertion envelope; and the challenge value is its first eight characters.
The values are shortened because the Durable Object reply is bounded to 256 bytes.
The staging app logs the matching line of what it signed (`[RepTodayCoach] staging signed ...`), the full `clientDataHash`, the assertion, and the enrollment attestation in chunks of at most 800 characters.
Comparing the two lines names the differing input; the assertion and attestation allow the signature to be checked offline.
The server header contains only non-secret digest prefixes and exists only with `COACH_STAGING_LABELS=1`; the device evidence exists only under `COACH_STAGING` and is emitted for the captain's offline check.
Ordinary Debug and Release builds omit this code by compilation condition, and Release inspection rejects an executable containing the staging digest marker.

Offline gate: `bash tools/test-coach-staging.sh` (coordinator doubles, native reader scope, closed transcript and credential-only-on-stdin pipe), run inside `tools/test-coach-final-diagnostics.sh`.
