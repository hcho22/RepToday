# Rep Today telemetry sink (US-T03) and account data (M3)

This deployment holds two backends that share no table: the anonymous telemetry sink described first, and, since M3, the users' account data (see "Account data (M3, ADR-0016)" below), which since M4 includes the Coach agent and the Premium entitlement (see "The Coach agent and the Premium entitlement (M4, ADR-0017)").

The whole analytics backend: **one immutable evidence table, one idempotent-insert mutation, one HTTP route** - guarded, since US-T14, by a shared-secret check and a per-caller throttle over an ephemeral `rateLimits` helper table swept by a cleanup cron (see "Abuse guard" below).
The Waitlist landing pages' two anonymous events have a second, separate route and insert mutation into the same table, with its own guard (US-WL05, "Web events" below).

It exists so the anonymous funnel events defined in the event-metric schema have
somewhere to land during the 90-day PMF test.
The client that fills it is `LiveAnalyticsService` (US-T04, landed), which reaches this deployment
with a plain `URLSession` POST and **no Convex SDK** - the US-T01 spike returned a no-go on
`convex-swift` because it ships an arm64-only xcframework that would break every Simulator-hosted
test suite in this repo on an Intel host (`artifacts/reports/US-T01/spike-note.md`).
The wire now has both ends, the wire itself, and - since US-T07 - its **first production callers**:
`RepTodayApp.init()` emits the three app-entry events (`app_install`, `day7_return`, `day30_return`)
through `AppEntryTelemetry.eventsForLaunch(...)`, and US-T08 added the second call site - the
onboarding flow emits `onboarding_started` and `onboarding_completed` through `OnboardingViewModel`,
and US-T09 added the third - `ReadyView`'s view model emits `ready_screen_shown` with a measured `generation_ms`,
and US-T10 added the next three - the active-session player's `session_started`, `session_completed`, and `session_abandoned` lifecycle events,
and US-T11 added the weekly rollup's `week_active`, emitted once per active week from `SessionCompletionService`,
and US-T12 added the last three - the monetization funnel's `paywall_shown`, `trial_started`, and direct-purchase `subscribe` on the paywall (`PaywallViewModel`); the StoreKit trial-conversion follow-up adds the same canonical `subscribe` at the verified first paid renewal (`TrialConversionObserver`).
That covers **all 13 registered event names**. So `record(_:)` is now
called at app entry, through onboarding, on the Ready Screen, across the session lifecycle, on the weekly rollup, on the paywall, and from the app-lifetime StoreKit transaction listener. Release archives now target production deployment `sensible-spider-810`; the matching abuse-deterrence token is injected from the captain-owned macOS Keychain by `tools/archive-release.sh`, never committed. A missing endpoint or token still resolves
`NoOpAnalyticsService`,
while a Debug build that carries the dev token (see "Abuse guard" below) does land its app-entry
events here on a genuine first launch. The other caller is
US-T06's `#if DEBUG`, launch-argument-gated XCUITest probe, which normally has its own in-process
interceptor in front of it; pointed at a real deployment deliberately, as the US-T06 validation run
did, it writes ordinary rows here, so probe rows are a thing this table can contain and are deleted
by hand afterwards.
It also has a consent gate in front of it (US-T06, landed): the transport re-reads the user's
`AppState.analyticsEnabled` flag at enqueue and immediately before each send. Opting out advances
a persisted consent generation, cancels/discards pending work, and makes every pre-opt-out outbox
row permanently ineligible even after re-enabling. This table therefore only ever receives rows
from installs that had not opted out when a request began. That is a **client-side** gate and this sink
knows nothing about it - it has no notion of consent, and no way to tell an install that opted out
from one that never ran. An install is simply absent, and this table cannot say which it was.
Which deployment the app talks to is a per-configuration build setting
(`REPTODAY_ANALYTICS_ENDPOINT` in `ios/RepToday/project.yml`): Debug points at the dev deployment and
Release at production deployment `sensible-spider-810`. Neither deployment's token is committed;
"A client-embedded shared secret" below owns how each reaches a build.
That is why the HTTP action below is load-bearing rather than convenience: it is the client's only
entry point.
It is now the *sink's* only entry point for app events too (the landing pages' web events have their own, `POST /webEvent`), which this file previously claimed before it was true:
`logEvent` was a public mutation until review caught it, so the deployment's own
`.convex.cloud/api/mutation` endpoint was a second, undocumented way in that skipped every check the
action performs. It is an `internalMutation` now - see below.

## Client delivery contract

`LiveAnalyticsService.record(_:)` is synchronous and non-throwing. With consent enabled it transfers
the event into a bounded queue-owned front buffer and acquires an iOS `beginBackgroundTask`
assertion before returning. The queue encodes and atomically persists the event to its small
Application Support outbox asynchronously, so product flows wait on neither storage nor network.
It then sends independently through the existing ephemeral `URLSession`, under a separate
background assertion so an exit-adjacent POST can finish through ordinary suspension. If that send
assertion expires, it cancels the request and leaves the row durable. App launch, foregrounding, and
later accepted events provide bounded recovery triggers.

The resource and retry bounds are deliberately short:

- at most **50 pending events**, evicting the oldest when full;
- at most **3 outbox-persistence attempts per accepted batch** before explicit retirement;
- at most **3 delivery attempts per event** and **7 days** of age;
- at most **4 deliveries per drain trigger**;
- a **10-second** request timeout, with no connectivity wait;
- transport failures plus `408`, `429`, and `5xx` are retryable; other `4xx` responses are
  permanent. Neither kind surfaces as a product failure.

Every accepted event receives one random `eventId`, stored in the encoded outbox body and reused
unchanged on every attempt. The mutation's indexed idempotency check means a replay after "insert
committed, response interrupted" still contributes one evidence row.

## Backend-first Release gate

The indexed idempotent mutation must be deployed to production before any archive containing the
durable client is distributed. `tools/archive-release.sh` enforces that ordering before invoking
`xcodebuild`: it runs `tools/validate-production-telemetry.sh`, which POSTs the identical stable
`eventId` twice and requires two `204` responses but exactly one production row. A production sink
that ignores `eventId` therefore stops the archive before a client can be built for distribution.

The live check requires the repository's Convex CLI dependencies, the captain-owned Keychain token,
and access to deployment `sensible-spider-810`. Deploy `convex/schema.ts`, `convex/events.ts`, and
`convex/http.ts` first; only a passing live replay check unlocks the private archive path. The source
change that introduced this gate did not deploy or validate production itself.

Consent is authoritative at acceptance, persistence, and send. Every outbox row captures the persisted consent
generation; a true-to-false Settings transition advances that generation synchronously, cancels
in-flight work, and discards pending rows. A pre-opt-out row can therefore never become eligible
again if analytics is re-enabled. When the endpoint or secret is unusable, the container resolves
`NoOpAnalyticsService` before constructing a session or outbox, so the raw Release path remains
fully inert.

## Non-goal: no analysis in the backend

**The sink is dumb by design.**
There is no funnel modelling, no aggregation, and no cohort math. The only deduplication is
transport idempotency: the sink indexes a client-generated `eventId` and treats a retry as the same
insert. The evidence table also has the operational `installId` selection index used by
reconciliation; neither index encodes or precomputes a metric.
Every kill-criterion metric (K1-K8) is derivable from raw rows by a query written later, so keeping
the backend dumb keeps the analysis revisable - a funnel baked into the write path would be a
threshold decision made before there is any data to make it against.

## Table: `events`

`convex/schema.ts`. The evidence table: six fields plus `by_eventId` for idempotent delivery and
`by_installId` for reconciliation and production validation. (`schema.ts` also defines the ephemeral `rateLimits`
helper US-T14 added - a throttle counter store, not an evidence surface; see "Abuse guard" below.)

| Field       | Type         | Meaning |
|-------------|--------------|---------|
| `eventId`   | `v.optional(v.string())` | Client-generated idempotency key, stable across retries. The current durable client always supplies it; optionality preserves older rows and requests from already-shipped one-shot clients. |
| `name`      | `v.string()` | One of the 13 pre-registered event names (below), or one of the two Waitlist web events (see "Web events"). |
| `installId` | `v.string()` | Random per-install identifier (US-T05), or the one reserved value `web` every web-event row carries. Never a user identity - no email, IDFA, or Sign in with Apple id ever reaches here. |
| `clientTs`  | `v.number()` | Client-side timestamp, ms since the Unix epoch. |
| `serverTs`  | `v.number()` | Server-received timestamp, ms since the Unix epoch, stamped by the mutation. |
| `props`     | `v.any()`    | The event's non-identifying property bag, stored exactly as it arrived. |

## Mutation: `events:logEvent` (internal)

`convex/events.ts`.
It first counts the request against its caller's rate limit (see "Per-caller rate limiting" below) and stops there when the caller is over a ceiling.
Then it is insert-only and idempotent when `eventId` is present: a replay is accepted without a second row; otherwise it validates, stamps `serverTs = Date.now()` and inserts one row.
The count, the indexed lookup and the insert share one serializable mutation, so concurrent replays cannot both insert.
A missing id retains the legacy insert-on-every-request behavior solely for already-shipped one-shot clients.
Existing evidence rows are never updated.

```
logEvent({ eventId?, name, installId, clientTs, props, sourceIp, nowMs })
  -> { limitedBy: "install" | "ip" | null, rejected: string | null }
```

`limitedBy` names the ceiling a refused caller is over, `rejected` says what is wrong with its property bag, and both are `null` when the event is stored.
`sourceIp` and `nowMs` are for the rate limit only and are never stored on the event.

It is declared with `internalMutation`, so it is **not** callable from outside the deployment: the
HTTP action below reaches it as `internal.events.logEvent`, and nothing else calls it at all.
That matters because a public Convex function is exposed on `POST <deployment>.convex.cloud/api/mutation`,
and `.convex.cloud` shares its slug with the `.convex.site` origin a shipped client already carries -
so a public `logEvent` would be a second entry point reachable by anyone who read the URL out of the
binary, and one that bypasses every boundary check in `convex/http.ts`. It was public until review
caught it, and a direct call did write a row with an empty `installId` and a `clientTs` of `0`. The
empty `installId` is precisely what the action refuses - it is the cohort key K4 counts unique
installs by, and a blank one collapses every such row into one phantom install. The `clientTs` of
`0` is *not*: the action checks presence and kind only, so `0` is a finite JSON number and would
land through `POST /logEvent` too, as would any other finite absurdity. That is the pinned scope,
not an oversight - see "Validation - and only this validation" below. Making the mutation internal
is what makes "the HTTP action is the only entry point" a fact rather than a description of intent.

### The 13 event names are a wire contract

`name` is a `v.union` of exactly these string literals, which are the raw values of
`AnalyticsEventName` in `ios/RepToday/RepToday/Models/AnalyticsEvent.swift`:

```
app_install          onboarding_started   onboarding_completed  ready_screen_shown
session_started      session_completed    session_abandoned     day7_return
day30_return         week_active          paywall_shown         trial_started
subscribe
```

The two web-side events from the schema (`landing_page_view`, `waitlist_signup`) are deliberately
absent from this list: they are not app events, and `POST /logEvent` rejects both. They arrive on a
separate route, `POST /webEvent` (see "Web events").
Changing a raw value on either side without the other breaks the contract; the case *names* on the
Swift side may be refactored freely, the strings may not.

### Validation - and only this validation

"Basic input validation only" is an acceptance criterion, so `logEvent` rejects exactly two things
and inspects nothing else:

1. **An unknown event name** - the `v.union` above.
2. **An oversized property bag** - more than **32 keys** or more than **4096 UTF-8 bytes**
   serialized. (A `props` that is a non-null non-object is rejected under the same rule: a bag that
   is not a bag has no size, so that is the precondition the size check is measured against rather
   than a shape check of its own. A `props` of `null` never reaches it - the action treats it as
   absent, deliberately; see the `POST /logEvent` section below.)

Rationale for those numbers: the largest bag any real event carries is `session_completed` with
four small scalar keys (~120 bytes serialized), so both caps sit roughly two orders of magnitude
above anything the app legitimately sends - they stop a malformed or hostile client from poisoning
the table without ever policing a legitimate payload's shape.
The byte count is UTF-8 (`TextEncoder`), not `String.length`, which counts UTF-16 code units and
would undercount a non-ASCII bag against a limit called "bytes".

There is no schema check on individual property keys or types. Property vocabularies are expected
to move during the PMF test, and a write-path check would turn every such move into a deploy.

The HTTP action adds to that list, and the additions are enumerated rather than summarised. First,
the body's counted fields must be **present and of the right kind** before they are handed to the
mutation - `installId` a non-empty string, `name` one of the 13, and `clientTs` an actual JSON number
(a numeric *string* like `"1e3"` is refused, not coerced). `eventId` may be absent only for
compatibility with already-shipped one-shot clients; the current durable client always includes it,
and when present it must be a non-empty string.
That is not a third rule so much as the same one applied where untrusted input enters: coercing a
missing or wrong-kind field with `String(...)` / `Number(...)` would write the literal string
`"undefined"`, `NaN`, or a silently reinterpreted `"0x1f"` into the two columns the whole funnel is
counted on (`installId` is the cohort key K4 counts unique installs by; `clientTs` is what K1 is
timed from), and such a row looks valid while being junk - worse than no row at all.
That constrains presence and kind: no format or UUID-shape check, nothing about what a legitimate
value contains.
Read that literally rather than as a promise of plausibility. A `clientTs` of `0`, or of `1e300`,
is a finite JSON number and lands - the check rules out the *missing* and *wrong-kind* cases
(`undefined`, `NaN`, `"1e3"`), not implausible ones. Range and sanity belong to a query written
later against the raw rows, where they can be revised without a deploy, which is the same reason
the sink is dumb everywhere else.

**Three size caps at the HTTP boundary** (`MAX_EVENT_ID_BYTES`, `MAX_INSTALL_ID_BYTES`, and
`MAX_REQUEST_BODY_BYTES` in `http.ts`):

3. **An `eventId` over 64 UTF-8 bytes.** The live client uses a UUIDv4 (36 ASCII characters), with
   room left for a different random-id shape but not an unbounded evidence row.
4. **An `installId` over 64 UTF-8 bytes.** US-T05's identifier is a UUIDv4 - 36 ASCII characters -
   so the bound sits well clear of a legitimate value while leaving room for a differently-shaped
   anonymous id. It is a **length** bound and nothing more: `"not-a-uuid"` is accepted, because
   policing the identifier's *shape* would forbid a future story from changing it.
5. **A request body over 64 KiB**, checked on the raw bytes before the body is even parsed. 64 KiB
   is an order of magnitude above the 4096-byte `props` cap plus that identifier, so across the
   range a real client could send it does not pre-empt the mutation's own, more specific rejection -
   a 5 KiB bag still comes back told which limit it broke. That is not an absolute ordering, and the
   suite asserts the other side of it too: a bag past 64 KiB is answered by *this* cap rather than
   the `props` one, which is still a caller's `400`, just the less specific of the two. And it is
   far below any bound Convex applies to a function's arguments, so serialization can no longer be
   reached by size.

All three are the same `400`-and-no-insert as every other caller fault. The install/body limits
closed gaps this file used to carry as accepted; see "What used to be a gap here" below.

The action also hands the assembled arguments to the Convex SDK's own `convexToJson` before calling
the mutation. That is a **classification**, not a rejection: `ctx.runMutation` runs the same
serializer anyway, so a `props` field name it refuses - one starting with `$`, one carrying a
non-ASCII or control character, or one over 1024 characters - is already refused today; it simply
threw a plain `Error` and so was reported as *our* `500` rather than the caller's `400`. Borrowing
the SDK's function instead of restating its rule means this can never drift from what Convex
actually enforces, and it inspects field names only - the per-key and per-type checks of `props`
above stay absent.

`logEvent` **returns** its own rejections and never throws them, which is what lets the action tell a rejection it asked for apart from a failure it did not - see the status codes below.
It also keeps them counted: a throw rolls back the whole mutation, the rate-limit count included, so a caller could send oversized bags without ever reaching its ceiling.

### What used to be a gap here, and what is left of it

US-T03 shipped two size gaps knowingly, on the reasoning that no client could reach this endpoint
yet. **US-T04 closed both**, and probed each against the real dev deployment before and after
(`artifacts/reports/US-T04/validation.md`). Two of the observations corrected what this file used to
predict, so they are recorded rather than quietly overwritten:

- `installId` was an unbounded `v.string()` while `props` was capped, and this file predicted that a
  multi-hundred-KB identifier would fail at the insert and be misreported as a `500`. It did not: a
  **300 KB `installId` was accepted and inserted a 300 KB row**, because Convex's document limit is
  around 1 MB. The false-outage `500` only began at ~1.5 MB. So the gap was worse than written up -
  not a misclassified status but a real row in the evidence table, through the one field with no
  ceiling. Both cases now answer `400`.
- The `props` caps live inside the mutation, so they run only once `ctx.runMutation` has serialized
  its arguments, and a bag past Convex's argument bound therefore failed during serialization as a
  plain `Error` and answered `500` - letting a caller manufacture the sink's only outage signal.
  That reproduced, but **at ~24 MB, not the ~8 MiB this file used to cite**: 3 MB and 16 MB bags
  both came back as the mutation's own `400`. The concern was real and the number was not.

**The residual that remains is narrower, and is stated here in full rather than as its cheapest
example.** The `convexToJson` pre-pass is a *field-name* classifier and nothing more: the SDK's
`validateObjectField` checks a name's length against 1024, a leading `$`, and non-ASCII or control
characters, and `convexToJson` recurses without a depth guard. It therefore says nothing about
nesting depth, about value shapes, or about any other rule Convex applies to a value itself.
A `props` nested more than 64 levels deep breaks one of those and can be well under 1 KB, so it passes the name check and the body cap.
Convex then refuses it as the mutation's *arguments*, before `logEvent` runs, and it lands on the `500` branch.
That is left open deliberately: closing it would mean the per-key and per-type validation of `props` the story forbids, and property vocabularies are expected to move during the PMF test.
It is also the one boundary behaviour the automated suite cannot assert, because `convex-test` does not enforce the nesting limit - the suite reaches the `500` branch by substituting a mutation that throws instead.
So: the `400` side is exactly the set of rules this sink states for itself, plus the one it borrows, plus the three size caps, evaluated where they are - and a caller fault that only another of Convex's own rules catches is still reported as ours.
Note that when reading `500`s during the PMF test; do not read this as a promise that every caller fault is a `400`.

Relatedly, the route below used to be entirely unauthenticated and unmetered - the caps were
per-row, not per-caller, so anyone who read the `.convex.site` URL out of a shipped binary could add
rows indistinguishable from real ones. **US-T14 closed that**, with a shared-secret check and
per-caller rate limiting; see "Abuse guard" below. Both raise the *cost* of a flood rather than
making one impossible, and that honest limit is stated there in full.

## Abuse guard (US-T14): a shared secret and per-caller rate limiting

The `POST /logEvent` route is public and internet-reachable, and it feeds the table the launch
checkpoint reads kill criteria K1/K2/K4 off. A stranger who found the URL could flood it with junk
rows and poison that read. US-T14 raises the cost of doing so with two checks: the action compares
the secret before it calls any mutation, and `logEvent` checks the rate limit before it touches the
`events` table. A rejected request never inserts a row.

### 1. A client-embedded shared secret

Every `POST` must carry the shared secret on the `X-RepToday-Analytics-Secret` header. The action
compares it (constant-time) against the deployment's `ANALYTICS_SHARED_SECRET` environment variable:

```bash
npx convex env set ANALYTICS_SHARED_SECRET <the-secret>   # per deployment; never committed to Convex
```

The client sources the same value from the `REPTODAY_ANALYTICS_SECRET` build setting, expanded
into `Info.plist`. No configuration commits a value for it: this repository is treated as public (its visibility has
changed before), so the value never enters `ios/RepToday/project.yml`, a tracked xcconfig or the generated project,
and CI fails if one does (`tools/check-no-committed-telemetry-secret.py`). Both values reach a build by the same
route, each with its own item: an item in the macOS login Keychain is written to a private mode-600
xcconfig.

| Build | Keychain item (service / account) | Deployment | How the xcconfig reaches the build |
|---|---|---|---|
| Release | `com.reptoday.analytics.production` / `release-archive` | `sensible-spider-810` | `tools/archive-release.sh` writes a temporary file, passes it with `-xcconfig`, filters the value out of `xcodebuild`'s output and removes the file |
| Debug | `com.reptoday.analytics.development` / `debug-build` | `courteous-dogfish-560` | `tools/dev-telemetry-secret.sh install` writes the untracked `ios/RepToday/Config/DebugTelemetry.local.xcconfig`, which `Config/DebugTelemetry.xcconfig` optionally includes |

The build setting and the target deployment's environment variable must match.
A build made without its Keychain item has an empty secret and is inert and nonfatal: `LiveAnalyticsService.configured(...)` returns `nil`, the container wires `NoOpAnalyticsService`, and no usage data is sent at all, rather than sent and refused.
That is every Debug build on a fresh clone and every CI run; such a build still builds, runs and passes its tests, and shows the user nothing.

#### The dev secret on a Mac

The dev secret lives in two places only: the dev deployment's `ANALYTICS_SHARED_SECRET` and the login Keychain of the one Mac that holds it.
`tools/dev-telemetry-secret.sh` never prints a value (`verify` and `rotate` report the sink's answers as HTTP status codes), and both of those name their target deployment first and stop if it is the Release one.

```bash
tools/dev-telemetry-secret.sh install   # Keychain -> the untracked xcconfig; once per checkout
tools/dev-telemetry-secret.sh verify    # Keychain value 204; no value and a wrong value 401
npm ci                                  # the Convex CLI, used by rotate
npx convex login                        # once; needs access to the hcho22/reptoday-telemetry project
tools/dev-telemetry-secret.sh rotate    # new random 32-byte value in the Keychain and on dev
```

A Debug build with usage data on, in the Simulator or on a phone: run `install` in the checkout once, then build and run the `RepToday` scheme in Debug from Xcode or `xcodebuild` as usual.
The secret is read when the app is built, so an app built before `install`, or before a rotation, has to be rebuilt.
A Mac without the Keychain item has no dev secret; its Debug builds work and send nothing.

`rotate` makes every already-built Debug app be refused with `401`; run `install` in each checkout again, then rebuild.
If the Keychain value is ever lost, `rotate` replaces it.

The dev secret was committed to this repository until 2026-10-13 and that value is still readable in git history.
History was not rewritten.
The rotation recorded in `artifacts/reports/dev-telemetry-secret-rotation/validation.md` made that value useless: the dev deployment refuses it.

- A **missing or wrong** secret is a caller fault: **`401`**, no insert. Never `5xx`, so it never
  looks like a sink outage on the `4xx`/`5xx` signal a human watches during the PMF test.
- **The deployment having no secret configured at all is *our* fault, and the action fails closed:
  `500`, no insert, logged loudly.** An unguarded sink silently taking writes is the exact failure
  this story prevents, so a visible failure is deliberately chosen over a silent hole. Setting
  `ANALYTICS_SHARED_SECRET` on the deployment is therefore a precondition for the route to serve at
  all.

**This is a cost-raiser, not a guarantee, and saying so is a US-T14 acceptance criterion.** The
secret is embedded in the shipped app binary, so anyone willing to unpack the app can extract it. It
stops opportunistic flooding of a freshly-discovered endpoint URL - the case this guard exists for -
but it does **not** stop a determined attacker who reads the secret out of the binary.

### 2. Per-caller rate limiting

`convex/rateLimit.ts`.
`logEvent` calls `checkAndBump` first, inside its own transaction; a request over the ceiling is a **`429`** with no insert.
The whole read-increment-compare is part of one serializable Convex mutation, so two concurrent floods for one key cannot both slip under the ceiling.
It is a plain function rather than a mutation of its own because Convex bills every function an action runs: an event costs two calls, the HTTP action and `logEvent`.

What is counted is every request that reaches `logEvent`: stored, replayed, over the ceiling or refused for its property bag.
A request the action refuses, and one Convex refuses before `logEvent` runs (a `props` field name it cannot store, a bag nested more than 64 levels deep), stores nothing and is not counted.
If the insert itself fails, its count is undone with it, so the client's retry after a `500` is counted once.

- **Keyed on the per-install identifier** carried in the request body (the primary key), **with the
  coarse source IP as a backstop** (`x-forwarded-for`'s first hop, or `cf-connecting-ip`). The two
  get different ceilings, since shared egress (corporate/carrier NAT) puts many legitimate installs
  behind one IP:

  | Key | Ceiling | Window |
  |-----|---------|--------|
  | per-install id | `MAX_EVENTS_PER_INSTALL_PER_WINDOW` (60) | 60 s |
  | source IP (backstop) | `MAX_EVENTS_PER_IP_PER_WINDOW` (600) | 60 s |

  A real client emits on the order of ten events in a busy minute, so the per-install ceiling is
  generous headroom, not a real-usage limit.
- **The shared secret is never a rate-limit key.** Every client build embeds the same secret, so
  keying on it would collapse the whole user base into one bucket - throttling everyone while
  stopping nothing.
- The window is anchored to **server** time, never the client-supplied `clientTs` (which a flooder
  controls and could pin to keep landing in a fresh window).

**Also a cost-raiser, and the honest limit is the same shape.** The per-install identifier is
generated by the client and freely rotatable, so a determined abuser can mint unlimited fresh ones
and stay under the per-install ceiling forever. The source IP is the only key the client does not
choose - and even that is weakened by proxies and shared egress. So per-install keying stops
accidental floods and casual abuse, not a determined attacker.

### The counter store (`rateLimits`) is not a second evidence surface

FR-6 permits the throttle state in exactly one of two shapes; this uses the first, a **dedicated
helper table**. It is `schema.ts`'s `rateLimits` table and nothing wider. It carries **no identity**
(a `bucketKey` is a coarse throttle key, not a person), accumulates **no history** (each row is one
`<scope>:<identity>:<windowStart>` window and is deleted once that window rolls), is read **only** by
the throttle check, and is **not** part of the K1/K2/K4 evidence base. A scheduled cron
(`convex/crons.ts`, every 5 minutes, `internal.rateLimit.reclaimExpired`) reclaims expired rows in
bounded batches (`RECLAIM_BATCH` = 2000) **off the request path**, and, crucially, the throttle's hot
path (`checkAndBump`) does **only** point operations on the caller's own bucket, never a scan or
delete across a shared range, so concurrent requests from different installs never contend under
Convex's optimistic concurrency (an earlier per-request sweep did, and could fail closed under exactly
the concurrent launch load the guard exists to survive). Reclamation is therefore **best-effort at a
fixed cadence rather than instant**.
A run that deletes a full batch schedules the next one at once, so one timer run clears a backlog of any
size.
That is what keeps up with a flood, not the batch size: one source is not held to
`MAX_EVENTS_PER_IP_PER_WINDOW` (600) rows a minute, because a refused request has still written its own
install row, so 2,500 requests from one address with a fresh install id each leave 2,501 rows.
Every timer run is a billed function call whether or not it finds a row: 8,640 in 30 days on each
deployment.
An IP address is kept for up to its one-minute window plus the interval, so about 6 minutes; the privacy
page (`gtm/03-site/privacy.html`, section 7) says normally less than ten.
Publish that page before deploying a longer interval.
A *sustained* flood can still let this table grow between two timer runs.
That is an accepted residual, not a hole: these rows are tiny and never an evidence surface, the
`events` table's own rate limit is unaffected regardless, and a sustained or massively-distributed flood
is the determined-attacker case this guard explicitly does not defend against - the same cost-raiser
framing that governs the secret and the client-rotatable install id.
Its two indexes (by key and by window) support those operational point lookups and sweeps; the
evidence table's `by_eventId` and `by_installId` indexes similarly support idempotent delivery and
reconciliation/production validation. "The sink stays dumb" means neither table performs analysis.
The `events` row is one immutable evidence record, now with transport-only `eventId` beside the five
analytic columns (`name`, `installId`, `clientTs`, `serverTs`, `props`), with no user identity added.

## HTTP action: `POST /logEvent` -> `204`

`convex/http.ts`. Routed by `httpRouter` and served from the deployment's **`.convex.site`** origin
(not `.convex.cloud`).

```
POST https://<deployment>.convex.site/logEvent
Content-Type: application/json

{
  "eventId": "A47A610D-7F6C-4E07-A9EC-33F6905D6865",
  "name": "session_completed",
  "installId": "…",
  "clientTs": 1785780300000,
  "props": { "requested_minutes": 15, "completed_minutes": 15, "was_return": false }
}
```

`props` is the one optional field: omit it and the action sends an empty bag, so a valid event with
no properties is a four-field body.
Sending it as `null` is the same thing - `props: body.props ?? {}` treats a null bag as an absent
one, so it answers `204` and stores `{}`.

That coercion is deliberate, and it is *not* the one `installId` and `clientTs` refuse. Those two
are the columns K4 and K1 are counted from, where a coerced value is junk sitting
in a counted column looking valid - the literal string `"undefined"`, or `NaN`. Nothing is counted
from `props`: it carries no schema and is stored exactly as it arrived, so an empty bag is a truthful
"this event carried no properties" rather than a fabricated value. The asymmetry is the rule doing
its stated job, not an oversight, and the suite asserts it in place.

The other three counted fields are required; `eventId` is required by the durable client contract
but remains optional at this boundary for an already-shipped one-shot client.

- **`204 No Content`** - the row was inserted, or the same `eventId` had already been inserted by an
  earlier attempt whose response was interrupted. No body in either case.
- **`401 Unauthorized`** - the caller's fault (US-T14): a missing or wrong shared secret. No row was
  inserted. Checked first, before the body is even buffered.
- **`400 Bad Request`** - the caller's fault: a body that is not valid JSON, not a JSON object, or
  over 64 KiB; a wrong-kind `eventId`; a missing or wrong-kind `name` / `installId` / `clientTs`;
  an unknown event name; an `eventId` or `installId` over 64 bytes; a `props` field name Convex
  cannot store; or an oversized bag. No row was inserted. The body carries the error message for a
  human.
- **`429 Too Many Requests`** - the caller's fault (US-T14): the per-install id or the source-IP
  backstop is over its rate-limit ceiling for the current window. No row was inserted.
- **`500 Internal Server Error`** - *our* fault: a deployment, runtime, or database failure - or
  (US-T14) `ANALYTICS_SHARED_SECRET` not being configured on the deployment, which the action fails
  closed on rather than accepting unguarded writes. No row
  was inserted. The body says only `internal error`; the detail stays in the deployment log rather
  than being echoed to the caller. (With the residual noted under "What used to be a gap here": a
  `props` nested more than 64 levels deep, which Convex refuses as the mutation's arguments, is
  reported here too. The two size cases that used to land here no longer do.)

Every non-`204` answer is `application/json` in one shape, `{"error": "…"}`. The client does not
surface the body or any analytics failure to product code, but it does classify status: transport
errors plus `408`, `429`, and `5xx` stay eligible for a bounded retry; other `4xx` responses retire
as permanent caller faults. `204` carries no body at all.

That split serves both operations and delivery safety: a retryable sink outage must not look like a
permanent malformed event, while a malformed row must not consume all retries forever.

### Pinned numeric convention

`clientTs` and `serverTs` are `v.number()` - Convex **float64**.
The client sends `clientTs` as a plain JSON number, which *is* float64, so the Convex
`int64`-vs-`float64` trap the US-T01 spike documents (a `v.number()` field rejecting a Swift `Int`
encoded as `{"$integer": …}` through the SDK) never reaches it.
That is the whole reason the wire form is a bare JSON number rather than anything the action has to
reinterpret - and why the action requires one instead of coercing whatever it is handed.

`generation_ms` is **not** a top-level scalar. It rides inside `props`, which the action passes
through untouched and the schema stores as-is, so it is not reached by that coercion.

## Web events: `POST /webEvent` -> `204` (US-WL05)

The Waitlist landing pages (`gtm/03-site/waitlist.js`) count two anonymous events, and they do not go
through `/logEvent`: that route's 13 names, shared-secret header and per-install limit are the app's
contract and are unchanged.
The new route has its own closed vocabulary (`webEvents.ts`) and writes through its own internal
mutation, `webEvents:logWebEvent`, into the same `events` table (no third table).

- **Names and bag.** `landing_page_view` (once per load of either landing page, never `/privacy`) and
  `waitlist_signup` (once per accepted sign-up). The body is exactly
  `{"name": ..., "props": {"referrer_source": ...}}`, where `referrer_source` is the visit's Source
  tag (`tiktok`, `youtube`, `reddit`, `network`) or `none`; never `unknown`, never a UTM value, never
  free text. Any other field, name or value is a `400`. No email address, entry identifier, device or
  visitor identifier, cookie or timestamp is carried.
- **Rows.** `installId` is the one reserved value `web` (not a UUID, the same for every visitor), and
  `clientTs` is the server's clock, so no visitor clock is stored. Install-based tooling
  (`tools/reconcile`) selects rows by install identifier and never asks for `web`; anything counting
  unique installs must exclude it.
- **No secret.** The pages are public, so the app's secret must never be put in one. The route instead
  requires the request's `Origin` to be one of the site's (`https://reptoday.app`,
  `https://www.reptoday.app`; a dev deployment sets `WEB_EVENT_ALLOWED_ORIGINS` to a comma list),
  caps the body at 1 KiB, and rate limits in two scopes of its own: 120 a minute per source IP and
  3,000 a minute for the whole route (`checkAndBumpWeb`; the per-install key cannot apply). A request
  already over its source's limit does not count toward the route's. A browser sets `Origin` and a
  page cannot forge it, but a script outside a browser can send any value, so these are cost-raisers,
  not a guarantee. The source is the forwarded client address, and Convex documents no client address
  a caller cannot forge: a script that varies `X-Forwarded-For` per request dodges the per-source limit
  and can use up the route-wide one. The consequence is skewed or briefly paused anonymous web counts
  only (the rest of a one-minute window); sign-ups go to Kit, not here, and `/logEvent` is separate.
- **No CORS.** The page sends a simple `text/plain` POST with `no-cors` and never reads the answer, so
  there is no preflight. Status: `204` stored, `400` the body, `403` the origin, `429` the limit, `500`
  only for a store failure (no detail in the response).
- **Coverage.** `convex/webEvents.test.ts` (`npm test`, in process, no deployment) covers accepted and
  rejected bodies, the origin list, the two rate-limit scopes, the app route being unchanged and a
  failing store.
- **Deploy.** Deployed to production on 2026-10-21 with the captain's approval (from `main` 41c73df; the
  record is `artifacts/reports/US-WL12/validation.md`). The pages emit only from `reptoday.app`, never from a
  preview or `localhost`.

## Read path: `reconcile:eventsForInstalls` (internal, US-T13 harness)

`convex/reconcile.ts`. The one function the offline US-T13 reconciliation harness reads through.
It is an `internalQuery` for the same reason `logEvent` is an `internalMutation`: the sink keeps a
single, internal-only way in. It adds **no** public Convex function and **no** HTTP route, so it does
not widen the surface US-T14 hardened. It is read-only, selects the rows whose `installId` is in the
supplied set, and returns the five analytic columns (`name`/`installId`/`clientTs`/`serverTs`/`props`).
The transport-only `eventId` is deliberately omitted so the frozen reconciliation input shape and
offline tabulator remain unchanged. It performs one `by_installId` lookup per distinct
requested id, keeping the ~25-install cohort read and recurring production validators proportional
to those installs instead of the lifetime event table.

This does not break "no analysis in the backend": the query only *selects* rows. All funnel
tabulation and anomaly detection is a **pure, offline** function in `tools/reconcile/` (unit-tested
by `npm test` via `convex/reconcile/tabulate.test.ts`), never a deployed Convex function. Reach the
query with a deploy/admin key:
`npx convex run reconcile:eventsForInstalls '{"installIds":["..."]}' --prod`. See
`tools/reconcile/README.md` for the runner and the standing caveat that this is the US-T13 *harness*,
with the reconciliation report against real observed sessions still pending the moderated cohort, the
named non-founder coder, and a frozen rubric - so US-T13's PRD acceptance boxes remain unchecked.

`convex/reconcile.query.test.ts` drives the real internal query through `convex-test`, asserting
duplicate requested ids are deduplicated, matching rows retain exactly the five analytic fields, and
unrelated or absent installs are excluded.

## Account data (M3, ADR-0016)

The users' own data: the server copy of what each phone holds first in Core Data. It shares the deployment with the telemetry sink but no table, function or rule with it; the telemetry routes stay anonymous and never read an identity.

- **Auth.** `convex/auth.config.ts` makes Clerk the auth provider. `CLERK_FRONTEND_API_URL` (the Clerk instance's Frontend API URL, an issuer, not a secret) must be set on the deployment with `npx convex env set` before a push is accepted; Clerk's Convex integration stamps the session token with the `convex` audience. The app sends that token as the bearer on every call.
- **Ownership.** `convex/ownership.ts` is the one place a function learns whose data it may touch: `requireOwner` reads the verified identity (`tokenIdentifier`), no function takes an owner argument, and every read and write is scoped by it. The public API is exactly `sync:push`, `sync:pull`, `accounts:deleteAccount` and, since M4, `coach:history`, `coach:send`, `coach:recordProposalOutcome`, `entitlements:status`, `entitlements:appAccountToken` and `entitlements:linkTransaction`; `convex/sync.test.ts` scans every module and fails if another public function appears.
- **Tables.** `users` (one per identity: the Clerk user id, the owner's change counter `changeSeq`, the deletion mark), and the owned record tables `profiles`, `focusAreas`, `sessionPolicies` (one row per owner), `workoutLogs`, `outsideActivities`, `customWorkouts` (one row per record id), plus `coachMemory` (the Coach conversation, written only by the Coach functions), `coachUsage` (daily turn counters), `entitlements` and `appAccountTokens` (M4, below). A record row carries the app's own JSON as a string `payload` (so a field name Convex would refuse can never fail an upload), `clientUpdatedAt`, `serverSeq` and a `deleted` tombstone flag.
- **`sync:push`.** Up to 50 changes in one transaction, each at most 64 KiB. A change lands on the row keyed by owner and record id; a change older than the row is `stale`, an identical replay is `unchanged` and writes nothing, anything else is `applied` and takes the owner's next `serverSeq`. The app relies on each `applied` change taking exactly one number and the others taking none: when `serverSeq` minus the `applied` outcomes equals its own cursor, nobody else wrote, and it skips the pull. Malformed changes are refused (`invalid_change`) before anything is written.
- **`sync:pull`.** The owner's rows with `serverSeq` after `since`, oldest first, paged (`cursor`, `hasMore`); the profile comes back with its Focus Areas. Since M4 an accepted Custom Workout (`customWorkout`) syncs like a log.
  A cursor at or past `changeSeq` is answered from the account row alone, so whatever writes a synced row must raise `changeSeq` in the same transaction.
- **`accounts:deleteAccount`.** Marks the account (every later write and read is refused with `account_deleting`) and schedules the finishing job in one transaction; from then on the deletion is committed and nothing cancels it. It deletes the Clerk user through Clerk's Backend API with `CLERK_SECRET_KEY` (a 404 counts as already deleted; when the request fails, a lookup tells a user already gone from one still there; each call gives up after `CLERK_REQUEST_TIMEOUT_MS`, so the action answers inside the app's 30-second request limit), records every attempt on the account row, purges the owner's rows in batches, and answers `{ deleted: true, clerkUserDeleted, appleAccessEnded }`. The scheduled job purges again on every run, and when Clerk has not confirmed it retries on a capped back-off (`CLERK_RETRY_DELAYS_MS`, the last delay repeating) until it does. The account row, which refuses every write, is removed `DELETION_GRACE_MS` (ten minutes) after Clerk confirms, when every session token issued before then has expired, so a still-linked phone can never recreate it. Without `CLERK_SECRET_KEY` nothing is touched (`deletion_unavailable`).
- **Ending Apple access** (ADR-0025, `convex/appleAccess.ts`). `accounts:deleteAccount` takes an optional `appleAuthorizationCode`, from the app asking the person to confirm with Apple once more. Before the Clerk user is deleted, the action reads the Apple user id Clerk has linked to this person, trades the code at Apple's token endpoint, checks that the two are the same Apple account, and revokes the token. `appleAccessEnded` is true only when Apple answered 200 to the revoke in that request. Any failure leaves the deletion going and the answer false; the fixed label of what happened is the only thing logged (`Apple access at account deletion: ...`). The step has `APPLE_STEP_TIMEOUT_MS` (8 seconds) in all. Nothing about it is stored, and the scheduled retries never repeat it.
- **The Apple key.** `APPLE_SIGN_IN_PRIVATE_KEY` (the text of a Sign in with Apple `.p8` key), `APPLE_SIGN_IN_KEY_ID` and `APPLE_SIGN_IN_TEAM_ID`, on the deployment only. With any of them missing or malformed (the key must be the file's own text, with its BEGIN and END lines and real line breaks), deletion works and the app shows Apple's manual steps; removing them is the way to switch the step off. Set the key from its file with `npx convex env set APPLE_SIGN_IN_PRIVATE_KEY --from-file <path>`, or paste it in the Convex dashboard, so it never passes through a chat or the shell history.
- **Release order.** Deploy this before any app version that sends the code: an older deployment refuses the unknown field, which the app has to read as a deletion that may have started. App versions that send no code work with either.
- **Age (ADR-0026).** `convex/agePolicy.ts` owns the ages (account 16, Coach 18) and reads them from the stored profile only, adding the full years since the answer was given. Every account write is refused (`age_restricted`) while that age is under 16, and so is a push whose profile records one; nothing in that push is kept. Reads and deletion always work, and an unknown age may write.
- **Errors.** Refusals are `ConvexError`s with a `code` (`unauthenticated`, `account_deleting`, `invalid_change`, `deletion_unavailable`, and since M4 `not_premium`, `entitlement_unavailable`, `invalid_transaction`, `linked_to_other_account`, `invalid_message`, `limit_reached`, `coach_unavailable`, and since ADR-0026 `age_restricted`), which the app reads to tell a refusal from an outage. Account deletion also removes the owner's Coach conversation, Custom Workouts, turn counters, App Store token and linked entitlements, which frees a subscription to be linked by a new account.
- **Tests.** `convex/sync.test.ts`, `convex/accounts.test.ts` and `convex/appleAccess.test.ts` run under `npm test` with `withIdentity`, so they need no Clerk instance; Clerk's Backend API and Apple are a stubbed `fetch`, and the Apple key is generated for each test.
- **Deployments.** The dev deployment carries the development Clerk instance's issuer and secret key. Production gets the production instance's, and this schema, only as a release step (`artifacts/reports/accounts-m3/validation.md`).

## The Coach agent and the Premium entitlement (M4, ADR-0017)

- **A Coach turn** is `coach:send`, an action: `requireOwner`, then one internal query reads the owner's profile (and injury areas), recent sessions, Outside Activities, accepted Custom Workouts, Focus Areas, the last 24 messages of `coachMemory`, the Premium state and today's turn counts. A caller not known to be 18 or over is refused (`age_restricted`) before anything else, stored answers included; a crisis message from one with Premium still gets its fixed redirect, which is not stored. Then a turn without Premium is refused (`not_premium`), on every turn. The model is asked once (`convex/coachModel.ts`, the OpenAI Responses API, `store: false`); its tool calls become validated proposals (`convex/coachTools.ts`) - never actions - and both messages are stored by `recordTurn`. A retry with the same `clientMessageId` returns the stored answer without asking the model again. `coach:recordProposalOutcome` records what the user did with a proposal (applied, declined, undone; nothing else), so the next turn knows; a change the proposal's status forbids is refused (`invalid_change`). `coach:history` returns the conversation, oldest first.
- **What the model is given** is written out by `convex/coachPrompt.ts` in the app's own words, never the app's JSON, and never the user's name, email, height, weight or an account id; the abuse-monitoring id is a one-way hash of the owner. `convex/coachPrompt.test.ts` holds the instructions, the summary and the catalog to `proxy/coach-internal-words.json`. The catalog the model writes Custom Workouts from is the app's own `Exercises.json`, bundled into the function (`convex/coachCatalog.ts`), served movements only.
- **Scope** (ADR-0019): the instructions cover Rep Today training and general health and fitness (sleep, stress and recovery, hydration, nutrition, cardio, other training), adult diet guidance without a personal calorie or macro number, and redirects for medical, crisis, disordered-eating and off-topic messages.
- **The rails** (`convex/coachSafety.ts`, `replyBeforeModel` and `replyAfterModel`): a message that plainly speaks of suicide, self-harm or disordered eating gets a fixed, caring redirect to professional help without a model call, at every age; then, as a second line behind the age rule above, a user whose profile does not show 18 or over gets a fixed decline for a food, diet, supplement or weight question without a model call, and a reply that drifts into those is replaced before it is stored. Plain water and hydration are open to every age.
- **Limits.** `COACH_DAILY_TURNS_PER_ACCOUNT` (default 60) and `COACH_DAILY_TURNS_TOTAL` (default 3000) bound the paid calls one account, or the whole deployment, can cause in a UTC day (`limit_reached`).
- **Configuration.** `OPENAI_API_KEY` (a secret; without it the Coach answers `coach_unavailable` and calls nothing), optional `COACH_MODEL` (default `gpt-6-luna`; set it to `gpt-5.6-luna` to go back to the previous model without a code change), and on a development deployment only `COACH_MODEL_STUB=1`, a scripted stand-in for the model that never runs where it is unset. `coachEval:run` (internal) re-runs the model evaluation behind ADR-0017's choice and ADR-0019's scope: tool choice on the M4 turns, deterministic content checks on the health and fitness turns, and under-18 turns through the same rails.
- **The entitlement** (`convex/entitlements.ts`). `POST /appStore/notifications` (`convex/appStoreNotifications.ts`) takes App Store Server Notifications V2: each `signedPayload`, and the transaction and renewal info inside it, is verified against the pinned Apple roots (`convex/appStoreJws.ts`: the three-certificate chain, Apple's marker extensions, validity at the signed date, the ES256 signature) and checked for the bundle id, an accepted environment and a Premium product before it is applied. It answers 200 for an applied, retried or transaction-less notification, 400 for anything that is not Apple-signed data for this app in an accepted environment (a forgery gains nothing from a retry), and 503 when the deployment accepts no App Store data. A retry is applied once (`appStoreNotifications`, swept after 30 days by `crons.ts`) and an update older than the one applied is ignored. A billing grace period extends access until it ends; a refund or revocation ends it. Whether an account has Premium is read by `convex/premiumState.ts`, its own file so that a Coach call does not load the certificate library.
- **Linking.** `entitlements:appAccountToken` hands the app the account's random App Store token, which it passes to StoreKit with every purchase, so Apple names the account in that subscription's notifications. `entitlements:linkTransaction` takes a StoreKit 2 transaction's `jwsRepresentation` after a purchase and on Restore Purchases, verifies it the same way, and links the subscription to the caller - unless it is linked to, or was bought with the token of, another account that still exists (`linked_to_other_account`). Buying again on the same Apple ID keeps the subscription's original transaction id, so a new purchase belongs to its buyer: a notification whose transaction carries a live account's token moves the subscription to that account, and so does the buyer's own link of a transaction carrying its token that is at least as new as the row. A restore without the caller's token, or an older transaction replayed, never moves it from another live account. A transaction signed before the row's newest update only claims an unheld row; it never replaces the refund or grace period a later notification applied.
- **Configuration.** `APPSTORE_ENVIRONMENTS`: `Sandbox` on the dev deployment, `Production,Sandbox` on production (App Review buys in the Sandbox); unset, the deployment accepts no App Store data. `APPSTORE_ALLOW_XCODE=1`, development deployments only: also accept an unsigned Xcode StoreKit test transaction for linking, as Apple's own verifier does, so a Simulator purchase can be walked end to end. It never applies to notifications and must never be set on production.
- **Tests.** `convex/appStoreJws.test.ts` and `convex/entitlements.test.ts` sign real ES256 payloads with a chain minted per run (`convex/appStoreFixtures.testkit.ts`, not deployed) and swap the pinned roots through a module mock; `convex/coach.test.ts` records the model call through a `fetch` stub. `convex/coachLoad.test.ts` bundles `convex/coach.ts` and checks the certificate library is not in it.

## Layout and deployment

Standard Convex layout: the npm project lives at the repo root (`package.json`, `package-lock.json`)
and the functions live here in `convex/`.
Convex bundles every file under the functions directory, so the functions directory cannot also be
the npm project root - `node_modules` would be swept into the bundle.

```bash
npm install
npx convex dev --once     # deploy schema + functions to the dev deployment
npx convex data events    # read rows back from the deployment
npm run typecheck         # tsc --noEmit over both configs below
npm test                  # vitest + convex-test: boundary, indexed-query, and tabulator suites
```

There are **two** tsconfigs here, and the split is load-bearing rather than tidiness.
`convex/tsconfig.json` is the one the Convex CLI typechecks on every `convex dev` / `convex deploy`,
so it must depend on nothing a production install omits: it excludes `**/*.test.ts` and sets no
`types` array at all, since naming one would also switch off automatic inclusion of every other
`@types` package for the deployed functions.
`convex/tsconfig.test.json` extends it, adds back the test files, and carries the `vite/client` types
`import.meta.glob` needs.
`npm run typecheck` runs **both**, so the suite stays typechecked - an untypechecked test rots
without saying so - while `npx convex deploy` no longer depends on the test toolchain being installed.
The *bundler* was never the problem: it skips any filename with more than one dot, so `http.test.ts`
was already excluded from the deployed functions. It was the CLI's typecheck of this config that the
test file had quietly pulled the test toolchain into.

`convex/_generated/` **is committed** so `npm run typecheck` and an editor's type hints work in a
fresh clone with no deployment configured.
`.env.local` (which holds `CONVEX_DEPLOYMENT`) is gitignored and must never be committed - it is
per-developer deployment state, not project configuration.
Since M3, `npx convex codegen` and `npx convex dev` upload the functions for analysis, so they need a
deployment whose `CLERK_FRONTEND_API_URL` is set (`convex/auth.config.ts`).

Live validation evidence for the sink as US-T03 shipped it is in
`artifacts/reports/US-T03/validation.md`: the `204`s,
the rows read back with both timestamps populated and `serverTs` stamped server-side, and every
rejection above with the table then read back holding **only** the valid events, so the non-insert
is proven by the table's contents rather than inferred from the errors.
It records four runs, in the order they actually happened - the original one at `7fe0b31`; an interim
verification at `84726ed`, which is where the pre-fix `500`s on unstorable `props` field names were
seen directly and which accounts for the one row in the final listing no other run produced; a re-run
at `42c1310` that gates the post-review boundary checks, the `4xx`/`5xx` split, and the serialization
classification live, and whose `400`s on those same three inputs pair with the interim run's `500`s as
a before/after across the commit that fixed them; and a fourth at `99a11d0` that gates `logEvent`
being internal.
That last one is a before/after pair of the *same* direct `.convex.cloud/api/mutation` call: at
`42c1310` it answered `{"status":"success", …}` and inserted a row with an empty `installId` and a
`clientTs` of `0`; at `99a11d0` it answers
`Could not find public function for 'events:logEvent'` and inserts nothing.
The transport status is `200` in both cases - Convex reports a missing public function in the
response payload rather than as an HTTP status - so the proof is the payload plus the absent row, not
a status code. The junk row that the pre-fix probe inserted was afterwards deleted, and the
transcript records how; the table read back at `99a11d0` holds only valid rows.
What no run covers is two later, classifier-only rounds that landed after that third run and are
gated by `npm run typecheck` alone: the fourth deleted an unreachable branch of the action's error
classifier, and the fifth changed how the remaining branch recognises a `ConvexError` - from
`instanceof` to the SDK's own `Symbol.for("ConvexError")` test - which is a strict superset of what
`instanceof` matched and so leaves every response above unchanged. The transcript says so in place
rather than implying the current commit was re-probed.
That classifier is gone since `logEvent` returns its rejections and checks the rate limit itself, a change the boundary suite below covers and these runs do not.

US-T04's own live evidence is separate, in `artifacts/reports/US-T04/validation.md`: the two new size
rejections probed against the pre-US-T04 action and then against this one, on the same deployment, so
each is a before/after pair rather than a claim about what used to happen; the row a 300 KB
`installId` used to insert, and its deletion; and the transport driven from the real installed app,
whose rows carry the app's own `installId` read out of its preferences plist and a `props` bag of
plain scalars. That transcript also states, at the top and in its own words, that the shipped build
contains **no** emission call site, so what its live legs prove is that the transport and this sink
work end to end - not that the app emits anything yet.

## The boundary suite (US-T04)

`convex/http.test.ts`, run with `npm test`. US-T03 shipped this boundary gated by
`npm run typecheck` plus the one-time transcript above, which left nothing that re-runs: `tsc`
cannot catch a regression in a validation *rule*, and when US-T03 shipped no CI ran anything. That
gap is closed for everything the endpoint can be made to do from outside itself - and
`.github/workflows/ci.yml` now runs `npm test` (with `npm run typecheck`) on every PR into `main`,
so the suite re-runs by itself rather than only when a human runs it.

`convex-test` executes the real functions in process, in the edge runtime Convex uses, against an
in-memory database and no deployment, so the suite needs no network and no `.env.local`. It drives
`t.fetch("/logEvent", …)` - the same route a client hits - and asserts, for **every** rejection, that
the table is still empty afterwards: a `400` that inserted anyway would be worse than no check at
all, so the proof is the row count rather than the status code.

Covered: the happy path (`204`, one row, both timestamps, `props` stored as-is, an omitted bag
defaulting to `{}`, and two distinct event ids being two rows); one `eventId` replay answering `204`
twice but inserting once, a legacy no-id request remaining accepted, plus kind/64-byte bounds on a
present key; all 13 names accepted and unknown/empty/
non-string/missing names refused; `installId` present, a string, non-empty, and within the 64-byte
bound, counted as UTF-8 rather than UTF-16, with the bound asserted to be length-only; `clientTs` an
actual finite JSON number, including `1e400` arriving as `Infinity` off the wire and a `clientTs` of
`0` deliberately landing; the request-size cap, both that a 5 KiB bag still gets the `props` cap's
more specific message and that a bag past 64 KiB gets this one instead; both `props` caps at their
exact boundaries, with the byte cap counted in UTF-8; a `props` that is a non-null non-object
refused, beside a `props` of `null` deliberately answering `204` with an empty bag;
the `convexToJson` field-name classification answering `400` rather than `500`; the `4xx`/`5xx`
split, including that a `5xx` echoes no internal detail; and `logEvent` still being an
`internalMutation`.

Also covered, since US-T14: the shared secret (a correct one under the ceiling inserts; a missing or
wrong one is `401` with no insert; a right-length-but-wrong one still fails, exercising the
constant-time compare; and the deployment having no secret configured fails closed with `500` and no
insert) and its ordering (a wrong-secret flood consumes no rate-limit budget, so the secret check
runs first); and rate limiting (the per-install ceiling inserting exactly up to the limit and `429`
past it; the source-IP backstop tripping on many distinct installs from one IP; `x-forwarded-for`'s
first hop being the key so a proxy chain does not multiply the budget; the shared secret **not**
being a key, proved by a second install with the same secret not being throttled; and the counter
store being ephemeral - a window roll resetting the count while the stale row survives until the cron
reclaims it, `checkAndBump` touching only the caller's own bucket and never another install's or a
prior window's row, and `reclaimExpired` reaping only expired windows in a bounded batch, a full batch
running the next one at once so a backlog is gone after one timer run, with an hour of the timer
costing 12 calls and no address kept for the privacy page's ten minutes). An accepted event, a replay
included, running `logEvent` and no other function is covered too, and so is a refused property bag
counting toward the ceiling. The secret-bearing default is baked into the test's `post(...)` helper, and
the suite sets `ANALYTICS_SHARED_SECRET` on `process.env` in a `beforeEach`, so every pre-US-T14
assertion keeps meaning what it meant.

Two notes on how two of those are reached, since neither can be provoked by input:

- The `500` branch is exercised by handing `convexTest` a module map with `logEvent` swapped for a
  mutation that throws a plain `Error` carrying a would-be-secret message. `http.ts` is untouched.
  (The US-T14 misconfiguration `500` is separate and *is* provoked by input - by deleting the env
  var - so it needs no such swap.)
- `logEvent` staying internal is asserted on the registration object's own `isInternal` flag - the
  one Convex's `internalMutationGeneric` sets and the server reads - and **not** on
  `api.events.logEvent`, which can say nothing: the generated `api` is `anyApi`, a proxy that answers
  every property access whether the function exists or not.
- The window-roll and bounded-cleanup cases drive `checkAndBump` directly with a controlled `nowMs`, since the `t.fetch` path uses real server time and cannot be rewound.
