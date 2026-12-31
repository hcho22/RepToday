# CONTEXT - Rep Today domain glossary

The resolved vocabulary of the Rep Today domain: the small set of terms whose meaning is load-bearing across the product, the engine, and the docs.
This is a glossary of settled terms, not a spec - each entry points to the authoritative code or doc rather than duplicating its detail.
`AGENTS.md` is the working guide for contributors; the dated PRDs under `.claude/agent/tasks/` are the strategic source of truth; decisions that changed a term's meaning are recorded as ADRs under `docs/adr/`.

## Pillar

The training families - `strength`, `mobility`, and the retired `primal` (`Models/Enums.swift`, `Pillar`); `Pillar.trainable` lists the ones a session draws from today, and a surface showing the user's training mix lists only those.

**Strength is the primary pillar of every session.**
Single-focus, blend, cold-start, and Return sessions all lead with strength; mobility is **supporting** - the structural warm-up and the cooldown bookends only, never a training block and never the lead.
This is the strength-primary decision that superseded the earlier co-primary framing (see [ADR-0001](docs/adr/0001-strength-primary-sessions.md)); it is captain-accepted, and the term "co-primary" is retired for describing current behavior.
Since **US-M01** the strength lead is *structural*, and since M1 every session is a **Training Day**: Warm-Up -> one strength circuit for one group -> Cooldown, with no strength-vs-mobility split machinery. Since **US-M03** the `sitsLong` (desk-worker signal) *biases* bookend selection toward posture/hip openers - never a sizing lever, so it can never reintroduce a mobility middle block (`SessionAssembly.postureHipLean`; see AGENTS.md section 2).
Since **US-M02** each mobility movement carries a `complements: [MovementPattern]` tag (`Exercises.json`), and since [ADR-0018](docs/adr/0018-session-sizing-and-day-matched-bookends.md) the bookends are *day-matched*: every warm-up and cooldown stretch complements the day's group (push on a Push Day, pull on a Pull Day, squat or hinge on a Legs Day), the existing variety order picks among the matching stretches, and an unmatched stretch fills only once the matches the user is offered run out, so a bookend is never starved (`SessionAssembly.complements`, `orderedMobility`); a **Different workout** press stays inside the matches too (the unshown ones first) and brings in one unmatched stretch only when it would otherwise rebuild exactly the session it replaces. The `sitsLong` lean reorders only inside the matches and inside that fallback.

`primal` is **retired** as a training family ([ADR-0014](docs/adr/0014-retire-primal-pillar.md), M1): crawls need floor space a home or hotel room does not have.
Every locomotion movement carries `audience: retired` and stays in the catalog only so old logs and paused sessions still resolve; Bear Hold stays on the core ladder.
The engine mechanics live in `Services/Engine/SessionAssembly.swift` (the Training Day slot plan).

## Movement Practice (retired)

The mobility **training** block that once sat between the warm-up and cooldown - a real block of mobility work (deep squat holds, hip work, thoracic rotations), distinct from the structural warm-up.
**Retired by US-M01** (2026-08-13): it is no longer emitted at any length, its split machinery (`PillarBalance`/`PillarWeights`) is removed, and the training minutes it held were reallocated to strength.
Mobility now survives only as the warm-up and cooldown bookends. The term is kept here only so a future contributor recognizes it as a removed concept, not a live block (see [ADR-0001](docs/adr/0001-strength-primary-sessions.md) and the "Movement Practice removal" follow-on in `.claude/agent/tasks/prd-strength-primary-sessions_260812.md`).

## Continuous Circuit

The active-session model: a hands-free, follow-along session that auto-advances on a per-interval countdown - the strength block runs as circuit rounds ("Round N of M"), each work window counts down and auto-flows into rest, and holds auto-start and flow linearly.
**Once a session starts it needs no tap for the length the user chose** ([ADR-0010](docs/adr/0010-short-rests-stretched-work-windows.md)): every timed hold - warm-up, cooldown, strength or primal - auto-starts after its get-ready beat, a per-side hold flows side 1, "Switch sides", side 2, and a rep-based warm-up or cooldown move runs on the same auto-advancing window as a training set.
The one-time "how this works" card shows before the first session starts and its button starts the session, so it never pauses a running one; the one-time Trainer choice likewise shows before the start whenever the Trainer is unresolved.
It **supersedes** the manual tap-to-advance player (the US-K01/US-K02/US-O03 model where every set needs a **Complete set** tap and every stretch a **Start hold** tap), and is never user-selectable alongside it; Pause, Done, Skip, Swap, Stop hold and **+ More time** are optional extras no session requires.
The spec is the Continuous-Circuit Sessions PRD (`.claude/agent/tasks/prd-continuous-circuit-sessions_260814.md`, `US-CC##`); the decisions behind it are [ADR-0002](docs/adr/0002-per-interval-pacer-clock.md) (the per-interval **pacer clock**, which partially reverses US-O03's hidden-clock stance), [ADR-0003](docs/adr/0003-even-round-circuit-timing.md) (**even-round** timing: a uniform set count per training block) and [ADR-0010](docs/adr/0010-short-rests-stretched-work-windows.md) (**short rests**, with the **stretched work window** as the fit lever that replaced ADR-0003's round rest).
Reps stay the currency (no timed-interval conversion), counted in **round numbers** ([ADR-0011](docs/adr/0011-round-numbers-and-the-climb.md)).
Self-pacing is preserved by in-flow escape hatches (chiefly **+ More time**), never a parallel manual mode.
**Story-by-story (PRD complete, US-CC01...US-CC14):** US-CC01 shipped the first player slice - a rep-based **strength/primal** training set now counts down on an auto-advancing **work window** (`ActiveSessionViewModel.workWindow`, `ActiveSessionView.WorkWindowCountdownView`) that records the set at zero and flows into the *existing* US-K02 rest with no tap, plus a prominent **Done** to advance early; the window reads the engine's already-planned per-set seconds (`SessionAssembly.workSecondsPerSet`). **US-CC03/US-CC04 have landed** (engine-only, ADR-0003): `SessionAssembly` now sizes a training block as a circuit of a **uniform round count** (every station's `sets` equal) and lands the ±1 min target by tuning a **bounded between-round rest** (30-75s) as the primary fit lever, with a fixed ~15s between-station transition as the distinct second gap - the per-exercise set-adjust lever is retired (`SessionAssembly.blockSeconds`/`setRoundsAndRest`). **US-CC02 has landed** (player-only): the strength / dedicated-primal training block is played as a **circuit of rounds** - the player rotates one set of each station per round (A, B, C, A, B, C, ...) via `ActiveSessionViewModel.nextPosition(fromIndex:set:)` and surfaces **"Round N of M"** (`currentRound`/`circuitRoundCount`), warm-up/cooldown bookends stay linear (no round), and aggregate logging is unchanged. **US-CC05 has landed** (player-only): a warm-up/cooldown bookend **hold auto-starts hands-free** (never a Start-hold tap) and a per-side bookend flows side 1 -> a brief **"Switch sides"** beat -> side 2 with no tap (`ActiveSessionViewModel.autoStartHoldIfNeeded`/`currentStepIsBookendHold`), while a timed strength/primal *training* hold keeps the US-O03 manual Start-hold path. **US-CC06 has landed** (player-only): the quiet in-flow escape hatches with **no separate manual mode** - the new one is an explicit user **Pause** (`ActiveSessionViewModel.pause(asOf:)`/`resume(asOf:)`, a Pause/Resume toggle in the shared `ActiveSessionView.SessionTopBar`) that freezes whichever countdown is live - work window, hold, or rest - and its audio-cue timing, then resumes from the exact remainder, **without backgrounding** (a foreground state kept distinct from the scene-phase background pause via `pauseForBackground`/`resumeFromForeground`); the other hatches (Done, Skip, Swap, round-rest +/skip) are surfaced as-is, and `NoManualModeGuardTests` fails the build if a `manualMode`/`ManualMode` identifier ever appears in the player sources. **US-CC07 has landed** (player-only, a hardening/lock-in story with no engine change): a mid-circuit **skip** or **swap** holds for **all remaining rounds** and the block stays structurally even - both were already structural once US-CC02/US-CC03 landed (the player keeps one `Step` per station, so skip passes over the station in every round and a swap replacing the slot carries the substitute through all later rounds while `ExerciseSwap` keeps the block's uniform round count M), and the settled product decision is **Option A, honest late-entrant**: a swap's substitute joining in round *r* logs only the `M-r+1` rounds it actually played rather than fabricating a pre-swap set. **US-CC08 has landed** (engine-only): `SessionAssembly.workSecondsPerSet` is no longer a planning-only proxy but a **generous runtime pace** - one documented constant `SessionAssembly.workPaceGenerosityFactor = 1.25` applied *inside* that function, so the same inflated number feeds both the planning wall-clock and the on-screen work window and the window can never be roomier than what the fit planned. It scales the **rep branch only** (a hold's per-second cost is definitional, not estimated, so holds pass through at 1.0) and never touches Step 6's per-set target. Two accepted, measured consequences: a session fits **fewer rounds** - and at 45 min one fewer **station** (8 rounds x 4 instead of 7 x 5, so the longest strength block trains 4 distinct movements) - with a fast user finishing early and tapping **Done**; and the US-M03 `sitsLong` bookend bias now genuinely **binds** on the shipped catalog, so its byte-identical-training-middle guard was rescoped to the real invariant (same movements at the same per-set targets, blocks still internally even, equal bookend seconds still producing identical round counts). **US-CC09 has landed** (hardening/lock-in, no production change - the invariant was already structural from US-CC01/US-CC02/US-CC07): an auto-advanced set and a **Done** early-advance both record prescribed = performed (`completeSet()`/`recordSet`, identical to the pre-US-CC01 tapped path), only an explicit **Skip** (`skipExercise`) logs an exercise not-done, and `CompletedSet` carries only `reps`/`durationSeconds` - no per-set "did they really do it" field - so the end-of-session `rate` (US-L02) stays the sole Ramp signal; locked by `ActiveSessionViewModelTests.testWholeSessionHandsFreeWithOneSkipLogsCompletedExceptTheSkip` and the reflection guard `NoPerSetCompletionTrackingGuardTests`. **US-CC10 has landed** (player-only): the single US-K02 feedback seam becomes a per-state **non-verbal cue vocabulary** - `Utilities/SessionCuePlayer.swift` replaces `RestTimerFeedback` with a `SessionCue` enum (`.go`/`.halfway`/`.transition`/`.roundRest`/`.done`) and `SessionCuePlayer.play(_:suppressAudio:)`, so the hands-free flow is tellable apart by ear with no spoken callouts; the five states route onto the player's existing transition points, the real `SystemSessionCuePlayer` **ducks** the user's own audio (`AVAudioSession` `.playback` + `.duckOthers`, never stopping it), and VoiceOver coordination withholds the *tone* (reading `UIAccessibility.isVoiceOverRunning` at fire time, injected `voiceOverActive`) while still firing the *haptic* so a cue never talks over speech. **US-CC11 has landed** (player-only, presentation): the rep-based work window is **visual-primary** - the movement illustration and the countdown (now `WorkoutTimerView`) show together, so a text-and-ring-only window is rejected as too bare; since ADR-0008 the illustration is the Trainer's start/end poses filling the exercise card (the shared `ExerciseIllustration`, else the SF-Symbol glyph, held **static** while a countdown runs) and the compact ring sits beside the exercise name rather than in the card. The between-station **transition beat** (US-CC04) earns a prominent "Next: <exercise>" cue in `RestView.nextUp` (movement name in largeTitle/accent, spoken "Next: <exercise>") - told apart from a between-round rest via a retained-cue seam (`ActiveSessionViewModel.restCue`/`isTransitionBeat`, in-memory only, cleared in `endRest`) - while the shared rest overlay header stays "Rest". No engine/model/persistence/advance/timing/cue-vocabulary change. **US-CC12 has landed** (hardening/lock-in, test + docs only, no production change): an old paused session written by the pre-CC manual player resumes in the new player from its saved position (step index, set, completed sets, skips, clock origin), and the migration was found **already structural** once US-CC02 kept `currentStepIndex`/`currentSet` unchanged (a station's r-th set *is* round r), so `init(state:)` copies `completedSets`/`skippedStepIDs` verbatim, an **uneven** pre-US-CC03 block resolves deterministically via `blockSpan`'s max-set-count round count and `hasSet`'s per-station gating (no work lost or double-counted), only the per-side `hold.side` restores idle (never a running leg, US-O03), and forward safety is inherent (no snapshot-schema change). **US-CC13 has landed** (player-only, presentation + one-shot flag; no engine/model/persistence/advance/timing/cue change): a single dismissible **first-run explainer** (`Views/ActiveSession/ContinuousCircuitExplainerView.swift`) shown at most once on first arrival at the player states the four points - the session auto-advances, **+ More time** never rushes you, **Done** jumps ahead, and tones mark state changes - in identity-framed, non-loss-framed copy; the persisted one-shot flag lives on `AppState` (`hasSeenContinuousCircuitExplainer`, read via `shouldShowContinuousCircuitExplainer`, flipped via `markContinuousCircuitExplainerSeen()`), and `ActiveSessionView` presents it as an **overlay layer** (not a `.sheet`, so the entrance/exit transition can be stilled under Reduce Motion), holds the already-started session on a US-CC06 user **pause** while it is up (freezing the first window/hold/rest and its cue timing, resumed on "Got it"), and never gates the start. **US-CC14 has landed** (player/presentation-only; no engine/timing/persistence/advance/completion-logging/cue-vocabulary change), and with it **the continuous-circuit PRD is complete**: **+ More time** is now a first-class, always-available hatch on both auto-advancing countdowns (`ActiveSessionViewModel.extendActiveCountdown(by:)` gated by `canExtendActiveCountdown = isRunningWorkWindow || isHolding`, surfaced in the player's secondary row via the shared `secondaryAction` whenever a work window or hold leg is running - the rest keeps its own "+15s"), adding the **same +15s** the rest's `extendRest` uses; it is a **pure display/timer affordance** that logs no value (US-CC09 stands, the set still records prescribed = performed) and writes no snapshot (neither window nor hold leg is persisted). The auto-advancing countdown ring is now accessible: the shared countdown (now `WorkoutTimerView`) carries `.accessibilityAddTraits(.updatesFrequently)` so VoiceOver polls the remaining time on demand rather than announcing every tick or stealing focus, its sweep animates only when Reduce Motion is off, and the movement name / round-set label / target / primary controls wrap under Dynamic Type while the ring clock shrinks to fit; AC5 (an auto-advance never cutting off speech) is inherited from US-CC10's tone-withholding. The story-by-story record above describes each story at landing; where it says a training hold keeps a manual Start-hold, the between-round rest is a 30-75s fit lever, the explainer pauses a started session, or Adaptive Overload's percentage ramp is unchanged, ADR-0010 and ADR-0011 now govern.

## Rest

A countdown between efforts that the user recovers through: the **between-station transition** inside a round (the "Next: <exercise>" beat), the **between-round rest**, the transition between blocks, and a warm-up or cooldown move's between-set rest.
Both gaps start at 15 seconds ([ADR-0010](docs/adr/0010-short-rests-stretched-work-windows.md)); only the rest after a round grows, when reps alone cannot fill a session ([ADR-0013](docs/adr/0013-fixed-four-sets-five-step-reps.md)), up to 60 seconds at every length and level, and the pause between movements stays 15 seconds ([ADR-0027](docs/adr/0027-thirty-minute-session-cap.md)).
A session saved at 45 or 60 minutes before the 30-minute cap still carries its longer pause and level-capped round rest (up to 2:00), and plays them as built.
The per-side "Switch sides" beat is 5 seconds, and **+15s** stays an optional way to ask for more.
The owning code is `SessionAssembly.fit`, `SessionAssembly.maxRoundRestSeconds` and `WorkoutBlock.transitionSeconds`; the player clamps every rest it opens to `SessionAssembly.maxRestSeconds`.

## Stretched work window (retired)

A rep-based set's countdown lengthened past the pace its reps need so a session landed on its length ([ADR-0010](docs/adr/0010-short-rests-stretched-work-windows.md)).
Retired by [ADR-0013](docs/adr/0013-fixed-four-sets-five-step-reps.md): **Padding** and then rest fill a session instead.
`PrescribedExercise.stretchSeconds` stays decodable so a session saved before M1 still plays its windows.

## Round numbers

Every rep and hold number is a multiple of five ([ADR-0011](docs/adr/0011-round-numbers-and-the-climb.md)); a per-side move follows the rule per side.
Since M1 the numbers live in **Earned Reps** ranges (reps 15-30, advanced 15-50; per side 5-15; holds 20-60 seconds, advanced 90), and a short session may serve down to 10 reps (5 per side) - the one owner is `Services/Engine/RepGrammar.swift`.
The exception is a **Fixed Target** movement (Forearm Plank, Dead Bug), whose one number per level is its whole range and never climbs or steps back ([ADR-0022](docs/adr/0022-fixed-targets-for-forearm-plank-and-dead-bug.md)).
**The climb** ([ADR-0013](docs/adr/0013-fixed-four-sets-five-step-reps.md)'s reconciliation, replacing ADR-0011's three-session climb): Earned Reps climb 5 after each session not rated too hard whose prescription reached them, "too easy" adds 5 at once, and "too hard" or a skip takes 5 off - or, already at the bottom of the range, steps the move one rung down its progression chain.
After "too hard" the completion screen lists the session's strength and primal moves for the user to tap any they **couldn't finish**: only those step back and that session never counts toward their advancement, the untapped ones hold, and with none tapped every move steps back and the session counts toward no move's advancement.
A number logged before the grid is read rounded down onto it, and logs are never rewritten.
The owning code is `Services/Engine/AdaptiveOverload.swift`.

## Wide Circuit (retired)

How a long session used to be filled: by going wider, promoting further-chain accessories once every station sat at a 2-4 round cap ([ADR-0004](docs/adr/0004-round-cap-wide-circuit.md)).
Retired by [ADR-0013](docs/adr/0013-fixed-four-sets-five-step-reps.md): a Training Day serves a fixed number of movements for its length, every station runs 4 rounds, and **Padding** and rest fill the time.

## Different workout

The Ready Screen's button that rebuilds today's session at the same length with other moves, pressed as often as the user likes before they start.
Each press ranks the moves the earlier presses of the same sequence already showed behind their alternatives; it never filters, so movement access, injury flags, earned tiers and the timing fit still decide every pick.
When nothing new is left the default session comes back and the presses start over, so the same history and the same number of presses always give the same workout.
A length change starts over, a paused session waiting to be resumed is untouched, and nothing is logged until the session is started, so a press never counts toward variety, progression or the Consistency Score.
Starting a session, fresh or resumed, ends the sequence, so the next Ready Screen shows the default session for the history that session leaves.
On a Pull Day a press may hand the back-accessory turn to the other accessory ladder.
It is unrelated to the in-session **Swap**, which replaces one move while a session runs.
The owning code is `Models/SessionVariation.swift`, `SessionAssembly.assemble(variation:)` and `ReadyViewModel.showDifferentWorkout()`.

## Staple movement

A movement most people already know by name - a push-up, a squat, a plank, a glute bridge - and the only kind a beginner or intermediate user is offered while they are in the **Discipline Phase**.
Every catalog movement says who it is a staple for: beginners and up, intermediates and up, or advanced users only.
An advanced user keeps the full variety; earning the **Strength Phase** lifts the restriction for everyone, so every movement opens at once.
A movement may be withdrawn until version 2 (none is today: Prone Y-T-W Raises came back once its Trainer art existed, [ADR-0028](docs/adr/0028-pull-day-back-accessory-rotation.md)), and a few are retired for good (the primal crawls, and Wall, Incline and Knee Push-Up and both Nordic curls, [ADR-0020](docs/adr/0020-push-ladder-from-standard-burpee-no-nordic.md)); neither is offered to anybody.
The gate is the self-reported fitness level picked at onboarding, there is no setting to change it, and it is decided in one place for every session, swap, progression map and Coach surface.
A user partway up a progression on a movement they no longer get is served the closest movement they do get on the same progression; their logged history is never rewritten.
It supersedes the **Effective Difficulty Cap** (US-SP01), which gated the pool by a difficulty band from the same fitness level; that term is retired.
Pull is the one exception to "familiar only": it keeps its equipment-free movements, and since [ADR-0028](docs/adr/0028-pull-day-back-accessory-rotation.md) Bird Dog and Scapula Push-Up are Pull staples for beginners and Reverse Snow Angel and Prone Y-T-W Raises for intermediates.
The decision is recorded as [ADR-0007](docs/adr/0007-staple-movements-for-beginner-and-intermediate.md).

**The one exception ([ADR-0015](docs/adr/0015-practice-movement-bypasses-staple-gate.md)):** a **Practice Movement** may sit above the user's staple level; injury exclusions, Strength-Phase locks and withdrawals still apply.

## Foundation

What the user clears to earn the Strength Phase.
There are exactly four foundations, always listed in this order: **Push, Pull, Legs, Core**.
A foundation is not a movement pattern.
Movement patterns are the engine's staleness and variety buckets: squat and hinge stay separate patterns in session assembly, and pull stays an ordinary strength pattern.
A foundation is what the *user* is asked to clear, and it is made of one or more **lines**, each a movement pattern plus the progression chains whose rungs count.
**Legs** groups two lines, a **Squat side** and a **Hinge side**, and is cleared only when both are.
Push, Pull and Core have one line each.
A line is cleared when the user clears any rung of any one of its counting chains.
Each foundation's counting ladder:

- **Push** - either push chain: the horizontal chain from Standard Push-Up, or the vertical chain from Floor Tricep Dips.
  Wall, Incline and Knee Push-Up left the ladder ([ADR-0020](docs/adr/0020-push-ladder-from-standard-burpee-no-nordic.md)) and appear only on the Standard Push-Up's card, as easier ways to do it until a full push-up comes.
- **Pull** - the **horizontal chain only** (Wall Scapular Pull, Supine Floor Row, Single-Arm Supine Floor Row), the row ladder every Pull Day trains.
  The posture ladder (Superman Hold, Reverse Snow Angel, Prone Y-T-W Raises) and the stability ladder (Bird Dog, Scapula Push-Up) take turns in sessions as accessory work but never count toward clearing Pull ([ADR-0028](docs/adr/0028-pull-day-back-accessory-rotation.md)).
- **Legs** - Squat side: either squat-family chain (squat or lunge).
  Hinge side: either hinge-family chain (bridge or hip).
- **Core** - any core chain.

The Strength Phase is earned when all four foundations are cleared and the Consistency Score has been sustained above 80 for about eight weeks of practice, which two sessions a week holds, since two sessions make a full week for everyone ([ADR-0037](docs/adr/0037-two-sessions-make-a-full-week.md)); an earned Strength Phase is never revoked, so a change to the foundations can only change what a Discipline user still has to clear.
Pull's ladder ends at Single-Arm Supine Floor Row with no locked Strength-Phase rung, because a Pull top rung needs equipment and the zero-equipment rule stands until the planned Phase 2 equipment work.
The bridge ladder likewise ends at Long-Lever Single-Leg Bridge, since the Nordic curls above it needed something to hold the feet down ([ADR-0020](docs/adr/0020-push-ladder-from-standard-burpee-no-nordic.md)).
A user who was on a removed rung stands on the closest rung they still get on the same ladder (Standard Push-Up, or Long-Lever Single-Leg Bridge) and clears it on its own logs.
The rationale, presentation, Coach behavior and existing-user recalculation are recorded in [ADR-0006](docs/adr/0006-foundations-push-pull-legs-core.md).

A rung clears by climbing ([ADR-0033](docs/adr/0033-every-finished-session-climbs-the-ladder.md), `RepGrammar.climb`): each finished session, at any length, moves its count up one step, and the next finished session at the top of the user's range clears it; a session that met the earlier bar of four clean sets at the top, at earned reps, still clears.
The Strength Phase reads the count at the neutral pace, so the Programmer's pace never moves the gate.
Core comes only in sessions of 15 minutes or longer, so someone who trains only shorter sessions never clears Core, and the Progress tab says so.

## Back injury area

The single protectable **Back** area covers both upper and lower back complaints and excludes Pull and Hinge work.
**Shoulders** is distinct and excludes Push and Pull work.

## Trainer

The illustrated person who demonstrates movements during a session: a male Trainer and a female Trainer, each drawn in a start pose and an end pose for a movement.
Where a movement has a clip, the Trainer shows it in motion instead: one silent loop, which stays in the pose during a hold and stops while the session is paused ([ADR-0039](docs/adr/0039-one-silent-clip-in-place-of-the-two-poses.md)).
The Trainer only demonstrates; it never talks, advises, or changes a session, and it is distinct from the **Coach**, the premium AI chat.
A user's Trainer defaults from their onboarding answer, a user who answered "other" chooses once, and anyone can switch in Settings.
The owning code is `Models/Trainer.swift` (the enum, `Trainer.effective(for:)` and the one write `saveTrainerChoice`), `Services/Trainer/TrainerPoseResolver.swift` (which poses exist, read off the asset catalog by exercise id), `Services/Trainer/ExerciseClipLibrary.swift` (which clip plays, read off `Resources/ExerciseClips`) and `Views/ActiveSession/ExerciseIllustration.swift`; the spec is `.claude/agent/tasks/prd-trainer-pose-art_261002.md` (`US-TP##`) and the decision is [ADR-0008](docs/adr/0008-static-trainer-pose-art-replaces-lottie-demo.md).

## Waitlist

The pre-launch sign-up on `reptoday.app`: a visitor gives an email address, answers one **Fit** question, and may ask for a beta invitation.
A visit's **Source** is where the visitor came from, taken only from the link they arrived by (`reptoday.app/tiktok`, `/youtube`, `/reddit`, `/network`; any other arrival is `unknown`) and never asked as a question; it is unrelated to the "Source" column of the asset-attribution ledger.
**Fit** (capital F) is the visitor's answer to "Which sounds most like you?" (`lost-the-routine`, `exercises-regularly`, `never-had-a-routine`); it is unrelated to the engine's timing fit (Step 7).
The **anonymous view** is the one address-free file (entry identifier, Source, Fit, beta opt-in, sign-up date) that RepToday keeps on the founder's Mac for gr0wthlab's launcher to read; an **entry identifier** is the random, never address-derived name of one sign-up in it.
The producer's **ledger** (beside the view, Kit subscriber id to entry identifier) is the only place an entry identifier is trusted; Kit's API cannot delete a subscriber, so removal and retention **erase** one: unsubscribe it, overwrite its address with a placeholder that is not an address, and blank every stored answer.
The founder then deletes the erased record in Kit's web app, which also removes the approximate location Kit keeps and its API cannot clear; the tooling names the Kit subscriber ids to delete and checks afterwards that each no longer answers.
A **removal request** is an unsubscribe, a spam complaint about a waitlist email (Kit state `complained`), or a message to the policy's contact address; a bounce is not one.
Addresses are resolved only on the founder's side, at send time, and no email-service credential or address export is ever placed in the gr0wthlab, Mandu or RepToday checkouts.
Live since 2026-10-21: the spec, which tracks what has landed, is `.claude/agent/tasks/prd-waitlist_261019.md` (`US-WL##`), the approved strings and tags are in `tools/waitlist/contract.json`, and the boundary decision is [ADR-0009](docs/adr/0009-waitlist-anonymous-view-and-address-boundary.md).

## Two-Writer Policy Safety

`SessionPolicy`'s writer is the deterministic Programmer (`DeterministicSessionPolicyService`), which owns the safety moves: plateau de-load, Re-entry Ramp, cold-start.
From US-AC07 to M4 the premium Coach was a second writer that could only nudge the **preference** levers, as a *safety-sovereign overlay* ([ADR-0005](docs/adr/0005-two-writer-policy-safety.md)): every lever it touched was either disjoint from the safety moves or only-downward, so it could never clobber a de-load, Re-entry or cold-start.
**Since M4 the Coach writes no policy at all** ([ADR-0017](docs/adr/0017-coach-agent-on-convex.md)): its keyword tuning and its stall offer were retired with the agent, whose closed tools name only today's choices, Outside Activities, Focus Areas, reminders and **Custom Workouts** - each a user-confirmed change through the app's own paths, none a `SessionPolicy` write, and none able to express a safety move.
`SessionPolicy.easingProgressionRate` stays as the one seam any future coach-sourced pace change would have to use (US-AC06).

## discipline-first

The product's positioning: the promise is **daily consistency** - showing up - independent of whether a given day's work is strength or mobility.
Discipline-first is a framing about the user's behavior and identity ("you're someone who moves"), not a claim about the session's pillar mix.
It coexists with the strength-primary engine: the engine leads with strength while the positioning stays discipline-first, and every user starts in the **Discipline Phase** and earns the **Strength Phase** through sustained consistency plus demonstrated competence (`Services/Consistency/`, `PhaseEvaluator`; `AGENTS.md` "Consistency & Phase").
No gamification (no XP, levels, badges, or a streak to break); a miss dents but never zeroes the Consistency Score.

## Training Day

A session dedicated to one group: a **Push Day** (push), a **Pull Day** (pull), or a **Legs Day** (squat and hinge).
A Training Day never mixes groups; its only extras are the **Core Sprinkle** and the warm-up and cooldown bookends.
Sessions are 5, 10, 15, 20 or 30 minutes; nothing builds a longer one ([ADR-0027](docs/adr/0027-thirty-minute-session-cap.md)).
A session never runs past the length picked, except by the floor of the day's ladders and its shortest warm-up stretch: to fit, it cuts reps to the short-session floor and then gives up the Abs extra Core Sprinkle, a Practice Movement, its cooldown stretches and every warm-up stretch but one, then swaps that one for the shortest stretch that complements the day (a 30-second hold), never giving up a ladder's rung, the base Core Sprinkle or its warm-up, so a session whose ladders alone run past the length at their floors stays over by that much: up to 2 minutes at 5 and 10 minutes, 90 seconds at 15 and 20 ([ADR-0034](docs/adr/0034-a-session-over-its-length-gives-up-bookend-stretches.md), [ADR-0035](docs/adr/0035-a-short-session-over-its-length-opens-with-its-shortest-stretch.md)).
Its main slots by length are 1 (5 min), 2 (10-15) and 3 (20-30); a Push Day has two ladders, so its third slot is a **Practice Movement**.
**The back-accessory rotation** ([ADR-0028](docs/adr/0028-pull-day-back-accessory-rotation.md)): a Pull Day has three ladders - the row ladder, the posture ladder and the stability ladder - and from 10 minutes trains the row ladder and **today's back accessory**, the posture ladder one Pull Day and the stability ladder the next, whichever is more due; its third slot at 20-30 minutes is a Practice Movement, usually from today's accessory, and at 5 minutes the one slot cycles row, posture, stability.
A Different workout press may hand the accessory turn to the other ladder; it never drops the row ladder.
Bird Dog on a Pull Day is its own pull entry, sharing the core Bird Dog's art and never in the same session as it.
A Legs Day has four ladders - squat, lunge, bridge and hip hinge - and trains at most three, with no Practice Movement.
**The hinge rotation**: a 20-30 minute Legs Day trains the squat ladder, the lunge ladder and **today's hinge**, the bridge ladder one Legs Day and the hip-hinge ladder the next, per Legs Day completed - today's hinge is the hinge ladder worked longer ago (never worked first, the bridge ladder on a tie).
A 10-15 minute Legs Day trains the stalest squat-side ladder and today's hinge; a 5-minute one, whichever of those three is most due (a **Focus Area** gives the slot to its side).
Today's hinge is read off the logs before any Focus Area or **Different workout** press, neither of which changes it; when it has no eligible rung (an injury, movement access) the other hinge ladder takes its place, and with neither the slot stays empty.
Either hinge ladder clears the Hinge side of the Legs **Foundation**.
Every main and core station runs 4 rounds.
Decided in [ADR-0012](docs/adr/0012-push-pull-legs-rotation-with-rest-day.md) and [ADR-0013](docs/adr/0013-fixed-four-sets-five-step-reps.md), with the counts by length from [ADR-0018](docs/adr/0018-session-sizing-and-day-matched-bookends.md) as capped by [ADR-0027](docs/adr/0027-thirty-minute-session-cap.md); the owning code is `Services/Engine/SessionAssembly.swift` and `Models/TrainingDay.swift`.

## Rotation / Cycle

Training Days always run Push -> Pull -> Legs and advance only when a session is completed, so a missed day never skips a group.
One pass through the three is a **Cycle**.
A log's Training Day is read off its stations' roles (`WorkoutLog.trainingDay`), so logs written before M1 carry none and existing users start at Push.
The owning code is `Services/Engine/TrainingRotation.swift`.

## Rest Day

The planned day off after every completed Cycle.
Any day without a session after Legs counts as the rest; a user may "train anyway", which forfeits it.
Today shows a Rest Day card with an optional mobility-only **Recovery** flow, which neither advances the Rotation nor counts as a session (`WorkoutLog.isRecovery`).
Anonymous telemetry still counts a Recovery flow like any session (`session_started`, `session_completed`, `week_active`), by the captain's decision of 2026-11-10.
A Rest Day never lowers the Consistency Score.
Since M4 the user can also choose to rest on a Training Day (the Coach's "rest today"): Today shows the same card (`RestReason.chosen`), and the day is simply session-free, so it skips no group; "train anyway" takes the choice back. Both choices last for the day (`TodayChoices`).

## Return

The first session after a break from the user's own rhythm: at least 7 days since their last session, however long ago it was, and at least one and a half times their usual gap between session days, the median over the 70 days of logs the engine reads once they hold three session days, else read from the three latest session days in the whole history ([ADR-0036](docs/adr/0036-a-return-is-a-break-from-the-users-own-rhythm.md)).
Someone who trains every Monday keeps their rhythm, so their sessions are not Returns; 11 days or more since the last one is.
Someone who trains every four weeks keeps theirs too; 42 days or more is a Return.
A Return serves easy work (difficulty capped at 2, volume eased, no **Practice Movement**), the three sessions after it are its Re-entry Ramp, and none of the four counts toward climbing a ladder.
A break neither costs nor earns consistency: the empty weeks a Return closed take no place in the Consistency Score or in the Strength Phase's eight weeks, and the week of the Return counts as the score the user left with, or as what it holds when that is more ([ADR-0038](docs/adr/0038-a-break-neither-costs-nor-earns-consistency.md)).
Cold start owns a new user's first sessions, so none of them is a Return.
The owning code is `Services/Engine/ReturnOverride.swift`.

## Core Sprinkle

The core movement added to a Training Day: one at 15-30 minutes (none at 5-10), plus one when Abs is a **Focus Area**, each from a different core ladder, rotating across core ladders from Cycle to Cycle ([ADR-0018](docs/adr/0018-session-sizing-and-day-matched-bookends.md), [ADR-0027](docs/adr/0027-thirty-minute-session-cap.md)).

## Practice Movement

The next harder rung of a ladder, prescribed at low reps beside the current rung on longer sessions.
It runs at 4 x 10 (per side 4 x 5, holds 15 seconds) - a **Fixed Target** movement at its level's target instead ([ADR-0022](docs/adr/0022-fixed-targets-for-forearm-plank-and-dead-bug.md)) - previews progression but never advances it (`LoggedExercise.countsForProgression`), and may sit above the user's staple level ([ADR-0015](docs/adr/0015-practice-movement-bypasses-staple-gate.md)).
Every ladder is asked for its harder rung before any ladder's rung below is taken at volume reps; with neither, the session has one fewer movement.
A Practice Movement is never one the session must not hold beside a movement already in it (`Exercise.excludes`: Supine Floor Row and Single-Arm Supine Floor Row never share a session), and a Return offers none ([ADR-0015](docs/adr/0015-practice-movement-bypasses-staple-gate.md), amendment).
During cold start a Practice Movement stays inside the Start Seed band, and on a Pull Day it usually previews today's back accessory ([ADR-0028](docs/adr/0028-pull-day-back-accessory-rotation.md)).

## Variation (retired)

A same-difficulty alternative to a rung that was to fill a 60-minute Push or Pull Day's fifth slot once its Trainer art existed ([ADR-0018](docs/adr/0018-session-sizing-and-day-matched-bookends.md)); no catalog entry ever carried one.
Retired by [ADR-0027](docs/adr/0027-thirty-minute-session-cap.md) with the 60-minute session: the role, the `variationOf` field, the slot and its catalog validation are deleted, and an exercise persisted with a `variationOf` key still decodes.
Not to be confused with the **Different workout** press (`SessionVariation`), which stays.

## Earned Reps / Rep Ramp

The per-movement rep count the user has earned through rated sessions, always a multiple of 5, recorded on every prescription and log (`earnedReps`, `earnedDurationSeconds`) so Padding and a short session's cut never move it.
Moving up a rung takes climbing it ([ADR-0033](docs/adr/0033-every-finished-session-climbs-the-ladder.md)): each finished session moves the rung's count one step, and the next finished session at the top of the level's range clears it - from the bottom, 4 sessions for reps (advanced 8), 3 per side, 9 for holds (advanced 15).
The count is not Earned Reps and never changes what is served.
Every strength and core movement is on Earned Reps except a **Fixed Target** movement, whose recorded Earned Reps are always its target.

## Fixed Target

A per-level number a movement is served at, set by the user's fitness level alone: **Forearm Plank** 0:30, 1:00 and 3:00 per hold, **Dead Bug** 10, 15 and 20 per side (beginner, intermediate, advanced).
It never climbs, steps back or pads; "too hard", a skip or "couldn't finish" hold it, never step the user down a rung, and only keep that session from counting toward advancement - which the "couldn't finish" screen says on its card.
Because it never pads, a beginner session whose other levers are spent can run honestly short of its length.
A short session may cut it toward the short-session floor and a Return eases it, and neither session counts toward advancement.
It is not climbed ([ADR-0033](docs/adr/0033-every-finished-session-climbs-the-ladder.md)): moving up takes four clean sets at the target, prescribed at the target, in one session not rated too hard and not marked "couldn't finish", and the timing fit cuts its station last; a Foundation line cleared under the earlier earned range before Fixed Targets took effect stays cleared.
Its advancement copy reads "4 clean holds at your target" or "4 clean sets per side at your target".
A Practice station of such a movement runs at the level target.
Decided in [ADR-0022](docs/adr/0022-fixed-targets-for-forearm-plank-and-dead-bug.md); the catalog declares it (`Exercise.fixedTarget`) and `Services/Engine/RepGrammar.swift` owns it.

## Bookend hold

Every held warm-up, cooldown and Recovery stretch runs **0:30** at every level - **per side** when the stretch is one-sided (side 1, "Switch sides", side 2) - while a rep-based bookend move keeps its catalog reps.
The bookend rule owns the length (`SessionAssembly.bookendHoldSeconds`), not the catalog's `defaultDurationSeconds` ([ADR-0022](docs/adr/0022-fixed-targets-for-forearm-plank-and-dead-bug.md)); a session saved before the rule resumes with the lengths it was saved with.

## Padding

Reps prescribed above Earned Reps only to fill a longer session.
Padded reps count as done but never move the Rep Ramp or a rung.
A **Fixed Target** is never padded.

## Outside Activity

A workout done outside Rep Today (a run, a swim), logged by hand from Today or added from an Apple Health suggestion ("Add it / Ignore", never applied without a tap).
Run, bike and hike work Legs; swim, row and climb work Pull; anything else works no group.
The group it worked gets at least a day off: it swaps behind the next group, or, when it is the last group left in the Cycle, the Rest Day comes early: the next day, if that day has no activity of its own.
Any other day it keeps without a Training Day is a Day Off, not the Cycle's Rest Day (`RestReason`).
It counts as showing up for the Consistency Score, though not toward earning the Strength Phase, and never completes a group.
A played **Custom Workout** is recorded as one, carrying the workout's id and the group its own movements worked.
The owning code is `Models/OutsideActivity.swift` (stored on-device as `CDOutsideActivity` in the Local store, and synced to the **Account** since M3), `Services/Engine/TrainingRotation.swift` and `Services/Health/HealthWorkoutSuggestions.swift`, which never suggests Rep Today's own workouts back.

## Custom Workout

A workout of the user's own, of one of two origins:
- written by the **Coach** from the user's workout history, status and injury areas, which the user reviews, edits (swap, remove, reorder, change sets, reps, time or rest) and accepts before it plays ([ADR-0017](docs/adr/0017-coach-agent-on-convex.md));
- built by a Premium user without the Coach ([ADR-0031](docs/adr/0031-premium-holds-goal-plans-own-workouts-and-spoken-coaching.md)), who names it, adds movements from the app's list and types moves of their own; saving it accepts it.

Both are kept in **My workouts**, the list a row on Today opens, and count the same way: as showing up only.
When Premium ends, saved ones still play and can be deleted, but none can be built or changed.
It is a separate artifact, never a `SessionPolicy` write: a proposal lives only in the Coach conversation, and only an accepted Custom Workout is saved (on the device, in the Local store, and synced to the **Account**) or played (FR-11).
Any bodyweight movement is allowed: a catalog movement shows its Trainer art, any other step is text only and never tracked.
It never holds two catalog movements that never share a session (`Exercise.excludes`): the Coach's validator drops the later one ([ADR-0015](docs/adr/0015-practice-movement-bypasses-staple-gate.md), amendment), and the builder's list does not offer it.
The builder's list also leaves out what the user's injury areas exclude, and offers every rung whatever their level, since a replay never advances a ladder.
It plays in the hands-free player, and a played one is recorded as an **Outside Activity**, never a session, so it counts as showing up and never advances progression, Earned Reps or a Foundation.
The group it gives at least a day off is the one with strictly the most sets among its catalog steps (squat and hinge count as Legs); a tie, or no grouped catalog step, names no group (FR-8).
The owning code is `Models/CustomWorkout.swift`, `Services/MyWorkouts/MyWorkoutsAccess.swift` (who builds, and what the list offers), `ViewModels/MyWorkoutsViewModel.swift`, `Services/Coach/CustomWorkoutService.swift` and `CustomWorkoutCompletionRecorder` (`Services/Coach/CoachProposalApplier.swift`).

## Goal Plan

A Premium view of the way to one harder move, such as a first one-arm push-up: the rungs still to climb, the next checkpoint, and an estimated date that moves with the user's pace.
A user has one at a time and finds it on Progress.
It is **reached** the first session the user completes that move as their own rung; a Practice Movement of it does not count.
It reads the user's progress and changes nothing: today's session, the Rotation, the climb and the earning of the **Strength Phase** are the same with or without one.
While a flagged injury area leaves the move's ladder out of sessions the plan is **paused**, and while Premium is off it is hidden; the goal is kept through both.
Authoritative code: `Services/Progress/GoalPlan.swift`; the decision is [ADR-0029](docs/adr/0029-goal-plans-read-progress-and-never-steer.md).

## Spoken Coaching

A Premium voice that guides a running session by ear alone: it names each move with its reps or seconds, says go and halfway, and counts down the last seconds on the clock.
It does not count reps, so the user sets their own rep speed.
It is off until the user turns it on, and it keeps going with the phone locked: with it on and heard, leaving the app does not pause the session, and the headphone button pauses it unless the user's music is playing, which keeps the button.
It is not the **Coach**, which is a chat, nor the **Trainer**, who is drawn and silent.
Authoritative code: `Services/SpokenCoaching/`; the decision is [ADR-0030](docs/adr/0030-spoken-coaching-built-in-voice-that-runs-locked.md).

## Focus Area

A body part the user wants to improve: Chest, Shoulders, Arms, Back, Abs, Legs, or Glutes - multi-select and optional, asked in onboarding and editable in Settings.
It replaced the never-read goal list (`primaryGoal`, whose key profiles still carry so older builds can read them).
It changes emphasis within Training Days, never the Rotation: a movement it covers is ordered first among its kind of station, padded first (and cut last) by the fit, and given the Practice slot first; Abs adds one more Core Sprinkle.
On a Legs Day, Glutes and Legs only order and pad the ladders the day trains anyway and never choose them ([ADR-0027](docs/adr/0027-thirty-minute-session-cap.md)): Glutes puts today's hinge first and never adds the other hinge ladder, Legs puts the squat-side ladders first and never drops the hinge, and at 5 minutes the focused side takes the one slot.
Chest covers the horizontal push ladder, Shoulders the vertical push ladder, Arms the diamond push-up, dips and rows, Back every Pull Day movement, Abs core, Legs the squat and lunge ladders, Glutes the bridge and hip-hinge ladders.
The owning code is `Models/FocusArea.swift` and `Services/Engine/SessionAssembly.swift`.

## Welcome Page

The tap-through page shown on every cold launch after onboarding, before Today, and never on a resume from the background: a greeting with the user's name, today's Training Day or Rest Day, the Cycle strip, and "Let's go".
It replaces the launch spinner; the app-open reconciliation and Today's load run behind it.
The owning code is `Views/Welcome/WelcomePageView.swift` and `AppState.isWelcomePending`.

## Account

The user's optional sign-in identity: a Clerk user, signed in with Apple, Google or an email code ([ADR-0016](docs/adr/0016-clerk-accounts-convex-local-first.md)).
"Save your plan", the last onboarding step, offers it and can be skipped; without one everything on the phone works and nothing is sent to an account ([ADR-0024](docs/adr/0024-sign-in-is-optional.md)).
It is asked for only to save to an account, to buy Premium and to use the Coach; restoring a purchase already owned needs none.
An account is for people 16 and over: the age is known before anything is sent to Clerk, and an account whose recorded age is under 16 is **held** - nothing syncs, and signing out (which then keeps the phone's data) or deleting it is offered ([ADR-0026](docs/adr/0026-age-rules-for-accounts-coach-and-premium.md)).
Signing in later uploads the phone's history once; an account that already has a plan is **combined** only after the user agrees, its plan and settings winning, every session from both kept, injury areas added together and the higher phase kept (`AccountLinker`).
Someone who already has an account can go there straight from the first onboarding story screen ("Already have an account? Sign in"): an account with a saved plan brings it back and opens on Today, and one without goes on to the onboarding questions.
Data lives on the device first: Core Data stays the store the app runs on, every change also lands in the sync **outbox** (`CDSyncChange`) in the same save, and the outbox uploads to the account on Rep Today's Convex backend whenever the phone is online, idempotent by record id, with the newer change winning; other devices pull what changed.
Sessions generate, play and log with no connection; only signing in, deleting an account and the Coach need one.
Every account function checks that the caller owns the data (`convex/ownership.ts`).
A user who onboarded before accounts is offered sign-in once on their next launch and can skip it; whenever they sign in, their on-device history moves to the account (`LegacyAccountMigrationStage`).
Nothing is stored in iCloud: the iCloud mirror those users once had was removed before App Store submission, and a copy left in their iCloud is theirs to remove ([ADR-0023](docs/adr/0023-remove-cloudkit-before-app-store-submission.md)).
Deleting the account deletes its server data and the Clerk user first, then everything on the device; with no account, deleting clears the device and sends nothing.
With Apple linked, the person first confirms with Apple once more so the server can end Rep Today's Apple access; the account is deleted whatever Apple does, and Apple's manual steps show when access was not confirmed ended ([ADR-0025](docs/adr/0025-end-apple-access-at-account-deletion.md)).
A user can sign out; except for a held account (above), signing out erases the phone's copy and keeps the server's.
It first tries to upload what is waiting and warns before losing anything it could not (`AccountSignOutService`), and it erases through the same device teardown as account deletion.
The owning code is `Services/Account/`, `Services/Sync/`, `Persistence/CoreDataSyncStore.swift`, `convex/sync.ts` and `convex/accounts.ts`.

## Coach

The premium AI agent on its own tab (Today / Coach / Progress / Profile), distinct from the **Trainer** ([ADR-0017](docs/adr/0017-coach-agent-on-convex.md)).
It is for people known to be 18 or over, and Premium is offered to nobody else ([ADR-0026](docs/adr/0026-age-rules-for-accounts-coach-and-premium.md)).
A turn runs on Rep Today's Convex backend, authenticated by the **Account**: the server reads the user's own records (sessions, Outside Activities, Custom Workouts, profile and injury areas, Focus Areas) and the conversation so far, checks the Premium entitlement App Store Server Notifications keep current, and asks the model once.
It remembers: the conversation is kept with the account.
It acts only through **proposals**: logging an Outside Activity, resting today or training anyway, changing today's length, swapping a movement out of today's session, setting Focus Areas, scheduling a reminder, or writing a **Custom Workout** - each a card the user confirms (and can undo) or declines, applied on the phone through the same paths the user's own controls take; a de-load, a Return, the cold start, the pace, the phase and the injury flags are out of its reach.
It answers general health and fitness questions - sleep, stress and recovery, hydration, cardio, walking, other training such as the gym, running and sports, energy and everyday habits - as well as questions about Rep Today training ([ADR-0019](docs/adr/0019-coach-answers-general-health-and-fitness.md)).
Diet guidance is for users the server knows are 18 or over: general published ranges, sample meals, weight-management principles and the evidence on common supplements, never a personal calorie or macro number and never diet for pregnancy or a medical condition; the server's diet rail for anyone else stays as a second line behind the 18 and over rule.
At every age it redirects diagnosis, treatment, medication and rehab questions to a professional, meets a crisis or disordered eating with a short, caring pointer to professional help, and declines topics unrelated to health.
Reminders are notifications on the phone, listed and editable in Settings.
The owning code is `convex/coach.ts`, `convex/coachTools.ts`, `convex/coachSafety.ts`, `convex/entitlements.ts`, `convex/premiumState.ts`, `ViewModels/CoachViewModel.swift` and `Services/Coach/`.
