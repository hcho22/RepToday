import Foundation

/// Deletes the user's account (App Store Guideline 5.1.1(v), US-AD03; extended for accounts by US-AU05):
/// the account's server data and its sign-in identity, then everything on the device.
///
/// It is the single orchestration seam behind the Settings "Delete Account" control: the view model
/// (`AccountDeletionViewModel`) owns the confirmation and re-entrancy, and this service owns the
/// teardown. It composes the existing per-store deletes rather than reaching into CoreData itself, so
/// each store stays the one place that knows how its records are cleared and saved.
protocol AccountDeletionServiceProtocol {
    /// Tears the account down in this order, then routes back to onboarding. With no account linked
    /// (ADR-0024) there is no server step and nothing is sent: the same teardown deletes what is on the
    /// phone.
    ///
    /// 0. With a linked account and an account backend (US-AU05): stop sync, then delete the
    ///    account's server data and its Clerk user (`accounts:deleteAccount`). Before the request is
    ///    sent, the device records that deletion was requested for this account; from then on the
    ///    deletion counts as committed once the server may have marked the account. A first request
    ///    that provably never left the phone (no connection, or no session token could be had) or that
    ///    the server provably refused before marking anything (an unaccepted session, or a deployment
    ///    with deletion unavailable) stops here with nothing deleted. Every other outcome (success, no
    ///    response, a timeout, an unexplained rejection, an invalid response, or any failure on a
    ///    retry of a request already sent) runs the device teardown, and unless the server confirmed
    ///    the deletion complete, `AppState.showAccountDeletionUnderWay` says it is under way and
    ///    finishes on its own. A persisted marker makes a retry after this step skip it, and
    ///    `resumeRequestedDeletion` finishes a deletion the app was closed during. Just before the
    ///    request, the account's profile image is removed through Clerk, so no photo is left behind on
    ///    the server whatever Clerk keeps of a deleted user; when the deletion then stops with nothing
    ///    deleted, the phone's photo is owed to the account again.
    ///
    ///    With Apple linked to the account (ADR-0025), the person first confirms with Apple once more, and
    ///    the code Apple returns goes with the request so the server can end Rep Today's access. The
    ///    deletion goes on without a code when they close Apple's sheet or Apple fails. The code is used
    ///    for that one request and never kept.
    /// 1. Delete every durable record on the device - the `CDUser`/`CDWorkoutLog`/`CDSessionPolicy`
    ///    rows in the Cloud store and the `CDActiveSession`/`CDOutsideActivity` rows in the Local
    ///    store - each saved as it goes, then empty the sync outbox, forget the sync cursor and delete
    ///    the profile photo kept on the phone.
    /// 2. Clear the Keychain-held Sign in with Apple identifier from before accounts
    ///    (`AuthServiceProtocol.signOut()`) - non-optional, since the Keychain item survives a
    ///    reinstall - and end the account's session on this device.
    /// 3. On the first successful onboarded teardown, rotate `AppState`'s anonymous analytics
    ///    install identifier and reset account-scoped Coach state; then reset the Apple Health
    ///    suggestion choice and the Strength-Phase celebration, forget the account, and reset routing
    ///    (`isOnboarded` -> false, `selectedTab` -> `.home`). The already-running telemetry client reads
    ///    the identifier per request, so a later account inherits neither its linkage nor the Coach
    ///    data-sharing acknowledgement. (The Coach's conversation and Custom Workouts live with the
    ///    account, so the server step removes them; Coach reminders and every notification Rep Today
    ///    has pending or delivered are cleared on the device.) When Apple was used and the server did not
    ///    confirm that Apple's access is ended, `AppState.showAppleSignOutGuidance` shows the manual steps.
    ///
    /// Idempotent: a second call skips the finished server step, finds nothing to delete, the Keychain
    /// clear is a no-op, and the already-rotated identifier stays stable because routing marked the
    /// install as no longer onboarded.
    ///
    /// - Throws: `AccountDeletionError` when the server step cannot run; nothing was deleted then.
    func deleteAccount(appState: AppState, appleAccess: AppleAccessAtDeletion) async throws

    /// Whether this build can ask Apple and have the server end Rep Today's access.
    var canEndAppleAccess: Bool { get }

    /// Finishes, at launch, a deletion whose request was recorded for the linked account but whose
    /// teardown never completed (the app was closed mid-request): it runs `deleteAccount` again,
    /// which can only end in the device teardown, and shows the being-deleted message once, with the
    /// manual Apple steps when Apple was used. It never opens Apple's sheet: nobody just asked for it.
    /// Does nothing when no such request is recorded.
    func resumeRequestedDeletion(appState: AppState) async throws

    /// Erases this phone's Rep Today data and routes back to onboarding - steps 1 to 3 above, with no
    /// server step - so the phone can be set up with another account. The account itself is not
    /// deleted. Offered when the phone's data belongs to a different account
    /// than the one just signed in to (`AccountLinkError`), and run by signing out
    /// (`AccountSignOutServiceProtocol`).
    func eraseThisDevice(appState: AppState) async throws
}

/// What Apple has to do with the account being deleted (ADR-0025).
enum AppleAccessAtDeletion: Equatable, Sendable {
    /// Apple was not used.
    case none
    /// Apple was used, but this deletion cannot end its access: an identifier from before accounts, no
    /// account backend, or a deletion whose request already went out. The manual steps follow it.
    case manualSteps
    /// Apple is linked to the account: ask the person to confirm with Apple, then let the server end its
    /// access. The manual steps follow only when the server did not confirm that.
    case linkedToAccount
}

/// Why account deletion stopped before deleting anything: its request never left the phone.
enum AccountDeletionError: Error, Equatable {
    /// The server step needs a connection.
    case needsConnection
    /// There is no session the server accepts for the linked account; signing in again lets deletion
    /// run.
    case needsSignIn
    /// The server refused before marking anything: deletion is not available on this deployment.
    case unavailable
}

/// The production account-deletion orchestrator (US-AD03).
///
/// Every dependency is a protocol the running container already holds, and every delete is one the
/// store already implements (US-AD02 added the two bulk deletes), so this type carries no persistence
/// knowledge of its own - it only sequences the teardown and does the final routing.
struct AccountDeletionService: AccountDeletionServiceProtocol {
    private let userService: any UserServiceProtocol
    private let workoutLogService: any WorkoutLogServiceProtocol
    private let sessionPolicyStore: any SessionPolicyStore
    private let activeSessionStore: any ActiveSessionStore
    private let authService: any AuthServiceProtocol
    /// The Coach's on-device state (M4): accepted Custom Workouts, scheduled reminders and today's
    /// choices. Optional so a caller that predates the Coach agent still composes the teardown.
    private let coachState: CoachDeviceTeardown?
    /// Logged Outside Activities (US-HO04), kept in the on-device Local store. Optional so a caller
    /// that predates them still composes the teardown.
    private let outsideActivityService: (any OutsideActivityServiceProtocol)?
    private let account: AccountTeardown?
    /// The phone's copy of the profile photo. Optional so a caller that predates it still composes the
    /// teardown.
    private let profilePhotoStore: (any ProfilePhotoStoring)?

    /// The account half of deletion (M3, US-AU05): the server step and the sync state on the device.
    struct AccountTeardown {
        /// The account backend, or `nil` when this build has none (nothing was ever uploaded).
        let remote: (any SyncRemote)?
        let auth: any AccountAuthServiceProtocol
        let syncStore: any SyncStore
        let cursorStore: any SyncCursorStore
        var engine: SyncEngine?
        var defaults: UserDefaults = .standard
        /// The account's profile image, removed before the account is deleted; `nil` when this build
        /// has no account provider (no photo ever reached an account).
        var profileImage: (any AccountProfileImageServiceProtocol)?
        /// Asks the person to confirm with Apple once more, when Apple is linked to the account.
        var appleConfirmation: (any AppleDeletionConfirming)?
        /// How long the sign-in provider may take to end the session. The phone is already erased by then,
        /// and closing the app during this wait undoes a sign-out, so it is short; a slow answer still has
        /// to fit, because a session that is not ended stays on the phone.
        var signOutTimeout: Duration = .seconds(10)

        /// The account whose server data is already deleted, so a retry skips the server step.
        static let remoteDeletionMarkerKey = "Account.remoteDeletionCompletedFor"
        /// The account whose deletion request has been sent, recorded before sending: a later attempt
        /// treats every failure as a deletion the server may already have committed.
        static let remoteDeletionRequestedKey = "Account.remoteDeletionRequestedFor"
        /// Set with the marker when the deletion is under way rather than confirmed complete.
        static let deletionUnderWayKey = "Account.remoteDeletionUnderWay"
        /// Whether the manual Apple steps are owed for the deletion in progress, recorded before its
        /// request is sent, so they still show when the app is closed before the answer.
        static let appleStepsOwedKey = "Account.appleStepsOwed"
    }

    init(
        userService: any UserServiceProtocol,
        workoutLogService: any WorkoutLogServiceProtocol,
        sessionPolicyStore: any SessionPolicyStore,
        activeSessionStore: any ActiveSessionStore,
        authService: any AuthServiceProtocol,
        coachState: CoachDeviceTeardown? = nil,
        outsideActivityService: (any OutsideActivityServiceProtocol)? = nil,
        account: AccountTeardown? = nil,
        profilePhotoStore: (any ProfilePhotoStoring)? = nil
    ) {
        self.userService = userService
        self.workoutLogService = workoutLogService
        self.sessionPolicyStore = sessionPolicyStore
        self.activeSessionStore = activeSessionStore
        self.authService = authService
        self.coachState = coachState
        self.outsideActivityService = outsideActivityService
        self.account = account
        self.profilePhotoStore = profilePhotoStore
    }

    var canEndAppleAccess: Bool {
        account?.remote != nil && account?.appleConfirmation != nil
    }

    func deleteAccount(appState: AppState, appleAccess: AppleAccessAtDeletion) async throws {
        try await withSyncStopped(appState) { linkedAccount in
            let alreadyBeingDeleted = await MainActor.run { appState.isLinkedAccountBeingDeleted }
            let owesAppleSteps = try await deleteRemoteAccount(
                linkedAccount,
                alreadyBeingDeleted: alreadyBeingDeleted,
                appleAccess: appleAccess
            )
            try await eraseDevice(appState: appState, owesAppleSteps: owesAppleSteps)
        }
    }

    func resumeRequestedDeletion(appState: AppState) async throws {
        guard let account else { return }
        let linkedAccount = await MainActor.run { appState.account }
        guard let linkedAccount,
              account.defaults.string(forKey: AccountTeardown.remoteDeletionRequestedKey) == linkedAccount.userId else { return }
        // A request sent by a version that recorded nothing about Apple answers from the account itself.
        let owesAppleSteps = account.defaults.object(forKey: AccountTeardown.appleStepsOwedKey) as? Bool
            ?? (linkedAccount.method == .apple)
        try await deleteAccount(appState: appState, appleAccess: owesAppleSteps ? .manualSteps : .none)
        await MainActor.run { appState.showAccountDeletionUnderWay = true }
    }

    func eraseThisDevice(appState: AppState) async throws {
        try await withSyncStopped(appState) { linkedAccount in
            await account?.engine?.waitForIdle()
            let owesAppleSteps = finishedRemoteDeletion(of: linkedAccount)
                && account?.defaults.bool(forKey: AccountTeardown.appleStepsOwedKey) == true
            try await eraseDevice(appState: appState, owesAppleSteps: owesAppleSteps)
        }
    }

    /// Runs `work` with sync stopped (`isAccountDeletionInProgress`), handing it the linked account.
    private func withSyncStopped(_ appState: AppState, _ work: (AccountIdentity?) async throws -> Void) async throws {
        let linkedAccount = await MainActor.run { () -> AccountIdentity? in
            appState.isAccountDeletionInProgress = true
            return appState.account
        }
        do {
            try await work(linkedAccount)
        } catch {
            await MainActor.run { appState.isAccountDeletionInProgress = false }
            throw error
        }
        await MainActor.run { appState.isAccountDeletionInProgress = false }
    }

    /// 0. The server step. Sync has stopped (`isAccountDeletionInProgress`); wait out a cycle that was
    ///    already uploading, so nothing reaches the account after it is deleted.
    ///    When the account has already answered that it is being deleted, the server has committed the
    ///    deletion, so no request is sent and it counts as under way.
    ///
    /// Returns whether the manual Apple steps are owed: Apple was used, and the server has not confirmed
    /// that its access is ended.
    private func deleteRemoteAccount(
        _ linkedAccount: AccountIdentity?,
        alreadyBeingDeleted: Bool,
        appleAccess: AppleAccessAtDeletion
    ) async throws -> Bool {
        var owesAppleSteps = appleAccess != .none
        guard let account, let linkedAccount, let remote = account.remote else { return owesAppleSteps }
        if finishedRemoteDeletion(of: linkedAccount) {
            // The server step finished on an earlier attempt, which recorded its answer.
            owesAppleSteps = account.defaults.object(forKey: AccountTeardown.appleStepsOwedKey) as? Bool ?? owesAppleSteps
        } else {
            if alreadyBeingDeleted {
                account.defaults.set(owesAppleSteps, forKey: AccountTeardown.appleStepsOwedKey)
                account.defaults.set(true, forKey: AccountTeardown.deletionUnderWayKey)
                account.defaults.set(linkedAccount.userId, forKey: AccountTeardown.remoteDeletionMarkerKey)
                return owesAppleSteps
            }
            await account.engine?.waitForIdle()
            // Before anything is recorded or sent: closing the app on Apple's sheet changes nothing.
            let appleAuthorizationCode = appleAccess == .linkedToAccount
                ? await account.appleConfirmation?.authorizationCode()
                : nil
            let sentBefore = account.defaults.string(forKey: AccountTeardown.remoteDeletionRequestedKey) == linkedAccount.userId
            // The profile image goes first, while the session can still reach it. Best-effort: Clerk
            // deletes the user's data with the user, and a failure here (offline, signed out) is the
            // same failure the deletion request itself is about to meet.
            let removedProfileImage = await removeProfileImage(of: linkedAccount, through: account)
            account.defaults.set(owesAppleSteps, forKey: AccountTeardown.appleStepsOwedKey)
            account.defaults.set(linkedAccount.userId, forKey: AccountTeardown.remoteDeletionRequestedKey)
            let outcome: RemoteAccountDeletion
            do {
                outcome = try await remote.deleteAccount(appleAuthorizationCode: appleAuthorizationCode)
            } catch SyncRemoteError.unreachable where !sentBefore {
                forgetRequest(account)
                restoreProfileImage(ifRemoved: removedProfileImage)
                throw AccountDeletionError.needsConnection
            } catch SyncRemoteError.notSignedIn where !sentBefore, SyncRemoteError.unauthenticated where !sentBefore {
                forgetRequest(account)
                restoreProfileImage(ifRemoved: removedProfileImage)
                throw AccountDeletionError.needsSignIn
            } catch SyncRemoteError.rejected(code: "deletion_unavailable"?, message: _) where !sentBefore {
                forgetRequest(account)
                restoreProfileImage(ifRemoved: removedProfileImage)
                throw AccountDeletionError.unavailable
            } catch {
                outcome = .underWay
            }
            if outcome.appleAccessEnded {
                owesAppleSteps = false
                account.defaults.set(false, forKey: AccountTeardown.appleStepsOwedKey)
            }
            account.defaults.set(!outcome.isComplete, forKey: AccountTeardown.deletionUnderWayKey)
            account.defaults.set(linkedAccount.userId, forKey: AccountTeardown.remoteDeletionMarkerKey)
        }
        return owesAppleSteps
    }

    /// Whether an earlier attempt finished the server step for `linkedAccount`.
    private func finishedRemoteDeletion(of linkedAccount: AccountIdentity?) -> Bool {
        guard let account, let linkedAccount else { return false }
        return account.defaults.string(forKey: AccountTeardown.remoteDeletionMarkerKey) == linkedAccount.userId
    }

    /// The request changed nothing on the server, so the device keeps no record of it.
    private func forgetRequest(_ account: AccountTeardown) {
        account.defaults.removeObject(forKey: AccountTeardown.remoteDeletionRequestedKey)
        account.defaults.removeObject(forKey: AccountTeardown.appleStepsOwedKey)
    }

    /// Removes the account's profile image ahead of the deletion request, reporting whether it did.
    private func removeProfileImage(of linkedAccount: AccountIdentity, through account: AccountTeardown) async -> Bool {
        guard let profileImage = account.profileImage else { return false }
        do {
            try await profileImage.removeAccountImage(forLinkedAccount: linkedAccount.userId)
            return true
        } catch {
            return false
        }
    }

    /// The deletion stopped with nothing deleted: the account stays, so it is owed the phone's photo
    /// again, and the next profile photo sync puts it back.
    private func restoreProfileImage(ifRemoved removed: Bool) {
        guard removed else { return }
        try? profilePhotoStore?.requeueUpload()
    }

    /// Steps 1 to 3: everything on the device, then routing.
    private func eraseDevice(appState: AppState, owesAppleSteps: Bool) async throws {
        // 1. Durable records across both store configurations, each saved as it goes. Every delete is
        //    wholesale and single-user - the log store carries no
        //    owner column, and the policy and active-session stores clear their one record without a
        //    user id - so teardown never depends on decoding the `CDUser` aggregate. A corrupt or
        //    unreadable user therefore cannot leave the per-user policy or the device-local active
        //    session orphaned behind a "delete account" that reports done.
        try await workoutLogService.deleteAllLogs()
        try await outsideActivityService?.deleteAll()
        try await sessionPolicyStore.deleteAll()
        try await activeSessionStore.clearAll()
        try await userService.deleteCurrentUser()
        // The outbox would otherwise upload the deleted records to the next account signed in here.
        try await account?.syncStore.clearOutbox()
        account?.cursorStore.reset()
        // The profile photo kept on the phone. The account's copy goes with the account, or - when
        // signing out or erasing - stays with it, as the rest of the account's data does.
        try profilePhotoStore?.erase()

        // 2. The Keychain identifier - mandatory, since it outlives a reinstall. A no-op for the
        //    local-UUID user who never signed in with Apple (`SecItemDelete` tolerates "not found").
        try await authService.signOut()
        await endSession(appState: appState)
        // The Coach's on-device state: accepted Custom Workouts, the reminders it scheduled (their
        // pending notifications too) and today's choices.
        try await coachState?.erase()

        // 3. Reset routing state on the main actor (it is what SwiftUI observes), which sends the app
        //    back to onboarding. Done last, so a throw in an earlier step leaves the user in place to
        //    retry against an idempotent teardown rather than stranded on a torn-down screen.
        let deletionUnderWay = account?.defaults.bool(forKey: AccountTeardown.deletionUnderWayKey) ?? false
        await MainActor.run {
            if deletionUnderWay {
                appState.showAccountDeletionUnderWay = true
            }
            // Kept until they are read, so recorded before the account is forgotten.
            if owesAppleSteps {
                appState.showAppleSignOutGuidance = true
            }
            // `isOnboarded` is also the idempotence marker for the in-memory identities: a second
            // teardown after the app already routed away must not keep minting fresh identifiers.
            if appState.isOnboarded {
                appState.rotateAnalyticsInstallId()
                appState.resetCoachAccountState()
            }
            appState.resetHealthSuggestionState()
            appState.resetStrengthGraduationCelebration()
            appState.unlinkAccount()
            appState.selectedTab = .home
            appState.isOnboarded = false
        }
        account?.defaults.removeObject(forKey: AccountTeardown.remoteDeletionMarkerKey)
        account?.defaults.removeObject(forKey: AccountTeardown.deletionUnderWayKey)
        account?.defaults.removeObject(forKey: AccountTeardown.remoteDeletionRequestedKey)
        account?.defaults.removeObject(forKey: AccountTeardown.appleStepsOwedKey)
    }

    /// Ends the account's session on this device, best-effort. The server already removed a deleted
    /// account's session with its Clerk user; this clears what the device kept.
    private func endSession(appState: AppState) async {
        guard let account else { return }
        let (auth, timeout) = (account.auth, account.signOutTimeout)
        let isLinked = await MainActor.run { appState.account != nil }
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                // With no account linked there is usually no session, and then nothing is sent.
                if isLinked { await auth.signOut() } else { await auth.endUnlinkedSession() }
            }
            group.addTask { try? await Task.sleep(for: timeout) }
            await group.next()
            // The group then waits for a cancelled request to end, so it can never end the session of
            // whoever signs in next.
            group.cancelAll()
        }
    }
}
