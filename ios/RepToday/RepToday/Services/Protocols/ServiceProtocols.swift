import Foundation

/// The authorization state Rep Today needs from HealthKit.
///
/// This mirrors the *sharing* authorization the real `HealthKitService` (US-N03) reports - the one
/// HealthKit discloses; read access for the opt-in workout suggestions (US-HO05) is never reported.
/// `MockHealthKitService` returns `.notDetermined`.
enum HealthKitAuthorizationStatus: Equatable {
    case notDetermined
    case sharingDenied
    case sharingAuthorized
}

/// Loads and queries the bundled exercise catalog.
///
/// The implementation loads `Exercises.json` once, integrity-checks it (US-B02), and caches
/// the result; a malformed library fails loudly at load rather than producing subtly wrong
/// sessions later. The query helpers are the surface the engine (Epic C) builds sessions from.
protocol ExerciseServiceProtocol {
    func exercises() async throws -> [Exercise]
    func exercise(id: String) async throws -> Exercise?
    func exercises(for pillar: Pillar) async throws -> [Exercise]
    func exercises(for movementPattern: MovementPattern) async throws -> [Exercise]
    func exercises(for phase: Phase) async throws -> [Exercise]
    /// Movements whose `difficulty` falls inside `range`. Not an access rule: who may get a movement is
    /// `MovementAccess` (ADR-0007).
    func exercises(inDifficultyRange range: ClosedRange<Int>) async throws -> [Exercise]
    /// The next movement up the progression chain from the exercise with `id`, or `nil` when
    /// `id` is unknown or already sits at the top of its chain.
    func nextInChain(after id: String) async throws -> Exercise?
}

/// Generates complete workouts and deterministic in-session swaps.
protocol WorkoutEngineProtocol {
    /// Assembles a complete session. `sessionPolicy` is the per-user program the engine runs
    /// on (US-D04 seam): `SessionPolicy.default` reproduces pre-policy behavior exactly, and
    /// the policy's levers are threaded into the pipeline's Steps 2/5/6 by
    /// `SessionAssembly.assemble` (US-E03). `variation` is the Ready Screen's **Different workout**
    /// request: the moves earlier presses already showed, ranked behind their alternatives
    /// (`SessionVariation`). `.none` is the default session.
    func generateWorkout(
        requestedMinutes: Int,
        user: User,
        recentLogs: [WorkoutLog],
        sessionPolicy: SessionPolicy,
        variation: SessionVariation
    ) async throws -> Workout

    /// Assembles a complete session for `trainingDay` (ADR-0012); `nil` lets the Rotation decide. Today
    /// passes the Rest Day's "Train anyway" group here. `history` is the full log history the Rotation
    /// replays (a Cycle reaches back past any bounded window) together with the logged Outside
    /// `activities` (decision 21), and the Return reads it for the time since the last session and for the
    /// rhythm of a window too sparse to show one; every other step reads `recentLogs`.
    func generateWorkout(
        requestedMinutes: Int,
        user: User,
        recentLogs: [WorkoutLog],
        history: [WorkoutLog],
        activities: [OutsideActivity],
        sessionPolicy: SessionPolicy,
        variation: SessionVariation,
        trainingDay: TrainingDay?
    ) async throws -> Workout

    /// Today's place in the Rotation for `user` (ADR-0012): a Training Day, or a Rest Day after a
    /// completed Cycle, replayed over the full log `history` and the logged Outside `activities`
    /// (decision 21). Days the user cannot train at all are passed over.
    func trainingPlan(
        user: User,
        recentLogs: [WorkoutLog],
        history: [WorkoutLog],
        activities: [OutsideActivity],
        asOf: Date
    ) async throws -> TrainingPlan

    /// The Cycle strip the Welcome Page shows (decision 19), read exactly as `trainingPlan` reads the
    /// Rotation.
    func cycleSteps(
        user: User,
        recentLogs: [WorkoutLog],
        history: [WorkoutLog],
        activities: [OutsideActivity],
        asOf: Date
    ) async throws -> [CycleStep]

    /// The Rest Day's optional Recovery flow (US-TD05): a short, mobility-only session that neither
    /// advances the Rotation nor counts as a session.
    func generateRecoveryWorkout(user: User, recentLogs: [WorkoutLog]) async throws -> Workout

    /// Resolves a deterministic substitute for one prescribed slot (US-C08), or `.noAlternative`
    /// when no safe, equivalent, in-budget movement exists - never an unsafe or off-pattern pick.
    ///
    /// `sessionPolicy` is the same program the session was generated against, so the substitute is
    /// sized by the same Step 6 levers as the rest of the lineup - `progressionRate`, the cold-start
    /// Start Seed (US-O02, at the assembler's own strength/primal scope), `varietyWindow`, and the
    /// Return / Re-entry Ramp ease (US-E06, read off the session's own `wasReturn` stamp rather than
    /// re-derived against a fresh clock) - instead of silently reverting to the neutral defaults.
    func swapExercise(
        _ prescription: PrescribedExercise,
        in workout: Workout,
        user: User,
        recentLogs: [WorkoutLog],
        sessionPolicy: SessionPolicy
    ) async throws -> SwapOutcome
}

extension WorkoutEngineProtocol {
    /// A test double that predates Training Days ignores the requested day.
    func generateWorkout(
        requestedMinutes: Int,
        user: User,
        recentLogs: [WorkoutLog],
        history: [WorkoutLog],
        activities: [OutsideActivity],
        sessionPolicy: SessionPolicy,
        variation: SessionVariation,
        trainingDay: TrainingDay?
    ) async throws -> Workout {
        try await generateWorkout(
            requestedMinutes: requestedMinutes,
            user: user,
            recentLogs: recentLogs,
            sessionPolicy: sessionPolicy,
            variation: variation
        )
    }

    /// A test double that predates Training Days follows the Rotation over every group.
    func trainingPlan(
        user: User,
        recentLogs: [WorkoutLog],
        history: [WorkoutLog],
        activities: [OutsideActivity],
        asOf: Date
    ) async throws -> TrainingPlan {
        TrainingRotation.plan(logs: history, activities: activities, asOf: asOf)
    }

    /// A test double that predates the Welcome Page follows the Rotation over every group.
    func cycleSteps(
        user: User,
        recentLogs: [WorkoutLog],
        history: [WorkoutLog],
        activities: [OutsideActivity],
        asOf: Date
    ) async throws -> [CycleStep] {
        TrainingRotation.cycleSteps(logs: history, activities: activities, asOf: asOf)
    }

    /// A test double that predates the Recovery flow has none to offer.
    func generateRecoveryWorkout(user: User, recentLogs: [WorkoutLog]) async throws -> Workout {
        Workout(id: UUID(), createdAt: Date(timeIntervalSince1970: 0), shape: .singleFocus, requestedMinutes: 5, blocks: [])
    }
}

/// Reads, re-programs, and detects triggers for the per-user Session Policy - the single seam
/// between the AI Programmer (Epic F) and the engine (Epic E).
///
/// The Programmer *writes* a policy and the engine *reads* one; they never otherwise touch, so
/// swapping the mock for the real deterministic Programmer is a one-line change in
/// `ServiceContainer`. The policy is always valid: before the Programmer has ever run,
/// `currentPolicy(for:)` returns `SessionPolicy.default`, so the engine generates sessions
/// offline from day one.
protocol SessionPolicyServiceProtocol {
    /// The policy currently in force for `user` - always valid, `SessionPolicy.default` until
    /// the Programmer has written one (US-D03).
    func currentPolicy(for user: User) async throws -> SessionPolicy

    /// Seeds and persists the starting policy for a freshly onboarded user (US-I01/US-G01):
    /// the neutral `SessionPolicy.default` with a cold-start contract layered on - Starting
    /// Difficulty capped from `user.profile.fitnessLevel` and the cold-start strength lead forced on (US-004).
    /// Onboarding calls this once, before the first session is generated, so the engine's Step 0
    /// cold-start overrides (US-E04) apply from session one and the contract survives to the next
    /// open. Returns the seeded policy so the caller can generate the first session against it
    /// without a second read.
    func seedInitialPolicy(for user: User) async throws -> SessionPolicy

    /// Writes and returns a fresh policy in response to `trigger`, reading `recentLogs` for
    /// context (US-F03). The version increments and the change is felt on the next open, never
    /// mid-session.
    func reprogram(
        user: User,
        recentLogs: [WorkoutLog],
        trigger: ReprogramTrigger
    ) async throws -> SessionPolicy

    /// The re-program triggers due as of `asOf`, in precedence order (US-F01). Pure and
    /// deterministic for a given `(user, recentLogs, history, asOf)` - the clock is passed in, never
    /// read inside the logic. `history` is the whole log history, which the Return reads the time since
    /// the last session and a sparse window's rhythm from, exactly as the engine does
    /// (`ReturnOverride.isReturn`).
    func dueTriggers(
        user: User,
        recentLogs: [WorkoutLog],
        history: [WorkoutLog],
        asOf: Date
    ) async throws -> [ReprogramTrigger]
}

/// Calculates the forgiving consistency score from completed workouts.
protocol ConsistencyServiceProtocol {
    func consistency(for logs: [WorkoutLog], weeklyGoal: Int) async throws -> Consistency
    /// The score with each logged Outside Activity counted as showing up (US-HO04).
    func consistency(for logs: [WorkoutLog], activities: [OutsideActivity], weeklyGoal: Int) async throws -> Consistency
    func updatedConsistency(after log: WorkoutLog, user: User, recentLogs: [WorkoutLog]) async throws -> Consistency
}

extension ConsistencyServiceProtocol {
    /// A test double that predates Outside Activities scores the sessions alone.
    func consistency(for logs: [WorkoutLog], activities: [OutsideActivity], weeklyGoal: Int) async throws -> Consistency {
        try await consistency(for: logs, weeklyGoal: weeklyGoal)
    }
}

/// Evaluates which journey phase a user has earned.
protocol PhaseServiceProtocol {
    func phase(for user: User, recentLogs: [WorkoutLog]) async throws -> Phase

    /// The component earn signals behind that decision (US-SP04): weeks-sustained and per-foundation
    /// cleared flags, from the *same* `PhaseEvaluator` logic `phase(for:recentLogs:)` gates on, so a
    /// progress surface shows exactly what the gate decides. `hasEarnedStrength` on the result equals
    /// `phase(for:recentLogs:) == .strength`.
    func progress(for user: User, recentLogs: [WorkoutLog]) async throws -> PhaseProgress
}

/// Reads and writes the current user aggregate.
protocol UserServiceProtocol {
    func currentUser() async throws -> User?
    /// Upserts the whole aggregate while preserving any higher phase already persisted for this user.
    func save(_ user: User) async throws
    /// Atomically advances only the matching user's phase. Never downgrades or overwrites other fields.
    @discardableResult
    func advancePhase(to earnedPhase: Phase, for userId: String) async throws -> User?
    /// Atomically replaces only the matching user's session length with what `change` makes of the stored
    /// one. Never creates a user or overwrites other fields.
    ///
    /// - Returns: the stored length before and after, or `nil` when that user is not stored.
    func updateDuration(
        for userId: String,
        _ change: @escaping @Sendable (User.Duration) -> User.Duration
    ) async throws -> (before: User.Duration, after: User.Duration)?
    func deleteCurrentUser() async throws
}

extension UserServiceProtocol {
    /// For the in-memory services of tests and previews, which only read and save a whole user: not
    /// atomic. `CoreDataUserService` has its own.
    func updateDuration(
        for userId: String,
        _ change: @escaping @Sendable (User.Duration) -> User.Duration
    ) async throws -> (before: User.Duration, after: User.Duration)? {
        guard var user = try await currentUser(), user.id == userId else { return nil }
        let before = user.duration
        user.duration = change(before)
        if user.duration != before { try await save(user) }
        return (before, user.duration)
    }
}

/// Reads and writes completed workout logs.
protocol WorkoutLogServiceProtocol {
    func workoutLogs(from startDate: Date?, to endDate: Date?) async throws -> [WorkoutLog]
    func save(_ log: WorkoutLog) async throws
    func deleteLog(id: UUID) async throws
    /// Bulk-deletes every workout log for account deletion (US-AD02/US-AD03), then saves. It queues
    /// nothing for sync: account deletion removes the server copy itself. Rep Today has exactly one local user and
    /// `CDWorkoutLog` carries no owner column, so this clears the whole history without needing a
    /// decodable user id - matching its sibling teardown deletes (`SessionPolicyStore.deleteAll()`,
    /// `ActiveSessionStore.clearAll()`). A no-op (never an error) when there are no logs.
    func deleteAllLogs() async throws
}

/// Reads and writes logged Outside Activities (US-HO04): workouts done outside Rep Today that count as
/// showing up and give the group they worked a day off.
protocol OutsideActivityServiceProtocol {
    /// Activities whose `date` falls in `[startDate, endDate)`, oldest first; a `nil` bound is open.
    func activities(from startDate: Date?, to endDate: Date?) async throws -> [OutsideActivity]
    /// Inserts, or updates in place by `id`.
    func save(_ activity: OutsideActivity) async throws
    func delete(id: UUID) async throws
    /// Bulk-deletes every activity for account deletion. A no-op (never an error) when there are none.
    func deleteAll() async throws
}

/// Coordinates HealthKit authorization and workout writes.
protocol HealthKitServiceProtocol {
    func authorizationStatus() async throws -> HealthKitAuthorizationStatus
    func requestAuthorization() async throws -> HealthKitAuthorizationStatus
    func saveWorkoutLog(_ log: WorkoutLog, user: User) async throws
    /// Asks for read access to workouts (US-HO05). Called only when the user turns on Apple Health
    /// suggestions; HealthKit never reports whether read access was granted.
    func requestWorkoutReadAuthorization() async throws
    /// Workouts recorded in Health that started at or after `since`, from every source. The caller
    /// filters out Rep Today's own (`HealthWorkoutSuggestions`). Empty when Health is unavailable or read
    /// access was not granted.
    func recentWorkouts(since: Date) async throws -> [HealthWorkoutCandidate]
}

extension HealthKitServiceProtocol {
    /// A test double that predates Health suggestions asks for nothing.
    func requestWorkoutReadAuthorization() async throws {}

    /// A test double that predates Health suggestions has no workouts to suggest.
    func recentWorkouts(since: Date) async throws -> [HealthWorkoutCandidate] { [] }
}

/// Reads and refreshes premium entitlement state, and drives the paywall (US-N04).
///
/// The entitlement methods resolve the local premium state that gates the US-M02 depth layer; the
/// `*Grant` variants also preserve verified transaction provenance for the application-session
/// authority shared by Premium surfaces. The free tier is unlimited core workouts forever, so
/// nothing here ever gates the core loop. The paywall methods load purchasable plans and buy a
/// selected one; `purchasePremium()` is the plan-agnostic convenience (the primary monthly plan).
protocol SubscriptionServiceProtocol {
    func currentSubscription() async throws -> Subscription
    func currentSubscriptionGrant() async throws -> SubscriptionGrant
    func refreshEntitlements() async throws -> Subscription
    /// The purchasable premium plans for the paywall, priced and ordered (monthly first).
    func premiumPlans() async throws -> [SubscriptionPlan]
    /// Purchase a specific plan chosen on the paywall; returns the outcome so the paywall can tell a
    /// resolved purchase apart from one still awaiting approval (Ask to Buy).
    func purchase(_ plan: SubscriptionPlan) async throws -> PurchaseOutcome
    /// The same purchase carrying the signed-in account's App Store token, so Apple names the account in
    /// the subscription's notifications and the Coach's server-side entitlement follows it (M4, US-CA02).
    func purchase(_ plan: SubscriptionPlan, appAccountToken: UUID?) async throws -> PurchaseOutcome
    /// The signed transactions (`jwsRepresentation`) behind the current Premium entitlements, which the
    /// app sends after a purchase and on Restore Purchases to link the subscription to the account (M4).
    func premiumTransactionJWS() async -> [String]
    func purchasePremium() async throws -> Subscription
    func restorePurchases() async throws -> Subscription
    func restorePurchaseGrant() async throws -> SubscriptionGrant
    /// Begin observing StoreKit's out-of-band transaction updates (auto-renewals, refunds,
    /// cross-device purchases, deferred Ask-to-Buy approvals), finishing each so it never lingers
    /// in the queue. The real implementation reduces verified subscription updates into the shared
    /// application-session Premium authority and separately observes the verified first paid renewal
    /// after an introductory free trial for `subscribe` telemetry. Called once at launch, retained for
    /// the app's lifetime. Never gates the core loop; the mock and any StoreKit-free implementation
    /// default to an immediately-completing no-op.
    @discardableResult
    func startObservingTransactions() -> Task<Void, Never>
}

extension SubscriptionServiceProtocol {
    func currentSubscriptionGrant() async throws -> SubscriptionGrant {
        SubscriptionGrant(subscription: try await currentSubscription())
    }

    func restorePurchaseGrant() async throws -> SubscriptionGrant {
        SubscriptionGrant(subscription: try await restorePurchases())
    }

    /// A service that predates accounts purchases without a token.
    func purchase(_ plan: SubscriptionPlan, appAccountToken: UUID?) async throws -> PurchaseOutcome {
        try await purchase(plan)
    }

    /// A service that predates accounts has no signed transactions to offer.
    func premiumTransactionJWS() async -> [String] { [] }

    /// Default no-op listener: only the real StoreKit service (US-N04) overrides this, so mocks,
    /// previews, and test stubs stay StoreKit-free and deterministic.
    @discardableResult
    func startObservingTransactions() -> Task<Void, Never> { Task {} }
}

/// Records anonymous product-telemetry events (US-T02).
///
/// The single emission method is the funnel-instrumentation seam: every later story emits the 13
/// pre-registered events (the event-metric schema) through this one interface, and
/// tests assert on `MockAnalyticsService`'s in-memory record with no network. `record(_:)` is
/// synchronous and never throws: the live service checks consent, transfers ownership to a bounded
/// in-memory acceptance buffer, and acquires background execution before returning. Encoding,
/// durable persistence, retry, and network delivery proceed asynchronously. A failed, slow,
/// offline, or interrupted operation is swallowed, retained only within the live service's bounds,
/// and never surfaced to a caller or allowed to gate the core loop. The first production caller
/// landed in US-T07 - `RepTodayApp.init()` emits the three app-entry events through
/// `AppEntryTelemetry` - and the other 10 of the 13 emission sites landed across US-T08 through
/// US-T12, so all 13 events now have their emission sites;
/// US-T06's `#if DEBUG`, launch-argument-gated `TelemetryUITestHarness` also calls this, with its
/// events intercepted in process.
///
/// **A call site never checks consent.** The user's opt-out (US-T06, `AppState.analyticsEnabled`)
/// is enforced inside `LiveAnalyticsService.record(_:)`, which re-reads it per emission, so an
/// emission site calls this unconditionally and an opted-out install simply produces no request.
/// Re-reading the flag at a call site would be a second gate that could disagree with the first.
/// `MockAnalyticsService` deliberately has no gate at all: it records everything, because a test
/// asserting on emission wants the event, not the consent decision.
///
/// That rule says where the one gate lives; it does not make the gate structural. Consent is
/// enforced inside `LiveAnalyticsService.record(_:)`, so the privacy invariant is a property of
/// **that implementation** rather than of this protocol: a second emitting sink would have to
/// re-implement it from memory, and neither the type system nor any existing test would catch its
/// absence. The rule above still stands either way - a call site must not check consent itself, and
/// none of this is a hint to start. The trigger is written as a condition to check rather than a
/// caveat, so a reader can answer it by looking instead of by judgement: **count the emitting
/// conformers of this protocol.** Today there is exactly one. `NoOpAnalyticsService` discards,
/// `MockAnalyticsService` records in memory, and the Debug-only probe harness intercepts in process,
/// so none of them can reach the network. If that count is ever greater than one while the gate
/// still lives inside a concrete sink - a batching queue, a retry wrapper, a secondary transport -
/// the decorator is already overdue: the gate moves to a `ConsentGatedAnalyticsService` applied once
/// in `ServiceContainer.live`, so it holds for any sink rather than for one. A trigger that depends
/// on somebody noticing a defect is the weaker kind, which is why this one is a count. The item is
/// filed in firstmate's work queue as well, so the sequencing does not rest on this paragraph.
protocol AnalyticsServiceProtocol {
    func record(_ event: AnalyticsEvent)
    /// Gives a durable live sink a bounded recovery opportunity on foreground/relaunch. Mocks and
    /// inert sinks use the default no-op.
    func resumePendingDelivery() async
    /// Reconciles/cancels pending work after `AppState` persists a consent change. The live sink
    /// re-reads the authoritative gate and generation; the argument is deliberately not duplicated.
    func analyticsConsentDidChange() async
}

extension AnalyticsServiceProtocol {
    func resumePendingDelivery() async {}
    func analyticsConsentDidChange() async {}
}

/// Handles Sign in with Apple identity.
protocol AuthServiceProtocol {
    func currentUserIdentifier() async throws -> String?
    func signInWithApple() async throws -> String
    /// Persists an externally-obtained Sign in with Apple identifier (e.g. from the official
    /// `SignInWithAppleButton`'s completion). This stores only a credential; onboarding may key a
    /// new user by it, while post-onboarding callers must preserve the existing record identity.
    func completeSignIn(identifier: String) async throws
    func signOut() async throws
}
