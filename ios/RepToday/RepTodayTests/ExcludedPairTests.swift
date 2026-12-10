import XCTest
@testable import RepToday

/// Movements the catalog says never share a session (`Exercise.excludes`, ADR-0015's amendment):
/// Supine Floor Row and Single-Arm Supine Floor Row. The reproductions name the pair; the guard reads every
/// pair the catalog declares, so a later exclusion is held to the same rule without a new test.
final class ExcludedPairTests: XCTestCase {

    private var library: [Exercise] = []

    override func setUp() async throws {
        library = try await MockExerciseService().exercises()
    }

    private let floorRow = "pull_floor_row"
    private let singleArmFloorRow = "pull_floor_row_single_arm"

    private let asOf = TrainingDayFixtures.asOf
    private let calendar = TrainingDayFixtures.calendar

    // MARK: - Reproductions

    /// The reproduced bug: an advanced new user's first 20- and 30-minute Pull Day served Supine Floor Row
    /// as the row ladder's rung and Single-Arm Supine Floor Row as its Practice Movement.
    func testAnAdvancedNewUsersPullDayHoldsOnlyOneFloorRow() {
        let user = coldStartUser(level: .advanced)
        for minutes in [20, 30] {
            let workout = assemble(minutes, user: user, policy: .seeded(forFitnessLevel: .advanced), day: .pull)
            let served = ids(workout)
            XCTAssertTrue(served.contains(floorRow), "\(minutes) min: the row ladder's rung is Supine Floor Row: \(served.sorted())")
            XCTAssertFalse(served.contains(singleArmFloorRow), "\(minutes) min: both floor rows: \(served.sorted())")
        }
    }

    /// A seasoned intermediate standing on Supine Floor Row at 30 minutes - the scout's 34-in-38 Pull Days -
    /// whose Arms Focus Area gives the row ladder the Practice slot first now previews today's back
    /// accessory's rung above instead (Scapula Push-Up, ADR-0028): the Practice slot falls through to the
    /// next ladder's harder rung before it ever drops to a rung below.
    func testAPracticeBlockedByAnExclusionFallsThroughToTheNextLaddersHarderRung() throws {
        let logs = [pullLog(row: floorRow, postural: "pull_superman")]
        let workout = assemble(30, user: TrainingDayFixtures.user(level: .intermediate, focusAreas: [.arms]), logs: logs, day: .pull)
        let served = ids(workout)
        XCTAssertTrue(served.contains(floorRow), "\(served.sorted())")
        XCTAssertFalse(served.contains(singleArmFloorRow), "\(served.sorted())")
        let practice = try XCTUnwrap(stations(workout).first { $0.role == .practice }, "the slot still holds a Practice Movement")
        XCTAssertEqual(practice.exercise.id, "pull_scapula_push_up", "today's accessory's rung above, not the row ladder's rung below")
    }

    /// At the top of the row ladder the rung below is Supine Floor Row, which the session must not hold
    /// beside Single-Arm, so the slot goes to today's back accessory's harder rung (ADR-0028).
    func testAtTheTopRungThePracticeIsNotTheExcludedRungBelow() throws {
        let logs = [pullLog(row: singleArmFloorRow, postural: "pull_superman")]
        for level in FitnessLevel.allCases {
            let workout = assemble(30, user: TrainingDayFixtures.user(level: level, phase: .strength), logs: logs, day: .pull)
            let served = ids(workout)
            XCTAssertTrue(served.contains(singleArmFloorRow), "\(level): \(served.sorted())")
            XCTAssertFalse(served.contains(floorRow), "\(level): both floor rows: \(served.sorted())")
            let practice = try XCTUnwrap(stations(workout).first { $0.role == .practice }, "\(level)")
            XCTAssertEqual(practice.exercise.id, "pull_scapula_push_up", "\(level)")
        }
    }

    // MARK: - Rules the fall-through keeps

    /// A Return offers no Practice Movement, from any ladder, in either direction.
    func testAReturnOffersNoPracticeMovementFromAnyLadder() {
        let lapsed = [pullLog(row: singleArmFloorRow, postural: "pull_reverse_snow_angel", daysAgo: 20)]
        for day in [TrainingDay.push, .pull] {
            for level in FitnessLevel.allCases {
                let workout = assemble(30, user: TrainingDayFixtures.user(level: level), logs: lapsed, day: day)
                XCTAssertTrue(workout.wasReturn, "\(day) \(level)")
                XCTAssertFalse(stations(workout).contains { $0.role == .practice }, "\(day) \(level): \(ids(workout).sorted())")
            }
        }
    }

    /// During cold start a Practice Movement stays inside the Start Seed band, whichever ladder and
    /// direction fills the slot: the advanced band withholds Wall Scapular Pull and the posture ladder, so
    /// with Single-Arm excluded the 30-minute Pull Day takes no Practice rather than one below the band.
    func testDuringColdStartAPracticeStaysInsideTheStartSeedBand() {
        for level in FitnessLevel.allCases {
            let user = coldStartUser(level: level)
            let policy = SessionPolicy.seeded(forFitnessLevel: level)
            let withheld = ColdStartOverride.withheldByStartSeed(
                library: MovementAccess.available(in: library, level: level, phase: user.phase),
                user: user, sessionPolicy: policy, recentLogs: []
            )
            for day in TrainingDay.rotation {
                for minutes in [20, 30] {
                    let workout = assemble(minutes, user: user, policy: policy, day: day)
                    for practice in stations(workout) where practice.role == .practice {
                        XCTAssertFalse(withheld.contains(practice.exercise.id), "\(level) \(day) \(minutes) min: \(practice.exercise.id) is below the band")
                    }
                }
            }
        }
    }

    // MARK: - Swap

    /// A swap never hands back a movement a staying station excludes. The real catalog's difficulty band
    /// already keeps the floor rows apart on a swap, so this library makes Single-Arm a same-difficulty,
    /// same-cost peer of the station being swapped and the only pull movement outside the session, to
    /// prove the filter, not the band or the budget, holds them apart.
    func testASwapNeverHandsBackAMovementAStayingStationExcludes() throws {
        let logs = [pullLog(row: floorRow, postural: "pull_superman")]
        let user = TrainingDayFixtures.user(level: .advanced)
        let workout = assemble(30, user: user, logs: logs, day: .pull)
        let served = ids(workout)
        XCTAssertTrue(served.contains(floorRow), "\(served.sorted())")
        let slot = try XCTUnwrap(
            stations(workout).first { $0.exercise.movementPattern == .pull && $0.exercise.id != floorRow && !$0.exercise.isHold },
            "\(served.sorted())"
        )
        var inBand = library.filter { $0.movementPattern != .pull || served.contains($0.id) || $0.id == singleArmFloorRow }
        let index = try XCTUnwrap(inBand.firstIndex { $0.id == singleArmFloorRow })
        // Priced like the slot, so the time budget cannot be what turns it away either.
        inBand[index].difficulty = slot.exercise.difficulty
        inBand[index].isPerSide = slot.exercise.isPerSide
        inBand[index].defaultReps = slot.exercise.defaultReps
        inBand[index].estimatedTimePerSetSeconds = slot.exercise.estimatedTimePerSetSeconds

        let guarded = ExerciseSwap.swap(slot, in: workout, user: user, library: inBand, recentLogs: logs)
        if case .substituted(let substitute) = guarded {
            XCTAssertNotEqual(substitute.exercise.id, singleArmFloorRow)
        }

        // The control strips the pair from the library and from the session's own copies, since the filter
        // reads an exclusion from either side.
        var unguarded = inBand
        for i in unguarded.indices { unguarded[i].excludes = nil }
        var unguardedWorkout = workout
        for b in unguardedWorkout.blocks.indices {
            for e in unguardedWorkout.blocks[b].exercises.indices { unguardedWorkout.blocks[b].exercises[e].exercise.excludes = nil }
        }
        guard case .substituted(let unguardedSubstitute) = ExerciseSwap.swap(
            slot, in: unguardedWorkout, user: user, library: unguarded, recentLogs: logs
        ) else {
            return XCTFail("non-vacuous: without the exclusion the swap finds Single-Arm")
        }
        XCTAssertEqual(unguardedSubstitute.exercise.id, singleArmFloorRow, "non-vacuous: without the exclusion the swap would pick it")
    }

    // MARK: - Catalog

    func testTheCatalogDeclaresTheFloorRowPairOnBothMovements() throws {
        let row = try XCTUnwrap(library.first { $0.id == floorRow })
        let singleArm = try XCTUnwrap(library.first { $0.id == singleArmFloorRow })
        XCTAssertEqual(row.excludes, [singleArmFloorRow])
        XCTAssertEqual(singleArm.excludes, [floorRow])
        XCTAssertTrue(row.excludes(singleArm))
        XCTAssertFalse(row.canJoin([singleArm]))
    }

    func testTheLoaderRejectsAOneSidedExclusion() throws {
        let library = try catalog { $0[index(singleArmFloorRow, in: $0)].excludes = nil }
        XCTAssertThrowsError(try MockExerciseService(library: library)) { error in
            XCTAssertEqual(error as? ExerciseLibraryError, .exclusionInvalid(exerciseId: floorRow, excludedId: singleArmFloorRow))
        }
    }

    func testTheLoaderRejectsAnExclusionOfAnUnknownMovement() throws {
        let library = try catalog { $0[index(floorRow, in: $0)].excludes = ["pull_nope"] }
        XCTAssertThrowsError(try MockExerciseService(library: library)) { error in
            XCTAssertEqual(error as? ExerciseLibraryError, .exclusionInvalid(exerciseId: floorRow, excludedId: "pull_nope"))
        }
    }

    func testTheLoaderRejectsAMovementExcludingItself() throws {
        let library = try catalog { $0[index("pull_superman", in: $0)].excludes = ["pull_superman"] }
        XCTAssertThrowsError(try MockExerciseService(library: library)) { error in
            XCTAssertEqual(error as? ExerciseLibraryError, .exclusionInvalid(exerciseId: "pull_superman", excludedId: "pull_superman"))
        }
    }

    // MARK: - Guard

    private enum Regime: String, CaseIterable {
        /// No history and no cold start.
        case fresh
        /// A new user inside the cold-start window, on the seeded policy.
        case coldStart
        /// Standing on Supine Floor Row, and separately on Single-Arm, with recent history.
        case atFloorRow
        case atSingleArm
        /// The same, three weeks ago: a Return.
        case returning
    }

    /// Across levels (and a Strength-Phase user), every length 5-30, every Training Day, fresh, cold-start,
    /// seeded and returning histories, Focus Area sets, Different workout presses, and a swap of every
    /// station, no session ever holds a pair the catalog excludes.
    func testNoSessionHoldsAnExcludedPair() {
        XCTAssertTrue(library.contains { $0.excludes?.isEmpty == false }, "the catalog declares at least one pair")
        let focusSets: [[FocusArea]] = [[], [.arms], [.back], FocusArea.allCases]
        let users: [(FitnessLevel, Phase)] = FitnessLevel.allCases.map { ($0, .discipline) } + [(.beginner, .strength), (.advanced, .strength)]
        var sessions = 0
        var swaps = 0
        for regime in Regime.allCases {
            for (level, phase) in users {
                for focusAreas in focusSets {
                    var user = TrainingDayFixtures.user(level: level, phase: phase, focusAreas: focusAreas)
                    if regime == .coldStart { user.coldStart = User.ColdStart(sessionsLogged: 0, active: true) }
                    let policy = regime == .coldStart ? SessionPolicy.seeded(forFitnessLevel: level) : .default
                    let logs = history(for: regime)
                    for day in TrainingDay.rotation {
                        for minutes in SessionLength.choices {
                            let label = "\(regime) \(level) \(phase) \(focusAreas.map(\.rawValue)) \(day) \(minutes) min"
                            let checked = checkSessionAndPresses(minutes, user: user, policy: policy, logs: logs, day: day, presses: 2, label: label)
                            sessions += checked.sessions
                            swaps += checked.swaps
                        }
                    }
                }
            }
        }
        print("EXCLUDED PAIR GUARD: \(sessions) sessions, \(swaps) swaps")
    }

    /// Day by day, the way a real user moves through the Rotation from their first session - cold start,
    /// its handoff, climbing the ladders - at 20 and 30 minutes, every session, its Different workout
    /// presses and its swaps holding no excluded pair.
    func testNoSessionAlongARealHistoryHoldsAnExcludedPair() {
        var sessions = 0
        var swaps = 0
        for level in FitnessLevel.allCases {
            for minutes in [20, 30] {
                var user = coldStartUser(level: level)
                var policy = SessionPolicy.seeded(forFitnessLevel: level)
                var logs: [WorkoutLog] = []
                for dayIndex in 0..<45 {
                    let today = calendar.date(byAdding: .day, value: dayIndex - 45, to: asOf)!
                    let label = "\(level) \(minutes) min day \(dayIndex)"
                    let workout = SessionAssembly.assemble(
                        requestedMinutes: minutes, user: user, library: library, recentLogs: logs,
                        sessionPolicy: policy, asOf: today, calendar: calendar
                    )
                    let checked = checkSessionAndPresses(minutes, user: user, policy: policy, logs: logs, day: nil, presses: 1, label: label, asOf: today)
                    sessions += checked.sessions
                    swaps += checked.swaps
                    logs.append(completedLog(of: workout, at: today))
                    let outcome = ColdStartHandoff.afterCompletedSession(user: user, sessionPolicy: policy, recentLogs: logs)
                    user = outcome.user
                    policy = outcome.sessionPolicy
                }
                XCTAssertTrue(
                    logs.contains { $0.exercises.contains { $0.exerciseId == floorRow || $0.exerciseId == singleArmFloorRow } } || level == .beginner,
                    "\(level) \(minutes) min: the simulation reaches the floor rows"
                )
            }
        }
        print("EXCLUDED PAIR HISTORY GUARD: \(sessions) sessions, \(swaps) swaps")
    }

    // MARK: - Helpers

    private func checkSessionAndPresses(
        _ minutes: Int, user: User, policy: SessionPolicy, logs: [WorkoutLog], day: TrainingDay?,
        presses: Int, label: String, asOf: Date? = nil
    ) -> (sessions: Int, swaps: Int) {
        let when = asOf ?? self.asOf
        var variation = SessionVariation.none
        var sessions = 0
        var swaps = 0
        for press in 0...presses {
            let workout = SessionAssembly.assemble(
                requestedMinutes: minutes, user: user, library: library, recentLogs: logs,
                sessionPolicy: policy, variation: variation, trainingDay: day, asOf: when, calendar: calendar
            )
            assertNoExcludedPair(workout, "\(label) press \(press)")
            sessions += 1
            if press == 0 {
                for slot in workout.blocks.flatMap(\.exercises) where slot.exercise.pillar == .strength {
                    guard case .substituted(let substitute) = ExerciseSwap.swap(
                        slot, in: workout, user: user, library: library, recentLogs: logs, sessionPolicy: policy
                    ) else { continue }
                    assertNoExcludedPair(replacing(slot, with: substitute, in: workout), "\(label) swap \(slot.exercise.id)")
                    swaps += 1
                }
            }
            variation = variation.advanced(past: workout)
        }
        return (sessions, swaps)
    }

    private func assertNoExcludedPair(_ workout: Workout, _ label: String, file: StaticString = #filePath, line: UInt = #line) {
        let byId = Dictionary(library.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let served = workout.blocks.flatMap(\.exercises).compactMap { byId[$0.exercise.id] }
        for (index, exercise) in served.enumerated() {
            for other in served[(index + 1)...] where exercise.excludes(other) {
                XCTFail("\(label): holds \(exercise.id) with \(other.id)", file: file, line: line)
            }
        }
    }

    private func replacing(_ slot: PrescribedExercise, with substitute: PrescribedExercise, in workout: Workout) -> Workout {
        var result = workout
        for b in result.blocks.indices {
            for e in result.blocks[b].exercises.indices where result.blocks[b].exercises[e].id == slot.id {
                result.blocks[b].exercises[e] = substitute
            }
        }
        return result
    }

    private func history(for regime: Regime) -> [WorkoutLog] {
        switch regime {
        case .fresh, .coldStart: return []
        case .atFloorRow: return [pullLog(row: floorRow, postural: "pull_superman")] + otherDays(daysAgo: 2)
        case .atSingleArm: return [pullLog(row: singleArmFloorRow, postural: "pull_reverse_snow_angel")] + otherDays(daysAgo: 2)
        case .returning: return [pullLog(row: floorRow, postural: "pull_superman", daysAgo: 25)] + otherDays(daysAgo: 24)
        }
    }

    /// A Push and a Legs Day, so the Rotation and the Core Sprinkle have history to read.
    private func otherDays(daysAgo: Int) -> [WorkoutLog] {
        [
            TrainingDayFixtures.log([
                TrainingDayFixtures.station("push_standard", pattern: .push, earned: 20),
                TrainingDayFixtures.station("push_floor_dips", pattern: .push, earned: 15),
            ], completedAt: TrainingDayFixtures.date(daysAgo: daysAgo + 2)),
            TrainingDayFixtures.log([
                TrainingDayFixtures.station("squat_bodyweight", pattern: .squat, earned: 20),
                TrainingDayFixtures.station("hinge_glute_bridge", pattern: .hinge, earned: 20),
            ], completedAt: TrainingDayFixtures.date(daysAgo: daysAgo)),
        ]
    }

    /// A Pull Day that worked the row ladder and the posture ladder in one session (ADR-0028).
    private func pullLog(row: String, postural: String, daysAgo: Int = 3) -> WorkoutLog {
        TrainingDayFixtures.log([
            TrainingDayFixtures.station(row, pattern: .pull, value: 20, earned: 20),
            TrainingDayFixtures.station(postural, pattern: .pull, value: 20, earned: 20, isHold: postural == "pull_superman"),
        ], completedAt: TrainingDayFixtures.date(daysAgo: daysAgo))
    }

    private func coldStartUser(level: FitnessLevel) -> User {
        var user = TrainingDayFixtures.user(level: level)
        user.coldStart = User.ColdStart(sessionsLogged: 0, active: true)
        return user
    }

    private func assemble(
        _ minutes: Int, user: User, logs: [WorkoutLog] = [], policy: SessionPolicy = .default, day: TrainingDay
    ) -> Workout {
        SessionAssembly.assemble(
            requestedMinutes: minutes, user: user, library: library, recentLogs: logs,
            sessionPolicy: policy, trainingDay: day, asOf: asOf, calendar: calendar
        )
    }

    private func stations(_ workout: Workout) -> [PrescribedExercise] {
        workout.blocks.filter { SessionAssembly.isCircuit($0.category) }.flatMap(\.exercises)
    }

    private func ids(_ workout: Workout) -> Set<String> {
        Set(workout.blocks.flatMap(\.exercises).map(\.exercise.id))
    }

    /// A session completed as prescribed, logged the way the player writes it.
    private func completedLog(of workout: Workout, at date: Date) -> WorkoutLog {
        WorkoutLog(
            id: UUID(), workoutId: workout.id, completedAt: date,
            requestedMinutes: workout.requestedMinutes, durationMinutes: workout.requestedMinutes,
            wasReturn: workout.wasReturn, shape: workout.shape, focusPillar: workout.focusPillar,
            perceivedDifficulty: .justRight,
            exercises: workout.blocks.flatMap(\.exercises).map { prescription in
                LoggedExercise(
                    id: UUID(),
                    exerciseId: prescription.exercise.id,
                    pillar: prescription.exercise.pillar,
                    movementPattern: prescription.exercise.movementPattern,
                    completedSets: Array(
                        repeating: CompletedSet(reps: prescription.reps, durationSeconds: prescription.durationSeconds),
                        count: prescription.sets
                    ),
                    skipped: false,
                    role: prescription.role,
                    earnedReps: prescription.earnedReps,
                    earnedDurationSeconds: prescription.earnedDurationSeconds
                )
            }
        )
    }

    private func catalog(editing edit: (inout [Exercise]) -> Void) throws -> [Exercise] {
        let bundle = Bundle(for: MockExerciseService.self)
        let url = try XCTUnwrap(bundle.url(forResource: "Exercises", withExtension: "json"))
        var library = try JSONDecoder().decode([Exercise].self, from: Data(contentsOf: url))
        edit(&library)
        return library
    }

    private func index(_ id: String, in library: [Exercise]) -> Int {
        library.firstIndex { $0.id == id }!
    }
}
