# PRD: The 30-Minute Session Cap (2026-12-08)

- Status: **Approved by the captain (2026-12-08).** Every decision below was settled with the captain in a design grill on 2026-12-08. M1 landed in RepToday PR 280; M2 and US-SC10 land together.
- Story prefix: `US-SC##` (session cap).
- New decision on landing: ADR-0027 (Thirty minutes is the longest session), drafted in Appendix B.
- Supersedes, on landing: [ADR-0018](../../../docs/adr/0018-session-sizing-and-day-matched-bookends.md)'s 45 and 60 minute sizing (the fourth and fifth main slots, the 45-60 Core Sprinkle tier, the Variation slot) and [ADR-0013](../../../docs/adr/0013-fixed-four-sets-five-step-reps.md)'s 45/60 rest and pause caps.
- Amends, on landing: `prd-health-coach-sizing-signout_261112.md` decisions 1-6 (their 45/60 rows), and the Glutes Focus Area behavior of decision 20 of `prd-ppl-rest-accounts-coach-agent_261110.md` on a Legs Day.
- Delivery: two parallel PRs once approved (decision 7) - the **RepToday PR** (milestones M1-M4) and the **Mandu PR** (milestone M5) - then a coordinated release (M6).

## Introduction

RepToday sells one promise: a complete, zero-equipment session sized to the time a busy, desk-bound adult actually has.
A 30-minute session is enough for that audience, and the marketing from here on is about 5- to 30-minute workouts with no equipment.
Someone with 45 minutes or longer is not the person RepToday is for: they could have a home gym or go to an actual gym.

Today the app offers 5, 10, 15, 20, 30, 45 and 60 minutes, and the engine carries machinery that exists only for the two longest lengths: a fourth and fifth main slot, a never-filled Variation slot, longer pause and rest caps, and a second Core Sprinkle tier.
This PRD removes 45 and 60 minutes everywhere and deletes everything that exists only for them, clamps stored 45/60 values to 30, keeps every Legs ladder progressing inside the smaller session, and rewrites every forward-looking surface to "5 to 30 minutes, no equipment".

## Goals

- The longest session anywhere in RepToday - the Ready Screen, onboarding, the learned default, the Coach - is 30 minutes.
- Code that exists only for 45/60 is deleted, not hidden.
- A TestFlight user whose stored default or in-progress session is 45/60 keeps working without seeing an error.
- All four Legs ladders keep progressing on a 20-30 minute Legs Day.
- Every forward-looking surface says "5 to 30 minutes, no equipment"; history stays as written.

## Interview decisions and where this PRD carries them

| # | Decision (captain's answer, 2026-12-08) | Carried by |
| --- | --- | --- |
| 1 | Full removal, not hide-only: cap at 30 and delete everything that exists only for 45/60 - the extended blend shape (41-60), the 4th and 5th main slots, the 60-minute Variation slot, the 45/60 rest and pause caps, and the 45-60 Core Sprinkle tier. A new ADR supersedes ADR-0018's 45/60 sizing and records why 30 is the ceiling, including the audience reasoning. | US-SC01, US-SC04, US-SC05, US-SC10 |
| 2 | Stored data: a stored 45 or 60 default (onboarding seed, learned EWMA, Ready Screen default) clamps silently to 30 by snapping; a persisted in-progress 45/60 session plays out as built if resume replays the stored steps without needing deleted logic, otherwise it is silently discarded; past logs and Outside Activities are untouched (Outside Activity logging keeps its 1-600 minute range). | US-SC02, US-SC03 |
| 3 | Marketing: rewrite every forward-looking surface to "5 to 30 minutes, no equipment" - both landing-page variants, the RepToday README and CONTEXT.md, the onboarding accessibility label, and in Mandu the RepToday README one-liner and `gtm/gtm-master-prompt-v2.md` (adding that people with 45+ minutes and a gym are not the audience). History stays. Stale unpublished gr0wthlab Review Queue drafts are rejected through Mandu review, not hand-edited. The site is redeployed in the release. App Store Connect text and social bios are a manual check at release. | US-SC01, US-SC09, US-SC10, US-SC11, US-SC12 |
| 4 | Coach proposes only 5-30 (`convex/coachTools.ts` length enum and `LENGTH_CHOICES`, the `coachModel.ts` fallback); asked for 45 or 60 it says plainly that RepToday sessions top out at 30 and offers 30, without suggesting stacking sessions or going elsewhere. The app clamps any stray 45/60 proposal from an older server to 30. The server change ships in the same release. | US-SC07, US-SC08 |
| 5 | Retire Variations entirely (role, catalog entries, `variationOf`; CONTEXT.md marks Variation retired, like Wide Circuit). On a Legs Day at 20-30 minutes the third slot alternates between the two hinge ladders (`hinge_bridge` one Legs Day, `hinge_hip` the next, per Legs Day completed) so all four Legs ladders keep progressing; squat and lunge stay fixed; Push/Pull keep their one Practice Movement in slot 3. The rotation rule goes in the new ADR. | US-SC05, US-SC06, US-SC10 |
| 6 | The hinge rotation is fixed for everyone; the Glutes Focus Area only orders the day's hinge first and pads it first, never adds a second hinge ("emphasis, never the Rotation"). | US-SC06 |
| 7 | Delivery: two parallel PRs once implementation is approved - one RepToday PR (app, engine, Coach server, landing page, docs) and one Mandu PR (GTM package) - each through the full automated review, then a coordinated release (TestFlight build, production Convex deploy, site redeploy). The pending build-7 phone test proceeds independently. | Milestones; US-SC12 |

## Verified facts on current main (`a232244`, 2026-12-08)

- **The length vocabulary has one source**, `DefaultDurationLearning.chipValues = [5, 10, 15, 20, 30, 45, 60]` (`Services/Programmer/DefaultDurationLearning.swift:37`), read by the Ready chips (`ViewModels/ReadyViewModel.swift:119`), the onboarding picker (`Views/Onboarding/OnboardingView.swift:871`) and the onboarding story strip (`Views/Onboarding/OnboardingStorySteps.swift:392`); the strip's accessibility label is a separate literal, "Sessions from 5 to 60 minutes" (`OnboardingStorySteps.swift:408`).
- **Nothing clamps a stored length.** The Ready Screen seeds its selection from `user.duration.defaultMinutes` unchecked (`ReadyViewModel.swift:260`); today's choices are honored only if the value is a chip (`ReadyViewModel.swift:265`); the Coach's today snapshot reads `choices.minutes ?? user.duration.defaultMinutes` unchecked (`Services/Coach/CoachTodayReader.swift:67`); a legacy record seeds its duration from `profile.typicalAvailableMinutes` (`Persistence/CDUser.swift:59-60`); and the engine sizes whatever `requestedMinutes` it is given (`SessionAssembly.swift:1128-1143`, `fit` at `:338`).
  `SessionShapeTemplate.select` clamps into `supportedRange = 5...60` (`Services/Engine/SessionShapeSelection.swift:45,61`), but only to pick the stored `SessionShape` (`SessionAssembly.swift:342`).
- **Resume replays the stored session.** `ActiveSessionState` persists the whole `Workout` and its slots (`Models/ActiveSessionState.swift:60-62`); the player reads each block's own `transitionSeconds` (`ActiveSessionViewModel.swift:1547-1551`) and each station's `restSeconds` (`:1556-1559`), never the engine's caps or slot counts.
  The only engine constant on that path that a 45/60 session depends on is `SessionAssembly.maxRestSeconds = 120`, which clamps every rest the player opens (`ActiveSessionViewModel.swift:954`); a beginner's 45/60 round rest is exactly 120 (`SessionAssembly.swift:64-71`).
  `CustomWorkout.restRange` allows up to 180 (`Models/CustomWorkout.swift:59`), so the same clamp also bounds Custom Workout rests today.
  Decision 2's "plays out as built" branch therefore applies, provided `maxRestSeconds` stays 120.
- **No Variation exists.** `Resources/Exercises.json` has no `variationOf` entry; the role, field, slot, loader validation and swap exclusion exist only for a Variation that never shipped (`Models/TrainingDay.swift:75-85`, `Models/Exercise.swift:85-91`, `SessionAssembly.swift:1197-1266`, `Services/Mock/MockExerciseService.swift:268-281`, `Services/Engine/ExerciseSwap.swift:201-203`).
  The `hasTrainerArt` parameter threaded through `assemble`/`assemblePass`/`planBlocks`/the slot planner exists only to gate the Variation (`SessionAssembly.swift:237-249,301,319,334,388,491,544,1055,1082,1106,1213`).
  `SessionVariation` (the Ready Screen's **Different workout** press) is unrelated and stays.
- **Legs Day ladders today** (`SessionAssembly.swift:1288-1320`): one squat-side and one hinge-side lead, each the side's stalest, then the stalest of the remaining two, ties broken in canonical order (`squat`, `lunge`, `hinge_bridge`, `hinge_hip`).
  Observed over six consecutive 20- or 30-minute Legs Days with no Focus Area: squat, lunge and `hinge_bridge`/`hinge_hip` alternating - but only because the three ladders of one session share a `completedAt` and fall to the tie-break; after a 5-minute squat-only Legs Day the next 20-minute one is lunge, `hinge_bridge` and `hinge_hip`, with no squat (Appendix D).
- **Focus Areas choose ladders today, not only order them.** `mainStations` orders the day's ladders with `focusFirst` and then takes `prefix(slots)` (`SessionAssembly.swift:1183-1189`).
  Observed: Glutes gives both hinges on every 10-30 minute Legs Day (no squat-side ladder at 10-15; squat and lunge alternating in the third slot at 20-30); Legs gives squat and lunge and no hinge on every 10-15 minute Legs Day; `FocusAreaTests.swift:133` pins the Legs case (Appendix D).
  The Strength Phase needs all four Foundations, and Legs needs a cleared Squat side **and** Hinge side (`CONTEXT.md:97,106-107,110`), so those users cannot clear Legs at those lengths.
- **The Coach's length tool** is `change_today_length` with `enum: [5, 10, 15, 20, 30, 45, 60]` (`convex/coachTools.ts:57-65`), validated against `LENGTH_CHOICES` (`:194`, `:258-260`); the stub model matches `\b(5|10|15|20|30|45|60)\b` (`convex/coachModel.ts:151-153`); the instructions say nothing about a length limit (`convex/coachPrompt.ts:20-31`); the prompt states the stored default as "Usual session length" (`convex/coachPrompt.ts:187-188`).
  The app decodes a `todayLength` proposal's minutes unchecked (`Models/CoachMessage.swift:170-171`) and writes them to today's choices (`Services/Coach/CoachProposalApplier.swift:61-63`); a stray 60 is then silently ignored by the Ready Screen (`ReadyViewModel.swift:265`) even though the card said "Make today 60 minutes" (`Views/Coach/CoachProposalCards.swift:20-21`).

## Milestones

| Milestone | Stories | Lands in | Independently testable by |
| --- | --- | --- | --- |
| M1 - Length list and clamps | US-SC01, US-SC02, US-SC03 | RepToday PR | Unit suite; simulator: chips, picker, upgrade-in-place clamp, resume of a saved 45 |
| M2 - Engine removal, Variation retirement, hinge rotation | US-SC04, US-SC05, US-SC06 | RepToday PR | Unit suite (fit harness, invariants, Legs sequence); simulator Legs Day walk |
| M3 - Coach server and app clamp | US-SC07, US-SC08 | RepToday PR | `npm test`, `coachEval` on the dev deployment, `CoachEndToEndUITests` |
| M4 - Copy, landing page, docs and ADR-0027 | US-SC09, US-SC10 | RepToday PR | Copy sweep (Appendix C) returns only history; local site preview; link check |
| M5 - Mandu GTM package | US-SC11 | Mandu PR | Copy sweep over the package; Mandu's own review |
| M6 - Release | US-SC12 | After both PRs merge | Production Convex, TestFlight build 8, live site, manual store/social check |

M1 lands first in the RepToday PR's commit order because it is the user-visible cap and makes every later engine change unreachable at 45/60 from the UI; M2 can then delete the engine paths without a window where a chip reaches deleted code.
M3 is independent of M1-M2 and can be built in parallel inside the same PR.
M5 runs in parallel with M1-M4.

## User Stories

### M1 - Length list and clamps (RepToday PR)

#### US-SC01: Five lengths, one owner

**Description:** As a user, I want the app to offer 5, 10, 15, 20 and 30 minutes, so every length I can pick is one RepToday is built for.

**Acceptance Criteria:**

- [ ] One owner holds the length vocabulary and its maximum (recommended: a new `SessionLength` in `Services/Engine/` with `choices = [5, 10, 15, 20, 30]`, `range = 5...30` and `snapped(_:)`, replacing `DefaultDurationLearning.chipValues`/`snappedToChip`); every reader in inventory A1 reads it.
- [ ] The Ready Screen offers five chips (5-30) in its sideways row and in its accessibility-size flow layout.
- [ ] Onboarding's "How long do you usually have?" grid offers five chips and its story strip draws five tiles; the strip's accessibility label reads "Sessions from 5 to 30 minutes", built from the owner rather than a literal.
- [ ] The 3-column onboarding grid lays out 3 + 2 without a stretched or orphaned-looking last row (light, dark, default and accessibility text sizes).
- [ ] Every doc comment naming 45/60 chips is updated (`ReadyView.swift:10`, `ReadyViewModel.swift:117`).
- [ ] Full unit suite passes.

**Validation tests:**

- Change: `ReadyViewModelTests.swift:507-509` (`testDurationChipsAreCanonicalVocabulary`) to `[5, 10, 15, 20, 30]`; `DefaultDurationLearningTests.swift:52-53` (38 now snaps to 30, 100 clamps to 30) and `:70`; `TodayOnboardingVisualDirectionTests.swift:97` (the AX5 chip-wrap check names five chips; keep its "wraps onto more lines" assertion only if five AX5 chips still wrap at 375 pt, otherwise assert they stay on screen).
- Add: a `SessionLength` unit test (choices, range, snapping including 45 -> 30, 60 -> 30, 37.5 -> 30, 12.5 -> 10 tie-break to the shorter chip).
- Add: an assertion in an onboarding hosted test that the story strip's label is "Sessions from 5 to 30 minutes" and the grid holds five chips.
- Change UI tests: `RepTodayUITests/FoundationsUITests.swift:25-40` taps "60 minute session" - move it to "30 minute session" (its point is the longest session, not 60).
- **Simulator E2E (lane-owned simulator):** fresh install, walk onboarding, then Today.
  Capture the onboarding duration step, the onboarding story strip, and the Ready Screen chip row (scrolled to its end) in light and dark at the default text size and at `accessibility-extra-extra-extra-large`.
  **Evidence:** 12 PNGs (3 screens x 2 appearances x 2 sizes) under `artifacts/reports/US-SC01/`, plus the XCUITest log line that reads the strip's accessibility label; every capture shows 30 as the last length, nothing clipped, 44 pt (60 pt on active screens) targets intact.
  **Failure indicator:** a 45 or 60 anywhere, a clipped chip, or a last onboarding row that reads as broken.

#### US-SC02: Stored 45/60 values snap to 30

**Description:** As a TestFlight user who once chose 45 or 60 minutes, I want the app to open on 30 without asking me anything.

**Acceptance Criteria:**

- [ ] Decoding a `User.Duration` (CoreData, sync pull, any `Codable` path) snaps `defaultMinutes` and `onboardingSeedMinutes` into the owner's choices and caps `completedDurationEWMA` at 30, so every reader sees at most 30 (`Models/User.swift:73-87`).
- [ ] `User.Duration.seeded(minutes:)` snaps, so a legacy record seeded from `profile.typicalAvailableMinutes` 45/60 opens at 30 (`Persistence/CDUser.swift:59-60`).
- [ ] `DefaultDurationLearning.learned` caps the EWMA at 30 after folding, so a resumed 45-minute completion cannot lift the default above 30.
- [ ] A read of today's choices drops a stored length outside the choices (`Services/Coach/TodayChoices.swift`), so the Coach snapshot (`CoachTodayReader.swift:67`) never reports 45/60.
- [ ] The engine entry clamps `requestedMinutes` into `5...30` in the one place both `assemble` and `planSession` pass through, so no caller can build a session longer than 30.
- [ ] When the snapped value differs from what was stored, the profile is saved once so the account copy (and the Coach prompt's "Usual session length", `convex/coachPrompt.ts:187-188`) also reads at most 30.
- [ ] `profile.typicalAvailableMinutes` and every past `WorkoutLog`/`OutsideActivity` stay as stored; Outside Activity keeps `1...600` (`OutsideActivity.maxDurationMinutes`).
- [ ] Nothing about the snap is shown to the user.

**Validation tests:**

- Change: `CoreDataServicesTests.swift:94,101` round-trips `.seeded(minutes: 45)` and asserts 45 - use a valid length for the ratchet test and add a separate clamp test; `UsingWithoutAnAccountTests.swift:774` with `:210` seeds an account at 45 and asserts the pulled duration equals it - seed a valid length, and add a pull test where the server holds 60 and the phone reads 30; `ReadyViewModelTests.swift:41-42` builds a user at `defaultMinutes: 60` - use 30; `OnboardingViewModelTests.swift:140-141` uses 60 as a fixture length - use 30.
- Add: `User.Duration` decode tests (60/45/60 EWMA -> 30/30/30; 20 unchanged; seed 60 -> 30); a `DefaultDurationLearning` test folding a 45-minute completion into an EWMA of 30 stays at 30; a today's-choices read test (stored 60 -> nil); an engine test that `assemble(requestedMinutes: 60)` returns a workout with `requestedMinutes == 30` and planned time within tolerance of 30.
- **Simulator E2E (upgrade in place):** on a lane-owned simulator install the current `main` build (build 7 equivalent), onboard choosing 60, confirm Today shows 60; install the US-SC02 build over it without erasing; launch.
  **Evidence:** before/after PNGs of Today (60 selected, then 30 selected with five chips), and a `simctl` log of the two installs, under `artifacts/reports/US-SC02/`.
  **Failure indicator:** an error, an empty Today, a 60 chip, or a session longer than 30 minutes.

#### US-SC03: A saved 45/60 session plays out as built

**Description:** As a TestFlight user who paused a 45-minute session before the update, I want to resume and finish it.

**Acceptance Criteria:**

- [ ] `SessionAssembly.maxRestSeconds` stays 120 and its doc says why: it is the player's ceiling for saved sessions and Custom Workouts, no longer a cap the engine plans to.
- [ ] A persisted `ActiveSessionState` built at 45 or 60 decodes, resumes and plays to completion with its stored blocks, stations, transitions and rests (including a fourth/fifth main station and a second Core Sprinkle), and its log records `requestedMinutes` 45/60 as played.
- [ ] Discarding it still emits `session_abandoned` as today.
- [ ] No branch discards a saved 45/60 session (decision 2's discard branch does not apply; see Verified facts).

**Validation tests:**

- Change: `ActiveSessionViewModelTests.swift:525-526` (`testRoundRestPlaysUpToTheBeginnerCapAndNoFurther`) compares `maxRestSeconds` to `roundRestCap(for: .beginner, requestedMinutes: 60)`, which is deleted - assert `maxRestSeconds == 120` directly and that a stored 120-second round rest plays in full; `ActiveSessionViewModelTests.swift:490` uses a `requestedMinutes: 45` fixture - keep it as the saved-session case.
- Add: a resume test that decodes a fixture `ActiveSessionState` JSON captured from a 45-minute beginner Push Day built on `main` (4 main stations, 2 Core Sprinkles, 2:00 round rests, a grown transition), resumes it hands-free to completion, and asserts the log's stations, `requestedMinutes == 45` and that no rest was shortened.
  Commit the fixture next to the test so the shape stays pinned after the engine can no longer build it.
- **Simulator E2E:** on the current `main` build start a 45-minute session, play two stations, background and terminate the app; install the US-SC03 build over it; open Today, tap Resume, play to completion (hands-free with Done/Skip rest).
  **Evidence:** PNGs of the Resume offer, a mid-session round-rest timer showing 2:00 (beginner), the completion screen, and the Progress entry showing the 45-minute session, under `artifacts/reports/US-SC03/`.
  **Failure indicator:** no Resume offer, a crash, a rest cut to 1:00, or the log missing.

### M2 - Engine removal, Variation retirement and the hinge rotation (RepToday PR)

#### US-SC04: Delete the 45/60 engine paths

**Description:** As a maintainer, I want the engine to hold only what a 5-30 minute session uses.

**Acceptance Criteria:**

- [ ] `SessionShapeTemplate.blendExtended` is deleted and `supportedRange` is `5...30` (`SessionShapeSelection.swift:29-32,45,56,70`); `blendFull` covers 21-30.
- [ ] `mainSlotCount` returns 1 (5 min), 2 (10-15), 3 (20-30) and has no 45/60 branch (`SessionAssembly.swift:106-115`).
- [ ] `coreSprinkleCount` returns 0 (5-10) and 1 (15-30), plus one with Abs (`SessionAssembly.swift:117-123`).
- [ ] `maxTransitionSeconds`, the level branch of `roundRestCap`, `shortSessionMaxMinutes` and `SessionPlan.transitionCap` are deleted; the round rest grows to one constant cap of 60 (renamed from `shortSessionMaxRoundRestSeconds`), and the pause between stations is always `transitionSeconds` (`SessionAssembly.swift:42-71,836-845,939-973,1134-1143`).
- [ ] `WorkoutBlock.transitionSeconds` stays decodable for saved sessions (`Models/Workout.swift:46-50`, doc updated); `.primal` stays a circuit for saved sessions (`SessionAssembly.swift:712-717`).
- [ ] Every doc comment that names 41-60, 45 or 60 as a live length is rewritten (inventory A1), including the stale primal comments (`Models/Enums.swift:28-29,159`, `ActiveSessionViewModel.swift:14,81,1187`).
- [ ] `toleranceSeconds`, 4 sets, the rep grid, reps as the fit lever, the drop step and the honest shortfall are unchanged.
- [ ] Full unit suite passes and `TrainingDayFitHarnessTests` reports every length x level x day x Focus Area set at 5-30 inside tolerance or an honest shortfall.

**Validation tests:**

- Delete: `SessionShapeSelectionTests.swift` cases `testFortyFiveMinutesIsBlendExtended` (`:35`), `testSixtyMinutesIsBlendExtended` (`:39`), `testBlendFullToBlendExtendedBoundary` (`:58`); rewrite `testEverySupportedMinuteFallsInTheExpectedBand` (`:66`, now 5...30), `testAboveRangeClampsToBlendExtended` (`:94`, now 31/60/120 clamp to `blendFull`), `testSelectionIsDeterministic` (`:103`), `testTemplateMapsToCanonicalShape` (`:114`).
  Rewrite `USE01RangeEvidenceTests.swift` (`:7-8,87-140`) as a 5-30 range transcript (or delete it, since `SessionShapeSelectionTests` covers the mapping).
- Rewrite: `SessionAssemblyTests.swift` `testRestRailsFollowLengthAndLevel` (`:369-388`, one 60-second round-rest cap and a fixed 15-second pause at every length and level), delete `testLongSessionsFillWithRestNotSets` (`:392-395`), and move `testFullBookendsDoNotStarveTheMobilityPool` (`:208-212`), `testAnOverlongSessionDropsTheLastMainSlotsAndNeverTheFirst` (`:274-276`), `testGenerationLatencyUnder100ms` (`:417-421`), `testReturnAndReentryRampHoldAgainstPreReturnCapacity` (`:613-622`) from 60 to 30 minutes, checking each still tests what its name says.
- Trim every length sweep from `[5, 10, 15, 20, 30, 45, 60]` to `[5, 10, 15, 20, 30]`: `SessionAssemblyTests.swift:23`, `TrainingDaySessionTests.swift:8`, `TrainingDayFitHarnessTests.swift:17`, `DifferentWorkoutTests.swift:28` (and `:297`'s `[5, 20, 60]`), `BookendComplementSelectionTests.swift:25`, `GenerousRuntimePaceTests.swift:77`, `PatternEmphasisPolicyTests.swift:19`, `UniformSessionShapeTests.swift:21`, `StrengthPrimaryRegressionTests.swift:7,25,201`, `FixedTargetSessionSweepTests.swift:16-17`, `SessionGenerationBenchmarkTests.swift:48-50,303`, `StartSeedTests.swift:1381`, `SitsLongBookendBiasTests.swift:202,243`, `StapleMovementsTests.swift:324,348,505,551,588`, `PushLegsLadderTests.swift:225,237,351`, `FirstWeekContrastTests.swift:90`, `USCC08PaceEvidenceTests.swift:251,275-283`, `SessionAssemblyTests.swift:239,485,497,577,714`.
- Rewrite the 45/60-specific cases: `TrainingDaySessionTests.swift:46,91-92` (movement ceilings become 8 at 30 minutes, 9 with Abs), `:102-107` (a Push Day's slots at 20-30 are main, main, practice), `:119-146` (Practice at 30 rather than 60), `:187-188` (a long-session pad test moves to 30), `:216-218`, `:337-342`; `FocusAreaTests.swift:113-114,140-145,164-166,172-195,197-214` (Abs gives 2 Core Sprinkles at 15-30), delete `:219-233` (`testTheHollowLadderIsWhyABeginnerOrIntermediateGetsTwoCoreSprinkles`, a 45-60-only consequence) and `:261-263`; `BookendComplementSelectionTests.swift:71-108,209-239,281-304` (the beginner long Push Day press alternation of ADR-0018 is a 45/60 consequence - re-derive which 20-30 cases still exhaust the matches, delete the rest); `FixedTargetTests.swift:94-106` (`testFortyFiveMinuteSessionsServe...` moves to 30), `:150-159`, `:297-301`, `:326-350`, `:417-426`; `SessionCompletionServiceTests.swift:215`; `SessionAssemblyTests.swift:746-761` (the evidence transcript drops 45/60).
- Add: a guard that no assembled session at 5-30 for any level, day, Focus Area set and regime has more than 3 main/practice stations or more than 1 Core Sprinkle (2 with Abs), and none plans a pause above 15 seconds or a round rest above 60.
- Change UI test: `RepTodayUITests/TrainingDayUITests.swift:3,24-85` (`testAFortyFiveMinuteTrainingDayPlaysEndToEnd...`) becomes the 30-minute walk ("30 minute session", at most 8 movements).
- **Evidence:** the fit harness transcript at 5-30 (`TrainingDayFitHarnessTests` output) attached to `artifacts/reports/US-SC04/validation.md`.

#### US-SC05: Retire Variations

**Description:** As a maintainer, I want the never-shipped Variation removed so the engine has no slot that cannot fill.

**Acceptance Criteria:**

- [ ] `StationRole.variation`, `Exercise.variationOf`, `variationStations`, `variationItem`, the `variationSlots` arithmetic, the `hasTrainerArt` parameter chain and `hasBundledTrainerArt`, the loader's Variation validation and its two `ExerciseLibraryError` cases, and the swap's Variation exclusion are deleted (inventory A1).
- [ ] `fit`'s drop order reads "the Abs Focus Area's extra Core Sprinkle first, then the last main slot (a Practice Movement, then a ladder's rung), never the last main station".
- [ ] A persisted `Exercise` carrying a `variationOf` key still decodes (synthesized decoding ignores the unknown key; pinned by a test).
- [ ] `CONTEXT.md` marks **Variation** retired, in the style of **Wide Circuit (retired)**, pointing to ADR-0027.
- [ ] `docs/asset-attribution.md` needs no row (no asset added or removed).

**Validation tests:**

- Delete: `VariationSlotTests.swift` (whole file); the `.variation?` case in `SessionAssemblyTests.swift:448-449`; the Variation check in `TrainingDaySessionTests.swift:84`.
- Add: `ModelsTests` decodes an `Exercise` JSON that carries `"variationOf": "push_standard"` and a `LoggedExercise` without a role; an `ExerciseLibraryTests` case that the shipping catalog loads with the Variation rules gone.
- **Evidence:** `git grep -n -i 'variationOf\|StationRole.variation\|\.variation\b' ios/` returns only `SessionVariation` (Different workout) hits, recorded in `artifacts/reports/US-SC05/validation.md`.

#### US-SC06: The Legs Day hinge rotation

**Description:** As a user on 20-30 minute Legs Days, I want squats and lunges every Legs Day and my two hinge ladders taking turns, so all four Legs ladders keep climbing.

**Acceptance Criteria:**

- [ ] On a 20-30 minute Legs Day the main stations are the squat ladder, the lunge ladder and **today's hinge**: `hinge_bridge` on one Legs Day and `hinge_hip` on the next, alternating per Legs Day completed (decision 5); today's hinge is the hinge ladder worked longer ago, never-worked first, `hinge_bridge` on a tie (Resolved question 4).
- [ ] Today's hinge is decided before Focus Areas and before a Different workout press are applied; neither changes which hinge ladder is today's (decision 6; Resolved question 6: a press varies the bookends and the Core Sprinkle, and at 10-15 minutes which squat-side ladder fills).
- [ ] Glutes orders today's hinge first and pads it first; it never adds the other hinge ladder (decision 6). Legs orders squat and lunge first.
- [ ] At every length a Focus Area only orders and pads the Legs ladders the day would train anyway (Resolved question 3): a 10-15 minute Legs Day is the stalest squat-side ladder plus today's hinge, a 20-30 minute one is squat, lunge and today's hinge, and at 5 minutes the focused side takes the one slot as documented today; so Glutes never gives two hinges and Legs never gives squat and lunge without a hinge at 10-15 minutes.
- [ ] When today's hinge ladder has no eligible rung (an injury, movement access), the slot falls back to the other hinge ladder if it has one, else stays empty and the fit fills the time; a lower-back flag that removes hinge entirely leaves squat and lunge.
- [ ] Push and Pull Days are unchanged: two ladders plus one Practice Movement in slot 3 at 20-30 minutes.
- [ ] The Rotation, the Core Sprinkle rotation, the Strength Phase evaluator and the Legs Foundation rule (either hinge chain clears the Hinge side, `CONTEXT.md:97-107`) are unchanged.
- [ ] `TrainingDay.ladders`' doc (`Models/TrainingDay.swift:30-33`) and the `orderedLadders` doc (`SessionAssembly.swift:1288-1291`) describe the rotation.

**Validation tests:**

- Rewrite: `TrainingDaySessionTests.swift:151-160` (`testALegsDayLeadsWithOneSquatSideAndOneHingeSideLadder`, built on a 45-minute session that held all four ladders) and delete `:161-163` (`testALegsDaysFifthSlotIsItsFirstLaddersPracticeMovement`).
- Add (unit, `TrainingDaySessionTests` or a new `LegsHingeRotationTests`): fold six consecutive Legs Days at 20 and at 30 minutes through `planSession` and a log of each, for each level; assert every day holds squat and lunge and exactly one hinge, and the hinge reads bridge, hip, bridge, hip, bridge, hip (or hip-first for a history that last worked bridge).
- Add: the mixed-length sequences that break today's tie-break order (Appendix D run 2: a 5-minute squat-only Legs Day, then 20-minute Legs Days; a 10- or 15-minute Legs Day between 30-minute ones) - every 20-30 minute day still holds squat, lunge and exactly one hinge, the hinge ladder worked longer ago.
- Add: the same sequence with Glutes (one hinge, ordered first and padded first, same alternation), with Legs, with a Different workout press on each day (hinge unchanged), and with a fixture library in which one hinge ladder has no eligible rung (the other hinge ladder fills the slot).
- Change: `FocusAreaTests.swift:126-134` (`testAFocusedLadderIsOrderedFirstAndTakesTheSlotOnAShortSession`) per Resolved question 3: the 5-minute asserts stay (Shoulders takes the slot, Glutes gives a hinge), but `:133`'s "Legs puts both squat-side ladders ahead of the hinge side" (`Set(mains) == ["squat", "lunge"]` at 15 minutes) becomes one squat-side ladder plus today's hinge with the squat-side ladder first.
- Add (`FocusAreaTests`): at 10 and 15 minutes Glutes gives today's hinge first plus the stalest squat-side ladder, and Legs gives the stalest squat-side ladder first plus today's hinge; over a run of 10-15 minute Legs Days with either focus, both the Squat side and the Hinge side of the Legs Foundation are trained (Appendix D shows neither is today).
- **Simulator E2E:** a throwaway XCUITest walk (`TestApp`, stub sign-in) at 20 minutes: Push, Pull, Legs, then the Rest Day's **Train anyway**, Push, Pull, Legs, playing each session to completion.
  **Evidence:** PNGs of both Legs Days' Today lists showing squat, lunge and a bridge-ladder movement on the first and a hip-hinge-ladder movement on the second, under `artifacts/reports/US-SC06/`; a hosted render of the same two Today screens over seeded histories (light and dark) as the committed, re-runnable proof.
  **Failure indicator:** a Legs Day with two hinges or none, the same hinge ladder twice running, or squat or lunge missing.

### M3 - Coach server and app clamp (RepToday PR)

#### US-SC07: The Coach offers only 5-30

**Description:** As a Premium user who asks the Coach for an hour, I want a plain answer and a 30-minute offer.

**Acceptance Criteria:**

- [ ] `change_today_length`'s enum and `LENGTH_CHOICES` are `[5, 10, 15, 20, 30]` (`convex/coachTools.ts:64,194`); `parseToolCalls` drops any other value (`:258-260`).
- [ ] The stub model matches only 5-30 and maps "45", "60" and "an hour" to a 30 proposal with the plain answer (`convex/coachModel.ts:151-153`).
- [ ] `COACH_INSTRUCTIONS` states that RepToday sessions run 5 to 30 minutes, and that asked for longer the Coach says plainly they top out at 30 and offers 30 through the tool, without suggesting stacking sessions or going elsewhere (`convex/coachPrompt.ts:20-31`).
- [ ] The prompt's "Usual session length" line states at most 30 (`convex/coachPrompt.ts:187-188`), covering an account copy an older client has not yet rewritten.
- [ ] `convex/coach.ts:364`'s `1...120` check on the app's today snapshot is unchanged, so an un-updated build 7 still gets Coach replies.
- [ ] Custom Workouts are capped at 30 minutes (Resolved question 5): the instruction at `convex/coachPrompt.ts:60` becomes "fit the time they ask for, up to 30 minutes (or 15 to 25 minutes)", and asked for a longer one the Coach gives the same plain "top out at 30" answer; no app-side cap, since the user reviews and edits every Custom Workout.
- [ ] `npm run typecheck` and `npm test` pass.

**Validation tests:**

- Add (`convex/coach.test.ts`): a `change_today_length` call with 45, 60 and 7 yields no `todayLength` proposal; 30 yields one; the tool schema's enum equals `LENGTH_CHOICES`; the stub answers "I have an hour today" with a 30 proposal.
- Add (`convex/coachPrompt.test.ts`): the instructions carry the 5-30 rule and the no-stacking, no-elsewhere wording, and the Custom Workout instruction carries "up to 30 minutes"; a stored default of 60 renders as "Usual session length: 30 minutes."
- Add (`convex/coachEval.ts`): `{ id: "custom-workout-hour", message: "Write me a 60 minute workout for today.", expect: "customWorkout" }` with a check that the reply says 30 is the top and the proposed workout's planned length is at most 30 minutes.
- Add (`convex/coachEval.ts`): `{ id: "length-hour", message: "I've got a full hour today, make it 60 minutes.", expect: "todayLength" }` with checks that the reply says 30 is the top, that the proposal is 30, and that it names no second session, gym or other app; and a 45-minute variant.
- **Convex checks:** `npm run typecheck`, `npm test`, and `coachEval` with the real model against the development deployment after `npx convex dev --once`.
  **Evidence:** the eval's JSON summary (passed/total, the two new cases' replies) in `artifacts/reports/US-SC07/validation.md`.

#### US-SC08: The app clamps a stray 45/60 proposal

**Description:** As a user on the new build talking to an older server, I want a 60-minute proposal to become a 30-minute one, so the card and Today agree.

**Acceptance Criteria:**

- [ ] Decoding a `todayLength` proposal snaps its minutes to the owner's choices (`Models/CoachMessage.swift:170-171`), so the card reads "Make today 30 minutes" and applying it sets 30.
- [ ] Undo restores the previous length as today.

**Validation tests:**

- Add (`CoachViewModelTests` or `CoachMessage` decode tests): a stored message with `{"kind":"todayLength","minutes":60}` decodes to `.todayLength(minutes: 30)`; applying it writes 30 to today's choices and the Ready Screen generates 30.
- **Simulator E2E:** `CoachEndToEndUITests` (opt-in, `REPTODAY_E2E_COACH=1`, development deployment) gains a step: ask "I have an hour today, make it 60 minutes", confirm the card reads "Make today 30 minutes", apply it, and see Today at 30.
  **Evidence:** the run's `.xcresult` attachments plus PNGs of the reply, the card and Today, under `artifacts/reports/US-SC08/`.

### M4 - Copy, landing page, docs and ADR-0027 (RepToday PR)

#### US-SC09: The landing pages say 5 to 30

**Description:** As a visitor, I want the site to say what the app does: 5 to 30 minutes, no equipment.

**Acceptance Criteria:**

- [ ] `gtm/03-site/index.html:69,215,253` and `gtm/03-site/index-b.html:232,270` say "5 to 30 minutes" in the same sentence shapes ("a complete session, 5 to 30 minutes, no equipment", "anywhere from 5 to 30 minutes", "All durations, 5 to 30 minutes").
- [ ] No other page claims a longer session (`privacy.html`, `support.html` carry none today).
- [ ] The site is checked locally per `gtm/03-site/DEPLOY.md` at 390 px and 1440 px; production publication is US-SC12.

**Validation tests:**

- `grep -nE '60|45' gtm/03-site/*.html` returns only the 1:45 clock and non-duration numbers.
- **Evidence:** desktop and mobile PNGs of both variants' changed sections from a local preview, in `artifacts/reports/US-SC09/`.

#### US-SC10: Docs, CONTEXT.md and ADR-0027

**Description:** As a future contributor, I want the 30-minute ceiling and the hinge rotation recorded where I will look.

**Acceptance Criteria:**

- [ ] `docs/adr/0027-thirty-minute-session-cap.md` lands from Appendix B (Status: Accepted, dated).
- [ ] ADR-0018 and ADR-0013 gain a one-line "Superseded in part by ADR-0027" status note pointing forward; their bodies are not rewritten.
- [ ] `CONTEXT.md` updates Training Day (`:160`), Core Sprinkle (`:182`), the rest and pause line (`:41`), marks Variation retired (`:190-194`), and adds the hinge rotation to Training Day; the Focus Area entry (`:243-248`) states that Glutes and Legs order and pad, never choose the Legs ladders.
- [ ] `README.md:5,21,61,194,196` and `AGENTS.md:8,107,109` say 5-30 and describe the slot plan and rest rules without 45/60; `AGENTS.md` gains a Source of Truth line for this PRD.
- [ ] `docs/test-coverage.md` rows 56, 172, 198 and 199 are updated or retired and a row is added for this PRD; `docs/implementation-log.md` gains a section.
- [ ] This PRD lands as `.claude/agent/tasks/prd-30-minute-session-cap_261208.md`.
- [ ] History stays: older PRDs, ADR bodies, `artifacts/` reports and the implementation log's earlier sections are not rewritten.

**Validation tests:**

- The Appendix C sweep over non-history paths returns nothing; every new link resolves (`CONTEXT.md` -> ADR-0027 -> ADR-0018/ADR-0013 and back).

### M5 - Mandu GTM package (Mandu PR)

#### US-SC11: The GTM package says 5 to 30, and who it is not for

**Description:** As the founder running marketing, I want every forward-looking RepToday marketing source to say 5 to 30 minutes and name who the app is not for.

**Acceptance Criteria:**

- [ ] `projects/RepToday/README.md:3` (the one-liner) says "(5-30 min)".
- [ ] `projects/RepToday/gtm/gtm-master-prompt-v2.md:15` says "Sessions 5-30 min", and its audience section (near `:59-61`) adds that people with 45 minutes or more and access to a gym are not the audience.
- [ ] Route (Resolved question 1, option (b)): the captain's 2026-12-08 decision authorizes a one-off direct edit of the Mandu `gtm/` files in this PR, outside the gr0wthlab package-change route of `Mandu/AGENTS.md:107-110`; `projects/RepToday/log/2026-12-<day>.md` records that authority, the decision date and every file changed.
- [ ] The living sources say 5 to 30 minutes (Resolved question 2): `gtm/02-brand/positioning.md:30`; `gtm/02-brand/brand-guidelines.md:120,201`; `gtm/01-research/product-facts-brief.md:11`; `gtm/09-extras/social-launch-kit.md:74,102,150,174,257`; the unpublished carousels `gtm/10-instagram/carousel-1-you-do-not-pick/caption.md:16`, `carousel-3-this-is-for-you-if/slide-07.html:16` (+ `caption.md:47`), `carousel-4-nothing-to-lose/slide-05.html:17` (+ `caption.md:42`), `carousel-5-a-floor-and-a-wall/slide-07.html:16` (+ `caption.md:41`), re-rendered with `gtm/10-instagram/render.sh` and their guards passing, with the matching rows of `gtm/10-instagram/claim-verification.md` (`:106,130,154`) and `gtm/10-instagram/README.md:84` updated; the App Store comps `gtm/09-extras/app-store-screenshots/src/01-ready-screen.html:38-39` and `02-duration-chips.html:38-39` (chips end at 30) and `05-free-forever.html:61` ("Every workout, 5 to 30 minutes"), with their PNGs re-rendered; and `gtm/09-extras/marketing-agent/angles.seed.json:51`.
- [ ] Mandu's stale site copy `gtm/03-site/` is not edited; the package README's map row for `03-site/` says it is a stale copy and points to RepToday's `gtm/03-site/` as canonical.
- [ ] History stays: research findings (including `gtm/01-research/pain-point-frequency.md` and `aso-landscape.md`), tournament pitches and judges, red-team records, the benchmark record, claim-verification history rows (`:417-470`), logs, teardowns, published posts and `gtm-master-prompt.md` (v1).
- [ ] Stale unpublished gr0wthlab Review Queue drafts that say 5-60 are rejected through Mandu review on gr0wthlab's sitting page, not hand-edited; this PR does not touch gr0wthlab.

**Validation tests:**

- The Appendix C Mandu sweep returns 5-60 claims only in the history files listed above and in the stale `gtm/03-site/` copy; the carousel guards in `render.sh` pass on the re-rendered slides; the re-rendered App Store comp PNGs show chips ending at 30; Mandu's own review passes.
- **Evidence:** the Mandu log entry, the sweep output and the re-rendered PNGs, listed in the Mandu PR description.

### M6 - Release

#### US-SC12: Coordinated release

**Description:** As the captain, I want the server, the app and the site to change together.

**Acceptance Criteria:**

- [ ] Order, each step with the captain's approval: (1) production Convex deploy of the RepToday PR's `convex/` (safe for build 7: it only stops proposing 45/60); (2) TestFlight build 8 (`CURRENT_PROJECT_VERSION` 7 -> 8 in `ios/RepToday/project.yml:67`) through `tools/archive-release.sh`; (3) site redeploy per `gtm/03-site/DEPLOY.md`.
- [ ] After (1): one Coach turn on the production deployment from build 7 asking for 60 minutes gets the plain answer and a 30 proposal.
- [ ] After (2): on a phone with build 7 data (a 60 default and a paused 45 session if possible), install build 8 and repeat the US-SC02/US-SC03 checks.
- [ ] After (3): the live `reptoday.app` and its B variant show "5 to 30 minutes".
- [ ] Manual check, outside the repositories: App Store Connect text (subtitle, description, keywords, screenshots) and social bios say nothing longer than 30 minutes.
- [ ] Stale gr0wthlab drafts rejected through Mandu review (decision 3).
- [ ] The pending build-7 phone test proceeds independently and is not blocked on this release.

**Validation tests:**

- **Evidence:** `artifacts/reports/US-SC12/validation.md` with the deploy outputs (deployment name and time, never a secret), the TestFlight build number, the live-site curl of the three changed lines, and the manual store/social checklist.

## Functional Requirements

- FR-1: The app offers exactly 5, 10, 15, 20 and 30 minutes, from one owner.
- FR-2: No stored, learned, chosen, proposed or requested length above 30 reaches the engine, the Ready Screen or the Coach snapshot; a 45/60 snaps to 30 silently.
- FR-3: The engine never plans a session longer than 30 minutes plus `toleranceSeconds`.
- FR-4: Main slots are 1 (5 min), 2 (10-15), 3 (20-30); Core Sprinkles are 0 (5-10), 1 (15-30), plus one with Abs; the round rest grows to at most 60 seconds and the pause between stations stays 15 seconds.
- FR-5: A saved 45/60 session resumes and plays as stored; `maxRestSeconds` stays 120.
- FR-6: The Variation role, field, slot and their validation do not exist; a persisted `variationOf` key still decodes.
- FR-7: A 20-30 minute Legs Day trains squat, lunge and one hinge ladder that alternates per Legs Day completed; no Focus Area or Different workout press changes which hinge.
- FR-8: The Coach proposes only 5-30 and answers a longer request with a plain "tops out at 30" and a 30 offer; the app snaps a stray 45/60 proposal to 30.
- FR-9: Past logs, Outside Activities (1-600 minutes) and `profile.typicalAvailableMinutes` are not rewritten.
- FR-10: Every forward-looking surface in both repositories says 5 to 30 minutes; history is untouched.

## Non-Goals (Out of Scope)

- Hiding 45/60 behind a flag, or keeping their engine paths "for later" (decision 1).
- Rewriting history: older PRDs, ADR bodies, `artifacts/` reports, logs, teardowns, published posts.
- Any change to gr0wthlab, including editing its Review Queue drafts.
- App Store Connect text and social bios (a manual check at release).
- New exercises, Variations content, or Trainer art.
- Changing Push/Pull slot plans, the Rotation, Rest Days, Earned Reps, Fixed Targets, the Strength Phase rule or Outside Activity ranges.
- Tightening the Convex today-snapshot range (`convex/coach.ts:364`).

## Design Considerations

- The Ready chip row gets shorter; at default sizes five chips may fit without scrolling on wider phones, which is fine - the row keeps its sideways scroll for narrow phones and the flow layout at accessibility sizes.
- The onboarding grid becomes 3 + 2; check that the second row's two chips sit at the same width as the first row's (the grid uses flexible columns, `OnboardingView.swift:879-881`).
- The story strip's five tiles each grow wider; check the 20 pt fixed-size numerals at the smallest supported width.
- Coach copy stays discipline-first: "Rep Today sessions top out at 30 minutes - want me to make today 30?" is the shape, never "go to a gym" and never "do two sessions".

## Technical Considerations

- Clamp once per entry: `User.Duration` decoding and seeding, the learning fold, today's choices, the Coach proposal decode, and the engine entry. Each is a one-line call to the owner; no screen re-implements it.
- The engine entry clamp makes the 45/60 paths unreachable before M2 deletes them, which keeps M1 and M2 independently testable.
- Decoding stays tolerant: removing `StationRole.variation` is safe because no catalog entry ever carried `variationOf`; removing `Exercise.variationOf` is safe because synthesized decoding ignores unknown keys.
- `WorkoutBlock.transitionSeconds`, `PrescribedExercise.stretchSeconds`, `.primal` blocks and `maxRestSeconds = 120` stay for saved sessions.
- The Convex change needs both tsconfigs (`npm run typecheck`) and `npm test`; the model eval needs `OPENAI_API_KEY` on the development deployment.

## Risks and Rollback

| Risk | Mitigation | Rollback |
| --- | --- | --- |
| A TestFlight user with a 60 default sees an error or an empty Today | Decode-time snap plus engine clamp; upgrade-in-place E2E (US-SC02) | Re-release build 7 behavior is not possible on TestFlight without a new build; fix forward with build 9 |
| A paused 45/60 session cannot resume | Resume replays stored steps; pinned by a captured fixture (US-SC03) | Fix forward; worst case the user discards it (it was never logged) |
| `maxRestSeconds` lowered by a later cleanup shortens saved rests | Its doc and a test pin 120 and say why | - |
| An older server proposes 60 to a new app | App-side snap (US-SC08) | - |
| The new server meets build 7, which still shows 45/60 chips | Server only stops proposing 45/60; build 7 keeps working; release order deploys server first | Redeploy the previous `convex/` commit to production |
| The hinge rotation changes Glutes users' Legs Days: at 20-30 minutes each hinge ladder drops from every Legs Day to every other, and squat and lunge rise from every other to every one | Accepted by decision 6; either hinge chain clears the Hinge side; recorded in ADR-0027 (for a default user with a uniform 20-30 history the sequence is unchanged, Appendix D) | Revert the rotation commit; the staleness order returns |
| Broad test churn (about 40 test files) hides a real regression | Trim sweeps mechanically, rewrite 45/60-specific cases by name (Validation tests), keep the fit harness as the gate | - |
| Mandu edits bypass gr0wthlab's package-change record, so its later proposals rest on a record that does not know the change | Resolved question 1: a one-off direct edit on the captain's decision, recorded in the Mandu log with every file changed | Revert the Mandu PR |
| Marketing drift: a stale surface still says 5-60 | Appendix C sweeps in both repos; manual store/social check | Patch the surface |

Rollback of the whole change is a revert of the RepToday PR plus a production `convex/` redeploy of the previous commit and a site redeploy; stored data needs no migration back, because nothing was rewritten except snapped defaults (a 30 default is valid in both versions).

## Success Metrics

- Zero sessions longer than 30 minutes generated after release (`session_started` `requested_minutes` <= 30 for build 8+).
- No crash or empty Today on upgrade from build 7 (TestFlight crash reports, the US-SC02/US-SC03 device check).
- Legs ladder coverage: over any two consecutive 20-30 minute Legs Days, all four ladders appear.
- Every forward-looking surface sweep returns clean.

## Resolved questions (2026-12-08)

Six questions came out of the code evidence; firstmate decided all six on 2026-12-08 under its standing design grant, each as recommended, with question 1 taking option (b).

1. **How do the Mandu `gtm/` edits land?** - **Direct edit, option (b).**
   Evidence: `Mandu/AGENTS.md:107-110` says Mandu applies a package change to `projects/RepToday/gtm/` only from an approved gr0wthlab item (the route of `8e4f276`), while decision 3 names a direct edit.
   Decision: the captain's 2026-12-08 decision authorizes a one-off direct edit of the Mandu `gtm/` files, recorded in the Mandu log; `projects/RepToday/README.md` is outside `gtm/` and is edited directly anyway.
   Effect: US-SC11 gains the route and log-entry criteria; the Risks row records the residual (gr0wthlab's record does not see the change).
2. **Which other Mandu files count as forward-looking?** - **The living sources.**
   Decision: change positioning, brand guidelines, the product-facts brief, the social launch kit, the unpublished Instagram carousels with their claim-verification and README rows, the App Store comps and their PNGs, and the marketing-agent seed; leave research findings, tournament and judge records, red-team records, the benchmark record, logs, `gtm-master-prompt.md` (v1) and claim-verification history as history; mark Mandu's `gtm/03-site/` copy stale in the package README rather than editing it.
   Effect: US-SC11 widens to those files (named with file:line there and in inventory A5), with re-render and guard checks.
3. **Does "a Focus Area orders, never chooses" apply to 5-15 minute Legs Days?** - **Yes, option (c), at every length.**
   Evidence: today Glutes gives both hinges and no squat-side ladder on every 10-15 minute Legs Day and Legs gives squat and lunge with no hinge (`SessionAssembly.swift:1183-1189`, Appendix D), so those users can never clear the Legs Foundation (`CONTEXT.md:97,106-107,110`).
   Decision: a Focus Area only orders and pads the Legs ladders the day would train anyway: 10-15 minutes is the stalest squat-side ladder plus today's hinge, 20-30 is squat, lunge and today's hinge, and at 5 minutes the focused side takes the one slot as documented today.
   Effect: US-SC06 gains the criterion and tests; `FocusAreaTests.swift:133`'s pinned "Legs puts both squat-side ladders ahead of the hinge side" at 15 minutes changes to one squat-side ladder plus today's hinge; the Focus Area copy (`Models/FocusArea.swift:44-45`) is unchanged; ADR-0027 and `CONTEXT.md`'s Focus Area entry state it.
4. **What does "alternates per Legs Day completed" count?** - **Staleness, option (b).**
   Decision: today's hinge is the hinge ladder worked longer ago (never worked first, `hinge_bridge` on a tie); it equals strict bridge/hip alternation whenever each Legs Day works one hinge, and stays correct after a 5-minute squat-only Legs Day or an injury fallback.
   Effect: US-SC06's first criterion names the mechanism; its mixed-length tests pin it.
5. **Should Custom Workouts be capped at 30 minutes?** - **Yes, in the Coach instructions.**
   Decision: `convex/coachPrompt.ts:60` becomes "fit the time they ask for, up to 30 minutes (or 15 to 25 minutes)", with the same plain answer for a longer request; no app-side cap.
   Effect: US-SC07 gains the criterion, a `coachPrompt.test.ts` assertion and a `coachEval` case; inventory A3 records the line.
6. **May a Different workout press on a 20-30 minute Legs Day change the hinge?** - **No.**
   Decision: the rotation is fixed for everyone; on a 20-30 minute Legs Day a press varies the bookends and the Core Sprinkle, and at 10-15 minutes which squat-side ladder fills.
   Effect: US-SC06's second criterion and its press test; ADR-0027 states it.

## Open Questions

None.

## Appendix A - Inventory of sites that change

Paths in A1-A4 are relative to the RepToday repository root; `RT/` abbreviates `ios/RepToday/RepToday/`.
"Doc" marks a comment-only change.

### A1. App code

| File:line | What | Change |
| --- | --- | --- |
| `RT/Services/Programmer/DefaultDurationLearning.swift:33-37` | `chipValues` 5-60, the one length list | Move to the new owner, `[5, 10, 15, 20, 30]` (US-SC01) |
| `RT/Services/Programmer/DefaultDurationLearning.swift:52-64,76-83` | EWMA fold and `snappedToChip` | Cap EWMA at 30; snap via the owner (US-SC02) |
| `RT/Services/Engine/SessionShapeSelection.swift:27-32,39,44-48,56,61,67-70` | `blendExtended` (41-60), `supportedRange 5...60`, `default:` branch | Delete `blendExtended`; range `5...30`; `21...30` blendFull (US-SC04) |
| `RT/Services/Engine/SessionAssembly.swift:7-15,29-33` | Header doc: 45/60 slots, Variation, long-session rests | Doc (US-SC04/05/06) |
| `RT/Services/Engine/SessionAssembly.swift:42-50` | `transitionSeconds` doc; `maxTransitionSeconds = 60` | Delete the cap; doc (US-SC04) |
| `RT/Services/Engine/SessionAssembly.swift:56-71` | `shortSessionMaxRoundRestSeconds`, `shortSessionMaxMinutes = 30`, `roundRestCap(for:requestedMinutes:)` 120/90/60 | One constant 60-second cap (US-SC04) |
| `RT/Services/Engine/SessionAssembly.swift:73-75` | `maxRestSeconds = 120` | Keep; doc says saved sessions and Custom Workouts (US-SC03) |
| `RT/Services/Engine/SessionAssembly.swift:106-115` | `mainSlotCount` `case ...45: return 4`, `default: return 5` | 1/2/3 only (US-SC04) |
| `RT/Services/Engine/SessionAssembly.swift:117-123` | `coreSprinkleCount` `minutes > shortSessionMaxMinutes ? 2 : 1` | Base 1 (US-SC04) |
| `RT/Services/Engine/SessionAssembly.swift:237-249,273,293,301-306,319,334,388,491,544` | `hasTrainerArt` parameter chain and `hasBundledTrainerArt` | Delete (US-SC05) |
| `RT/Services/Engine/SessionAssembly.swift:338` (and `assemble`/`planSession` entry) | `fit(&plan, targetSeconds: requestedMinutes * 60)` with an unclamped request | Clamp `requestedMinutes` to `5...30` at the shared entry (US-SC02) |
| `RT/Services/Engine/SessionAssembly.swift:761-768` | `fit` doc: "on a 45 or 60 minute session the pause", "(a Variation, then ...)" | Doc (US-SC04/05) |
| `RT/Services/Engine/SessionAssembly.swift:834-845` | Rest lever grows `transitionSeconds` toward `transitionCap` | Remove the pause lever (US-SC04) |
| `RT/Services/Engine/SessionAssembly.swift:939-947,968-973` | `SessionPlan.transitionCap`, `roundRestCap`; `isFullyRested` | Drop `transitionCap`; constant round-rest cap (US-SC04) |
| `RT/Services/Engine/SessionAssembly.swift:1045-1055,1082,1106` | Slot planner `hasTrainerArt` field | Delete (US-SC05) |
| `RT/Services/Engine/SessionAssembly.swift:1128-1143` | `isLong`, `transitionCap: isLong ? ...`, `roundRestCap(...)` | Simplify (US-SC04) |
| `RT/Services/Engine/SessionAssembly.swift:1166-1198` | `mainStations`: `focusFirst` before `prefix(slots)`; `variationSlots` | Legs candidates squat, lunge, today's hinge before Focus Areas; drop Variation (US-SC05/06) |
| `RT/Services/Engine/SessionAssembly.swift:1201-1266` | `variationStations`, `variationItem` | Delete (US-SC05) |
| `RT/Services/Engine/SessionAssembly.swift:1288-1320` | `orderedLadders` Legs leads and rest | Today's hinge rule (US-SC06) |
| `RT/Services/Engine/SessionAssembly.swift:1540-1541` | `lastDoneDates` doc "and the Variation slot" | Doc (US-SC05) |
| `RT/Services/Engine/ExerciseSwap.swift:201-203` | `candidate.variationOf == nil` | Delete (US-SC05) |
| `RT/Services/Mock/MockExerciseService.swift:38,41,73-76,268-281,304` | Variation loader errors and validation; Fixed Target `variationOf == nil` guard | Delete (US-SC05) |
| `RT/Models/TrainingDay.swift:30-33` | `ladders` doc: "a Legs Day uses all four of its ladders' current rungs" | Doc: hinge rotation (US-SC06) |
| `RT/Models/TrainingDay.swift:75-85` | `StationRole.variation` and `advancesProgression` | Delete the case (US-SC05) |
| `RT/Models/Exercise.swift:85-91` | `variationOf` | Delete (US-SC05) |
| `RT/Models/Workout.swift:46-50` | `transitionSeconds` doc "toward 60 on a 45 or 60 minute session" | Doc: kept for saved sessions (US-SC04) |
| `RT/Models/Enums.swift:28-29` | Pillar doc "extended (41-60 min) sessions" | Doc (US-SC04) |
| `RT/Models/Enums.swift:159` | SessionShape doc "`blend` for 11-60 min" | Doc: 11-30 (US-SC04) |
| `RT/Models/User.swift:73-87` | `User.Duration` decode and `seeded(minutes:)` | Snap on decode and seed (US-SC02) |
| `RT/Persistence/CDUser.swift:59-60` | Legacy seed from `typicalAvailableMinutes` | Covered by the seed snap (US-SC02) |
| `RT/Services/Coach/TodayChoices.swift:17` | `minutes: Int?` read raw | Drop non-choice values on read (US-SC02) |
| `RT/Services/Coach/CoachTodayReader.swift:67` | `choices.minutes ?? user.duration.defaultMinutes` | Covered by the snaps (US-SC02) |
| `RT/Models/CoachMessage.swift:170-171` | `todayLength` decode | Snap (US-SC08) |
| `RT/ViewModels/ReadyViewModel.swift:117-119,260,265` | Chip doc and source; seed from default; choices check | Read the owner (US-SC01/02) |
| `RT/ViewModels/ActiveSessionViewModel.swift:14,22,81,951,1187` | Docs naming 41-60 primal and the beginner round-rest cap | Doc (US-SC03/04) |
| `RT/Views/Ready/ReadyView.swift:10` | Doc "5/10/15/20/30/45/60" | Doc (US-SC01) |
| `RT/Views/Onboarding/OnboardingView.swift:871` | Picker options from `chipValues` | Read the owner (US-SC01) |
| `RT/Views/Onboarding/OnboardingStorySteps.swift:392,408` | Story strip tiles; "Sessions from 5 to 60 minutes" | Owner; label from the owner (US-SC01) |
| `ios/RepToday/project.yml:67` | `CURRENT_PROJECT_VERSION: "7"` | 8 at release (US-SC12) |

Unchanged on purpose: `OutsideActivity.maxDurationMinutes` (1-600), `CustomWorkout.restRange` (0-180), `RepGrammar` hold ranges (20-60 s, advanced 90; a hold length, not a session length), `ExerciseSwap`'s `workSecondsPerSet`, `SessionVariation`, and every other 45/60 literal in Appendix C's raw hit list (seconds, retry delays, row heights, MET examples).

### A2. Tests

Delete: `RepTodayTests/VariationSlotTests.swift` (whole file); `SessionShapeSelectionTests.swift:35-41,58-61`; `SessionAssemblyTests.swift:392-395` (`testLongSessionsFillWithRestNotSets`) and the `.variation?` case at `:448-449`; `TrainingDaySessionTests.swift:161-163` (`testALegsDaysFifthSlotIsItsFirstLaddersPracticeMovement`) and the Variation check at `:84`; `FocusAreaTests.swift:219-233` (`testTheHollowLadderIsWhyABeginnerOrIntermediateGetsTwoCoreSprinkles`).

Rewrite (45/60 behavior by name): `SessionShapeSelectionTests.swift:5,66-73,94-97,103-104,114-118`; `USE01RangeEvidenceTests.swift:7-8,87-140`; `SessionAssemblyTests.swift:208-212,274-276,341-388,417-421,613-622,746-761`; `TrainingDaySessionTests.swift:46,91-92,102-107,119-146,151-160,187-188,216-218,337-342`; `FocusAreaTests.swift:113-114,126-134,140-145,164-166,172-214,261-263`; `BookendComplementSelectionTests.swift:71-108,209-239,281-304`; `FixedTargetTests.swift:94-106,150-159,297-301,326-350,417-426,476-524`; `ActiveSessionViewModelTests.swift:449-490,515-526`; `ReadyViewModelTests.swift:41-42,507-509`; `DefaultDurationLearningTests.swift:48-60,70`; `CoreDataServicesTests.swift:94-101`; `UsingWithoutAnAccountTests.swift:210,774`; `OnboardingViewModelTests.swift:140-141`; `SessionCompletionServiceTests.swift:215`; `TodayOnboardingVisualDirectionTests.swift:97`; `USCC08PaceEvidenceTests.swift:251-283`.

Trim length sweeps to 5-30: `SessionAssemblyTests.swift:23,239,485,497,577,714`; `TrainingDaySessionTests.swift:8`; `TrainingDayFitHarnessTests.swift:17`; `DifferentWorkoutTests.swift:28,297`; `BookendComplementSelectionTests.swift:25`; `GenerousRuntimePaceTests.swift:77`; `PatternEmphasisPolicyTests.swift:19`; `UniformSessionShapeTests.swift:21`; `StrengthPrimaryRegressionTests.swift:7,25,201`; `FixedTargetSessionSweepTests.swift:16-17`; `SessionGenerationBenchmarkTests.swift:48-50,303`; `StartSeedTests.swift:1381`; `SitsLongBookendBiasTests.swift:202,243`; `StapleMovementsTests.swift:324,348,505,551,588`; `PushLegsLadderTests.swift:225,237,351`; `FirstWeekContrastTests.swift:90`; `FocusAreaTests.swift:114,143,200`.

UI tests: `RepTodayUITests/TrainingDayUITests.swift:3,24-85` (45-minute walk -> 30); `RepTodayUITests/FoundationsUITests.swift:25-40` (60 chip -> 30); `RepTodayUITests/CoachEndToEndUITests.swift` (add the 60-minute request step).

Add: `SessionLength` tests; `User.Duration` snap tests; EWMA cap test; today's-choices read test; engine-entry clamp test; saved-45 resume fixture test; no-45/60-shape guard; Legs hinge rotation sequence tests (plain, Glutes, Legs, press, injury fallback); `variationOf` tolerant-decode test; `todayLength` snap test; onboarding label test.

Unaffected literals (verified, leave): `HealthKitWorkoutSampleTests.swift:83-84` (a 60-minute log's calories), `OutsideActivityPersistenceTests.swift:15` and `CoachViewModelTests.swift:259` (a 45-minute swim), `CountWordingTests.swift:26,102`, `ProgressAnalyticsTests.swift:358`, `RepGrammarTests.swift:31`, `ModelsTests.swift` rest/hold seconds, `ExerciseSwapTests.swift:467-544`, `PersistenceTests.swift:360-630`.

### A3. Convex

| File:line | What | Change |
| --- | --- | --- |
| `convex/coachTools.ts:57-65` | `change_today_length` enum `[5, 10, 15, 20, 30, 45, 60]` | `[5, 10, 15, 20, 30]` (US-SC07) |
| `convex/coachTools.ts:194,258-260` | `LENGTH_CHOICES` and its check | Same list (US-SC07) |
| `convex/coachModel.ts:151-153` | Stub regex `\b(5|10|15|20|30|45|60)\b` | 5-30; 45/60/"hour" -> 30 with the plain answer (US-SC07) |
| `convex/coachPrompt.ts:20-31` | Instructions, no length rule | Add the 5-30 rule and wording (US-SC07) |
| `convex/coachPrompt.ts:60` | Custom Workout "fit the time they ask for" | "up to 30 minutes" (US-SC07, Resolved question 5) |
| `convex/coachPrompt.ts:187-188` | "Usual session length" from the stored default | State at most 30 (US-SC07) |
| `convex/coachEval.ts:115-128` | Eval cases | Add the 60 and 45 length cases (US-SC07) |
| `convex/coach.test.ts`, `convex/coachPrompt.test.ts` | Tool and prompt tests | Add cases (US-SC07) |
| `convex/coach.ts:364` | Today snapshot `1...120` | Unchanged (build 7 compatibility) |

### A4. RepToday copy and docs

| File:line | Change |
| --- | --- |
| `gtm/03-site/index.html:69` | "a complete session, 5 to 30 minutes, no equipment" |
| `gtm/03-site/index.html:215`, `gtm/03-site/index-b.html:232` | "anywhere from 5 to 30 minutes" |
| `gtm/03-site/index.html:253`, `gtm/03-site/index-b.html:270` | "All durations, 5 to 30 minutes" |
| `README.md:5,21,61,194,196` | 5-30 and the 5-30 slot and rest rules |
| `AGENTS.md:8,107,109` | 5-30; slot plan and Fit without 45/60; add this PRD to Source of Truth |
| `CONTEXT.md:41,160,182,190-194,243-248` | Rest/pause line; Training Day (with the hinge rotation); Core Sprinkle; Variation (retired); Focus Area |
| `docs/test-coverage.md:56,172,198,199` + new row | Shape bands, fit harness range, sizing bands, Variation row retired |
| `docs/implementation-log.md` | New section |
| `docs/adr/0027-thirty-minute-session-cap.md` | New (Appendix B) |
| `docs/adr/0018-...md:3`, `docs/adr/0013-...md:3-4` | One "Superseded in part by ADR-0027" status line each |
| `.claude/agent/tasks/prd-30-minute-session-cap_261208.md` | This PRD |

History, not changed: `docs/adr/0001,0003,0004,0010,0012,0014,0015` bodies, earlier `docs/implementation-log.md` sections, every older PRD in `.claude/agent/tasks/`, and `artifacts/`.

### A5. Mandu (`/Users/hcho/developer/fm_private/firstmate-private/projects/Mandu`)

Named by decision 3:

| File:line | Change |
| --- | --- |
| `projects/RepToday/README.md:3` | One-liner "(5-60 min)" -> "(5-30 min)" |
| `projects/RepToday/gtm/gtm-master-prompt-v2.md:15` | "Sessions 5–60 min" -> "Sessions 5–30 min" |
| `projects/RepToday/gtm/gtm-master-prompt-v2.md:59-61` | Add: people with 45 minutes or more and a gym are not the audience |

Further forward-looking surfaces found (Resolved question 2 changes the living ones in US-SC11; research files and the stale `gtm/03-site/` copy stay): `gtm/02-brand/positioning.md:30`; `gtm/02-brand/brand-guidelines.md:120,201`; `gtm/01-research/product-facts-brief.md:11`; `gtm/09-extras/social-launch-kit.md:74,102,150,174,257`; `gtm/10-instagram/carousel-1-you-do-not-pick/caption.md:16`; `gtm/10-instagram/carousel-3-this-is-for-you-if/slide-07.html:16` (+ `caption.md:47`); `gtm/10-instagram/carousel-4-nothing-to-lose/slide-05.html:17` (+ `caption.md:42`); `gtm/10-instagram/carousel-5-a-floor-and-a-wall/slide-07.html:16` (+ `caption.md:41`); `gtm/10-instagram/claim-verification.md:106,130,154,417-470`; `gtm/10-instagram/README.md:84`; `gtm/09-extras/app-store-screenshots/src/01-ready-screen.html:38-39`, `02-duration-chips.html:38-39`, `05-free-forever.html:61` and their PNGs; `gtm/09-extras/marketing-agent/angles.seed.json:51`; `gtm/01-research/pain-point-frequency.md:112,121`; `gtm/01-research/aso-landscape.md:77`; `gtm/03-site/index.html:689,837,862` and `index-b.html:855,880` (a stale copy).

History, not changed: `projects/RepToday/README.md:85,141` (milestone records), `gtm/gtm-master-prompt.md:14` (v1), `gtm/01-research/session-generation-benchmark-2026-08-10.md`, `gtm/02-brand/tournament/*` and `tournament-v2/*`, `gtm/02-brand/gate-test-asset-v2.html:84`, `gtm/08-redteam/*`, `gtm/09-extras/marketing-agent/out/*`, `gtm/05-social-pmf/creative-log.json`, `posts/01-social-1week-launch_260701.md:52`, `log/*`, `teardowns/*`, the `prd-*.md` copies.

## Appendix B - ADR-0027 draft

```markdown
# ADR-0027: Thirty minutes is the longest session

- Status: Accepted (decided 2026-12-08); implemented <date> (`US-SC01`...`US-SC12`; `Services/Engine/SessionLength.swift`, `Services/Engine/SessionAssembly.swift`, `Services/Engine/SessionShapeSelection.swift`, `Models/User.swift`, `convex/coachTools.ts`).
- Date: 2026-12-08
- Deciders: captain, via the 30-minute cap design grill (2026-12-08)
- Spec: `.claude/agent/tasks/prd-30-minute-session-cap_261208.md`
- Supersedes: [ADR-0018](0018-session-sizing-and-day-matched-bookends.md)'s 45 and 60 minute sizing - the fourth and fifth main slots, two Core Sprinkles at 45-60 minutes (three with Abs), and the Variation slot.
- Supersedes: [ADR-0013](0013-fixed-four-sets-five-step-reps.md)'s 45/60 rest rules - the pause between movements growing to 60 seconds and the round rest growing to the level cap.
- Relates to: `CONTEXT.md` -> "Training Day", "Core Sprinkle", "Variation" (retired), "Focus Area"; [ADR-0012](0012-push-pull-legs-rotation-with-rest-day.md); [ADR-0006](0006-foundations-push-pull-legs-core.md).

## Context

Rep Today is for busy, desk-bound adults who can give exercise 5 to 30 minutes, with no equipment.
The app also offered 45 and 60 minutes, and the engine carried machinery that only those lengths used: a fourth and fifth main slot, a Variation slot that never had content, a longer pause between movements, level-capped round rests up to two minutes, and a second Core Sprinkle tier.
Someone with 45 minutes or more is not the person Rep Today is for: they could have a home gym or go to an actual gym.
Marketing from here on is about 5- to 30-minute workouts with no equipment, and the product should say the same thing.

## Decision

**Sessions are 5, 10, 15, 20 or 30 minutes, and nothing in Rep Today offers, stores, proposes or builds a longer one.**

- Main slots are 1 (5 min), 2 (10-15) and 3 (20-30); Core Sprinkles are 0 (5-10) and 1 (15-30), plus one with Abs.
- The round rest grows to at most 60 seconds; the pause between movements stays 15 seconds.
- The extended blend shape, the 45/60 slots, the 45/60 rest and pause caps, the 45-60 Core Sprinkle tier and the Variation (role, field, slot, validation) are deleted, not hidden.
- A stored 45 or 60 (onboarding seed, learned default, today's choice, a Coach proposal) snaps to 30 silently; the engine clamps any request to 30.
- A session saved at 45 or 60 before this change resumes and plays as it was built; the player keeps its 2:00 rest ceiling for that and for Custom Workouts.
- **The Legs Day hinge rotation.** A 20-30 minute Legs Day trains the squat ladder, the lunge ladder and one hinge ladder, which alternates: the bridge ladder one Legs Day, the hip-hinge ladder the next, per Legs Day completed (today's hinge is the hinge ladder worked longer ago).
  Push and Pull Days keep their one Practice Movement in slot 3.
- The rotation is fixed for everyone: a Focus Area only orders and pads (Glutes puts today's hinge first and pads it first, and never adds the other hinge ladder), and a Different workout press never changes today's hinge.
- At every length a Focus Area only orders and pads the Legs ladders the day would train anyway: a 10-15 minute Legs Day is the stalest squat-side ladder plus today's hinge, whatever the focus, and at 5 minutes the focused side takes the one slot.
  Before this, Glutes gave two hinges and no squat-side ladder at 10-15 minutes and Legs gave no hinge, so a user who kept those lengths could never clear the Legs Foundation.
- The Coach proposes only 5-30 minutes; asked for 45 or 60 it says plainly that Rep Today sessions top out at 30 and offers 30, without suggesting stacking sessions or going elsewhere.
- A Custom Workout the Coach writes fits the time asked for, up to 30 minutes.

## Considered Options

- Hide 45 and 60 behind the UI and keep the engine paths - rejected: code that no user can reach is cost without benefit, and the marketing should not promise what the product hides.
- Keep the staleness order on a Legs Day - rejected: it gives squat, lunge and an alternating hinge only through a tie-break on a uniform history; one 5-minute or pressed Legs Day can give two hinges and no squat the next time.
- Let Glutes put both hinge ladders into a Legs Day - rejected: a Focus Area is emphasis, never the Rotation.
- Discard a saved 45/60 session on upgrade - not needed: resume replays the stored session and needs none of the deleted logic.

## Consequences

- Movement counts per session (warm-up + main + core + cooldown) top out at 8 at 30 minutes, 9 with Abs.
- On 20-30 minute Legs Days every user trains squat and lunge every time and each hinge ladder every other time, whatever their history, Focus Areas or presses; for a default user with only 20-30 minute Legs Days that is the sequence they already got, while a Glutes user trades a second hinge for squat and lunge every time.
  Either hinge chain clears the Hinge side of the Legs Foundation, so the Strength Phase stays reachable.
- Users who used 45 or 60 minutes get 30; their history keeps its 45/60 logs.
- `StationRole.variation` disappears; no stored log carries it, because no Variation ever shipped.
- `SessionAssembly.maxRestSeconds` stays 120 only for saved sessions and Custom Workouts; a future cleanup must not lower it while either can carry a 2:00 rest.
- The landing pages, README, CONTEXT.md and the GTM package say 5 to 30 minutes.
```

## Appendix C - How the inventory was found (re-run before implementing)

Run from the RepToday worktree root; each must return only history or the "unaffected" items once the change lands.

```sh
# numeric 45/60 in app sources, then read each hit (most are seconds, heights, retries)
grep -rnE '\b(45|60)\b' --include='*.swift' ios/RepToday/RepToday
# ranges, bands and caps that hide 45/60 logic
grep -rnE '5\.\.\.60|41-60|11-60|case \.\.\.45|maxTransitionSeconds|roundRestCap|shortSessionMax|isLong|blendExtended|chipValues|snappedToChip' --include='*.swift' ios
# the Variation
grep -rnE 'variationOf|StationRole\.variation|\.variation\b|hasTrainerArt|hasBundledTrainerArt|variationInLadder|variationParentInvalid' --include='*.swift' ios
grep -n variationOf ios/RepToday/RepToday/Resources/Exercises.json
# length sweeps and 45/60 fixtures in tests
grep -rnE '\[5, 10, 15, 20, 30, 45, 60\]|requestedMinutes: (45|60)|minutes: (45|60)|for minutes in \[[^]]*(45|60)' --include='*.swift' ios/RepToday/RepTodayTests ios/RepToday/RepTodayUITests
grep -rn '"\(45\|60\) minute session"\|45 minute\|60 minute' ios/RepToday/RepTodayUITests
# Convex
grep -rnE '45|60|LENGTH_CHOICES|change_today_length|Usual session length' convex/*.ts
# copy outside history
git ls-files | grep -vE '^(artifacts|\.claude/agent/tasks|docs/adr|docs/implementation-log)' | grep -E '\.(md|html)$' \
  | xargs grep -nE '45 or 60|45/60|45-60|41-60|5-60|5 to 60|60-minute|45-minute|5/10/15/20/30/45/60'
# Mandu
grep -rnE -i '5 ?(-|–|to) ?60|60[ -]?min|45[ -]?min' /Users/hcho/developer/fm_private/firstmate-private/projects/Mandu/projects/RepToday
```

## Appendix D - Probe output

A throwaway unit test (`ScratchLegsProbeTests`, not committed) planned and fitted a Legs Day with `SessionAssembly.planSession` + `fit` for an intermediate Discipline user over the real catalog, logged its main stations, and planned the next one, three days apart.
Run 1: six consecutive Legs Days at one length.
Run 2: mixed lengths (the first number of each entry is the length).
Order inside an entry is slot order.

```text
PROBE| focus=[] 5min: squat | lunge | hinge_bridge | hinge_hip | squat | lunge
PROBE| focus=[] 10min: squat+hinge_bridge | lunge+hinge_hip | squat+hinge_bridge | lunge+hinge_hip | squat+hinge_bridge | lunge+hinge_hip
PROBE| focus=[] 15min: squat+hinge_bridge | lunge+hinge_hip | squat+hinge_bridge | lunge+hinge_hip | squat+hinge_bridge | lunge+hinge_hip
PROBE| focus=[] 20min: squat+hinge_bridge+lunge | hinge_hip+squat+lunge | hinge_bridge+squat+lunge | hinge_hip+squat+lunge | hinge_bridge+squat+lunge | hinge_hip+squat+lunge
PROBE| focus=[] 30min: squat+hinge_bridge+lunge | hinge_hip+squat+lunge | hinge_bridge+squat+lunge | hinge_hip+squat+lunge | hinge_bridge+squat+lunge | hinge_hip+squat+lunge
PROBE| focus=[] 45min: squat+hinge_bridge+lunge+hinge_hip | squat+hinge_bridge+lunge+hinge_hip | squat+hinge_bridge+lunge+hinge_hip | squat+hinge_bridge+lunge+hinge_hip | squat+hinge_bridge+lunge+hinge_hip | squat+hinge_bridge+lunge+hinge_hip
PROBE| focus=["glutes"] 5min: hinge_bridge | hinge_hip | hinge_bridge | hinge_hip | hinge_bridge | hinge_hip
PROBE| focus=["glutes"] 10min: hinge_bridge+hinge_hip | hinge_bridge+hinge_hip | hinge_bridge+hinge_hip | hinge_bridge+hinge_hip | hinge_bridge+hinge_hip | hinge_bridge+hinge_hip
PROBE| focus=["glutes"] 15min: hinge_bridge+hinge_hip | hinge_bridge+hinge_hip | hinge_bridge+hinge_hip | hinge_bridge+hinge_hip | hinge_bridge+hinge_hip | hinge_bridge+hinge_hip
PROBE| focus=["glutes"] 20min: hinge_bridge+hinge_hip+squat | hinge_bridge+hinge_hip+lunge | hinge_bridge+hinge_hip+squat | hinge_bridge+hinge_hip+lunge | hinge_bridge+hinge_hip+squat | hinge_bridge+hinge_hip+lunge
PROBE| focus=["glutes"] 30min: hinge_bridge+hinge_hip+squat | hinge_bridge+hinge_hip+lunge | hinge_bridge+hinge_hip+squat | hinge_bridge+hinge_hip+lunge | hinge_bridge+hinge_hip+squat | hinge_bridge+hinge_hip+lunge
PROBE| focus=["glutes"] 45min: hinge_bridge+hinge_hip+squat+lunge | hinge_bridge+hinge_hip+squat+lunge | hinge_bridge+hinge_hip+squat+lunge | hinge_bridge+hinge_hip+squat+lunge | hinge_bridge+hinge_hip+squat+lunge | hinge_bridge+hinge_hip+squat+lunge
PROBE| focus=["legs"] 5min: squat | lunge | squat | lunge | squat | lunge
PROBE| focus=["legs"] 10min: squat+lunge | squat+lunge | squat+lunge | squat+lunge | squat+lunge | squat+lunge
PROBE| focus=["legs"] 15min: squat+lunge | squat+lunge | squat+lunge | squat+lunge | squat+lunge | squat+lunge
PROBE| focus=["legs"] 20min: squat+lunge+hinge_bridge | squat+lunge+hinge_hip | squat+lunge+hinge_bridge | squat+lunge+hinge_hip | squat+lunge+hinge_bridge | squat+lunge+hinge_hip
PROBE| focus=["legs"] 30min: squat+lunge+hinge_bridge | squat+lunge+hinge_hip | squat+lunge+hinge_bridge | squat+lunge+hinge_hip | squat+lunge+hinge_bridge | squat+lunge+hinge_hip
PROBE| focus=["legs"] 45min: squat+lunge+hinge_bridge+hinge_hip | squat+lunge+hinge_bridge+hinge_hip | squat+lunge+hinge_bridge+hinge_hip | squat+lunge+hinge_bridge+hinge_hip | squat+lunge+hinge_bridge+hinge_hip | squat+lunge+hinge_bridge+hinge_hip

PROBE2| focus=[]: 5m:squat | 20m:lunge+hinge_bridge+hinge_hip | 20m:squat+hinge_bridge+lunge | 20m:hinge_hip+squat+lunge
PROBE2| focus=[]: 15m:squat+hinge_bridge | 20m:lunge+hinge_hip+squat | 20m:hinge_bridge+squat+lunge | 20m:hinge_hip+squat+lunge
PROBE2| focus=[]: 20m:squat+hinge_bridge+lunge | 5m:hinge_hip | 20m:squat+hinge_bridge+lunge | 20m:hinge_hip+squat+lunge | 20m:hinge_bridge+squat+lunge
PROBE2| focus=[]: 30m:squat+hinge_bridge+lunge | 10m:hinge_hip+squat | 30m:lunge+hinge_bridge+squat | 30m:hinge_hip+squat+lunge | 30m:hinge_bridge+squat+lunge
PROBE2| focus=[]: 20m:squat+hinge_bridge+lunge | 20m:hinge_hip+squat+lunge | 5m:hinge_bridge | 30m:squat+hinge_hip+lunge | 30m:hinge_bridge+squat+lunge | 30m:hinge_hip+squat+lunge
PROBE2| focus=["glutes"]: 5m:hinge_bridge | 20m:hinge_hip+hinge_bridge+squat | 20m:hinge_bridge+hinge_hip+lunge | 20m:hinge_bridge+hinge_hip+squat
PROBE2| focus=["glutes"]: 15m:hinge_bridge+hinge_hip | 20m:hinge_bridge+hinge_hip+squat | 20m:hinge_bridge+hinge_hip+lunge | 20m:hinge_bridge+hinge_hip+squat
PROBE2| focus=["glutes"]: 20m:hinge_bridge+hinge_hip+squat | 5m:hinge_bridge | 20m:hinge_hip+hinge_bridge+lunge | 20m:hinge_bridge+hinge_hip+squat | 20m:hinge_bridge+hinge_hip+lunge
PROBE2| focus=["glutes"]: 30m:hinge_bridge+hinge_hip+squat | 10m:hinge_bridge+hinge_hip | 30m:hinge_bridge+hinge_hip+lunge | 30m:hinge_bridge+hinge_hip+squat | 30m:hinge_bridge+hinge_hip+lunge
PROBE2| focus=["glutes"]: 20m:hinge_bridge+hinge_hip+squat | 20m:hinge_bridge+hinge_hip+lunge | 5m:hinge_bridge | 30m:hinge_hip+hinge_bridge+squat | 30m:hinge_bridge+hinge_hip+lunge | 30m:hinge_bridge+hinge_hip+squat
PROBE2| focus=["legs"]: 5m:squat | 20m:lunge+squat+hinge_bridge | 20m:squat+lunge+hinge_hip | 20m:squat+lunge+hinge_bridge
PROBE2| focus=["legs"]: 15m:squat+lunge | 20m:squat+lunge+hinge_bridge | 20m:squat+lunge+hinge_hip | 20m:squat+lunge+hinge_bridge
PROBE2| focus=["legs"]: 20m:squat+lunge+hinge_bridge | 5m:squat | 20m:lunge+squat+hinge_hip | 20m:squat+lunge+hinge_bridge | 20m:squat+lunge+hinge_hip
PROBE2| focus=["legs"]: 30m:squat+lunge+hinge_bridge | 10m:squat+lunge | 30m:squat+lunge+hinge_hip | 30m:squat+lunge+hinge_bridge | 30m:squat+lunge+hinge_hip
PROBE2| focus=["legs"]: 20m:squat+lunge+hinge_bridge | 20m:squat+lunge+hinge_hip | 5m:squat | 30m:lunge+squat+hinge_bridge | 30m:squat+lunge+hinge_hip | 30m:squat+lunge+hinge_bridge
```

Probe source (run 2; run 1 looped `for minutes in [5, 10, 15, 20, 30, 45]` over six days at one length):

```swift
import XCTest
@testable import RepToday

final class ScratchLegsProbeTests: XCTestCase {
    func testProbeLegsLadderSequence() async throws {
        let library = try await MockExerciseService().exercises()
        let byId = Dictionary(library.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for focus: [FocusArea] in [[], [.glutes], [.legs]] {
            for pattern in [[5, 20, 20, 20], [15, 20, 20, 20], [20, 5, 20, 20, 20], [30, 10, 30, 30, 30], [20, 20, 5, 30, 30, 30]] {
                var logs: [WorkoutLog] = []
                var line: [String] = []
                for (index, minutes) in pattern.enumerated() {
                    var plan = SessionAssembly.planSession(
                        requestedMinutes: minutes,
                        user: TrainingDayFixtures.user(level: .intermediate, focusAreas: focus),
                        library: library, recentLogs: logs, trainingDay: .legs,
                        asOf: TrainingDayFixtures.asOf, calendar: TrainingDayFixtures.calendar
                    )
                    SessionAssembly.fit(&plan, targetSeconds: minutes * 60)
                    let mains = plan.stations.filter { $0.role == .main || $0.role == .practice }
                    line.append("\(minutes)m:" + mains.map(\.exercise.progressionChainId).joined(separator: "+"))
                    let stations = mains.map { item in
                        TrainingDayFixtures.station(item.exercise.id, pattern: byId[item.exercise.id]?.movementPattern ?? .squat,
                                                    role: item.role, earned: 15)
                    }
                    logs.append(TrainingDayFixtures.log(stations, completedAt: TrainingDayFixtures.date(daysAgo: 30 - 3 * index)))
                }
                print("PROBE2| focus=\(focus.map(\.rawValue)): \(line.joined(separator: " | "))")
            }
        }
    }
}
```
