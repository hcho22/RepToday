import XCTest
@testable import RepToday

/// Intent (a defect fix): when one session trains two ladders of a foundation line, Progress's Where you
/// stand names the ladder the user follows - the one Today leads with - not whichever ladder sorts first
/// by name. A beginner's Push Day trains Standard Push-Up and Floor Tricep Dips together, and a 20-minute
/// Legs Day the squat and lunge ladders, so both lines meet this on the first Cycle. Sessions are played
/// through the production engine and services (`SteadyTraining`), never a hand-written history.
@MainActor
final class WhereYouStandTests: XCTestCase {

    func testALineTrainedOnTwoLaddersInOneSessionFollowsTheLadderTodayLeadsWith() async throws {
        let firstCycle = try await SteadyTraining.play(
            user: SteadyTraining.newUser(level: .beginner), minutes: 20, days: 0..<5
        )
        let library = try await MockExerciseService().exercises()
        let analytics = ProgressAnalytics.from(
            logs: firstCycle.logs,
            library: library,
            level: .beginner,
            phase: .discipline,
            asOf: SteadyTraining.date(day: 6),
            calendar: SteadyTraining.calendar
        )
        // The next Push Day and Legs Day, as Today serves them.
        let secondCycle = try await SteadyTraining.play(
            user: firstCycle.user, minutes: 20, days: 7..<12, logs: firstCycle.logs
        )

        let lines: [(pattern: MovementPattern, day: TrainingDay, trained: Set<String>, current: String, ladder: String)] = [
            (.push, .push, ["push_standard", "push_floor_dips"], "push_standard", "push_horizontal"),
            (.squat, .legs, ["squat_wall_sit", "lunge_reverse"], "squat_wall_sit", "squat"),
        ]
        for line in lines {
            let session = try XCTUnwrap(firstCycle.logs.first { $0.trainingDay == line.day })
            let trained = session.exercises.filter { $0.countsForProgression && $0.movementPattern == line.pattern }
            XCTAssertEqual(Set(trained.map(\.exerciseId)), line.trained, "one \(line.day) session trains both ladders")

            let position = try XCTUnwrap(analytics.chainPositions.first { $0.pattern == line.pattern })
            XCTAssertEqual(position.currentExercise?.id, line.current, "Where you stand, \(line.pattern)")
            let ladder = try XCTUnwrap(analytics.progressionMap.ladders.first { $0.pattern == line.pattern })
            XCTAssertEqual(ladder.currentRung?.exerciseId, line.current, "the ladder you're climbing, \(line.pattern)")
            let journey = try XCTUnwrap(analytics.deep.strengthJourney.chains.first { $0.pattern == line.pattern })
            XCTAssertEqual(journey.chainId, line.ladder, "the strength journey, \(line.pattern)")

            let next = try XCTUnwrap(secondCycle.sessions.first { $0.workout.trainingDay == line.day }?.workout)
            let lead = next.blocks.flatMap(\.exercises).first { $0.role == .main && $0.exercise.movementPattern == line.pattern }
            XCTAssertEqual(lead?.exercise.progressionChainId, line.ladder, "Today's next \(line.day) leads with it")
        }
    }
}
