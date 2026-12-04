import SwiftUI

/// App entry point.
///
/// US-A01 wired the minimal app shell; US-A04 attached the CoreData stack, and the production
/// `ServiceContainer` (`live(...)`) runs over it, so the user, their history, and the in-force policy
/// persist across relaunch. Since accounts (M3, ADR-0016) that data syncs to the user's Rep Today
/// account through `AccountSyncCoordinator`, which this entry point owns; the stack works fully
/// offline, and sync never gates the core loop. The `ServiceContainer`, `AppState` (US-A05) and the
/// sync coordinator are injected here as the top-level app dependencies.
@main
struct RepTodayApp: App {
    @Environment(\.scenePhase) private var scenePhase
    /// The app-wide CoreData stack, instantiated at launch so the store loads immediately. It is
    /// on-device only, so the core loop never needs a network or an account.
    private let persistenceController = PersistenceController.shared
    private let services: ServiceContainer
    /// Retained for the app's lifetime: finishes out-of-band StoreKit transactions (renewals,
    /// refunds, cross-device purchases, Ask-to-Buy approvals) so none linger unfinished (US-N04),
    /// and gives the injected analytics boundary the verified trial-to-paid conversion update.
    /// A no-op for a StoreKit-free container; never gates the core loop.
    private let transactionListener: Task<Void, Never>

    /// Onboarding/tab routing, and - since US-T05 - the anonymous per-install identity the funnel
    /// is cohorted by. Constructing it is what mints `installId` and stamps `firstLaunchAt` on a
    /// genuine first launch, so this is the one moment `isFirstLaunch` is knowable; US-T07's
    /// `app_install` emission hangs off exactly this point rather than re-deriving it later.
    ///
    /// It is built in `init()` rather than as a property default because the telemetry transport
    /// (US-T04) needs the identity owner: `AppState` is constructed first, and the services receive
    /// both its launch value and its per-emission reader so account deletion can rotate it in place.
    @State private var appState: AppState

    /// Decides when the device's data syncs to the account and reports how it went (M3).
    @State private var syncCoordinator: AccountSyncCoordinator

    /// The user's profile photo: kept on the phone, copied to the account's profile image.
    @State private var profilePhoto: ProfilePhotoModel

    init() {
        // Before anything reads the opt-out flag: an XCUITest run launched with the US-T06 probe
        // argument starts from the shipped default rather than from whatever the previous run's
        // toggling left in the installed app's container. Inert in every other launch, and compiled
        // out of Release entirely.
        #if DEBUG
        TelemetryUITestHarness.resetPersistedConsentIfActive()
        #endif

        // First, because the container is built from its install id (US-T04/US-T05). `AppState` is
        // the sole resolver of that identity - it mints the id, stamps the origin, and decides
        // which of the three launch states this launch is - so both the id and the reader that can
        // observe its deletion rotation travel *from* here rather than being re-derived downstream.
        let appState = AppState()
        _appState = State(initialValue: appState)

        // The production services are backed by the shared stack's main-queue context, so every
        // CoreData-backed store reads and writes the one on-device (and synced) history. The
        // telemetry gate travels the same way the install id does - built from this `AppState`, so
        // it is bound to the store the Settings toggle writes rather than to one it is assumed to
        // share.
        let services = ServiceContainer.live(
            context: PersistenceController.shared.viewContext,
            installId: appState.installId,
            analyticsInstallId: appState.analyticsInstallId,
            analyticsGate: appState.analyticsGate,
            analyticsConsentGeneration: appState.analyticsConsentGenerationProvider,
            linkedAccountUserId: appState.linkedAccountUserIdProvider
        )
        self.services = services
        // A deletion whose request went out before the app was closed finishes here (US-AU05).
        Task { [appState] in try? await services.accountDeletionService.resumeRequestedDeletion(appState: appState) }
        // A recorded age under 16 holds the account back before anything is sent (ADR-0026). Signing out
        // and deleting start Clerk themselves when they are chosen.
        appState.isAccountAgeRestricted = appState.account != nil
            && AgePolicy.rulesOutAccount(CoreDataUserService.ageAtLaunch(in: PersistenceController.shared.viewContext))
        // With a linked account, Clerk restores the cached session at launch, before anything asks for a
        // token. Without one it is not started: its SDK contacts Clerk as soon as it is configured.
        if appState.account != nil, !appState.isAccountAgeRestricted {
            (services.accountAuthService as? ClerkAccountAuthService)?.start()
        }
        _syncCoordinator = State(initialValue: AccountSyncCoordinator(
            engine: services.syncEngine,
            store: services.syncStore,
            appState: appState,
            migrator: LegacyAccountMigrator(
                appState: appState,
                store: services.syncStore,
                engine: services.syncEngine,
                recountConsistency: LegacyAccountMigrator.recount(
                    users: services.userService,
                    logs: services.workoutLogService,
                    consistency: services.consistencyService
                )
            ),
            isAgeRestricted: { AgePolicy.rulesOutAccount(try? await services.userService.currentUser()?.age(asOf: Date())) },
            onRemoteChangesApplied: { [appState] in appState.markPlanInputsChanged() }
        ))
        _profilePhoto = State(initialValue: ProfilePhotoModel(services: services, appState: appState))
        self.transactionListener = services.subscriptionService.startObservingTransactions()

        // Settings persists the authoritative gate and advances its opt-out generation before this
        // callback runs. The live sink cancels/discards ineligible pending work; mocks and an inert
        // unconfigured Release sink use the protocol's no-op default.
        let analytics = services.analyticsService
        appState.observeAnalyticsConsentChanges {
            Task { await analytics.analyticsConsentDidChange() }
        }
        // Relaunch recovery is explicit at the app boundary rather than an initializer side effect,
        // so tests may inspect a configured service without a hidden network attempt.
        Task { await analytics.resumePendingDelivery() }

        // US-T07: the three app-entry funnel events - `app_install`, `day7_return`, `day30_return` -
        // decided from the identity `AppState` just settled and a single wall-clock read, then handed
        // to the sink's bounded acceptance buffer. This site emits **unconditionally**: consent lives inside the
        // sink (`LiveAnalyticsService.record(_:)` reads the opt-out gate per emission), so re-checking
        // the flag here would only be a second gate that could disagree with the first. The decision
        // unit is what makes the window/dedup logic testable off an injected clock; here it takes the
        // one `Date()` this entry point is allowed. `record(_:)` synchronously hands ownership to the
        // sink, while all encoding, persistence, and delivery work proceeds independently.
        let entryEvents = AppEntryTelemetry.eventsForLaunch(
            isFirstLaunch: appState.isFirstLaunch,
            firstLaunchAt: appState.firstLaunchAt,
            installWeek: appState.installWeek,
            now: Date(),
            defaults: appState.telemetryDefaults
        )
        for event in entryEvents {
            analytics.record(event)
        }

        // The US-T06 out-of-process proof needs something for the opt-out gate to block that fires on
        // *every* probe launch. US-T07's real emission above cannot serve that role: the probe suite
        // launches onboarded, so `isFirstLaunch` is false and `app_install` never fires there. The
        // probe therefore keeps emitting its own `app_install` from this exact place - intercepted in
        // process, so nothing reaches the network - and the two never collide, because no probe launch
        // is ever a genuine first launch.
        #if DEBUG
        TelemetryUITestHarness.emitProbeEventIfActive(through: services.analyticsService)
        #endif
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(\.managedObjectContext, persistenceController.viewContext)
                .environment(\.services, services)
                .environment(appState)
                .environment(syncCoordinator)
                .environment(profilePhoto)
                .task {
                    syncCoordinator.start(observing: persistenceController.viewContext)
                    profilePhoto.requestSync()
                }
                .onChange(of: scenePhase) { _, phase in
                    guard phase == .active else { return }
                    // A foreground is a bounded recovery trigger for work whose prior attempt was
                    // interrupted or whose background-execution lease expired.
                    Task { await services.analyticsService.resumePendingDelivery() }
                    syncCoordinator.requestSync(after: .zero)
                    profilePhoto.requestSync()
                }
                // Signing in links an account (a fresh install adopts its image); signing out, erasing
                // and deleting unlink it after the phone's photo is erased.
                .onChange(of: appState.account) { _, _ in
                    profilePhoto.reload()
                    profilePhoto.requestSync()
                }
                // A sync that just reached the account means a connection and a session it accepts:
                // a photo change still owed goes now rather than at its back-off.
                .onChange(of: syncCoordinator.status) { _, status in
                    if status == .upToDate {
                        profilePhoto.requestSync()
                    }
                }
        }
    }
}
