import Foundation

/// The user aggregate (US-A03): the person, their onboarding profile, their earned
/// phase, their entitlement, and their forgiving consistency stats.
///
/// These are plain `Codable` value types, deliberately decoupled from persistence -
/// the CoreData layer (US-A04) converts to/from `CDUser`, storing the nested
/// `profile`/`subscription`/`consistency` (and the v6 `why`/`duration`/`coldStart`) as
/// JSON-encoded `Data`. The engine and views work only with these structs.

// MARK: - User

/// A Rep Today user. `id` is the stable record identity chosen during onboarding; `phase` is computed by the `PhaseEvaluator` and is
/// never user-selectable.
struct User: Codable, Equatable, Identifiable {
    /// Apple identifier at onboarding, or a local fallback. Later sign-in never changes this key.
    var id: String
    var displayName: String
    var createdAt: Date
    var profile: UserProfile
    /// Earned, deterministic phase. Starts at `.discipline` and ratchets to `.strength` once earned.
    var phase: Phase
    var subscription: Subscription
    var consistency: Consistency
    /// The user's stated motivation and its single allowed programming lever (US-D01).
    var why: Why = .empty
    /// The learned Default Duration surfaced on the Ready Screen (US-D01). A neutral
    /// placeholder here; onboarding (US-I01) seeds it from the user's answer.
    var duration: Duration = .seeded(minutes: 15)
    /// Cold-start state driving the cold-start strength lead and gentleness rails (US-D01). Fresh
    /// users start cold; the engine retires it after ~5 logged sessions (US-G04).
    var coldStart: ColdStart = .fresh
}

extension User {
    /// Returns this aggregate advanced to `earnedPhase` when that represents newly earned progress.
    /// Strength is a durable milestone: a later evaluator result of `.discipline` can never revoke it.
    func advancingPhase(to earnedPhase: Phase) -> User {
        guard phase == .discipline, earnedPhase == .strength else { return self }
        var advanced = self
        advanced.phase = .strength
        return advanced
    }
}

// MARK: - User.Why / Duration / ColdStart (v6, US-D01)

extension User {

    /// The user's stated motivation, captured once in onboarding (US-D01).
    ///
    /// `statement` is free text ("get on the floor with my grandkids"). `openingBias` is the
    /// **single** allowed *programming* effect of `why`: an optional pillar the engine may
    /// lean a session's opening toward. `why` never generates or otherwise overrides a
    /// session - the deterministic engine still assembles everything.
    struct Why: Codable, Equatable {
        /// Free-text motivation; empty for a skipped answer or a legacy (pre-v6) record.
        var statement: String
        /// The one lever `why` may move: an optional opening pillar bias.
        var openingBias: Pillar?

        /// A fresh/empty motivation: no statement, no bias. The documented default for a
        /// legacy user record that predates the `why` field.
        static let empty = Why(statement: "", openingBias: nil)
    }

    /// The user's learned session length (US-D01).
    ///
    /// `defaultMinutes` is what the Ready Screen offers and converges toward what the user
    /// actually completes; `onboardingSeedMinutes` is the one-time answer from onboarding;
    /// `completedDurationEWMA` is the exponentially-weighted average of completed durations
    /// the AI Programmer maintains (US-F04) and is nil until at least one session is logged.
    ///
    /// Every length here stays inside what Rep Today offers (the 30-minute cap, US-SC02): decoding
    /// (CoreData, a sync pull, any `Codable` path) and seeding snap both minute values to a length on
    /// offer and cap the EWMA at the longest, so a 45 or 60 stored before the cap reads as 30.
    struct Duration: Codable, Equatable {
        /// Shown on the Ready Screen; set to the duration the user actually completes.
        var defaultMinutes: Int
        /// The duration answered once during onboarding; the starting seed for `defaultMinutes`.
        var onboardingSeedMinutes: Int
        /// EWMA of completed durations; nil until at least one session is logged.
        var completedDurationEWMA: Double?

        /// Seeds a fresh Duration from an onboarding answer, so `defaultMinutes ==
        /// onboardingSeedMinutes` and there is no completed-duration history yet. Also the
        /// documented default for a legacy record (seeded from `profile.typicalAvailableMinutes`).
        /// The answer is snapped to a length on offer.
        static func seeded(minutes: Int) -> Duration {
            Duration(defaultMinutes: minutes, onboardingSeedMinutes: minutes, completedDurationEWMA: nil)
                .withinSessionLengths
        }

        /// This duration with both minute values snapped to a length on offer and the EWMA capped at
        /// the longest (`SessionLength`).
        var withinSessionLengths: Duration {
            Duration(
                defaultMinutes: SessionLength.snapped(defaultMinutes),
                onboardingSeedMinutes: SessionLength.snapped(onboardingSeedMinutes),
                completedDurationEWMA: completedDurationEWMA.map { min($0, Double(SessionLength.longest)) }
            )
        }
    }

    /// Cold-start state (US-D01). While `active`, the engine leads every day with strength
    /// (US-004, reversing the retired First-Week Contrast spread) and applies the capped Starting
    /// Difficulty and the Start Seed band/volume overrides
    /// (US-E04/US-G01/US-G02/US-O02); `sessionsLogged` increments per completed session and the
    /// engine flips `active` off after the handoff threshold (US-G04), after which staleness and
    /// Adaptive Overload drive sessions unassisted - with the single exception of
    /// `bandFloorAtHandoff` below, which keeps Step 5 from treating a chain the band hid as fresh.
    struct ColdStart: Codable, Equatable {
        /// Count of completed sessions during the cold-start window.
        var sessionsLogged: Int
        /// Whether cold-start overrides are still in effect.
        var active: Bool
        /// The Start Seed difficulty floor (US-O02) the cold-start week actually ran at, recorded
        /// once by `ColdStartHandoff` at the moment the band retires. `nil` means no banded cold
        /// start ever ran for this user - they are still inside the window, their record predates
        /// US-O02, or their contract carried the neutral floor - and Step 5 then withholds nothing.
        ///
        /// This is deliberately recorded rather than re-derived: the engine's `recentLogs` window is
        /// bounded (70 days), so the cold-start sessions that produced the band age out, and a
        /// derivation would silently start reporting a band the user never lived through. See
        /// `ColdStartOverride.withheldByStartSeed`.
        var bandFloorAtHandoff: Int?

        /// The contract's un-eased Start Seed floor *aim*, recorded beside `bandFloorAtHandoff` at the
        /// same moment. It exists so a `tooHard` rating that lands after the handoff - the retiring
        /// session is always rated on the completion screen, i.e. after the log is already written -
        /// can re-resolve `bandFloorAtHandoff` exactly from the aim and the now-rated cold-start
        /// sessions, instead of guessing at a step size. `nil` exactly when `bandFloorAtHandoff` is.
        var bandAimAtHandoff: Int?

        /// A brand-new user: no sessions logged yet, cold-start active, no band retired. The
        /// documented default for a legacy record that predates the `coldStart` field.
        static let fresh = ColdStart(sessionsLogged: 0, active: true)
    }
}

extension User.Duration {
    /// Decodes the stored values and snaps them (`withinSessionLengths`), so no reader ever sees a
    /// length longer than Rep Today offers. Declared in an extension to keep the memberwise initializer.
    init(from decoder: Decoder) throws {
        self = try Stored(from: decoder).duration.withinSessionLengths
    }

    /// The values exactly as a record holds them, before the snap: read only to tell whether a record
    /// still holds a length the snap changes, so the persistence layer rewrites it once and its account
    /// copy reads at most 30 too (`CoreDataUserService.currentUser()`, a sync pull).
    struct Stored: Decodable {
        var defaultMinutes: Int
        var onboardingSeedMinutes: Int
        var completedDurationEWMA: Double?

        var duration: User.Duration {
            User.Duration(
                defaultMinutes: defaultMinutes,
                onboardingSeedMinutes: onboardingSeedMinutes,
                completedDurationEWMA: completedDurationEWMA
            )
        }

        /// Whether snapping changes what is stored.
        var needsSnap: Bool { duration != duration.withinSessionLengths }
    }
}

// MARK: - UserProfile

/// The onboarding answers that personalize session generation. Captured once in the
/// minimal onboarding flow (US-E01) and editable later.
struct UserProfile: Codable, Equatable {
    /// The age as it was given. Read it through `User.age(asOf:)`, which adds the years since.
    var age: Int
    /// When `age` was given, when that was after the profile was made; `nil` means `User.createdAt`.
    /// Optional, so a profile stored before it existed decodes unchanged.
    var ageRecordedAt: Date? = nil
    var sex: Sex
    var heightCm: Double
    var weightKg: Double
    var fitnessLevel: FitnessLevel
    /// The body parts the user wants to improve (decision 20), in canonical order; empty when they chose
    /// none. Replaces the never-read goal list (`primaryGoal`), so a profile stored before Focus Areas
    /// decodes with none.
    var focusAreas: [FocusArea] = []
    /// "Do you sit 6+ hours most days?" - the desk-worker signal. Since US-M03 it *biases* bookend
    /// selection toward posture/hip openers (`SessionAssembly.postureHipLean`), never sizing any block:
    /// US-M01 retired the Movement Practice mobility block it used to size, so it is a pure ordering
    /// preference on the warm-up/cooldown pools and can never reintroduce a mobility middle block.
    var sitsLong: Bool
    /// Injury tags (e.g. `"lower_back"`, `"knees"`) used to filter the exercise pool.
    var injuries: [String]
    /// The duration the user usually has, used to auto-generate today's session.
    var typicalAvailableMinutes: Int
    /// The user's explicit Trainer choice (US-TP03), or `nil` when they never chose - which means
    /// "derive it from `sex`" (`Trainer.effective(for:)`). Kept on the synced profile so it follows the
    /// user across devices and is erased with the account. Optional with a `nil` default, so a profile
    /// persisted before it existed decodes unchanged, and a build without it ignores the key.
    /// Written only through `UserServiceProtocol.saveTrainerChoice(_:)`.
    var trainer: Trainer? = nil
    /// The catalog id of the move the user's Goal Plan climbs toward (M5), or `nil` when they have none. It
    /// lives on the synced profile for the same reasons as `trainer`, and only `GoalPlan` reads it: no
    /// session is built from it (ADR-0029). A build that does not know a later catalog's id shows no goal
    /// and keeps the id. Written only through `UserServiceProtocol.saveGoal(_:)`.
    var goalExerciseId: String? = nil

    init(
        age: Int,
        sex: Sex,
        heightCm: Double,
        weightKg: Double,
        fitnessLevel: FitnessLevel,
        focusAreas: [FocusArea] = [],
        sitsLong: Bool,
        injuries: [String],
        typicalAvailableMinutes: Int,
        trainer: Trainer? = nil,
        goalExerciseId: String? = nil
    ) {
        self.age = age
        self.sex = sex
        self.heightCm = heightCm
        self.weightKg = weightKg
        self.fitnessLevel = fitnessLevel
        self.focusAreas = focusAreas.canonicallyOrdered
        self.sitsLong = sitsLong
        self.injuries = injuries
        self.typicalAvailableMinutes = typicalAvailableMinutes
        self.trainer = trainer
        self.goalExerciseId = goalExerciseId
    }
}

// MARK: - UserProfile coding

extension UserProfile {
    private enum CodingKeys: String, CodingKey {
        case age, ageRecordedAt, sex, heightCm, weightKg, fitnessLevel, focusAreas, sitsLong, injuries, typicalAvailableMinutes, trainer, goalExerciseId
        /// The retired goal field (`PrimaryGoal`, replaced by Focus Areas in M2).
        case legacyPrimaryGoal = "primaryGoal"
    }

    /// The value written under the retired `primaryGoal` key. A build from before Focus Areas requires
    /// that key to decode a profile, and account sync can hand this record to such a build on another
    /// device, so every profile keeps carrying it. Its value was never read by the engine.
    static let legacyPrimaryGoalValue = "stay_active"

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        age = try container.decode(Int.self, forKey: .age)
        ageRecordedAt = try container.decodeIfPresent(Date.self, forKey: .ageRecordedAt)
        sex = try container.decode(Sex.self, forKey: .sex)
        heightCm = try container.decode(Double.self, forKey: .heightCm)
        weightKg = try container.decode(Double.self, forKey: .weightKg)
        fitnessLevel = try container.decode(FitnessLevel.self, forKey: .fitnessLevel)
        // A Focus Area a later build adds is dropped rather than failing the whole profile.
        let rawAreas = try container.decodeIfPresent([String].self, forKey: .focusAreas) ?? []
        focusAreas = rawAreas.compactMap(FocusArea.init(rawValue:)).canonicallyOrdered
        sitsLong = try container.decode(Bool.self, forKey: .sitsLong)
        injuries = try container.decode([String].self, forKey: .injuries)
        typicalAvailableMinutes = try container.decode(Int.self, forKey: .typicalAvailableMinutes)
        trainer = try container.decodeIfPresent(Trainer.self, forKey: .trainer)
        goalExerciseId = try container.decodeIfPresent(String.self, forKey: .goalExerciseId)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(age, forKey: .age)
        try container.encodeIfPresent(ageRecordedAt, forKey: .ageRecordedAt)
        try container.encode(sex, forKey: .sex)
        try container.encode(heightCm, forKey: .heightCm)
        try container.encode(weightKg, forKey: .weightKg)
        try container.encode(fitnessLevel, forKey: .fitnessLevel)
        try container.encode(focusAreas, forKey: .focusAreas)
        try container.encode(Self.legacyPrimaryGoalValue, forKey: .legacyPrimaryGoal)
        try container.encode(sitsLong, forKey: .sitsLong)
        try container.encode(injuries, forKey: .injuries)
        try container.encode(typicalAvailableMinutes, forKey: .typicalAvailableMinutes)
        try container.encodeIfPresent(trainer, forKey: .trainer)
        try container.encodeIfPresent(goalExerciseId, forKey: .goalExerciseId)
    }
}

// MARK: - Consistency

/// The forgiving, rolling measure of showing up (US-D01). There is no streak to break
/// and no XP - a single miss dents `score` but never zeroes it, and a 5-minute session
/// counts as a full show-up. `longestChain` is surfaced as earned pride, never a threat.
struct Consistency: Codable, Equatable {
    /// Sessions that make a full week (`ConsistencyScore.defaultWeeklyGoal`, 2 since ADR-0037).
    var weeklyGoal: Int
    /// Rolling 0-100 weighted average of weekly adherence.
    var score: Double
    var workoutsThisWeek: Int
    /// Longest run of consecutive on-goal weeks ever achieved.
    var longestChain: Int
    var totalWorkoutsCompleted: Int
    var totalMinutesExercised: Int
    /// Which weekly-goal rule wrote `weeklyGoal`: `legacyWeeklyGoalRevision` for a record saved before
    /// ADR-0037, `currentWeeklyGoalRevision` since. It separates the 3 every account was given before
    /// ADR-0037, which reads as 2, from a 3 a later setting lets a user choose, which must stay 3.
    var weeklyGoalRevision: Int = Consistency.currentWeeklyGoalRevision

    /// A record saved before ADR-0037 carries no revision.
    static let legacyWeeklyGoalRevision = 0
    /// ADR-0037: two sessions make a full week.
    static let currentWeeklyGoalRevision = 1
    /// The goal every account was given before ADR-0037. No screen ever let a user pick another.
    static let legacyDefaultWeeklyGoal = 3

    /// Whether this record still has to be saved under the current rule, so the copy on the account
    /// (which the Coach reads) moves too. The app-open reconciliation saves it (`StrengthGraduationViewModel`).
    var needsWeeklyGoalMove: Bool { weeklyGoalRevision < Self.currentWeeklyGoalRevision }

    init(
        weeklyGoal: Int,
        score: Double,
        workoutsThisWeek: Int,
        longestChain: Int,
        totalWorkoutsCompleted: Int,
        totalMinutesExercised: Int,
        weeklyGoalRevision: Int = Consistency.currentWeeklyGoalRevision
    ) {
        self.weeklyGoal = weeklyGoal
        self.score = score
        self.workoutsThisWeek = workoutsThisWeek
        self.longestChain = longestChain
        self.totalWorkoutsCompleted = totalWorkoutsCompleted
        self.totalMinutesExercised = totalMinutesExercised
        self.weeklyGoalRevision = weeklyGoalRevision
    }

    private enum CodingKeys: String, CodingKey {
        case weeklyGoal, score, workoutsThisWeek, longestChain, totalWorkoutsCompleted, totalMinutesExercised
        case weeklyGoalRevision
    }

    /// A record saved before ADR-0037 reads its weekly goal of 3 as 2 from the moment it is decoded, so every
    /// reader - the score, the phase gate, the Goal Plan - agrees before the moved record is saved. It keeps
    /// its legacy revision until it is saved under the current rule. The same rule runs on the server
    /// (`convex/coachPrompt.ts`), which reads records an older app may still write.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let revision = try container.decodeIfPresent(Int.self, forKey: .weeklyGoalRevision) ?? Self.legacyWeeklyGoalRevision
        let storedGoal = try container.decode(Int.self, forKey: .weeklyGoal)
        weeklyGoal = revision < Self.currentWeeklyGoalRevision && storedGoal == Self.legacyDefaultWeeklyGoal
            ? ConsistencyScore.defaultWeeklyGoal
            : storedGoal
        score = try container.decode(Double.self, forKey: .score)
        workoutsThisWeek = try container.decode(Int.self, forKey: .workoutsThisWeek)
        longestChain = try container.decode(Int.self, forKey: .longestChain)
        totalWorkoutsCompleted = try container.decode(Int.self, forKey: .totalWorkoutsCompleted)
        totalMinutesExercised = try container.decode(Int.self, forKey: .totalMinutesExercised)
        weeklyGoalRevision = revision
    }
}

// MARK: - Subscription

/// The user's entitlement. The core loop is free and unlimited forever; `premium`
/// only unlocks the depth layer. Dates are nil when not applicable (e.g. a free user
/// has no `expiresAt`).
struct Subscription: Codable, Equatable {
    var tier: SubscriptionTier
    var provider: SubscriptionProvider
    var expiresAt: Date?
    var trialEndsAt: Date?

    /// The free tier - unlimited core workouts forever, no expiry. The default entitlement for a
    /// user who has never purchased, and what the real StoreKit service (US-N04) resolves to when
    /// there is no active premium entitlement.
    static let free = Subscription(tier: .free, provider: .apple, expiresAt: nil, trialEndsAt: nil)
}

/// Signed StoreKit identity and lifecycle facts carried with a Premium grant. The session authority
/// uses the original transaction id as the chain boundary and the remaining signed dates/ids to order
/// grants and invalidations without comparing unrelated plans by expiry alone.
struct SubscriptionGrantProvenance: Equatable, Sendable {
    let transactionID: UInt64
    let originalTransactionID: UInt64
    let productID: String
    let purchasedAt: Date
    let expiresAt: Date?
    let revokedAt: Date?
}

/// An entitlement plus its verified StoreKit provenance when the live service can supply it. Protocol
/// defaults and mocks may omit provenance; production purchase, restore, and current-entitlement reads
/// preserve it across the paywall-to-authority boundary.
struct SubscriptionGrant: Equatable {
    let subscription: Subscription
    let provenance: SubscriptionGrantProvenance?

    init(subscription: Subscription, provenance: SubscriptionGrantProvenance? = nil) {
        self.subscription = subscription
        self.provenance = provenance
    }
}

/// The outcome of a paywall purchase attempt (US-N04), surfaced to the view model so it can tell a
/// resolved purchase (granted, or an unchanged entitlement after a silent user-cancel) apart from a
/// still-pending one awaiting external approval (e.g. Ask to Buy). Keeping the pending case distinct
/// lets the paywall reassure the user instead of leaving the Buy tap looking like nothing happened.
enum PurchaseOutcome: Equatable {
    /// The purchase flow finished: the grant carries the resulting entitlement (Premium on success,
    /// unchanged - typically `.free` - after a user-cancel) and any verified StoreKit provenance.
    case resolved(SubscriptionGrant)
    /// The purchase is deferred, awaiting external approval; the entitlement is unchanged for now and
    /// will be picked up out-of-band once approved.
    case pending

    static func resolved(_ subscription: Subscription) -> PurchaseOutcome {
        .resolved(SubscriptionGrant(subscription: subscription))
    }
}
