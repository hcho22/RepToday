import XCTest
@testable import RepToday

/// Intent (ADR-0037, the captain's choice on whether twice-a-week training can earn the Strength Phase): two
/// sessions make a full week for everyone, so someone who trains twice a week reads 78 on a Sunday, 89 after
/// their first session of the week and 100 after the second, and earns the Strength Phase once the four
/// foundations clear and 8 weeks of history pass. Once a week stays below twice a week (ADR-0036). Each case
/// plays sessions through the production engine and services (`SteadyTraining`) from a new account, whose
/// weekly goal is the one onboarding writes, and writes what it read to the `twice-a-week` evidence folder.
@MainActor
final class TwiceAWeekStrengthTests: XCTestCase {
    private static let weeks = 13
    private static let mondaysAndThursdays: Set<Int> = [0, 3]
    private static let mondays: Set<Int> = [0]
    /// 8 weeks of history: the gate's span (`PhaseEvaluator.sustainedWeeks`) reaches 8 on day 49, a Monday.
    private static let firstDayWithEightWeeks = 49

    private func play(level: FitnessLevel, minutes: Int, sessionDays: Set<Int>) async throws -> SteadyTraining.Playthrough {
        try await SteadyTraining.play(
            user: newAccount(level: level),
            minutes: minutes,
            days: 0..<(Self.weeks * 7),
            sessionDays: sessionDays
        )
    }

    /// A user as onboarding saves them: the fixture's user carrying the weekly goal onboarding writes.
    private func newAccount(level: FitnessLevel) -> User {
        var user = SteadyTraining.newUser(level: level)
        user.consistency = Consistency(
            weeklyGoal: ConsistencyScore.defaultWeeklyGoal,
            score: 0,
            workoutsThisWeek: 0,
            longestChain: 0,
            totalWorkoutsCompleted: 0,
            totalMinutesExercised: 0
        )
        return user
    }

    private func score(_ played: SteadyTraining.Playthrough, onDay day: Int) -> Int {
        let asOf = SteadyTraining.date(day: day)
        return Int(ConsistencyScore.evaluate(
            logs: played.logs.filter { $0.completedAt <= asOf },
            weeklyGoal: played.user.consistency.weeklyGoal,
            asOf: asOf,
            calendar: SteadyTraining.calendar
        ).score.rounded())
    }

    func testANewAccountCountsTwoSessionsAsAFullWeek() {
        XCTAssertEqual(ConsistencyScore.defaultWeeklyGoal, 2)
    }

    func testTwiceAWeekEarnsTheStrengthPhaseByWeekThirteenAtEveryLevelAndLength() async throws {
        var transcript = ["Twice a week (Monday and Thursday) from a new account: the day the persisted phase reads Strength"]
        for minutes in [15, 30] {
            for level in FitnessLevel.allCases {
                let played = try await play(level: level, minutes: minutes, sessionDays: Self.mondaysAndThursdays)
                let day = try XCTUnwrap(played.strengthDay, "\(level) at \(minutes) min never earned the Strength Phase in \(Self.weeks) weeks")
                XCTAssertGreaterThanOrEqual(day, Self.firstDayWithEightWeeks, "\(level) at \(minutes) min earned it before 8 weeks of history")
                XCTAssertEqual(played.user.consistency.weeklyGoal, 2)
                transcript.append("\(level.rawValue), \(minutes) min: day \(day), week \(day / 7 + 1)")
            }
        }
        try EvidenceOutput.write(transcript.joined(separator: "\n") + "\n", named: "strength.txt", for: EvidenceOutput.Story.twiceAWeek)
    }

    func testTwiceAWeekReads78OnSunday89AfterTheFirstSessionAnd100AfterTheSecond() async throws {
        var transcript = ["Twice a week, 15 min: Consistency Score on the Sunday, Monday and Thursday of week 10"]
        for level in FitnessLevel.allCases {
            let played = try await play(level: level, minutes: 15, sessionDays: Self.mondaysAndThursdays)
            // Day 69 is the Sunday that opens week 10 on a Sunday-start calendar, before its Monday (70) and
            // Thursday (73) sessions.
            let readings = [69, 70, 73].map { score(played, onDay: $0) }
            XCTAssertEqual(readings, [78, 89, 100], "\(level)")
            transcript.append("\(level.rawValue): \(readings.map(String.init).joined(separator: " / "))")
        }
        try EvidenceOutput.write(transcript.joined(separator: "\n") + "\n", named: "scores.txt", for: EvidenceOutput.Story.twiceAWeek)
    }

    func testOnceAWeekStaysBelowTwiceAWeekAndBelowTheBar() async throws {
        for level in FitnessLevel.allCases {
            let once = try await play(level: level, minutes: 15, sessionDays: Self.mondays)
            let twice = try await play(level: level, minutes: 15, sessionDays: Self.mondaysAndThursdays)
            let days = 0..<(Self.weeks * 7)
            XCTAssertNil(once.strengthDay, "\(level): once a week earned the Strength Phase")
            XCTAssertLessThan(days.map { score(once, onDay: $0) }.max() ?? 0, Int(PhaseEvaluator.consistencyThreshold), "\(level)")
            for day in days {
                XCTAssertLessThanOrEqual(score(once, onDay: day), score(twice, onDay: day), "\(level), day \(day)")
            }
        }
    }
}
