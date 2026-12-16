import XCTest
@testable import RepToday

/// Intent (ADR-0033, approved before launch): a user who trains three times a week and finishes every set
/// climbs each ladder and earns the Strength Phase at 15, 20 and 30 minutes for every level, and the goal
/// plan's dates read the same count. Each case plays sessions through the production engine and services
/// (`SteadyTraining`), never a hand-written history.
@MainActor
final class SteadyTrainingTests: XCTestCase {
    private static let lengths = [15, 20, 30]

    /// One playthrough per level and length, 35 weeks long, shared by the cases that read it.
    private static var playthroughs: [String: SteadyTraining.Playthrough] = [:]

    private func playthrough(level: FitnessLevel, minutes: Int) async throws -> SteadyTraining.Playthrough {
        let key = "\(level.rawValue)-\(minutes)"
        if let played = Self.playthroughs[key] { return played }
        let played = try await SteadyTraining.play(
            user: SteadyTraining.newUser(level: level), minutes: minutes, days: 0..<(35 * 7)
        )
        Self.playthroughs[key] = played
        return played
    }

    // MARK: - New users

    func testEveryLevelEarnsTheStrengthPhaseByWeekNine() async throws {
        for level in FitnessLevel.allCases {
            for minutes in Self.lengths {
                let played = try await playthrough(level: level, minutes: minutes)
                let day = try XCTUnwrap(played.strengthDay, "\(level) at \(minutes) min never earned the Strength Phase")
                XCTAssertLessThan(day, 9 * 7, "\(level) at \(minutes) min earned the Strength Phase on day \(day)")
            }
        }
    }

    func testEveryLevelFirstDoesAOneArmPushUpByWeek35() async throws {
        for level in FitnessLevel.allCases {
            for minutes in Self.lengths {
                let played = try await playthrough(level: level, minutes: minutes)
                XCTAssertNotNil(
                    played.firstDay(serving: "push_one_arm"),
                    "\(level) at \(minutes) min was never served a One-Arm Push-Up in 35 weeks"
                )
            }
        }
    }

    /// The 30-minute cap (ADR-0027) holds while every ladder climbs.
    func testNoThirtyMinuteSessionRunsOver() async throws {
        for level in FitnessLevel.allCases {
            let played = try await playthrough(level: level, minutes: 30)
            for session in played.sessions {
                XCTAssertLessThanOrEqual(
                    SessionAssembly.plannedSeconds(of: session.workout), 30 * 60,
                    "\(level) day \(session.day) runs over 30 minutes"
                )
            }
        }
    }

    /// Trimming the overruns the climb brought: a session still over its length has given up its cooldown
    /// and every warm-up stretch but one (ADR-0034), opens with one 30-second hold in place of a longer
    /// stretch, and runs over by at most 90 seconds at 15 and 20 minutes and 2 minutes at 5 and 10
    /// (ADR-0035, the captain's choice of 2026-12-16), keeping every ladder.
    func testASessionOverItsLengthOpensWithOneThirtySecondHoldAndNoCooldown() async throws {
        let bound = [5: 120, 10: 120, 15: 90, 20: 90]
        let ladders = [5: 1, 10: 2]
        for level in FitnessLevel.allCases {
            for minutes in [5, 10, 15, 20] {
                let played = try await playthrough(level: level, minutes: minutes)
                for session in played.sessions {
                    let over = SessionAssembly.plannedSeconds(of: session.workout) - minutes * 60
                    guard over > 0 else { continue }
                    let context = "\(level) at \(minutes) min, day \(session.day), \(over)s over"
                    let blocks = session.workout.blocks
                    XCTAssertFalse(blocks.contains { $0.category == .cooldown }, "\(context): keeps its cooldown")
                    let warmup = blocks.first { $0.category == .warmup }?.exercises ?? []
                    XCTAssertEqual(warmup.count, 1, "\(context): warm-up stretches")
                    if let stretch = warmup.first {
                        XCTAssertTrue(
                            stretch.exercise.isHold && stretch.exercise.sidesPerSet == 1 && stretch.durationSeconds == 30,
                            "\(context): opens with \(stretch.exercise.id), not a 30-second hold"
                        )
                    }
                    if let count = ladders[minutes] {
                        let mains = blocks.flatMap(\.exercises).filter { $0.role == .main }
                        XCTAssertEqual(mains.count, count, "\(context): ladders")
                    }
                    XCTAssertLessThanOrEqual(over, bound[minutes]!, context)
                }
            }
        }
    }

    /// A One-Arm Push-Up goal asked about on days 30, 65, 121, 184 and 240 names a date within two weeks of
    /// the day the user is first served it, or says it is reached.
    func testGoalDatesLandWithinTwoWeeksOfTheDayTheGoalComesUp() async throws {
        let library = try await MockExerciseService().exercises()
        for level in FitnessLevel.allCases {
            for minutes in Self.lengths {
                let played = try await playthrough(level: level, minutes: minutes)
                let actual = try XCTUnwrap(played.firstDay(serving: "push_one_arm"))
                for askedOn in [30, 65, 121, 184, 240] {
                    let now = SteadyTraining.date(day: askedOn)
                    var user = played.user
                    user.profile.goalExerciseId = "push_one_arm"
                    if let earned = played.strengthDay, earned >= askedOn { user.phase = .discipline }
                    let plan = try XCTUnwrap(GoalPlan.make(
                        for: user,
                        logs: played.logs.filter { $0.completedAt < now },
                        library: library,
                        asOf: now,
                        calendar: SteadyTraining.calendar
                    ))
                    let context = "\(level) at \(minutes) min, asked on day \(askedOn), first served on day \(actual)"
                    if actual < askedOn {
                        guard case .reached = plan.status else {
                            return XCTFail("\(context): says \(plan.status) instead of reached")
                        }
                    } else {
                        guard case let .climbing(.around(date)) = plan.status else {
                            return XCTFail("\(context): says \(plan.status) instead of a date")
                        }
                        XCTAssertLessThanOrEqual(abs(SteadyTraining.day(of: date) - actual), 14, "\(context): says day \(SteadyTraining.day(of: date))")
                    }
                }
            }
        }
    }

    // MARK: - Users who trained before the change

    /// Someone who trained 120 days under the earlier rule earns the Strength Phase within three weeks of the
    /// update, and no ladder jumps more than one rung at the update.
    func testAnEarlierUserEarnsWithinThreeWeeksAndEachLadderMovesAtMostOneRung() async throws {
        let library = try await MockExerciseService().exercises()
        let byId = Dictionary(uniqueKeysWithValues: library.map { ($0.id, $0) })
        for earlier in try EarlierRuleHistory.all(library: library) {
            let context = "\(earlier.level) at \(earlier.minutes) min"
            XCTAssertEqual(earlier.user.phase, .discipline, "\(context) had already earned it under the earlier rule")
            let update = earlier.lastDay + 1
            let played = try await SteadyTraining.play(
                user: earlier.user,
                minutes: earlier.minutes,
                days: update..<(update + 21),
                logs: earlier.logs,
                policy: earlier.policy
            )
            XCTAssertNotNil(played.strengthDay, "\(context) did not earn the Strength Phase within three weeks")

            var highestBefore: [String: Int] = [:]
            for log in earlier.logs {
                for station in log.exercises where station.role?.advancesProgression == true {
                    let exercise = byId[station.exerciseId]!
                    highestBefore[exercise.progressionChainId] = max(highestBefore[exercise.progressionChainId] ?? 0, exercise.progressionOrder)
                }
            }
            // The first Cycle after the update serves every group once.
            for session in played.sessions.prefix(3) {
                for station in session.workout.blocks.flatMap(\.exercises) where station.role?.advancesProgression == true {
                    let chain = station.exercise.progressionChainId
                    guard let before = highestBefore[chain] else { continue }
                    XCTAssertLessThanOrEqual(
                        station.exercise.progressionOrder, before + 1,
                        "\(context): \(chain) jumped from rung \(before) to \(station.exercise.id) on day \(session.day)"
                    )
                }
            }
        }
    }

    /// An earned Strength Phase is never taken back: someone who earned it before the update, whose history
    /// the new count reads differently, stays in it through every session after.
    func testAnEarlierUserAlreadyInTheStrengthPhaseStaysInIt() async throws {
        let library = try await MockExerciseService().exercises()
        for earlier in try EarlierRuleHistory.all(library: library) {
            var user = earlier.user
            user.phase = .strength
            let update = earlier.lastDay + 1
            let played = try await SteadyTraining.play(
                user: user,
                minutes: earlier.minutes,
                days: update..<(update + 21),
                logs: earlier.logs,
                policy: earlier.policy
            )
            XCTAssertFalse(played.sessions.isEmpty)
            for session in played.sessions {
                XCTAssertEqual(session.phase, .strength, "\(earlier.level) at \(earlier.minutes) min lost it on day \(session.day)")
            }
        }
    }

    /// A move cleared under the earlier rule - four clean sets at the top of its range in one session - stays
    /// cleared, and so does its line.
    func testWhatTheEarlierRuleClearedStaysCleared() async throws {
        let library = try await MockExerciseService().exercises()
        let byId = Dictionary(uniqueKeysWithValues: library.map { ($0.id, $0) })
        var clearedUnderEarlierRule = 0
        for earlier in try EarlierRuleHistory.all(library: library) {
            let progress = PhaseEvaluator.progress(
                logs: earlier.logs, library: library, level: earlier.level,
                asOf: SteadyTraining.date(day: earlier.lastDay), calendar: SteadyTraining.calendar
            )
            let clearedLines = progress.foundations.flatMap(\.lines).filter(\.isCleared).map(\.line)
            for log in earlier.logs {
                for station in log.exercises {
                    guard let exercise = byId[station.exerciseId],
                          RepGrammar.isAdvancementMet(by: station, in: log, exercise: exercise, level: earlier.level)
                    else { continue }
                    clearedUnderEarlierRule += 1
                    XCTAssertTrue(
                        RepGrammar.hasCleared(exercise, in: earlier.logs, level: earlier.level),
                        "\(earlier.level) at \(earlier.minutes) min: \(exercise.id) is no longer cleared"
                    )
                    // The earlier rule cleared a line only on a counting chain's entry rung.
                    let isEntryRung = !library.contains {
                        $0.progressionChainId == exercise.progressionChainId && $0.progressionOrder < exercise.progressionOrder
                    }
                    for line in StrengthFoundation.allLines where isEntryRung && line.counts(exercise) {
                        XCTAssertTrue(clearedLines.contains(line), "\(earlier.level) at \(earlier.minutes) min: \(line) is no longer cleared")
                    }
                }
            }
        }
        XCTAssertGreaterThan(clearedUnderEarlierRule, 0, "the fixture holds no move the earlier rule cleared")
    }
}
