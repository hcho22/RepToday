# Rep Today - Discipline-First Micro-Workout App

**Open the app. Tell it how many minutes you have. Press play.**

Rep Today is an iOS app for busy, desk-bound adults who can give exercise 5-30 minutes a day.
It exists to build one thing: the discipline of showing up.
The user says how many minutes they have, and a deterministic on-device engine generates a complete zero-equipment session that blends bodyweight strength and mobility.
No browsing, no choosing, no thinking.

> **Status:** clean rebuild in progress.
> The previous app (XP/badges/streaks, AI services, SwiftData) was removed and lives only in git history as reference.

---

## Why Rep Today?

Most fitness apps assume you have an hour to spare and the mental bandwidth to pick a routine.
Rep Today assumes the opposite:

- **Zero-decision workouts** - a deterministic on-device engine builds a complete session the moment you select a duration.
- **Time-flexible by design** - every session is 5-30 minutes, generated to fit the time you asked for, and when it cannot fill that time it runs short and says so.
- **Discipline first, strength earned** - consistency is the entry promise; strength is earned over time, never the headline.
- **Forgiving, not fragile** - a rolling Consistency Score replaces the brittle streak, so a single miss dents but never zeroes your progress.

---

## Target Audience

**Primary:** busy, desk-bound adults (working parents, professionals) who previously moved regularly but lost the routine.
They don't lack motivation - they lack time and mental bandwidth.

**Secondary:** people who travel frequently or work unpredictable hours and can't commit to a fixed gym schedule.

---

## The Two-Phase Journey

The product builds the habit of moving; strength is *earned*, never the launch headline.

- **Discipline Phase** - where every user starts. Consistency is the only goal; sessions stay short and simple.
- **Strength Phase** - earned over time by sustaining the habit *and* progressing the foundational movement chains.

The `PhaseEvaluator` is deterministic and never user-selectable.
After each completed session, Rep Today persists a newly earned Strength Phase and keeps it earned. On app open, it also reconciles pre-existing histories that currently qualify before loading phase-dependent screens.

---

## Features

### Onboarding

- **Focus Areas** - an optional, multi-select question (Chest, Shoulders, Arms, Back, Abs, Legs, Glutes), editable later in Settings. A [Focus Area](CONTEXT.md#focus-area) changes emphasis inside a Training Day - its movements come first, get the Practice slot first and are padded first - and Abs adds one more Core Sprinkle; it never changes the Rotation.
- **The units you think in** - height goes in as feet and inches and weight in pounds, on 44pt step buttons that repeat when held; the stored profile stays metric, converted once at the onboarding boundary, so everything downstream (including the energy Rep Today writes to Health) is in centimeters and kilograms whatever you typed.

### Core Workout Loop

- **The Welcome Page** - every cold launch after onboarding opens on a tap-through page with a greeting, today's Training Day or Rest Day and the Cycle strip, then "Let's go" to Today; resuming from the background skips it ([Welcome Page](CONTEXT.md#welcome-page)).
- **Training Days in a fixed Rotation** - every session is a [Training Day](CONTEXT.md#training-day) for one group: Push, Pull or Legs (squat and hinge), never mixed, plus a Core Sprinkle and warm-up and cooldown stretches matched to the day. The [Rotation](CONTEXT.md#rotation--cycle) always runs Push -> Pull -> Legs and advances only when a session is completed, so a missed day never skips a group ([ADR-0012](docs/adr/0012-push-pull-legs-rotation-with-rest-day.md)).
- **Rest Days** - after every completed Cycle a [Rest Day](CONTEXT.md#rest-day) is owed: Today shows a Rest Day card with an optional mobility-only Recovery flow, and "Train anyway" forfeits the rest. A Rest Day never lowers the Consistency Score.
- **Outside Activities** - a run, swim or other workout done outside Rep Today can be logged from Today, or added from an opt-in Apple Health suggestion that is never applied without a tap. It counts as showing up, and the group it worked gets at least a day off ([Outside Activity](CONTEXT.md#outside-activity)).
- **Deterministic session generation** - select a duration (5, 10, 15, 20 or 30 min) and the engine assembles today's Training Day on-device, with no network and no LLM: 1 main movement at 5 min, 2 at 10-15 and 3 at 20-30, each run as 4 rounds ([ADR-0018](docs/adr/0018-session-sizing-and-day-matched-bookends.md)). On longer Push and Pull Days the third slot is a Practice Movement - the next rung up at low reps, previewing progression without advancing it ([ADR-0015](docs/adr/0015-practice-movement-bypasses-staple-gate.md)); a Pull Day trains the row ladder and one back accessory, alternating the posture and stability ladders from one Pull Day to the next ([ADR-0028](docs/adr/0028-pull-day-back-accessory-rotation.md)); a 20-30 minute Legs Day trains squat, lunge and one hinge ladder, alternating the bridge and hip-hinge ladders from one Legs Day to the next. Thirty minutes is the longest session ([ADR-0027](docs/adr/0027-thirty-minute-session-cap.md)). A session that cannot fill its length runs short, and Today shows the honest time.
- **A different workout before you start** - not into the session on offer? "Different workout" on the Ready Screen rebuilds it at the same length with other moves, and pressing it again gives another, until the alternatives run out and the first one comes back.
  It never bends the rules that pick your movements, and a press on its own counts toward nothing - not variety, not progression, not the Consistency Score.
  See [Different workout](CONTEXT.md#different-workout) for the full contract.
- **Movement selection** - each ladder serves its current rung, filtered by the movements you get, injuries and recent skips; everything is bodyweight.
  Beginner and intermediate users get staple movements only (the classics most people know by name), advanced users the full variety, and earning the Strength Phase opens every movement.
- **Earned Reps** - every set is 4 rounds of a number you earned, in steps of 5: reps 15-30 (advanced 15-50), 5-15 per side, holds 20-60 seconds (advanced 90). Earned Reps climb 5 after each session not rated too hard, add 5 at once on "too easy", and take 5 off (or step one rung down the ladder at the bottom of the range) on "too hard" or a skip; a rung clears by climbing: every finished session, at any length, moves it one step, and the next finished session at the top of the range clears it ([ADR-0033](docs/adr/0033-every-finished-session-climbs-the-ladder.md)). Core work comes in sessions of 15 minutes or longer. Forearm Plank and Dead Bug instead serve a [Fixed Target](CONTEXT.md#fixed-target) per level that never climbs. Reps added only to fill a longer session ([Padding](CONTEXT.md#padding)) count as done but never move anything.
- **A start matched to your level** - the first sessions open at the difficulty band and volume seeded from the fitness level you reported at onboarding, rather than at the library's absolute beginner tier; a `too_hard` rating walks both the tier and the volume back down within one session, and the seeding retires on its own once there is real history to steer by.
- **In-session swap** - substitutes deterministically while keeping the slot's role and set count, or says plainly that no alternative fits.

### Active Session Experience

- Large touch targets (60pt minimum on active workout screens).
- Follow along without touching the phone - once the session starts it needs no tap for the length you chose: a rep-based set shows the movement on screen beside its own counting-down window and flows into the rest and on to the next movement with no tap, so you can follow by eye without a voice. A prominent "Done" moves you on early, and being caught mid-rep when it reaches zero costs you nothing: it's an escape hatch, not a demand.
- Rounds, not a list to grind through - the main work is played as a circuit, one set of each movement and then around again, with the screen reading "Round 2 of 4" so you always know where you are; every main movement runs 4 rounds, and a longer session adds more movements instead of more rounds. Warm-up and cooldown stay linear.
- Timed rests carry the flow between everything - one between movements inside a round and one between rounds, told apart by their own tone. Both start at 15 seconds and grow only when reps alone cannot fill the session ([Rest](CONTEXT.md#rest)).
  Each names what's up next, and each is skippable, extendable, and paused correctly when the app is backgrounded.
- No running clock during the session - a total ticking up in the corner turns a five-minute session into something to get through, so the time you took is revealed once, on the completion summary.
- A hold timer where a clock actually helps - every hold, stretch or strength, starts on its own after the short get-ready beat before it, and a per-side one flows side 1 into a brief "Switch sides" beat into side 2 hands-free. The countdown records the set itself at zero with the same haptic/audio cue the rest timer uses, and a per-side hold is counted one side at a time, so a plank is never logged at half the work the session was planned around. A hold can always be banked by hand instead - including part-way through a countdown - so being interrupted never costs you the sets you already did.
- Pause, with no "manual mode" to find - one control freezes whichever countdown is live (work window, hold, or rest) and picks back up at the exact second you left, without having to leave the app. The other ways out - done early, skip, swap, more rest - stay quietly in the flow rather than behind a mode switch.
- Per-side movements say so in the prescription itself - "3 × 0:30 per side" on screen, "3 sets of 30 second holds per side" read aloud - because the session is planned around the work on both sides, so a user who works one side never does half the session by accident.
- Haptic feedback (and an audio alternative) when a rest ends, so you can start the next set without watching the clock.
- In-session swap - replace the current movement with a peer for the same slot in one tap, or an honest "no alternative" notice when none is safe and in budget, so one movement you can't or won't do never derails the session. Inside a circuit the choice holds for the rest of the session: a swapped-in movement carries through every remaining round, and skipping one drops it from every remaining round, so you decide once instead of again each time it comes around.
- Background and resume - an in-progress session is persisted and survives backgrounding and a full relaunch; an abandoned session can be resumed at the exact place you left off, or discarded, from the Ready Screen - identity-framed, never guilt-framed.
- Post-session celebration and summary - finishing writes the durable workout log automatically (fire-and-forget, so quitting on the celebration screen never loses the record) and shows an identity-framed wrap-up ("You showed up. That's the whole game.") with the session's actual duration and honest muscle/mobility coverage - a skipped movement is never counted.
- Optional one-tap perceived-difficulty rating ("Too easy / Just right / Too hard") on the completion screen - it never gates Done, skipping it leaves the session unrated, and the answer tunes the next session's targets. After "Too hard" it lists the session's strength moves so you can tap any you couldn't finish; only those step back and don't count toward moving up, and if you tap none, every move steps back and the session counts toward moving up on none of them.
- Accessibility throughout: VoiceOver, Dynamic Type, and a static demo fallback for Reduce Motion. The spoken prescription reads as a sentence that agrees with its own counts - a single-set warm-up or cooldown is "1 set of a 45 second hold", never "1 sets of 45 second holds" - and the Ready Screen's lineup speaks it exactly as the player does rather than reading the "×" glyph aloud.

### Consistency, Not Gamification

There is no XP, no levels, and no badges in the MVP.

- **Consistency Score** - a rolling, weighted measure of showing up; a 5-minute session counts as a full show-up, and recent weeks weigh more.
- **Longest chain** - tracked and surfaced as an earned point of pride, never as a threat.
- **Progress tab** - the reflection surface: a calendar marking every completed day, a Consistency Score trend chart (each point the real forgiving score sampled at an earlier week's vantage, so the chart's right edge always equals the headline number), the longest chain surfaced as pride, a free "visible climb" toward the earned Strength Phase (the two real earn signals - weeks of steady practice and foundations cleared - shown to a Discipline-Phase user from the same logic that gates the phase), a free progression map (read-only ladders for the [foundations](CONTEXT.md#foundation), marking where you stand and any still-locked Strength-Phase rungs, previewable but never selectable), and a legibility layer (pillar balance, progression-chain position, personal bests) with deeper analytics gated behind premium - all reading real workout history.
- **Identity-framed copy** - "you're someone who moves," never loss-framed.

The [foundation update decision](docs/adr/0006-foundations-push-pull-legs-core.md) explains existing-user recalculation and the one-time note on the climb card.

### Premium

Every daily session is free; Premium is an optional subscription for people 18 and over with an account ([ADR-0031](docs/adr/0031-premium-holds-goal-plans-own-workouts-and-spoken-coaching.md)).

- **Goal plans** - pick one harder move, such as a first one-arm push-up, and the Progress tab shows the rungs left, the next checkpoint and an estimated date; the plan only reads progress and never changes a session ([ADR-0029](docs/adr/0029-goal-plans-read-progress-and-never-steer.md)).
- **Your own workouts** - build a workout from the app's movements or typed moves, save it and replay it from the My workouts row on Today; a replay counts as showing up and never advances a ladder. After Premium ends, saved workouts still play.
- **Spoken coaching** - an on-device voice names each move and counts down the clock, and with it on a session keeps going with the phone locked ([ADR-0030](docs/adr/0030-spoken-coaching-built-in-voice-that-runs-locked.md)).
- **The Coach and the deeper view** - described below.

### Premium AI Coach

- **An agent on its own tab** - the [Coach](CONTEXT.md#coach) is the fourth tab, for Premium users known to be 18 or over. It remembers the conversation with the account, answers questions about Rep Today training and general health and fitness ([ADR-0019](docs/adr/0019-coach-answers-general-health-and-fitness.md)), and redirects medical questions to a professional.
- **Proposes, never programs** - it acts only through proposal cards you confirm (with Undo) or decline: log an Outside Activity, rest today or train anyway, change today's length, swap a movement, set Focus Areas, schedule a reminder, or write a [Custom Workout](CONTEXT.md#custom-workout) you review, edit and accept before it plays. A played Custom Workout counts like an Outside Activity and never advances progression. De-loads, Returns, the cold start, the pace, the phase and injury flags are out of its reach.
- **Runs on Convex** - a turn is a Convex action authenticated by the account: the server checks the Premium entitlement that App Store Server Notifications keep current, reads the user's own synced records and asks OpenAI once through the Responses API with `store: false` ([ADR-0017](docs/adr/0017-coach-agent-on-convex.md)). Any failure leaves the free core loop untouched. The [M4 validation record](artifacts/reports/coach-agent-m4/validation.md) owns the device checks and release steps still owed.

### Account and Premium access

An account is optional: onboarding ends at **Save your plan**, where you can sign in with Apple, Google or an email code, or skip it.
Someone who onboarded before accounts is offered sign-in once, and can skip it too.
Without an account every workout, your plan and your history work on the phone; you need one to save them to Rep Today's servers, to buy Premium and to use the Coach.
The app is for people 13 and over, an account for 16 and over, and the Coach and buying Premium for 18 and over ([ADR-0026](docs/adr/0026-age-rules-for-accounts-coach-and-premium.md)).
Your data lives on the phone first and, once you sign in, saves to your account whenever you're connected, so it survives a phone change.
**Profile → Account** shows who is signed in and what is saved, or offers sign-in.
Signing in does not unlock Premium.
[ADR-0024](docs/adr/0024-sign-in-is-optional.md) owns the rules.

On the free tier, open the Premium paywall from **Progress** or the **Coach** tab. Buying asks you to sign in first; **Restore purchases** never does, and both use your App Store account. “No active Premium subscription was found” means restore found no current qualifying entitlement; it does not say you never purchased a subscription.

If plans are unavailable, use **Retry plans**. The catalog notice and latest purchase/restore result stay separate, and retrying plans preserves that result. Store controls wait for any in-flight load, purchase or restore to finish. Missing plans alone do not prevent a subsequent restore, and your workouts remain free.

The [Premium access validation report](artifacts/reports/premium-access/validation.md) owns the identity boundary, catalog investigation status and verification limits; the [Coach QA diagnostics guide](docs/coach-storekit-diagnostics.md) explains the diagnostic rows.

### Privacy

- **Anonymous usage data, disclosed and optional** - the first onboarding screen says in one sentence what is collected and where the off switch is, and Profile -> Settings -> Privacy carries a "Share anonymous usage data" toggle that takes effect on the next event rather than the next launch. It is on by default (opt-out, not opt-in), counted against a random per-install number that is never a name, an email, or a device identifier. Turning it off leaves that number untouched; deleting the account rotates it so later events cannot be linked to the pre-deletion install identity.
- **Account deletion is separate from subscription cancellation** - Profile -> Settings -> Delete Account permanently removes the account - its data on Rep Today's servers, the sign-in identity and the data on the device - but does not cancel an App Store subscription. It needs a connection, and deletes nothing if the server step cannot run. With Apple linked, Apple asks you to confirm once more so Rep Today's access to your Apple account can be ended; if that does not work, the account is still deleted and the app shows Apple's manual steps ([ADR-0025](docs/adr/0025-end-apple-access-at-account-deletion.md)). With no account, the row is **Delete My Data**: it clears the phone and needs no connection. Both the Apple-linked and local-only confirmation variants warn about that before the destructive action; the subscription must be managed or canceled separately through Apple.
- **Emitting the whole funnel** - the pipeline is complete, consented, and gated, and every call site now feeds it: app entry (US-T07), the onboarding funnel (US-T08), the Ready Screen (US-T09), the session lifecycle (US-T10), the weekly rollup (US-T11's `week_active`), and the monetization funnel (US-T12's `paywall_shown`/`trial_started`/`subscribe`). All 13 events now have their emission sites, and every emission is read against the opt-out flag afresh, so an opted-out build sends nothing either way.
- **Coach data is disclosed before use** - before the first message, the Coach says that Rep Today's server sends OpenAI the message and the user's training records from the account (recent sessions, Outside Activities, Custom Workouts, injury areas, fitness level, Focus Areas, today's plan and the conversation), never the name, email, height or weight. Requests set `store: false`; under standard retention, OpenAI may still keep messages and replies in abuse-monitoring logs for up to 30 days. A one-way hash of the account, never a name or email, goes with each message for abuse prevention. The conversation and accepted Custom Workouts are saved to the account and deleted with it. The acknowledgement is account-scoped and versioned: deletion clears it, and a materially changed disclosure requires acknowledgement again.
- **The hosted policy source lives here** - `gtm/03-site/privacy.html` is the canonical source for the hosted policy and deploys with the static `reptoday.app` site. It is the owner's own policy, not reviewed by a lawyer, and `docs/privacy-manifest.md` ("Privacy Policy") owns its publishing status; editing the source does not authorize or perform a production deployment.

---

## Tech Stack

| Layer | Technology |
|-------|-----------|
| **Platform** | iOS 17.0+, Swift 5.9 language mode, Xcode 26+ (Clerk's ClerkKit needs Swift tools 6.2) |
| **UI Framework** | SwiftUI with the Observation framework (`@Observable`) |
| **Architecture** | MVVM + protocol-based service injection |
| **Persistence** | CoreData, local-first (entities `CDUser`, `CDWorkoutLog`, `CDSessionPolicy`, `CDActiveSession`, `CDOutsideActivity`, and the sync outbox `CDSyncChange`); changes sync to the account on Convex (M3). Nothing is stored in iCloud (ADR-0023) |
| **Engine** | Pure Swift, on-device, deterministic (no network, no LLM, <100ms) |
| **Apple integrations** | Sign in with Apple (through Clerk), HealthKit, StoreKit 2 |
| **Accounts** | Clerk (`ClerkKit`, the app's one third-party Swift package) for Apple, Google and email-code sign-in |
| **Backend** | None behind the core loop; `convex/` holds the account data the app syncs to in the background (M3, owned per Clerk identity) and, separately, the anonymous-telemetry sink (US-T03), reached by a plain `URLSession` POST (US-T04) that the user's opt-out flag gates (US-T06) and a shared-secret + per-caller rate-limit abuse guard fronts (US-T14) |
| **Coach** | Convex actions (`convex/coach.ts`) calling OpenAI's Responses API with `store: false`, with a server-side Premium entitlement fed by App Store Server Notifications (ADR-0017); not behind the deterministic core loop |
| **LLM proxy** | `proxy/` is a content-stateless Cloudflare Worker kept for deferred Variety Language (Anthropic); its `POST /coach` route is no longer called by any app build |
| **Bundle ID** | `com.reptoday.app` |

The premium Coach is implemented on Convex (M4, ADR-0017); its verification and release status lives in `artifacts/reports/coach-agent-m4/validation.md`. The Coach only talks and proposes changes the user confirms; the deterministic on-device engine remains sovereign over every workout and safety filter.

---

## Architecture

```
┌─────────────────────────────────────────────────┐
│  Views (SwiftUI)                                │
│  Access services via @Environment(\.services)   │
└──────────────────┬──────────────────────────────┘
                   │
┌──────────────────▼──────────────────────────────┐
│  ViewModels (@Observable classes)                │
│  Async service calls, UI state management       │
└──────────────────┬──────────────────────────────┘
                   │
┌──────────────────▼──────────────────────────────┐
│  Service Protocols (Services/Protocols/)         │
│  Async methods + sync analytics acceptance; mocks│
└──────────────────┬──────────────────────────────┘
                   │
┌──────────────────▼──────────────────────────────┐
│  ServiceContainer (DI/)                          │
│  Holds all services, injected at the app root    │
│  Swap one line to replace a mock with the real   │
└─────────────────────────────────────────────────┘
```

**Key design decisions:**

- **Protocol-based services** - all services are protocol-defined with mock implementations. To swap a mock for a real implementation, change one line in `ServiceContainer`; views and viewmodels remain untouched. Service methods are `async throws`, with one deliberate exception: `AnalyticsServiceProtocol.record(_:)` is synchronous and never throws, because anonymous telemetry synchronously transfers ownership into a bounded buffer while encoding, persistence, retry, and delivery remain off the product path.
- **CoreData with domain separation** - domain models are plain `Codable` structs; CoreData entities convert via `toUser()`/`update(from:)`-style methods, with complex nested fields stored as JSON-encoded `Data`. The core loop works fully offline; every change also lands in a sync outbox in the same save and uploads to the account when online (M3).
- **Deterministic engine** - the workout engine runs entirely on-device with no network or LLM calls (see below).
- **Environment-based DI** - `ServiceContainer` holds all service instances, injected at the app root via a custom `EnvironmentKey`.

---

## The Deterministic Engine

The on-device engine builds every session as a **Training Day** (M1, ADR-0012 to ADR-0015, resized by ADR-0018); `CONTEXT.md` owns the vocabulary.
**Step 0 overrides** run first and are no-ops in the steady state: a cold start seeds the first sessions from the reported fitness level (the Start Seed, eased by a `too_hard` rating and retired once there is enough history), and a Return after a break from the user's own rhythm (at least a week, and one and a half times their usual gap between sessions, ADR-0036) serves a deliberately easy session.

1. **Rotation** - Push -> Pull -> Legs, advancing only on a completed Training Day, with a Rest Day owed after each Cycle until a session-free day; "Train anyway" forfeits it, and an Outside Activity defers the group it worked (`TrainingRotation`).
2. **Filter pool** - movement access (staples only for beginner and intermediate users until the Strength Phase, ADR-0007), injuries and recent skips; everything is bodyweight (Zero-Equipment Floor).
3. **Slot plan** - up to 2 warm-up stretches, one circuit of main slots by length (5 min 1, 10-15 min 2, 20-30 min 3; a request clamps to 5-30 through `SessionLength`) plus Core Sprinkles, and up to 2 cooldown stretches matched to the day. A Push or Pull Day's slot 3 is a Practice Movement; a Pull Day trains the row ladder and today's back accessory, the posture and stability ladders taking turns ([ADR-0028](docs/adr/0028-pull-day-back-accessory-rotation.md)); a Legs Day trains squat, lunge and today's hinge, the bridge and hip-hinge ladders taking turns ([ADR-0027](docs/adr/0027-thirty-minute-session-cap.md)). Each ladder serves its current rung, and Focus Areas order the movements they cover first, never choosing a Legs Day's ladders.
4. **Earned Reps** - 4 sets always; reps in steps of 5 inside the level's range, climbing 5 per qualifying session, with Fixed Targets for Forearm Plank and Dead Bug (`AdaptiveOverload`, `RepGrammar`). A rung clears by climbing, one step per finished session (`RepGrammar.climb`, ADR-0033). Padding and Practice never advance anything.
5. **Fit** - reps first (cut toward the short-session floor, or padded toward the top of the range), then rest (the round rest up to 60s). A session never runs past the length picked except by the floor of the day's ladders and its shortest warm-up stretch: it gives up the Abs extra Core Sprinkle, a Practice Movement, its cooldown stretches and every warm-up stretch but one first, then opens with a 30-second hold in place of a longer stretch, never giving up a ladder ([ADR-0027](docs/adr/0027-thirty-minute-session-cap.md), [ADR-0034](docs/adr/0034-a-session-over-its-length-gives-up-bookend-stretches.md), [ADR-0035](docs/adr/0035-a-short-session-over-its-length-opens-with-its-shortest-stretch.md)). A session that cannot fill runs short, and Today shows the honest time.

In-session **swap** keeps the slot's role and set count (a Practice slot substitutes at Practice reps), or returns a clear "no alternative" when no safe peer fits.

---

## Project Structure

```
RepToday/
├── ios/RepToday/RepToday/
│   ├── App/                 # App entry point (RepTodayApp.swift)
│   ├── DesignSystem/        # Theme tokens (Theme.swift)
│   ├── Models/              # Domain enums and Codable structs
│   ├── Persistence/         # CoreData stack, conversions, and the sync outbox store
│   ├── Services/
│   │   ├── Protocols/       # Service protocol definitions
│   │   ├── Mock/            # Mock implementations wired in ServiceContainer
│   │   ├── Engine/          # Deterministic workout-engine pipeline steps (pure, on-device)
│   │   ├── Programmer/      # Deterministic AI Programmer (re-program trigger detection, plateau diagnosis, Default Duration learning, templated policy note, and the persistence-backed re-weighting service that composes them; pure logic on-device)
│   │   ├── ActiveSession/   # In-progress session persistence seam (ActiveSessionStore protocol + InMemoryActiveSessionStore) so an abandoned session survives backgrounding/relaunch and can be resumed or discarded (US-K04); the post-session recorder (SessionCompletionService + protocol) that writes the WorkoutLog and does the completion bookkeeping - Consistency Score refresh + cold-start handoff (US-L01) plus the minimal, cold-start-safe in-place rating update recordPerceivedDifficulty (US-L02) - and the pure SessionSummary behind the celebration screen's muscle/mobility coverage (US-L01)
│   │   ├── Analytics/       # Telemetry sinks: the live Convex POST (US-T04), the inert no-op fallback, and the Debug-only XCUITest probe harness (US-T06)
│   │   └── …                # Consistency/, Progress/, Language/, Auth/, Health/, Subscription/ - see AGENTS.md for the full listing
│   ├── DI/                  # ServiceContainer + environment injection
│   ├── ViewModels/          # @Observable view models
│   ├── Views/               # SwiftUI screens (Onboarding, Ready, ActiveSession, Progress, Paywall, Settings, plus RootView)
│   ├── Utilities/           # AppState (routing and telemetry identity/consent), LegalLinks, and shared helpers
│   └── Resources/           # Exercises.json, Assets.xcassets, RepToday.storekit (Trainer pose art under Assets.xcassets/Trainer, Trainer clips under ExerciseClips - see docs/asset-attribution.md)
├── ios/RepToday/RepTodayTests/     # The default suite (XCTestCase + @testable import), plus the shared seams every suite is expected to use instead of its own copy: EvidenceOutput, HostedSurface/AccessibilityTree, DefaultsSnapshot
├── ios/RepToday/RepTodayUITests/   # The out-of-process XCUITest bundle under its own scheme, for the few things only a real touch can exercise; HealthAccessPrompt is its shared helper
├── convex/                  # Account data sync (M3), the Coach agent and Premium entitlement (M4), and the anonymous-telemetry sink; no core-loop backend
├── package.json             # npm root for the Convex functions - standard Convex layout puts it here, not in convex/ (see convex/README.md)
├── tools/                   # Release/telemetry tooling, guarded Coach runtime helpers, and the offline US-T13 reconciliation harness
├── proxy/                   # Content-stateless key-holding Worker for deferred Variety Language; its retired Coach route is no longer called by the app
├── evals/agent-failures/    # Replays mistakes coding agents kept making against the real Claude Code and scores them; its README says how to run and edit it
├── gtm/03-site/             # Canonical reptoday.app static source: root variants, the shared Waitlist form script, hosted privacy policy, shared headers, Source-link redirects, and deploy guide
├── docs/                    # Implementation log, test-coverage map, Coach runtime-auth reference, asset-attribution ledger
├── .claude/agent/tasks/     # Strategic plan + implementation PRD (source of truth)
├── AGENTS.md                # Repo guidance and architecture reference - the real file
└── CLAUDE.md                # @AGENTS.md pointer; edit AGENTS.md
```

---

## Source of Truth

| Document | Purpose |
|----------|---------|
| The v6.0 strategic PRD under `.claude/agent/tasks/` | Strategic plan (v6.0) - the discipline-first vision plus the v6 wedge (a daily-adaptive AI Programmer that writes a per-user Session Policy the deterministic engine runs on). Supersedes the prior v5 strategic PRD (kept for reference). |
| `.claude/agent/tasks/prd-fitsnack-mvp-v6_0702.md` | Implementation PRD and live progress tracker - the v6 MVP as ~51 user stories (US-A01 … US-N05) with acceptance criteria. Supersedes `prd-fitsnack-mvp_0626.md` (v5, kept for reference). |
| `.claude/agent/tasks/prd-funnel-instrumentation_260803.md` | A second, in-progress PRD - anonymous product telemetry for the 90-day PMF test, as `US-T##` stories. The analytics seam (US-T02), Convex sink (US-T03), anonymous install identity (US-T05), URLSession transport (US-T04), opt-out/disclosure (US-T06), all 13 emission sites (US-T07...T12), and the later trial-conversion emission have landed. Delivery now uses a bounded durable outbox, an iOS background-execution lease, foreground/relaunch recovery, and sink-side `eventId` idempotency. US-T14 abuse-hardened `POST /logEvent`; Release targets production only with private Keychain-backed token injection. US-T13 (ground-truth reconciliation) remains the one open story. |
| `.claude/agent/tasks/prd-continuous-circuit-sessions_260814.md` | A third PRD, now complete - the hands-free follow-along player (`US-CC##`) that replaced the manual tap-to-advance active-session player: auto-advancing work windows, circuit rounds ("Round N of M"), non-verbal audio cues, a first-run explainer, and full accessibility acceptance, plus the even-round engine timing model (ADR-0003) every training block now runs on. |
| `.claude/agent/tasks/prd-round-cap-wide-circuits.md` | A fourth, complete PRD - caps every training-block exercise at **2-4 rounds** (`US-RC##`) and fills longer sessions by adding distinct movements instead of more rounds; ADR-0004 and the `CONTEXT.md` "Wide Circuit" term record the settled design. |
| `.claude/agent/tasks/prd-phase-2-strength-coach-analytics_260825.md` | A fifth, complete PRD - makes the earned Strength Phase real and visible, adds the premium Coach and its two-writer safety boundary (ADR-0005), and adds premium strength-journey analytics. The Coach it added was replaced by the Convex agent (ADR-0017). |
| `CLAUDE.md` | Repo conventions and architecture for contributors and AI assistants - an `@AGENTS.md` pointer; edit `AGENTS.md`, which links detailed reference docs. |
| `convex/README.md` | The account data's reference since M3 ("Account data": Clerk auth, the owned tables, `sync:push`/`sync:pull`, account deletion) and the telemetry sink's own reference: the `events` table, the `logEvent` contract, `POST /logEvent`, the US-T14 abuse guard (shared secret + rate limiting), its boundary suite, the deliberate non-goals, the residual it still carries, and the Waitlist pages' separate `POST /webEvent` route. |
| `gtm/03-site/DEPLOY.md` | The canonical Cloudflare Pages workflow for the public static site, including the source inventory and the production publication/credential gate. |
| `docs/implementation-log.md` and `docs/implementation-log/` | What has actually been built, story by story - the narrative behind each landed story; since 2026-12-24 one file per story in the folder. |
| `docs/test-coverage.md` and `docs/test-coverage/` | The test-coverage map; since 2026-12-24 each new area has its own file in the folder. |
| `docs/asset-attribution.md` | The source/license ledger every third-party asset must have a cleared row in before it ships. |

Always check the PRD for the relevant story before building a feature.

---

## Getting Started

### Prerequisites

- **Xcode 26+** (Clerk's ClerkKit package needs Swift tools 6.2)
- **iOS 17.0+ Simulator or device**
- **XcodeGen** (to generate the project from `project.yml`)

```bash
brew install xcodegen
```

### Build & Run

```bash
# Generate the Xcode project
xcodegen generate --spec ios/RepToday/project.yml

# Build for the simulator
xcodebuild -project ios/RepToday/RepToday.xcodeproj -scheme RepToday \
  -sdk iphonesimulator -configuration Debug \
  -destination 'generic/platform=iOS Simulator' build

# Or open in Xcode
open ios/RepToday/RepToday.xcodeproj
```

### Run Tests

```bash
tools/ios-test.sh quick                 # every unit suite that shows no screen
tools/ios-test.sh quick <suite> ...     # the same, plus the named screen suites
tools/ios-test.sh only <suite>[/<test>] # only these, unit or UI
tools/ios-test.sh full                  # the whole unit suite, as GitHub runs it
```

The script makes a simulator for the run and deletes it afterwards, so none is left booted and holding memory.
`AGENTS.md` ("Build & Run") says which of these a change needs; GitHub runs the whole unit suite on iOS 18 for every pull request that changes the app, and on iOS 26 after its merge.
The `RepToday` scheme builds the app and runs the `RepTodayTests` target; everything except the XCUITests lives in it.

`RepTodayUITests` is a second scheme on purpose: it installs and launches the app in a booted Simulator and drives it out of process, so folding it into `RepToday` would make every unit run wait on an app launch and inherit its failure modes.
Run it when the touch path is what is in question - it is the only place a production control is actually pressed rather than hosted.

```bash
tools/ios-test.sh only WelcomePageUITests
```

If the Mac has no iPhone 16 simulator type, name another with `IOS_TEST_DEVICE`; `xcrun simctl list devicetypes` lists them.

### The telemetry sink (`convex/`)

Only needed when working on `convex/` - the iOS app builds, runs, and tests without any of it. The app's transport to this sink exists (US-T04's `LiveAnalyticsService`), and every emission site now calls it - app entry (US-T07), the onboarding funnel (US-T08), the Ready Screen (US-T09), the session lifecycle (US-T10), the weekly rollup (US-T11's `week_active`), and the monetization funnel (US-T12's `paywall_shown`/`trial_started`/`subscribe`). A Debug build uses the dev sink and a Release archive uses production, each only when its private token reached the build. The other caller is US-T06's Debug-only, launch-argument-gated XCUITest probe.
Which deployment a build talks to is the per-configuration `REPTODAY_ANALYTICS_ENDPOINT` build setting in `ios/RepToday/project.yml`: Debug points at dev deployment `courteous-dogfish-560`, and Release at production deployment `sensible-spider-810`. US-T14's companion `REPTODAY_ANALYTICS_SECRET` is committed for no configuration, because this repository is treated as public (its visibility has changed before): Release receives it from the captain-owned macOS Keychain through `tools/archive-release.sh`, and Debug reads the dev value from an untracked xcconfig that `tools/dev-telemetry-secret.sh install` writes from the Keychain. It is sent on every POST and checked against the target deployment's `ANALYTICS_SHARED_SECRET`. A Debug build made without it (a fresh clone, CI) still builds and runs and simply sends no usage data; `convex/README.md` ("The dev secret on a Mac") has the steps, including a Debug build on a phone. This shipped value is an extractable cost-raiser, not strong authentication; the per-install/per-IP limiter remains the authoritative abuse bound. Before building, the archive script runs the live production validator and requires two replays of one stable `eventId` to return `204` while producing exactly one row, so the idempotent backend must be deployed first. Missing endpoint or token stays inert and nonfatal. Provisioning, rotation, rollback, and secret-free validation evidence live in `artifacts/reports/production-telemetry/validation.md`.
Whether it talks at all is the user's call: US-T06's opt-out flag is read fresh on every emission, so a launch carrying `-AppState.analyticsEnabled NO` posts nothing to any deployment - the one mechanism that reaches an app the test process launched but never built.
Read that as one of two guards rather than as passed by every launch: `OnboardingImperialUITests` passes it always, and `TelemetryOptOutUITests` passes it only where being opted out is the assertion, holding its opted-in legs off the wire by interception instead - the probe harness swaps the transport's `URLSession` for an in-process counting `URLProtocol`, which is what lets those legs run with the gate genuinely open.
So every launch in that suite carries consent-off **or** the probe, and neither is not representable: the postures are a `TelemetryPosture` enum with no case meaning neither, and every launch goes through `TestApp` (`RepTodayUITests/TestApp.swift`), the bundle's sole `XCUIApplication`, whose only launch entry point takes a posture by value - so a test cannot hold a raw launchable app.
`XCUIApplication` is a framework type any file can still construct, so the guarantee is "cannot ship a bypass" rather than "cannot type one": `UITestLaunchGuardTests` (`RepTodayTests/UITestLaunchGuardTests.swift`, in the unit bundle so it runs on the routinely-run `-scheme RepToday test` gate) scans every `RepTodayUITests` source and fails that run if `XCUIApplication(` is constructed anywhere but `TestApp.swift`.
That build guard replaced the retired runtime detector, which only detected a bypass after the fact and had a verified blind spot - a standalone bare `app.launch()` as a test's only launch; a source scan has no launch orderings to miss.
See `docs/test-coverage.md` for which leg carries which guard, why each of those details is there rather than obvious, and the coverage the guard honestly has.
It needs **Node.js 22+** and npm (the `convex` package dropped Node 20 in 1.49; CI runs Node 24); the npm project is at the repo root rather than inside `convex/`, because Convex bundles every file under the functions directory.

```bash
npm install
npm run typecheck         # tsc --noEmit over convex/ - the deploy config and the test one
npm test                  # vitest + convex-test: the POST boundary and reconciliation suites, in process
npx convex dev --once     # deploy the schema + functions to your own dev deployment
npx convex env set ANALYTICS_SHARED_SECRET <secret>   # US-T14: without it the route fails closed (500)
npx convex data events    # read rows back
```

`convex/_generated/` is committed, so `npm run typecheck` and `npm test` both work in a fresh clone with no deployment configured (the two `npx convex` commands do need one).
`convex.json` sets `aiFiles.enabled` to `false`: from `convex` 1.51.2 on, `npx convex dev` and `npx convex codegen` run by a coding agent otherwise append a Convex section to `AGENTS.md`, which keeps its own maintenance rules.
US-T04 added the behavioural boundary suite (`convex/http.test.ts`), and the US-T13 harness now also tests its indexed internal read (`convex/reconcile.query.test.ts`) and pure tabulator (`convex/reconcile/tabulate.test.ts`). All run in process against no deployment; `.github/workflows/ci.yml` runs them (with `npm run typecheck`) on every PR into `main`. Production operators use `tools/validate-production-telemetry.sh` for the authenticated sink boundary and stable-`eventId` duplicate replay, and `tools/validate-release-telemetry-client.sh` for the real Release client. The private archive command invokes the first check as a mandatory backend-first prerequisite; deployment steps and sanitized results are in `artifacts/reports/production-telemetry/validation.md`.

### Continuous integration

`.github/workflows/ci.yml` gates every PR into `main` (and pushes to it, except the iOS job, which runs on pull requests only) in parallel jobs. The two jobs that need a Mac run only when a file they read changed (`tools/ci-inputs.py` lists those files; the `scope` job applies the list and checks that no build setting commits a usage-data secret). The jobs include the [offline Coach diagnostics gate](docs/coach-final-auth-diagnostics.md#validation), `sink` (ubuntu: `npm ci` + `npm run typecheck` + `npm run test`) and `ios` (macos-15, Xcode 26.3, iPhone 16 on an iOS 18 simulator - `xcodegen generate`, fails if the generated project carries a usage-data secret (`tools/check-no-committed-telemetry-secret.py`), then builds and **runs** the `RepToday` unit suite, validates the processed `RepToday.app/Info.plist`, and performs a **build-for-testing-only** compile of the `RepTodayUITests` scheme, since XCUITests launch the app out of process and are slow/flaky on a hosted runner). `.github/workflows/ios-26.yml` (check "iOS app (iOS 26)": macos-26, Xcode 26.5, an iPhone on the newest iOS 26.x simulator runtime) runs the same unit suite on the current OS once an app change is on `main`, so an iOS 26-only test break shows there, not on the PR, unless someone starts it on the branch by hand; the XCUITest compile and the OS-independent generated-project secret, metadata and Trainer-art checks run only in `ios`, and the release tooling's own tests (the telemetry-secret scripts against offline stand-ins, the archive script, the metadata validator) run in `coach`. The same validator runs against the archived app in `tools/archive-release.sh`; `tools/validate-app-bundle-metadata.py` owns that metadata contract. CI needs no secrets: the app's HealthKit/Sign in with Apple entitlements make a fully unsigned build crash the app-hosted test runner, so it uses cert-less ad-hoc signing (`CODE_SIGN_IDENTITY=-`, team/profile cleared) which loads entitlements on the simulator without any certificate. The local `no-mistakes` pipeline is unchanged.
Both iOS jobs start their simulators from the files one kept after its first start (`tools/ci-simulator.sh`), which `.github/workflows/kept-simulators.yml` puts in GitHub's cache whenever the image brings a new iOS runtime. The same script stops the simulators' push notification service, which on GitHub's Macs retries and logs without a pause and slows every test; `tools/ci-unit-tests.sh` then runs the unit suite, half of it on each of two simulators on iOS 18.
`.github/workflows/ask-again-for-macs.yml` asks again for the jobs GitHub drops when it has no free Mac, up to five times, on Linux; `.github/scripts/ask-again-for-macs.py` says which runs qualify.
`.github/workflows/app-test-script.yml` tests `tools/ios-test.sh` against stand-ins for Xcode, on Linux, when the script or a test file changes.

---

## Design System

Rep Today uses a consistent design token system via `Theme.*` (`Theme.Colors`, `Theme.Typography`, `Theme.Spacing`) - always use these, never hardcode colors, fonts, or spacing.
The app is dark only: a true black background, five vivid colors with one job each (sun and the push, pull, legs and rest day colors), Bricolage Grotesque for headlines and every number, Inter for reading text, all scaling with Dynamic Type.
`ios/RepToday/RepToday/DesignSystem/Theme.swift` owns every value (sizes, radii, colors, type), and `tools/fonts/README.md` owns the bundled fonts.

---

## Roadmap

| Phase | Focus | Status |
|-------|-------|--------|
| **MVP** | Discipline-Phase loop: deterministic engine, Consistency Score, PhaseEvaluator, onboarding, CoreData | In Progress |
| **Phase 2** | Language-only LLM features (template-free summaries, weekly narratives), full Strength-Phase catalog, equipment variants | Planned |

The MVP never calls an LLM (summaries are template-based) and ships no gamification, social features, or equipment-based exercises.
See the PRD's Non-Goals section for the full list.

---

## License

All rights reserved. This is a private project.
