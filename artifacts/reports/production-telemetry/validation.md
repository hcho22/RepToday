# Production telemetry validation — 2026-08-31

## Production identity and ownership

- Convex team/project: `hcho22/reptoday-telemetry` (the existing project already used by development deployment `courteous-dogfish-560`; no second project was created).
- Default production deployment: `sensible-spider-810`.
- HTTP-action origin: `https://sensible-spider-810.convex.site`; client route: `POST /logEvent`.
- Convex ownership remains with team `hcho22`. Release-token custody is the captain-owned macOS login Keychain item with service `com.reptoday.analytics.production` and account `release-archive`.
- The production token is 256 bits of random hex, production-only, and was never printed. Its two captain-controlled source-of-truth copies are the Keychain item above and the production deployment variable `ANALYTICS_SHARED_SECRET`; a privately archived Release app necessarily contains the same extractable client copy, while the temporary injection file is removed on exit. Equality was checked in memory without displaying either value.
- The token is an extractable client-shipped abuse deterrent, not strong authentication. The per-install ceiling (60/minute) and per-IP ceiling (600/minute) in `convex/rateLimit.ts` are the authoritative abuse bound.

## Release injection and inert failure posture

`ios/RepToday/project.yml` commits only the production `.site` origin. Its Release token default remains empty. `tools/archive-release.sh <archive-path>` reads the Keychain item, validates its expected 64-hex-character shape, writes it to a mode-600 temporary xcconfig, passes only that file path to `xcodebuild`, and removes it on exit. The token does not enter Git, `project.yml`, the generated `.xcodeproj`, a committed xcconfig, logs, reports, PR text, or command text.

`xcodebuild` prints every setting of an `-xcconfig` file before it builds, so the script passes both of its output streams through a filter that replaces the value with `<redacted>`, reading the value from the private xcconfig rather than an argument or the environment.
`tools/test-archive-release.sh` (CI `ios` job) runs the real script against a stand-in `xcodebuild` that echoes the file the same way, and fails if the value reaches either stream.
Archives made before that filter (2026-12-16) printed the token once near the top of their output, so a saved log of one of them holds it; see Rotation for what an exposure calls for.

`LiveAnalyticsService.configured(...)` still requires both a usable HTTPS endpoint and a non-empty string token. A missing, non-string, or blank value - or an unusable endpoint - returns `nil`; `ServiceContainer.live(...)` selects `NoOpAnalyticsService`; the app remains nonfatal and sends nothing. Emptying both Release settings is therefore the client rollback/disable posture. The private archive script separately enforces the production token's 64-hex-character shape before injection.

## Backend-first durable-client prerequisite — pending live validation

The durable client must not be distributed against the previously deployed one-shot sink, because a
committed insert followed by an interrupted response would be replayed and inserted twice. Deploy the
current `convex/schema.ts`, `convex/events.ts`, and `convex/http.ts` to production first. Then run:

```text
tools/validate-production-telemetry.sh
```

The smoke leg sends the identical stable `eventId` twice and passes only when both responses are
`204` and the indexed reconciliation read returns exactly one marked row. `tools/archive-release.sh`
runs this validator before `xcodebuild`, so a missing deployment, missing CLI/Keychain prerequisite,
or duplicate replay prevents the archive from being built. There is no bypass flag.

This 2026-09-14 source change did not deploy Convex production and did not run the live validator.
Record the dated two-`204`/one-row result here before distributing the first durable-client archive.

## Commands and results

All token positions below are intentionally redacted.

```text
npm ci
npm run typecheck
npm test
```

Result: Convex deploy and test TypeScript both type-checked; Vitest/`convex-test` passed 88/88.

```text
CONVEX_DEPLOYMENT='dev:courteous-dogfish-560' \
  npx convex deploy --yes --typecheck enable --message 'Wire first production telemetry build'
npx convex env set ANALYTICS_SHARED_SECRET '<redacted>' \
  --deployment hcho22:reptoday-telemetry:prod
npx convex env list --names-only --deployment hcho22:reptoday-telemetry:prod
```

Result: the initial production-wiring schema/functions deployed to production; `rateLimits.by_bucketKey` and `rateLimits.by_windowStart` were created; the names-only environment read returned `ANALYTICS_SHARED_SECRET`. The later `events.by_installId` reconciliation index was not part of this deployment; its follow-up deployment is recorded below.

```text
tools/validate-production-telemetry.sh
```

Result against production:

- correct token: `204`; exactly one persisted, recognizable row for install `prod-smoke-20260831T214131Z`, marked by its `validation_marker` property;
- missing token: `401`, zero rows for its unique install id;
- wrong token: `401`, zero rows for its unique install id;
- rate ceiling: 60 pre-ceiling requests reached the post-rate-limit invalid-props rejection (`400`) and inserted zero rows; request 61 returned `429`; the rate-test install had zero rows. This shapes the test so proving the ceiling does not add 60 junk evidence rows.

```text
xcodebuild ... -configuration Debug ... test \
  -only-testing:RepTodayTests/AppStateTests \
  -only-testing:RepTodayTests/AccountDeletionServiceTests \
  -only-testing:RepTodayTests/LiveAnalyticsServiceTests
```

Result: 70 focused tests passed. Coverage includes persisted identifier rotation on account deletion, the already-built transport reading the rotated id on its next event, missing configuration remaining inert, the opt-out gate creating zero intercepted requests, and the live wire contract.

```text
tools/validate-release-telemetry-client.sh <simulator-udid>
```

Result: a clean optimized Release simulator build contained the production origin and a token byte-for-byte equal to the Keychain value (values compared without printing). The same built app was installed fresh twice:

- default opted-in launch: two production rows, including exactly one `app_install`;
- launch with `-AppState.analyticsEnabled NO`: zero production rows.

The live positive control proves this Release artifact's endpoint/token can persist. The paired production-code `LiveAnalyticsServiceTests.testDisabledGateEmitsNothing` intercepts below the gate and proves the opted-out branch creates no request at all, rather than merely no row.

This first Release validation predated the reserved identity convention. Its two synthetic rows use
install id `9A60C338-86C8-4454-ADE9-ABA3AB70E3B4`; exclude that exact id from every product metric.

## Indexed-query deployment and validation follow-up — 2026-09-01

```text
CONVEX_DEPLOYMENT='dev:courteous-dogfish-560' \
  npx convex deploy --yes --typecheck enable --dry-run \
  --message 'Deploy indexed production reconciliation'
```

Result: the production dry run reported that it would add
`events.by_installId (installId, _creationTime)`, proving the initial production deployment did not
yet contain the follow-up index.

```text
CONVEX_DEPLOYMENT='dev:courteous-dogfish-560' \
  npx convex deploy --yes --typecheck enable \
  --message 'Deploy indexed production reconciliation'
```

Result: Convex reported `Added table indexes: events.by_installId` and deployed the current functions
to `sensible-spider-810`. The recurring reconciliation read is now proportional to requested install
ids in production, matching `convex/reconcile.ts` and `convex/schema.ts`. A repeat production dry run
after validation proposed no index addition or deletion.

```text
tools/validate-production-telemetry.sh
```

Result against production after the indexed deploy:

- correct token: `204`; exactly one marked row for
  `prod-validation-smoke-20260901T165747Z`;
- missing and wrong tokens: `401`, zero rows;
- rate ceiling: exactly 60 post-limit validation rejections (`400`), then one `429`, with zero rate
  test rows and zero unexpected statuses.

```text
tools/validate-release-telemetry-client.sh
```

Result: the Release artifact again matched the production endpoint and private Keychain token. The
opted-in launch persisted exactly one `onboarding_started` row under
`prod-validation-release-20260901T170131Z-on`; the opted-out launch used
`prod-validation-release-20260901T170131Z-off` and persisted zero rows. Each future run prints both
ids. These launches seed the `prod-validation-` identity before app start, so they exercise the real
Release transport without creating another apparent install.

All production-validation rows are synthetic. Every K1/K2/K4 or other product-metric extraction must
exclude install ids beginning `prod-validation-`, the legacy marked smoke row
`prod-smoke-20260831T214131Z`, and the legacy Release id
`9A60C338-86C8-4454-ADE9-ABA3AB70E3B4`. A full production-table inspection after this validation
confirmed that all six rows then present are covered by those exclusions; no real cohort has run yet.

## Rotation

Coordinate a token rotation with a replacement app release: changing the server value immediately makes older binaries receive `401`. Run `tools/rotate-production-telemetry-secret.sh --rotate-production` from a terminal on the Mac that holds the Keychain item: it generates the value, writes the Keychain item and the production `ANALYTICS_SHARED_SECRET` through stdin (never an argument or output), puts the Keychain back if the deployment write fails, and runs the production validator. Then run the other production validator, and archive through `tools/archive-release.sh`. The app drops a `401` event without retrying (`AnalyticsDeliveryQueue` retires 4xx other than 408/429), so older builds simply stop sending usage data once the server changes; run the command when the replacement build is about to be archived to keep that gap short. Never paste the value into source, an xcconfig in the repository, a report, an issue, a PR, or a status message.

If a token is ever exposed in committed history, a remote log, or a public artifact, treat it as compromised: replace both stores immediately, validate, and ship the replacement build. Do not reproduce the exposed value in the incident record.

## Disable and rollback

- Client-side: build with empty `REPTODAY_ANALYTICS_ENDPOINT` and `REPTODAY_ANALYTICS_SECRET`; the existing configuration factory selects the inert no-op sink.
- Server-side emergency stop: remove `ANALYTICS_SHARED_SECRET` from production. The HTTP action fails closed with `500` and inserts nothing until a replacement is set.
- Backend rollback: keep the optional `eventId` field, `by_eventId` index, and idempotent mutation in place for every distributed durable client. Do not redeploy a pre-durable sink that ignores replay ids; if the current backend cannot remain deployed, use the server-side emergency stop above until a compatible known-good version is ready. Keep the same project/deployment.

## Measurement limitations intentionally left open

- The durable client's production rollout remains blocked until the backend-first duplicate-replay prerequisite above is deployed and observed live.
- `subscribe` covers both sources the funnel names: a direct paid grant from `PaywallViewModel`, and a verified first positive-price StoreKit renewal whose signed transaction history proves an introductory free-trial origin from `TrialConversionObserver`. The conversion detector deliberately does not classify a renewal when StoreKit omits a price or presents an unverified history row that leaves the boundary unprovable; a signed zero price remains known nonpaid. Production counts therefore remain a conservative lower bound rather than turning an ambiguous renewal into a conversion.

The StoreKit conversion observer is additive and writes only its bounded set of qualifying conversion transaction ids plus signed purchase timestamps as ordering metadata (newest 32; no receipt, product, price, or transaction history). It does not change the durable analytics queue/retry transport added here. The removed public `gtm/` package was not recreated or edited; the already-approved collecting App Store privacy posture remains the controlling disclosure.
