import Foundation

/// Links this phone to the account the user just signed in to, the one way in for a phone that has
/// been used without an account (ADR-0024).
///
/// - **The account holds nothing:** the phone links and its history uploads once, through the outbox.
/// - **The account already has a plan:** nothing is linked until the user agrees to combine
///   (`AccountLinkError.accountHasPlan`). Combining keeps every session, activity and workout from
///   both. The account's plan, settings and photo win, the phone's injury areas are added to the
///   account's, and the higher phase is kept (`SyncApplyRule.accountPlanWins`).
/// - **The account cannot be checked:** nothing is linked.
///
/// Signing in again on a phone that is already linked changes nothing here: the same account links
/// straight through, and a different one is refused (`AccountLinkError.belongsToAnotherAccount`).
@MainActor
struct AccountLinker {
    let appState: AppState
    /// Says whether the account holds records, or `nil` when this build has no account backend.
    let checker: (any AccountPlanChecking)?
    let photoStore: any ProfilePhotoStoring
    /// Links and starts syncing. Without one (hosted test surfaces) only the link is recorded.
    var syncCoordinator: AccountSyncCoordinator?

    init(
        appState: AppState,
        checker: (any AccountPlanChecking)?,
        photoStore: any ProfilePhotoStoring,
        syncCoordinator: AccountSyncCoordinator? = nil
    ) {
        self.appState = appState
        self.checker = checker
        self.photoStore = photoStore
        self.syncCoordinator = syncCoordinator
    }

    init(services: ServiceContainer, appState: AppState, syncCoordinator: AccountSyncCoordinator?) {
        self.init(
            appState: appState,
            checker: services.syncEngine,
            photoStore: services.profilePhotoStore,
            syncCoordinator: syncCoordinator
        )
    }

    /// Links `identity`, unless its account already has a plan.
    ///
    /// - Throws: `AccountLinkError.accountHasPlan` when the user has to agree to combine first, or what
    ///   stopped the account being checked. Nothing is linked then.
    func link(_ identity: AccountIdentity) async throws {
        if appState.account == nil, let checker, try await checker.accountHoldsRecords() {
            throw AccountLinkError.accountHasPlan
        }
        try link(identity, combining: false)
    }

    /// Links `identity` after the user agreed to combine this phone with the account's plan.
    func combine(_ identity: AccountIdentity) throws {
        try link(identity, combining: true)
    }

    private func link(_ identity: AccountIdentity, combining: Bool) throws {
        if appState.account == nil {
            // Before the link, which is what lets the photo sync run.
            try photoStore.prepareForFirstLink(accountPhotoWins: combining)
        }
        if let syncCoordinator {
            try syncCoordinator.linkAccount(identity)
        } else {
            try appState.linkAccount(identity)
        }
    }
}
