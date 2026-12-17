import Foundation
import Observation

/// Backs the active-session player (US-K01) - the focused screen that walks the user through a
/// generated `Workout` one exercise at a time so they never lose their place mid-session.
///
/// The view model flattens the session's blocks into a single ordered list of `Step`s (warm-up ->
/// training -> cooldown, in the engine's order) and tracks exactly where the user is: the current
/// step, the set they are on, and the elapsed wall-clock time. Completing a set advances the
/// session and records what was done toward the `WorkoutLog`. After each set a rest timer (US-K02)
/// counts down and, when it elapses, fires an accessible haptic/audio cue.
///
/// A **training block is played as a circuit of rounds** (US-CC02): the strength block and the
/// dedicated primal block a session saved before Training Days may carry - both circuits by `SessionAssembly.isCircuit(_:)` - run one
/// set of each exercise in order, then repeat, so a three-exercise block rotates A, B, C, A, B, C, A,
/// B, C rather than grinding all sets of A before B. Because the engine now sizes every station in a
/// training block to the same set count (the block's round count "M", US-CC03), that rotation is even
/// and the player surfaces "Round N of M". A station's r-th set *is* round r, so `currentSet` doubles
/// as the round while the player is inside a circuit. The two rest gaps the engine plans (US-CC04)
/// pace the rotation: a short fixed between-station transition inside a round and the between-round
/// rest at a round boundary; both flow through the US-K02 rest overlay, and no rest the player opens
/// runs longer than `SessionAssembly.maxRestSeconds` (two minutes, the round rest a saved 45 or 60
/// minute session may carry, ADR-0013). Warm-up and
/// cooldown **bookends are not circuits** - they flow linearly, one station's sets then the next.
/// Aggregate logging is unaffected by the rotation: `completedSets` is keyed by prescription id, so a
/// station's M sets accumulate across rounds exactly as they did set-by-set, and the `WorkoutLog` and
/// summary are the same whatever order the sets were played in.
///
/// When the session completes (US-L01) the view model writes the `WorkoutLog` through the injected
/// `SessionCompletionServiceProtocol` - fire-and-forget at the `finish()` transition, so the record is
/// durable even if the user quits on the completion screen - and exposes a template-based `summary`
/// (duration + muscle/mobility coverage) for the celebration screen. The perceived-difficulty rating
/// is collected on that screen by US-L02.
///
/// Background/resume (US-K04) is delivered by a persistence seam: after every meaningful change - and
/// just before backgrounding - the view model writes a full `ActiveSessionState` snapshot to an
/// injected `ActiveSessionStore` (keyed by the user's id) and clears it the instant the session
/// completes. Because the snapshot captures the current lineup, position, completed work, the
/// session-clock origin, and the rest timer as absolute instants, the player restores the *exact*
/// position after a relaunch, and the Ready Screen can offer an abandoned session as Resume or
/// Discard. The `init(state:)` designated initializer is the resume entry point; the fresh-start
/// `init(workout:)` is a convenience over it.
///
/// The rest timer is derived from the same injected clock as elapsed time, but with pause semantics:
/// it runs on a `Countdown` (a wall-clock deadline, with the remainder frozen while paused), so
/// backgrounding the app pauses it and the countdown never blows past while the user is away. The Hold
/// Timer below runs on the same type rather than a copy of it, so a fix to the mechanism lands on both.
/// All rest logic is pure over the injected clock, so the tests drive the countdown, skip, extend,
/// pause, and resume without real time passing.
///
/// The in-session swap (US-K03) lets the user replace the current exercise with a deterministic
/// same-pillar/pattern peer so one movement they can't or won't do never derails the session. It
/// calls the engine's swap step (US-C08, `ExerciseSwap.swap` behind `WorkoutEngineProtocol`), which
/// substitutes within the same pillar, pattern, difficulty band, and time budget and never duplicates
/// a movement already in the session; when no safe in-budget peer exists it returns `.noAlternative`
/// and the original slot stays. The swap dependencies are injected and optional, so the player still
/// constructs (e.g. in previews) without an engine - swap simply stays unavailable then.
///
/// Elapsed time is derived from an injected clock rather than an internal ticking counter, and is
/// deliberately *not* shown while the session runs (US-O03): a visible ticking total turns the session
/// into something to get through, so the clock only surfaces as the completion summary's duration.
/// `elapsed(asOf:)` stays a pure function of the clock, so `completedDurationMinutes()` - and the log,
/// Default Duration learning, and Consistency Score behind it - are unchanged.
///
/// A timed (`isHold`) exercise gets a Hold Timer instead (US-O03): a countdown runs, and at zero it
/// fires the `SessionCuePlayer` `.done` cue exactly once and records the set automatically. It is
/// counted one *side* at a time, because the engine charges a per-side movement for both sides - a set
/// of side plank is two legs, and a single countdown that recorded the set at the end of one would
/// quietly halve the work the session was built around. **Every hold leg starts hands-free** (US-CC05
/// for the warm-up / cooldown bookends, extended to strength / primal training holds by ADR-0010) -
/// never a Start-hold tap - and a per-side hold flows side 1 -> a brief "Switch sides" beat -> side 2
/// with no tap between (`autoStartHoldIfNeeded`); the transition before it is the user's get-ready
/// beat. "Start hold" survives only as the way back after a deliberate **Stop hold**. The countdown
/// itself is in-memory only and is never persisted or restored: backgrounding *within* the session
/// freezes and resumes the leg through `scenePhase`, while tearing the player down ends it outright,
/// and only the side the user still owes is carried into the snapshot - so a resumed session always
/// comes back idle (and then auto-starts that side fresh). (`init(state:)` records why a
/// hold is not a rest.) The timer is the offer, not the only way through: a timed exercise keeps a
/// manual completion in the secondary row - offered while a leg runs too - so a user who held it
/// off-timer or was interrupted part-way through banks the work rather than losing it to a skip.
///
/// A rep-based **training** set (a strength or saved dedicated-primal block set) instead
/// counts down on an auto-advancing **work window** (US-CC01): a `Countdown` sized to the set's planned
/// per-set seconds (`SessionAssembly.workSecondsPerSet(of:)`, the single source of truth US-CC08
/// calibrates, including any stretch the timing fit added for the user to rest through, ADR-0010)
/// that auto-starts hands-free, records the set completed at zero exactly like a tapped completion, and
/// flows into the existing rest with no tap - replacing the manual "Complete set" for those sets. A
/// prominent **Done** ends the window early and advances immediately; being caught mid-rep at zero
/// carries no penalty and no skip. A rep-based warm-up / cooldown move runs on the same window at its
/// generous pace (ADR-0010; the bookends are never stretched), so no set needs a "Complete set" tap.
/// Like the hold leg, the window is in-memory only: a resumed session re-opens the set and auto-starts
/// a fresh window.
@Observable
final class ActiveSessionViewModel {

    /// Seconds added each time the user taps "extend" during a rest.
    static let restExtension = 15

    /// One playable position in the session: a single prescribed exercise, tagged with the block it
    /// belongs to and its 1-based position across the whole session (for "3 of 8" progress copy).
    struct Step: Identifiable, SessionBlockMember {
        /// Mirrors the prescription's id, so the step is stable across regenerations.
        let id: UUID
        let blockTitle: String
        let blockCategory: ExerciseCategory
        let prescription: PrescribedExercise
        /// 1-based position of this exercise across every block in the session.
        let position: Int
        /// Total exercises across every block, so the player can show "position of total".
        let total: Int
    }

    /// The session being played, kept whole so US-K03 (swap) and US-K04 (resume) can reach it.
    let workout: Workout

    /// The flattened, ordered exercises the player walks through.
    private(set) var steps: [Step]

    /// Index into `steps` of the exercise on screen now.
    private(set) var currentStepIndex = 0

    /// The 1-based set the user is currently working on within the current exercise.
    private(set) var currentSet = 1

    /// True once every exercise has been completed or skipped. The player shows its completion state
    /// and freezes the elapsed clock; the post-session `summary` and the fire-and-forget log write
    /// (US-L01) hang off this transition.
    private(set) var isComplete: Bool

    /// What the user actually did, accumulated toward the eventual `WorkoutLog` (US-L01), keyed by
    /// prescription id. Each completed set records the prescribed target as performed - US-L02 adds
    /// the perceived-difficulty rating; a later story can collect actual reps if the design calls for
    /// it. A skipped exercise records no sets and is flagged in `skippedStepIDs`.
    private(set) var completedSets: [UUID: [CompletedSet]] = [:]

    /// Prescription ids the user skipped, so the eventual log can mark them `skipped`.
    private(set) var skippedStepIDs: Set<UUID> = []

    /// When the player started, captured once. Elapsed time is measured from here.
    private(set) var startedAt: Date?

    /// When the session completed, so elapsed time freezes instead of ticking past the finish.
    private(set) var finishedAt: Date?

    // MARK: - Swap (US-K03)

    /// True while a swap request is in flight, so the UI can disable the swap control and never fire
    /// two overlapping swaps of the same slot.
    private(set) var isSwapping = false

    /// Counts swap requests that have finished, whatever their outcome. The player re-arms the work
    /// window and the hands-free bookend hold when this changes. It exists because `isSwapping` alone
    /// cannot carry that signal: an engine that answers before SwiftUI's next update flips it true and
    /// back to false inside one transaction, so a change handler on it never fires and the substitute is
    /// left with no countdown. A counter only ever moves forward, so every settled swap is seen.
    private(set) var settledSwapCount = 0

    /// True when the most recent swap request found no safe, in-budget peer (`.noAlternative`): the
    /// original slot stays and the UI shows an honest "no alternative" state rather than an unsafe
    /// substitution. Cleared when the user advances off the exercise or requests another swap.
    private(set) var noSwapAlternative = false

    // MARK: - Rest timer (US-K02)

    /// The rest in force between sets, or `nil` when none is. Both timers run on the same `Countdown`
    /// (absolute deadline, pause/resume), so a fix to the mechanism lands on both rather than on
    /// whichever copy it was written against; what differs is what each one *does* at zero.
    private var rest: Countdown?

    /// True while a rest period is in force between sets - running or paused. The player shows the
    /// rest overlay while this holds and hides it (revealing the already-advanced next set) once the
    /// rest ends by countdown, skip, or the final set.
    var isResting: Bool { rest != nil }

    /// The full length of the current rest in seconds, including any extensions - the denominator for
    /// the rest progress ring.
    var restTotalSeconds: Int { rest?.total ?? 0 }

    /// What the current rest overlay is pacing toward (US-CC05). A normal rest paces the next set /
    /// round / stretch; a `.switchSides` beat is the brief hands-free pause *between the two legs* of a
    /// per-side bookend hold, so the overlay can name it "Switch sides" rather than "Rest". It fires no
    /// completion cue at its end (the cue belongs to the hold leg, once each), unlike a normal rest.
    /// In-memory only, never in the `ActiveSessionState` schema: a rest restored on resume comes back a
    /// plain `.rest`, which still counts down and flows into the (persisted) side the user owes - just
    /// without the switch-sides copy - so no migration is owed.
    enum RestContext { case rest, switchSides }
    private(set) var restContext: RestContext = .rest

    /// The cue the running rest announced at its start (US-CC10), retained so the overlay can tell a
    /// between-station **transition beat** (`.transition`) apart from a between-round rest
    /// (`.roundRest`) - both at most 15 seconds, so their cue rather than their length tells them apart
    /// - and give the transition its dedicated "Next: <exercise>" prominence (US-CC11).
    /// In-memory only, exactly like `restContext`: a rest restored on resume comes back with no cue, so
    /// it reads as a plain rest - no schema change and no migration owed.
    private(set) var restCue: SessionCue?

    /// True while the current rest overlay is the brief "Switch sides" beat between the two legs of a
    /// per-side bookend hold (US-CC05), so the overlay names it rather than showing a generic "Rest".
    var isSwitchingSides: Bool { isResting && restContext == .switchSides }

    /// True while the current rest overlay is the short between-station **transition beat** (US-CC04) -
    /// the visual substitute for a spoken "next up", so the overlay leads with a prominent
    /// "Next: <exercise>" rather than a generic "Next up" (US-CC11). A between-round rest and a plain
    /// bookend rest read `false`; a switch-sides beat carries no cue and so reads `false` too.
    var isTransitionBeat: Bool { isResting && restCue == .transition }

    // MARK: - Hold timer (US-O03)

    /// The hold leg counting down for the current exercise, or `nil` between legs. Deliberately *not*
    /// persisted: unlike a rest, a hold does not survive the player being torn down (see `init(state:)`).
    private var hold: Countdown?

    /// True while a hold leg is counting down for the current exercise - running or paused. The player
    /// shows the countdown in place of the demo while this holds.
    var isHolding: Bool { hold != nil }

    /// The full length of the running hold leg in seconds - one side's prescribed hold, and the
    /// denominator for the countdown ring. Zero between legs.
    var holdTotalSeconds: Int { hold?.total ?? 0 }

    /// The 1-based side of the current set the hold is on. Always 1 for a bilateral movement; a
    /// per-side movement runs the prescribed hold once per side, so its set is two legs and side 2 is
    /// the second of them. This is the one piece of hold state that *is* persisted, so a user who
    /// finished the first side never silently repeats it.
    private(set) var holdSide = 1

    private let now: () -> Date

    /// The per-state sensory-cue seam (US-CC10). Each distinct state transition fires its own tone +
    /// haptic through this so the hands-free flow is tellable apart by ear; tests inject a spy that
    /// records the firings.
    private let cuePlayer: SessionCuePlayer

    /// Whether VoiceOver is speaking right now (US-CC10). Read *at fire time* (a closure, not a captured
    /// bool) so the tone is withheld only while VoiceOver is actually running - defaults to the live
    /// `UIAccessibility` flag in the app and is injected as a plain bool in tests.
    private let voiceOverActive: () -> Bool

    /// Fire the cue for `cue` through the player, withholding the audio tone (but never the haptic) when
    /// VoiceOver is running so it cannot talk over speech (US-CC10). The single choke point every cue
    /// goes through, so the VoiceOver decision lives in exactly one place.
    ///
    /// While the voice is on it speaks in place of the tones, so the tone is withheld then too (US-VC03).
    private func fireCue(_ cue: SessionCue) {
        cuePlayer.play(cue, suppressAudio: voiceOverActive() || spokenCoach?.isAudible == true)
    }

    // MARK: - Spoken coaching (US-VC02)

    /// The Premium voice. `nil` until the player screen attaches it: without it a session sounds as it always
    /// has.
    @ObservationIgnored private var spokenCoach: SpokenCoach?

    /// Give the session its voice, before `start()`. `isOn` is read at each moment, so turning the voice off
    /// or losing Premium takes effect at once.
    func attachSpokenCoaching(speaker: SpokenCoachingSpeaker, isOn: @escaping () -> Bool) {
        guard spokenCoach == nil else { return }
        spokenCoach = SpokenCoach(speaker: speaker, isOn: isOn, voiceOverActive: voiceOverActive)
    }

    /// The voice was turned on or off mid-session, by the user, by Premium or by VoiceOver.
    func spokenCoachingAudibilityChanged(asOf date: Date) {
        // Without the voice there is nothing to follow by ear, so a session running off screen pauses as it
        // would have when the app left the screen (US-VL01).
        if isRunningOffScreen, spokenCoach?.isAudible != true {
            stopRunningOffScreen()
            pauseForBackground(asOf: date)
        }
        defer { syncLockedAudio() }
        let isCounting = hasStarted && isCountingDown
        spokenCoach?.audibilityChanged(
            situation: isCounting ? currentMoment : nil,
            isPaused: isRestPaused || isHoldPaused || isWorkWindowPaused,
            at: date
        )
    }

    /// The session closed: nothing more is said.
    func stopSpokenCoaching() {
        spokenCoach?.stop()
        stopRunningOffScreen()
        if isAudioHeld {
            lockedAudio?.stop()
            isAudioHeld = false
        }
    }

    /// Where the session is, for a voice turned on part-way through.
    private var currentMoment: SpokenCoachingMoment? {
        guard let move = currentStep?.prescription else { return nil }
        guard isResting else { return .current(move) }
        return isSwitchingSides ? .switchSides : .rest(next: move)
    }

    private func speakRestStart() {
        guard let move = currentStep?.prescription else { return }
        spokenCoach?.restStarted(next: move, isSwitchingSides: isSwitchingSides, at: now())
    }

    private func speakEffortStart() {
        guard let move = currentStep?.prescription else { return }
        spokenCoach?.effortStarted(move, at: now())
    }

    /// Let the voice count a running countdown down. A paused one, or a restored rest running behind the
    /// first-run explainer before `start()`, says nothing.
    private func speakCountdown(_ countdown: Countdown?, isEffort: Bool, asOf date: Date) {
        guard hasStarted, let countdown, !countdown.isPaused else { return }
        spokenCoach?.tick(
            remaining: countdown.remaining(asOf: date), total: countdown.total, isEffort: isEffort, at: date
        )
    }

    /// The engine seam the swap runs through (US-C08). `nil` when the player is built without an
    /// engine (previews), which simply leaves swap unavailable.
    private let swapEngine: (any WorkoutEngineProtocol)?
    /// The user and recent logs the swap step needs to filter and size a substitute. Captured at
    /// construction from the Ready Screen's already-loaded state, so a swap adds no fetch.
    private let user: User?
    private let recentLogs: [WorkoutLog]
    /// The policy this session was generated against, carried so a mid-session swap sizes its
    /// substitute with the same Step 6 levers - including the cold-start Start Seed (US-O02) - rather
    /// than reverting to the neutral defaults. `.default` in previews / when none was supplied.
    private let sessionPolicy: SessionPolicy

    // MARK: - Persistence (US-K04)

    /// The store the in-progress session is written to after every meaningful change and cleared on
    /// completion, so backgrounding or a relaunch never costs the user their place. `nil` (with a nil
    /// `userId`) in previews, where the player simply persists nothing.
    private let store: (any ActiveSessionStore)?
    /// The id the session is persisted under - the owning user's id.
    private let userId: String?

    /// The most recently launched persistence write, exposed only so tests can await the store
    /// settling. The UI never awaits it: persistence is fire-and-forget and best-effort, so the
    /// player never stalls on a disk write.
    private(set) var persistenceTask: Task<Void, Never>?

    // MARK: - Completion recording (US-L01)

    /// The seam that writes the `WorkoutLog` and does the post-session bookkeeping (Consistency Score
    /// refresh, cold-start handoff) the instant the session completes. `nil` in previews / when no
    /// user is wired, where completion simply records nothing.
    private let completionService: (any SessionCompletionServiceProtocol)?

    // MARK: - Analytics (US-T10)

    /// Anonymous product-telemetry sink (US-T10). Optional exactly like `ReadyViewModel.analytics`,
    /// so previews and tests that do not exercise the funnel construct the player unchanged; when
    /// absent the lifecycle emissions are simply skipped. Every emission goes through it
    /// **unconditionally** - consent (US-T06) is enforced inside the sink, so this view model never
    /// re-checks the opt-out flag (a second gate could disagree with the first).
    private let analytics: (any AnalyticsServiceProtocol)?

    /// Ensures `session_completed` is emitted at most once per player (US-T10). It fires from the
    /// single dismiss choke point `recordSessionEnd()`, so this one-shot makes a repeated dismiss a
    /// no-op and the completion never double-fires. (The abandonment terminal event is not emitted by
    /// the player at all - a resumable pause is not an abandonment; see `recordSessionEnd()`.) Not
    /// persisted: it belongs to this player lifetime. Transport retries of one accepted terminal
    /// event are deduplicated separately by its stable `eventId`.
    private var hasEmittedTerminalEvent = false

    /// The fire-and-forget completion write launched at `finish()`, exposed only so tests can await
    /// the recording settling. The UI never awaits it: like persistence, the write is best-effort and
    /// the player never stalls on it. A rating given on the completion screen (US-L02) chains behind it
    /// so the rating's re-save always lands after the initial write of the same log.
    private(set) var completionTask: Task<Void, Never>?

    // MARK: - Rating (US-L02)

    /// The perceived-difficulty rating the user gave on the completion screen, or `nil` if they haven't
    /// rated (skipping the control is treated as unrated). Feeds the Asymmetric Ramp (US-E05) on the
    /// next session: `tooHard` eases the next target, `tooEasy` intensifies it.
    ///
    /// During cold start a `tooHard` reaches further than the next session. Through
    /// `SessionCompletionServiceProtocol.recordPerceivedDifficulty` it also steps the Start Seed
    /// difficulty floor down a tier (US-O02), and on the session that retires the band that becomes a
    /// durable account-level fact (`User.ColdStart.bandFloorAtHandoff`) rather than one session's ease.
    private(set) var perceivedDifficulty: PerceivedDifficulty?

    /// The durable `WorkoutLog` built once at the `finish()` transition and kept so a later rating
    /// updates the *same* record (stable id) rather than writing a second, un-linked log. `nil` until
    /// the session completes.
    private var completedLog: WorkoutLog?

    /// Restore-capable designated initializer (US-K04): builds the player from a persisted - or
    /// freshly-seeded - `ActiveSessionState`, so a fresh start, a resume-after-relaunch, and a resume
    /// from the Ready Screen all funnel through one representation of the play state. When `store` and
    /// `userId` are supplied the player persists a fresh snapshot after every meaningful change and
    /// clears it on completion; without them (previews) it persists nothing.
    init(
        state: ActiveSessionState,
        swapEngine: (any WorkoutEngineProtocol)? = nil,
        user: User? = nil,
        recentLogs: [WorkoutLog] = [],
        sessionPolicy: SessionPolicy = .default,
        store: (any ActiveSessionStore)? = nil,
        userId: String? = nil,
        completionService: (any SessionCompletionServiceProtocol)? = nil,
        analytics: (any AnalyticsServiceProtocol)? = nil,
        now: @escaping () -> Date = { Date() },
        cuePlayer: SessionCuePlayer = SystemSessionCuePlayer(),
        voiceOverActive: @escaping () -> Bool = { isVoiceOverRunningNow() }
    ) {
        self.workout = state.workout
        self.swapEngine = swapEngine
        self.user = user
        self.recentLogs = recentLogs
        self.sessionPolicy = sessionPolicy
        self.store = store
        self.userId = userId
        self.completionService = completionService
        self.analytics = analytics
        self.now = now
        self.cuePlayer = cuePlayer
        self.voiceOverActive = voiceOverActive

        let steps = Self.steps(from: state.slots)
        self.steps = steps
        self.isComplete = steps.isEmpty
        // Clamp the restored position into range so a corrupt or truncated snapshot resumes safely
        // rather than trapping on an out-of-bounds index.
        self.currentStepIndex = steps.isEmpty ? 0 : min(max(state.currentStepIndex, 0), steps.count - 1)
        self.currentSet = max(1, state.currentSet)
        self.completedSets = state.completedSets
        self.skippedStepIDs = state.skippedStepIDs
        self.startedAt = state.startedAt
        // A rest genuinely continues while the app is away - the user *is* resting - so it restores and
        // keeps counting. One that already ran out while the app was gone is simply over: restoring it
        // would have the overlay's first tick fire a completion cue for a rest nobody is in. Covers all
        // four shapes at once, since a frozen remainder of zero is as expired as a deadline in the past.
        if let rest = state.rest {
            let restored = Countdown(
                total: rest.totalSeconds, deadline: rest.deadline, remainingWhenPaused: rest.remainingWhenPaused
            )
            if restored.remaining(asOf: now()) > 0 { self.rest = restored }
        }
        // A hold is different, and this is the rule that keeps it safe: a leg **never** survives the
        // player being torn down. Only the side the user still owes is restored, so a resumed session
        // always comes back idle on that side, and `start()` begins its leg fresh from the full count.
        //
        // The alternative - restoring the countdown, however carefully guarded - kept regenerating the
        // same defect through different doors: a past deadline, a frozen remainder of zero, and a frozen
        // remainder that `onAppear` obligingly un-froze all ended with the cue firing and a `CompletedSet`
        // banked for work nobody did. They shared a cause: the Hold Timer was modelled on the rest timer,
        // and the two are not alike here. Resting continues while you are away from the screen; planking
        // does not. Carrying the *side* and nothing else is both the honest model and the one with no
        // door left to guard.
        if let hold = state.hold {
            self.holdSide = max(1, hold.side)
        }
    }

    /// Fresh-start convenience: play `workout` from its first set, with no completed work yet.
    convenience init(
        workout: Workout,
        swapEngine: (any WorkoutEngineProtocol)? = nil,
        user: User? = nil,
        recentLogs: [WorkoutLog] = [],
        sessionPolicy: SessionPolicy = .default,
        store: (any ActiveSessionStore)? = nil,
        userId: String? = nil,
        completionService: (any SessionCompletionServiceProtocol)? = nil,
        analytics: (any AnalyticsServiceProtocol)? = nil,
        now: @escaping () -> Date = { Date() },
        cuePlayer: SessionCuePlayer = SystemSessionCuePlayer(),
        voiceOverActive: @escaping () -> Bool = { isVoiceOverRunningNow() }
    ) {
        self.init(
            state: ActiveSessionState(fresh: workout),
            swapEngine: swapEngine,
            user: user,
            recentLogs: recentLogs,
            sessionPolicy: sessionPolicy,
            store: store,
            userId: userId,
            completionService: completionService,
            analytics: analytics,
            now: now,
            cuePlayer: cuePlayer,
            voiceOverActive: voiceOverActive
        )
    }

    // MARK: - Derived state

    /// The exercise on screen now, or `nil` once the session is complete. The index stays parked on
    /// the final exercise when the session finishes, so completion is what clears the current step.
    var currentStep: Step? {
        guard !isComplete, steps.indices.contains(currentStepIndex) else { return nil }
        return steps[currentStepIndex]
    }

    /// The number of sets prescribed for the current exercise.
    var setsInCurrentStep: Int { currentStep?.prescription.sets ?? 0 }

    /// Total prescribed sets across the whole session - the denominator for the progress bar.
    var totalSets: Int { steps.reduce(0) { $0 + $1.prescription.sets } }

    /// How many sets the user has completed so far across the session.
    var completedSetCount: Int { completedSets.values.reduce(0) { $0 + $1.count } }

    /// Session progress in `0...1` by completed sets, so a longer exercise weighs more than a shorter
    /// one. Skipped exercises simply never contribute their sets.
    var progress: Double {
        totalSets == 0 ? 1 : Double(completedSetCount) / Double(totalSets)
    }

    /// The circuit round the current station sits in - "N" in "Round N of M" (US-CC02) - or `nil` when
    /// the current step is in a linear warm-up / cooldown bookend or the session is complete. Inside a
    /// circuit the set counter and the round are the same number, because a station's r-th set *is*
    /// round r, so this reads straight off `currentSet`.
    var currentRound: Int? {
        guard currentStep != nil else { return nil }
        let span = blockSpan(containing: currentStepIndex)
        return span.isCircuit ? currentSet : nil
    }

    /// The circuit round count "M" for the current station's block - "M" in "Round N of M" (US-CC02) -
    /// or `nil` for a linear bookend / once complete. Read off the block, not recomputed: the engine
    /// guarantees every station in a training block carries the same set count (US-CC03), so "M" is
    /// well-defined.
    var circuitRoundCount: Int? {
        guard currentStep != nil else { return nil }
        let span = blockSpan(containing: currentStepIndex)
        return span.isCircuit ? span.roundCount : nil
    }

    // MARK: - Timing

    /// Begin the session clock. Idempotent: a second call (e.g. the view re-appearing) keeps the
    /// original start, so elapsed time never resets. `startedAt` is persisted (US-K04) so elapsed
    /// time survives a relaunch - a resumed session keeps its already-set origin rather than restarting.
    func start() {
        // Captured before the `startedAt == nil` branch below sets it: a genuine first start enters with
        // no origin, a cold relaunch/resume into an already-started session enters with one.
        let isResumeEntry = startedAt != nil
        let isFirstStart = !hasStarted
        hasStarted = true
        // A session resumed in the middle of a rest opens no countdown below, so the voice names that rest
        // here (US-VC02).
        if isFirstStart, isResting { speakRestStart() }
        if startedAt == nil {
            startedAt = now()
            // US-T10: `session_started` fires once per session, inside the same `startedAt == nil`
            // idempotency that gates the clock start, carrying the requested minutes. The hand-off
            // performs only bounded synchronous acceptance here; first render never waits on
            // analytics storage or delivery.
            emit(.sessionStarted, properties: ["requested_minutes": .int(workout.requestedMinutes)])
            // Persist immediately so even an untouched-but-started session is resumable after a relaunch.
            persist()
        }
        // US-CC01: a rep-based training set counts down hands-free, so its work window auto-starts here
        // - on the first launch and on every idempotent re-entry alike (the view re-appearing, a resume
        // after relaunch). Idempotent via `canStartWorkWindow`, so it is a no-op when a window is
        // already running or the current step is not an auto-advancing set (a hold, a bookend, a rest).
        // On a resume/relaunch re-entry the window still auto-starts, but its `.go` cue is withheld: the
        // user reopening the app must not be dropped straight into a "go" tone (US-CC10).
        startWorkWindow(suppressGoCue: isResumeEntry)
        // US-CC05 / ADR-0010: a hold likewise auto-starts hands-free (never a Start-hold tap), including
        // on a resume, where the leg re-opens idle and begins fresh (US-O03) with its `.go` withheld like
        // the work window's. Idempotent via `canAutoStartHold`.
        autoStartHoldIfNeeded(suppressGoCue: isResumeEntry)
        syncLockedAudio()
    }

    /// Whether this player's `start()` has run. Never persisted: a resumed snapshot carries the session's
    /// `startedAt`, but nothing counts down on this screen until its own start (ADR-0010), so a restored
    /// rest that runs out behind the one-time Trainer choice or the first-run explainer only ends.
    private var hasStarted = false

    /// Elapsed whole seconds from the start to `date`, frozen at `finishedAt` once complete. A pure
    /// function of the injected clock so the view's per-second `TimelineView` reads it cheaply and the
    /// tests can advance time deterministically.
    func elapsed(asOf date: Date) -> Int {
        guard let startedAt else { return 0 }
        let end = finishedAt ?? date
        return max(0, Int(min(date, end).timeIntervalSince(startedAt)))
    }

    // MARK: - Advancing the session

    /// Record the current set as done and advance along the session (US-CC02): inside a training-block
    /// circuit, to the next station in the current round, or - at a round boundary - to the head of the
    /// next round, rotating one set of each exercise per round rather than grinding all of one exercise
    /// first; inside a linear bookend, to the exercise's next set then the next station; and to the
    /// completion state at the very end. A no-op once the session is complete. Unless the session just
    /// finished, this opens a rest period (US-K02) sized to the gap the advance crossed - a short
    /// between-station transition inside a round, or the bounded between-round rest at a round boundary
    /// (US-CC04) - so the next effort is paced.
    func completeSet() {
        guard !isComplete, let step = currentStep else { return }
        // The play head is advancing to a fresh effort, so any user pause is stale (US-CC06).
        clearUserPause()
        // Any prior rest is over the moment the next set is logged (a no-op in the overlay-gated UI,
        // where the complete-set control is hidden during rest).
        endRest()
        // The set is done, so the hold that timed it is too - and the next set starts back on side 1.
        // Already ended (without a second cue) when the hold itself is what completed the set; when the
        // user banked it by hand mid-leg instead, this is what takes the running countdown down, and it
        // fires no cue because coming out early is the user's choice rather than the timer's verdict.
        resetHold()
        // US-CC01: an auto-advancing work window is done the moment the set is logged. A no-op when the
        // set was advanced by the countdown reaching zero (which already tore it down with its cue) or
        // by hand on a movement that carries no window; when **Done** advanced the set early, this is
        // what takes the running window down, firing no cue because coming out early is the user's choice.
        endWorkWindow(fireFeedback: false)
        recordSet(for: step.prescription)
        if let next = nextPosition(fromIndex: currentStepIndex, set: currentSet) {
            moveTo(index: next.index, set: next.set)
            // US-CC10: the rest announces its kind at its start - `.transition` or `.roundRest` - so the
            // user can tell a station change from a round break by ear.
            startRest(seconds: next.gap, cue: next.cue)
            // When the just-completed set opened no rest (a `restSeconds == 0` round rest), the next
            // effort is already on screen, so its work window (US-CC01) or bookend hold leg (US-CC05)
            // starts now; when a rest did open, it instead starts as the rest ends
            // (`completeRestIfElapsed`/`skipRest`). Both idempotent no-ops off their own path.
            if !isResting { startWorkWindow(); autoStartHoldIfNeeded() }
        } else {
            // No rest after the final set of the session - the session is over, not paced.
            finish()
        }
        persist()
    }

    /// Skip the current exercise, marking it skipped for the eventual log, and advance to the next
    /// playable position. A skip means the user is abandoning the exercise entirely, so any sets
    /// already recorded for it are discarded - a skipped exercise never carries completed sets in
    /// `loggedExercises()`. Inside a training-block circuit the skip removes the exercise from **every
    /// remaining round** (the rotation passes over a skipped station, US-CC02/US-CC07), so it stays
    /// not-done in aggregate and the rest of the block still completes its rounds. A no-op once complete.
    /// (Swapping to a peer instead is US-K03; this is the plain "move past it" path. A swap likewise holds
    /// across every remaining round and keeps the block uniform - see `swapCurrentExercise()`, US-CC07.)
    func skipExercise() {
        guard !isComplete, let step = currentStep else { return }
        // Skipping moves on immediately, so any user pause is stale (US-CC06).
        clearUserPause()
        // Skipping moves on immediately, so any rest, hold, or work window in force is dropped without
        // firing a cue.
        endRest()
        resetHold()
        endWorkWindow(fireFeedback: false)
        completedSets.removeValue(forKey: step.id)
        skippedStepIDs.insert(step.id)
        // Marked skipped *before* computing the advance, so the rotation passes over this station in
        // this and every later round rather than returning to it. The gap is ignored: a skip opens no
        // rest, so the next set shows immediately.
        if let next = nextPosition(fromIndex: currentStepIndex, set: currentSet) {
            moveTo(index: next.index, set: next.set)
            // The next exercise shows immediately (a skip opens no rest), so start its work window when
            // it is a rep-based training set (US-CC01), or its hold leg when it is a bookend stretch
            // (US-CC05). Both idempotent no-ops off their own path.
            startWorkWindow()
            autoStartHoldIfNeeded()
        } else {
            finish()
        }
        persist()
    }

    /// Build the per-exercise log rows for the eventual `WorkoutLog` (US-L01) from what was actually
    /// tracked - the completed sets and skip flags - carrying pillar/pattern inline so staleness can
    /// be computed without re-resolving the exercise, and the station's role and earned level (US-TD02)
    /// so Padding and Practice never advance progression.
    func loggedExercises() -> [LoggedExercise] {
        steps.map { step in
            let exercise = step.prescription.exercise
            return LoggedExercise(
                id: UUID(),
                exerciseId: exercise.id,
                pillar: exercise.pillar,
                movementPattern: exercise.movementPattern,
                completedSets: completedSets[step.id] ?? [],
                skipped: skippedStepIDs.contains(step.id),
                role: step.prescription.role,
                earnedReps: step.prescription.earnedReps,
                earnedDurationSeconds: step.prescription.earnedDurationSeconds
            )
        }
    }

    // MARK: - Completion (US-L01)

    /// The template-based post-session summary shown on the completion screen: what the user did and
    /// the muscle/mobility coverage the session produced. `nil` until the session is complete. Pure
    /// over the completed state (elapsed time freezes at `finishedAt`), so it is stable across renders.
    var summary: SessionSummary? {
        guard isComplete else { return nil }
        return SessionSummary.from(loggedExercises: loggedExercises(), durationMinutes: completedDurationMinutes())
    }

    /// The durable `WorkoutLog` for the finished session (US-L01): what was requested vs. actually
    /// completed, the shape/focus/return flags copied straight off the played `Workout` (never
    /// re-derived), the per-exercise completed/skipped rows, and any perceived-difficulty rating
    /// (US-L02). `nil` unless the session is complete. This is the same record - stable id - that both
    /// the initial completion write and a later rating update target.
    func completionLog() -> WorkoutLog? { completedLog }

    /// Build the durable log once, at the `finish()` transition. The id is generated here (not per
    /// call) so a rating given afterward re-saves this exact record rather than a second, un-linked log.
    private func buildCompletionLog() -> WorkoutLog {
        WorkoutLog(
            id: UUID(),
            workoutId: workout.id,
            completedAt: finishedAt ?? now(),
            requestedMinutes: workout.requestedMinutes,
            durationMinutes: completedDurationMinutes(),
            wasReturn: workout.wasReturn,
            shape: workout.shape,
            focusPillar: workout.focusPillar,
            perceivedDifficulty: perceivedDifficulty,
            exercises: loggedExercises()
        )
    }

    /// Whole minutes actually exercised, wall-clock from start to finish, floored at 1 so a genuinely
    /// completed session always records a positive duration and capped at the session's
    /// `requestedMinutes`. This is the completed - not requested - duration Default Duration learning
    /// (US-F04) and the Consistency Score (US-H01) read.
    ///
    /// The session clock intentionally keeps running as wall-clock time while backgrounded (US-K01/K04),
    /// and mid-session backgrounding is a supported flow, so an unbounded value would let a long
    /// background stretch inflate the logged duration - which would drift Default Duration learning's
    /// EWMA (US-F04) and `totalMinutesExercised` upward. The session was fit to ±1 min of
    /// `requestedMinutes`, so a completed session cannot meaningfully have taken longer than that; the
    /// cap bounds backgrounding inflation while a bail-early stays under the cap.
    private func completedDurationMinutes() -> Int {
        let end = finishedAt ?? now()
        let raw = Int((Double(elapsed(asOf: end)) / 60.0).rounded())
        return max(1, min(raw, workout.requestedMinutes))
    }

    /// Fire the completion recording once, at the `finish()` transition (US-L01). Fire-and-forget and
    /// best-effort: the UI renders the celebration immediately and never awaits the write; a nil
    /// service/user (previews) records nothing. Chained behind any prior write so it lands in order.
    private func recordCompletion() {
        guard let completionService, let user, let log = completedLog else { return }
        let previous = completionTask
        completionTask = Task {
            _ = await previous?.value
            try? await completionService.recordCompletedSession(log, user: user, recentLogs: recentLogs)
        }
    }

    /// Record the user's perceived-difficulty rating for the finished session (US-L02) and persist it
    /// onto the already-written log so tomorrow's session adjusts to it via the Asymmetric Ramp
    /// (US-E05). Optional and non-blocking: it only applies once the session is complete, re-tapping a
    /// different rating simply overwrites the last, and skipping it entirely leaves the session unrated.
    /// The persist is fire-and-forget and chained *behind* the initial completion write (they target the
    /// same log id), so the rating's re-save can never be clobbered by an initial write still in flight.
    func rate(_ difficulty: PerceivedDifficulty) {
        guard isComplete else { return }
        perceivedDifficulty = difficulty
        completedLog?.perceivedDifficulty = difficulty
        // The "couldn't finish" marks belong to a "too hard" rating only (ADR-0011): rating it records an
        // answer on every listed move, and changing the rating away from it clears them, so a log never
        // carries marks its rating does not explain.
        if difficulty != .tooHard { couldNotFinishExerciseIds = [] }
        applyCouldNotFinishMarks()
        recordRating(difficulty)
    }

    // MARK: - "Couldn't finish" follow-up (ADR-0011)

    /// One move the completion screen offers after a "too hard" rating, for the user to mark as not
    /// finished.
    struct FinishCheckMove: Identifiable, Equatable {
        /// The catalog exercise id, which is what the mark is stored against.
        let id: String
        let displayName: String
        /// Whether the move is served a Fixed Target (ADR-0022): a mark holds its number rather than easing
        /// it off, and only keeps this session from counting toward moving up.
        var holdsItsTarget = false
    }

    /// The exercise ids the user marked "couldn't finish" on the completion screen. Only meaningful
    /// under a "too hard" rating; cleared when the rating changes away from it.
    private(set) var couldNotFinishExerciseIds: Set<String> = []

    /// The moves the "too hard" follow-up lists (ADR-0011): the session's strength and primal training
    /// moves the user actually worked (performed, not skipped), in session order. Warm-up and cooldown
    /// stretches are not listed - they never step back or advance. Empty until the session is complete.
    var finishCheckMoves: [FinishCheckMove] {
        guard isComplete else { return [] }
        var seen: Set<String> = []
        return steps.compactMap { step in
            let exercise = step.prescription.exercise
            guard
                Self.autoAdvancingCategories.contains(step.blockCategory),
                !skippedStepIDs.contains(step.id),
                !(completedSets[step.id] ?? []).isEmpty,
                seen.insert(exercise.id).inserted
            else { return nil }
            return FinishCheckMove(id: exercise.id, displayName: exercise.displayName, holdsItsTarget: exercise.fixedTarget != nil)
        }
    }

    /// Whether the completion screen should ask which moves the user could not finish: they rated the
    /// session "too hard" and it worked at least one training move.
    var asksWhichMovesWereNotFinished: Bool {
        isComplete && perceivedDifficulty == .tooHard && !finishCheckMoves.isEmpty
    }

    /// Mark or unmark one listed move as "couldn't finish" and persist the marks onto the
    /// already-written log (ADR-0011). A marked move steps back next session and its sets never count
    /// toward advancement; with none marked, "too hard" steps every move back as it always has and the
    /// session counts toward no move's advancement. A no-op
    /// unless the follow-up is showing and `exerciseId` is one of its moves. The persist rides the same
    /// fire-and-forget, chained re-save as the rating, so it can never be clobbered by an earlier write.
    func toggleCouldNotFinish(_ exerciseId: String) {
        guard asksWhichMovesWereNotFinished, finishCheckMoves.contains(where: { $0.id == exerciseId }) else { return }
        if couldNotFinishExerciseIds.contains(exerciseId) {
            couldNotFinishExerciseIds.remove(exerciseId)
        } else {
            couldNotFinishExerciseIds.insert(exerciseId)
        }
        applyCouldNotFinishMarks()
        recordRating(.tooHard)
    }

    /// Copy the current marks onto the durable log's per-move rows: while the follow-up is showing,
    /// `true` on a marked move and `false` on every other move it lists, so "nothing tapped" is recorded
    /// rather than read as a log the follow-up never reached; `nil` on every move it does not list, and on
    /// every move once the rating is no longer "too hard".
    private func applyCouldNotFinishMarks() {
        guard var log = completedLog else { return }
        let listed = asksWhichMovesWereNotFinished ? Set(finishCheckMoves.map(\.id)) : []
        for index in log.exercises.indices {
            let id = log.exercises[index].exerciseId
            log.exercises[index].couldNotFinish = listed.contains(id) ? couldNotFinishExerciseIds.contains(id) : nil
        }
        completedLog = log
    }

    private func recordRating(_ difficulty: PerceivedDifficulty) {
        // Only meaningful when the completion was actually recorded (a log was written). Without a
        // service/user (previews), the rating is kept in memory for the UI but persists nothing. The
        // re-save carries the whole log, so the "couldn't finish" marks (ADR-0011) land with it.
        guard let completionService, user != nil, let log = completedLog else { return }
        let previous = completionTask
        completionTask = Task {
            _ = await previous?.value
            try? await completionService.recordPerceivedDifficulty(difficulty, forLog: log)
        }
    }

    /// Evaluate the earned phase now that the completion screen has closed (ADR-0011): chained behind
    /// the completion write and every rating re-save, so the evaluation reads the session's final rating
    /// and "couldn't finish" marks. Fire-and-forget like the writes it follows; a session whose
    /// completion screen never closes is evaluated at the next completion or app open instead.
    private func recordEarnedPhase() {
        guard let completionService, user != nil, completedLog != nil else { return }
        let previous = completionTask
        completionTask = Task {
            _ = await previous?.value
            try? await completionService.recordEarnedPhase()
        }
    }

    // MARK: - Swap (US-K03)

    /// Whether the current exercise can be swapped: an engine and user are wired and there is an
    /// exercise on screen. The UI hides the swap control when this is false (e.g. in previews with no
    /// engine, or on the completion state).
    var canSwap: Bool {
        swapEngine != nil && user != nil && currentStep != nil
    }

    /// Swap the current exercise for a deterministic same-pillar/pattern peer (US-K03), so one
    /// movement the user can't or won't do never derails the session. Runs the engine's swap step
    /// (US-C08), which substitutes within the same pillar, pattern, difficulty band, and time budget
    /// and never duplicates a movement already in the session (including one already swapped in this
    /// session - the request is built from the *current* lineup, not the original).
    ///
    /// On `.substituted` the current slot is replaced in place: the substitute carries a fresh
    /// capacity-relative target, the original slot's rest, and the set count the engine sized it at (the
    /// slot's own unless that would push the session out of its time budget). The set counter resets to
    /// 1 - which is also what keeps a substitute with *fewer* sets than the slot the user is part-way
    /// through from stranding them past its end - and any sets already recorded for the replaced movement
    /// are discarded (the exercise is being abandoned, mirroring a skip). On `.noAlternative` the original slot stays and
    /// `noSwapAlternative` flips so the UI shows an honest "no alternative" state. A no-op once the
    /// session is complete, while a swap is already in flight, or when swap is unavailable.
    func swapCurrentExercise() async {
        guard canSwap, !isSwapping, let engine = swapEngine, let user, let step = currentStep else { return }
        isSwapping = true
        noSwapAlternative = false
        // A swap reshapes the slot and ends the running countdown, so any user pause is stale (US-CC06):
        // whether the swap substitutes or comes back `.noAlternative`, a fresh countdown re-arms un-paused.
        clearUserPause()
        spokenCoach?.stop()
        defer {
            isSwapping = false
            settledSwapCount += 1
        }

        // A swap reshapes the slot, so any lingering rest, running hold, or running work window ends
        // without firing a completion cue. The *side* is deliberately not cleared here: a swap that
        // comes back `.noAlternative` leaves the original movement in place, and sending a user who has
        // already held one side back to side 1 of the movement they kept would cost them that side for
        // nothing. It is cleared below, on the substitution that actually makes it meaningless.
        endRest()
        endHold(fireFeedback: false)
        endWorkWindow(fireFeedback: false)

        let outcome: SwapOutcome
        do {
            outcome = try await engine.swapExercise(
                step.prescription,
                in: snapshotForSwap(),
                user: user,
                recentLogs: recentLogs,
                sessionPolicy: sessionPolicy
            )
        } catch {
            // An unexpected engine failure leaves the original slot untouched; the user can retry.
            return
        }

        // If the user advanced off this exercise or finished the session during the await (Complete set
        // / Skip stay tappable, and finishing the final exercise leaves currentStepIndex unchanged), the
        // swap result is stale - discard it entirely rather than relocating it, so it can never reset
        // another exercise's set counter, resurrect an already-passed slot, or overwrite the completed
        // final exercise after the session ended.
        guard !isComplete, steps.indices.contains(currentStepIndex), steps[currentStepIndex].id == step.id else { return }

        switch outcome {
        case .substituted(let substitute):
            let previous = steps[currentStepIndex]
            completedSets.removeValue(forKey: previous.id)
            skippedStepIDs.remove(previous.id)
            steps[currentStepIndex] = Step(
                id: substitute.id,
                blockTitle: previous.blockTitle,
                blockCategory: previous.blockCategory,
                prescription: substitute,
                position: previous.position,
                total: previous.total
            )
            // A circuit swap keeps the CURRENT round rather than restarting at round 1 (US-CC07): the
            // engine holds the block's uniform round count, so the substitute has >= currentSet sets and
            // the round is preserved, which stops the rotation from re-offering (and double-counting)
            // already-completed peer stations from round 1. Because the player keeps one Step per station
            // (rounds are the re-visited set counter), replacing this slot already carries the substitute
            // through every remaining round, and it keeps the block's uniform prescribed round count, so
            // the circuit stays even (US-CC03). The substitute is an honest late entrant (US-CC07 Option
            // A): it plays - and logs - only the rounds it is actually in the session for (currentSet...M),
            // never a fabricated earlier round, so it may finish one or more rounds short of its peers.
            // Those pre-swap rounds were performed as the movement being replaced and are discarded with
            // it below, mirroring a skip, keeping the log faithful to what the user actually did. The min
            // still clamps a genuinely-fewer-set substitute so the user is never stranded past its end.
            currentSet = max(1, min(currentSet, substitute.sets))
            // A different movement means a different set of legs: the side the user was owed on the
            // movement they just replaced does not carry over to the one that replaced it - and
            // neither does any leg started while the swap was in flight, which would otherwise run
            // its countdown out against the substitute and record a set that was never performed.
            resetHold()
            // The lineup changed - persist so a resume after a swap restores the substitute, not the
            // movement the user replaced.
            persist()
        case .noAlternative:
            noSwapAlternative = true
        }
    }

    /// A snapshot of the session as it stands now - every current step's prescription, regrouped into
    /// the blocks the steps came from - so the swap step's duplicate check sees the exercises actually
    /// in play (including earlier swaps) rather than the original lineup, and still sees which *block*
    /// the slot being replaced belongs to. The block matters: `ExerciseSwap` may move a set count to
    /// keep a substitute inside the slot's time budget, and only on the blocks the assembler itself
    /// would adjust - never the warm-up or the cooldown. Steps are already in block order, so
    /// consecutive steps sharing a block fold back into one; the shape metadata is carried through
    /// unchanged.
    private func snapshotForSwap() -> Workout {
        var blocks: [WorkoutBlock] = []
        for step in steps {
            if let last = blocks.last, last.title == step.blockTitle, last.category == step.blockCategory {
                blocks[blocks.count - 1] = WorkoutBlock(
                    id: last.id,
                    title: last.title,
                    category: last.category,
                    exercises: last.exercises + [step.prescription]
                )
            } else {
                blocks.append(
                    WorkoutBlock(
                        id: UUID(),
                        title: step.blockTitle,
                        category: step.blockCategory,
                        exercises: [step.prescription]
                    )
                )
            }
        }
        return Workout(
            id: workout.id,
            createdAt: workout.createdAt,
            shape: workout.shape,
            focusPillar: workout.focusPillar,
            requestedMinutes: workout.requestedMinutes,
            wasReturn: workout.wasReturn,
            blocks: blocks
        )
    }

    // MARK: - Rest timer (US-K02)

    /// Whether the active rest is paused (the app is backgrounded). Distinct from `isResting`, which
    /// stays true across a pause so the overlay remains up.
    var isRestPaused: Bool { rest?.isPaused ?? false }

    /// Seconds left on the running rest, counted down from `restTotalSeconds` to zero, as of `date`.
    /// Zero when no rest is active; while paused it holds the captured remaining value. Pure over the
    /// clock so the view's per-second timeline reads it cheaply and tests advance time deterministically.
    func restRemaining(asOf date: Date) -> Int { rest?.remaining(asOf: date) ?? 0 }

    /// Begin a rest period of `seconds`, scheduled against the injected clock. A non-positive rest
    /// (a prescription with no configured rest) opens no overlay, so the next set shows immediately.
    /// `context` marks a `.switchSides` beat (US-CC05) so the overlay names it and it fires no cue at
    /// its end; it defaults to a plain `.rest` so every existing caller is unchanged.
    ///
    /// `cue` (US-CC10) fires at the rest's **start** so the user can tell by ear which gap they are in -
    /// `.transition` for the short between-station beat, `.roundRest` for the between-round break -
    /// without watching the clock. `nil` (the default, and always for a `.switchSides` beat) fires none.
    ///
    /// No rest opens longer than `SessionAssembly.maxRestSeconds` (two minutes: the beginner round rest a
    /// 45 or 60 minute session saved before the 30-minute cap still carries, ADR-0013); the user can
    /// still ask for more with **+15s**.
    func startRest(seconds: Int, context: RestContext = .rest, cue: SessionCue? = nil) {
        let seconds = min(seconds, SessionAssembly.maxRestSeconds)
        guard seconds > 0 else { return }
        rest = Countdown(seconds: seconds, from: now())
        restContext = context
        restCue = cue
        if let cue { fireCue(cue) }
        speakRestStart()
    }

    /// End the rest and fire the completion cue exactly once, but only if the running rest has reached
    /// zero. Idempotent and safe to call every tick from the view's timeline (a paused or unfinished
    /// rest is left untouched), so the auto-advance and haptic fire once at the right instant.
    func completeRestIfElapsed(asOf date: Date) {
        guard isStillRunning(asOf: date) else { return }
        speakCountdown(rest, isEffort: false, asOf: date)
        guard rest?.hasElapsed(asOf: date) == true else { return }
        // The rest itself fires no cue at its end (US-CC10): the boundary-crossing cue belongs to what
        // comes next - the `.go` a revealed work window fires as it auto-starts below - so a rest ending
        // never doubles up with the go tone. (The rest already announced itself at its *start*, as a
        // `.transition` or `.roundRest` tone.)
        endRest()
        // The rest is over and the next effort is revealed - auto-start its work window when it is a
        // rep-based training set (US-CC01), or its hold leg when it is a timed movement, including
        // side 2 as a switch-sides beat ends (US-CC05, ADR-0010). Both are idempotent no-ops off their
        // own path.
        startWorkWindow()
        autoStartHoldIfNeeded()
        persist()
    }

    /// Skip the remaining rest and reveal the next set immediately, without firing the completion cue
    /// (the user chose to move on). A no-op when no rest is active.
    func skipRest() {
        guard isResting else { return }
        // Skipping the rest reveals the next effort, so any user pause is stale (US-CC06).
        clearUserPause()
        endRest()
        // Skipping the rest reveals the next effort immediately, so start its work window when it
        // auto-advances (US-CC01), or its hold leg when it is a bookend stretch - including side 2 when
        // the skipped rest was a switch-sides beat (US-CC05). Both idempotent.
        startWorkWindow()
        autoStartHoldIfNeeded()
        persist()
    }

    /// Add `seconds` to the running rest, extending both the deadline (or the paused remainder) and
    /// the total the progress ring measures against. A no-op when no rest is active.
    func extendRest(by seconds: Int = ActiveSessionViewModel.restExtension) {
        guard isResting, seconds > 0 else { return }
        rest?.extend(by: seconds)
        spokenCoach?.timeAdded(at: now())
        persist()
    }

    /// Pause the running rest (the app is backgrounding), capturing the remaining seconds so the
    /// countdown freezes instead of blowing past while the user is away. A no-op if not running.
    /// The paused remainder is persisted, so a rest that was mid-countdown when the app was killed
    /// resumes from exactly where it stopped after a relaunch (US-K04).
    func pauseRest(asOf date: Date) {
        guard isResting, !isRestPaused else { return }
        rest?.pause(asOf: date)
        persist()
    }

    /// Resume a paused rest (the app is foregrounding again), rescheduling the deadline from the
    /// captured remainder. A no-op if not currently paused.
    func resumeRest(asOf date: Date) {
        guard isRestPaused else { return }
        rest?.resume(asOf: date)
        persist()
    }

    private func endRest() {
        guard isResting else { return }
        rest = nil
        restContext = .rest
        restCue = nil
    }

    // MARK: - Hold timer (US-O03)

    /// The hold prescribed for one side of the current exercise, or `nil` when the current step is not
    /// a timed movement (rep-based, complete, or a hold carrying no usable duration). This is what
    /// gates the whole Hold Timer: a `nil` here means the player shows the unchanged manual set tracker.
    var holdSecondsPerSide: Int? {
        guard let step = currentStep,
              step.prescription.exercise.isHold,
              let seconds = step.prescription.durationSeconds,
              seconds > 0
        else { return nil }
        return seconds
    }

    /// How many legs one set of the current exercise is - one per side, so two for a per-side movement.
    /// Read through `Exercise.sidesPerSet`, the same field the engine's timing model charges against,
    /// so the timer cannot ask for less work than the session was planned around.
    var holdSidesPerSet: Int { currentStep?.prescription.exercise.sidesPerSet ?? 1 }

    /// Whether the current step is a **warm-up / cooldown bookend** timed hold, as opposed to a timed
    /// strength / primal *training* hold. Both auto-start hands-free and flow their per-side legs
    /// through a "Switch sides" beat (US-CC05, ADR-0010); the distinction survives for the copy and the
    /// tests that tell the two apart. It is the block category, matching the work-window gate: a
    /// training block is `.strength`/`.primal`, and everything else (`.warmup`/`.cooldown`) is a bookend.
    var currentStepIsBookendHold: Bool {
        guard let step = currentStep, holdSecondsPerSide != nil else { return false }
        return !Self.autoAdvancingCategories.contains(step.blockCategory)
    }

    /// Whether a hold leg should auto-start right now (US-CC05, ADR-0010): the session has started, a
    /// timed movement is on screen and nothing (rest, running hold, swap, completion) is in the way. The
    /// hold analogue of `canStartWorkWindow` - the idempotency guard that makes `autoStartHoldIfNeeded()`
    /// safe to call after any transition that could reveal a hold. Before this player's `start()` nothing
    /// counts down, a resumed session included, which is what lets the Trainer choice and the first-run
    /// explainer sit over a session that has not begun on this screen.
    var canAutoStartHold: Bool { hasStarted && canStartHold }

    /// Auto-start the current hold leg hands-free (US-CC05 for bookends, ADR-0010 for training holds),
    /// the mirror of `startWorkWindow()`: driven from every transition that reveals a hold (`start()`,
    /// a rest / switch-sides beat ending, a set/side advance with no rest, a skip, a settled swap), so no
    /// session ever needs a Start-hold tap. Idempotent via `canAutoStartHold`, so repeated calls are
    /// safe no-ops. A user who deliberately taps **Stop hold** is *not* re-armed here (nothing
    /// re-triggers it), so stopping stays a real escape - the Start-hold control is the way back.
    ///
    /// A strength / primal **training** hold starting is the `.go` state, exactly as a rep-based work
    /// window's is (US-CC10), so its first leg fires `.go`; `suppressGoCue` withholds that tone on a
    /// resume re-entry as `startWorkWindow(suppressGoCue:)` does. A bookend hold and side 2 of a
    /// per-side hold (which follows the silent "Switch sides" beat) stay silent, and each leg still
    /// lands exactly one `.done`.
    func autoStartHoldIfNeeded(suppressGoCue: Bool = false) {
        guard canAutoStartHold else { return }
        startHold()
        if !suppressGoCue, !currentStepIsBookendHold, holdSide == 1 { fireCue(.go) }
    }

    /// Whether the user can start a hold leg right now: there is a timed exercise on screen and no
    /// rest, hold, swap, or completion in the way. A swap in flight is what the movement on screen is
    /// about to stop being, so a leg started against it would be timing a prescription the user is
    /// already replacing.
    var canStartHold: Bool {
        !isComplete && !isResting && !isHolding && !isSwapping && holdSecondsPerSide != nil
    }

    /// Whether the running hold is paused (the app is backgrounded). Distinct from `isHolding`, which
    /// stays true across a pause so the countdown stays on screen.
    var isHoldPaused: Bool { hold?.isPaused ?? false }

    /// Seconds left on the running hold leg, counted down from `holdTotalSeconds` to zero, as of
    /// `date`. Zero when no leg is running; while paused it holds the captured remainder. Pure over
    /// the injected clock, so the view's ticker reads it cheaply and tests drive it without real time.
    func holdRemaining(asOf date: Date) -> Int { hold?.remaining(asOf: date) ?? 0 }

    /// Begin the current side's hold, scheduled against the injected clock. A no-op when a hold cannot
    /// start (rep-based exercise, rest in force, one already running).
    func startHold() {
        guard canStartHold, let seconds = holdSecondsPerSide else { return }
        hold = Countdown(seconds: seconds, from: now())
        speakEffortStart()
    }

    /// End the hold leg at zero, firing the completion cue exactly once. On the last side that also
    /// records the set and opens the rest (US-K02), so a timed exercise advances without the user
    /// touching the screen; on an earlier side it opens the brief "Switch sides" beat, the user's time to
    /// change position, and the next side starts on its own as the beat ends. Idempotent and safe to
    /// call every tick from the view's ticker (a paused or unfinished leg is left untouched), so the cue fires once at the right instant
    /// and never per-tick.
    func completeHoldIfElapsed(asOf date: Date) {
        guard isStillRunning(asOf: date) else { return }
        speakCountdown(hold, isEffort: true, asOf: date)
        guard hold?.hasElapsed(asOf: date) == true else { return }
        let sides = holdSidesPerSet
        let finishedSide = holdSide
        endHold(fireFeedback: true)
        if finishedSide < sides {
            holdSide = finishedSide + 1
            // US-CC05 / ADR-0010: a per-side hold flows hands-free - a brief "Switch sides" beat, then
            // side 2 auto-starts as the beat ends (`completeRestIfElapsed` / `skipRest`).
            startRest(seconds: SessionAssembly.switchSidesSeconds, context: .switchSides)
            persist()
        } else {
            // Records the set and starts the rest; `completeSet` resets the side back to 1 for the next.
            completeSet()
        }
    }

    /// Abandon the running hold leg without recording anything and without firing the cue - the user
    /// stopped early. The side is kept, so they can re-start the same leg. A no-op when none is running.
    func cancelHold() {
        guard isHolding else { return }
        // Stopping the hold ends the only countdown a user pause could be freezing, so the pause is
        // stale (US-CC06) - the step returns to its idle Start-hold state with nothing left to resume.
        clearUserPause()
        endHold(fireFeedback: false)
        spokenCoach?.stop()
    }

    /// Pause the running hold while the app is away, so the countdown freezes rather than blowing past
    /// and its cue cannot fire at a screen nobody is looking at. A no-op if not running.
    ///
    /// This is an in-session pause only: a leg is never written to disk, so it does not survive the
    /// player being torn down (see `init(state:)`). What it covers is the interruption the user is still
    /// present for - a notification banner, Control Centre, a glance at another app - after which they
    /// come back to the same leg with the same time left.
    func pauseHold(asOf date: Date) {
        guard isHolding, !isHoldPaused else { return }
        hold?.pause(asOf: date)
    }

    /// Resume a paused hold (the app is foregrounding again), rescheduling from the captured remainder.
    /// A no-op if not currently paused.
    func resumeHold(asOf date: Date) {
        guard isHoldPaused else { return }
        hold?.resume(asOf: date)
    }

    private func endHold(fireFeedback: Bool) {
        guard isHolding else { return }
        hold = nil
        // The `.done` cue is the timer's verdict that a hold leg finished (US-CC10); it is withheld
        // (`fireFeedback: false`) when the leg is torn down by the user's own choice - a Stop-hold, a
        // skip, a swap, or a set banked by hand - which is never a completion.
        if fireFeedback { fireCue(.done) }
    }

    /// Clear the hold entirely - the running leg *and* the side the user is part-way through. This is
    /// what every move off the current set does (completing it, skipping the exercise, swapping it),
    /// so a fresh set always opens on side 1.
    private func resetHold() {
        endHold(fireFeedback: false)
        holdSide = 1
    }

    // MARK: - Work window (US-CC01)

    /// The auto-advancing work window counting down for the current rep-based training set, or `nil`
    /// when none is running. It runs on the same `Countdown` as the rest and hold timers, so pause and
    /// resume mean the same thing on all three and backgrounding freezes it identically. Deliberately
    /// *not* persisted (like the US-O03 hold leg): a rep-based set has nothing to carry across a
    /// teardown, so a resumed session simply re-opens the set and `start()` auto-starts a fresh window.
    private var workWindow: Countdown?

    /// The training-block categories whose sets play as a circuit (US-CC01/US-CC02): the strength block
    /// and the dedicated primal block a session saved before Training Days may carry. This is the gate `currentStepIsBookendHold` draws:
    /// everything outside these categories is a warm-up / cooldown bookend. Kept aligned with
    /// `SessionAssembly.isCircuit`, the engine's own circuit/linear split.
    private static let autoAdvancingCategories: Set<ExerciseCategory> = [.strength, .primal]

    /// Whether the current step is a rep-based set that auto-advances on a countdown window - a training
    /// set (US-CC01) and, since ADR-0010, a rep-based warm-up / cooldown move too, so no set in a session
    /// ever needs a "Complete set" tap. A timed movement keeps the Hold Timer instead
    /// (`holdSecondsPerSide != nil`), which auto-starts hands-free too. `false` once the session is
    /// complete.
    var currentStepAutoAdvances: Bool {
        currentStep != nil && holdSecondsPerSide == nil
    }

    /// The runtime work-window seconds for the current rep-based training set - **exactly** the per-set
    /// value the engine budgeted the set at (`SessionAssembly.workSecondsPerSet(of:)`), so the on-screen
    /// countdown is the same single source of truth as the plan (US-CC08) and can never be roomier or
    /// tighter than the minutes the fit landed. That value includes any stretch the timing fit gave the
    /// set (ADR-0010): the user finishes the reps and rests until the window ends. `nil` when the
    /// current step is not an auto-advancing set.
    var workWindowSecondsPerSet: Int? {
        guard currentStepAutoAdvances, let step = currentStep else { return nil }
        let seconds = SessionAssembly.workSecondsPerSet(of: step.prescription)
        return seconds > 0 ? seconds : nil
    }

    /// True while an auto-advancing work window is counting down - running or paused. The player shows
    /// the countdown ring in place of the demo while this holds.
    var isRunningWorkWindow: Bool { workWindow != nil }

    /// The full length of the running work window in seconds - the denominator for its countdown ring.
    /// Zero between windows.
    var workWindowTotalSeconds: Int { workWindow?.total ?? 0 }

    /// Whether a work window can start right now: the session has started, an auto-advancing set is on
    /// screen and no rest, hold, running window, swap, or completion is in the way. This makes
    /// `startWorkWindow()` idempotent and safe to call after any transition that could reveal a new set -
    /// including the countdown view's own appearance, which must not start a window under the Trainer
    /// choice or the first-run explainer before this player's `start()`, a resumed session included
    /// (ADR-0010).
    var canStartWorkWindow: Bool {
        hasStarted && !isComplete && !isResting && !isHolding && !isSwapping && !isRunningWorkWindow
            && workWindowSecondsPerSet != nil
    }

    /// Whether the running work window is paused (the app is backgrounded). Distinct from
    /// `isRunningWorkWindow`, which stays true across a pause so the countdown stays on screen.
    var isWorkWindowPaused: Bool { workWindow?.isPaused ?? false }

    /// Seconds left on the running work window as of `date`, counted down from `workWindowTotalSeconds`
    /// to zero. Zero when none is running; while paused it holds the captured remainder. Pure over the
    /// injected clock, so the view's ticker reads it cheaply and tests drive it without real time.
    func workWindowRemaining(asOf date: Date) -> Int { workWindow?.remaining(asOf: date) ?? 0 }

    /// Start the current rep-based training set's auto-advancing work window, scheduled against the
    /// injected clock (US-CC01). Like a hold (`autoStartHoldIfNeeded`), a rep-based set counts down
    /// hands-free, so this is driven automatically from every transition that reveals such a set
    /// (`start()`, the rest ending, a set/exercise advance with no rest). Idempotent via
    /// `canStartWorkWindow`, so repeated calls (the view re-appearing, a resume) are safe no-ops.
    ///
    /// `suppressGoCue` withholds only the `.go` tone on this one call while the window still auto-starts:
    /// a resume/relaunch re-entry re-opens the window fresh (it is never persisted), but reopening the app
    /// is not a state change and must not sound like one (US-CC10), so `start()` passes `true` on a resume.
    /// Every in-session-transition caller leaves it defaulted, so `.go` still fires on a genuine first
    /// start and on every rest-ending / no-rest advance.
    func startWorkWindow(suppressGoCue: Bool = false) {
        guard canStartWorkWindow, let seconds = workWindowSecondsPerSet else { return }
        workWindow = Countdown(seconds: seconds, from: now())
        // US-CC10: a work window starting is the `.go` state - "begin the reps now" - the one cue that
        // fires however the window was reached (session start, a rest ending, a no-rest advance). The
        // guard makes this fire exactly once per window, never on an idempotent re-entry.
        didFireHalfway = false
        if !suppressGoCue { fireCue(.go) }
        speakEffortStart()
    }

    /// True once the current work window has fired its `.halfway` cue, so the midpoint tone fires exactly
    /// once per window. Reset whenever a window opens or closes.
    private var didFireHalfway = false

    /// Fire the optional `.halfway` cue once, when the running work window crosses its midpoint (US-CC10).
    /// Idempotent and safe to call every tick from the view's ticker: it is a no-op before the midpoint,
    /// after it has already fired, on a paused window (whose remaining is frozen), and on any window too
    /// short to have a meaningful midpoint. Windows one second long have no distinct midpoint tone.
    func fireWorkWindowHalfwayIfReached(asOf date: Date) {
        guard isStillRunning(asOf: date) else { return }
        guard isRunningWorkWindow, !isWorkWindowPaused, !didFireHalfway else { return }
        let total = workWindowTotalSeconds
        let remaining = workWindowRemaining(asOf: date)
        // Fire at or past the exact midpoint while work remains: `2 * remaining <= total` is the midpoint
        // for an even total and the first tick past it for an odd one; `remaining > 0` keeps it from
        // colliding with the `.done` cue at zero.
        guard total >= 2, remaining > 0, 2 * remaining <= total else { return }
        didFireHalfway = true
        fireCue(.halfway)
    }

    /// At zero the work window records the set completed - identical to a tapped completion, prescribed
    /// reps as performed (US-CC09) - and auto-advances into the rest / next set with no tap (US-CC01),
    /// firing the completion cue exactly once. Idempotent and safe to call every tick from the view's
    /// ticker (a paused or unfinished window is left untouched), so the cue fires once at the right
    /// instant and never per tick, and never for a set nobody performed.
    func completeWorkWindowIfElapsed(asOf date: Date) {
        guard isStillRunning(asOf: date) else { return }
        speakCountdown(workWindow, isEffort: true, asOf: date)
        guard workWindow?.hasElapsed(asOf: date) == true else { return }
        // End with the cue (the timer's verdict), then record + advance through the shared path.
        endWorkWindow(fireFeedback: true)
        completeSet()
    }

    /// End the current work window early and advance immediately - the **Done** control (US-CC01).
    /// Being caught mid-rep at zero carries no penalty and no "did you finish?" prompt: Done records the
    /// set completed exactly as the countdown would (US-CC09), it just fires no completion cue, because
    /// coming out early is the user's own choice rather than the timer's verdict. A no-op unless an
    /// auto-advancing set is on screen. (`completeSet()` tears the running window down without a cue.)
    func finishWorkWindowEarly() {
        guard !isComplete, currentStepAutoAdvances else { return }
        completeSet()
    }

    /// Pause the running work window while the app is away, so the countdown freezes rather than blowing
    /// past and its cue cannot fire at a screen the user is not looking at. A no-op if not running. An
    /// in-session pause only: a window is never written to disk, so a resumed session auto-starts fresh.
    func pauseWorkWindow(asOf date: Date) {
        guard isRunningWorkWindow, !isWorkWindowPaused else { return }
        workWindow?.pause(asOf: date)
    }

    /// Resume a paused work window (the app is foregrounding again), rescheduling from the captured
    /// remainder. A no-op if not currently paused.
    func resumeWorkWindow(asOf date: Date) {
        guard isWorkWindowPaused else { return }
        workWindow?.resume(asOf: date)
    }

    private func endWorkWindow(fireFeedback: Bool) {
        guard isRunningWorkWindow else { return }
        workWindow = nil
        didFireHalfway = false
        // The `.done` cue is the timer's verdict that the set finished (US-CC10); it is withheld
        // (`fireFeedback: false`) when the window is torn down by the user's own choice - **Done**, a
        // skip, or a swap - which records the set but is not the countdown reaching zero.
        if fireFeedback { fireCue(.done) }
    }

    // MARK: - "+ More time" (US-CC14)

    /// Whether the live auto-advancing countdown - a work window or a hold leg - can be extended by the
    /// first-class **+ More time** control (US-CC14 / FR-16). The rest keeps its own "+15s"
    /// (`extendRest`), so this covers exactly the two follow-along countdowns the rest does not: it is
    /// `false` on an idle Start-hold training step, during a rest, and on the completion screen, where
    /// there is no counting-down window or hold to give more time to. Stays `true` across a user pause,
    /// so a paused countdown can still be lengthened before it resumes.
    var canExtendActiveCountdown: Bool { isRunningWorkWindow || isHolding }

    /// Extend the live work window or hold leg by `seconds` - **+ More time** (US-CC14), the always-
    /// available "never rush anyone" hatch (FR-16). It adds the **same +15s increment the rest's
    /// "+ More time" uses** (`restExtension`), so the one affordance reads the same wherever the user
    /// meets it, and it extends whichever countdown is live (the two are mutually exclusive - a running
    /// window means no hold and vice versa). Works while paused too, adding to the frozen remainder.
    ///
    /// This is a **display/timer extension only**. It never changes what is logged: US-CC09 stands, so
    /// the set still records prescribed = performed however long the window ran (there is no "did more
    /// reps" signal here, only "give me the same set more clock"). And it never touches the engine's
    /// fixed planned wall-clock - the plan is settled at assembly; this is a runtime affordance layered
    /// over it, exactly like `extendRest`. Neither the work window nor the hold leg is persisted, so -
    /// unlike `extendRest` - this writes no snapshot: a resumed session re-opens them fresh regardless.
    /// A no-op when neither countdown is running.
    func extendActiveCountdown(by seconds: Int = ActiveSessionViewModel.restExtension) {
        guard seconds > 0 else { return }
        if isRunningWorkWindow {
            workWindow?.extend(by: seconds)
        } else if isHolding {
            hold?.extend(by: seconds)
        }
        spokenCoach?.timeAdded(at: now())
    }

    // MARK: - Off screen (US-VL01, US-VL02)

    /// The audio that keeps a voiced session running with the phone locked, and the headphone button.
    /// `nil` until the player screen attaches it: without it, leaving the screen pauses the session as before.
    @ObservationIgnored private var lockedAudio: LockedSessionAudio?
    /// Drives the countdowns while the app is off screen, where no countdown view is drawn.
    @ObservationIgnored private var offScreenTicker: SessionTicker?
    @ObservationIgnored private var isAudioHeld = false
    /// A call or another app took the sound; it is taken back when the member resumes.
    @ObservationIgnored private var wasAudioInterrupted = false
    /// The app is off screen and the session runs on by ear, rather than paused for the background.
    @ObservationIgnored private(set) var isRunningOffScreen = false
    /// The last moment the app ran while off screen: iOS can stop the whole app around a call and tell it
    /// only later, so a session pauses from here, not from when it hears (US-LC01).
    @ObservationIgnored private var lastRanAt: Date?

    /// A gap between two off-screen ticks, which come every half second, longer than this means iOS stopped
    /// the app in between.
    static let suspensionGap: TimeInterval = 3

    /// Give the session the audio that keeps it running off screen, before `start()`.
    func attachLockedSessionAudio(_ audio: LockedSessionAudio, ticker: SessionTicker) {
        guard lockedAudio == nil else { return }
        lockedAudio = audio
        offScreenTicker = ticker
        audio.onEvent = { [weak self] event in self?.lockedAudioEvent(event) }
    }

    /// Whether the session keeps running when the app leaves the screen: only with the voice on and heard,
    /// since that is what the member follows (US-VL01). Off, or silent under VoiceOver, it pauses as before.
    var keepsRunningOffScreen: Bool {
        lockedAudio != nil && hasStarted && !isComplete && spokenCoach?.isAudible == true
    }

    /// Where the session stands, as the Debug log of the real-iPhone checks records it beside each pause,
    /// resume, departure and return: a run shows the session held its place only if the log carries the
    /// step, the set and the seconds left on the countdown.
    func diagnosticPosition(asOf date: Date) -> [String: String] {
        let countdown: (name: String, remaining: Int)? =
            isRunningWorkWindow ? ("work", workWindowRemaining(asOf: date))
            : isHolding ? ("hold", holdRemaining(asOf: date))
            : isResting ? ("rest", restRemaining(asOf: date))
            : nil
        return [
            "step": "\(currentStepIndex + 1)/\(steps.count)",
            "set": "\(currentSet)",
            "countdown": countdown?.name ?? "none",
            "remaining": countdown.map { "\($0.remaining)" } ?? "",
            "paused": isUserPaused ? "yes" : "no",
            "complete": isComplete ? "yes" : "no"
        ]
    }

    /// The phone was locked or the member switched apps.
    func appLeftScreen(asOf date: Date) {
        guard !isRunningOffScreen else { return }
        SessionAudioDiagnostics.log(
            "away", diagnosticPosition(asOf: date).merging(["runs": keepsRunningOffScreen ? "yes" : "no"]) { $1 }
        )
        guard keepsRunningOffScreen else { return pauseForBackground(asOf: date) }
        isRunningOffScreen = true
        lastRanAt = date
        offScreenTicker?.start { [weak self] in
            guard let self else { return }
            tick(asOf: now())
        }
        syncLockedAudio()
    }

    /// The app is on screen again: a session that ran off screen shows the step the voice is on; one paused
    /// for the background resumes, unless the member had paused it.
    func appReturned(asOf date: Date) {
        defer { SessionAudioDiagnostics.log("back", diagnosticPosition(asOf: date)) }
        guard isRunningOffScreen else { return resumeFromForeground(asOf: date) }
        _ = isStillRunning(asOf: date)
        stopRunningOffScreen()
        syncLockedAudio()
    }

    /// One beat of the session's clock: the work the countdown views do on screen, in one call.
    func tick(asOf date: Date) {
        completeRestIfElapsed(asOf: date)
        completeHoldIfElapsed(asOf: date)
        fireWorkWindowHalfwayIfReached(asOf: date)
        completeWorkWindowIfElapsed(asOf: date)
    }

    private func stopRunningOffScreen() {
        guard isRunningOffScreen else { return }
        isRunningOffScreen = false
        offScreenTicker?.stop()
        lastRanAt = nil
    }

    /// `false` when the app was stopped off screen since its last beat: the session is paused from that last
    /// beat instead of advancing through time nobody heard, and stays paused until the member resumes.
    private func isStillRunning(asOf date: Date) -> Bool {
        guard isRunningOffScreen else { return true }
        defer { lastRanAt = date }
        guard !isUserPaused, let last = lastRanAt, date.timeIntervalSince(last) > Self.suspensionGap else {
            return true
        }
        SessionAudioDiagnostics.log("stopped-by-ios", ["seconds": String(format: "%.1f", date.timeIntervalSince(last))])
        pause(asOf: last)
        return false
    }

    private func lockedAudioEvent(_ event: LockedSessionAudioEvent) {
        let date = now()
        switch event {
        case .playPause(let play):
            if play ?? isUserPaused {
                resume(asOf: date)
            } else {
                pause(asOf: date)
            }
        case .interrupted:
            wasAudioInterrupted = true
            // A call reported late is dated from the last moment the app ran by `isStillRunning`.
            if isStillRunning(asOf: date) { pause(asOf: date) }
        }
        syncLockedAudio()
    }

    /// Hold the audio while a session with the voice on is running and let it go otherwise, so the background
    /// audio mode is used for nothing else (US-VL01). Called after every change that can move it.
    private func syncLockedAudio() {
        guard let lockedAudio else { return }
        guard hasStarted, !isComplete, spokenCoach?.isAudible == true else {
            if isAudioHeld {
                lockedAudio.stop()
                isAudioHeld = false
            }
            return
        }
        if !isAudioHeld || (wasAudioInterrupted && !isUserPaused) {
            lockedAudio.start()
            isAudioHeld = true
            wasAudioInterrupted = false
        }
        lockedAudio.update(isPlaying: !isUserPaused, isTicking: isRunningOffScreen && !isUserPaused)
    }

    // MARK: - User pause (US-CC06)

    /// True while the user has explicitly paused the session from the player (US-CC06) - one of the quiet
    /// in-flow escape hatches, distinct from the background pause the scene phase drives. A user pause
    /// freezes whichever countdown is live *in the foreground* and outlives a background/foreground cycle:
    /// only the user's own `resume(asOf:)` clears it, so a return to the foreground never un-freezes it
    /// (`resumeFromForeground`). In-memory only, like the running countdowns it freezes - a user pause is
    /// a foreground state and is not carried across a teardown (a resumed session comes back running).
    private(set) var isUserPaused = false

    /// Whether a countdown is live to pause right now (US-CC06): a work window, a hold leg, or a rest is
    /// running (or already user-paused). The Pause control is offered only when there is something to
    /// freeze - an idle "Start hold" training step, or the completion screen, has nothing to pause.
    var isCountingDown: Bool { isRunningWorkWindow || isHolding || isResting }

    /// Whether the user can pause right now (US-CC06): a countdown is live, the session is not complete,
    /// and the user has not already paused. The player shows the Pause control while this holds and flips
    /// it to Resume while `isUserPaused`.
    var canUserPause: Bool { !isComplete && !isUserPaused && isCountingDown }

    /// Explicitly pause the session (US-CC06): freeze whichever countdown is live - the work window, the
    /// hold leg, or the rest - and, with it, the audio/haptic completion-cue timing, because a paused
    /// `Countdown` never reports `hasElapsed`, so `completeWorkWindowIfElapsed` / `completeRestIfElapsed`
    /// / `completeHoldIfElapsed` are all no-ops while paused (the same mechanism that keeps a cue from
    /// firing at a backgrounded screen). Each underlying pause is a no-op when its own timer is not
    /// running, so exactly the live one freezes. A no-op unless `canUserPause`.
    ///
    /// Distinct from the background pause the scene phase drives: this **never backgrounds the app**, and
    /// a user pause is a *foreground* state that only the user's own `resume(asOf:)` clears - so a
    /// background/foreground cycle while paused leaves it frozen (`resumeFromForeground`).
    func pause(asOf date: Date) {
        guard canUserPause else { return }
        isUserPaused = true
        pauseRest(asOf: date)
        pauseHold(asOf: date)
        pauseWorkWindow(asOf: date)
        spokenCoach?.paused(at: date)
        syncLockedAudio()
        SessionAudioDiagnostics.log("paused", diagnosticPosition(asOf: date))
    }

    /// Resume a user pause (US-CC06), rescheduling the frozen countdown from its exact remainder so the
    /// session continues from where it stopped rather than resetting the timer. A no-op unless the user
    /// is paused.
    func resume(asOf date: Date) {
        guard isUserPaused else { return }
        isUserPaused = false
        // The app may have been asleep through the pause; it is running again from now.
        lastRanAt = date
        resumeRest(asOf: date)
        resumeHold(asOf: date)
        resumeWorkWindow(asOf: date)
        spokenCoach?.resumed(at: date)
        syncLockedAudio()
        SessionAudioDiagnostics.log("resumed", diagnosticPosition(asOf: date))
    }

    /// Pause every live countdown because the app is backgrounding (US-K02/O03/CC01). Unlike `pause`, it
    /// does **not** set `isUserPaused`, so a return to the foreground resumes it - unless the user had
    /// *also* paused, in which case the user pause outlives the background one.
    func pauseForBackground(asOf date: Date) {
        pauseRest(asOf: date)
        pauseHold(asOf: date)
        pauseWorkWindow(asOf: date)
        spokenCoach?.paused(at: date)
    }

    /// Resume every countdown paused by backgrounding when the app returns to the foreground - but never
    /// one the user is deliberately holding paused (US-CC06). A user pause is a foreground state that only
    /// the user's own Resume clears, so foregrounding leaves it frozen and the on-screen countdown stays
    /// put until the user taps Resume.
    func resumeFromForeground(asOf date: Date) {
        guard !isUserPaused else { return }
        resumeRest(asOf: date)
        resumeHold(asOf: date)
        resumeWorkWindow(asOf: date)
        spokenCoach?.resumed(at: date)
    }

    /// Clear a user pause because the play head is advancing or the slot is being reshaped (US-CC06): the
    /// current countdown is ending and any fresh one starts un-paused, so the pause state is stale.
    /// Called from every user-initiated advance / skip / swap / stop-hold; a *natural* countdown
    /// completion can never run while paused, so those paths always find it already clear.
    private func clearUserPause() { isUserPaused = false }

    // MARK: - Private

    private func recordSet(for prescription: PrescribedExercise) {
        let performed = CompletedSet(reps: prescription.reps, durationSeconds: prescription.durationSeconds)
        completedSets[prescription.id, default: []].append(performed)
    }

    /// Move the play head to (`index`, `set`). Moving to a *different* station clears the "no
    /// alternative" notice, which was a verdict about the slot just left; staying on the same station
    /// for its next set (a linear bookend, or a single-station circuit block advancing rounds) leaves it.
    private func moveTo(index: Int, set: Int) {
        if index != currentStepIndex { noSwapAlternative = false }
        currentStepIndex = index
        currentSet = set
    }

    // MARK: - Circuit rotation (US-CC02)

    /// The contiguous block the step at `index` belongs to, whether it is played as a circuit of even
    /// rounds (US-CC02/US-CC03), and - for a circuit - the block-level round count "M". Blocks are
    /// grouped by consecutive steps sharing a title and category, the same grouping `snapshotForSwap()`
    /// uses, so the two never disagree about where a block begins and ends.
    private struct BlockSpan {
        let range: ClosedRange<Int>
        let isCircuit: Bool
        /// The circuit round count "M" (the block's uniform set count, US-CC03); 1 for a linear bookend.
        let roundCount: Int
    }

    private func blockSpan(containing index: Int) -> BlockSpan {
        guard steps.indices.contains(index) else {
            return BlockSpan(range: index...index, isCircuit: false, roundCount: 1)
        }
        let range = steps.blockRange(containing: index)
        let circuit = SessionAssembly.isCircuit(steps[index].blockCategory)
        // M is the block's uniform set count (US-CC03 guarantees uniformity across a real training
        // block); taking the max keeps "Round N of M" well-defined and the rotation total-preserving
        // even on a hand-built non-uniform block, where a station simply drops out of the rounds beyond
        // its own set count.
        let rounds = circuit ? (range.map { steps[$0].prescription.sets }.max() ?? 1) : 1
        return BlockSpan(range: range, isCircuit: circuit, roundCount: rounds)
    }

    /// The next play position after the set at (`index`, `set`), and the rest gap that precedes it, or
    /// `nil` when the session ends. In a circuit block the walk rotates one set of each station per
    /// round (US-CC02): the next not-yet-played, non-skipped station in the current round (crossing a
    /// short between-station transition), or - at the end of a round - the head of the next round
    /// (crossing the bounded between-round rest, US-CC04); a skipped station is passed over in every
    /// remaining round. A linear bookend keeps its per-exercise walk: the exercise's next set, then the
    /// next station. Crossing into a following block lands on its first non-skipped station at set 1.
    private func nextPosition(fromIndex index: Int, set: Int) -> (index: Int, set: Int, gap: Int, cue: SessionCue?)? {
        let span = blockSpan(containing: index)
        if span.isCircuit {
            let round = set
            if let station = nextStation(in: span.range, after: index, round: round) {
                // Same round, next station: the between-station pause (US-CC04/US-CC10), which a long
                // session's fit may have grown (ADR-0013).
                return (station, round, transitionSeconds(forStepAt: index), .transition)
            }
            let nextRound = round + 1
            if nextRound <= span.roundCount, let station = firstStation(in: span.range, round: nextRound) {
                // Round boundary: the between-round rest, no longer than a transition (ADR-0010) but cued
                // distinctly so it is tellable from one by ear (US-CC10).
                return (station, nextRound, roundRestSeconds(for: span.range), .roundRest)
            }
            return positionAfterBlock(span.range.upperBound, gap: SessionAssembly.transitionSeconds, cue: .transition)
        }
        // Linear bookend: play the station's own sets in sequence (a skipped station has none left),
        // then move on to the next station. A bookend gap is a between-station beat, so it cues as a
        // `.transition` when it opens a rest at all.
        let sets = steps[index].prescription.sets
        let rest = steps[index].prescription.restSeconds
        if !skippedStepIDs.contains(steps[index].id), set < sets {
            return (index, set + 1, rest, .transition)
        }
        return positionAfterBlock(index, gap: rest, cue: .transition)
    }

    /// The next non-skipped station strictly after `index` within `range` that still plays in `round`
    /// (its set count reaches `round`) - the next stop in the current circuit round, or `nil` if the
    /// round has no more stations here.
    private func nextStation(in range: ClosedRange<Int>, after index: Int, round: Int) -> Int? {
        guard index + 1 <= range.upperBound else { return nil }
        return ((index + 1)...range.upperBound).first { hasSet($0, inRound: round) }
    }

    /// The first non-skipped station in `range` that plays in `round` - the head of a fresh round.
    private func firstStation(in range: ClosedRange<Int>, round: Int) -> Int? {
        range.first { hasSet($0, inRound: round) }
    }

    /// Whether the station at `index` has a set to play in `round`: it is not skipped and its set count
    /// reaches `round`.
    private func hasSet(_ index: Int, inRound round: Int) -> Bool {
        !skippedStepIDs.contains(steps[index].id) && steps[index].prescription.sets >= round
    }

    /// The next non-skipped station after `lastIndex` - the head of the following block - at its first
    /// set, or `nil` when nothing remains (the session ends).
    private func positionAfterBlock(_ lastIndex: Int, gap: Int, cue: SessionCue?) -> (index: Int, set: Int, gap: Int, cue: SessionCue?)? {
        var j = lastIndex + 1
        while j < steps.count {
            if !skippedStepIDs.contains(steps[j].id) { return (j, 1, gap, cue) }
            j += 1
        }
        return nil
    }

    /// The pause between two stations of the block holding step `index`: the block's own
    /// `transitionSeconds` (grown by a long session's fit, ADR-0013), else the standard beat. Read off
    /// the played `Workout`, which a resumed snapshot carries whole.
    private func transitionSeconds(forStepAt index: Int) -> Int {
        let step = steps[index]
        let block = workout.blocks.first { $0.title == step.blockTitle && $0.category == step.blockCategory }
        return block?.transitionSeconds ?? SessionAssembly.transitionSeconds
    }

    /// The between-round rest for the circuit block spanning `range`, read off its stations. Every
    /// station carries the same round rest by construction (US-CC03/US-CC04), so any non-skipped
    /// station's `restSeconds` is it; the first station is the fallback when all are skipped.
    private func roundRestSeconds(for range: ClosedRange<Int>) -> Int {
        let station = range.first { !skippedStepIDs.contains(steps[$0].id) } ?? range.lowerBound
        return steps[station].prescription.restSeconds
    }

    private func finish() {
        guard !isComplete else { return }
        isComplete = true
        finishedAt = now()
        // Build the durable log once here (stable id) so a rating given on the completion screen (US-L02)
        // updates this same record. Then record the completed session (US-L01) at the completion
        // transition - the single point every finishing path (last set, final skip, a swap that finishes
        // mid-flight) routes through - so the win is durable even if the user quits on the completion screen.
        completedLog = buildCompletionLog()
        recordCompletion()
        spokenCoach?.sessionCompleted(at: now())
        // A session that ends while locked stops its off-screen clock here, or the app's next return
        // would read the time it sat suspended on the completion screen as iOS stopping a live session.
        stopRunningOffScreen()
        syncLockedAudio()
    }

    // MARK: - Lifecycle telemetry (US-T10)

    /// Emit the `session_completed` terminal event as the player is dismissed, when - and only when -
    /// the session actually completed. `ActiveSessionView.close()` routes every exit through here
    /// (US-K04), and the one-shot guard makes a repeated dismiss a no-op, so `session_completed` never
    /// double-fires.
    ///
    /// A dismiss that leaves the session *resumable* is a PAUSE, not an abandonment (US-T10 refinement
    /// of the AC's literal "emit at dismiss-with-completed==false"): the physical session lives on in
    /// the store and can still be resumed and completed, so emitting `session_abandoned` here would let
    /// one physical session emit *both* an abandon (on the pause) and a completion (after the resume),
    /// double-counting the >=80% completion metric. Abandonment therefore fires on **true give-up** of
    /// a resumable session instead - an explicit Discard, or an overwrite by a fresh Start - both owned
    /// by `ReadyViewModel`, which still holds the persisted snapshot after this player is gone. The net
    /// invariant across the full resume path is one terminal event per physical session (completed xor
    /// abandoned), never both and never neither-when-an-outcome-occurred.
    ///
    /// `session_completed` is emitted *here*, at dismissal, rather than at the `finish()` transition,
    /// so it carries the perceived-difficulty rating the user gives on the completion screen - which
    /// `finish()` cannot have, because `rate()` only runs after the session is already complete
    /// (US-T10 decision, Option B). It reads all four properties off the completion log built at
    /// `finish()` (`perceived_difficulty` omitted when the user left the session unrated, since the
    /// bag carries no null).
    ///
    /// Accepted tradeoff (US-T10 decision): a session the user finishes but force-quits from the
    /// celebration screen *before* tapping Done emits no `session_completed`, even though its
    /// `WorkoutLog` still persists - a known, rare blind spot in the >=80% session-completion-rate
    /// metric, recorded here and in `docs/test-coverage.md` rather than left silent.
    ///
    /// Closing the completion screen is also when the rating and any "couldn't finish" marks are final,
    /// so this is where the session's earned phase is evaluated (`recordEarnedPhase()`, ADR-0011).
    func recordSessionEnd() {
        guard !hasEmittedTerminalEvent else { return }
        // Only a completed session emits a terminal event from the player; a resumable pause emits
        // nothing (its abandonment, if it ever comes, fires from the give-up path in ReadyViewModel).
        guard isComplete, let log = completedLog else { return }
        hasEmittedTerminalEvent = true
        recordEarnedPhase()
        var properties: [String: AnalyticsValue] = [
            "requested_minutes": .int(log.requestedMinutes),
            "completed_minutes": .int(log.durationMinutes),
            "was_return": .bool(log.wasReturn)
        ]
        if let difficulty = log.perceivedDifficulty {
            properties["perceived_difficulty"] = .string(difficulty.rawValue)
        }
        emit(.sessionCompleted, properties: properties)
    }

    /// The current millisecond client timestamp off the injected clock - the same encoding
    /// `AnalyticsEvent` carries everywhere, with no raw `Date()` read, so emissions stay deterministic
    /// under a test clock.
    private func timestampMs() -> Int {
        Int(now().timeIntervalSince1970 * 1000)
    }

    /// Hand one telemetry event to the sink. A `nil` sink (previews / tests that do not exercise the
    /// funnel) simply skips it. The synchronous acceptance boundary preserves call order -
    /// `session_started` before either terminal event - while encoding, persistence, and network
    /// delivery remain independent of the UI.
    private func emit(_ name: AnalyticsEventName, properties: [String: AnalyticsValue] = [:]) {
        guard let analytics else { return }
        let event = AnalyticsEvent(name: name, timestampMs: timestampMs(), properties: properties)
        analytics.record(event)
    }

    // MARK: - Snapshot & persistence (US-K04)

    /// A snapshot of the current play state for persistence - the current lineup (reflecting any
    /// swap), the position, what has been done, the session-clock origin, the rest timer, and the side
    /// a part-done per-side hold left the user on. Pure over the view model's state; timing is captured
    /// as absolute instants (`startedAt`, the rest `deadline`), so restoring at an unknown-later moment
    /// recomputes elapsed time and a running rest countdown correctly. The hold is the exception, and
    /// deliberately so: only its side is carried, never a running leg (US-O03).
    func snapshot() -> ActiveSessionState {
        let slots = steps.map {
            ActiveSessionState.Slot(blockTitle: $0.blockTitle, blockCategory: $0.blockCategory, prescription: $0.prescription)
        }
        let rest: ActiveSessionState.Rest? = self.rest.map {
            ActiveSessionState.Rest(totalSeconds: $0.total, deadline: $0.deadline, remainingWhenPaused: $0.remainingWhenPaused)
        }
        // Only the side is captured, never the running leg (US-O03): a hold does not survive the player
        // being torn down, so there is nothing else about it worth carrying. What a resume must not lose
        // is that a per-side set is half done - otherwise the user repeats a side and works three legs
        // of a two-leg set.
        let hold: ActiveSessionState.Hold? = holdSide > 1 ? ActiveSessionState.Hold(side: holdSide) : nil
        return ActiveSessionState(
            workout: workout,
            slots: slots,
            currentStepIndex: currentStepIndex,
            currentSet: currentSet,
            completedSets: completedSets,
            skippedStepIDs: skippedStepIDs,
            startedAt: startedAt,
            rest: rest,
            hold: hold,
            // Captured here, at each meaningful change while the session is active, so a later
            // give-up (Discard / overwrite) reports the minutes actually exercised as of the last
            // active moment (US-T10) rather than wall-clock elapsed measured at the give-up instant.
            exercisedMinutes: completedDurationMinutes()
        )
    }

    /// Persist the current play state, or clear it once the session is complete (US-K04). Writes are
    /// chained behind the previous one so they land in call order even though each is fire-and-forget,
    /// and the whole thing is a no-op when no store/userId is wired (previews). Best-effort: a failed
    /// write never disrupts the session, and the UI never awaits it.
    private func persist() {
        guard let store, let userId else { return }
        let previous = persistenceTask
        if isComplete {
            // A completed session is no longer resumable, so it is cleared rather than saved.
            persistenceTask = Task { _ = await previous?.value; try? await store.clear(for: userId) }
        } else {
            let snapshot = snapshot()
            persistenceTask = Task { _ = await previous?.value; try? await store.save(snapshot, for: userId) }
        }
    }

    /// Rebuild the ordered step list from a lineup snapshot, tagging each slot with its 1-based
    /// overall position so the player can render block context and "N of M" progress. Position and
    /// total are rederived from the slot order rather than stored, so they always agree with the list.
    private static func steps(from slots: [ActiveSessionState.Slot]) -> [Step] {
        let total = slots.count
        return slots.enumerated().map { index, slot in
            Step(
                id: slot.prescription.id,
                blockTitle: slot.blockTitle,
                blockCategory: slot.blockCategory,
                prescription: slot.prescription,
                position: index + 1,
                total: total
            )
        }
    }
}
