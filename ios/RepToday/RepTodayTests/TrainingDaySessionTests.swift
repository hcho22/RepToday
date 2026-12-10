import XCTest
@testable import RepToday

/// US-TD01 / US-TD04 / US-TD05: the Training Day slot plan and its standing invariant guard.
final class TrainingDaySessionTests: XCTestCase {

    private var library: [Exercise] = []
    private let lengths = SessionLength.choices

    override func setUp() async throws {
        library = try await MockExerciseService().exercises()
    }

    private func session(
        _ day: TrainingDay,
        minutes: Int,
        level: FitnessLevel = .intermediate,
        phase: Phase = .discipline,
        injuries: [String] = [],
        focusAreas: [FocusArea] = [],
        logs: [WorkoutLog] = []
    ) -> Workout {
        SessionAssembly.assemble(
            requestedMinutes: minutes,
            user: TrainingDayFixtures.user(level: level, phase: phase, injuries: injuries, focusAreas: focusAreas),
            library: library,
            recentLogs: logs,
            trainingDay: day,
            asOf: TrainingDayFixtures.asOf,
            calendar: TrainingDayFixtures.calendar
        )
    }

    private func stations(_ workout: Workout) -> [PrescribedExercise] {
        workout.blocks.filter { $0.category == .strength }.flatMap(\.exercises)
    }

    // MARK: Invariant guard (US-TD04)

    /// Every main, Practice and core station runs exactly 4 sets; every rep and hold number is a multiple
    /// of 5; no session mixes groups; no primal; no `pull_ytw`; the bookends hold at most two stretches
    /// each; and the movement counts follow ADR-0018 at every length on offer: main slots 1 (5 min),
    /// 2 (10-15) and 3 (20-30); Core Sprinkles 0 (5-10 min) and 1 (15-30), plus one with Abs, bounded by
    /// the core ladders the user is offered. Bound to literals so a changed constant cannot silently loosen
    /// it.
    func testEverySessionKeepsTheTrainingDayInvariants() {
        let focusSets: [[FocusArea]] = [[], [.abs], FocusArea.allCases, [.arms, .glutes, .shoulders]]
        for focusAreas in focusSets {
            let hasAbs = focusAreas.contains(.abs)
            for level in FitnessLevel.allCases {
                for phase in [Phase.discipline, .strength] {
                    for day in TrainingDay.rotation {
                        for minutes in lengths {
                            let workout = session(day, minutes: minutes, level: level, phase: phase, focusAreas: focusAreas)
                            let label = "\(level) \(phase) \(day) \(minutes) min focus \(focusAreas.map(\.rawValue))"
                            let all = workout.blocks.flatMap(\.exercises)
                            let circuit = stations(workout)

                            XCTAssertEqual(workout.trainingDay, day, label)
                            XCTAssertTrue(circuit.allSatisfy { $0.sets == 4 }, "\(label): a station is not 4 sets")
                            for item in all {
                                let value = item.reps ?? item.durationSeconds ?? 0
                                XCTAssertEqual(value % 5, 0, "\(label): \(item.exercise.id) at \(value)")
                            }
                            XCTAssertFalse(all.contains { $0.exercise.pillar == .primal }, "\(label): primal")
                            XCTAssertFalse(all.contains { $0.exercise.id == "pull_ytw" }, "\(label): pull_ytw")

                            let worked = circuit.filter { $0.role == .main || $0.role == .practice }
                            XCTAssertTrue(
                                worked.allSatisfy { day.patterns.contains($0.exercise.movementPattern) },
                                "\(label): mixes groups \(worked.map(\.exercise.id))"
                            )
                            let core = circuit.filter { $0.role == .core }
                            XCTAssertTrue(core.allSatisfy { $0.exercise.movementPattern == .core }, label)
                            let coreAsked = (minutes <= 10 ? 0 : 1) + (minutes > 10 && hasAbs ? 1 : 0)
                            // The hollow ladder is advanced-only until the Strength Phase (ADR-0007).
                            let coreLadders = level == .advanced || phase == .strength ? 3 : 2
                            // The fit may give up the Abs extra Core Sprinkle to fit the length, never the base one (ADR-0027).
                            XCTAssertLessThanOrEqual(core.count, min(coreAsked, coreLadders), "\(label): Core Sprinkle")
                            XCTAssertGreaterThanOrEqual(core.count, min(minutes <= 10 ? 0 : 1, coreLadders), "\(label): base Core Sprinkle")
                            XCTAssertEqual(Set(core.map(\.exercise.progressionChainId)).count, core.count, "\(label): a core ladder twice")

                            let mains = [5: 1, 10: 2, 15: 2, 20: 3, 30: 3][minutes]!
                            // Every ladder the day trains keeps its rung; only a Practice Movement may be given up
                            // to fit the length (ADR-0027).
                            XCTAssertLessThanOrEqual(worked.count, mains, "\(label): main slots")
                            XCTAssertEqual(worked.filter { $0.role == .main }.count, min(mains, day == .legs ? 3 : 2), "\(label): ladder rungs")

                            let warmup = workout.blocks.first { $0.category == .warmup }?.exercises.count ?? 0
                            let cooldown = workout.blocks.first { $0.category == .cooldown }?.exercises.count ?? 0
                            XCTAssertLessThanOrEqual(warmup, 2, label)
                            XCTAssertLessThanOrEqual(cooldown, 2, label)
                        }
                    }
                }
            }
        }
    }

    // MARK: Slots (decisions 8-11, ADR-0018)

    /// At its longest, 30 minutes, a Push Day's third slot is the Practice Movement of its first ladder's
    /// next rung. (The fourth slot, the second ladder's Practice, was a 45-minute slot.)
    func testAPushDayFillsSlotThreeWithPracticeOfTheNextRung() throws {
        let workout = session(.push, minutes: 30, level: .beginner)
        let circuit = stations(workout)
        XCTAssertEqual(circuit.map { $0.role }, [.main, .main, .practice, .core])

        for (mainIndex, practiceIndex) in [(0, 2)] {
            let main = circuit[mainIndex]
            let practice = circuit[practiceIndex]
            XCTAssertEqual(practice.exercise.progressionChainId, main.exercise.progressionChainId)
            XCTAssertEqual(practice.exercise.progressionOrder, main.exercise.progressionOrder + 1)
            XCTAssertEqual(practice.reps ?? practice.durationSeconds, practice.exercise.isHold ? 15 : (practice.exercise.isPerSide == true ? 5 : 10))
            XCTAssertNil(practice.earnedReps)
        }
    }

    func testPracticeBypassesTheStapleGateButNeverAWithdrawnRung() throws {
        // The row and stability ladders were worked yesterday, so the posture ladder is today's back
        // accessory (ADR-0028), and - worked longer ago than the row ladder - it leads and takes the Practice
        // slot at 30 minutes.
        let yesterday = TrainingDayFixtures.log(
            [
                TrainingDayFixtures.station("pull_wall_scapular_pull", pattern: .pull, earned: 15),
                TrainingDayFixtures.station("pull_bird_dog", pattern: .pull, value: 5, earned: 5),
            ],
            completedAt: TrainingDayFixtures.date(daysAgo: 1)
        )
        // A beginner on Superman Hold practices Reverse Snow Angel, which is not a beginner staple.
        let beginner = stations(session(.pull, minutes: 30, level: .beginner, logs: [yesterday]))
        XCTAssertTrue(beginner.contains { $0.role == .practice && $0.exercise.id == "pull_reverse_snow_angel" })
        let staples = MovementAccess.available(in: library, level: .beginner, phase: .discipline).map(\.id)
        XCTAssertFalse(staples.contains("pull_reverse_snow_angel"))

        // With Prone Y-T-W Raises withdrawn again (a copy of the catalog), an intermediate already on Reverse
        // Snow Angel cannot practice it, so the slot falls through to the row ladder's harder rung before
        // any rung below (ADR-0015, amendment).
        let data = try Data(contentsOf: Bundle.main.url(forResource: "Exercises", withExtension: "json")!)
        var catalog = try JSONDecoder().decode([Exercise].self, from: data)
        let ytw = try XCTUnwrap(catalog.firstIndex { $0.id == "pull_ytw" })
        catalog[ytw].audience = .version2
        let atSnowAngel = TrainingDayFixtures.log(
            [TrainingDayFixtures.station("pull_reverse_snow_angel", pattern: .pull, value: 20, earned: 20)],
            completedAt: TrainingDayFixtures.date(daysAgo: 2)
        )
        let withheld = SessionAssembly.assemble(
            requestedMinutes: 30,
            user: TrainingDayFixtures.user(level: .intermediate),
            library: catalog,
            recentLogs: [atSnowAngel, yesterday],
            trainingDay: .pull,
            asOf: TrainingDayFixtures.asOf,
            calendar: TrainingDayFixtures.calendar
        )
        let postural = stations(withheld).filter { $0.exercise.progressionChainId == "pull_postural" }
        XCTAssertEqual(postural.first { $0.role == .main }?.exercise.id, "pull_reverse_snow_angel")
        XCTAssertNil(postural.first { $0.role == .practice }, "the posture ladder's withdrawn rung above is not previewed")
        let row = try XCTUnwrap(stations(withheld).first { $0.exercise.progressionChainId == "pull_horizontal" && $0.role == .main })
        let practice = try XCTUnwrap(stations(withheld).first { $0.role == .practice })
        XCTAssertEqual(practice.exercise.progressionChainId, "pull_horizontal")
        XCTAssertEqual(practice.exercise.progressionOrder, row.exercise.progressionOrder + 1)
        XCTAssertFalse(stations(withheld).contains { $0.exercise.id == "pull_ytw" })
    }

    func testPracticeNeverBypassesAStrengthPhaseLock() throws {
        // An advanced Discipline user on Archer Push-Up: the next rung is a Strength-Phase skill, so the
        // Practice slot takes the rung below instead.
        let atArcher = TrainingDayFixtures.log(
            [TrainingDayFixtures.station("push_archer", pattern: .push, value: 10, earned: 10)],
            completedAt: TrainingDayFixtures.date(daysAgo: 2)
        )
        // At 30 minutes the Practice slot goes to the day's first ladder, so the vertical ladder was worked
        // yesterday and the horizontal one leads.
        let verticalYesterday = TrainingDayFixtures.log(
            [TrainingDayFixtures.station("push_pike", pattern: .push, value: 10, earned: 10)],
            completedAt: TrainingDayFixtures.date(daysAgo: 1)
        )
        let circuit = stations(session(.push, minutes: 30, level: .advanced, logs: [atArcher, verticalYesterday]))
        XCTAssertFalse(circuit.contains { $0.exercise.phase == .strength })
        XCTAssertEqual(circuit.first { $0.role == .practice && $0.exercise.progressionChainId == "push_horizontal" }?.exercise.id, "push_burpee")
    }

    /// A Legs Day trains one squat-side ladder and today's hinge at 10-15 minutes, and the squat ladder,
    /// the lunge ladder and today's hinge at 20-30 (ADR-0027) - never two hinges, and no Practice
    /// Movement.
    func testALegsDayTrainsTheSquatSideAndTodaysHinge() {
        for minutes in [10, 15] {
            let mains = stations(session(.legs, minutes: minutes)).filter { $0.role != .core }
            XCTAssertEqual(mains.map(\.exercise.progressionChainId), ["squat", "hinge_bridge"], "\(minutes) min")
            XCTAssertTrue(mains.allSatisfy { $0.role == .main }, "\(minutes) min")
        }
        for minutes in [20, 30] {
            let mains = stations(session(.legs, minutes: minutes)).filter { $0.role != .core }
            XCTAssertEqual(mains.map(\.exercise.progressionChainId), ["squat", "hinge_bridge", "lunge"], "\(minutes) min")
            XCTAssertTrue(mains.allSatisfy { $0.role == .main }, "\(minutes) min: no Practice Movement on a Legs Day")
        }
    }

    func testEachLadderContributesItsCurrentRungUntilEarned() {
        let atStandard = TrainingDayFixtures.log(
            [TrainingDayFixtures.station("push_standard", pattern: .push, value: 20, earned: 20)],
            completedAt: TrainingDayFixtures.date(daysAgo: 3)
        )
        let main = stations(session(.push, minutes: 30, level: .beginner, logs: [atStandard]))
            .first { $0.exercise.progressionChainId == "push_horizontal" }
        XCTAssertEqual(main?.exercise.id, "push_standard")
        XCTAssertEqual(main?.earnedReps, 25)
    }

    // MARK: Fit (decisions 16-17)

    /// A beginner's 30-minute Push Day fills its length by padding reps above Earned Reps, and records
    /// what was earned.
    func testALongSessionPadsAboveEarnedRepsAndRecordsWhatWasEarned() {
        let circuit = stations(session(.push, minutes: 30, level: .beginner))
        let mains = circuit.filter { $0.role == .main }
        XCTAssertTrue(mains.contains { ($0.reps ?? 0) > ($0.earnedReps ?? 0) }, "nothing padded: \(mains.map { ($0.reps, $0.earnedReps) })")
        XCTAssertTrue(mains.allSatisfy { $0.earnedReps == ($0.exercise.isPerSide == true ? 5 : 15) })
    }

    func testRestCapsFollowLengthAndLevel() {
        for level in FitnessLevel.allCases {
            for minutes in lengths {
                for day in TrainingDay.rotation {
                    let workout = session(day, minutes: minutes, level: level)
                    guard let block = workout.blocks.first(where: { $0.category == .strength }) else { continue }
                    let rest = block.exercises[0].restSeconds
                    let pause = block.transitionSeconds ?? 15
                    XCTAssertLessThanOrEqual(rest, 60)
                    XCTAssertEqual(pause, 15)
                }
            }
        }
    }

    // MARK: Swap keeps the slot's role

    func testASwapKeepsTheSlotsRole() async throws {
        let user = TrainingDayFixtures.user(level: .advanced)
        let workout = session(.push, minutes: 30, level: .advanced)
        for prescription in stations(workout) {
            let outcome = ExerciseSwap.swap(prescription, in: workout, user: user, library: library, recentLogs: [])
            guard case let .substituted(substitute) = outcome else { continue }
            XCTAssertEqual(substitute.role, prescription.role, prescription.exercise.id)
            XCTAssertEqual(substitute.sets, 4)
            if prescription.role == .practice {
                XCTAssertNil(substitute.earnedReps)
                XCTAssertEqual(substitute.reps ?? substitute.durationSeconds, substitute.exercise.isHold ? 15 : (substitute.exercise.isPerSide == true ? 5 : 10))
            }
        }
    }

    // MARK: Recovery (US-TD05)

    func testTheRecoveryFlowIsShortMobilityOnlyAndNeverASession() {
        let workout = SessionAssembly.recoveryWorkout(
            user: TrainingDayFixtures.user(),
            library: library,
            recentLogs: [],
            asOf: TrainingDayFixtures.asOf
        )
        let exercises = workout.blocks.flatMap(\.exercises)
        XCTAssertEqual(exercises.count, 4)
        XCTAssertTrue(exercises.allSatisfy { $0.exercise.pillar == .mobility && $0.role == .recovery })
        XCTAssertNil(workout.trainingDay)
        XCTAssertLessThanOrEqual(SessionAssembly.plannedSeconds(of: workout), 7 * 60)
    }

    // MARK: Catalog (US-TD01)

    func testPrimalIsRetiredAndProneYTWRaisesIsServedAtTheTopOfThePosturalChain() throws {
        let data = try Data(contentsOf: Bundle.main.url(forResource: "Exercises", withExtension: "json")!)
        let catalog = try JSONDecoder().decode([Exercise].self, from: data)
        XCTAssertEqual(catalog.count, 85)
        XCTAssertTrue(catalog.filter { $0.pillar == .primal }.allSatisfy { $0.audience == .retired })
        XCTAssertEqual(library.count, 72)
        XCTAssertFalse(library.contains { MovementAccess.isWithdrawn($0) })
        let ytw = try XCTUnwrap(library.first { $0.id == "pull_ytw" }, "served again (ADR-0028)")
        XCTAssertEqual(ytw.progressionChainId, "pull_postural")
        XCTAssertEqual(ytw.regressionId, "pull_reverse_snow_angel")
        XCTAssertEqual(ytw.audience, .intermediate)
    }

    func testTheLoaderRejectsAWithdrawnRungBelowALiveOne() throws {
        let data = try Data(contentsOf: Bundle.main.url(forResource: "Exercises", withExtension: "json")!)
        var catalog = try JSONDecoder().decode([Exercise].self, from: data)
        // Withdraw Superman Hold, the bottom of the postural chain, under the live Reverse Snow Angel.
        let index = try XCTUnwrap(catalog.firstIndex { $0.id == "pull_superman" })
        catalog[index].audience = .version2
        XCTAssertThrowsError(try MockExerciseService(library: catalog)) { error in
            guard case ExerciseLibraryError.withdrawnMovementInLiveChain = error else {
                return XCTFail("unexpected \(error)")
            }
        }
    }

    // MARK: Days an injury empties

    func testADayAnInjuryEmptiesIsPassedOverSoTheRotationNeverStalls() {
        // A wrist flag removes every push ladder: the Rotation skips Push, and a Cycle of Pull and Legs
        // owes the Rest Day.
        let user = TrainingDayFixtures.user(injuries: ["wrist"])
        XCTAssertEqual(SessionAssembly.trainableDays(user: user, library: library, recentLogs: []), [.pull, .legs])
        XCTAssertEqual(SessionAssembly.trainingPlan(user: user, library: library, recentLogs: [], asOf: TrainingDayFixtures.asOf, calendar: TrainingDayFixtures.calendar), .train(.pull))
        let cycle = [
            TrainingDayFixtures.trainingLog(.pull, completedAt: TrainingDayFixtures.date(daysAgo: 2)),
            TrainingDayFixtures.trainingLog(.legs, completedAt: TrainingDayFixtures.date(daysAgo: 1)),
        ]
        XCTAssertEqual(
            SessionAssembly.trainingPlan(user: user, library: library, recentLogs: cycle, asOf: TrainingDayFixtures.asOf, calendar: TrainingDayFixtures.calendar),
            .rest(next: .pull, reason: .cycleComplete)
        )
        let workout = SessionAssembly.assemble(
            requestedMinutes: 30,
            user: user,
            library: library,
            recentLogs: [],
            asOf: TrainingDayFixtures.asOf,
            calendar: TrainingDayFixtures.calendar
        )
        XCTAssertEqual(workout.trainingDay, .pull)
        XCTAssertTrue(stations(workout).contains { $0.role == .main })
    }

    /// With Push passed over, a Cycle of Pull and Legs still turns the Core Sprinkle: the Cycle the
    /// Sprinkle rotates on is the one the Rotation reads, over the same trainable days.
    func testTheCoreSprinkleRotatesWhenADayIsPassedOver() {
        let user = TrainingDayFixtures.user(injuries: ["wrist"])
        let logs = [
            TrainingDayFixtures.trainingLog(.pull, completedAt: TrainingDayFixtures.date(daysAgo: 4)),
            TrainingDayFixtures.trainingLog(.legs, completedAt: TrainingDayFixtures.date(daysAgo: 3)),
            TrainingDayFixtures.trainingLog(.pull, completedAt: TrainingDayFixtures.date(daysAgo: 1)),
        ]
        let allDays = TrainingRotation.coreLadderOrder(
            canonical: SessionAssembly.coreLadders,
            library: library,
            logs: logs,
            asOf: TrainingDayFixtures.asOf,
            calendar: TrainingDayFixtures.calendar
        )
        XCTAssertEqual(allDays.first, "core_plank", "read over every day, the first Cycle never ends")

        let workout = SessionAssembly.assemble(
            requestedMinutes: 30,
            user: user,
            library: library,
            recentLogs: logs,
            asOf: TrainingDayFixtures.asOf,
            calendar: TrainingDayFixtures.calendar
        )
        XCTAssertEqual(workout.trainingDay, .legs)
        let core = stations(workout).first { $0.role == .core }
        XCTAssertNotNil(core)
        XCTAssertNotEqual(core?.exercise.progressionChainId, "core_plank", "the plank ladder led the Cycle before")
    }

    // MARK: Practice under the cold-start cap

    func testPracticeNeverExceedsTheColdStartDifficultyCap() {
        let user = TrainingDayFixtures.user(level: .beginner)
        let policy = SessionPolicy.seeded(forFitnessLevel: .beginner)
        let cap = try! XCTUnwrap(policy.coldStartContract).cappedMaxDifficulty
        for day in TrainingDay.rotation {
            for minutes in [20, 30] {
                let workout = SessionAssembly.assemble(
                    requestedMinutes: minutes,
                    user: user,
                    library: library,
                    recentLogs: [],
                    sessionPolicy: policy,
                    trainingDay: day,
                    asOf: TrainingDayFixtures.asOf,
                    calendar: TrainingDayFixtures.calendar
                )
                for station in stations(workout) {
                    XCTAssertLessThanOrEqual(station.exercise.difficulty, cap, "\(day) \(minutes) min: \(station.exercise.id)")
                }
            }
        }
    }
}
