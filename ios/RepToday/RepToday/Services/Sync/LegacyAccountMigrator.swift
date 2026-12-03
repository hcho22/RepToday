import Foundation

/// Moves the history of a user who finished onboarding without an account to their account, once: they
/// skipped signing in (ADR-0024), or onboarded before accounts (M3, US-AU04).
///
/// It adds no upload path of its own: it queues every record on the phone in the ordinary sync
/// outbox, and the sync engine uploads them like any other change. So the move inherits the outbox's
/// guarantees - nothing is deleted from the phone, an upload is idempotent by record id, and an
/// interruption at any point leaves the queue to resume on the next sync.
///
/// The stages, each persisted on `AppState` and safe to repeat:
///
/// 1. `queuingUpload` (after signing in): first read what the account already holds onto the phone, the
///    account's plan winning (`SyncEngine.combineWithAccount`), and recount the consistency numbers from
///    the combined history; then queue every record on the phone. The entries are dated at the epoch, so
///    a record the account already holds a newer copy of is never replaced by this phone's older one.
///    Nothing is uploaded before the account has been read, so an account that already had a plan keeps
///    it. The user agreed to combine before the phone was linked (`AccountLinker`).
/// 2. `uploading`: the outbox drains.
/// 3. `complete`: the first sync that leaves the outbox empty.
///
/// Before App Store submission this stage also waited for the old iCloud mirror to bring down
/// history that was only in iCloud. That mirror is gone (ADR-0023): what is on the phone is what moves.
@MainActor
struct LegacyAccountMigrator {
    let appState: AppState
    let store: any SyncStore
    /// Reads what the account holds onto the phone, or `nil` when this build has no account backend.
    var engine: SyncEngine?
    /// Recounts the user's consistency numbers from the history on the phone, after an account's
    /// history joined it.
    var recountConsistency: @Sendable () async throws -> Void = {}

    /// When the migration's entries are dated: older than any real change.
    static let queuedAt = Date(timeIntervalSince1970: 0)

    /// Combines with the account, then queues the phone's history. Does nothing outside the
    /// `queuingUpload` stage. Returns how many records the account's copy changed on the phone.
    @discardableResult
    func prepareUpload() async throws -> Int {
        guard appState.account != nil, appState.legacyMigrationStage == .queuingUpload else { return 0 }
        let combined: SyncReport
        if let engine {
            combined = try await engine.combineWithAccount { try await queueRecords(after: $0) }
        } else {
            combined = SyncReport()
            try await queueRecords(after: combined)
        }
        try checkMaySync()
        appState.advanceLegacyMigration(to: .uploading)
        return combined.applied
    }

    /// Stops a cycle whose phone is being erased, or no longer has an account.
    ///
    /// - Throws: `CancellationError`, which schedules no retry. The stage is kept, so a failed erase
    ///   resumes where it was.
    func checkMaySync() throws {
        guard !appState.isAccountDeletionInProgress, appState.account != nil else { throw CancellationError() }
    }

    private func queueRecords(after combined: SyncReport) async throws {
        try checkMaySync()
        if !combined.pulledTypes.isEmpty {
            try await recountConsistency()
        }
        try checkMaySync()
        try await store.enqueueAllRecords(changedAt: Self.queuedAt)
    }

    /// Recounts the consistency numbers over the whole history and saves them when they changed.
    static func recount(
        users: any UserServiceProtocol,
        logs: any WorkoutLogServiceProtocol,
        consistency: any ConsistencyServiceProtocol
    ) -> @Sendable () async throws -> Void {
        let services = SendableBox((users, logs, consistency))
        return {
            let (users, logs, consistency) = services.value
            guard var user = try await users.currentUser() else { return }
            let recounted = try await consistency.consistency(
                for: try await logs.workoutLogs(from: nil, to: nil),
                weeklyGoal: user.consistency.weeklyGoal
            )
            guard recounted != user.consistency else { return }
            user.consistency = recounted
            try await users.save(user)
        }
    }

    /// Marks the move complete once a sync has left nothing waiting.
    func completeIfUploaded(pendingAfterSync: Int) {
        guard appState.legacyMigrationStage == .uploading, pendingAfterSync == 0 else { return }
        appState.advanceLegacyMigration(to: .complete)
    }
}

/// Carries the recount's services into its `@Sendable` closure. They are the app's own long-lived,
/// thread-safe services (each hops to its Core Data context), whose protocols carry no `Sendable`.
private struct SendableBox<Value>: @unchecked Sendable {
    let value: Value
    init(_ value: Value) { self.value = value }
}
