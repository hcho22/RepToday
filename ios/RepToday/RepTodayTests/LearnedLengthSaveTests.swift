import XCTest
@testable import RepToday

/// A usual session length learned as the app opens changes only that length. The Programmer works from the
/// profile Today read, so whatever another phone or Settings saves before the length is written has to stay
/// (`AGENTS.md`, "Persistence": code that changes one field must not undo another writer's save).
///
/// Today, the Programmer, Settings, the sync and Core Data are the app's own; only the account server is a
/// stand-in, and a catalog that lets the other writers in while the Programmer waits for it.
final class LearnedLengthSaveTests: XCTestCase {

    @MainActor
    func testALengthLearnedOnOpeningKeepsWhatWasSavedMeanwhile() async throws {
        let stack = SyncTestStack()
        let server = FakeAccountServer()
        let sync = stack.engine(server)

        var opened = SyncFixtures.user()
        opened.profile.injuries = []
        opened.duration = .seeded(minutes: 20)
        try await stack.users.save(opened)
        for daysAgo in [14, 11, 9, 7, 4] {
            var log = SyncFixtures.log(daysAgo: daysAgo)
            log.requestedMinutes = 20
            log.durationMinutes = 12
            try await stack.logs.save(log)
        }
        _ = try await sync.sync()

        var fromTheOtherPhone = opened
        fromTheOtherPhone.profile.focusAreas = [.back]
        fromTheOtherPhone.phase = .strength
        await server.seed(
            .profile,
            recordId: opened.id,
            clientUpdatedAt: Date(),
            content: .profile(payload: try SyncFixtures.payload(fromTheOtherPhone), focusAreas: ["back"])
        )

        let catalog = InterruptedCatalog(try MockExerciseService()) { read in
            switch read {
            case 1:
                // Today is still looking for a reason to re-program.
                _ = try await sync.sync()
            case 2:
                // The Programmer is working out the new length.
                let settings = InjuryFlagsViewModel(userService: stack.users)
                await settings.load()
                settings.set(.knees, to: true)
                await settings.save()
            default:
                XCTFail("an unexpected read \(read) of the catalog")
            }
        }
        let today = ReadyViewModel(
            userService: stack.users,
            sessionPolicyService: DeterministicSessionPolicyService(
                store: stack.policies, exerciseService: catalog, userService: stack.users
            ),
            workoutEngine: OnDeviceWorkoutEngine(exerciseService: try MockExerciseService(), now: { SyncFixtures.base }),
            workoutLogService: stack.logs,
            now: { SyncFixtures.base }
        )

        await today.load()
        await today.reprogramTask?.value

        let onThePhone = try await stack.users.currentUser()
        assertHoldsEveryChange(try XCTUnwrap(onThePhone), "on the phone")

        _ = try await sync.sync()
        let row = await server.row(.profile, recordId: opened.id)
        guard case .profile(let payload, let focusAreas) = row?.content else {
            return XCTFail("the account holds no profile")
        }
        assertHoldsEveryChange(try SyncPayloadCoder.decode(User.self, from: payload), "in the account")
        XCTAssertEqual(focusAreas, ["back"], "in the account's own list")
    }

    private func assertHoldsEveryChange(_ user: User, _ place: String, line: UInt = #line) {
        XCTAssertEqual(user.duration.defaultMinutes, 15, "the length learned from five 12-minute sessions, \(place)", line: line)
        XCTAssertEqual(user.profile.injuries, ["knees"], "the injury switched on in Settings, \(place)", line: line)
        XCTAssertEqual(user.profile.focusAreas, [.back], "the other phone's focus area, \(place)", line: line)
        XCTAssertEqual(user.phase, .strength, "the phase earned on the other phone, \(place)", line: line)
    }
}

/// The real catalog, which first runs `during` with the number of the read, from 1: the reads are the
/// moments the Programmer waits, so another writer gets in there every time instead of once in a while.
private actor InterruptedCatalog: ExerciseServiceProtocol {
    private let catalog: MockExerciseService
    private let during: @MainActor (Int) async throws -> Void
    private var reads = 0

    init(_ catalog: MockExerciseService, during: @escaping @MainActor (Int) async throws -> Void) {
        self.catalog = catalog
        self.during = during
    }

    func exercises() async throws -> [Exercise] {
        reads += 1
        try await during(reads)
        return try await catalog.exercises()
    }

    func exercise(id: String) async throws -> Exercise? { try await catalog.exercise(id: id) }
    func exercises(for pillar: Pillar) async throws -> [Exercise] { try await catalog.exercises(for: pillar) }
    func exercises(for movementPattern: MovementPattern) async throws -> [Exercise] {
        try await catalog.exercises(for: movementPattern)
    }
    func exercises(for phase: Phase) async throws -> [Exercise] { try await catalog.exercises(for: phase) }
    func exercises(inDifficultyRange range: ClosedRange<Int>) async throws -> [Exercise] {
        try await catalog.exercises(inDifficultyRange: range)
    }
    func nextInChain(after id: String) async throws -> Exercise? { try await catalog.nextInChain(after: id) }
}
