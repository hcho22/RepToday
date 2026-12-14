import Foundation
import Observation

/// The top-level app routes controlled by `AppState`: Today, Coach (M4, decision 28), Progress and
/// Profile, in tab-bar order.
enum AppTab: String, CaseIterable, Identifiable {
    case home
    case coach
    case progress
    case profile

    var id: String { rawValue }
}

/// Small, persisted app state for routing, anonymous install identity, telemetry consent, and the
/// AI Coach data-disclosure acknowledgement.
///
/// `isOnboarded` chooses between onboarding and the main tabs. `selectedTab` restores the
/// user's last main-tab context. This uses the Observation framework (`@Observable`).
///
/// `analyticsEnabled` (US-T06) is the user's opt-out flag: on by default, turned off from the
/// Settings screen, and the value the telemetry transport's gate reads on every emission.
///
/// It is also the home of the anonymous per-install identity the funnel is cohorted by
/// (US-T05): `installId`, `firstLaunchAt`, and `lastActiveAt`. `installId` is a random UUIDv4
/// minted on first launch and kept only in `UserDefaults` - it is deliberately **not** derived
/// from the IDFA, `identifierForVendor`, the Sign in with Apple identifier, or an email, and it is
/// deliberately **not** stored in the Keychain: a Keychain item survives a plain uninstall with
/// no restore involved and would resurrect an identity the user believed they deleted.
/// `UserDefaults` is much weaker than that, which is the point - but it is not nothing:
/// `Library/Preferences` is included in iCloud and iTunes backups and in device-to-device
/// transfer, so the guarantee is that the id dies with the app *absent a backup restore*, and
/// one id can end up live on two devices after a migration. A plain reinstall is a new install
/// with a new id. A successful account deletion also replaces the id before onboarding resumes,
/// while preserving the original install date and the user's telemetry preference.
///
/// The clock, calendar, and identifier generator are injected, so cohorting behavior is pinnable in
/// tests without reading the wall clock or device locale inline.
@Observable
final class AppState {
    var isOnboarded: Bool {
        didSet {
            userDefaults.set(isOnboarded, forKey: Keys.isOnboarded)
            // Finishing onboarding on this build makes the user new to the foundations, so the
            // one-time "foundations changed" note (ADR-0006) has nothing to explain to them. This is
            // what keeps it from reaching a brand-new install - and a user who deleted their account
            // and started over - while an install that predates the change (already onboarded, never
            // passing through here) still gets it once.
            //
            // The same holds for the one-time "your sessions now focus on the classics" note
            // (ADR-0007): a user who onboards on this build never had the wider list taken away.
            if !oldValue && isOnboarded {
                markFoundationsUpdateNoteSeen()
                markClassicsUpdateNoteSeen()
            }
        }
    }

    var selectedTab: AppTab {
        didSet {
            userDefaults.set(selectedTab.rawValue, forKey: Keys.selectedTab)
        }
    }

    /// Set by account deletion (US-AD05, ADR-0025) when Apple was used and the server did not confirm that
    /// Rep Today's Apple access is ended, so `RootView` shows Apple's manual steps over the onboarding
    /// screen the deletion routed to. Persisted until answered: closing the app while they show must not
    /// lose them, because nothing else says how to finish. It holds no identity, gates emission of nothing
    /// and cohorts nothing.
    var showAppleSignOutGuidance: Bool {
        didSet {
            userDefaults.set(showAppleSignOutGuidance, forKey: Keys.showAppleSignOutGuidance)
        }
    }

    /// One-shot, never-persisted UI flag set by account deletion (US-AU05) when the account's data is
    /// deleted but Clerk has not yet confirmed its sign-in is removed: the server finishes that on its
    /// own, and `RootView` says so over the onboarding screen the deletion routed to.
    var showAccountDeletionUnderWay: Bool = false

    /// Bumped every time the user confirms a change in the injury control (US-AC08), from either
    /// entry point - Settings or the coach's route.
    ///
    /// An injury flag is a **safety** filter, so the "applies on the next session open" convention the
    /// preference levers follow (US-AC07) is not good enough for it: a user who has just said "work
    /// around my knee" must not find the already-generated session on the Today tab still offering
    /// squats. The Ready screen re-runs its load when this changes, so the change lands on the session
    /// on screen rather than on the next cold launch.
    ///
    /// Deliberately a transient counter, not persisted (no `didSet`): it names "something changed in
    /// *this* run", which a relaunch answers by regenerating anyway. It gates presentation only - it
    /// cohorts nothing and emits nothing, and it is not a general invalidation bus: one writer, one
    /// reader, one kind of change.
    var injuryFlagsRevision: Int = 0

    /// Records that the user confirmed an injury-flag change, so the Ready screen regenerates today's
    /// session against the new safety filter without waiting for a relaunch.
    func markInjuryFlagsChanged() {
        injuryFlagsRevision &+= 1
    }

    /// Bumped when the user saves a change to an input of today's plan from outside Today - their Focus
    /// Areas in Settings (US-HO02) - so the Ready screen rebuilds the session on screen right away
    /// instead of on the next cold launch. Outside Activities are logged from Today itself, which
    /// reloads directly. Transient, like `injuryFlagsRevision`: a relaunch regenerates anyway.
    var planInputsRevision: Int = 0

    func markPlanInputsChanged() {
        planInputsRevision &+= 1
    }

    /// Whether the Welcome Page (US-HO01, decision 19) is still owed this launch. True at every cold
    /// launch - `AppState` is built once per process - and cleared by "Let's go", so a resume from the
    /// background, which keeps the process, never shows it again. Never persisted.
    private(set) var isWelcomePending = true

    /// "Let's go" on the Welcome Page, or a freshly finished onboarding, which lands on Today directly.
    func markWelcomeSeen() {
        isWelcomePending = false
    }

    /// Whether the user turned on Apple Health workout suggestions (US-HO05, decision 22). Off by
    /// default: Health is read only after the user chooses it, and Rep Today asks for read access at
    /// that moment. HealthKit never says whether read access was granted, so this records the choice,
    /// not the permission.
    var healthWorkoutSuggestionsEnabled: Bool {
        didSet {
            userDefaults.set(healthWorkoutSuggestionsEnabled, forKey: Keys.healthWorkoutSuggestionsEnabled)
        }
    }

    /// Whether the user turned the spoken coaching on (US-VC01). Off by default, and this phone's own
    /// choice: never synced, and kept through sign-out like the phone's other sound settings. Only a
    /// Premium user hears it, so this records the choice, not the access.
    var spokenCoachingEnabled: Bool {
        didSet { userDefaults.set(spokenCoachingEnabled, forKey: Keys.spokenCoachingEnabled) }
    }

    /// Apple Health workouts the user answered "Ignore" to, so they are never suggested again.
    private(set) var dismissedHealthWorkoutIds: Set<UUID> {
        didSet {
            userDefaults.set(dismissedHealthWorkoutIds.map(\.uuidString).sorted(), forKey: Keys.dismissedHealthWorkoutIds)
        }
    }

    func dismissHealthWorkout(_ id: UUID) {
        dismissedHealthWorkoutIds.insert(id)
    }

    /// Clears the Apple Health suggestion choice and its dismissals. Called after a successful account
    /// deletion, so the next account starts from the default (off).
    func resetHealthSuggestionState() {
        healthWorkoutSuggestionsEnabled = false
        dismissedHealthWorkoutIds = []
    }

    /// The opt-out consent flag (US-T06): `true` means anonymous usage data may be emitted.
    ///
    /// Telemetry is on by default and turned off from Settings, so this is the *user's* copy of the
    /// gate `LiveAnalyticsService` reads on every emission. Writing it persists immediately, and the
    /// transport re-reads `UserDefaults` per event, so a toggle takes effect with no app restart.
    ///
    /// Nothing here clears `installId`: this flag gates emission only. Account deletion is the one
    /// deliberately separate path that rotates the identifier, so events after a deletion cannot be
    /// linked to the account's earlier anonymous telemetry history.
    var analyticsEnabled: Bool {
        didSet {
            userDefaults.set(analyticsEnabled, forKey: AppState.analyticsEnabledKey)
            if oldValue && !analyticsEnabled {
                let nextGeneration = AppState.analyticsConsentGeneration(in: userDefaults) &+ 1
                userDefaults.set(nextGeneration, forKey: AppState.analyticsConsentGenerationKey)
            }
            if oldValue != analyticsEnabled {
                analyticsConsentHandler?()
            }
        }
    }

    /// Installs the one app-lifetime callback that wakes the analytics outbox after Settings has
    /// persisted a consent change. The callback carries no duplicated flag value: the service reads
    /// the persisted gate and generation that were written immediately above.
    func observeAnalyticsConsentChanges(_ handler: @escaping () -> Void) {
        analyticsConsentHandler = handler
    }

    /// One-shot flag for the continuous-circuit first-run explainer (US-CC13): `true` once the user
    /// has seen the one-time introduction to the self-driving player. Persisted so the explainer is
    /// shown at most once ever, surviving relaunch (and - like the rest of `AppState` - a backup
    /// restore). Defaults to unseen: unlike the opt-out flag, absent means "not yet seen", which is
    /// exactly what `bool(forKey:)` answers for a never-written key, so no `object(forKey:)` guard is
    /// needed. It gates presentation only - it cohorts nothing and emits nothing.
    var hasSeenContinuousCircuitExplainer: Bool {
        didSet {
            userDefaults.set(hasSeenContinuousCircuitExplainer, forKey: Keys.hasSeenContinuousCircuitExplainer)
        }
    }

    /// Whether the continuous-circuit explainer should be presented on this arrival at the player -
    /// the read side of the one-shot flag, so a call site never has to remember to negate it.
    var shouldShowContinuousCircuitExplainer: Bool { !hasSeenContinuousCircuitExplainer }

    /// Records that the explainer has been shown, flipping the one-shot flag so it is never presented
    /// again. Idempotent: calling it twice is a persisted no-op the second time.
    func markContinuousCircuitExplainerSeen() {
        hasSeenContinuousCircuitExplainer = true
    }

    /// One-shot flag for the one-time note that the foundations are now Push, Pull, Legs, Core
    /// (ADR-0006), each line cleared by four clean sets at the top of the user's range (ADR-0013): `true` once the user has been shown it, or once they onboarded on a build that
    /// already had the new foundations (see `isOnboarded`), so it is shown at most once and never to a
    /// brand-new user. Defaults to unseen for an install that predates the change - absent means "not
    /// yet seen", which is exactly what `bool(forKey:)` answers for a never-written key. It gates
    /// presentation only - it cohorts nothing and emits nothing.
    var hasSeenFoundationsUpdateNote: Bool {
        didSet {
            userDefaults.set(hasSeenFoundationsUpdateNote, forKey: Keys.hasSeenFoundationsUpdateNote)
        }
    }

    /// Whether the foundations note has not yet been shown - the read side of the one-shot flag.
    var shouldShowFoundationsUpdateNote: Bool { !hasSeenFoundationsUpdateNote }

    /// Records that the foundations note has been shown so it is never presented again. Idempotent.
    func markFoundationsUpdateNoteSeen() {
        hasSeenFoundationsUpdateNote = true
    }

    /// One-shot flag for the one-time note that sessions now focus on the classics (ADR-0007): `true`
    /// once the user has been shown it, or once they onboarded on a build that already had the staples
    /// restriction (see `isOnboarded`), so it is shown at most once and never to a brand-new user.
    /// Defaults to unseen for an install that predates the change. Whether a given user is *eligible*
    /// (a beginner or intermediate user still in the Discipline Phase, the only ones whose sessions
    /// changed) is the Ready Screen's question; this flag only records that it was shown. It gates
    /// presentation only - it cohorts nothing and emits nothing.
    var hasSeenClassicsUpdateNote: Bool {
        didSet {
            userDefaults.set(hasSeenClassicsUpdateNote, forKey: Keys.hasSeenClassicsUpdateNote)
        }
    }

    /// Whether the classics note has not yet been shown - the read side of the one-shot flag.
    var shouldShowClassicsUpdateNote: Bool { !hasSeenClassicsUpdateNote }

    /// Records that the classics note has been shown so it is never presented again. Idempotent.
    func markClassicsUpdateNoteSeen() {
        hasSeenClassicsUpdateNote = true
    }

    /// The highest `Phase` the user has been *congratulated for reaching* (US-SP06, the graduation
    /// moment). Persisted, and compared against the app-open reconciliation result so the one-time
    /// reveal fires when `.strength` is durable and never again.
    ///
    /// It is deliberately a **last-celebrated** phase rather than a last-*seen* one: it is only ever
    /// advanced (ratcheted) when the reveal is actually shown, never copied into `User.phase` or treated
    /// as evidence that Strength was earned. The durable phase transition has its own persistence path;
    /// this marker only prevents the milestone from being celebrated twice. Defaults to `.discipline`
    /// (the phase every user starts in), which is exactly what an unwritten key resolves to below, so a
    /// fresh install has celebrated nothing.
    ///
    /// This never touches the engine: the reveal's app-open lifecycle first reconciles the computed
    /// earned phase onto the persisted `user.phase`, while this separate flag gates presentation only -
    /// it cohorts nothing and emits nothing.
    var lastCelebratedPhase: Phase {
        didSet {
            userDefaults.set(lastCelebratedPhase.rawValue, forKey: Keys.lastCelebratedPhase)
        }
    }

    /// Whether the Strength-Phase graduation reveal has already been shown - the read side of the
    /// one-shot flag (US-SP06), so a call site never re-derives the comparison. Mirrors
    /// `hasSeenContinuousCircuitExplainer`.
    var hasCelebratedStrengthGraduation: Bool { lastCelebratedPhase == .strength }

    /// Records that the Strength-Phase graduation reveal has been shown, ratcheting the celebrated
    /// phase to `.strength` so it is never presented again. Idempotent: calling it twice is a persisted
    /// no-op the second time.
    func markStrengthGraduationCelebrated() {
        lastCelebratedPhase = .strength
    }

    /// Forgets that this phone celebrated a Strength Phase. The celebration belongs to the account that
    /// earned it, so the device teardown calls this: a different account signed in afterwards still
    /// gets its own graduation moment. The same account signing back in sees it once more.
    func resetStrengthGraduationCelebration() {
        lastCelebratedPhase = .discipline
    }

    /// The Coach data-disclosure contract in force. Version 4 (M4, US-CA07) covered the Coach agent on
    /// Rep Today's servers: workout and injury history reaching the model provider, and the conversation
    /// kept with the account. Version 5 (ADR-0026) adds the weekly goal, the usual session length, that the
    /// Coach is for adults, and the exceptions to OpenAI's 30 days. An acknowledgement of an earlier version does not cover it.
    static let coachDataSharingDisclosureVersion = 5

    private(set) var acknowledgedCoachDataSharingDisclosureVersion: Int? {
        didSet {
            if let acknowledgedCoachDataSharingDisclosureVersion {
                userDefaults.set(
                    acknowledgedCoachDataSharingDisclosureVersion,
                    forKey: Keys.hasAcknowledgedCoachDataSharing
                )
            } else {
                userDefaults.removeObject(forKey: Keys.hasAcknowledgedCoachDataSharing)
            }
        }
    }

    /// Account-scoped consent for the current AI coach data-disclosure contract (US-AC04). A prior
    /// disclosure version does not authorize the current contract.
    ///
    /// It is deliberately its **own** state, completely independent of `analyticsEnabled`: the coach
    /// disclosure and the anonymous-telemetry opt-out are two different things (the coach sends *content*
    /// - your message plus your training records - to the model provider in the moment of a turn;
    /// telemetry is anonymous, opt-out, and never carries content). Acknowledging the coach disclosure neither reads
    /// nor writes the telemetry flag, and vice versa. Unlike the informational one-shots above, this
    /// gate is flipped only on the user's explicit acknowledgement, never merely on presentation, so a
    /// force-quit mid-disclosure re-shows it and nothing is ever sent without consent (US-AC04).
    var hasAcknowledgedCoachDataSharing: Bool {
        acknowledgedCoachDataSharingDisclosureVersion == Self.coachDataSharingDisclosureVersion
    }

    /// Whether the coach data disclosure should be presented before use under the current contract.
    var shouldShowCoachDataDisclosure: Bool { !hasAcknowledgedCoachDataSharing }

    /// Records acknowledgement of the current disclosure version.
    func markCoachDataSharingAcknowledged() {
        acknowledgedCoachDataSharingDisclosureVersion = Self.coachDataSharingDisclosureVersion
    }

    /// Clears the account-scoped Coach disclosure acknowledgement. Called only after successful account
    /// deletion, before onboarding resumes. Since M4 the provider's abuse-monitoring id is derived on the
    /// server from the account (`convex/coach.ts`), so a new account gets a new one with nothing to rotate
    /// on the device.
    func resetCoachAccountState() {
        acknowledgedCoachDataSharingDisclosureVersion = nil
    }

    // MARK: - Account (M3, ADR-0016)

    /// The Rep Today account this device's data syncs to, or `nil` before the user has signed in.
    /// Persisted, and read with no network, so an account the user signed in to keeps the app open
    /// offline: the session's freshness only decides whether sync runs, never whether the app does.
    private(set) var account: AccountIdentity? {
        didSet {
            if let account {
                userDefaults.set(account.userId, forKey: Keys.accountUserId)
                userDefaults.set(account.email, forKey: Keys.accountEmail)
                userDefaults.set(account.method.rawValue, forKey: Keys.accountMethod)
            } else {
                userDefaults.removeObject(forKey: Keys.accountUserId)
                userDefaults.removeObject(forKey: Keys.accountEmail)
                userDefaults.removeObject(forKey: Keys.accountMethod)
            }
        }
    }

    /// The one-time move to an account of a user who finished onboarding without one - they skipped
    /// signing in (ADR-0024), or onboarded before accounts (US-AU04) - or `nil` for a user who signed in
    /// during onboarding (`LegacyAccountMigrationStage.resolved(in:)`).
    private(set) var legacyMigrationStage: LegacyAccountMigrationStage? {
        didSet {
            userDefaults.set(legacyMigrationStage?.rawValue, forKey: LegacyAccountMigrationStage.defaultsKey)
        }
    }

    /// True while account deletion runs (US-AU05), so sync uploads nothing to an account that is going
    /// away. Transient: a relaunch never resumes a deletion half-way, and sync simply runs again.
    var isAccountDeletionInProgress = false

    /// Whether the user chose to use Rep Today without an account (ADR-0024). Persisted, so nobody is
    /// asked again at launch; signing in later is offered where an account is needed. Cleared when an
    /// account is linked, and with the rest of the device.
    private(set) var hasSkippedAccountSignIn: Bool {
        didSet {
            userDefaults.set(hasSkippedAccountSignIn, forKey: Keys.hasSkippedAccountSignIn)
        }
    }

    /// The user chose "Skip for now" at "Save your plan" or on the one-time sign-in offer.
    func skipAccountSignIn() {
        hasSkippedAccountSignIn = true
    }

    /// Whether the app still owes the one-time sign-in offer: an onboarded user with no account who has
    /// not skipped it, which only ever means someone who onboarded before accounts existed.
    var needsAccountSignIn: Bool { isOnboarded && account == nil && !hasSkippedAccountSignIn }

    /// An answer to the age question that was under 16, kept so the same person cannot go back and give a
    /// different one (ADR-0026). Cleared with the rest of the device.
    var refusedAccountAge: AgeAnswer? {
        guard let age = userDefaults.object(forKey: Keys.refusedAccountAge) as? Int,
              let givenAt = userDefaults.object(forKey: Keys.refusedAccountAgeGivenAt) as? Date else { return nil }
        return AgeAnswer(age: age, givenAt: givenAt)
    }

    func keepRefusedAccountAge(_ age: Int, at date: Date) {
        guard refusedAccountAge == nil else { return }
        userDefaults.set(age, forKey: Keys.refusedAccountAge)
        userDefaults.set(date, forKey: Keys.refusedAccountAgeGivenAt)
    }

    /// Whether the linked account is held back because a recorded age is under 16 (ADR-0026): nothing
    /// syncs, no photo is uploaded, and the app offers signing out or deleting. Decided again at launch and
    /// on every sync (`AccountSyncCoordinator`), so it is not persisted.
    var isAccountAgeRestricted = false

    /// Whether the note about a held-back account has been shown on this phone.
    var hasSeenAccountAgeNote: Bool {
        get { userDefaults.bool(forKey: Keys.hasSeenAccountAgeNote) }
        set { userDefaults.set(newValue, forKey: Keys.hasSeenAccountAgeNote) }
    }

    /// Links the device to the account the user just signed in to. For an onboarded user with no
    /// account yet - they skipped signing in, or onboarded before accounts - the first link starts the
    /// move of their history (`queuingUpload`). Signing in again is never a migration. `AccountLinker`
    /// is the caller for that first link: it checks first that the account holds no plan of its own.
    ///
    /// - Throws: `AccountLinkError.belongsToAnotherAccount` when the device is already linked to a
    ///   different account. Two accounts' data never mix: the device's data stays with the account it
    ///   is linked to until it is erased (`AccountDeletionServiceProtocol.eraseThisDevice`).
    func linkAccount(_ identity: AccountIdentity) throws {
        if let account, account.userId != identity.userId {
            throw AccountLinkError.belongsToAnotherAccount(linked: account)
        }
        let wasUnlinked = account == nil
        account = identity
        hasSkippedAccountSignIn = false
        if legacyMigrationStage == .awaitingSignIn || (isOnboarded && wasUnlinked && legacyMigrationStage == nil) {
            legacyMigrationStage = .queuingUpload
        }
    }

    /// Records the next stage of the one-time move. Stages only move forward.
    func advanceLegacyMigration(to stage: LegacyAccountMigrationStage) {
        guard let current = legacyMigrationStage,
              let currentIndex = LegacyAccountMigrationStage.allCases.firstIndex(of: current),
              let nextIndex = LegacyAccountMigrationStage.allCases.firstIndex(of: stage),
              nextIndex > currentIndex else { return }
        legacyMigrationStage = stage
    }

    /// Forgets the account on this device, at the end of the device teardown (account deletion, the
    /// different-account erase and sign-out), with its one-time move's progress.
    func unlinkAccount() {
        account = nil
        hasSkippedAccountSignIn = false
        legacyMigrationStage = nil
        isAccountAgeRestricted = false
        for key in [Keys.linkedAccountBeingDeleted, Keys.refusedAccountAge, Keys.refusedAccountAgeGivenAt, Keys.hasSeenAccountAgeNote] {
            userDefaults.removeObject(forKey: key)
        }
    }

    /// Whether the linked account has answered that it is being deleted (from another device). Kept
    /// until this phone is unlinked, because once the deletion finishes the account can no longer
    /// answer at all, and inviting a sign-in to it could only be refused.
    var isLinkedAccountBeingDeleted: Bool {
        userDefaults.bool(forKey: Keys.linkedAccountBeingDeleted)
    }

    /// Records that the linked account answered that it is being deleted.
    func markLinkedAccountBeingDeleted() {
        userDefaults.set(true, forKey: Keys.linkedAccountBeingDeleted)
    }

    /// The anonymous per-install identifier: a random UUIDv4, minted on first launch and preserved
    /// by every relaunch that still finds it on disk. A missing or empty stored id is re-minted -
    /// the id is the half of the identity that gets replaced, while a recorded origin is the half
    /// that survives. Never an identity, never a device id.
    private(set) var installId: String

    /// A per-emission reader for the anonymous identifier, bound to the same `UserDefaults` store this
    /// `AppState` writes. The live telemetry service holds this reader instead of freezing the launch
    /// value, so an account deletion can rotate the identifier immediately without rebuilding the
    /// app-wide service container or waiting for a relaunch.
    var analyticsInstallId: @Sendable () -> String {
        let store = SendableUserDefaults(wrapped: userDefaults)
        let launchValue = installId
        return {
            guard let current = store.wrapped.string(forKey: Keys.installId), !current.isEmpty else {
                return launchValue
            }
            return current
        }
    }

    /// Rotates the anonymous identifier after a successful account deletion. The install origin and
    /// consent choice deliberately survive: the privacy boundary needed here is unlinkability across
    /// the deletion, not pretending the already-installed app was installed again or changing the
    /// user's telemetry preference. The live transport reads `analyticsInstallId` for every event,
    /// so the new value takes effect before onboarding resumes in the same process.
    func rotateAnalyticsInstallId(newInstallId: () -> String = { UUID().uuidString }) {
        let replacement = newInstallId()
        precondition(!replacement.isEmpty, "an analytics install identifier cannot be empty")
        installId = replacement
        userDefaults.set(replacement, forKey: Keys.installId)
    }

    /// When this install was first opened, or `nil` when that moment is genuinely unrecoverable.
    /// Written once and never moved again, so it is the stable origin the install cohort is
    /// measured from.
    ///
    /// It is `nil` for an install that already existed before this build shipped and has no origin
    /// recorded on disk: such a launch mints an id but has no honest first-launch date, and the
    /// upgrade date is not one. A plausible-looking date would eventually be read without its
    /// caveat and would cohort the install into the week it upgraded, so the unknown is modelled
    /// as an unknown and every consumer has to decide what to do with it. A recorded origin is
    /// never discarded, though - re-minting the id does not throw the origin away with it.
    let firstLaunchAt: Date?

    /// The most recent **cold** launch. `init` is the only thing that writes it, and `AppState` is
    /// constructed once per process, so a resume from the background does not move it - and iOS
    /// resumes a suspended app far more often than it cold-launches one, so this can lag real usage
    /// by days. It is a settable `var` matching `isOnboarded`/`selectedTab`, which means a
    /// foreground update *could* move it, but nothing wires one today and no story owns doing so;
    /// nothing reads the value either. Read it as "last cold launch" until that changes.
    var lastActiveAt: Date {
        didSet {
            userDefaults.set(lastActiveAt, forKey: Keys.lastActiveAt)
        }
    }

    /// The `lastActiveAt` the previous cold launch left behind, or `nil` when there was none.
    ///
    /// Nothing reads this today. It exists because `init` overwrites the persisted value with
    /// this launch's open time, so without a snapshot taken here the previous one is destroyed
    /// at construction and is unrecoverable for the life of the process - the app pays to write
    /// the value on every launch and would then keep nothing readable from it.
    let previousActiveAt: Date?

    /// True only for the launch that first opened this install. This is the one moment the fact
    /// is knowable - once `init` returns, a first launch and a relaunch look alike - so it is
    /// captured here for the `app_install` emission that lands in US-T07. It is true only when
    /// this launch stamped the origin itself: an install that existed before this build shipped,
    /// or one whose origin was already on disk, mints an id without this being true - that is a
    /// new identity, not a new install.
    let isFirstLaunch: Bool

    /// The coarse install cohort: the start of the week `firstLaunchAt` fell in, through the same
    /// `ConsistencyScore.startOfWeek(_:_:)` the Consistency Score uses - the same week *math*,
    /// handed a different calendar (see `cohortCalendar`). Deliberately a week boundary and never
    /// a precise install time, so the cohort carries no timing fingerprint. `nil` exactly when
    /// `firstLaunchAt` is.
    var installWeek: Date? {
        firstLaunchAt.map { ConsistencyScore.startOfWeek($0, calendar) }
    }

    /// The calendar the install cohort is bucketed in: Gregorian, Sunday-start, pinned to
    /// Pacific time. It is pinned rather than read from the device because `install_week` is
    /// grouped **across** users server-side, and a week boundary that follows each device's
    /// `firstWeekday` and time zone would put two installs from the same real week into
    /// different buckets. Pacific rather than UTC because a UTC boundary lands mid-Saturday
    /// afternoon Pacific and would push a Saturday-evening install into the following week.
    ///
    /// The on-device Consistency Score deliberately stays on `Calendar.current`: a user's own
    /// training week is their local week, and unifying the two would break one of them. Change
    /// this constant, not that one - US conventions are a "for now" choice, and this is the one
    /// place it moves.
    static let cohortCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 1
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles") ?? TimeZone(secondsFromGMT: 0)!
        return calendar
    }()

    /// The `UserDefaults` key the opt-out flag lives under (US-T06).
    ///
    /// This is the one key here that is not private, because three things have to agree on it by
    /// name: this object, the telemetry transport's gate (`analyticsGate`, read fresh per emission
    /// rather than through an `AppState` instance the container has no handle on), and the XCUITest
    /// launch argument `-AppState.analyticsEnabled NO`. `UserDefaults` reads the argument domain
    /// ahead of the persisted one, so that argument needs no plumbing beyond a shared key - it is
    /// the only mechanism that can reach an app launched out of process.
    static let analyticsEnabledKey = "AppState.analyticsEnabled"

    /// Monotonic opt-out generation. Every true -> false transition advances it synchronously;
    /// queued telemetry captures the current value and becomes permanently ineligible when it no
    /// longer matches. Re-enabling deliberately does not decrement or reset it.
    static let analyticsConsentGenerationKey = "AppState.analyticsConsentGeneration"

    /// Reads the opt-out flag the way every consumer must read it.
    ///
    /// **Absent is not off.** `bool(forKey:)` answers `false` for a key that was never written, so a
    /// naive read would ship every fresh install opted *out* while looking like it defaults to on.
    /// Absence is therefore checked first and answered with the shipped default (`true`), and only a
    /// value that is actually present is coerced - which is also what lets the launch argument work,
    /// since the argument domain stores `NO` as a *string* that `object(forKey:)` sees and
    /// `bool(forKey:)` reads as false.
    ///
    /// One consequence worth naming: a launch argument outranks the persisted value permanently, so
    /// a run launched with `-AppState.analyticsEnabled NO` stays off even if the Settings toggle is
    /// flipped on during it. That is right for a test harness pinning a state, and unreachable in
    /// production, where nothing passes launch arguments.
    static func isAnalyticsEnabled(in userDefaults: UserDefaults = .standard) -> Bool {
        guard userDefaults.object(forKey: analyticsEnabledKey) != nil else { return true }
        return userDefaults.bool(forKey: analyticsEnabledKey)
    }

    /// A reader for the Clerk user id of the linked account, bound to the store `AppState` writes, for
    /// the account backend's token: a session token is sent only for the account this device is linked
    /// to (`AccountAuthServiceProtocol.sessionToken(forLinkedAccount:)`).
    static func linkedAccountUserId(in userDefaults: UserDefaults = .standard) -> @Sendable () -> String? {
        let store = SendableUserDefaults(wrapped: userDefaults)
        return { store.wrapped.string(forKey: Keys.accountUserId) }
    }

    /// The opt-out gate as `LiveAnalyticsService` holds it: a closure re-read on every emission, so
    /// turning telemetry off in Settings takes effect on the next event rather than the next launch.
    ///
    /// It captures a `UserDefaults`, never an `AppState`: `ServiceContainer.live(...)` is built from
    /// an install id and not from the state object, and a captured object would also make the gate
    /// outlive whatever built it. Which store it reads is *handed in* rather than assumed, so the
    /// reader here and the writer in `analyticsEnabled`'s `didSet` are bound to the same instance by
    /// construction instead of by both happening to name `.standard`. `RepTodayApp.init()` passes the
    /// store its own `AppState` was built on, exactly as it passes `installId` down rather than
    /// letting a second path re-derive it.
    static func analyticsGate(in userDefaults: UserDefaults = .standard) -> @Sendable () -> Bool {
        let store = SendableUserDefaults(wrapped: userDefaults)
        return { isAnalyticsEnabled(in: store.wrapped) }
    }

    static func analyticsConsentGeneration(in userDefaults: UserDefaults = .standard) -> Int {
        userDefaults.integer(forKey: analyticsConsentGenerationKey)
    }

    static func analyticsConsentGenerationProvider(
        in userDefaults: UserDefaults = .standard
    ) -> @Sendable () -> Int {
        let store = SendableUserDefaults(wrapped: userDefaults)
        return { analyticsConsentGeneration(in: store.wrapped) }
    }

    /// This instance's gate: the same reader, bound to the very store this `AppState` persists the
    /// flag to. This is what production hands the container, so the toggle the user sees and the
    /// gate the transport asks cannot read different stores.
    var analyticsGate: @Sendable () -> Bool { AppState.analyticsGate(in: userDefaults) }

    /// The linked account's Clerk user id reader, bound to this `AppState`'s store.
    var linkedAccountUserIdProvider: @Sendable () -> String? { AppState.linkedAccountUserId(in: userDefaults) }

    /// The generation provider paired with `analyticsGate`, bound to the same persisted store.
    var analyticsConsentGenerationProvider: @Sendable () -> Int {
        AppState.analyticsConsentGenerationProvider(in: userDefaults)
    }

    /// The store the app-entry telemetry dedup state lives in: the very store this `AppState`
    /// reads its identity (`firstLaunchAt`, `installWeek`) from. `RepTodayApp.init()` hands this to
    /// `AppEntryTelemetry.eventsForLaunch(...)` instead of naming `.standard` again, so the day-7 /
    /// day-30 emit-once flags and the origin they window off cannot be stranded in different stores.
    /// Production resolves to `.standard` because that is the store production's `AppState` is built
    /// on; if that ever moves (an app-group suite, say), the dedup flags move with the identity by
    /// construction rather than being left behind.
    var telemetryDefaults: UserDefaults { userDefaults }

    @ObservationIgnored private let userDefaults: UserDefaults
    @ObservationIgnored private let calendar: Calendar
    @ObservationIgnored private var analyticsConsentHandler: (() -> Void)?

    /// - Parameter userDefaults: The store this state reads and writes, and - through
    ///   `analyticsGate` - the store the telemetry gate reads. Production leaves it at `.standard`,
    ///   which is load-bearing for the out-of-process opt-out proof: `NSArgumentDomain` sits at the
    ///   head of `UserDefaults.standard`'s search list, which is what lets the XCUITest launch
    ///   argument `-AppState.analyticsEnabled NO` close the gate in an app the test process never
    ///   built. Moving this off `.standard` (an app-group suite for a widget or extension, say) is
    ///   therefore not a free change: verify the argument domain is still reachable through the new
    ///   store first, or that override silently stops working.
    init(
        userDefaults: UserDefaults = .standard,
        now: () -> Date = Date.init,
        calendar: Calendar = AppState.cohortCalendar,
        newInstallId: () -> String = { UUID().uuidString }
    ) {
        self.userDefaults = userDefaults
        self.calendar = calendar
        let wasOnboarded = userDefaults.bool(forKey: Keys.isOnboarded)
        isOnboarded = wasOnboarded

        let savedTab = userDefaults.string(forKey: Keys.selectedTab)
        selectedTab = savedTab.flatMap(AppTab.init(rawValue:)) ?? .home

        // Telemetry is opt-*out*, so an install that has never answered is on. See
        // `isAnalyticsEnabled(in:)` for why that cannot be a plain `bool(forKey:)`.
        analyticsEnabled = AppState.isAnalyticsEnabled(in: userDefaults)

        // Unseen by default: a never-written key reads `false`, which is the honest "not yet seen".
        hasSeenContinuousCircuitExplainer = userDefaults.bool(forKey: Keys.hasSeenContinuousCircuitExplainer)

        hasSeenFoundationsUpdateNote = userDefaults.bool(forKey: Keys.hasSeenFoundationsUpdateNote)

        hasSeenClassicsUpdateNote = userDefaults.bool(forKey: Keys.hasSeenClassicsUpdateNote)

        healthWorkoutSuggestionsEnabled = userDefaults.bool(forKey: Keys.healthWorkoutSuggestionsEnabled)
        spokenCoachingEnabled = userDefaults.bool(forKey: Keys.spokenCoachingEnabled)
        dismissedHealthWorkoutIds = Set(
            (userDefaults.stringArray(forKey: Keys.dismissedHealthWorkoutIds) ?? []).compactMap(UUID.init(uuidString:))
        )

        // Nothing celebrated by default: an absent key resolves to `.discipline`, the phase every user
        // starts in, so a fresh install has congratulated nothing and the reveal can still fire once
        // the earned phase first crosses into `.strength` (US-SP06).
        lastCelebratedPhase = userDefaults.string(forKey: Keys.lastCelebratedPhase)
            .flatMap(Phase.init(rawValue:)) ?? .discipline

        account = userDefaults.string(forKey: Keys.accountUserId).flatMap { userId in
            userId.isEmpty ? nil : AccountIdentity(
                userId: userId,
                email: userDefaults.string(forKey: Keys.accountEmail),
                method: userDefaults.string(forKey: Keys.accountMethod).flatMap(AccountSignInMethod.init(rawValue:)) ?? .email
            )
        }
        hasSkippedAccountSignIn = userDefaults.bool(forKey: Keys.hasSkippedAccountSignIn)
        showAppleSignOutGuidance = userDefaults.bool(forKey: Keys.showAppleSignOutGuidance)
        // An install onboarded with no account starts its one-time move here; `didSet` does not fire
        // during `init`, so a newly resolved stage is written through.
        let stage = LegacyAccountMigrationStage.resolved(in: userDefaults)
        legacyMigrationStage = stage
        userDefaults.set(stage?.rawValue, forKey: LegacyAccountMigrationStage.defaultsKey)

        acknowledgedCoachDataSharingDisclosureVersion =
            userDefaults.object(forKey: Keys.hasAcknowledgedCoachDataSharing) == nil
            ? nil
            : userDefaults.integer(forKey: Keys.hasAcknowledgedCoachDataSharing)

        let openedAt = now()
        previousActiveAt = userDefaults.object(forKey: Keys.lastActiveAt) as? Date

        // The id and its origin are resolved together, but they are not all-or-nothing: a missing
        // or empty id is re-minted, while a stored origin is kept whenever there is one. An origin
        // that survived is still the week this install really began, and discarding it would
        // cohort the install against a week it did not install in - which is the thing the rule
        // exists to prevent, not something it should cause. The origin falls back to unknown only
        // when none is usable, and that unknown is recorded as a marker written beside the id, so
        // the three states (a first launch, an install with no usable origin, and a relaunch of
        // either) stay distinguishable across launches.
        let storedId = userDefaults.string(forKey: Keys.installId)
        let storedFirstLaunch = userDefaults.object(forKey: Keys.firstLaunchAt) as? Date
        let storedFirstLaunchUnknown = userDefaults.bool(forKey: Keys.firstLaunchUnknown)
        let resolvedInstallId: String
        if let storedId, !storedId.isEmpty, storedFirstLaunch != nil || storedFirstLaunchUnknown {
            resolvedInstallId = storedId
            installId = resolvedInstallId
            firstLaunchAt = storedFirstLaunch
            isFirstLaunch = false
        } else {
            // An install that is already onboarded but carries no id existed before this build
            // shipped: it is a new identity on an old install, so with no origin on disk its true
            // first launch is gone and the upgrade date is not a stand-in for it. The residual,
            // accepted rather than chased: someone who installed an earlier build and never
            // finished onboarding still reads as a fresh install here.
            let isPreExistingInstall = wasOnboarded
            let mintedInstallId = newInstallId()
            resolvedInstallId = mintedInstallId
            installId = resolvedInstallId
            firstLaunchAt = storedFirstLaunch ?? (isPreExistingInstall ? nil : openedAt)
            isFirstLaunch = storedFirstLaunch == nil && !isPreExistingInstall
            userDefaults.set(mintedInstallId, forKey: Keys.installId)
            if let firstLaunchAt {
                userDefaults.set(firstLaunchAt, forKey: Keys.firstLaunchAt)
                userDefaults.removeObject(forKey: Keys.firstLaunchUnknown)
            } else {
                userDefaults.removeObject(forKey: Keys.firstLaunchAt)
                userDefaults.set(true, forKey: Keys.firstLaunchUnknown)
            }
        }

        // The Coach no longer runs through the Cloudflare Worker (M4, ADR-0017), so the pseudonym and the
        // App Attest key reference that route kept on the device are removed rather than left behind.
        for retired in Keys.retiredCloudflareCoachKeys {
            userDefaults.removeObject(forKey: retired)
        }
        // Nothing reaches iCloud any more (ADR-0023), so what the old iCloud import and deletion kept
        // on the device goes too.
        for retired in Keys.retiredICloudKeys {
            userDefaults.removeObject(forKey: retired)
        }

        // `didSet` does not fire during `init`, so this launch's open time is written through.
        lastActiveAt = openedAt
        userDefaults.set(openedAt, forKey: Keys.lastActiveAt)
    }

    static func preview(isOnboarded: Bool = false, selectedTab: AppTab = .home) -> AppState {
        let appState = AppState(userDefaults: .preview)
        appState.isOnboarded = isOnboarded
        appState.selectedTab = selectedTab
        return appState
    }

    /// The persisted keys. The opt-out flag's key is deliberately *not* here - it is
    /// `AppState.analyticsEnabledKey`, non-private because the telemetry gate and the XCUITest
    /// launch argument both name it. Internal so `LegacyAccountMigrationStage` reads the same keys.
    enum Keys {
        static let isOnboarded = "AppState.isOnboarded"
        static let selectedTab = "AppState.selectedTab"
        static let installId = "AppState.installId"
        static let firstLaunchAt = "AppState.firstLaunchAt"
        static let firstLaunchUnknown = "AppState.firstLaunchUnknown"
        static let lastActiveAt = "AppState.lastActiveAt"
        static let hasSeenContinuousCircuitExplainer = "AppState.hasSeenContinuousCircuitExplainer"
        // Re-keyed for M1's harder clearing bar (ADR-0013), so an install that already saw the
        // ADR-0006 note sees the recalculated standing once more.
        static let hasSeenFoundationsUpdateNote = "AppState.hasSeenFoundationsUpdateNote.trainingDays"
        static let hasSeenClassicsUpdateNote = "AppState.hasSeenClassicsUpdateNote"
        static let lastCelebratedPhase = "AppState.lastCelebratedPhase"
        static let hasAcknowledgedCoachDataSharing = "AppState.hasAcknowledgedCoachDataSharing"
        /// What the retired Cloudflare Coach route kept on the device: its provider pseudonym and the App
        /// Attest key references of the production and staging lanes. Cleared once at launch.
        static let retiredCloudflareCoachKeys = [
            "AppState.coachSafetyIdentifier",
            "coachProductionAppAttestKeyV1",
            "coachStagingAppAttestKeyV2",
        ]
        /// What the removed iCloud mirror's one-time import and the account deletion's iCloud step kept on
        /// the device: the import's attempt count and the "iCloud deletion owed" flag. Cleared at launch.
        static let retiredICloudKeys = [
            "Sync.legacyImportAttempts",
            "Account.legacyICloudDeletionOwed",
        ]
        static let healthWorkoutSuggestionsEnabled = "AppState.healthWorkoutSuggestionsEnabled"
        static let spokenCoachingEnabled = "AppState.spokenCoachingEnabled"
        static let dismissedHealthWorkoutIds = "AppState.dismissedHealthWorkoutIds"
        static let accountUserId = "AppState.accountUserId"
        static let accountEmail = "AppState.accountEmail"
        static let accountMethod = "AppState.accountMethod"
        static let hasSkippedAccountSignIn = "AppState.hasSkippedAccountSignIn"
        static let showAppleSignOutGuidance = "AppState.showAppleSignOutGuidance"
        static let linkedAccountBeingDeleted = "AppState.linkedAccountBeingDeleted"
        static let refusedAccountAge = "AppState.refusedAccountAge"
        static let refusedAccountAgeGivenAt = "AppState.refusedAccountAgeGivenAt"
        static let hasSeenAccountAgeNote = "AppState.hasSeenAccountAgeNote"
    }
}

/// Carries a `UserDefaults` into the `@Sendable` telemetry gate.
///
/// The gate is `@Sendable` because the delivery queue reads it from its actor, and `UserDefaults`
/// is thread-safe by documentation but carries no `Sendable` conformance. The box is what makes that
/// gap an explicit, one-line assertion here rather than a warning at every capture site.
private struct SendableUserDefaults: @unchecked Sendable {
    let wrapped: UserDefaults
}

private extension UserDefaults {
    static let preview: UserDefaults = {
        let defaults = UserDefaults(suiteName: "RepToday.Preview") ?? .standard
        defaults.removePersistentDomain(forName: "RepToday.Preview")
        return defaults
    }()
}
