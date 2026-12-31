import CoreData
import Foundation

/// The CoreData-backed `UserServiceProtocol` (US-N02), so the single user aggregate survives
/// relaunch. Every save also records the change in the sync outbox (`CDSyncChange`), in the same
/// save, so it reaches the user's account (M3, US-AU03).
///
/// Rep Today has exactly one local user, keyed by their stable identity (`User.id`, the Sign in
/// with Apple identifier or a local fallback, US-N01). Reads return that record; `save` upserts
/// it in place by `id` so re-saving never accumulates duplicates. Every access happens inside
/// `context.perform`, which serializes onto the context's queue - the running app injects the
/// shared stack's `viewContext`; the app is otherwise unit-tested against `MockUserService`,
/// keeping view-model logic free of CoreData.
final class CoreDataUserService: UserServiceProtocol, @unchecked Sendable {
    // Safe: the only state is this immutable reference, and every access to the context happens
    // inside `context.perform`, which serializes onto its queue.
    private let context: NSManagedObjectContext

    init(context: NSManagedObjectContext) {
        self.context = context
    }

    /// How old the user is, read at once, for the app's launch: whether the account's sign-in may start
    /// has to be known before anything runs. Main thread, on the main-queue context.
    @MainActor
    static func ageAtLaunch(in context: NSManagedObjectContext, now: Date = Date()) -> Int? {
        let request = CDUser.fetchRequest()
        request.fetchLimit = 1
        return try? context.fetch(request).first?.toUser().age(asOf: now)
    }

    /// The one local user. A record that still stores a session length past the 30-minute cap (a 45 or 60
    /// default from before it, US-SC02) reads snapped and is saved once, snapped, so its account copy reads
    /// at most 30 too; nothing about the snap is shown. A rewrite that cannot be saved is undone and never
    /// fails the read, so a later read tries it again.
    func currentUser() async throws -> User? {
        try await context.perform {
            let request = CDUser.fetchRequest()
            request.fetchLimit = 1
            guard let record = try self.context.fetch(request).first else { return nil }
            let user = try record.toUser()
            if record.storesDurationPastSessionLengths, let id = record.id {
                do {
                    record.durationData = try PersistenceCoder.encoder.encode(user.duration)
                    try CDSyncChange.markChanged(.profile, recordId: id, in: self.context)
                    try self.context.save()
                } catch {
                    self.context.rollback()
                }
            }
            return user
        }
    }

    func save(_ user: User) async throws {
        try await context.perform {
            let request = CDUser.fetchRequest()
            request.predicate = NSPredicate(format: "id == %@", user.id)
            request.fetchLimit = 1
            let record = try self.context.fetch(request).first ?? CDUser(context: self.context)
            let persistedPhase = record.phaseRaw.flatMap(Phase.init(rawValue:))
            let ratchetedUser = persistedPhase.map { user.advancingPhase(to: $0) } ?? user
            try record.update(from: ratchetedUser)
            try CDSyncChange.markChanged(.profile, recordId: user.id, in: self.context)
            if self.context.hasChanges {
                try self.context.save()
            }
        }
    }

    @discardableResult
    func advancePhase(to earnedPhase: Phase, for userId: String) async throws -> User? {
        try await context.perform {
            let request = CDUser.fetchRequest()
            request.predicate = NSPredicate(format: "id == %@", userId)
            request.fetchLimit = 1
            guard let record = try self.context.fetch(request).first else { return nil }

            let current = try record.toUser()
            let advanced = current.advancingPhase(to: earnedPhase)
            guard advanced != current else { return current }

            record.phaseRaw = advanced.phase.rawValue
            try CDSyncChange.markChanged(.profile, recordId: userId, in: self.context)
            try self.context.save()
            return advanced
        }
    }

    func updateDuration(
        for userId: String,
        _ change: @escaping @Sendable (User.Duration) -> User.Duration
    ) async throws -> (before: User.Duration, after: User.Duration)? {
        try await context.perform {
            let request = CDUser.fetchRequest()
            request.predicate = NSPredicate(format: "id == %@", userId)
            request.fetchLimit = 1
            guard let record = try self.context.fetch(request).first else { return nil }

            let before = try record.toUser().duration
            let after = change(before)
            guard after != before else { return (before, after) }

            record.durationData = try PersistenceCoder.encoder.encode(after)
            try CDSyncChange.markChanged(.profile, recordId: userId, in: self.context)
            try self.context.save()
            return (before, after)
        }
    }

    /// Account deletion only: it records nothing in the sync outbox, because deletion removes the
    /// account's server data itself (`AccountDeletionService`).
    func deleteCurrentUser() async throws {
        try await context.perform {
            for record in try self.context.fetch(CDUser.fetchRequest()) {
                self.context.delete(record)
            }
            if self.context.hasChanges {
                try self.context.save()
            }
        }
    }
}
