import XCTest
@testable import RepToday

/// US-SC06, the Legs Day hinge rotation (ADR-0027): a 20-30 minute Legs Day trains the squat ladder, the
/// lunge ladder and **today's hinge** - the bridge ladder one Legs Day, the hip-hinge ladder the next,
/// whichever was worked longer ago (never worked first, the bridge ladder on a tie). Today's hinge is read
/// off the logs before any Focus Area or Different workout press, neither of which changes it, and when
/// one hinge ladder has no eligible rung the other takes its place.
///
/// Each sequence folds consecutive Legs Days through `SessionAssembly.assemble` (the slot plan and the
/// fit) and a log of each session's main and core stations, three days apart.
final class LegsHingeRotationTests: XCTestCase {

    private var library: [Exercise] = []

    override func setUp() async throws {
        library = try await MockExerciseService().exercises()
    }

    // MARK: - Folding Legs Days

    /// One Legs Day as the test reads it: its length, its main ladders in slot order, and today's hinge.
    private struct LegsDay {
        let minutes: Int
        let workout: Workout
        /// The same day's fitted plan (the default session), for what the fit padded.
        let plan: SessionPlan
        let mains: [PrescribedExercise]
        var ladders: [String] { mains.map(\.exercise.progressionChainId) }
        var hinges: [String] { ladders.filter(TrainingDay.hingeLadders.contains) }
        var squatSide: [String] { ladders.filter(TrainingDay.squatSideLadders.contains) }
    }

    /// Assembles a Legs Day for each length in `lengths`, logging each before the next, and returns them.
    /// `press` asks every day for a Different workout over its default session.
    private func fold(
        _ lengths: [Int],
        level: FitnessLevel = .intermediate,
        focusAreas: [FocusArea] = [],
        injuries: [String] = [],
        press: Bool = false,
        library override: [Exercise]? = nil,
        history: [WorkoutLog] = []
    ) -> [LegsDay] {
        let library = override ?? self.library
        let user = TrainingDayFixtures.user(level: level, injuries: injuries, focusAreas: focusAreas)
        var logs = history
        var days: [LegsDay] = []
        for (index, minutes) in lengths.enumerated() {
            let asOf = TrainingDayFixtures.date(daysAgo: 30 - 3 * index, hour: 12)
            func assemble(_ variation: SessionVariation) -> Workout {
                SessionAssembly.assemble(
                    requestedMinutes: minutes, user: user, library: library, recentLogs: logs,
                    variation: variation, trainingDay: .legs, asOf: asOf, calendar: TrainingDayFixtures.calendar
                )
            }
            let standard = assemble(.none)
            let workout = press ? assemble(SessionVariation.none.advanced(past: standard)) : standard
            var plan = SessionAssembly.planSession(
                requestedMinutes: minutes, user: user, library: library, recentLogs: logs,
                trainingDay: .legs, asOf: asOf, calendar: TrainingDayFixtures.calendar
            )
            SessionAssembly.fit(&plan, targetSeconds: minutes * 60)
            let circuit = workout.blocks.filter { SessionAssembly.isCircuit($0.category) }.flatMap(\.exercises)
            days.append(LegsDay(minutes: minutes, workout: workout, plan: plan, mains: circuit.filter { $0.role == .main }))
            logs.append(TrainingDayFixtures.log(
                circuit.map { item in
                    TrainingDayFixtures.station(
                        item.exercise.id, pattern: item.exercise.movementPattern, role: item.role,
                        value: item.reps ?? item.durationSeconds ?? 15,
                        earned: item.earnedReps ?? item.earnedDurationSeconds, isHold: item.exercise.isHold
                    )
                },
                completedAt: TrainingDayFixtures.date(daysAgo: 30 - 3 * index),
                requestedMinutes: minutes
            ))
        }
        return days
    }

    /// Every 20-30 minute day holds squat, lunge and exactly one hinge, and that hinge is the hinge ladder
    /// worked longer ago going in (never worked first, the bridge ladder on a tie).
    private func assertRotation(_ days: [LegsDay], history: [WorkoutLog] = [], _ label: String, file: StaticString = #filePath, line: UInt = #line) {
        var lastHinge: [String: Int] = [:]
        for log in history {
            for logged in log.exercises where logged.countsForProgression {
                guard let chain = library.first(where: { $0.id == logged.exerciseId })?.progressionChainId,
                      TrainingDay.hingeLadders.contains(chain) else { continue }
                lastHinge[chain] = -1
            }
        }
        for (index, day) in days.enumerated() {
            let context = "\(label) day \(index + 1) (\(day.minutes) min): \(day.ladders)"
            XCTAssertLessThanOrEqual(day.hinges.count, 1, "\(context): two hinges", file: file, line: line)
            if day.minutes >= 20 {
                XCTAssertEqual(Set(day.squatSide), ["squat", "lunge"], "\(context): squat and lunge", file: file, line: line)
                XCTAssertEqual(day.hinges.count, 1, "\(context): exactly one hinge", file: file, line: line)
                let expected = TrainingDay.hingeLadders.min { lhs, rhs in
                    let l = lastHinge[lhs], r = lastHinge[rhs]
                    if (l == nil) != (r == nil) { return l == nil }
                    if let l, let r, l != r { return l < r }
                    return lhs == "hinge_bridge"
                }
                XCTAssertEqual(day.hinges.first, expected, "\(context): today's hinge is the one worked longer ago", file: file, line: line)
            }
            for hinge in day.hinges { lastHinge[hinge] = index }
        }
    }

    // MARK: - Consecutive Legs Days

    func testSixLegsDaysAtTwentyOrThirtyMinutesAlternateTheHingeAndKeepSquatAndLunge() {
        for minutes in [20, 30] {
            for level in FitnessLevel.allCases {
                let days = fold(Array(repeating: minutes, count: 6), level: level)
                let label = "\(level) \(minutes) min"
                assertRotation(days, label)
                XCTAssertEqual(
                    days.compactMap(\.hinges.first),
                    ["hinge_bridge", "hinge_hip", "hinge_bridge", "hinge_hip", "hinge_bridge", "hinge_hip"],
                    label
                )
            }
        }
    }

    func testAHistoryThatLastWorkedTheBridgeLadderStartsWithTheHipHinge() {
        let bridged = TrainingDayFixtures.log(
            [TrainingDayFixtures.station("hinge_glute_bridge", pattern: .hinge, earned: 15)],
            completedAt: TrainingDayFixtures.date(daysAgo: 40)
        )
        for minutes in [20, 30] {
            let days = fold(Array(repeating: minutes, count: 6), history: [bridged])
            assertRotation(days, history: [bridged], "\(minutes) min after a bridge")
            XCTAssertEqual(
                days.compactMap(\.hinges.first),
                ["hinge_hip", "hinge_bridge", "hinge_hip", "hinge_bridge", "hinge_hip", "hinge_bridge"],
                "\(minutes) min"
            )
        }
    }

    /// The mixed-length runs that broke the old staleness order (a 5-minute squat-only Legs Day used to
    /// hand the next 20-minute one both hinges and no squat): every 20-30 minute day still holds squat,
    /// lunge and the hinge worked longer ago.
    func testMixedLengthRunsKeepTheRotation() {
        let runs = [[5, 20, 20, 20], [15, 20, 20, 20], [20, 5, 20, 20, 20], [30, 10, 30, 30, 30], [20, 20, 5, 30, 30, 30], [30, 15, 30, 30]]
        for run in runs {
            for level in FitnessLevel.allCases {
                assertRotation(fold(run, level: level), "\(level) \(run)")
            }
        }
    }

    // MARK: - Focus Areas and presses never change today's hinge

    func testGlutesOrdersAndPadsTodaysHingeFirstAndNeverAddsTheOther() {
        for run in [[20, 20, 20, 20], [30, 30, 30, 30], [5, 20, 20, 20], [30, 10, 30, 30], [15, 20, 15, 30]] {
            for level in FitnessLevel.allCases {
                let glutes = fold(run, level: level, focusAreas: [.glutes])
                let label = "\(level) \(run) Glutes"
                assertRotation(glutes, label)
                // From 10 minutes every Legs Day trains today's hinge whatever the focus, so the hinge history
                // matches no focus; a 5-minute day gives its one slot to the focused side, so it may not.
                if !run.contains(5) {
                    XCTAssertEqual(glutes.map(\.hinges), fold(run, level: level).map(\.hinges), "\(label): same hinge as with no focus")
                }
                for day in glutes where day.minutes >= 10 {
                    XCTAssertEqual(day.mains.first.map(\.exercise.progressionChainId), day.hinges.first, "\(label): today's hinge first")
                    assertFocusedPaddedFirst(day, label)
                }
            }
        }
    }

    func testLegsOrdersSquatAndLungeFirstAndKeepsTheHinge() {
        for run in [[20, 20, 20, 20], [30, 30, 30, 30], [5, 20, 20, 20], [30, 10, 30, 30], [15, 20, 15, 30]] {
            for level in FitnessLevel.allCases {
                let legs = fold(run, level: level, focusAreas: [.legs])
                let label = "\(level) \(run) Legs"
                assertRotation(legs, label)
                // From 10 minutes every Legs Day trains today's hinge whatever the focus, so the hinge history
                // matches no focus; a 5-minute day gives its one slot to the focused side, so it may not.
                if !run.contains(5) {
                    XCTAssertEqual(legs.map(\.hinges), fold(run, level: level).map(\.hinges), "\(label): same hinge as with no focus")
                }
                for day in legs where day.minutes >= 20 {
                    XCTAssertEqual(Set(day.ladders.prefix(2)), ["squat", "lunge"], "\(label): squat and lunge first")
                    assertFocusedPaddedFirst(day, label)
                }
            }
        }
    }

    func testADifferentWorkoutPressNeverChangesTodaysHinge() {
        for run in [[20, 20, 20, 20], [30, 30, 30, 30], [20, 5, 20, 20]] {
            for level in FitnessLevel.allCases {
                let pressed = fold(run, level: level, press: true)
                let label = "\(level) \(run) pressed"
                assertRotation(pressed, label)
                for (index, day) in pressed.enumerated() where day.minutes >= 20 {
                    XCTAssertEqual(
                        day.hinges,
                        fold(Array(run.prefix(index + 1)), level: level, press: true).last?.hinges,
                        "\(label) day \(index + 1)"
                    )
                }
            }
        }
    }

    /// A press on a 20-30 minute Legs Day keeps the day's three ladders and today's hinge.
    func testAPressOnALongLegsDayKeepsItsLadders() {
        for minutes in [20, 30] {
            let day = fold([minutes])[0]
            let pressed = fold([minutes], press: true)[0]
            XCTAssertEqual(Set(pressed.ladders), Set(day.ladders), "\(minutes) min")
            XCTAssertEqual(pressed.hinges, day.hinges, "\(minutes) min")
        }
    }

    /// With a Focus Area, a focused station is padded first: no unfocused station carries Padding while a
    /// focused one could still take a step and land the session closer to its length.
    private func assertFocusedPaddedFirst(_ day: LegsDay, _ label: String, file: StaticString = #filePath, line: UInt = #line) {
        let plan = day.plan
        XCTAssertTrue(plan.stations.contains { $0.isFocused }, "\(label): nothing focused", file: file, line: line)
        let unfocusedPadded = plan.stations.contains { !$0.isFocused && $0.padSteps > 0 }
        let target = day.minutes * 60
        let focusedStepWouldFit = plan.stations.indices.contains { index in
            let station = plan.stations[index]
            guard station.isFocused, station.value + RepGrammar.step <= station.ceiling else { return false }
            var trial = plan
            trial.stations[index].value += RepGrammar.step
            return abs(trial.totalSeconds - target) < abs(plan.totalSeconds - target)
        }
        XCTAssertFalse(unfocusedPadded && focusedStepWouldFit, "\(label): padded an unfocused station first", file: file, line: line)
    }

    // MARK: - A hinge ladder with no eligible rung

    func testWhenTodaysHingeHasNoEligibleRungTheOtherHingeLadderFillsTheSlot() {
        for missing in TrainingDay.hingeLadders {
            let other = TrainingDay.hingeLadders.first { $0 != missing }!
            let without = library.filter { $0.progressionChainId != missing }
            for minutes in [10, 20, 30] {
                let days = fold(Array(repeating: minutes, count: 4), library: without)
                for (index, day) in days.enumerated() {
                    let label = "no \(missing), \(minutes) min day \(index + 1): \(day.ladders)"
                    XCTAssertEqual(day.hinges, [other], label)
                    if minutes >= 20 { XCTAssertEqual(Set(day.squatSide), ["squat", "lunge"], label) }
                }
            }
        }
    }

    /// A lower-back flag removes the hinge pattern entirely: the Legs Day keeps squat and lunge, and the
    /// third slot stays empty for the fit to fill with reps and rest.
    func testALowerBackFlagLeavesSquatAndLunge() {
        for minutes in [20, 30] {
            for day in fold(Array(repeating: minutes, count: 3), injuries: ["lower_back"]) {
                XCTAssertEqual(day.ladders.sorted(), ["lunge", "squat"], "\(minutes) min")
                XCTAssertTrue(day.hinges.isEmpty, "\(minutes) min")
                XCTAssertLessThanOrEqual(SessionAssembly.plannedSeconds(of: day.workout), minutes * 60 + SessionAssembly.toleranceSeconds, "\(minutes) min")
            }
        }
    }

    // MARK: - Push and Pull are unchanged

    func testPushAndPullDaysKeepTwoLaddersAndOnePracticeMovement() {
        for day in [TrainingDay.push, .pull] {
            for minutes in [20, 30] {
                let workout = SessionAssembly.assemble(
                    requestedMinutes: minutes, user: TrainingDayFixtures.user(), library: library, recentLogs: [],
                    trainingDay: day, asOf: TrainingDayFixtures.asOf, calendar: TrainingDayFixtures.calendar
                )
                let roles = workout.blocks.filter { SessionAssembly.isCircuit($0.category) }.flatMap(\.exercises)
                    .filter { $0.role != .core }.map(\.role)
                XCTAssertEqual(roles, [.main, .main, .practice], "\(day) \(minutes) min")
            }
        }
    }
}
