import CoreData
import SQLite3
import XCTest
@testable import RepToday

/// ADR-0023: the iCloud mirror is gone and the app opens its stores in a plain `NSPersistentContainer`.
/// A store written by the build before - an `NSPersistentCloudKitContainer` whose Cloud store mirrored to
/// iCloud for a pre-account user, or did not - must open under the new code at the same URLs, with
/// every record, writable rather than read-only, and with persistent history still on.
final class CloudKitRemovalUpgradeTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("cloudkit-removal-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
        try super.tearDownWithError()
    }

    // MARK: - A store the mirrored build wrote

    /// What the fixture holds, written beside it when it was made.
    private struct Manifest: Decodable {
        let user: User
        let logs: [WorkoutLog]
        let activity: OutsideActivity
        let policy: SessionPolicy
        let pendingOutbox: Int
        let cloudKitTables: [String]
    }

    /// The fixture is the pair of store files the build before this removal (main at e3e7950) left on a
    /// pre-account user's phone with the iCloud mirror on: written through that build's
    /// `NSPersistentCloudKitContainer` with the iCloud mirroring options, after the mirror had set
    /// itself up and added its bookkeeping tables (`ANSCK...`). It has to be a fixture because only a
    /// build carrying the iCloud entitlement can run the mirror, and this one no longer does.
    func testAStoreTheMirroredBuildWroteOpensWithEveryRecord() async throws {
        let bundle = Bundle(for: Self.self)
        let manifestURL = try XCTUnwrap(bundle.url(forResource: "MirroredStoreBeforeCloudKitRemoval-manifest", withExtension: "json"))
        let manifest = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: manifestURL))
        for (fixture, storeFile) in [("Cloud", "RepToday.sqlite"), ("Local", "RepToday-Local.sqlite")] {
            let source = try XCTUnwrap(bundle.url(forResource: "MirroredStoreBeforeCloudKitRemoval-\(fixture)", withExtension: "sqlite"))
            try FileManager.default.copyItem(at: source, to: directory.appendingPathComponent(storeFile))
        }
        let cloudFile = directory.appendingPathComponent("RepToday.sqlite")
        XCTAssertEqual(try Self.cloudKitMetadataTables(in: cloudFile), manifest.cloudKitTables)
        XCTAssertFalse(manifest.cloudKitTables.isEmpty, "the fixture carries the mirror's bookkeeping")

        let upgraded = PersistenceController(localOnlyStoresIn: directory)
        try await assertOpens(
            upgraded,
            holding: manifest.user, logs: manifest.logs, activity: manifest.activity, policy: manifest.policy,
            pendingOutbox: manifest.pendingOutbox
        )
    }

    // MARK: - A store the unmirrored build wrote

    /// Every user on the build before who was not mid-move: the same `NSPersistentCloudKitContainer` with
    /// the mirror off. That needs no iCloud entitlement, so it is written live here.
    func testAStoreTheUnmirroredBuildWroteOpensWithEveryRecord() async throws {
        let user = SyncFixtures.user(id: "legacy-apple-id", name: "Sam")
        let logs = (1...3).map { SyncFixtures.log(daysAgo: $0) }
        let activity = SyncFixtures.activity(daysAgo: 1)
        var policy = SessionPolicy.default
        policy.version = 7

        let previous = try Self.unmirroredPreviousBuildContainer(in: directory)
        let previousContext = previous.viewContext
        try await CoreDataUserService(context: previousContext).save(user)
        for log in logs {
            try await CoreDataWorkoutLogService(context: previousContext).save(log)
        }
        try await CoreDataOutsideActivityService(context: previousContext).save(activity)
        try await CoreDataSessionPolicyStore(context: previousContext).save(policy, for: user.id)
        let pending = try await CoreDataSyncStore(context: previousContext).pendingCount()
        try Self.close(previous)

        let upgraded = PersistenceController(localOnlyStoresIn: directory)
        try await assertOpens(upgraded, holding: user, logs: logs, activity: activity, policy: policy, pendingOutbox: pending)
    }

    // MARK: - The check

    private func assertOpens(
        _ upgraded: PersistenceController,
        holding user: User,
        logs: [WorkoutLog],
        activity: OutsideActivity,
        policy: SessionPolicy,
        pendingOutbox: Int
    ) async throws {
        XCTAssertFalse(upgraded.container is NSPersistentCloudKitContainer, "the app no longer uses the iCloud container")
        let context = upgraded.viewContext

        let stores = upgraded.container.persistentStoreCoordinator.persistentStores
        XCTAssertEqual(Set(stores.map(\.url?.lastPathComponent)), ["RepToday.sqlite", "RepToday-Local.sqlite"])
        for store in stores {
            XCTAssertFalse(store.isReadOnly, "the \(store.configurationName) store opened read-only")
        }
        let cloudStore = try XCTUnwrap(stores.first { $0.configurationName == "Cloud" })
        XCTAssertEqual(cloudStore.options?[NSPersistentHistoryTrackingKey] as? NSNumber, true, "history tracking stays on")

        let openedUser = try await CoreDataUserService(context: context).currentUser()
        XCTAssertEqual(openedUser, user)
        let openedLogs = try await CoreDataWorkoutLogService(context: context).workoutLogs(from: nil, to: nil)
        XCTAssertEqual(openedLogs.sorted { $0.id.uuidString < $1.id.uuidString }, logs.sorted { $0.id.uuidString < $1.id.uuidString })
        let openedActivities = try await CoreDataOutsideActivityService(context: context).activities(from: nil, to: nil)
        XCTAssertEqual(openedActivities, [activity])
        let openedPolicy = try await CoreDataSessionPolicyStore(context: context).policy(for: user.id)
        XCTAssertEqual(openedPolicy, policy)
        let pending = try await CoreDataSyncStore(context: context).pendingCount()
        XCTAssertEqual(pending, pendingOutbox, "the sync outbox carries over too")

        // Writable: a new session's log saves and survives a reopen.
        let newLog = SyncFixtures.log(daysAgo: 0)
        try await CoreDataWorkoutLogService(context: context).save(newLog)
        try Self.close(upgraded.container)
        let reopened = PersistenceController(localOnlyStoresIn: directory)
        let reread = try await CoreDataWorkoutLogService(context: reopened.viewContext).workoutLogs(from: nil, to: nil)
        XCTAssertEqual(Set(reread.map(\.id)), Set((logs + [newLog]).map(\.id)))
        try Self.close(reopened.container)
    }

    // MARK: - Helpers

    /// The container the build before opened for a user with no iCloud mirror, rebuilt here because the
    /// app no longer carries it: an `NSPersistentCloudKitContainer` over the same two files, the Cloud
    /// store with persistent history and remote-change notifications on, neither store mirrored.
    private static func unmirroredPreviousBuildContainer(in directory: URL) throws -> NSPersistentCloudKitContainer {
        let container = NSPersistentCloudKitContainer(name: "RepToday", managedObjectModel: PersistenceController.sharedManagedObjectModel)
        let cloud = NSPersistentStoreDescription(url: directory.appendingPathComponent("RepToday.sqlite"))
        cloud.configuration = "Cloud"
        cloud.setOption(true as NSNumber, forKey: NSPersistentHistoryTrackingKey)
        cloud.setOption(true as NSNumber, forKey: NSPersistentStoreRemoteChangeNotificationPostOptionKey)
        cloud.cloudKitContainerOptions = nil
        let local = NSPersistentStoreDescription(url: directory.appendingPathComponent("RepToday-Local.sqlite"))
        local.configuration = "Local"
        local.cloudKitContainerOptions = nil
        container.persistentStoreDescriptions = [cloud, local]

        var loadError: Error?
        container.loadPersistentStores { _, error in
            if let error { loadError = error }
        }
        if let loadError { throw loadError }
        container.viewContext.mergePolicy = NSMergeByPropertyObjectTrumpMergePolicy
        return container
    }

    /// Detaches every store, so the files are closed before the next container opens them.
    private static func close(_ container: NSPersistentContainer) throws {
        let coordinator = container.persistentStoreCoordinator
        for store in coordinator.persistentStores {
            try coordinator.remove(store)
        }
    }

    /// The tables the iCloud mirror keeps its bookkeeping in (`ANSCK...`), read straight from the file
    /// (a temporary copy; opened read-write only because SQLite needs that for a WAL file's index).
    private static func cloudKitMetadataTables(in url: URL) throws -> [String] {
        var database: OpaquePointer?
        guard sqlite3_open_v2(url.path, &database, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else {
            throw NSError(domain: "sqlite", code: 1)
        }
        defer { sqlite3_close(database) }
        var statement: OpaquePointer?
        let query = "SELECT name FROM sqlite_master WHERE type = 'table' AND name LIKE 'ANSCK%' ORDER BY name"
        guard sqlite3_prepare_v2(database, query, -1, &statement, nil) == SQLITE_OK else {
            throw NSError(domain: "sqlite", code: 2)
        }
        defer { sqlite3_finalize(statement) }
        var names: [String] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            names.append(String(cString: sqlite3_column_text(statement, 0)))
        }
        return names
    }
}
