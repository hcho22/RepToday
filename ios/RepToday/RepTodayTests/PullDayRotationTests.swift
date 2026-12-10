import XCTest
@testable import RepToday

/// ADR-0028: a Pull Day trains the row ladder and **today's back accessory** - the posture ladder one Pull
/// Day, the stability ladder the next - so consecutive Pull Days differ; Reverse Snow Angel and Prone Y-T-W
/// Raises are intermediate staples; and no accessory makes a Pull Day longer than Reverse Snow Angel did.
final class PullDayRotationTests: XCTestCase {

    private var library: [Exercise] = []
    private let calendar = TrainingDayFixtures.calendar

    override func setUp() async throws {
        try await super.setUp()
        library = try await MockExerciseService().exercises()
    }

    // MARK: - Helpers

    private static let accessoryLadders = Set(TrainingDay.pullAccessoryLadders)

    /// `count` Pull Days in a row at `minutes`, three days apart, each logged complete and rated "just right"
    /// before the next is built.
    private func pullDays(
        _ count: Int,
        minutes: Int,
        level: FitnessLevel,
        focusAreas: [FocusArea] = [],
        library: [Exercise]? = nil
    ) -> [Workout] {
        let user = TrainingDayFixtures.user(level: level, focusAreas: focusAreas)
        var logs: [WorkoutLog] = []
        var days: [Workout] = []
        for index in 0..<count {
            let asOf = calendar.date(byAdding: .day, value: index * 3, to: TrainingDayFixtures.asOf)!
            let workout = SessionAssembly.assemble(
                requestedMinutes: minutes, user: user, library: library ?? self.library, recentLogs: logs,
                trainingDay: .pull, asOf: asOf, calendar: calendar
            )
            days.append(workout)
            logs.append(completed(workout, at: asOf))
        }
        return days
    }

    private func completed(_ workout: Workout, at date: Date) -> WorkoutLog {
        WorkoutLog(
            id: UUID(),
            workoutId: workout.id,
            completedAt: date,
            requestedMinutes: workout.requestedMinutes,
            durationMinutes: workout.requestedMinutes,
            shape: workout.shape,
            focusPillar: workout.focusPillar,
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

    private func mainLadders(_ workout: Workout) -> [String] {
        workout.blocks.flatMap(\.exercises).filter { $0.role == .main }.map(\.exercise.progressionChainId)
    }

    private func trainingStations(_ workout: Workout) -> [PrescribedExercise] {
        workout.blocks.flatMap(\.exercises).filter { $0.role != nil }
    }

    // MARK: - The rotation

    /// From 10 minutes every Pull Day trains the row ladder and exactly one back-accessory ladder, and the
    /// accessory turns over from one Pull Day to the next, at every level.
    func testTheRowLadderTrainsEveryPullDayBesideAnAccessoryThatTakesTurns() {
        for level in FitnessLevel.allCases {
            for minutes in [10, 15, 20, 30] {
                let days = pullDays(6, minutes: minutes, level: level)
                var accessories: [String] = []
                for (index, day) in days.enumerated() {
                    let ladders = mainLadders(day)
                    XCTAssertTrue(ladders.contains(TrainingDay.pullRowLadder), "\(level) \(minutes) min Pull Day \(index + 1): \(ladders)")
                    let accessory = ladders.filter(Self.accessoryLadders.contains)
                    XCTAssertEqual(accessory.count, 1, "\(level) \(minutes) min Pull Day \(index + 1): \(ladders)")
                    accessories += accessory
                }
                XCTAssertEqual(Set(accessories), Self.accessoryLadders, "\(level) \(minutes) min: both accessory ladders take a turn")
                for (today, next) in zip(accessories, accessories.dropFirst()) {
                    XCTAssertNotEqual(today, next, "\(level) \(minutes) min: \(accessories)")
                }
            }
        }
    }

    /// At 5 minutes the one slot goes to whichever of the row, posture and stability ladders is most due, so
    /// any three Pull Days in a row train all three.
    func testAFiveMinutePullDayCyclesTheRowPostureAndStabilityLadders() {
        for level in FitnessLevel.allCases {
            let ladders = pullDays(6, minutes: 5, level: level).map(mainLadders)
            XCTAssertTrue(ladders.allSatisfy { $0.count == 1 }, "\(level): \(ladders)")
            let flat = ladders.flatMap { $0 }
            for start in 0...(flat.count - 3) {
                XCTAssertEqual(Set(flat[start..<start + 3]), Set(TrainingDay.pull.ladders), "\(level): \(flat)")
            }
        }
    }

    /// A Different workout press hands the accessory turn to the other ladder and keeps the row ladder.
    func testADifferentWorkoutPressHandsTheAccessoryTurnToTheOtherLadder() {
        for level in FitnessLevel.allCases {
            let days = pullDays(2, minutes: 15, level: level)
            let firstLog = completed(days[0], at: TrainingDayFixtures.asOf)
            let asOf = calendar.date(byAdding: .day, value: 3, to: TrainingDayFixtures.asOf)!
            let user = TrainingDayFixtures.user(level: level)
            let shown = SessionAssembly.assemble(
                requestedMinutes: 15, user: user, library: library, recentLogs: [firstLog],
                trainingDay: .pull, asOf: asOf, calendar: calendar
            )
            let pressed = SessionAssembly.assemble(
                requestedMinutes: 15, user: user, library: library, recentLogs: [firstLog],
                variation: SessionVariation.none.advanced(past: shown), trainingDay: .pull, asOf: asOf, calendar: calendar
            )
            let shownAccessory = mainLadders(shown).filter(Self.accessoryLadders.contains)
            let pressedAccessory = mainLadders(pressed).filter(Self.accessoryLadders.contains)
            XCTAssertEqual(shownAccessory.count, 1, "\(level)")
            XCTAssertEqual(pressedAccessory.count, 1, "\(level)")
            XCTAssertNotEqual(shownAccessory, pressedAccessory, "\(level): the press trains the other accessory ladder")
            XCTAssertTrue(mainLadders(pressed).contains(TrainingDay.pullRowLadder), "\(level): the press keeps the row ladder")
        }
    }

    /// A brand-new advanced user's Start Seed band (difficulty 3-4) withholds Wall Scapular Pull and the
    /// stability ladder, and with the two floor rows kept apart their first Pull Day used to hold one pull
    /// station. The posture ladder now opens at Prone Y-T-W Raises inside the band, so that Pull Day trains
    /// the row ladder and a back accessory at every length from 10 minutes, and nothing below the band.
    func testAnAdvancedNewUsersFirstPullDayTrainsTheRowLadderAndABackAccessory() {
        var user = TrainingDayFixtures.user(level: .advanced)
        user.coldStart = User.ColdStart(sessionsLogged: 0, active: true)
        let policy = SessionPolicy.seeded(forFitnessLevel: .advanced)
        let floor = SessionPolicy.ColdStartContract.startingDifficultyFloor(for: .advanced)
        for minutes in [10, 15, 20, 30] {
            let workout = SessionAssembly.assemble(
                requestedMinutes: minutes, user: user, library: library, recentLogs: [], sessionPolicy: policy,
                trainingDay: .pull, asOf: TrainingDayFixtures.asOf, calendar: calendar
            )
            let mains = workout.blocks.flatMap(\.exercises).filter { $0.role == .main }.map(\.exercise.id)
            XCTAssertEqual(Set(mains), ["pull_floor_row", "pull_ytw"], "\(minutes) min: \(mains)")
            for station in trainingStations(workout) {
                XCTAssertGreaterThanOrEqual(station.exercise.difficulty, floor, "\(minutes) min: \(station.exercise.id)")
            }
        }
    }

    // MARK: - The two Bird Dogs

    /// The pull Bird Dog and the core Bird Dog never share a session (each lists the other in
    /// `Exercise.excludes`): when the pull one is a station, the Core Sprinkle takes the next core ladder.
    /// Without the pair declared, the same Pull Days do put both in one session.
    func testThePullBirdDogNeverSharesASessionWithTheCoreBirdDog() throws {
        func bothBirdDogs(_ workout: Workout) -> Bool {
            Set(workout.blocks.flatMap(\.exercises).map(\.exercise.id)).isSuperset(of: ["pull_bird_dog", "core_bird_dog"])
        }
        let pullBirdDog = try XCTUnwrap(library.first { $0.id == "pull_bird_dog" })
        let coreBirdDog = try XCTUnwrap(library.first { $0.id == "core_bird_dog" })
        XCTAssertEqual(pullBirdDog.excludes, ["core_bird_dog"])
        XCTAssertEqual(coreBirdDog.excludes, ["pull_bird_dog"])
        var unguarded = library
        for index in unguarded.indices where unguarded[index].id.hasSuffix("bird_dog") { unguarded[index].excludes = nil }

        var pairedWithoutTheRule = 0
        var pullBirdDogDays = 0
        for minutes in [15, 20, 30] {
            for focusAreas in [[], [FocusArea.abs]] {
                for day in pullDays(8, minutes: minutes, level: .beginner, focusAreas: focusAreas) {
                    XCTAssertFalse(bothBirdDogs(day), "\(minutes) min \(focusAreas): both Bird Dogs in one session")
                    if day.blocks.flatMap(\.exercises).contains(where: { $0.exercise.id == "pull_bird_dog" }) { pullBirdDogDays += 1 }
                }
                pairedWithoutTheRule += pullDays(8, minutes: minutes, level: .beginner, focusAreas: focusAreas, library: unguarded)
                    .filter(bothBirdDogs).count
            }
        }
        XCTAssertGreaterThan(pullBirdDogDays, 0, "the sweep reaches Pull Days with the pull Bird Dog")
        XCTAssertGreaterThan(pairedWithoutTheRule, 0, "without the pair declared the sweep does pair them, so the guard is not vacuous")
    }

    // MARK: - Who gets what

    /// Reverse Snow Angel and Prone Y-T-W Raises are intermediate staples; Bird Dog and Scapula Push-Up are
    /// beginner staples (ADR-0028).
    func testTheNewPullTiers() {
        func offered(_ level: FitnessLevel) -> Set<String> {
            Set(MovementAccess.available(in: library, level: level, phase: .discipline).map(\.id))
        }
        let beginner = offered(.beginner)
        XCTAssertTrue(beginner.isSuperset(of: ["pull_wall_scapular_pull", "pull_superman", "pull_bird_dog", "pull_scapula_push_up"]))
        XCTAssertTrue(beginner.isDisjoint(with: ["pull_reverse_snow_angel", "pull_ytw", "pull_floor_row"]))
        XCTAssertTrue(offered(.intermediate).isSuperset(of: ["pull_floor_row", "pull_reverse_snow_angel", "pull_ytw"]))
        XCTAssertFalse(offered(.intermediate).contains("pull_floor_row_single_arm"))
        XCTAssertTrue(offered(.advanced).contains("pull_floor_row_single_arm"))
        XCTAssertTrue(library.filter { $0.movementPattern == .pull }.allSatisfy { $0.phase == .discipline }, "no pull movement is Strength-Phase locked")
    }

    // MARK: - Practice rules

    /// A Return offers no Practice Movement, even where today's accessory has a rung below inside the Return
    /// cap (Reverse Snow Angel over Superman Hold).
    func testAReturnPullDayOffersNoPracticeMovement() {
        let posture = TrainingDayFixtures.log(
            [
                TrainingDayFixtures.station("pull_wall_scapular_pull", pattern: .pull, value: 20, earned: 20),
                TrainingDayFixtures.station("pull_reverse_snow_angel", pattern: .pull, value: 20, earned: 20),
            ],
            completedAt: TrainingDayFixtures.date(daysAgo: 23)
        )
        let stability = TrainingDayFixtures.log(
            [
                TrainingDayFixtures.station("pull_wall_scapular_pull", pattern: .pull, value: 20, earned: 20),
                TrainingDayFixtures.station("pull_scapula_push_up", pattern: .pull, value: 20, earned: 20),
            ],
            completedAt: TrainingDayFixtures.date(daysAgo: 20)
        )
        let workout = SessionAssembly.assemble(
            requestedMinutes: 30, user: TrainingDayFixtures.user(level: .intermediate), library: library,
            recentLogs: [posture, stability], trainingDay: .pull, asOf: TrainingDayFixtures.asOf, calendar: calendar
        )
        XCTAssertTrue(workout.wasReturn)
        XCTAssertTrue(trainingStations(workout).contains { $0.exercise.id == "pull_reverse_snow_angel" && $0.role == .main })
        XCTAssertFalse(trainingStations(workout).contains { $0.role == .practice }, "a Return offers no Practice Movement")
    }

    /// In cold start an advanced user's band starts at difficulty 3, so a Practice slot whose ladder has no
    /// harder rung never falls back to a rung the band holds out of reach (Prone Y-T-W Raises over Reverse
    /// Snow Angel): no station of the session sits below the band.
    func testColdStartPracticeNeverFallsBelowTheStartSeedBand() {
        var user = TrainingDayFixtures.user(level: .advanced)
        user.coldStart = User.ColdStart(sessionsLogged: 2, active: true)
        let policy = SessionPolicy.seeded(forFitnessLevel: .advanced)
        let floor = SessionPolicy.ColdStartContract.startingDifficultyFloor(for: .advanced)
        let both = TrainingDayFixtures.log(
            [
                TrainingDayFixtures.station("pull_floor_row", pattern: .pull, value: 20, earned: 20),
                TrainingDayFixtures.station("pull_ytw", pattern: .pull, value: 20, earned: 20),
            ],
            completedAt: TrainingDayFixtures.date(daysAgo: 4)
        )
        let rowOnly = TrainingDayFixtures.log(
            [TrainingDayFixtures.station("pull_floor_row", pattern: .pull, value: 20, earned: 20)],
            completedAt: TrainingDayFixtures.date(daysAgo: 1)
        )
        let workout = SessionAssembly.assemble(
            requestedMinutes: 30, user: user, library: library, recentLogs: [both, rowOnly], sessionPolicy: policy,
            trainingDay: .pull, asOf: TrainingDayFixtures.asOf, calendar: calendar
        )
        XCTAssertTrue(trainingStations(workout).contains { $0.exercise.id == "pull_ytw" && $0.role == .main })
        for station in trainingStations(workout) {
            XCTAssertGreaterThanOrEqual(station.exercise.difficulty, floor, "\(station.exercise.id) sits below the Start Seed band")
        }
    }

    // MARK: - Timing

    /// Every back-accessory rung costs no more at its short-session floor than Reverse Snow Angel did, so a
    /// Pull Day never runs further past its length than the same Pull Day with Reverse Snow Angel (ADR-0027's
    /// bound). Prone Y-T-W Raises counts every lift as a rep, which is what keeps it there.
    func testNoAccessoryRungCostsMoreAtItsFloorThanReverseSnowAngel() throws {
        func floorCost(_ exercise: Exercise) -> Int {
            let floor = RepGrammar.shortSessionFloor(for: RepGrammar.kind(of: exercise))
            return SessionAssembly.workSecondsPerSet(
                for: exercise,
                reps: exercise.isHold ? nil : floor,
                durationSeconds: exercise.isHold ? floor : nil
            )
        }
        let angel = try XCTUnwrap(library.first { $0.id == "pull_reverse_snow_angel" })
        let accessories = library.filter { Self.accessoryLadders.contains($0.progressionChainId) }
        XCTAssertEqual(accessories.count, 5)
        for exercise in accessories {
            XCTAssertLessThanOrEqual(floorCost(exercise), floorCost(angel), "\(exercise.id) at its floor")
        }
    }

    /// The report's case: an advanced 15-minute Pull Day with the longest pull bookends it was seen with
    /// (Thread the Needle and Puppy Pose to warm up, Supine Spinal Twist to cool down) and Hollow Rock as
    /// its Core Sprinkle, every station at its floor, stays within 90 seconds of its length with either
    /// accessory.
    func testTheAdvancedFifteenMinutePullDayStaysInsideTheBound() throws {
        func exercise(_ id: String) throws -> Exercise { try XCTUnwrap(library.first { $0.id == id }, id) }
        func station(_ id: String, role: StationRole) throws -> PlannedItem {
            let movement = try exercise(id)
            return .fixed(movement, role: role, value: RepGrammar.shortSessionFloor(for: RepGrammar.kind(of: movement)), sets: RepGrammar.setsPerStation)
        }
        func stretch(_ id: String) throws -> PlannedItem {
            let movement = try exercise(id)
            return .fixed(movement, role: nil, value: SessionAssembly.bookendValue(for: movement), sets: 1)
        }
        for accessory in ["pull_reverse_snow_angel", "pull_ytw", "pull_scapula_push_up"] {
            let plan = SessionPlan(
                trainingDay: .pull,
                requestedMinutes: 15,
                warmup: [try stretch("mobility_thread_needle"), try stretch("mobility_puppy_pose")],
                stations: [
                    try station("pull_floor_row", role: .main),
                    try station(accessory, role: .main),
                    try station("core_hollow_rock", role: .core),
                ],
                cooldown: [try stretch("mobility_supine_twist")],
                roundRestSeconds: SessionAssembly.baseRoundRestSeconds
            )
            XCTAssertLessThanOrEqual(plan.totalSeconds - 15 * 60, 90, "\(accessory): \(plan.totalSeconds)s")
        }
    }
}
