import Foundation
import XCTest
@testable import RepToday

/// Histories for the Goal Plan suites (M5), on the Training Day fixtures' fixed UTC clock
/// (`TrainingDayFixtures.asOf`, Tuesday 10 November 2026, noon).
enum GoalPlanFixtures {
    static let calendar = TrainingDayFixtures.calendar
    static let asOf = TrainingDayFixtures.asOf

    static func library() async throws -> [Exercise] { try await MockExerciseService().exercises() }

    static func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    /// One session whose only progression station is `id` at its Earned Reps, four clean sets.
    static func worked(
        _ id: String, _ pattern: MovementPattern, at value: Int, daysAgo: Int,
        isHold: Bool = false, role: StationRole? = .main, skipped: Bool = false, couldNotFinish: Bool? = nil
    ) -> WorkoutLog {
        TrainingDayFixtures.log(
            [TrainingDayFixtures.station(id, pattern: pattern, role: role, value: value, earned: value,
                                         isHold: isHold, skipped: skipped, couldNotFinish: couldNotFinish)],
            completedAt: TrainingDayFixtures.date(daysAgo: daysAgo)
        )
    }

    /// Five weeks of an intermediate user's three sessions a week: the horizontal push ladder climbed from
    /// Standard Push-Up to 30 clean Wide Push-Ups yesterday, rows on a Pull Day, a wall sit climbing to 40
    /// seconds and bridges on a Legs Day, and a plank each session. It leaves one Foundation line, the squat
    /// side of Legs, still to clear.
    static func climber() -> [WorkoutLog] {
        func session(_ stations: [LoggedExercise], _ daysAgo: Int) -> WorkoutLog {
            TrainingDayFixtures.log(
                stations + [TrainingDayFixtures.station("core_forearm_plank", pattern: .core, role: .core, value: 60, earned: 60, isHold: true)],
                completedAt: TrainingDayFixtures.date(daysAgo: daysAgo), requestedMinutes: 20
            )
        }
        func station(_ id: String, _ pattern: MovementPattern, _ value: Int) -> LoggedExercise {
            TrainingDayFixtures.station(id, pattern: pattern, value: value, earned: value)
        }
        let push = [("push_standard", 30, 29), ("push_wide", 15, 22), ("push_wide", 20, 15), ("push_wide", 25, 8), ("push_wide", 30, 1)]
        let pull = [(15, 33), (20, 26), (25, 19), (30, 12)]
        let legs = [(20, 15, 31), (25, 20, 24), (30, 25, 17), (35, 30, 10), (40, 30, 3)]
        return push.map { session([station($0.0, .push, $0.1)], $0.2) }
            + pull.map { session([station("pull_wall_scapular_pull", .pull, $0.0)], $0.1) }
            + [session([station("pull_floor_row", .pull, 15)], 5)]
            + legs.map { session([
                TrainingDayFixtures.station("squat_wall_sit", pattern: .squat, value: $0.0, earned: $0.0, isHold: true),
                station("hinge_glute_bridge", .hinge, $0.1),
            ], $0.2) }
    }

    /// An adult of `level`, aged 35, who trains three times a week.
    static func user(
        level: FitnessLevel = .intermediate, phase: Phase = .discipline, injuries: [String] = []
    ) -> User {
        TrainingDayFixtures.user(level: level, phase: phase, injuries: injuries)
    }
}
