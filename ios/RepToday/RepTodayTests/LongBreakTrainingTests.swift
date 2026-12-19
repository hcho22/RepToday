import XCTest
@testable import RepToday

/// Intent (ADR-0036, amended 2026-12-18; a defect): the first session after more than 70 days away is a
/// Return, as after any shorter break from the user's rhythm - eased, offering no Practice Movement, and its
/// empty weeks taking no place in the score (ADR-0038) - and that Return earns no Strength Phase the same
/// rhythm without the break cannot earn. Before the fix the engine measured the time since the last session
/// only inside its 70-day window, so a last session older than that read as no session at all. Each case
/// plays sessions through the production engine and services (`SteadyTraining`), so the Return stamps the
/// score and the phase read are the ones the engine wrote, and writes what it read to the `long-break`
/// evidence folder (`EvidenceOutput`).
@MainActor
final class LongBreakTrainingTests: XCTestCase {
    /// Long enough for a Push or Pull Day to carry a Practice Movement, which a Return never offers.
    private static let minutes = 20
    /// Twelve weeks away: the last session before the break is 87 days or more before the first one back,
    /// well past the engine's 70-day window (`ReadyViewModel.recentLogLookbackDays`).
    private static let weeksAway = 12

    /// Monday, Wednesday and Friday of each of `weeks`.
    private static func threeAWeek(weeks: Range<Int>) -> [Int] {
        weeks.flatMap { week in [0, 2, 4].map { week * 7 + $0 } }
    }

    /// The Monday of each of `weeks`.
    private static func mondays(weeks: Range<Int>) -> [Int] {
        weeks.map { $0 * 7 }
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

    /// The Strength-Phase progress the gate reads on `day`, after that day's session.
    private func phaseProgress(_ played: SteadyTraining.Playthrough, onDay day: Int) async throws -> PhaseProgress {
        let asOf = SteadyTraining.date(day: day)
        return PhaseEvaluator.progress(
            logs: played.logs.filter { $0.completedAt <= asOf },
            weeklyGoal: played.user.consistency.weeklyGoal,
            library: try await MockExerciseService().exercises(),
            level: played.user.profile.fitnessLevel,
            asOf: asOf,
            calendar: SteadyTraining.calendar
        )
    }

    private func describe(_ session: SteadyTraining.Session, in played: SteadyTraining.Playthrough) -> String {
        let stations = session.workout.blocks.flatMap(\.exercises)
        let practice = stations.filter { $0.role == .practice }.map(\.exercise.id)
        let hardest = stations.map(\.exercise.difficulty).max() ?? 0
        return "day \(session.day) (\(session.workout.trainingDay?.rawValue ?? "no group")): "
            + "\(session.workout.wasReturn ? "Return" : "ordinary"), "
            + "Programmer \(session.triggers.contains(.return) ? "return trigger" : "no return trigger"), "
            + "hardest difficulty \(hardest), "
            + "Practice \(practice.isEmpty ? "none" : practice.joined(separator: ", ")), "
            + "score \(score(played, onDay: session.day)), phase \(session.phase.rawValue)"
    }

    /// Three sessions a week for 12 weeks, with a Saturday added to the last, 12 weeks away, then three a week
    /// again: the first session back, a Pull Day, is a Return to the engine and the Programmer, served under the
    /// Return's difficulty cap with no Practice Movement (every ordinary Pull Day after it has one), scored as a
    /// comeback rather than as one session after twelve empty weeks, and the sessions after it are ordinary.
    func testTheFirstSessionAfterTwelveWeeksAwayIsAReturn() async throws {
        var transcript = [
            "Three a week for 12 weeks and a Saturday in the last, \(Self.weeksAway) weeks away, then three a week, \(Self.minutes) min",
        ]
        for level in FitnessLevel.allCases {
            let back = (12 + Self.weeksAway) * 7
            let played = try await SteadyTraining.play(
                user: SteadyTraining.newUser(level: level),
                minutes: Self.minutes,
                onDays: Self.threeAWeek(weeks: 0..<12) + [11 * 7 + 5]
                    + Self.threeAWeek(weeks: (12 + Self.weeksAway)..<(16 + Self.weeksAway))
            )
            let before = try XCTUnwrap(played.sessions.last { $0.day < back })
            let sessionsBack = played.sessions.filter { $0.day >= back }
            let first = try XCTUnwrap(sessionsBack.first)
            XCTAssertGreaterThan(first.day - before.day, ReadyViewModel.recentLogLookbackDays)

            XCTAssertEqual(sessionsBack.map(\.workout.wasReturn), [true] + Array(repeating: false, count: sessionsBack.count - 1), "\(level)")
            XCTAssertTrue(first.triggers.contains(.return), "\(level): the Programmer reads the same Return")
            XCTAssertTrue(sessionsBack.dropFirst().allSatisfy { !$0.triggers.contains(.return) }, "\(level)")
            let stations = first.workout.blocks.flatMap(\.exercises)
            XCTAssertTrue(stations.allSatisfy { $0.exercise.difficulty <= ReturnOverride.returnMaxDifficulty }, "\(level)")
            XCTAssertEqual(first.workout.trainingDay, .pull, "\(level)")
            XCTAssertFalse(stations.contains { $0.role == .practice }, "\(level): a Return offers no Practice Movement")
            let ordinaryPullDays = sessionsBack.dropFirst().filter { $0.workout.trainingDay == .pull }
            XCTAssertFalse(ordinaryPullDays.isEmpty)
            XCTAssertTrue(
                ordinaryPullDays.allSatisfy { $0.workout.blocks.flatMap(\.exercises).contains { $0.role == .practice } },
                "\(level): an ordinary Pull Day offers a Practice Movement"
            )
            XCTAssertEqual(score(played, onDay: first.day), 100, "\(level): the comeback week reads the full weeks before the twelve empty ones")

            transcript.append(
                "\n\(level.rawValue): Strength \(played.strengthDay.map { "on day \($0)" } ?? "never"); "
                    + "last session before the break on day \(before.day)"
            )
            transcript += sessionsBack.map { describe($0, in: played) }
        }
        try EvidenceOutput.write(transcript.joined(separator: "\n") + "\n", named: "three-a-week.txt", for: EvidenceOutput.Story.longBreak)
    }

    /// Once a week cannot earn the Strength Phase: its score holds at 50 with a weekly goal of 2. Mondays for
    /// 30 weeks clear the foundations, and after 12 weeks away the first Monday back is a Return, which still
    /// leaves the user in the Discipline Phase, since the score reads the weeks before the break (ADR-0038).
    func testAReturnAfterTwelveWeeksAwayEarnsNoStrengthPhaseOnceAWeekCannot() async throws {
        var transcript = ["Mondays for 30 weeks, \(Self.weeksAway) weeks away, then Mondays, \(Self.minutes) min"]
        for level in FitnessLevel.allCases {
            let back = (30 + Self.weeksAway) * 7
            let played = try await SteadyTraining.play(
                user: SteadyTraining.newUser(level: level),
                minutes: Self.minutes,
                onDays: Self.mondays(weeks: 0..<30) + Self.mondays(weeks: (30 + Self.weeksAway)..<(34 + Self.weeksAway))
            )
            let first = try XCTUnwrap(played.sessions.first { $0.day >= back })
            let progress = try await phaseProgress(played, onDay: first.day)

            XCTAssertTrue(first.workout.wasReturn, "\(level)")
            XCTAssertNil(played.strengthDay, "\(level): earned the Strength Phase on day \(played.strengthDay ?? -1)")

            transcript.append(
                "\n\(level.rawValue): Strength \(played.strengthDay.map { "on day \($0)" } ?? "never"); "
                    + "on day \(first.day) foundations \(progress.clearedFoundationCount) of \(progress.foundationCount), "
                    + "active weeks \(progress.activeWeeks), score \(progress.shownScore)"
            )
            transcript += played.sessions.filter { $0.day >= back - 21 }.map { describe($0, in: played) }
        }
        try EvidenceOutput.write(transcript.joined(separator: "\n") + "\n", named: "once-a-week.txt", for: EvidenceOutput.Story.longBreak)
    }
}
