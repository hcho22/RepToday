import Foundation
import Observation

/// Backs the minimal Ready Screen the app opens to (US-I01).
///
/// The Ready Screen's promise is that today's session is *already there* - no browsing, no picker
/// to clear. On appear this view model loads the current user and their in-force `SessionPolicy`,
/// then asks the deterministic engine for a complete session at the learned Default Duration. The
/// engine is on-device and sub-100ms, so the session is present the moment the screen renders.
///
/// US-I01 lands the seam; US-J01 layers on the non-blocking duration chip with instant on-device
/// regeneration. US-J02 adds the three read-only surfaces the personalization is *felt* through -
/// the session's Variety Language line ("what today is"), the forgiving Consistency Score ("how I'm
/// doing", identity-framed), and the policy note ("what the app changed") - and kicks off the
/// on-open Re-program in the background, so the change lands next open and the user never waits.
@MainActor
@Observable
final class ReadyViewModel {

    /// The loaded user, once available.
    private(set) var user: User?
    /// Today's generated session; `nil` until `load()` completes.
    private(set) var workout: Workout?
    /// True while the first load is in flight.
    private(set) var isLoading = false
    /// Set only when loading fails (no user, or the engine threw); `nil` in the happy path.
    private(set) var errorMessage: String?

    /// Today's Variety Language line (US-G03) - the honest, engine-derived contrast between today's
    /// lead pillar and the previous session's ("Today's a mobility day - yesterday was strength").
    /// `nil` for a degenerate warm-up-only session or before load. Template-sourced in the MVP (the
    /// optional LLM upgrade is deferred, US-N05); either way it can only name a contrast the session
    /// actually produced.
    private(set) var varietyNote: SessionPolicy.Note?

    /// The forgiving, identity-framed Consistency Score (US-H01) - the "how I'm doing" surface.
    /// `nil` before load. A best-effort read: a failure leaves it `nil` rather than failing the
    /// already-rendered session.
    private(set) var consistency: Consistency?

    /// The policy's honest note about the last real change (US-F04/US-G03) - the "what the app
    /// changed" surface - or `nil` when there is nothing observable to say. Read straight off the
    /// in-force policy, so it can only claim a change the sessions reflect.
    var policyNote: SessionPolicy.Note? { policy.note }

    /// Whether the one-time "your sessions now focus on the classics" note (ADR-0007) is *eligible* for
    /// this user: they are held to staple movements - a beginner or intermediate user still in the
    /// Discipline Phase, the only people whose sessions changed. Eligibility alone consumes nothing;
    /// `AppState`'s one-shot flag records that the note was shown and keeps a brand-new install, an
    /// advanced user and a Strength-Phase user from ever seeing it.
    var isClassicsUpdateNoteEligible: Bool {
        guard let user else { return false }
        return MovementAccess.isRestrictedToStaples(level: user.profile.fitnessLevel, phase: user.phase)
    }

    /// An abandoned in-progress session the user can resume or discard (US-K04), or `nil` when none
    /// is saved. Read from the `ActiveSessionStore` on open and after the player closes, so a session
    /// the user backgrounded out of - or that a relaunch interrupted - is offered back rather than
    /// silently lost.
    private(set) var resumableSession: ActiveSessionState?

    /// Today's place in the Push -> Pull -> Legs Rotation (ADR-0012), read from the logs on every load and
    /// after every completed session.
    private(set) var plan: TrainingPlan = .train(.push)

    /// What the user chose about today - rest or train anyway, the length, movements swapped out - from
    /// Today's own controls or a confirmed Coach proposal (M4, `TodayChoices`). Re-read on every load.
    private(set) var todayChoices: TodayChoices = .empty(on: "")

    /// The user chose "Train anyway" on today's Rest Day, forfeiting the rest: today then shows the next
    /// group's session instead of the Rest Day card. Kept for the day (`TodayChoices`); completing that
    /// session moves the Rotation on, which is what makes the choice stick.
    var trainsAnyway: Bool { plan.isRest && todayChoices.rest == .trainAnyway }

    /// Today's plan with the user's rest choice applied: the Rotation's plan, a Rest Day the user chose,
    /// or the next Training Day on a Rest Day they chose to train through.
    var effectivePlan: TrainingPlan { todayChoices.applied(to: plan) }

    /// Whether Today shows the Rest Day card (US-TD05) rather than a session.
    var showsRestDay: Bool { effectivePlan.isRest }

    /// Every logged Outside Activity (US-HO04), oldest first: the Rotation and the Consistency Score read
    /// them all. Refreshed on every load and after every log, edit or delete.
    private(set) var activities: [OutsideActivity] = []

    /// The Outside Activities Today lists for editing: the last `HealthWorkoutSuggestions.lookbackDays`
    /// days, newest first - the ones still shaping the plan and this week's score.
    var recentActivities: [OutsideActivity] {
        let start = HealthWorkoutSuggestions.windowStart(asOf: now(), calendar: calendar)
        return activities.filter { $0.date >= start }.sorted { $0.date > $1.date }
    }

    /// Apple Health workouts offered as "Add it / Ignore" (US-HO05), newest first. Empty unless the user
    /// turned suggestions on; nothing here is applied until the user taps "Add it".
    private(set) var healthSuggestions: [HealthWorkoutCandidate] = []

    /// Set when logging, editing or deleting an Outside Activity fails, so the sheet can say so.
    private(set) var activityErrorMessage: String?

    /// The Training Day the session on screen trains, for the header.
    var trainingDay: TrainingDay? { workout?.trainingDay }

    /// The session's honest length in whole minutes (decision 17): what it was planned to take, which is
    /// shorter than the request when even the top of the user's rep range and the longest rests cannot
    /// fill it. Falls back to the request before a session exists.
    ///
    /// Never above the request: the fit never plans past the length the user picked except by the floor
    /// of the day's ladders and its shortest warm-up stretch (ADR-0027, ADR-0034, ADR-0035), and that
    /// session still fits the time they have, so it reads as the pick rather than a minute or two more.
    var plannedMinutes: Int {
        guard let workout else { return selectedMinutes }
        let rounded = max(1, Int((Double(SessionAssembly.plannedSeconds(of: workout)) / 60).rounded()))
        return min(rounded, selectedMinutes)
    }

    /// The duration today's session is currently generated at. Starts at the user's learned Default
    /// Duration on `load()`, then follows whichever duration chip the user taps (US-J01). Distinct
    /// from `user.duration.defaultMinutes` (the persisted learned default): tapping a chip changes
    /// the session in the moment without rewriting the learned default.
    private(set) var selectedMinutes = ReadyViewModel.fallbackMinutes

    /// The duration chips the Ready Screen offers (5/10/15/20/30): the lengths on offer
    /// (`SessionLength.choices`), the same ascending vocabulary the learned Default Duration snaps to.
    let durationChips = SessionLength.choices

    /// The **Different workout** request the shown session was built with: the moves earlier presses
    /// already showed at this length (`SessionVariation`). `.none` until the first press; a length change
    /// or a session start (`sessionWillStart()`) starts over from `.none`. In memory only - nothing is
    /// logged or persisted until the user starts a session, so a press never counts toward variety,
    /// progression or the Consistency Score.
    private(set) var variation: SessionVariation = .none

    private let userService: any UserServiceProtocol
    private let sessionPolicyService: any SessionPolicyServiceProtocol
    private let workoutEngine: any WorkoutEngineProtocol
    private let workoutLogService: any WorkoutLogServiceProtocol
    /// Where logged Outside Activities live (US-HO04).
    private let outsideActivityService: any OutsideActivityServiceProtocol
    /// Read for Apple Health workout suggestions (US-HO05) once the user has turned them on. Optional so
    /// surfaces that do not exercise suggestions construct the view model unchanged.
    private let healthKitService: (any HealthKitServiceProtocol)?
    /// The bundle identifier Health suggestions treat as Rep Today's own source.
    private let ownBundleIdentifier: String?
    private let calendar: Calendar
    private let consistencyService: any ConsistencyServiceProtocol
    /// Composes the deterministic Variety Language template with the optional, deferred LLM slice
    /// (US-G03/US-N05). Template-only in the MVP (no provider wired), so it never blocks.
    private let varietyLanguageResolver: VarietyLanguageResolver
    /// Where an in-progress session is read from (US-K04) so an abandoned session can be resumed or
    /// discarded from the Ready Screen. The player writes to this same store while a session is live.
    private let activeSessionStore: any ActiveSessionStore
    /// Today's choices, shared with the Coach (M4).
    private let todayChoicesStore: any TodayChoicesStoring
    /// Anonymous product telemetry sink (US-T09). Optional exactly like `OnboardingViewModel.analytics`,
    /// so previews and tests that do not exercise the funnel construct the view model unchanged; when
    /// absent the `ready_screen_shown` emission is simply skipped. The emission goes through it
    /// **unconditionally** - consent (US-T06) is enforced inside the sink, so this view model never
    /// re-checks the opt-out flag (a second gate could disagree with the first).
    private let analytics: (any AnalyticsServiceProtocol)?
    /// Injected clock so the recent-log lookback window is testable. It also anchors the
    /// `generation_ms` measurement (US-T09), captured immediately before and after the engine call,
    /// so that measurement is deterministic under a test clock rather than a raw `Date()` read.
    private let now: () -> Date

    /// The background re-program kicked off on open (US-J02), exposed only so tests can await it.
    /// The UI never awaits this: the screen is fully interactive while it runs, any newly written
    /// policy applies only on the next open, and a failure is silent.
    private(set) var reprogramTask: Task<Void, Never>?

    /// Ensures the on-open re-program check fires once per app open, not on every tab re-appear.
    private var hasCheckedReprogramOnOpen = false

    /// Ensures the full-history Consistency Score read fires once a day. Within a day the score only
    /// changes when a workout completes, and none completes on the Ready Screen, so re-scanning the
    /// entire log table on every tab re-appear is redundant; a new day can start a new week.
    private var hasComputedConsistency = false

    /// Engine inputs cached from `load()` so a chip tap regenerates the session on-device without
    /// re-fetching the logs or policy - keeping regeneration well inside the sub-100ms budget so Start
    /// is never left waiting on an answer. (The *profile* is deliberately not cached across a
    /// regeneration: it carries the injury safety filters, which are editable while this screen is
    /// alive, so `generate()` re-reads it.) Also handed to the active-session player so an in-session
    /// swap (US-K03) filters and sizes a substitute without a fresh fetch.
    private(set) var recentLogs: [WorkoutLog] = []
    /// The full log history, read alongside `recentLogs`. The Rotation replays it (a Cycle's alignment
    /// reaches back to the first Training Day, past any bounded window) and the Consistency Score reads
    /// it (`longestChain` is an all-time maximum).
    private var history: [WorkoutLog] = []
    /// The policy today's session was generated against. Handed to the active-session player so an
    /// in-session swap (US-K03) sizes its substitute with the same Step 6 levers the session was built
    /// on - including the cold-start Start Seed (US-O02) - rather than reverting to the neutral defaults.
    private(set) var policy: SessionPolicy = .default

    /// The day (`todayKey`) `selectedMinutes` was last seeded from the learned default for. A re-appear
    /// on the same day (the Today tab's `.task` re-fires on every return) refreshes the engine inputs but
    /// preserves the user's in-session chip choice rather than snapping back to the default.
    private var seededDay: String?

    /// Ensures `ready_screen_shown` is emitted exactly once per Ready Screen appearance (US-T09),
    /// scoped to the first successful load. Emission lives in `load()`, not the shared `generate()`,
    /// so a duration-chip regeneration (which reaches the engine only through `selectDuration()`)
    /// structurally cannot trip it and inflate the funnel count. Not persisted across launches: each
    /// new app-open presentation is eligible to emit; transport retries are deduplicated separately
    /// by the accepted emission's stable `eventId`.
    private var hasEmittedReadyScreenShown = false

    /// The wall-time the most recent session generation took, in whole milliseconds, measured off the
    /// injected clock around the engine call specifically (US-T09). Measured on every `generate()` -
    /// including chip-tap regenerations, useful for internal debugging - but only the first-load value
    /// is emitted as `ready_screen_shown`'s `generation_ms`.
    private(set) var lastGenerationMs: Int = 0

    init(
        userService: any UserServiceProtocol,
        sessionPolicyService: any SessionPolicyServiceProtocol,
        workoutEngine: any WorkoutEngineProtocol,
        workoutLogService: any WorkoutLogServiceProtocol,
        outsideActivityService: any OutsideActivityServiceProtocol = InMemoryOutsideActivityService(),
        healthKitService: (any HealthKitServiceProtocol)? = nil,
        ownBundleIdentifier: String? = Bundle.main.bundleIdentifier,
        calendar: Calendar = .current,
        consistencyService: any ConsistencyServiceProtocol = ConsistencyScoreService(),
        varietyLanguageResolver: VarietyLanguageResolver = VarietyLanguageResolver(),
        activeSessionStore: any ActiveSessionStore = InMemoryActiveSessionStore(),
        todayChoicesStore: any TodayChoicesStoring = InMemoryTodayChoicesStore(),
        analytics: (any AnalyticsServiceProtocol)? = nil,
        now: @escaping () -> Date = { Date() }
    ) {
        self.userService = userService
        self.sessionPolicyService = sessionPolicyService
        self.workoutEngine = workoutEngine
        self.workoutLogService = workoutLogService
        self.outsideActivityService = outsideActivityService
        self.healthKitService = healthKitService
        self.ownBundleIdentifier = ownBundleIdentifier
        self.calendar = calendar
        self.consistencyService = consistencyService
        self.varietyLanguageResolver = varietyLanguageResolver
        self.activeSessionStore = activeSessionStore
        self.todayChoicesStore = todayChoicesStore
        self.analytics = analytics
        self.now = now
    }

    /// The duration the session is generated at - the currently selected chip. Retained as
    /// `requestedMinutes` because it is exactly what the engine and log record as requested minutes.
    var requestedMinutes: Int { selectedMinutes }

    /// Load the user, policy, and today's session. Idempotent enough to call on every appear; a
    /// second call refreshes rather than duplicating work.
    func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            guard let user = try await userService.currentUser() else {
                errorMessage = "No profile found yet."
                return
            }
            self.user = user
            // Seed the selection from the learned default on the day's first successful load; a later
            // refresh keeps whatever chip the user has since tapped. A length and Different workout
            // presses are choices about one day, so an app kept in memory overnight drops yesterday's
            // as a relaunch would.
            let today = todayKey
            if seededDay != today {
                seededDay = today
                selectedMinutes = user.duration.defaultMinutes
                variation = .none
                hasComputedConsistency = false
            }
            // Today's choices win over both: a length or a rest chosen from Today or the Coach (M4).
            todayChoices = todayChoicesStore.choices(on: today)
            if let minutes = todayChoices.minutes, durationChips.contains(minutes), minutes != selectedMinutes {
                selectedMinutes = minutes
                variation = .none
            }

            // Surface any abandoned in-progress session so the screen can offer Resume or Discard
            // (US-K04). Best-effort and independent of today's generated session: a read failure
            // just leaves nothing to resume. Refreshed on every appear so a session the user
            // backgrounded out of - and the player persisted - is offered back on return.
            resumableSession = try? await activeSessionStore.load(for: user.id)

            // The full history feeds the Rotation and the Consistency Score; its recent window feeds the
            // engine's staleness and Adaptive Overload steps. A freshly onboarded user simply has none.
            setLogs(try await workoutLogService.workoutLogs(from: nil, to: nil))
            // Outside Activities shape the plan (decision 21) and count as showing up. Best-effort: an
            // unreadable store plans from the sessions alone rather than failing today's session.
            activities = (try? await outsideActivityService.activities(from: nil, to: nil)) ?? activities
            policy = try await sessionPolicyService.currentPolicy(for: user)
            plan = try await workoutEngine.trainingPlan(
                user: user,
                recentLogs: recentLogs,
                history: history,
                activities: activities,
                asOf: now()
            )

            // The profile just read is the freshest there is, so the load path needs no second fetch.
            // A Rest Day builds no session until the user asks to train anyway.
            if showsRestDay {
                workout = nil
            } else {
                try await generate(user: user)
            }

            // US-T09: `ready_screen_shown` fires once per Ready Screen appearance, scoped to the first
            // successful load, carrying the `generation_ms` just measured in `generate()`. Guarded like
            // the `hasComputedConsistency` / `hasCheckedReprogramOnOpen` one-shots below, and emitted
            // here rather than inside `generate()` so a chip-tap regeneration (which never runs `load()`)
            // cannot re-emit and inflate the count. The sink performs only bounded synchronous
            // acceptance and swallows failure; storage and delivery never gate the render / Start.
            if !hasEmittedReadyScreenShown {
                hasEmittedReadyScreenShown = true
                analytics?.record(
                    AnalyticsEvent(
                        name: .readyScreenShown,
                        timestampMs: timestampMs(),
                        properties: ["generation_ms": .int(lastGenerationMs)]
                    )
                )
            }

            // The session is now generated and rendering (the view prioritizes the workout over the
            // loading state), so Start is interactive from here on. The Variety Language line is
            // recomputed inside `generate()` with the session; the Consistency Score and the on-open
            // re-program are best-effort and never gate the session.
            //
            // Consistency reads all history, not the bounded engine window: `longestChain` ("Best
            // run") is a historical maximum, so a run older than the 70-day lookback must still count.
            // The engine inputs keep the bounded `recentLogs` for staleness / Adaptive Overload. The
            // score runs once a day: within one it only changes when a workout completes, and none
            // completes on the Ready Screen, so a tab re-appear reuses the result.
            if !hasComputedConsistency {
                hasComputedConsistency = true
                await refreshInsights(for: user, logs: history)
            }

            // Re-program-on-open fires once per app open (not on every tab re-appear). It runs fully
            // in the background: the app renders from the existing policy now, and any newly written
            // policy applies on the next open (US-F03), never mid-session.
            if !hasCheckedReprogramOnOpen {
                hasCheckedReprogramOnOpen = true
                reprogramTask = reprogramIfDue(user: user, recentLogs: recentLogs, history: history, asOf: now())
            }
        } catch {
            errorMessage = "We couldn't load today's session."
        }
    }

    /// Compute the Consistency Score from the full log history. Best-effort and independent of the
    /// session render: a failure leaves it `nil` rather than failing the already-rendered workout,
    /// and it never blocks Start. Duration-independent, so it lives here rather than in `generate()`
    /// (which owns the duration-sensitive Variety Language line). The consistency read is a pure
    /// calculation over the passed-in logs.
    private func refreshInsights(for user: User, logs: [WorkoutLog]) async {
        consistency = try? await consistencyService.consistency(
            for: logs,
            activities: activities,
            weeklyGoal: user.consistency.weeklyGoal
        )
    }

    /// On open, check whether any re-program trigger is due (US-F01) and, if so, write a fresh policy
    /// in the background against the highest-precedence one (US-F03). Fire-and-forget: the returned
    /// task never blocks the UI, the newly written policy applies only on the next open, and any
    /// failure is silent - the existing policy stays in force.
    private func reprogramIfDue(
        user: User,
        recentLogs: [WorkoutLog],
        history: [WorkoutLog],
        asOf: Date
    ) -> Task<Void, Never> {
        Task { [sessionPolicyService] in
            do {
                let triggers = try await sessionPolicyService.dueTriggers(
                    user: user,
                    recentLogs: recentLogs,
                    history: history,
                    asOf: asOf
                )
                guard let trigger = triggers.first else { return }
                _ = try await sessionPolicyService.reprogram(
                    user: user,
                    recentLogs: recentLogs,
                    trigger: trigger
                )
            } catch {
                // Best-effort: the existing policy remains in force and the user never waits on this.
            }
        }
    }

    /// Adjust the session length to a tapped duration chip and regenerate in place. Non-blocking:
    /// the existing session stays on screen (Start never disabled) while the on-device engine
    /// produces the new one, which lands well under 100ms. A tap on the already-selected chip, or
    /// before a user has loaded, is a no-op.
    func selectDuration(_ minutes: Int) async {
        guard let cached = user, minutes != selectedMinutes else { return }
        let previous = selectedMinutes
        let previousVariation = variation
        selectedMinutes = minutes
        // A new length starts the Different workout sequence over: its first session is the default one.
        variation = .none
        errorMessage = nil
        // Kept for the day, so the Coach and a later visit see the length the user chose (M4).
        todayChoicesStore.update(on: todayKey) { $0.minutes = minutes }
        todayChoices.minutes = minutes
        do {
            // Unlike the load path, this tap can arrive long after the profile was read - and the
            // injury safety filters on it are editable from Settings and the coach's route while this
            // screen is alive (US-AC08). So re-read, best-effort: an unreadable profile falls back to
            // the snapshot rather than failing the regeneration.
            let user = (try? await userService.currentUser()) ?? cached
            try await generate(user: user)
        } catch {
            // Regeneration failed: keep the still-displayed session and roll the selection back so
            // the header and highlighted chip stay consistent with it, rather than surfacing an
            // error the session screen never renders while a workout is present. Only roll back if
            // this tap is still the current selection, so a later tap's choice is never clobbered.
            if selectedMinutes == minutes, variation == .none {
                selectedMinutes = previous
                variation = previousVariation
            }
        }
    }

    /// The **Different workout** press: rebuild the session at the same length with other moves, in place
    /// and on-device exactly like a duration chip. Non-blocking - the current session and Start stay put
    /// while the engine produces the next one. Each press asks the engine to rank every move shown so far
    /// in this sequence behind its alternatives (`SessionVariation.advanced(past:)`); once the alternatives
    /// run out the engine serves the default session again and the sequence starts over. It only ever
    /// changes the fresh session on screen: a paused session waiting to be resumed is left exactly as it
    /// is. A no-op before a session has loaded.
    func showDifferentWorkout() async {
        guard let cached = user, let shown = workout else { return }
        let previous = variation
        let next = variation.advanced(past: shown)
        variation = next
        errorMessage = nil
        do {
            // Re-read the profile for the same reason a chip tap does: its injury flags can change while
            // this screen is alive, and a press must never build against stale safety filters.
            let user = (try? await userService.currentUser()) ?? cached
            try await generate(user: user)
        } catch {
            // Keep the still-displayed session and roll the request back to the one that built it, unless
            // a later press or chip tap has already moved on.
            if variation == next {
                variation = previous
            }
        }
    }

    /// A session is starting from this screen, fresh or resumed, so the Different workout sequence ends
    /// here. Its presses were ranked against the history the screen last read, and a session the user
    /// plays changes that history, so the next generation is the default session for whatever history
    /// the screen reads then - never the old presses re-applied to it. A press still in flight is
    /// superseded and does not land.
    func sessionWillStart() {
        variation = .none
    }

    /// The store the active-session player persists to and resumes from (US-K04), handed to the
    /// player so a fresh session it starts writes to the same place the Ready Screen reads.
    var sessionStore: any ActiveSessionStore { activeSessionStore }

    /// Reconcile the resumable session after the player dismisses (US-K04), driven by whether the
    /// session *completed*. A completed session is dropped directly: the player already enqueued the
    /// store clear, so re-reading the store here would race that clear and could momentarily resurrect
    /// the just-finished snapshot as resumable. An abandoned session is re-read so the player's saved
    /// snapshot is surfaced back. This replaces the earlier store-load-on-dismiss, removing the race.
    func handlePlayerDismiss(completed: Bool) async {
        if completed {
            resumableSession = nil
            // A completed session writes a log and refreshes the user aggregate (US-L01), so the
            // Consistency Score the Ready Screen shows is now stale. Re-read the user and full history
            // and recompute the score, so returning from the player reflects the win without waiting
            // for the next genuine open. Best-effort: a failure just leaves the prior surfaces up.
            await refreshAfterCompletion()
        } else {
            await refreshResumableSession()
        }
    }

    /// Refresh the insight surfaces after a completed session (US-L01). Re-fetches the user (whose
    /// cold-start state and consistency the completion recorder advanced) and recomputes the displayed
    /// Consistency Score from the full, now-longer history. Deliberately does not regenerate today's
    /// session or re-fire the on-open re-program - those belong to a genuine open.
    private func refreshAfterCompletion() async {
        guard let existing = user else { return }
        let refreshed = (try? await userService.currentUser()) ?? existing
        user = refreshed
        if let logs = try? await workoutLogService.workoutLogs(from: nil, to: nil) {
            setLogs(logs)
        }
        await refreshInsights(for: refreshed, logs: history)
        // The finished session moved the Rotation (or, a Recovery flow, did not), so Today shows the next
        // Training Day - or the Rest Day a completed Cycle owes - rather than the session just played.
        clearRestChoice()
        variation = .none
        plan = (try? await workoutEngine.trainingPlan(
            user: refreshed,
            recentLogs: recentLogs,
            history: history,
            activities: activities,
            asOf: now()
        )) ?? plan
        if showsRestDay {
            workout = nil
        } else {
            try? await generate(user: refreshed)
        }
    }

    // MARK: - Outside Activities (US-HO04)

    /// Log a new Outside Activity, or save an edit to one already logged (matched by `id`), then replan
    /// today at once: the group it worked gets its day off (decision 21) and it counts as showing up.
    /// Returns `false`, with `activityErrorMessage` set, when it could not be saved.
    @discardableResult
    func saveActivity(_ activity: OutsideActivity) async -> Bool {
        activityErrorMessage = nil
        do {
            try await outsideActivityService.save(activity)
        } catch {
            activityErrorMessage = "We couldn't save that activity. Please try again."
            return false
        }
        await refreshAfterActivityChange()
        return true
    }

    /// Delete a logged Outside Activity and replan today, which may hand the group its day back.
    @discardableResult
    func deleteActivity(id: UUID) async -> Bool {
        activityErrorMessage = nil
        do {
            try await outsideActivityService.delete(id: id)
        } catch {
            activityErrorMessage = "We couldn't delete that activity. Please try again."
            return false
        }
        await refreshAfterActivityChange()
        return true
    }

    /// "Add it" on an Apple Health suggestion (US-HO05): log it as an Outside Activity carrying the Health
    /// workout's id, so it is never suggested again.
    @discardableResult
    func addHealthSuggestion(_ candidate: HealthWorkoutCandidate) async -> Bool {
        let added = await saveActivity(candidate.outsideActivity)
        if added { healthSuggestions.removeAll { $0.id == candidate.id } }
        return added
    }

    /// "Ignore" on an Apple Health suggestion: take it off Today. The caller persists the dismissal
    /// (`AppState.dismissHealthWorkout`) so it never comes back.
    func ignoreHealthSuggestion(_ candidate: HealthWorkoutCandidate) {
        healthSuggestions.removeAll { $0.id == candidate.id }
    }

    /// Read Apple Health for workouts to suggest (US-HO05). Nothing is read unless the user turned
    /// suggestions on; Rep Today's own workouts, ones already added and ones answered "Ignore" are never
    /// offered. Best-effort: a failed read offers nothing.
    func refreshHealthSuggestions(enabled: Bool, dismissed: Set<UUID>) async {
        guard enabled, let healthKitService else {
            healthSuggestions = []
            return
        }
        let start = HealthWorkoutSuggestions.windowStart(asOf: now(), calendar: calendar)
        let candidates = (try? await healthKitService.recentWorkouts(since: start)) ?? []
        healthSuggestions = HealthWorkoutSuggestions.pending(
            candidates: candidates,
            ownBundleIdentifier: ownBundleIdentifier,
            ownSessionIds: Set(history.map(\.id)),
            logged: activities,
            dismissed: dismissed,
            asOf: now(),
            calendar: calendar
        )
    }

    /// Re-read the activities and replan today: the plan, the session on screen (or the Rest Day that
    /// now comes early) and the Consistency Score all reflect the change before the sheet closes.
    private func refreshAfterActivityChange() async {
        guard let existing = user else { return }
        if let fresh = try? await outsideActivityService.activities(from: nil, to: nil) {
            activities = fresh
        }
        let refreshed = (try? await userService.currentUser()) ?? existing
        user = refreshed
        healthSuggestions.removeAll { suggestion in activities.contains { $0.healthWorkoutId == suggestion.id } }
        let previousPlan = plan
        plan = (try? await workoutEngine.trainingPlan(
            user: refreshed,
            recentLogs: recentLogs,
            history: history,
            activities: activities,
            asOf: now()
        )) ?? plan
        if plan != previousPlan {
            // A new plan is a new day's work: the old rest choice and Different workout presses belonged
            // to the plan they were made on.
            clearRestChoice()
            variation = .none
        }
        if showsRestDay {
            workout = nil
        } else {
            try? await generate(user: refreshed)
        }
        await refreshInsights(for: refreshed, logs: history)
    }

    /// "Train anyway" on a Rest Day (US-TD05): forfeit the rest and build the next group's session. On a
    /// day the user chose to rest (M4), it takes that choice back. Kept for the day either way.
    func trainAnyway() async {
        guard let cached = user, showsRestDay else { return }
        let previous = todayChoices
        let choice: CoachProposal.RestChoice? = plan.isRest ? .trainAnyway : nil
        todayChoicesStore.update(on: todayKey) { $0.rest = choice }
        todayChoices.rest = choice
        errorMessage = nil
        do {
            let user = (try? await userService.currentUser()) ?? cached
            try await generate(user: user)
        } catch {
            todayChoicesStore.save(previous)
            todayChoices = previous
            errorMessage = "We couldn't build that session."
        }
    }

    /// Forgets today's rest choice once the plan it was made on has moved.
    private func clearRestChoice() {
        guard todayChoices.rest != nil else { return }
        todayChoicesStore.update(on: todayKey) { $0.rest = nil }
        todayChoices.rest = nil
    }

    /// Today's key in the choices store, and the day the screen follows (`followsCurrentDay`).
    var todayKey: String { TodayChoices.dayKey(for: now(), calendar: calendar) }

    /// The Rest Day's optional Recovery flow (US-TD05), built to start now: a short mobility-only session
    /// that neither moves the Rotation nor counts as a session. `nil` when it cannot be built. Starting it
    /// fresh overwrites a paused session exactly as Start does, so that session is given up here
    /// (`abandonResumableSessionForOverwrite()`).
    func recoveryWorkout() async -> Workout? {
        guard let user else { return nil }
        guard let workout = try? await workoutEngine.generateRecoveryWorkout(user: user, recentLogs: recentLogs),
              !workout.blocks.isEmpty else { return nil }
        await abandonResumableSessionForOverwrite()
        return workout
    }

    /// Re-read whether an abandoned session is resumable (US-K04). Called after the player closes, so
    /// a session the user just finished (the player cleared it) or abandoned (the player saved it) is
    /// reflected without a full reload. A no-op before a user has loaded.
    func refreshResumableSession() async {
        guard let user else { return }
        resumableSession = try? await activeSessionStore.load(for: user.id)
    }

    /// Discard the abandoned session so it is no longer offered (US-K04) - the user chose to let it
    /// go. Clears the store and the surfaced state. A no-op before a user has loaded.
    ///
    /// This is a **true give-up** of a resumable session, so it is where `session_abandoned` fires
    /// (US-T10) - not the player's mid-session dismiss, which is a pause the physical session can still
    /// be resumed and completed from. Emitting off the persisted snapshot (rather than in the player)
    /// is what keeps one physical session to a single terminal event across the resume path.
    func discardResumableSession() async {
        guard let user else { return }
        let abandoned = resumableSession
        try? await activeSessionStore.clear(for: user.id)
        resumableSession = nil
        if let abandoned { await emitSessionAbandoned(for: abandoned) }
    }

    /// The user tapped Start with a paused session still resumable: starting fresh overwrites that
    /// session in the store (keyed by the user's id, single slot), so the paused one is being given up
    /// (US-T10). Emit its `session_abandoned` off the persisted snapshot before the fresh player's
    /// first persist overwrites it, and drop it from the surfaced state so the Resume card clears. A
    /// no-op when nothing is resumable (the ordinary fresh start). Together with Discard this covers
    /// both true give-up paths, so a resumable session that never completes still emits exactly one
    /// terminal event rather than none.
    func abandonResumableSessionForOverwrite() async {
        guard let abandoned = resumableSession else { return }
        resumableSession = nil
        await emitSessionAbandoned(for: abandoned)
    }

    /// Emit `session_abandoned` for a resumable session the user has given up (US-T10). Both true
    /// give-up paths - Discard and overwrite - route through here, so the abandonment fires exactly
    /// once per given-up physical session and reads its coarse `abandon_point` and exercised-minutes
    /// straight off the persisted snapshot (the player that produced them is already gone). The
    /// emission goes through the sink **unconditionally** - consent (US-T06) is enforced inside the
    /// sink; its network delivery is independent, so the give-up UI never waits on it. A `nil` sink (previews /
    /// tests not exercising the funnel) simply skips it.
    private func emitSessionAbandoned(for state: ActiveSessionState) async {
        guard let analytics else { return }
        // The block the current step sits in maps to a coarse, non-identifying bucket. The index is
        // clamped exactly as the player clamps a restored position, so a truncated snapshot resolves
        // to a real slot rather than trapping; `.strength` (-> mainWork) is a purely defensive fallback.
        let category: ExerciseCategory
        if state.slots.isEmpty {
            category = .strength
        } else {
            let index = min(max(state.currentStepIndex, 0), state.slots.count - 1)
            category = state.slots[index].blockCategory
        }
        analytics.record(
            AnalyticsEvent(
                name: .sessionAbandoned,
                timestampMs: timestampMs(),
                properties: [
                    "completed_minutes": .int(state.exercisedMinutes ?? 0),
                    "abandon_point": .string(AbandonPoint(blockCategory: category).rawValue)
                ]
            )
        )
    }

    /// The current millisecond client timestamp off the injected clock (US-T09) - the same encoding
    /// `AnalyticsEvent` carries everywhere, with no raw `Date()` read.
    private func timestampMs() -> Int {
        Int(now().timeIntervalSince1970 * 1000)
    }

    /// Generate today's session at `selectedMinutes` from the cached engine inputs and the profile the
    /// caller hands in. Shared by the initial load and every chip regeneration so both take the
    /// identical path, and each supplies a profile it has just read - `load()` the one it fetched, a
    /// chip tap a fresh one, because the safety filters on it (the injury flags, US-AC08) are editable
    /// from Settings and from the coach's route while this screen is alive and a session built against
    /// a stale profile would still offer movements the user has just asked to work around. The
    /// requested minutes are captured before the engine await so a superseded, slower generation (an
    /// older chip tap still in flight) can never overwrite the session the latest selection produced.
    /// The Different workout request is captured the same way, so a slower press never lands over a
    /// newer one.
    private func generate(user: User) async throws {
        self.user = user
        let requested = selectedMinutes
        let requestedVariation = variation
        // Measure the generation call specifically (US-T09) - the injected clock read straddles only
        // the engine await, not the surrounding view work, so `generation_ms` stays planning-honest.
        // Clamped at 0 defensively, mirroring US-T08's `elapsed_seconds`, so a non-monotonic clock read
        // can never produce a negative latency.
        let generationStart = now()
        let generated = try await workoutEngine.generateWorkout(
            requestedMinutes: requested,
            user: user,
            recentLogs: recentLogs,
            history: history,
            activities: activities,
            sessionPolicy: policy,
            variation: requestedVariation,
            trainingDay: plan.trainingDay
        )
        let generationMs = max(0, Int(now().timeIntervalSince(generationStart) * 1000))
        guard requested == selectedMinutes, requestedVariation == variation else { return }
        let swapped = await todayChoices.applyingSwaps(
            to: generated, user: user, recentLogs: recentLogs, sessionPolicy: policy, engine: workoutEngine
        )
        guard requested == selectedMinutes, requestedVariation == variation else { return }
        workout = swapped
        lastGenerationMs = generationMs

        // Recompute the Variety Language line from the freshly generated session, so a duration chip
        // that shifts today's lead pillar never leaves the header describing a contrast this session
        // does not produce. Re-check the guard after the resolver await so a superseded, slower
        // generation cannot overwrite a newer selection's note.
        let note = await varietyLanguageResolver.note(for: generated, recentLogs: recentLogs, user: user)
        guard requested == selectedMinutes, requestedVariation == variation else { return }
        varietyNote = note
    }

    /// Today's session with the movements the user swapped out today (M4, `TodayChoices.swappedOut`)
    /// replaced by the engine's own substitute for each, exactly as the player's Swap picks one. A movement
    /// with no safe substitute stays.
    /// Store a fresh read of the full history and its recent window.
    private func setLogs(_ logs: [WorkoutLog]) {
        history = logs
        let lookback = calendar.date(byAdding: .day, value: -recentLogLookbackDays, to: now())
        recentLogs = lookback.map { start in logs.filter { $0.completedAt >= start } } ?? logs
    }

    /// How far back the engine's recent window reaches. Covers the Consistency Score window (8 weeks)
    /// with headroom. Shared with the Welcome Page so both read the same plan.
    static let recentLogLookbackDays = 70
    private var recentLogLookbackDays: Int { Self.recentLogLookbackDays }

    /// The duration shown before a user has loaded - a neutral mid-range default.
    private static let fallbackMinutes = 15
}
