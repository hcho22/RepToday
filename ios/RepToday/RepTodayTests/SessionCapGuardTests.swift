import XCTest
@testable import RepToday

/// The 30-minute cap's standing guard (US-SC04, ADR-0027): across every length 5-30, level, Training Day,
/// Focus Area set and generation regime (steady state, cold start, a Return), an assembled session has at
/// most 3 main or Practice stations and at most 1 Core Sprinkle (2 with Abs), pauses 15 seconds between
/// stations, rests at most 60 seconds after a round - and never plans past the length picked except by the
/// floor of the day's ladders and its shortest warm-up stretch (ADR-0034, ADR-0035), and then on these
/// histories by at most 90 seconds. Steady training takes a 5- or 10-minute session further, up to the
/// 2 minutes ADR-0035 allows (`SteadyTrainingTests`).
///
/// The bounds are literals on purpose, so moving a constant cannot quietly loosen the guard.
final class SessionCapGuardTests: XCTestCase {

    private var library: [Exercise] = []

    override func setUp() async throws {
        library = try await MockExerciseService().exercises()
    }

    private enum Regime: String, CaseIterable {
        case steady
        case coldStart
        case returning
    }

    /// Each area alone, none, and every area at once.
    private let focusSets: [[FocusArea]] = [[]] + FocusArea.allCases.map { [$0] } + [FocusArea.allCases]

    /// A short history of all three days, recent for the steady state and three weeks old for a Return.
    private func logs(for regime: Regime) -> [WorkoutLog] {
        let start: Int
        switch regime {
        case .coldStart: return []
        case .steady: start = 6
        case .returning: start = 30
        }
        return [
            TrainingDayFixtures.log([
                TrainingDayFixtures.station("push_standard", pattern: .push, earned: 20),
                TrainingDayFixtures.station("push_pike", pattern: .push, earned: 15),
            ], completedAt: TrainingDayFixtures.date(daysAgo: start)),
            TrainingDayFixtures.log([
                TrainingDayFixtures.station("pull_floor_row", pattern: .pull, earned: 15),
            ], completedAt: TrainingDayFixtures.date(daysAgo: start - 2)),
            TrainingDayFixtures.log([
                TrainingDayFixtures.station("squat_bodyweight", pattern: .squat, earned: 20),
                TrainingDayFixtures.station("lunge_reverse", pattern: .squat, earned: 15),
                TrainingDayFixtures.station("hinge_glute_bridge", pattern: .hinge, earned: 20),
            ], completedAt: TrainingDayFixtures.date(daysAgo: start - 4)),
        ]
    }

    func testNoSessionExceedsTheCapsShapeOrRunsPastTheLengthPicked() {
        var checked = 0
        var overWithNothingLeft = 0
        for regime in Regime.allCases {
            let history = logs(for: regime)
            for focusAreas in focusSets {
                for level in FitnessLevel.allCases {
                    var user = TrainingDayFixtures.user(level: level, focusAreas: focusAreas)
                    if regime == .coldStart { user.coldStart = User.ColdStart(sessionsLogged: 0, active: true) }
                    let policy = regime == .coldStart ? SessionPolicy.seeded(forFitnessLevel: level) : .default
                    for day in TrainingDay.rotation {
                        for minutes in [5, 10, 15, 20, 30] {
                            let workout = SessionAssembly.assemble(
                                requestedMinutes: minutes, user: user, library: library, recentLogs: history,
                                sessionPolicy: policy, trainingDay: day,
                                asOf: TrainingDayFixtures.asOf, calendar: TrainingDayFixtures.calendar
                            )
                            let label = "\(regime) \(focusAreas.map(\.rawValue)) \(level) \(day) \(minutes) min"
                            let circuits = workout.blocks.filter { SessionAssembly.isCircuit($0.category) }
                            XCTAssertLessThanOrEqual(circuits.count, 1, label)
                            let stations = circuits.flatMap(\.exercises)
                            let mains = stations.filter { $0.role == .main || $0.role == .practice }
                            let core = stations.filter { $0.role == .core }
                            XCTAssertLessThanOrEqual(mains.count, 3, "\(label): main and Practice stations")
                            XCTAssertLessThanOrEqual(core.count, focusAreas.contains(.abs) ? 2 : 1, "\(label): Core Sprinkles")
                            for block in circuits {
                                XCTAssertEqual(block.transitionSeconds, 15, "\(label): the pause between stations")
                                XCTAssertLessThanOrEqual(block.exercises.map(\.restSeconds).max() ?? 0, 60, "\(label): the round rest")
                            }
                            let over = SessionAssembly.plannedSeconds(of: workout) - minutes * 60
                            if over > 0 {
                                var plan = SessionAssembly.planSession(
                                    requestedMinutes: minutes, user: user, library: library, recentLogs: history,
                                    sessionPolicy: policy, trainingDay: day,
                                    asOf: TrainingDayFixtures.asOf, calendar: TrainingDayFixtures.calendar
                                )
                                SessionAssembly.fit(&plan, targetSeconds: minutes * 60)
                                XCTAssertTrue(
                                    SessionAssembly.hasNothingLeftToGiveUp(plan, targetSeconds: minutes * 60),
                                    "\(label): plans \(over)s past the length picked with something left to cut or give up"
                                )
                                XCTAssertFalse(mains.contains { $0.role == .practice }, "\(label): over with a Practice Movement")
                                XCTAssertLessThanOrEqual(core.count, minutes <= 10 ? 0 : 1, "\(label): over with the Abs extra")
                                XCTAssertFalse(workout.blocks.contains { $0.category == .cooldown }, "\(label): over with a cooldown")
                                XCTAssertLessThanOrEqual(
                                    workout.blocks.first { $0.category == .warmup }?.exercises.count ?? 0, 1,
                                    "\(label): over with a second warm-up stretch"
                                )
                                XCTAssertLessThanOrEqual(over, 90, "\(label): plans \(over)s past the length picked")
                                overWithNothingLeft += 1
                            }
                            checked += 1
                        }
                    }
                }
            }
        }
        XCTAssertEqual(checked, Regime.allCases.count * focusSets.count * FitnessLevel.allCases.count * 3 * 5)
        print("SESSION CAP GUARD: \(checked) sessions, \(overWithNothingLeft) over the length with nothing left to give up")
    }

    /// A request past the cap is built at 30 minutes and fits inside it.
    func testARequestPastTheCapIsBuiltAtThirtyMinutes() {
        for minutes in [31, 45, 60] {
            for day in TrainingDay.rotation {
                let workout = SessionAssembly.assemble(
                    requestedMinutes: minutes, user: TrainingDayFixtures.user(), library: library, recentLogs: [],
                    trainingDay: day, asOf: TrainingDayFixtures.asOf, calendar: TrainingDayFixtures.calendar
                )
                XCTAssertEqual(workout.requestedMinutes, 30, "\(day) \(minutes)")
                XCTAssertLessThanOrEqual(SessionAssembly.plannedSeconds(of: workout), 30 * 60, "\(day) \(minutes)")
            }
        }
    }
}
