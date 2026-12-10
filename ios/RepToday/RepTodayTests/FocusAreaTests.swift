import XCTest
@testable import RepToday

/// US-HO02 / US-HO03: Focus Areas (decision 20) - the mapping, the profile field that replaced the goal
/// list, and the emphasis they give a Training Day without ever touching the Rotation.
final class FocusAreaTests: XCTestCase {

    private var library: [Exercise] = []

    override func setUp() async throws {
        library = try await MockExerciseService().exercises()
    }

    private func exercise(_ id: String) throws -> Exercise {
        try XCTUnwrap(library.first { $0.id == id }, "\(id) is not in the catalog")
    }

    private func plan(
        _ day: TrainingDay,
        minutes: Int,
        level: FitnessLevel = .intermediate,
        focusAreas: [FocusArea] = [],
        logs: [WorkoutLog] = []
    ) -> SessionPlan {
        var plan = SessionAssembly.planSession(
            requestedMinutes: minutes,
            user: TrainingDayFixtures.user(level: level, focusAreas: focusAreas),
            library: library,
            recentLogs: logs,
            trainingDay: day,
            asOf: TrainingDayFixtures.asOf,
            calendar: TrainingDayFixtures.calendar
        )
        SessionAssembly.fit(&plan, targetSeconds: plan.requestedMinutes * 60)
        return plan
    }

    // MARK: Mapping (decision 20)

    func testTheMappingFollowsDecision20() throws {
        let expected: [(String, Set<FocusArea>)] = [
            ("push_standard", [.chest]),
            ("push_diamond", [.chest, .arms]),
            ("push_pike", [.shoulders]),
            ("push_floor_dips", [.shoulders, .arms]),
            ("pull_wall_scapular_pull", [.back]),
            ("pull_floor_row", [.back, .arms]),
            ("pull_floor_row_single_arm", [.back, .arms]),
            ("pull_superman", [.back]),
            ("pull_ytw", [.back]),
            ("pull_bird_dog", [.back]),
            ("pull_scapula_push_up", [.back]),
            ("core_bird_dog", [.abs]),
            ("core_forearm_plank", [.abs]),
            ("core_dead_bug", [.abs]),
            ("squat_bodyweight", [.legs]),
            ("lunge_reverse", [.legs]),
            ("hinge_glute_bridge", [.glutes]),
            ("hinge_good_morning", [.glutes]),
        ]
        for (id, areas) in expected {
            let covered = Set(FocusArea.allCases.filter { $0.covers(try! exercise(id)) })
            XCTAssertEqual(covered, areas, id)
        }
    }

    func testEveryArmsMovementIsInTheCatalog() throws {
        for id in FocusArea.armsMovementIds {
            _ = try exercise(id)
        }
    }

    func testNoFocusAreaCoversAStretch() {
        for stretch in library where stretch.pillar == .mobility {
            XCTAssertFalse(FocusArea.allCases.covers(stretch), stretch.id)
        }
    }

    // MARK: The profile field

    func testAProfileStoredWithTheOldGoalDecodesWithNoFocusAreas() throws {
        let legacy = """
        {"age":40,"sex":"male","heightCm":180,"weightKg":80,"fitnessLevel":"beginner",
         "primaryGoal":"build_strength","sitsLong":true,"injuries":["knees"],"typicalAvailableMinutes":20}
        """
        let profile = try JSONDecoder().decode(UserProfile.self, from: Data(legacy.utf8))
        XCTAssertEqual(profile.focusAreas, [])
        XCTAssertEqual(profile.fitnessLevel, .beginner)
        XCTAssertEqual(profile.injuries, ["knees"])
        XCTAssertNil(profile.trainer)
    }

    func testFocusAreasRoundTripInCanonicalOrderAndKeepTheLegacyGoalKey() throws {
        var profile = TrainingDayFixtures.user().profile
        profile.focusAreas = [.glutes, .chest, .abs]
        let data = try PersistenceCoder.encoder.encode(profile)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        // A build from before Focus Areas requires the old key, so it is still written.
        XCTAssertEqual(object["primaryGoal"] as? String, UserProfile.legacyPrimaryGoalValue)
        let decoded = try PersistenceCoder.decoder.decode(UserProfile.self, from: data)
        XCTAssertEqual(decoded.focusAreas, [.chest, .abs, .glutes])
    }

    func testAFocusAreaALaterBuildAddsIsDroppedNotFatal() throws {
        let future = """
        {"age":40,"sex":"male","heightCm":180,"weightKg":80,"fitnessLevel":"beginner",
         "focusAreas":["chest","calves"],"sitsLong":false,"injuries":[],"typicalAvailableMinutes":20}
        """
        let profile = try JSONDecoder().decode(UserProfile.self, from: Data(future.utf8))
        XCTAssertEqual(profile.focusAreas, [.chest])
    }

    // MARK: Training Days (US-HO03)

    /// A Focus Area that covers nothing on the day leaves the session exactly as it is with none - the
    /// same stations, numbers and rests.
    func testAFocusAreaOffItsDayLeavesTheSessionUnchanged() {
        for minutes in [5, 15, 30] {
            let none = plan(.push, minutes: minutes)
            let offDay = plan(.push, minutes: minutes, focusAreas: [.legs, .glutes, .back])
            XCTAssertEqual(none.stations.map(\.exercise.id), offDay.stations.map(\.exercise.id), "\(minutes) min")
            XCTAssertEqual(none.stations.map(\.value), offDay.stations.map(\.value), "\(minutes) min")
            XCTAssertEqual(none.roundRestSeconds, offDay.roundRestSeconds, "\(minutes) min")
        }
    }

    func testAFocusedLadderIsOrderedFirstAndTakesTheSlotOnAShortSession() {
        let mains = { (plan: SessionPlan) in plan.stations.filter { $0.role == .main }.map(\.exercise.progressionChainId) }
        XCTAssertEqual(mains(plan(.push, minutes: 5)), ["push_horizontal"])
        XCTAssertEqual(mains(plan(.push, minutes: 5, focusAreas: [.shoulders])), ["push_vertical"])
        XCTAssertEqual(mains(plan(.push, minutes: 15, focusAreas: [.shoulders])), ["push_vertical", "push_horizontal"])

        XCTAssertEqual(mains(plan(.legs, minutes: 5)), ["squat"])
        XCTAssertEqual(mains(plan(.legs, minutes: 5, focusAreas: [.glutes])), ["hinge_bridge"], "Glutes gives today's hinge the one slot")
        XCTAssertEqual(mains(plan(.legs, minutes: 5, focusAreas: [.legs])), ["squat"])
        // At 15 minutes Legs orders the day's squat-side ladder first and keeps today's hinge (ADR-0027).
        XCTAssertEqual(mains(plan(.legs, minutes: 15, focusAreas: [.legs])), ["squat", "hinge_bridge"])
    }

    /// At 10-15 minutes a Focus Area orders a Legs Day's two ladders, never chooses them (ADR-0027): the
    /// stalest squat-side ladder plus today's hinge whatever the focus - Glutes puts the hinge first, Legs
    /// the squat-side ladder - so neither ever gives two hinges or two squat-side ladders.
    func testAtTenAndFifteenMinutesAFocusAreaOnlyOrdersTheLegsDaysLadders() {
        let mains = { (plan: SessionPlan) in plan.stations.filter { $0.role == .main }.map(\.exercise.progressionChainId) }
        // Squat and the bridge ladder worked two days ago: the lunge ladder is the stalest squat-side
        // ladder and the hip-hinge ladder today's hinge.
        let worked = [TrainingDayFixtures.log([
            TrainingDayFixtures.station("squat_bodyweight", pattern: .squat, earned: 15),
            TrainingDayFixtures.station("hinge_glute_bridge", pattern: .hinge, earned: 15),
        ], completedAt: TrainingDayFixtures.date(daysAgo: 2))]
        for minutes in [10, 15] {
            for level in FitnessLevel.allCases {
                let label = "\(level) \(minutes) min"
                let glutes = mains(plan(.legs, minutes: minutes, level: level, focusAreas: [.glutes], logs: worked))
                XCTAssertEqual(glutes, ["hinge_hip", "lunge"], "\(label): Glutes puts today's hinge first")
                let legs = mains(plan(.legs, minutes: minutes, level: level, focusAreas: [.legs], logs: worked))
                XCTAssertEqual(legs, ["lunge", "hinge_hip"], "\(label): Legs puts the squat-side ladder first")
                let both = mains(plan(.legs, minutes: minutes, level: level, focusAreas: [.legs, .glutes], logs: worked))
                XCTAssertEqual(Set(both), ["lunge", "hinge_hip"], label)
                let none = mains(plan(.legs, minutes: minutes, level: level, logs: worked))
                XCTAssertEqual(Set(none), ["lunge", "hinge_hip"], label)
            }
        }
    }

    /// Over a run of 10-15 minute Legs Days with either focus, both sides of the Legs Foundation are
    /// trained (`CONTEXT.md` "Foundation"): every day holds one squat-side ladder and one hinge ladder, and
    /// across the run every Legs ladder is worked.
    func testARunOfShortLegsDaysWithEitherFocusTrainsBothSidesOfTheLegsFoundation() {
        for focus in [FocusArea.glutes, .legs] {
            for minutes in [10, 15] {
                var logs: [WorkoutLog] = []
                var ladders: Set<String> = []
                for day in 0..<4 {
                    let fitted = plan(.legs, minutes: minutes, focusAreas: [focus], logs: logs)
                    let mains = fitted.stations.filter { $0.role == .main }
                    let chains = mains.map(\.exercise.progressionChainId)
                    let label = "\(focus) \(minutes) min day \(day + 1): \(chains)"
                    XCTAssertEqual(chains.filter(TrainingDay.squatSideLadders.contains).count, 1, label)
                    XCTAssertEqual(chains.filter(TrainingDay.hingeLadders.contains).count, 1, label)
                    ladders.formUnion(chains)
                    logs.append(TrainingDayFixtures.log(
                        mains.map { TrainingDayFixtures.station($0.exercise.id, pattern: $0.exercise.movementPattern, earned: 15) },
                        completedAt: TrainingDayFixtures.date(daysAgo: 30 - 3 * day),
                        requestedMinutes: minutes
                    ))
                }
                XCTAssertEqual(ladders, Set(TrainingDay.legs.ladders), "\(focus) \(minutes) min")
            }
        }
    }

    /// A focused station is padded first (decision 20): an unfocused station carries Padding only when no
    /// focused station could take another step and still fit the session's length - a focused step that
    /// would run past it gives way to a smaller unfocused one, since a session never pads past its length
    /// (ADR-0027).
    func testFocusedStationsArePaddedFirst() {
        for level in FitnessLevel.allCases {
            for (day, focus) in [(TrainingDay.push, FocusArea.chest), (.pull, .back), (.legs, .glutes), (.push, .abs)] {
                for minutes in [30] {
                    let fitted = plan(day, minutes: minutes, level: level, focusAreas: [focus])
                    let target = minutes * 60
                    let unfocusedPadded = fitted.stations.contains { !$0.isFocused && $0.padSteps > 0 }
                    let focusedStepWouldLandCloser = fitted.stations.indices.contains { index in
                        let station = fitted.stations[index]
                        guard station.isFocused, station.value + RepGrammar.step <= station.ceiling else { return false }
                        var trial = fitted
                        trial.stations[index].value += RepGrammar.step
                        return trial.totalSeconds <= target
                    }
                    XCTAssertFalse(
                        unfocusedPadded && focusedStepWouldLandCloser,
                        "\(level) \(day) \(focus) \(minutes) min padded an unfocused station before a focused one"
                    )
                    XCTAssertTrue(fitted.stations.contains { $0.isFocused }, "\(level) \(day) \(focus) \(minutes) min")
                }
            }
        }
    }

    func testAFocusedStationIsPaddedAtLeastAsFarAsWithoutTheFocus() {
        let without = plan(.push, minutes: 30)
        let with = plan(.push, minutes: 30, focusAreas: [.chest])
        let chestWithout = without.stations.first { $0.role == .main && $0.exercise.progressionChainId == "push_horizontal" }
        let chestWith = with.stations.first { $0.role == .main && $0.exercise.progressionChainId == "push_horizontal" }
        XCTAssertGreaterThanOrEqual(chestWith?.value ?? 0, chestWithout?.value ?? .max)
    }

    func testThePracticeSlotGoesToTheFocusedLadderFirst() {
        // Push, 30 min: two mains and one Practice Movement, for the first ladder by default.
        let practiceLadder = { (plan: SessionPlan) in
            plan.stations.filter { $0.role == .practice }.map(\.exercise.progressionChainId)
        }
        XCTAssertEqual(practiceLadder(plan(.push, minutes: 30)), ["push_horizontal"])
        XCTAssertEqual(practiceLadder(plan(.push, minutes: 30, focusAreas: [.shoulders])), ["push_vertical"])

        // Arms covers rows: with the row ladder worked most recently it would lose the Practice slot to
        // the postural ladder, but the rung above its current one is a row, so Arms hands it the slot.
        let rowsYesterday = TrainingDayFixtures.log(
            [TrainingDayFixtures.station("pull_wall_scapular_pull", pattern: .pull, earned: 15)],
            completedAt: TrainingDayFixtures.date(daysAgo: 1)
        )
        let beginnerPull = { (focus: [FocusArea]) in
            practiceLadder(self.plan(.pull, minutes: 30, level: .beginner, focusAreas: focus, logs: [rowsYesterday]))
        }
        XCTAssertEqual(beginnerPull([]), ["pull_postural"])
        XCTAssertEqual(beginnerPull([.arms]), ["pull_horizontal"])
    }

    /// Abs adds one Core Sprinkle wherever core appears (ADR-0018): the slot plan asks for 2 at 15-30
    /// minutes, one per core ladder. The fit may give the extra one up to keep the session inside its length
    /// (ADR-0027), never the base one.
    func testAbsAddsACoreSprinkleWhereverCoreAppears() {
        for (level, ladders) in [(FitnessLevel.intermediate, 2), (.advanced, 3)] {
            for day in TrainingDay.rotation {
                for minutes in SessionLength.choices {
                    let planned = SessionAssembly.planSession(
                        requestedMinutes: minutes,
                        user: TrainingDayFixtures.user(level: level, focusAreas: [.abs]),
                        library: library,
                        recentLogs: [],
                        trainingDay: day,
                        asOf: TrainingDayFixtures.asOf,
                        calendar: TrainingDayFixtures.calendar
                    ).stations.filter { $0.role == .core }
                    let asked = minutes <= 10 ? 0 : 2
                    XCTAssertEqual(planned.count, min(asked, ladders), "\(level) \(day) \(minutes) min: the slot plan")
                    let core = plan(day, minutes: minutes, level: level, focusAreas: [.abs]).stations.filter { $0.role == .core }
                    XCTAssertTrue((min(asked / 2, ladders)...min(asked, ladders)).contains(core.count), "\(level) \(day) \(minutes) min")
                    XCTAssertEqual(Set(core.map(\.exercise.progressionChainId)).count, core.count, "every Core Sprinkle on its own ladder")
                }
            }
        }
        XCTAssertEqual(SessionAssembly.coreSprinkleCount(forRequestedMinutes: 30, focusAreas: [.abs, .chest]), 2)
        XCTAssertEqual(SessionAssembly.coreSprinkleCount(forRequestedMinutes: 30, focusAreas: [.chest]), 1)
    }

    func testFocusAreasNeverChangeTheRotation() {
        let histories: [[WorkoutLog]] = [
            [],
            [TrainingDayFixtures.trainingLog(.push, completedAt: TrainingDayFixtures.date(daysAgo: 1))],
            [
                TrainingDayFixtures.trainingLog(.push, completedAt: TrainingDayFixtures.date(daysAgo: 3)),
                TrainingDayFixtures.trainingLog(.pull, completedAt: TrainingDayFixtures.date(daysAgo: 2)),
                TrainingDayFixtures.trainingLog(.legs, completedAt: TrainingDayFixtures.date(daysAgo: 1)),
            ],
        ]
        for logs in histories {
            let plans = [[], FocusArea.allCases, [.abs], [.legs, .glutes]].map { areas in
                SessionAssembly.trainingPlan(
                    user: TrainingDayFixtures.user(focusAreas: areas),
                    library: library,
                    recentLogs: logs,
                    asOf: TrainingDayFixtures.asOf,
                    calendar: TrainingDayFixtures.calendar
                )
            }
            XCTAssertEqual(Set(plans.map { "\($0)" }).count, 1, "\(plans)")
        }
    }

    func testAnAssembledSessionWithFocusAreasKeepsTheTrainingDay() {
        let workout = SessionAssembly.assemble(
            requestedMinutes: 30,
            user: TrainingDayFixtures.user(focusAreas: FocusArea.allCases),
            library: library,
            recentLogs: [],
            trainingDay: .pull,
            asOf: TrainingDayFixtures.asOf,
            calendar: TrainingDayFixtures.calendar
        )
        XCTAssertEqual(workout.trainingDay, .pull)
        let worked = workout.blocks.flatMap(\.exercises).filter { $0.role == .main || $0.role == .practice }
        XCTAssertTrue(worked.allSatisfy { $0.exercise.movementPattern == .pull })
    }
}
