import XCTest
@testable import RepToday

/// Intent (a defect in how a Return is scored): taking a break never earns the Strength Phase that the same
/// rhythm without the break cannot earn. Someone who trains once a week and comes back from weeks away does
/// not clear the consistency bar on the Return session, and the weeks they were away do not count as weeks of
/// steady practice. Each case plays sessions through the production engine and services (`SteadyTraining`), so
/// the Return stamps the score reads are the ones the engine wrote and the phase is the one the completion
/// service persisted. Each case writes what it read to the `break-strength` evidence folder (`EvidenceOutput`).
@MainActor
final class BreakStrengthTrainingTests: XCTestCase {
    private static let minutes = 15
    private static let levels: [FitnessLevel] = [.intermediate, .advanced]

    /// The sessions on `weekdays` (0 for Monday) of each of `weeks`.
    private static func weekly(_ weekdays: [Int], weeks: Range<Int>) -> [Int] {
        weeks.flatMap { week in weekdays.map { week * 7 + $0 } }
    }

    private func play(level: FitnessLevel, onDays days: [Int]) async throws -> SteadyTraining.Playthrough {
        try await SteadyTraining.play(user: SteadyTraining.newUser(level: level), minutes: Self.minutes, onDays: days)
    }

    /// The session consistency score the gate reads on `day`, after that day's session.
    private func score(_ played: SteadyTraining.Playthrough, onDay day: Int) -> Int {
        let asOf = SteadyTraining.date(day: day)
        return Int(ConsistencyScore.evaluate(
            logs: played.logs.filter { $0.completedAt <= asOf },
            weeklyGoal: played.user.consistency.weeklyGoal,
            asOf: asOf,
            calendar: SteadyTraining.calendar
        ).score.rounded())
    }

    private func describe(_ played: SteadyTraining.Playthrough, from firstDay: Int = 0) -> [String] {
        played.sessions.filter { $0.day >= firstDay }.map { session in
            "day \(session.day): \(session.workout.wasReturn ? "Return" : "ordinary"), "
                + "score \(score(played, onDay: session.day)), phase \(session.phase.rawValue)"
        }
    }

    /// Mondays for 30 weeks, weeks away, then Mondays again: the Return session reads the once-a-week score
    /// it left with (a week of one session against a goal of two, 50), and neither it nor any session after
    /// it earns the Strength Phase, which steady Mondays never earn either. Nine weeks away is longer than the
    /// eight weeks the score reads, so the score it left with lies wholly before them.
    func testOnceAWeekBackFromABreakEarnsNoStrength() async throws {
        var transcript: [String] = []
        for level in Self.levels {
            let steady = try await play(level: level, onDays: Self.weekly([0], weeks: 0..<46))
            XCTAssertNil(steady.strengthDay, "\(level): steady Mondays earned the Strength Phase on day \(steady.strengthDay ?? -1)")
            transcript.append("\(level.rawValue), steady Mondays: Strength \(steady.strengthDay.map { "day \($0)" } ?? "never")")
        }
        for awayWeeks in [6, 9] {
            let back = (30 + awayWeeks) * 7
            transcript.append("\nMondays for 30 weeks, \(awayWeeks) weeks away, Mondays again from day \(back), \(Self.minutes) min")
            for level in Self.levels {
                let away = try await play(
                    level: level,
                    onDays: Self.weekly([0], weeks: 0..<30) + Self.weekly([0], weeks: (30 + awayWeeks)..<(40 + awayWeeks))
                )
                let comeback = try XCTUnwrap(away.sessions.first { $0.day == back })
                XCTAssertTrue(comeback.workout.wasReturn, "\(level): \(awayWeeks) weeks away from Mondays is a Return")
                XCTAssertEqual(score(away, onDay: back), 50, "\(level), \(awayWeeks) weeks away: the Return session reads the once-a-week score")
                XCTAssertNil(away.strengthDay, "\(level), \(awayWeeks) weeks away: the break earned the Strength Phase on day \(away.strengthDay ?? -1)")

                transcript.append("\n\(level.rawValue), with the break: Strength \(away.strengthDay.map { "day \($0)" } ?? "never")")
                transcript += describe(away, from: 26 * 7)
            }
        }
        try EvidenceOutput.write(transcript.joined(separator: "\n") + "\n", named: "once-a-week-break.txt", for: EvidenceOutput.Story.breakStrength)
    }

    /// The same break, but the week back holds two sessions: that week is a full one, as it would be without
    /// the break, and the score reads it beside the seven once-a-week weeks before the break (61), not beside
    /// the one week left in eight calendar weeks, so it still earns no Strength Phase.
    func testTwoSessionsInTheWeekBackEarnNoStrength() async throws {
        let back = 36 * 7
        let days = Self.weekly([0], weeks: 0..<30) + [back, back + 3] + Self.weekly([0], weeks: 37..<46)
        var transcript = ["Mondays for 30 weeks, 6 weeks away, Monday and Thursday back on days \(back) and \(back + 3), then Mondays"]
        for level in Self.levels {
            let away = try await play(level: level, onDays: days)
            XCTAssertTrue(try XCTUnwrap(away.sessions.first { $0.day == back }).workout.wasReturn, "\(level): six weeks away is a Return")
            XCTAssertEqual(score(away, onDay: back + 3), 61, "\(level): a full week back beside seven once-a-week weeks")
            XCTAssertNil(away.strengthDay, "\(level): the break earned the Strength Phase on day \(away.strengthDay ?? -1)")

            transcript.append("\n\(level.rawValue): Strength \(away.strengthDay.map { "day \($0)" } ?? "never")")
            transcript += describe(away, from: 26 * 7)
        }
        try EvidenceOutput.write(transcript.joined(separator: "\n") + "\n", named: "two-sessions-back.txt", for: EvidenceOutput.Story.breakStrength)
    }

    /// Three sessions a week earns the Strength Phase once eight weeks of practice show it. Six weeks of it, a
    /// break, and the same rhythm again earn it no sooner in weeks of practice: the weeks away are not weeks of
    /// steady practice, so the Strength day moves back by at least the break.
    func testWeeksAwayAreNotWeeksOfPractice() async throws {
        let awayWeeks = 3
        var transcript = ["Monday, Wednesday and Friday; with a break: weeks 0-5, \(awayWeeks) weeks away, then again"]
        for level in Self.levels {
            let steady = try await play(level: level, onDays: Self.weekly([0, 2, 4], weeks: 0..<20))
            let away = try await play(
                level: level,
                onDays: Self.weekly([0, 2, 4], weeks: 0..<6) + Self.weekly([0, 2, 4], weeks: (6 + awayWeeks)..<(20 + awayWeeks))
            )
            let steadyDay = try XCTUnwrap(steady.strengthDay, "\(level): three a week earns the Strength Phase")
            let awayDay = try XCTUnwrap(away.strengthDay, "\(level): three a week after a break still earns it")
            XCTAssertGreaterThanOrEqual(
                awayDay, steadyDay + awayWeeks * 7,
                "\(level): the break earned the Strength Phase \(steadyDay + awayWeeks * 7 - awayDay) days of practice early"
            )

            transcript.append("\n\(level.rawValue): steady Strength day \(steadyDay), with the break day \(awayDay)")
            transcript += describe(away, from: 5 * 7)
        }
        try EvidenceOutput.write(transcript.joined(separator: "\n") + "\n", named: "three-a-week-break.txt", for: EvidenceOutput.Story.breakStrength)
    }
}
