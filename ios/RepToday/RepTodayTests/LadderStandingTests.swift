import XCTest
@testable import RepToday

/// Where Progress puts the user on a ladder ("You're here" on the progression map, Where you stand) is the
/// rung Today serves them next. A clear moves Today to the next rung in the same session (ADR-0033), so the
/// marker moves with it rather than waiting until the next rung is first trained. Expected rungs are read
/// off the catalog's push ladder by hand.
final class LadderStandingTests: XCTestCase {
    private let calendar = TrainingDayFixtures.calendar
    private let asOf = TrainingDayFixtures.asOf

    /// Four 10-minute Push Days on Standard Push-Up as the app records them: served at the short-session
    /// floor of 10 with Earned Reps 15, every set finished, rated just right. Four such sessions climb a
    /// beginner from 15 to the top of the range and clear the rung (`RepGrammar.climb`).
    private func standardPushUpCleared(lastDaysAgo: Int = 1) -> [WorkoutLog] {
        (0..<4).map { week in
            pushDay("push_standard", daysAgo: lastDaysAgo + 7 * (3 - week))
        }
    }

    private func pushDay(_ id: String, daysAgo: Int, rating: PerceivedDifficulty = .justRight) -> WorkoutLog {
        TrainingDayFixtures.log(
            [TrainingDayFixtures.station(id, pattern: .push, value: 10, earned: 15)],
            completedAt: TrainingDayFixtures.date(daysAgo: daysAgo),
            difficulty: rating,
            requestedMinutes: 10
        )
    }

    private func analytics(_ logs: [WorkoutLog], level: FitnessLevel = .beginner) async throws -> ProgressAnalytics {
        ProgressAnalytics.from(
            logs: logs,
            library: try await MockExerciseService().exercises(),
            level: level,
            phase: .discipline,
            asOf: asOf,
            calendar: calendar
        )
    }

    private func pushStates(_ analytics: ProgressAnalytics) -> [String: LadderRung.State] {
        let ladder = analytics.progressionMap.ladders.first { $0.pattern == .push }
        return Dictionary(uniqueKeysWithValues: (ladder?.rungs ?? []).map { ($0.exerciseId, $0.state) })
    }

    /// The session that clears Standard Push-Up moves Today to Wide Push-Up, and Where you stand and the map
    /// move with it: Wide Push-Up is "You're here" and Standard Push-Up reads cleared.
    func testAClearPutsWhereYouStandAndTheMapOnTheNextRung() async throws {
        let logs = standardPushUpCleared()
        let user = TrainingDayFixtures.user(level: .beginner, asOf: TrainingDayFixtures.date(daysAgo: 30))
        let today = try await OnDeviceWorkoutEngine(exerciseService: try MockExerciseService(), now: { self.asOf })
            .generateWorkout(
                requestedMinutes: 10, user: user, recentLogs: logs, history: logs, activities: [],
                sessionPolicy: .seeded(forFitnessLevel: .beginner), variation: .none, trainingDay: .push
            )
        let served = today.blocks.flatMap(\.exercises).filter { $0.exercise.progressionChainId == "push_horizontal" }
        XCTAssertEqual(served.map(\.exercise.id), ["push_wide"], "the rung Today serves")

        let result = try await analytics(logs)
        let push = try XCTUnwrap(result.chainPositions.first { $0.pattern == .push })
        XCTAssertEqual(push.currentExercise?.id, "push_wide")
        XCTAssertEqual(push.tier, 2)
        XCTAssertEqual(push.chainLength, 3)
        XCTAssertTrue(push.hasNextTier)

        let states = pushStates(result)
        XCTAssertEqual(states["push_standard"], .cleared)
        XCTAssertEqual(states["push_wide"], .current)
        XCTAssertEqual(states["push_one_leg"], .ahead)
    }

    /// Three of those four sessions leave Standard Push-Up one session from clearing, so it is still where
    /// the user stands.
    func testARungStaysCurrentUntilTheSessionThatClearsIt() async throws {
        let logs = Array(standardPushUpCleared().prefix(3))
        let result = try await analytics(logs)

        XCTAssertEqual(result.chainPositions.first { $0.pattern == .push }?.currentExercise?.id, "push_standard")
        XCTAssertEqual(pushStates(result)["push_standard"], .current)
        XCTAssertEqual(pushStates(result)["push_wide"], .ahead)
    }

    /// One-Legged Push-Up is the last push rung a beginner gets before the Strength Phase. Clearing it leaves
    /// Today serving it again, so it stays "You're here" and the locked Diamond Push-Up stays ahead.
    func testAClearedRungWhoseNextRungIsLockedStaysCurrent() async throws {
        let logs = standardPushUpCleared(lastDaysAgo: 57)
            + (0..<4).map { week in pushDay("push_wide", daysAgo: 29 + 7 * (3 - week)) }
            + (0..<4).map { week in pushDay("push_one_leg", daysAgo: 1 + 7 * (3 - week)) }
        let result = try await analytics(logs)

        XCTAssertEqual(result.chainPositions.first { $0.pattern == .push }?.currentExercise?.id, "push_one_leg")
        let ladder = try XCTUnwrap(result.progressionMap.ladders.first { $0.pattern == .push })
        XCTAssertEqual(ladder.currentRung?.exerciseId, "push_one_leg")
        let diamond = try XCTUnwrap(ladder.rungs.first { $0.exerciseId == "push_diamond" })
        XCTAssertEqual(diamond.state, .ahead)
        XCTAssertTrue(diamond.isLocked)
    }

    /// "Too hard" on Wide Push-Up at the bottom of its range steps Today back down to Standard Push-Up
    /// (ADR-0011), so that is where the user stands until a later session clears it again; Wide Push-Up is
    /// ahead of them, not behind.
    func testAStepDownAtTheFloorPutsTheUserBackOnTheRungBelow() async throws {
        let logs = standardPushUpCleared(lastDaysAgo: 8) + [pushDay("push_wide", daysAgo: 1, rating: .tooHard)]
        let result = try await analytics(logs)

        XCTAssertEqual(result.chainPositions.first { $0.pattern == .push }?.currentExercise?.id, "push_standard")
        XCTAssertEqual(pushStates(result)["push_standard"], .current)
        XCTAssertEqual(pushStates(result)["push_wide"], .ahead)
    }
}
