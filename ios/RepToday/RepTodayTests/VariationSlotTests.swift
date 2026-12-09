import XCTest
@testable import RepToday

/// US-SZ02 (ADR-0018): the Variation slot. A 60-minute Push or Pull Day's fifth main slot took a
/// Variation of one of the day's current rungs once Trainer art existed for both Trainers. Since the
/// 30-minute cap (US-SC02) no session reaches that slot: the engine's entry holds every request at 30
/// minutes or less. What still runs is pinned here - no length reaches the slot, the catalog contract,
/// a Variation's role never advancing anything, and a swap never offering one. The shipping catalog
/// carries no Variation, so every case uses a test-only fixture: a copy of a real rung that declares
/// `variationOf` and sits alone in its own chain.
final class VariationSlotTests: XCTestCase {

    private var library: [Exercise] = []

    override func setUp() async throws {
        library = try await MockExerciseService().exercises()
    }

    /// A test-only Variation of `parentId`: the parent's numbers under a new id, alone in its own chain.
    private func variation(_ id: String, of parentId: String, audience: MovementAudience = .beginner) throws -> Exercise {
        var copy = try XCTUnwrap(library.first { $0.id == parentId }, parentId)
        copy.id = id
        copy.displayName = id
        copy.progressionChainId = id
        copy.progressionOrder = 0
        copy.regressionId = nil
        copy.progressionId = nil
        copy.variationOf = parentId
        copy.audience = audience
        // Only the parent rung takes a removed movement's place, or carries its card line (ADR-0020).
        copy.replaces = nil
        copy.cue = nil
        return copy
    }

    private func plan(
        _ day: TrainingDay,
        minutes: Int = 30,
        level: FitnessLevel = .beginner,
        injuries: [String] = [],
        library: [Exercise],
        logs: [WorkoutLog] = [],
        hasArt: @escaping (Exercise) -> Bool = { _ in true }
    ) -> SessionPlan {
        var plan = SessionAssembly.planSession(
            requestedMinutes: minutes,
            user: TrainingDayFixtures.user(level: level, injuries: injuries),
            library: library,
            recentLogs: logs,
            trainingDay: day,
            hasTrainerArt: hasArt,
            asOf: TrainingDayFixtures.asOf,
            calendar: TrainingDayFixtures.calendar
        )
        SessionAssembly.fit(&plan, targetSeconds: plan.requestedMinutes * 60)
        return plan
    }

    /// The day's current rung on `ladder` for a fresh beginner, read off the plan with no Variation.
    private func currentRung(_ day: TrainingDay, ladder: String) throws -> String {
        try XCTUnwrap(plan(day, library: library).stations.first { $0.role == .main && $0.exercise.progressionChainId == ladder }?.exercise.id)
    }

    // MARK: No length reaches the slot

    /// The Trainer-art check the slot asks still reads the app's own asset catalog through the Trainer
    /// resolver, which holds no art for the fixture - and does for a real rung.
    func testTheBundledTrainerArtCheckReadsTheAssetCatalog() throws {
        let fixture = try variation("test_variation", of: try currentRung(.push, ladder: "push_horizontal"))
        XCTAssertFalse(SessionAssembly.hasBundledTrainerArt(fixture))
        XCTAssertTrue(SessionAssembly.hasBundledTrainerArt(try XCTUnwrap(library.first { $0.id == "push_standard" })))
    }

    /// The slot was a 60-minute session's: with an eligible Variation and art for both Trainers, no length
    /// on offer reaches it, and neither does a 45 or 60 minute request, which the engine builds at 30.
    func testNoRequestReachesTheVariationSlot() throws {
        for (day, ladder) in [(TrainingDay.push, "push_horizontal"), (.pull, "pull_horizontal")] {
            let parent = try currentRung(day, ladder: ladder)
            let lib = library + [try variation("test_variation", of: parent)]
            for minutes in SessionLength.choices + [45, 60] {
                let stations = plan(day, minutes: minutes, library: lib).stations
                XCTAssertFalse(stations.contains { $0.role == .variation }, "\(day) \(minutes) min")
            }
        }
    }

    // MARK: Never advances

    /// A Variation never advances progression, Earned Reps or a Foundation: its log does not count, and a
    /// session logged at the top of the range leaves the parent's Earned Reps and rung where they were.
    func testAVariationNeverAdvancesAnything() throws {
        let station = TrainingDayFixtures.station("test_variation", pattern: .push, role: .variation, value: 30)
        XCTAssertFalse(station.countsForProgression)
        XCTAssertFalse(StationRole.variation.advancesProgression)
        XCTAssertFalse(StationRole.practice.advancesProgression)
        XCTAssertTrue(StationRole.main.advancesProgression)
        XCTAssertTrue(StationRole.core.advancesProgression)

        let parent = try currentRung(.push, ladder: "push_horizontal")
        let fixture = try variation("test_variation", of: parent)
        let lib = library + [fixture]
        let before = plan(.push, library: lib)
        let topSessions = (1...3).map { daysAgo in
            TrainingDayFixtures.log(
                [TrainingDayFixtures.station("test_variation", pattern: .push, role: .variation, value: 30, earned: 30)],
                completedAt: TrainingDayFixtures.date(daysAgo: daysAgo)
            )
        }
        let after = plan(.push, library: lib, logs: topSessions)
        let main = { (plan: SessionPlan) in plan.stations.first { $0.role == .main && $0.exercise.progressionChainId == "push_horizontal" } }
        XCTAssertEqual(main(after)?.exercise.id, parent, "the rung did not move")
        XCTAssertEqual(main(after)?.earned, main(before)?.earned, "the parent's Earned Reps did not move")
        let entry = try XCTUnwrap(lib.first { $0.id == "test_variation" })
        XCTAssertFalse(topSessions.contains { log in log.exercises.contains { RepGrammar.isAdvancementMet(by: $0, in: log, exercise: entry, level: .beginner) } })
    }

    /// A swap never hands a Variation into another slot, where its role could advance it.
    func testASwapNeverOffersAVariation() throws {
        let parent = try currentRung(.push, ladder: "push_horizontal")
        let lib = library + [try variation("test_variation", of: parent)]
        let user = TrainingDayFixtures.user(level: .beginner)
        let workout = SessionAssembly.assemble(
            requestedMinutes: 30, user: user, library: lib, recentLogs: [], trainingDay: .push,
            hasTrainerArt: { _ in true }, asOf: TrainingDayFixtures.asOf, calendar: TrainingDayFixtures.calendar
        )
        for prescription in workout.blocks.flatMap(\.exercises) {
            if case .substituted(let substitute) = ExerciseSwap.swap(prescription, in: workout, user: user, library: lib, recentLogs: []) {
                XCTAssertNil(substitute.exercise.variationOf, "\(prescription.exercise.id) swapped for a Variation")
            }
        }
    }

    // MARK: The catalog contract

    func testTheShippingCatalogCarriesNoVariation() {
        XCTAssertFalse(library.contains { $0.variationOf != nil })
    }

    func testTheLoaderAcceptsAVariationAndRejectsOneInALadderOrOfABadParent() throws {
        let parent = try currentRung(.push, ladder: "push_horizontal")
        let fixture = try variation("test_variation", of: parent)
        // The loader validates the whole file, withdrawn rungs included.
        let url = try XCTUnwrap(Bundle(for: MockExerciseService.self).url(forResource: "Exercises", withExtension: "json"))
        let library = try JSONDecoder().decode([Exercise].self, from: Data(contentsOf: url))
        XCTAssertNoThrow(try MockExerciseService(library: library + [fixture]))

        var inLadder = fixture
        inLadder.progressionChainId = "push_horizontal"
        inLadder.progressionOrder = library.filter { $0.progressionChainId == "push_horizontal" }.count
        XCTAssertThrowsError(try MockExerciseService(library: library + [inLadder])) { error in
            XCTAssertEqual(error as? ExerciseLibraryError, .variationInLadder(exerciseId: "test_variation"))
        }

        var missingParent = fixture
        missingParent.variationOf = "no_such_rung"
        XCTAssertThrowsError(try MockExerciseService(library: library + [missingParent])) { error in
            XCTAssertEqual(error as? ExerciseLibraryError, .variationParentInvalid(exerciseId: "test_variation", parentId: "no_such_rung"))
        }

        var otherPattern = fixture
        otherPattern.variationOf = "squat_bodyweight"
        XCTAssertThrowsError(try MockExerciseService(library: library + [otherPattern])) { error in
            XCTAssertEqual(error as? ExerciseLibraryError, .variationParentInvalid(exerciseId: "test_variation", parentId: "squat_bodyweight"))
        }
    }

    /// A Variation decodes from the catalog's JSON shape with its parent link, and the field is optional.
    func testTheVariationFieldDecodes() throws {
        let parent = try currentRung(.push, ladder: "push_horizontal")
        let fixture = try variation("test_variation", of: parent)
        let data = try JSONEncoder().encode(fixture)
        let json = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertTrue(json.contains("\"variationOf\":\"\(parent)\""), json)
        XCTAssertEqual(try JSONDecoder().decode(Exercise.self, from: data).variationOf, parent)
        let plain = try JSONEncoder().encode(try XCTUnwrap(library.first { $0.id == parent }))
        XCTAssertNil(try JSONDecoder().decode(Exercise.self, from: plain).variationOf)
    }
}
