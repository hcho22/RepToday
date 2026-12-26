import Foundation

/// What the upload before signing out left behind (US-SO01, decision 14).
enum SignOutUploadResult: Equatable, Sendable {
    /// Everything on the phone is on the account, so signing out loses nothing.
    case allSaved
    /// Changes are still waiting - offline, refused, or the upload ran out of time. Signing out now
    /// would lose them, so the user is warned first.
    case unsavedChanges
}

/// Signs the user out of their Rep Today account (US-SO01/US-SO02): first an attempt to upload what is
/// waiting, then the phone's copy of the account erased, leaving the account's data on the server.
///
/// The two steps are separate calls because the user decides between them: `AccountSignOutViewModel`
/// shows the decision 14 warning when the upload leaves changes behind, and only "Sign Out Anyway"
/// goes on to `signOut`.
protocol AccountSignOutServiceProtocol {
    /// Uploads the sync outbox, waiting at most the service's bound, then reports whether anything is
    /// still waiting. With nothing waiting it answers at once and sends nothing. Changes nothing but the
    /// outbox and the account, so a Cancel after it leaves the user signed in exactly as before.
    func uploadPendingChanges(appState: AppState) async -> SignOutUploadResult

    /// Erases the phone's copy of the account and returns to sign-in. Idempotent: a second call finds
    /// nothing left to erase.
    ///
    /// - Throws: when a step of the erase fails; the user stays signed in and on Settings, and a retry
    ///   finishes it.
    func signOut(appState: AppState) async throws

    /// Signs out of an account held back for age (ADR-0026) and keeps the plan and history on this phone,
    /// which goes on without an account. Uploads nothing; the account's own data stays as it is.
    func signOutKeepingThisDevice(appState: AppState) async
}

/// The production sign-out, built on the one device teardown Delete Account and the different-account
/// erase already share (`AccountDeletionServiceProtocol.eraseThisDevice`), so the three can never
/// disagree about what the phone keeps of an account.
struct AccountSignOutService: AccountSignOutServiceProtocol {
    /// The sync engine, or `nil` when this build has no account backend: then nothing on the phone ever
    /// reached an account, and anything in the outbox counts as unsaved.
    let engine: SyncEngine?
    let syncStore: any SyncStore
    let eraser: any AccountDeletionServiceProtocol
    /// Copies the profile photo to the account, or `nil` when this build has no account provider. A
    /// photo change the account has not taken counts as unsaved, like a record in the outbox.
    var profilePhotoSync: ProfilePhotoSync?
    /// How long the upload may take before the user is told what is still waiting. Long enough for a
    /// slow connection to upload a few sessions, short enough that a phone that will never connect
    /// answers well inside the time someone waits on a spinner; an offline phone answers at once.
    var uploadTimeout: Duration = Self.defaultUploadTimeout

    /// The session and the sync position `signOutKeepingThisDevice` ends.
    let auth: any AccountAuthServiceProtocol
    let cursorStore: any SyncCursorStore

    static let defaultUploadTimeout: Duration = .seconds(15)

    func uploadPendingChanges(appState: AppState) async -> SignOutUploadResult {
        // A user who onboarded before accounts and has not finished moving to theirs may still have
        // records the outbox has not been given, so the outbox alone cannot say they are saved.
        let migrationStage = await MainActor.run { appState.legacyMigrationStage }
        if migrationStage == .awaitingSignIn || migrationStage == .queuingUpload {
            return .unsavedChanges
        }
        // With nothing to upload, a sync would only bring down records the erase then deletes.
        if await everythingIsSaved() { return .allSaved }
        let linkedUserId = await MainActor.run { appState.account?.userId }
        let photoSync = profilePhotoSync
        if engine != nil || photoSync != nil {
            // A cycle that runs past the bound keeps going in the background; erasing waits for it to
            // end, so nothing it pulls can land after the erase.
            await Self.run(for: uploadTimeout) { [engine] in
                if let engine {
                    _ = try? await engine.sync()
                }
                if let photoSync, let linkedUserId {
                    _ = try? await photoSync.pushPending(linkedAccount: linkedUserId)
                }
            }
        }
        return await everythingIsSaved() ? .allSaved : .unsavedChanges
    }

    /// The outbox decides, whatever an upload threw: an entry leaves it only once the account confirmed
    /// it. The profile photo's record does the same for the photo. An outbox that cannot be read counts
    /// as unsaved.
    private func everythingIsSaved() async -> Bool {
        guard let pending = try? await syncStore.pendingCount(), pending == 0 else { return false }
        return profilePhotoSync?.store.record().pendingChange == nil
    }

    func signOut(appState: AppState) async throws {
        try await eraser.eraseThisDevice(appState: appState)
    }

    func signOutKeepingThisDevice(appState: AppState) async {
        // Stops sync first, then waits out a cycle already running, so nothing lands after the sign-out.
        await MainActor.run { appState.isAccountDeletionInProgress = true }
        await engine?.waitForIdle()
        await auth.signOut()
        cursorStore.reset()
        await MainActor.run {
            appState.resetCoachAccountState()
            appState.unlinkAccount()
            appState.skipAccountSignIn()
            appState.isAccountDeletionInProgress = false
        }
    }

    /// Runs `work` for at most `limit`, returning when it finishes or the time is up, whichever is
    /// first. `work` is not cancelled: `SyncEngine.sync()` ignores cancellation of its caller, and a
    /// cycle stopped half-way is no better than one left to finish.
    static func run(for limit: Duration, _ work: @escaping @Sendable () async -> Void) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let resume = ResumeOnce(continuation)
            let timer = Task {
                try? await Task.sleep(for: limit)
                resume()
            }
            Task {
                await work()
                timer.cancel()
                resume()
            }
        }
    }

    /// Resumes a continuation exactly once, whichever of the upload and the timer gets there first.
    private final class ResumeOnce: @unchecked Sendable {
        // Safe: `continuation` is only touched under `lock`.
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Void, Never>?

        init(_ continuation: CheckedContinuation<Void, Never>) {
            self.continuation = continuation
        }

        func callAsFunction() {
            lock.lock()
            let pending = continuation
            continuation = nil
            lock.unlock()
            pending?.resume()
        }
    }
}
