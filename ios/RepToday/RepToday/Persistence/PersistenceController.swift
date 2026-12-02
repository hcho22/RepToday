import CoreData

/// The app's CoreData stack (US-A04): the on-device store the app runs on, local-first.
///
/// In production the store is split into two persistent stores in one container:
///
/// - the **Cloud** store (the `Cloud` model configuration - `CDUser`, `CDWorkoutLog`,
///   `CDSessionPolicy`), named for the iCloud mirror it had before accounts; and
/// - the **Local** store (the `Local` configuration - `CDActiveSession`, `CDOutsideActivity`, and
///   since model version 3 the sync outbox `CDSyncChange`): an in-progress session is device-bound,
///   an Outside Activity may carry Apple Health data, and the outbox is this device's own pending work.
///
/// Since accounts (M3, ADR-0016) the user's data syncs to their Rep Today account through the sync
/// outbox (`CoreDataSyncStore`, `SyncEngine`). Nothing is stored in iCloud: the container is a plain
/// `NSPersistentContainer`, and the iCloud mirror that once served a pre-account user's one-time
/// import was removed before App Store submission (ADR-0023), because Apple does not allow Health
/// data in iCloud. The store files, the model and the store options are the ones the mirrored builds
/// used, so every existing store opens unchanged.
///
/// Tests and previews use the in-memory path (`inMemory: true`), which loads every entity into
/// a single `/dev/null` store, so they stay isolated, disk-free, and deterministic.
final class PersistenceController {

    /// The app-wide on-disk stack. Lazily created on first access, so tests that use the
    /// in-memory `MockPersistence` never touch the device store.
    static let shared = PersistenceController()

    /// The managed object model, loaded exactly once. Creating multiple containers (e.g.
    /// one per test) that each load the model separately triggers CoreData's "multiple
    /// NSEntityDescriptions claim the NSManagedObject subclass" warnings, so every
    /// container shares this single instance.
    private static let managedObjectModel: NSManagedObjectModel = {
        guard let url = Bundle(for: PersistenceController.self).url(forResource: "RepToday", withExtension: "momd"),
              let model = NSManagedObjectModel(contentsOf: url) else {
            fatalError("Failed to locate the RepToday CoreData model in the app bundle")
        }
        return model
    }()

    /// The one model every container shares, for tests that build a store the way an earlier build did.
    static var sharedManagedObjectModel: NSManagedObjectModel { managedObjectModel }

    let container: NSPersistentContainer

    /// The main-queue context views and view models read from.
    var viewContext: NSManagedObjectContext { container.viewContext }

    /// - Parameter inMemory: when `true`, every entity is loaded into a single ephemeral `/dev/null`
    ///   store - the isolated, disk-free stack tests and previews use. When `false`, the production
    ///   Cloud + Local split described above is loaded.
    init(inMemory: Bool = false) {
        container = NSPersistentContainer(name: "RepToday", managedObjectModel: Self.managedObjectModel)
        if inMemory {
            Self.configureInMemoryStore(container)
        } else {
            Self.configureCloudAndLocalStores(container, in: NSPersistentContainer.defaultDirectoryURL())
        }
        Self.load(container)
    }

    /// The production Cloud + Local split on disk in `directory` - the exact store files and options
    /// the app opens, so a test can prove a store written by an earlier build (an earlier model
    /// version, or the iCloud-mirrored container) opens and keeps its data.
    init(localOnlyStoresIn directory: URL) {
        container = NSPersistentContainer(name: "RepToday", managedObjectModel: Self.managedObjectModel)
        Self.configureCloudAndLocalStores(container, in: directory)
        Self.load(container)
    }

    /// The compiled model version named `versionName` (e.g. `"RepToday"` for version 1), for migration
    /// tests that write a store the way an earlier build did.
    static func modelVersion(named versionName: String) -> NSManagedObjectModel? {
        Bundle(for: PersistenceController.self)
            .url(forResource: "RepToday", withExtension: "momd")
            .flatMap { NSManagedObjectModel(contentsOf: $0.appendingPathComponent("\(versionName).mom")) }
    }

    private static func load(_ container: NSPersistentContainer) {
        let coordinator = container.persistentStoreCoordinator
        container.loadPersistentStores { description, error in
            guard let error = error as NSError? else { return }
            // The Local store holds the device-bound active-session snapshot and the logged
            // Outside Activities. A load failure here (a corrupt or half-written sqlite from an
            // interrupted write or a full disk) must never brick the otherwise-offline-capable
            // core loop, so recover the standard CoreData way: destroy the store file and
            // re-add a fresh, empty one. Losing an in-progress session and the logged activities
            // is acceptable; crashing the whole app over it is not.
            if description.configuration == "Local", let url = description.url {
                do {
                    try coordinator.destroyPersistentStore(at: url, ofType: description.type, options: description.options)
                    try coordinator.addPersistentStore(
                        ofType: description.type,
                        configurationName: description.configuration,
                        at: url,
                        options: description.options
                    )
                    return
                } catch {
                    // The recreate also failed - now it is a genuine defect, not a runtime condition.
                    fatalError("Failed to load or recreate the RepToday local store: \(error)")
                }
            }
            // The Cloud store holds the user's history, which is never destroyed to recover; and no
            // URL to recover (e.g. the in-memory /dev/null store) is a genuine defect.
            fatalError("Failed to load the RepToday persistent store: \(error), \(error.userInfo)")
        }

        container.viewContext.automaticallyMergesChangesFromParent = true
        container.viewContext.mergePolicy = NSMergeByPropertyObjectTrumpMergePolicy
    }

    /// A single ephemeral store holding every entity (the model's default configuration) - the
    /// test/preview stack.
    private static func configureInMemoryStore(_ container: NSPersistentContainer) {
        guard let description = container.persistentStoreDescriptions.first else {
            fatalError("RepToday persistent container has no store description")
        }
        description.url = URL(fileURLWithPath: "/dev/null")
    }

    /// The production split: the `Cloud` configuration (`CDUser`, `CDWorkoutLog`, `CDSessionPolicy`)
    /// and the `Local` configuration (`CDActiveSession`, `CDOutsideActivity`, `CDSyncChange`,
    /// `CDCustomWorkout`). Both stores migrate lightweight across model versions (the description
    /// defaults: migrate automatically, infer the mapping), which is why every model change must stay
    /// additive.
    private static func configureCloudAndLocalStores(_ container: NSPersistentContainer, in baseURL: URL) {
        let cloud = NSPersistentStoreDescription(url: baseURL.appendingPathComponent("RepToday.sqlite"))
        cloud.configuration = "Cloud"
        // Persistent history and remote-change notifications were prerequisites for the iCloud mirror
        // the Cloud store had before accounts. They stay on: a store that tracked history opens
        // read-only without it, and every Cloud store written by an earlier build did.
        cloud.setOption(true as NSNumber, forKey: NSPersistentHistoryTrackingKey)
        cloud.setOption(true as NSNumber, forKey: NSPersistentStoreRemoteChangeNotificationPostOptionKey)

        let local = NSPersistentStoreDescription(url: baseURL.appendingPathComponent("RepToday-Local.sqlite"))
        local.configuration = "Local"

        container.persistentStoreDescriptions = [cloud, local]
    }
}
