import XCTest
@testable import RepToday

/// Intent (ADR-0036, amended): someone whose steady rhythm is slower than the engine's 70-day window
/// keeps that rhythm, not a Return on every session, while a real break from a faster rhythm is still a
/// Return. Each case plays sessions through the production engine and services (`SteadyTraining`), so the
/// Return stamps the score reads are the ones the engine wrote, and the Programmer's triggers are the ones it
/// found on open. Each case writes what it read to the `rare-rhythm` evidence folder (`EvidenceOutput`).
@MainActor
final class RareRhythmTrainingTests: XCTestCase {
    private static let minutes = 15
    /// A year of training, so every rhythm runs well past cold start and its first sessions.
    private static let lastDay = 52 * 7 - 1
    /// The steady rhythms, in days between sessions, slower than the 23 days at which three sessions stop
    /// fitting in 70 days.
    private static let rareRhythms = [24, 28, 35, 42, 56]

    private static func every(_ gap: Int, from first: Int = 0, through last: Int = lastDay) -> [Int] {
        Array(stride(from: first, through: last, by: gap))
    }

    /// Monday, Wednesday and Friday of each of `weeks`.
    private static func threeAWeek(weeks: Range<Int>) -> [Int] {
        weeks.flatMap { week in [0, 2, 4].map { week * 7 + $0 } }
    }

    private func play(level: FitnessLevel, weeklyGoal: Int? = nil, onDays days: [Int]) async throws -> SteadyTraining.Playthrough {
        var user = SteadyTraining.newUser(level: level)
        if let weeklyGoal { user.consistency.weeklyGoal = weeklyGoal }
        return try await SteadyTraining.play(user: user, minutes: Self.minutes, onDays: days)
    }

    /// The score the app shows on `day`, after that day's session.
    private func score(_ played: SteadyTraining.Playthrough, onDay day: Int) -> Int {
        let asOf = SteadyTraining.date(day: day)
        return Int(ConsistencyScore.evaluate(
            logs: played.logs.filter { $0.completedAt <= asOf },
            weeklyGoal: played.user.consistency.weeklyGoal,
            asOf: asOf,
            calendar: SteadyTraining.calendar
        ).score.rounded())
    }

    private func describe(_ played: SteadyTraining.Playthrough) -> [String] {
        played.sessions.map { session in
            "day \(session.day): \(session.workout.wasReturn ? "Return" : "ordinary"), "
                + "Programmer \(session.triggers.contains(.return) ? "return trigger" : "no return trigger"), "
                + "score \(score(played, onDay: session.day))"
        }
    }

    /// A steady rhythm of 24 to 56 days is the user's own rhythm: no session is a Return at any level, and
    /// the Programmer, reading the same history, agrees once three sessions show the rhythm.
    func testASteadyRhythmSlowerThanTheWindowIsNeverAReturn() async throws {
        var transcript = ["Steady rhythms, \(Self.minutes) min, weekly goal 3, one year"]
        for gap in Self.rareRhythms {
            for level in FitnessLevel.allCases {
                let played = try await play(level: level, onDays: Self.every(gap))
                let returns = played.sessions.filter(\.workout.wasReturn).map(\.day)
                XCTAssertEqual(returns, [], "every \(gap) days, \(level): Returns on days \(returns)")
                let triggered = played.sessions.dropFirst(3).filter { $0.triggers.contains(.return) }.map(\.day)
                XCTAssertEqual(triggered, [], "every \(gap) days, \(level): return trigger on days \(triggered)")
                transcript.append("\nevery \(gap) days, \(level.rawValue)")
                transcript += describe(played)
            }
        }
        try EvidenceOutput.write(transcript.joined(separator: "\n") + "\n", named: "steady.txt", for: EvidenceOutput.Story.rareRhythm)
    }

    /// Training every 28 days is scored for what it is, not as a Return week: 17 on a session day with a
    /// weekly goal of 2 and 11 with a goal of 3, in the second half of the year.
    func testEveryFourWeeksScoresAsItIs() async throws {
        var transcript = ["Every 28 days, intermediate, \(Self.minutes) min: score on each session day"]
        for (goal, expected) in [(2, 17), (3, 11)] {
            let played = try await play(level: .intermediate, weeklyGoal: goal, onDays: Self.every(28))
            let late = played.sessions.filter { $0.day >= 26 * 7 }
            XCTAssertFalse(late.isEmpty)
            for session in late {
                XCTAssertEqual(score(played, onDay: session.day), expected, "weekly goal \(goal), day \(session.day)")
            }
            transcript.append("\nweekly goal \(goal)")
            transcript += describe(played)
        }
        try EvidenceOutput.write(transcript.joined(separator: "\n") + "\n", named: "every-28-days.txt", for: EvidenceOutput.Story.rareRhythm)
    }

    /// A break from a faster rhythm is still a Return, even once the sessions before it have left the window:
    /// three sessions a week for 12 weeks, 9 weeks away, one session back, and another 3 weeks later.
    func testBothSessionsBackFromABreakAreReturns() async throws {
        let back = 21 * 7
        let played = try await play(
            level: .intermediate,
            onDays: Self.threeAWeek(weeks: 0..<12) + [back, back + 21]
        )
        let sessionsBack = played.sessions.filter { $0.day >= back }
        XCTAssertEqual(sessionsBack.map(\.day), [back, back + 21])
        XCTAssertEqual(sessionsBack.map(\.workout.wasReturn), [true, true])
        XCTAssertEqual(sessionsBack.map { $0.triggers.contains(.return) }, [true, true])
        try EvidenceOutput.write(
            (["Three a week for 12 weeks, 9 weeks away, back on day \(back), again 3 weeks later"] + describe(played))
                .joined(separator: "\n") + "\n",
            named: "break-from-three-a-week.txt",
            for: EvidenceOutput.Story.rareRhythm
        )
    }

    /// Someone who slows from three a week to every 28 days is coming back twice - while the faster rhythm
    /// is still in the window - and then keeping their new rhythm.
    func testSlowingToEveryFourWeeksIsTwoReturnsThenOrdinary() async throws {
        let slowFrom = 33 * 7
        let played = try await play(
            level: .intermediate,
            onDays: Self.threeAWeek(weeks: 0..<30) + Self.every(28, from: slowFrom, through: 60 * 7)
        )
        let slow = played.sessions.filter { $0.day >= slowFrom }
        XCTAssertGreaterThan(slow.count, 4)
        XCTAssertEqual(slow.map(\.workout.wasReturn), [true, true] + Array(repeating: false, count: slow.count - 2))
        XCTAssertEqual(
            slow.map { $0.triggers.contains(.return) },
            [true, true] + Array(repeating: false, count: slow.count - 2)
        )
        try EvidenceOutput.write(
            (["Three a week for 30 weeks, then every 28 days from day \(slowFrom)"] + describe(played))
                .joined(separator: "\n") + "\n",
            named: "three-a-week-then-every-28-days.txt",
            for: EvidenceOutput.Story.rareRhythm
        )
    }
}
