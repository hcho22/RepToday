import Foundation

/// Moves the history of a user who onboarded before accounts to their account, once (M3, US-AU04).
///
/// It adds no upload path of its own: it queues every record on the phone in the ordinary sync
/// outbox, and the sync engine uploads them like any other change. So the move inherits the outbox's
/// guarantees - nothing is deleted from the phone, an upload is idempotent by record id, and an
/// interruption at any point leaves the queue to resume on the next sync.
///
/// The stages, each persisted on `AppState` and safe to repeat:
///
/// 1. `queuingUpload` (after the one-time sign-in): queue every record on the phone. The entries are
///    dated at the epoch, so a record the account already holds a newer copy of (from another device
///    that moved first) is never replaced by this phone's older one.
/// 2. `uploading`: the outbox drains.
/// 3. `complete`: the first sync that leaves the outbox empty.
///
/// Before App Store submission this stage also waited for the old iCloud mirror to bring down
/// history that was only in iCloud. That mirror is gone (ADR-0023): what is on the phone is what moves.
@MainActor
struct LegacyAccountMigrator {
    let appState: AppState
    let store: any SyncStore

    /// When the migration's entries are dated: older than any real change.
    static let queuedAt = Date(timeIntervalSince1970: 0)

    /// Queues the phone's history. Does nothing outside the `queuingUpload` stage.
    func prepareUpload() async throws {
        guard appState.account != nil, appState.legacyMigrationStage == .queuingUpload else { return }
        try await store.enqueueAllRecords(changedAt: Self.queuedAt)
        appState.advanceLegacyMigration(to: .uploading)
    }

    /// Marks the move complete once a sync has left nothing waiting.
    func completeIfUploaded(pendingAfterSync: Int) {
        guard appState.legacyMigrationStage == .uploading, pendingAfterSync == 0 else { return }
        appState.advanceLegacyMigration(to: .complete)
    }
}
