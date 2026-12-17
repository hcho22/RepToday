import XCTest
@testable import RepToday

/// Intent (REPT-15, found while planning how steady training earns the Strength Phase): someone who trains
/// once a week does not get a higher Consistency Score than someone who trains twice a week, and climbs
/// their ladders. Each case plays sessions through the production engine and services (`SteadyTraining`),
/// never a hand-written history, so the Return stamps the score reads are the ones the engine wrote. Each
/// case also writes what it read to the `once-a-week` evidence folder (`EvidenceOutput`).
@MainActor
final class OnceAWeekTrainingTests: XCTestCase {
    private static let weeks = 40
    private static let minutes = 15
    private static let mondays: Set<Int> = [0]
    private static let mondaysAndThursdays: Set<Int> = [0, 3]

    /// One playthrough per level and rhythm, shared by the cases that read it.
    private static var playthroughs: [String: SteadyTraining.Playthrough] = [:]

    private func playthrough(level: FitnessLevel, sessionDays: Set<Int>) async throws -> SteadyTraining.Playthrough {
        let key = "\(level.rawValue)-\(sessionDays.sorted())"
        if let played = Self.playthroughs[key] { return played }
        let played = try await SteadyTraining.play(
            user: SteadyTraining.newUser(level: level),
            minutes: Self.minutes,
            days: 0..<(Self.weeks * 7),
            sessionDays: sessionDays
        )
        Self.playthroughs[key] = played
        return played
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

    func testOnceAWeekNeverScoresAboveTwiceAWeek() async throws {
        var transcript = ["Consistency Score on each Monday after its session and on each Sunday, \(Self.minutes) min"]
        for level in FitnessLevel.allCases {
            let once = try await playthrough(level: level, sessionDays: Self.mondays)
            let twice = try await playthrough(level: level, sessionDays: Self.mondaysAndThursdays)
            let higher = (0..<(Self.weeks * 7)).compactMap { day -> String? in
                let (onceScore, twiceScore) = (score(once, onDay: day), score(twice, onDay: day))
                return onceScore > twiceScore ? "day \(day): \(onceScore) against \(twiceScore)" : nil
            }
            XCTAssertTrue(
                higher.isEmpty,
                "\(level): once a week scores above twice a week on \(higher.count) days, first \(higher.first ?? "")"
            )

            transcript.append("\n\(level.rawValue): week, once a week Monday/Sunday, twice a week Monday/Sunday")
            for week in 0..<Self.weeks {
                let (monday, sunday) = (week * 7, week * 7 + 6)
                transcript.append(
                    "week \(week + 1): \(score(once, onDay: monday))/\(score(once, onDay: sunday)), "
                        + "\(score(twice, onDay: monday))/\(score(twice, onDay: sunday))"
                )
            }
        }
        try EvidenceOutput.write(transcript.joined(separator: "\n") + "\n", named: "scores.txt", for: EvidenceOutput.Story.onceAWeek)
    }

    func testOnceAWeekMovesUpARungOnSomeLadder() async throws {
        var transcript = ["Rungs served once a week on stations that advance a ladder, \(Self.minutes) min, first day each"]
        for level in FitnessLevel.allCases {
            let once = try await playthrough(level: level, sessionDays: Self.mondays)
            var rungs: [String: [(exercise: Exercise, day: Int)]] = [:]
            for session in once.sessions {
                for station in session.workout.blocks.flatMap(\.exercises) where station.role?.advancesProgression == true {
                    let chain = station.exercise.progressionChainId
                    if rungs[chain]?.contains(where: { $0.exercise.id == station.exercise.id }) != true {
                        rungs[chain, default: []].append((station.exercise, session.day))
                    }
                }
            }
            let climbs = rungs.values.filter { served in
                served.dropFirst().contains { $0.exercise.progressionOrder > served[0].exercise.progressionOrder }
            }
            XCTAssertFalse(
                climbs.isEmpty,
                "\(level) trained once a week for \(Self.weeks) weeks and never moved up a rung on any ladder"
            )

            transcript.append("\n\(level.rawValue)")
            for chain in rungs.keys.sorted() {
                transcript.append("\(chain): " + rungs[chain]!.map { "\($0.exercise.id) (day \($0.day))" }.joined(separator: ", "))
            }
        }
        try EvidenceOutput.write(transcript.joined(separator: "\n") + "\n", named: "rungs.txt", for: EvidenceOutput.Story.onceAWeek)
    }
}
