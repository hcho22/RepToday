import CoreData
import XCTest
@testable import RepToday

/// The 30-minute session cap's lengths and clamps (US-SC01, US-SC02): `SessionLength` owns the five
/// lengths on offer, and every place a stored, learned, chosen or requested length enters snaps or clamps
/// through it, so no length past 30 reaches the engine, Today or the Coach. Past records keep what they
/// stored.
final class SessionLengthCapTests: XCTestCase {

    // MARK: - The owner (US-SC01)

    func testTheLengthsOnOfferAreFiveToThirty() {
        XCTAssertEqual(SessionLength.choices, [5, 10, 15, 20, 30])
        XCTAssertEqual(SessionLength.range, 5...30)
        XCTAssertEqual(SessionLength.shortest, 5)
        XCTAssertEqual(SessionLength.longest, 30)
        XCTAssertTrue(SessionLength.isOffered(30))
        XCTAssertFalse(SessionLength.isOffered(45))
        XCTAssertFalse(SessionLength.isOffered(60))
    }

    func testSnappingLandsOnALengthOnOfferAndTiesGoShorter() {
        XCTAssertEqual(SessionLength.snapped(45), 30)
        XCTAssertEqual(SessionLength.snapped(60), 30)
        XCTAssertEqual(SessionLength.snapped(37.5), 30)
        XCTAssertEqual(SessionLength.snapped(12.5), 10, "a tie goes to the shorter length")
        XCTAssertEqual(SessionLength.snapped(25), 20, "a tie goes to the shorter length")
        XCTAssertEqual(SessionLength.snapped(20), 20)
        XCTAssertEqual(SessionLength.snapped(1), 5)
        for minutes in SessionLength.choices {
            XCTAssertEqual(SessionLength.snapped(minutes), minutes, "a length on offer stays itself")
        }
    }

    func testClampingHoldsARequestInsideTheRange() {
        XCTAssertEqual(SessionLength.clamped(60), 30)
        XCTAssertEqual(SessionLength.clamped(45), 30)
        XCTAssertEqual(SessionLength.clamped(25), 25, "a request inside the range is sized as asked")
        XCTAssertEqual(SessionLength.clamped(2), 5)
    }

    // MARK: - User.Duration (US-SC02)

    private func decodeDuration(_ json: String) throws -> User.Duration {
        try PersistenceCoder.decoder.decode(User.Duration.self, from: Data(json.utf8))
    }

    func testADurationStoredPastTheCapDecodesAsThirty() throws {
        let duration = try decodeDuration(#"{"defaultMinutes":60,"onboardingSeedMinutes":45,"completedDurationEWMA":60}"#)
        XCTAssertEqual(duration, User.Duration(defaultMinutes: 30, onboardingSeedMinutes: 30, completedDurationEWMA: 30))
    }

    func testADurationInsideTheCapDecodesUnchanged() throws {
        let duration = try decodeDuration(#"{"defaultMinutes":20,"onboardingSeedMinutes":20,"completedDurationEWMA":18.5}"#)
        XCTAssertEqual(duration, User.Duration(defaultMinutes: 20, onboardingSeedMinutes: 20, completedDurationEWMA: 18.5))
        let fresh = try decodeDuration(#"{"defaultMinutes":15,"onboardingSeedMinutes":15}"#)
        XCTAssertEqual(fresh, .seeded(minutes: 15))
    }

    func testAUserPulledFromAnAccountReadsItsDurationSnapped() throws {
        var user = TrainingDayFixtures.user()
        user.duration = User.Duration(defaultMinutes: 60, onboardingSeedMinutes: 60, completedDurationEWMA: 48)
        let payload = try SyncPayloadCoder.encode(user)
        XCTAssertTrue(payload.contains(#""defaultMinutes":60"#), "the encoded copy holds the 60, as an older build wrote it")

        let pulled = try SyncPayloadCoder.decode(User.self, from: payload)
        XCTAssertEqual(pulled.duration, User.Duration(defaultMinutes: 30, onboardingSeedMinutes: 30, completedDurationEWMA: 30))
    }

    func testSeedingSnapsTheAnswer() {
        XCTAssertEqual(User.Duration.seeded(minutes: 60), .seeded(minutes: 30))
        XCTAssertEqual(User.Duration.seeded(minutes: 45).defaultMinutes, 30)
        XCTAssertEqual(User.Duration.seeded(minutes: 45).onboardingSeedMinutes, 30)
        XCTAssertEqual(User.Duration.seeded(minutes: 20).defaultMinutes, 20)
    }

    // MARK: - Today's choices (US-SC02)

    func testAStoredLengthPastTheCapIsDroppedOnRead() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "SessionLengthCapTests-\(UUID().uuidString)"))
        let store = DefaultsTodayChoicesStore(defaults: defaults)
        // Written by an older build, before the cap: today at 60 minutes, training anyway.
        let stored = TodayChoices(day: "2026-12-08", rest: .trainAnyway, minutes: 60, swappedOut: ["push_wide"])
        defaults.set(try JSONEncoder().encode(stored), forKey: DefaultsTodayChoicesStore.key)

        let read = store.choices(on: "2026-12-08")
        XCTAssertNil(read.minutes, "a length Rep Today does not offer is dropped")
        XCTAssertEqual(read.rest, .trainAnyway, "the other choices are kept")
        XCTAssertEqual(read.swappedOut, ["push_wide"])

        let inMemory = InMemoryTodayChoicesStore(stored)
        XCTAssertNil(inMemory.choices(on: "2026-12-08").minutes)

        store.save(TodayChoices(day: "2026-12-08", rest: nil, minutes: 20, swappedOut: []))
        XCTAssertEqual(store.choices(on: "2026-12-08").minutes, 20, "a length on offer is kept")
    }

    /// The Coach's view of today reports at most 30, whether the 60 sat in today's choices or in the
    /// stored default.
    func testTheCoachsViewOfTodayNeverReportsALengthPastTheCap() async throws {
        let asOf = TrainingDayFixtures.asOf
        let day = TodayChoices.dayKey(for: asOf, calendar: TrainingDayFixtures.calendar)
        var user = TrainingDayFixtures.user()
        let pulled = try SyncPayloadCoder.decode(User.self, from: {
            var stored = user
            stored.duration = User.Duration(defaultMinutes: 60, onboardingSeedMinutes: 60, completedDurationEWMA: nil)
            return try SyncPayloadCoder.encode(stored)
        }())
        user = pulled

        func snapshotMinutes(choices: TodayChoices?) async throws -> Int? {
            let reader = CoachTodayReader(
                userService: MockUserService(user: user),
                workoutLogService: MockWorkoutLogService(logs: []),
                outsideActivityService: InMemoryOutsideActivityService(),
                sessionPolicyService: MockSessionPolicyService(),
                workoutEngine: OnDeviceWorkoutEngine(exerciseService: try MockExerciseService(), now: { asOf }),
                todayChoices: InMemoryTodayChoicesStore(choices),
                now: { asOf },
                calendar: TrainingDayFixtures.calendar
            )
            return await reader.snapshot()?.minutes
        }

        let fromDefault = try await snapshotMinutes(choices: nil)
        XCTAssertEqual(fromDefault, 30)
        let fromChoice = try await snapshotMinutes(choices: TodayChoices(day: day, rest: nil, minutes: 60, swappedOut: []))
        XCTAssertEqual(fromChoice, 30)
    }

    // MARK: - The stored record is rewritten once (US-SC02)

    @MainActor
    func testARecordStoredPastTheCapReadsAsThirtyAndIsSavedOnce() async throws {
        let controller = MockPersistence.controller()
        let context = controller.viewContext
        let service = CoreDataUserService(context: context)

        // A record as an older build left it: a 60-minute default chosen at onboarding.
        var user = TrainingDayFixtures.user()
        user.profile.typicalAvailableMinutes = 60
        user.duration = User.Duration(defaultMinutes: 60, onboardingSeedMinutes: 60, completedDurationEWMA: 55)
        try await service.save(user)
        try await context.perform {
            for change in try context.fetch(CDSyncChange.fetchRequest()) { context.delete(change) }
            try context.save()
        }

        let first = try await service.currentUser()
        let read = try XCTUnwrap(first)
        XCTAssertEqual(read.duration, User.Duration(defaultMinutes: 30, onboardingSeedMinutes: 30, completedDurationEWMA: 30))
        XCTAssertEqual(read.profile.typicalAvailableMinutes, 60, "the profile's typical availability is not rewritten")

        let (storedDuration, changes) = try await context.perform {
            let record = try XCTUnwrap(try context.fetch(CDUser.fetchRequest()).first)
            let stored = try PersistenceCoder.decoder.decode(User.Duration.Stored.self, from: try XCTUnwrap(record.durationData))
            return (stored, try context.fetch(CDSyncChange.fetchRequest()))
        }
        XCTAssertEqual(storedDuration.defaultMinutes, 30, "the record is rewritten, snapped")
        XCTAssertEqual(storedDuration.onboardingSeedMinutes, 30)
        XCTAssertEqual(storedDuration.completedDurationEWMA, 30)
        XCTAssertEqual(changes.map(\.recordType), [SyncRecordType.profile.rawValue], "the account is told once")
        let revision = changes.first?.revision

        let second = try await service.currentUser()
        XCTAssertEqual(second, read)
        let after = try await context.perform { try context.fetch(CDSyncChange.fetchRequest()) }
        XCTAssertEqual(after.count, 1)
        XCTAssertEqual(after.first?.revision, revision, "a record already inside the cap is not saved again")
        XCTAssertFalse(context.hasChanges)
    }

    @MainActor
    func testARecordInsideTheCapIsNeverRewrittenByAReading() async throws {
        let controller = MockPersistence.controller()
        let context = controller.viewContext
        let service = CoreDataUserService(context: context)
        try await service.save(TrainingDayFixtures.user())
        try await context.perform {
            for change in try context.fetch(CDSyncChange.fetchRequest()) { context.delete(change) }
            try context.save()
        }

        _ = try await service.currentUser()
        let changes = try await context.perform { try context.fetch(CDSyncChange.fetchRequest()) }
        XCTAssertTrue(changes.isEmpty)
    }

    @MainActor
    func testARewriteThatCannotBeSavedNeverFailsTheReadAndIsTriedAgain() async throws {
        let controller = MockPersistence.controller()
        let service = CoreDataUserService(context: controller.viewContext)
        var user = TrainingDayFixtures.user()
        user.duration = User.Duration(defaultMinutes: 60, onboardingSeedMinutes: 60, completedDurationEWMA: 55)
        try await service.save(user)
        let context = controller.viewContext
        try await context.perform {
            for change in try context.fetch(CDSyncChange.fetchRequest()) { context.delete(change) }
            try context.save()
        }

        let failing = SaveFailingContext(concurrencyType: .mainQueueConcurrencyType)
        failing.persistentStoreCoordinator = controller.container.persistentStoreCoordinator
        let read = try await CoreDataUserService(context: failing).currentUser()
        XCTAssertEqual(read?.duration, User.Duration(defaultMinutes: 30, onboardingSeedMinutes: 30, completedDurationEWMA: 30),
                       "the read still answers, snapped")
        let (failingDirty, failingChanges, failingStored) = try await failing.perform {
            let record = try XCTUnwrap(try failing.fetch(CDUser.fetchRequest()).first)
            let stored = try PersistenceCoder.decoder.decode(User.Duration.Stored.self, from: try XCTUnwrap(record.durationData))
            return (failing.hasChanges, try failing.fetch(CDSyncChange.fetchRequest()).count, stored.defaultMinutes)
        }
        XCTAssertFalse(failingDirty, "the unsaved rewrite is undone")
        XCTAssertEqual(failingChanges, 0, "no outbox entry is left behind")
        XCTAssertEqual(failingStored, 60, "the record keeps what it stored until a rewrite is saved")

        _ = try await service.currentUser()
        let (stored, changes) = try await context.perform {
            let record = try XCTUnwrap(try context.fetch(CDUser.fetchRequest()).first)
            let stored = try PersistenceCoder.decoder.decode(User.Duration.Stored.self, from: try XCTUnwrap(record.durationData))
            return (stored.defaultMinutes, try context.fetch(CDSyncChange.fetchRequest()).count)
        }
        XCTAssertEqual(stored, 30, "a later read saves the rewrite")
        XCTAssertEqual(changes, 1)
    }

    // MARK: - The Coach's length proposals (US-SC02)

    /// A Coach server that still offers 45 or 60 proposes 30: the card, the applied choice and Today agree.
    @MainActor
    func testACoachLengthProposalPastTheCapIsSnappedAndAppliedAsThirty() async throws {
        let json = #"{"id":"m1","role":"coach","text":"Here.","createdAt":1794000000000,"proposals":[{"id":"p1","kind":"todayLength","status":"proposed","minutes":60}]}"#
        let message = try JSONDecoder().decode(CoachMessage.self, from: Data(json.utf8))
        let action = try XCTUnwrap(message.proposals.first?.action)
        XCTAssertEqual(action, .todayLength(minutes: 30))

        let now = TrainingDayFixtures.asOf
        let today = TodayChoices.dayKey(for: now)
        let user = TrainingDayFixtures.user()
        XCTAssertNotEqual(user.duration.defaultMinutes, 30)
        let choices = InMemoryTodayChoicesStore()
        let suite = "SessionLengthCapTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let applier = CoachProposalApplier(
            userService: MockUserService(user: user),
            outsideActivityService: InMemoryOutsideActivityService(),
            todayChoices: choices,
            reminders: CoachReminderService(defaults: defaults, scheduler: RecordingReminderNotificationScheduler(permission: .notDetermined, grantsOnRequest: true)),
            customWorkouts: InMemoryCustomWorkoutService(),
            planInputsChanged: {},
            now: { now }
        )
        let undo = try await applier.apply(action)
        XCTAssertEqual(choices.choices(on: today).minutes, 30)

        let ready = ReadyViewModel(
            userService: MockUserService(user: user),
            sessionPolicyService: MockSessionPolicyService(),
            workoutEngine: OnDeviceWorkoutEngine(exerciseService: try MockExerciseService(), now: { now }),
            workoutLogService: MockWorkoutLogService(logs: []),
            todayChoicesStore: choices,
            now: { now }
        )
        await ready.load()
        XCTAssertEqual(ready.selectedMinutes, 30)
        XCTAssertEqual(ready.workout?.requestedMinutes, 30)

        try await applier.undo(undo)
        XCTAssertNil(choices.choices(on: today).minutes, "Undo puts back the length chosen before")
    }

    // MARK: - The engine's entry (US-SC02)

    func testTheEngineNeverBuildsASessionPastThirtyMinutes() async throws {
        let library = try await MockExerciseService().exercises()
        var user = TrainingDayFixtures.user(level: .beginner)
        user.coldStart = User.ColdStart(sessionsLogged: 6, active: false)
        for day in TrainingDay.allCases {
            func session(_ minutes: Int) -> Workout {
                SessionAssembly.assemble(
                    requestedMinutes: minutes, user: user, library: library, recentLogs: [],
                    trainingDay: day, asOf: TrainingDayFixtures.asOf, calendar: TrainingDayFixtures.calendar
                )
            }
            let thirty = session(30)
            for minutes in [45, 60, 600] {
                let workout = session(minutes)
                XCTAssertEqual(workout.requestedMinutes, 30, "\(day) at \(minutes) is built at 30")
                XCTAssertLessThanOrEqual(SessionAssembly.plannedSeconds(of: workout), 30 * 60 + SessionAssembly.toleranceSeconds,
                                         "\(day) at \(minutes) plans no more than 30 minutes")
                XCTAssertEqual(SessionAssembly.plannedSeconds(of: workout), SessionAssembly.plannedSeconds(of: thirty),
                               "\(day) at \(minutes) plans what the 30-minute session plans")
                XCTAssertEqual(workout.blocks.flatMap(\.exercises).map(\.exercise.id), thirty.blocks.flatMap(\.exercises).map(\.exercise.id),
                               "\(day) at \(minutes) is the 30-minute session")
            }

            let plan = SessionAssembly.planSession(
                requestedMinutes: 60, user: user, library: library, recentLogs: [],
                trainingDay: day, asOf: TrainingDayFixtures.asOf, calendar: TrainingDayFixtures.calendar
            )
            XCTAssertEqual(plan.requestedMinutes, 30, "the slot plan is made for 30")
        }
    }
}

/// A context whose saves always fail, standing in for a full disk or a store that refuses the write.
private final class SaveFailingContext: NSManagedObjectContext {
    override func save() throws {
        throw CocoaError(.fileWriteOutOfSpace)
    }
}
