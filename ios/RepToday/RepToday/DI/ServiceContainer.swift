import CoreData
import SwiftUI

/// App-wide service registry.
///
/// Views read this from `@Environment(\.services)`, and view models receive the service
/// values they need from views. Replacing an implementation is localized here: change the
/// matching argument in `mock()` (or the production `live(...)` factory) from `Mock...`
/// to the real service.
struct ServiceContainer {
    let exerciseService: any ExerciseServiceProtocol
    let workoutEngine: any WorkoutEngineProtocol
    let sessionPolicyService: any SessionPolicyServiceProtocol
    let consistencyService: any ConsistencyServiceProtocol
    let phaseService: any PhaseServiceProtocol
    let userService: any UserServiceProtocol
    let workoutLogService: any WorkoutLogServiceProtocol
    /// Logged Outside Activities (US-HO04).
    let outsideActivityService: any OutsideActivityServiceProtocol
    let activeSessionStore: any ActiveSessionStore
    /// Records a finished session (US-L01): writes the log and does the post-session bookkeeping.
    let sessionCompletionService: any SessionCompletionServiceProtocol
    let healthKitService: any HealthKitServiceProtocol
    let subscriptionService: any SubscriptionServiceProtocol
    let premiumSessionAuthority: PremiumSessionAuthority
    let authService: any AuthServiceProtocol
    /// The anonymous product-telemetry sink (US-T02; live transport at US-T04). Additive and never
    /// gates the core loop, but it carries no initializer default: every construction site wires it
    /// explicitly, like every other service here, so a container built without a sink is a build
    /// error rather than silent data loss.
    let analyticsService: any AnalyticsServiceProtocol
    /// Erases the user's on-device account (US-AD03): the App Store 5.1.1(v) deletion path behind the
    /// Settings "Delete Account" control. Composes the same user/log/policy/active-session/auth seams
    /// this container already wires, so a delete clears exactly what the rest of the app reads.
    let accountDeletionService: any AccountDeletionServiceProtocol
    /// Signs the user out (US-SO01/US-SO02): uploads what is waiting, then erases the phone's copy of
    /// the account through the same device teardown `accountDeletionService` runs.
    var accountSignOutService: any AccountSignOutServiceProtocol {
        AccountSignOutService(
            engine: syncEngine, syncStore: syncStore, eraser: accountDeletionService, profilePhotoSync: profilePhotoSync,
            auth: accountAuthService, cursorStore: syncCursorStore
        )
    }
    /// The Coach agent on the account backend (M4, US-CA01, ADR-0017), `nil` when this build has no
    /// account backend: the Coach tab then says the Coach is not available, and nothing else is
    /// affected. Shares the account's Convex client with sync.
    let coachService: (any CoachServiceProtocol)?
    /// The account's server-side Premium entitlement (M4, US-CA02), `nil` without an account backend.
    let premiumEntitlements: (any PremiumEntitlementServiceProtocol)?
    /// Accepted Custom Workouts (M4, US-CA05), on the device and synced to the account.
    let customWorkoutService: any CustomWorkoutServiceProtocol
    /// Today's choices - rest or train anyway, the length, movements swapped out - shared by Today and
    /// the Coach (M4).
    let todayChoices: any TodayChoicesStoring
    /// Training reminders, as on-device notifications (M4, US-CA08).
    let reminders: CoachReminderService
    /// The voice of the spoken coaching (US-VC03): the iPhone's own in the app, silent in the mock container.
    /// A test swaps in one that records what it is asked to say.
    var spokenCoachingSpeaker: any SpokenCoachingSpeaker
    /// The audio that keeps a voiced session going with the phone locked, and the headphone button (US-VL01,
    /// US-VL02): the real one in the app, one that holds nothing in the mock container.
    var lockedSessionAudio: any LockedSessionAudio
    /// Whether this phone is linked to an account, read fresh on every call. What asks for sign-in - the
    /// Coach and buying Premium - reads it here, so nothing contacts an account that is not there
    /// (ADR-0024). `true` by default: the mock container stands for a signed-in user.
    let isAccountLinked: @Sendable () -> Bool
    /// Signs the user in to their Rep Today account (M3, ADR-0016): Clerk in a configured build, the
    /// on-device stub in tests, previews and a Debug build without a Clerk key.
    let accountAuthService: any AccountAuthServiceProtocol
    /// The on-device side of sync: the outbox and the records it names (`CoreDataSyncStore` in the
    /// live container).
    let syncStore: any SyncStore
    /// Where the device last pulled the account's changes up to.
    let syncCursorStore: any SyncCursorStore
    /// The account backend (`ConvexSyncRemote`), or `nil` when this build has none: then nothing
    /// syncs and the data stays on the device.
    let syncRemote: (any SyncRemote)?
    /// Runs sync cycles over `syncStore` and `syncRemote`; `nil` exactly when `syncRemote` is.
    let syncEngine: SyncEngine?
    /// The phone's copy of the user's profile photo, in the app's own container.
    let profilePhotoStore: any ProfilePhotoStoring
    /// The account's profile image (Clerk's), or `nil` when this build has no account provider: the
    /// photo then stays on the phone.
    let accountProfileImageService: (any AccountProfileImageServiceProtocol)?
    /// Whether Premium may be offered for sale: only to someone known to be 18 or over (ADR-0026).
    /// Throws when the profile cannot be read.
    var mayOfferPremium: () async throws -> Bool {
        { [userService] in AgePolicy.mayBeOfferedPremium(try await userService.currentUser()?.age(asOf: Date())) }
    }
    /// Copies the phone's profile photo to the account's profile image; `nil` exactly when
    /// `accountProfileImageService` is.
    var profilePhotoSync: ProfilePhotoSync? {
        accountProfileImageService.map { ProfilePhotoSync(store: profilePhotoStore, remote: $0) }
    }

    /// Read this process's Premium access again, for a screen that shows something only to Premium. A fresh
    /// app process starts as free until something reads it.
    @MainActor
    func refreshPremiumAccess() async {
        let token = premiumSessionAuthority.beginRead()
        do {
            premiumSessionAuthority.acceptSnapshot(try await subscriptionService.currentSubscriptionGrant(), token: token)
        } catch {
            premiumSessionAuthority.acceptReadFailure(token: token)
        }
    }

    init(
        exerciseService: any ExerciseServiceProtocol,
        workoutEngine: any WorkoutEngineProtocol,
        sessionPolicyService: any SessionPolicyServiceProtocol,
        consistencyService: any ConsistencyServiceProtocol,
        phaseService: any PhaseServiceProtocol,
        userService: any UserServiceProtocol,
        workoutLogService: any WorkoutLogServiceProtocol,
        activeSessionStore: any ActiveSessionStore,
        sessionCompletionService: any SessionCompletionServiceProtocol,
        healthKitService: any HealthKitServiceProtocol,
        subscriptionService: any SubscriptionServiceProtocol,
        premiumSessionAuthority: PremiumSessionAuthority,
        authService: any AuthServiceProtocol,
        analyticsService: any AnalyticsServiceProtocol,
        accountDeletionService: any AccountDeletionServiceProtocol,
        coachService: (any CoachServiceProtocol)? = nil,
        premiumEntitlements: (any PremiumEntitlementServiceProtocol)? = nil,
        customWorkoutService: any CustomWorkoutServiceProtocol = InMemoryCustomWorkoutService(),
        todayChoices: any TodayChoicesStoring = InMemoryTodayChoicesStore(),
        reminders: CoachReminderService = CoachReminderService(
            defaults: UserDefaults(suiteName: "RepToday.inMemoryReminders") ?? .standard,
            scheduler: RecordingReminderNotificationScheduler()
        ),
        outsideActivityService: any OutsideActivityServiceProtocol = InMemoryOutsideActivityService(),
        spokenCoachingSpeaker: any SpokenCoachingSpeaker = SilentSpokenCoachingSpeaker(),
        lockedSessionAudio: any LockedSessionAudio = SilentLockedSessionAudio(),
        isAccountLinked: @escaping @Sendable () -> Bool = { true },
        accountAuthService: any AccountAuthServiceProtocol = StubAccountAuthService(),
        syncStore: any SyncStore = NoOpSyncStore(),
        syncCursorStore: any SyncCursorStore = InMemorySyncCursorStore(),
        syncRemote: (any SyncRemote)? = nil,
        syncEngine: SyncEngine? = nil,
        profilePhotoStore: any ProfilePhotoStoring = InMemoryProfilePhotoStore(),
        accountProfileImageService: (any AccountProfileImageServiceProtocol)? = nil
    ) {
        self.exerciseService = exerciseService
        self.workoutEngine = workoutEngine
        self.sessionPolicyService = sessionPolicyService
        self.consistencyService = consistencyService
        self.phaseService = phaseService
        self.userService = userService
        self.workoutLogService = workoutLogService
        self.outsideActivityService = outsideActivityService
        self.activeSessionStore = activeSessionStore
        self.sessionCompletionService = sessionCompletionService
        self.healthKitService = healthKitService
        self.subscriptionService = subscriptionService
        self.premiumSessionAuthority = premiumSessionAuthority
        self.authService = authService
        self.analyticsService = analyticsService
        self.accountDeletionService = accountDeletionService
        self.coachService = coachService
        self.premiumEntitlements = premiumEntitlements
        self.customWorkoutService = customWorkoutService
        self.todayChoices = todayChoices
        self.reminders = reminders
        self.spokenCoachingSpeaker = spokenCoachingSpeaker
        self.lockedSessionAudio = lockedSessionAudio
        self.isAccountLinked = isAccountLinked
        self.accountAuthService = accountAuthService
        self.syncStore = syncStore
        self.syncCursorStore = syncCursorStore
        self.syncRemote = syncRemote
        self.syncEngine = syncEngine
        self.profilePhotoStore = profilePhotoStore
        self.accountProfileImageService = accountProfileImageService
    }

    static func mock() -> ServiceContainer {
        // The bundled exercise library is integrity-gated by `ExerciseLibraryTests` and
        // `ExerciseServiceTests`, so a load/validation failure here is a build-time defect,
        // not a runtime condition - `try!` makes that surface loudly instead of silently
        // shipping an empty catalog.
        let exerciseService = try! MockExerciseService()
        // A single user service is shared so the deterministic Programmer (US-F03) can persist its
        // learned Default Duration back onto the same user aggregate the rest of the app reads.
        let userService = MockUserService()
        // A single policy store is shared between the Programmer (which writes re-programs) and the
        // session-completion service (which writes the cold-start handoff's reconciled policy, US-G04),
        // so both read and write the same in-force policy.
        let policyStore = InMemorySessionPolicyStore()
        // The real forgiving, Return-protected Consistency Score (US-H01) in place of the mock; a pure
        // evaluator over the log history, shared by the Ready Screen and the completion recorder.
        let consistencyService = ConsistencyScoreService()
        // Shared by read-only phase surfaces and the completion recorder so both resolve the same
        // deterministic earned phase from the same validated catalog.
        let phaseService = PhaseEvaluatorService(exerciseService: exerciseService)
        // A single log service so a session written by the completion recorder (US-L01) is the same
        // history the Ready Screen and the Programmer read back.
        let workoutLogService = MockWorkoutLogService()
        // In-memory active-session store and mock auth, held as locals so the account-deletion
        // service (US-AD03) tears down the very instances this container exposes, rather than a
        // second copy a delete would leave the app still reading from.
        let activeSessionStore = InMemoryActiveSessionStore()
        let authService = MockAuthService()
        // One Outside Activity store, read by Today and torn down by account deletion.
        let outsideActivityService = InMemoryOutsideActivityService()
        // On-device account sign-in with no backend: the mock container never syncs.
        let accountAuthService = StubAccountAuthService()
        let syncCursorStore = InMemorySyncCursorStore()
        // The Coach's on-device state (M4), in memory, torn down with the account like the rest.
        let customWorkoutService = InMemoryCustomWorkoutService()
        let todayChoices = InMemoryTodayChoicesStore()
        let reminders = CoachReminderService(
            defaults: UserDefaults(suiteName: "RepToday.mockReminders") ?? .standard,
            scheduler: RecordingReminderNotificationScheduler()
        )
        // The profile photo, in memory and never copied to an account, torn down with the rest.
        let profilePhotoStore = InMemoryProfilePhotoStore()
        return ServiceContainer(
            exerciseService: exerciseService,
            workoutEngine: OnDeviceWorkoutEngine(exerciseService: exerciseService),
            // The real on-device deterministic Programmer (US-F03), backed by the shared in-memory
            // policy store so the mock container stays deterministic and disk-free. It returns
            // `SessionPolicy.default` until it has written a policy, so pre-programming behavior
            // (and `ServiceContainerTests`) is unchanged.
            sessionPolicyService: DeterministicSessionPolicyService(
                store: policyStore,
                exerciseService: exerciseService,
                userService: userService
            ),
            consistencyService: consistencyService,
            // The real deterministic `PhaseEvaluator` (US-H02) in place of `MockPhaseService`.
            phaseService: phaseService,
            userService: userService,
            workoutLogService: workoutLogService,
            // In-memory active-session store (US-K04), consistent with the other in-memory stores in
            // the mock container: an abandoned session is resumable within a run and can be resumed or
            // discarded from the Ready Screen. `CoreDataActiveSessionStore` (tested in isolation) is
            // ready to be swapped in for true cross-relaunch survival when the production CoreData
            // container is wired (US-N02), alongside the CoreData user/log/policy stores.
            activeSessionStore: activeSessionStore,
            // Records a finished session (US-L01): writes the log and does the post-session bookkeeping
            // (Consistency Score refresh, cold-start handoff) over the same user, log, and policy stores
            // the rest of the container reads, so the win is durable and reflected everywhere.
            sessionCompletionService: SessionCompletionService(
                workoutLogService: workoutLogService,
                userService: userService,
                consistencyService: consistencyService,
                phaseService: phaseService,
                policyStore: policyStore
            ),
            healthKitService: MockHealthKitService(),
            subscriptionService: MockSubscriptionService(),
            premiumSessionAuthority: PremiumSessionAuthority(),
            authService: authService,
            // The in-memory telemetry sink (US-T02): records events for test assertions, no I/O.
            analyticsService: MockAnalyticsService(),
            // The account-deletion orchestrator (US-AD03), composed over the same in-memory user, log,
            // policy, active-session, and auth seams this container exposes, so a delete from Settings
            // clears exactly what previews and tests read back.
            accountDeletionService: AccountDeletionService(
                userService: userService,
                workoutLogService: workoutLogService,
                sessionPolicyStore: policyStore,
                activeSessionStore: activeSessionStore,
                authService: authService,
                coachState: CoachDeviceTeardown(
                    customWorkouts: customWorkoutService,
                    reminders: reminders,
                    todayChoices: todayChoices
                ),
                outsideActivityService: outsideActivityService,
                account: AccountDeletionService.AccountTeardown(
                    remote: nil,
                    auth: accountAuthService,
                    syncStore: NoOpSyncStore(),
                    cursorStore: syncCursorStore
                ),
                profilePhotoStore: profilePhotoStore
            ),
            // A scripted Coach and a free account for previews and tests: no network, no model.
            coachService: MockCoachService(),
            premiumEntitlements: MockPremiumEntitlementService(),
            customWorkoutService: customWorkoutService,
            todayChoices: todayChoices,
            reminders: reminders,
            outsideActivityService: outsideActivityService,
            accountAuthService: accountAuthService,
            syncCursorStore: syncCursorStore,
            profilePhotoStore: profilePhotoStore
        )
    }

    /// Production wiring (US-N02): the same real services as `mock()`, but backed by the
    /// on-device CoreData stack rather than in-memory stores, so the user, their history, and the
    /// in-force policy persist across relaunch and, through the sync outbox, reach the user's account
    /// (M3), while the transient active session stays on-device (the `Local` store configuration).
    ///
    /// The one shared `context` (the app's `viewContext`) backs every CoreData store, and a
    /// single `CoreDataSessionPolicyStore` / user / log / consistency service is shared between
    /// the Programmer, the Ready Screen, and the completion recorder, so a written session is
    /// the same history everyone reads back - exactly as `mock()` shares its in-memory stores.
    ///
    /// Subscription is the real StoreKit 2 service (US-N04), HealthKit mirrors workouts with a
    /// metadata-filtered duplicate check (US-N03), and auth is the real Keychain-backed Sign in
    /// with Apple (US-N01).
    ///
    /// - Parameters:
    ///   - installId: The launch-time anonymous per-install identifier (US-T05), used as the fixed
    ///     fallback by tests and callers that do not pass `analyticsInstallId`. It is passed in
    ///     rather than resolved here because
    ///     `AppState.init` is the *only* thing that mints it and decides which of the three launch
    ///     states an install is in; a second resolution path could disagree with the first about
    ///     whether an install is new. `RepTodayApp.init()` therefore builds `AppState` first and
    ///     hands its id down. Callers other than the app (tests) pass a fixed id.
    ///   - analyticsInstallId: The production per-emission reader from `AppState`. Account deletion
    ///     rotates the persisted value while this container stays alive, so the transport must read
    ///     it again for the next event instead of freezing `installId` at launch.
    ///   - analyticsService: The telemetry sink, `nil` (the default, and what the app passes by
    ///     omitting it) meaning "resolve production's own". The seam exists so that a test building
    ///     this container for reasons unrelated to telemetry - it is the only way to get the
    ///     CoreData-backed services composed - can substitute an inert sink and be structurally
    ///     unable to reach the network, rather than relying on no emission call site existing yet.
    ///     Now that US-T07 through US-T12 have added those call sites, "no test performs a real
    ///     network call" (FR-13) is held here by the code instead of by discipline - but only for tests running
    ///     *in this process*. `RepTodayUITests` launches the real app out of process, which builds
    ///     its own container from the defaults below, so nothing passed here reaches it; that half
    ///     now rests on `LiveAnalyticsService`'s `isEnabled` gate, which US-T06 pointed at
    ///     `AppState.analyticsEnabled` - a persisted flag the `-AppState.analyticsEnabled NO` launch
    ///     argument overrides. Read that as one of two mechanisms rather than as universally applied:
    ///     `OnboardingImperialUITests` passes it on every launch, while `TelemetryOptOutUITests`
    ///     passes it only where being opted out *is* the assertion and holds its opted-in legs off
    ///     the wire by **interception** instead - the probe harness swaps the transport's
    ///     `URLSession` for an in-process counting `URLProtocol`, so those launches need the gate
    ///     genuinely open and are safe anyway. That suite's invariant is therefore not "consent is
    ///     always off" but "consent off **or** the probe armed", and it holds by construction *for
    ///     launches that go through the helper*: the sole `TestApp` wrapper
    ///     (`RepTodayUITests/TestApp.swift`) owns the only `XCUIApplication`, and its one launch entry
    ///     point takes a `TelemetryPosture` by value - an enum with no case meaning neither - so a
    ///     launch that names no posture is not expressible through the suite's API. Because
    ///     `XCUIApplication` is a framework type any file can still construct, that guarantee is
    ///     "cannot ship a bypass" rather than "cannot type one": `UITestLaunchGuardTests`
    ///     (`RepTodayTests/UITestLaunchGuardTests.swift`, in the unit bundle) scans every
    ///     `RepTodayUITests` source and fails the routinely-run `-scheme RepToday test` gate if
    ///     `XCUIApplication(` is constructed anywhere but `TestApp.swift`.
    ///   - analyticsConfiguration: The bundle whose `Info.plist` names the telemetry endpoint and
    ///     shared secret; the app's own by default. A Debug build carries the dev secret only on a
    ///     Mac whose Keychain holds it (`tools/dev-telemetry-secret.sh install`) and CI never does,
    ///     so a test asserting how this container wires a *configured* or an *unconfigured* build
    ///     passes a bundle of that shape instead of depending on where it was built.
    ///   - analyticsGate: The opt-out gate (US-T06), read fresh per emission. Passed down for the
    ///     same reason `installId` is: `AppState` owns the flag, so the app hands over a gate bound
    ///     to the store its own `AppState` writes rather than letting this side re-derive which
    ///     store to read. The default reads `.standard`, which is where production's `AppState`
    ///     lives, so a test that only wants the CoreData services keeps its existing call.
    ///   - analyticsConsentGeneration: The opt-out generation paired with `analyticsGate`. Pending
    ///     rows capture it so a later re-enable cannot revive work from before the opt-out.
    ///   - linkedAccountUserId: Reads the Clerk user id of the account this device is linked to, so the
    ///     account backend only ever receives that account's session token. Bound to `AppState`'s store
    ///     the same way `analyticsGate` is.
    static func live(
        context: NSManagedObjectContext,
        installId: String,
        analyticsInstallId: (@Sendable () -> String)? = nil,
        analyticsConfiguration: Bundle = .main,
        analyticsGate: @escaping @Sendable () -> Bool = AppState.analyticsGate(),
        analyticsConsentGeneration: @escaping @Sendable () -> Int = AppState.analyticsConsentGenerationProvider(),
        analyticsService: (any AnalyticsServiceProtocol)? = nil,
        accountConfiguration: Bundle = .main,
        linkedAccountUserId: @escaping @Sendable () -> String? = AppState.linkedAccountUserId()
    ) -> ServiceContainer {
        // The bundled exercise library is integrity-gated at load; a failure here is a build-time
        // defect, so `try!` surfaces it loudly rather than shipping an empty catalog.
        let exerciseService = try! MockExerciseService()
        let userService = CoreDataUserService(context: context)
        let workoutLogService = CoreDataWorkoutLogService(context: context)
        // Logged Outside Activities (US-HO04), in the on-device `Local` store, synced to the account
        // through the outbox like every other record.
        let outsideActivityService = CoreDataOutsideActivityService(context: context)
        // One policy store shared by the Programmer (re-programs) and the completion recorder
        // (the cold-start handoff's reconciled policy, US-G04).
        let policyStore = CoreDataSessionPolicyStore(context: context)
        let consistencyService = ConsistencyScoreService()
        // One real phase evaluator shared by the app-open surfaces and completion bookkeeping.
        let phaseService = PhaseEvaluatorService(exerciseService: exerciseService)
        // The real HealthKit integration (US-N03): mirrors each completed session into Health and uses a
        // metadata-filtered query for its own prior workout to prevent duplicates. Shared so the completion
        // recorder writes through the same instance exposed on the container.
        let healthKitService = HealthKitService(exerciseService: exerciseService)
        // The CoreData active-session store (US-K04) and the real Keychain-backed Sign in with Apple
        // (US-N01), held as locals so the account-deletion service (US-AD03) clears the very
        // active-session record and Keychain identifier this container exposes - the `CDActiveSession`
        // row in the device-local store and the Keychain item that outlives a reinstall.
        let activeSessionStore = CoreDataActiveSessionStore(context: context)
        let authService = AppleAuthService.live()
        // The account (M3): sign-in, the outbox over the same context, and the backend when this build
        // has one. The sync remote exists only when sign-in is real, so a stub sign-in never sends a
        // request.
        let accountAuthService = resolveAccountAuthService(bundle: accountConfiguration)
        let syncStore = CoreDataSyncStore(context: context)
        let syncCursorStore = DefaultsSyncCursorStore()
        let syncSession: URLSession
        #if DEBUG
        syncSession = SyncOfflineSimulation.isActive ? SyncOfflineSimulation.offlineSession() : .shared
        #else
        syncSession = .shared
        #endif
        // One Convex client for the account backend: sync, the Coach agent and the Premium entitlement
        // (M4) all reach the same deployment with the linked account's session token.
        let accountBackendURL = accountAuthService.isConfigured
            ? AccountBackendConfiguration.convexURL(bundle: accountConfiguration)
            : nil
        let convexClient = accountBackendURL.map { url in
            ConvexHTTPClient(deploymentURL: url, session: syncSession) {
                try await accountAuthService.sessionToken(forLinkedAccount: linkedAccountUserId())
            }
        }
        let syncRemote: (any SyncRemote)? = convexClient.map { ConvexSyncRemote(client: $0) }
        // Reads an account before the phone links to it: onboarding's restore and the first link's check.
        // Only `SyncEngine` holds it, and it only pulls; everything else needs a linked account.
        let unlinkedRemote: (any SyncRemote)? = accountBackendURL.map { url in
            ConvexSyncRemote(client: ConvexHTTPClient(deploymentURL: url, session: syncSession) {
                try await accountAuthService.sessionToken()
            })
        }
        let syncEngine = syncRemote.map {
            SyncEngine(store: syncStore, remote: $0, cursorStore: syncCursorStore, unlinkedRemote: unlinkedRemote)
        }
        let coachService: (any CoachServiceProtocol)? = convexClient.map { ConvexCoachService(client: $0) }
        let premiumEntitlements: (any PremiumEntitlementServiceProtocol)? = convexClient.map { ConvexPremiumEntitlementService(client: $0) }
        // The Coach's on-device state (M4): accepted Custom Workouts in the Local store, today's choices
        // and the reminders in UserDefaults.
        let customWorkoutService = CoreDataCustomWorkoutService(context: context)
        let todayChoices = DefaultsTodayChoicesStore()
        let reminders = CoachReminderService()
        // The profile photo (in the app's own container) and, with Clerk sign-in, the account's
        // profile image it is copied to.
        let profilePhotoStore = FileProfilePhotoStore.live()
        let accountProfileImageService = accountAuthService as? any AccountProfileImageServiceProtocol
        // Deleting an account with Apple linked asks Apple once more (ADR-0025).
        #if DEBUG
        let appleStandIn = accountAuthService is StubAccountAuthService ? AppleDeletionStandIn.active : nil
        let deletionRemote = appleStandIn?.remote ?? syncRemote
        let appleConfirmation = appleStandIn?.confirmation ?? AppleIDDeletionConfirmation()
        #else
        let deletionRemote = syncRemote
        let appleConfirmation = AppleIDDeletionConfirmation()
        #endif
        // The telemetry transport keeps its own session and durable outbox in every ordinary build.
        // Debug probe launches use the counting in-process interceptor; an in-process XCTest host uses
        // a silent interceptor. Both pair interception with volatile storage and no UIKit background
        // assertion, so no test can reach a socket or consume an ordinary app launch's pending work.
        // `nil` means "keep production transport/storage".
        let analyticsSession: URLSession?
        let analyticsOutboxStorage: (any AnalyticsOutboxStorage)?
        let analyticsBackgroundExecution: AnalyticsBackgroundExecution
        // A probe launch's intercepted transport also carries a stand-in secret, so the opt-out
        // suite does not depend on the Mac's Keychain holding the dev one.
        let analyticsSecretStandIn: String?
        #if DEBUG
        analyticsSession = TelemetryUITestHarness.interceptingSession()
        analyticsOutboxStorage = analyticsSession == nil ? nil : VolatileAnalyticsOutboxStorage()
        analyticsBackgroundExecution = analyticsSession == nil ? .live : .none
        analyticsSecretStandIn = TelemetryUITestHarness.probeSecretStandIn
        #else
        analyticsSession = nil
        analyticsOutboxStorage = nil
        analyticsBackgroundExecution = .live
        analyticsSecretStandIn = nil
        #endif
        // Resolve the telemetry sink once, so the completion recorder's `week_active` emission (US-T11)
        // and the container's own sink are the same instance and share the consent gate. An explicit
        // `analyticsService` overrides the build-configured resolution; otherwise it is the live
        // transport when the endpoint and shared token are configured (a Debug build or a Release
        // archive whose secret was injected from the Keychain), or the inert no-op when either value
        // is missing (the same two builds made without it).
        let resolvedAnalyticsService: any AnalyticsServiceProtocol = analyticsService
            ?? LiveAnalyticsService.configured(
                bundle: analyticsConfiguration,
                installId: analyticsInstallId ?? { installId },
                session: analyticsSession,
                isEnabled: analyticsGate,
                consentGeneration: analyticsConsentGeneration,
                outboxStorage: analyticsOutboxStorage,
                backgroundExecution: analyticsBackgroundExecution,
                secretStandIn: analyticsSecretStandIn
            )
            ?? NoOpAnalyticsService()
        let premiumSessionAuthority = PremiumSessionAuthority()
        let subscriptionService = resolveSubscriptionService(
            analytics: resolvedAnalyticsService,
            premiumSessionAuthority: premiumSessionAuthority
        )
        return ServiceContainer(
            exerciseService: exerciseService,
            workoutEngine: OnDeviceWorkoutEngine(exerciseService: exerciseService),
            sessionPolicyService: DeterministicSessionPolicyService(
                store: policyStore,
                exerciseService: exerciseService,
                userService: userService
            ),
            consistencyService: consistencyService,
            phaseService: phaseService,
            userService: userService,
            workoutLogService: workoutLogService,
            // The CoreData active-session store: an abandoned session now survives a full
            // relaunch (it lives in the device-local `Local` store, never synced).
            activeSessionStore: activeSessionStore,
            sessionCompletionService: SessionCompletionService(
                workoutLogService: workoutLogService,
                userService: userService,
                consistencyService: consistencyService,
                phaseService: phaseService,
                policyStore: policyStore,
                healthKitService: healthKitService,
                // The `week_active` emission site (US-T11): the same resolved sink the container exposes,
                // so consent and destination match every other emission. The emit-once store defaults to
                // `.standard` and the event timestamp is stamped from `log.completedAt`; the cadence
                // buckets in `AppState.cohortCalendar` (the initializer's default), not `Calendar.current`.
                analytics: resolvedAnalyticsService
            ),
            healthKitService: healthKitService,
            // Real StoreKit 2 subscriptions and paywall (US-N04): entitlement drives the US-M02 depth
            // gate; the free tier is unlimited core workouts forever, so nothing here gates the loop.
            // This service and every Premium surface share the process-scoped authority immediately
            // above. The same resolved, consent-gated telemetry service is injected into its lifetime
            // transaction observer for the verified trial-to-paid `subscribe` boundary.
            subscriptionService: subscriptionService,
            premiumSessionAuthority: premiumSessionAuthority,
            // Real Keychain-backed Sign in with Apple (US-N01).
            authService: authService,
            // The same telemetry sink resolved above (`resolvedAnalyticsService`), so the container and
            // the completion recorder's `week_active` emission (US-T11) share one instance and one
            // consent gate. It is the live Convex-backed transport (US-T04) when an endpoint is
            // fully configured (Debug and a privately-injected Release archive), the inert no-op when
            // either value is missing, or an explicit override a test passed. All emission
            // sites US-T07 through US-T12 have landed (app entry, onboarding, Ready Screen, session
            // lifecycle, weekly rollup, and the paywall funnel), so all 13 events now emit.
            analyticsService: resolvedAnalyticsService,
            // The account-deletion orchestrator (US-AD03), over the same CoreData user/log/policy and
            // device-local active-session stores plus the Keychain-backed auth this container wires -
            // so a delete removes the account on the server first, then the device's records, the local
            // active session, the outbox and the reinstall-surviving Keychain identifier in one pass.
            accountDeletionService: AccountDeletionService(
                userService: userService,
                workoutLogService: workoutLogService,
                sessionPolicyStore: policyStore,
                activeSessionStore: activeSessionStore,
                authService: authService,
                coachState: CoachDeviceTeardown(
                    customWorkouts: customWorkoutService,
                    reminders: reminders,
                    todayChoices: todayChoices
                ),
                outsideActivityService: outsideActivityService,
                account: AccountDeletionService.AccountTeardown(
                    remote: deletionRemote,
                    auth: accountAuthService,
                    syncStore: syncStore,
                    cursorStore: syncCursorStore,
                    engine: syncEngine,
                    profileImage: accountProfileImageService,
                    appleConfirmation: appleConfirmation
                ),
                profilePhotoStore: profilePhotoStore
            ),
            // The Coach agent and the Premium entitlement on the account backend (M4); nil without one.
            coachService: coachService,
            premiumEntitlements: premiumEntitlements,
            customWorkoutService: customWorkoutService,
            todayChoices: todayChoices,
            reminders: reminders,
            outsideActivityService: outsideActivityService,
            spokenCoachingSpeaker: SystemSpokenCoachingSpeaker(),
            lockedSessionAudio: SystemLockedSessionAudio(),
            isAccountLinked: { !(linkedAccountUserId() ?? "").isEmpty },
            accountAuthService: accountAuthService,
            syncStore: syncStore,
            syncCursorStore: syncCursorStore,
            syncRemote: syncRemote,
            syncEngine: syncEngine,
            profilePhotoStore: profilePhotoStore,
            accountProfileImageService: accountProfileImageService
        )
    }

    /// StoreKit, except on a Debug launch that names a tier (`-RepTodaySubscription premium` or `free`): a
    /// StoreKit test session does not reach an app XCUITest launches, so a suite could not open a Premium
    /// screen at all.
    private static func resolveSubscriptionService(
        analytics: any AnalyticsServiceProtocol,
        premiumSessionAuthority: PremiumSessionAuthority
    ) -> any SubscriptionServiceProtocol {
        #if DEBUG
        if let tier = UserDefaults.standard.string(forKey: "RepTodaySubscription").flatMap(SubscriptionTier.init(rawValue:)) {
            return MockSubscriptionService(
                subscription: Subscription(tier: tier, provider: .apple, expiresAt: nil, trialEndsAt: nil)
            )
        }
        #endif
        return StoreKitSubscriptionService.live(analytics: analytics, premiumSessionAuthority: premiumSessionAuthority)
    }

    /// The account sign-in for this build: Clerk when the build carries a publishable key. Without
    /// one, a Debug build signs in on the device only (so onboarding can finish) and a Release build
    /// cannot sign in at all. An XCTest host and an XCUITest launch (`-RepTodayAccountStub YES`) always
    /// get the on-device stub, so no test talks to Clerk.
    static func resolveAccountAuthService(bundle: Bundle = .main) -> any AccountAuthServiceProtocol {
        #if DEBUG
        let isTestLaunch = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || UserDefaults.standard.bool(forKey: "RepTodayAccountStub")
        if isTestLaunch {
            return StubAccountAuthService()
        }
        #endif
        if let clerk = ClerkAccountAuthService.configured(bundle: bundle) {
            return clerk
        }
        #if DEBUG
        return StubAccountAuthService()
        #else
        return UnavailableAccountAuthService()
        #endif
    }
}

private struct ServiceContainerKey: EnvironmentKey {
    static let defaultValue = ServiceContainer.mock()
}

extension EnvironmentValues {
    var services: ServiceContainer {
        get { self[ServiceContainerKey.self] }
        set { self[ServiceContainerKey.self] = newValue }
    }
}
