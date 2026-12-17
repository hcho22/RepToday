import Foundation
@testable import RepToday

/// Plays sessions the way the app does, through the production services: on each training day the Today
/// screen reads the policy and plans the day, the engine builds the session, the Programmer re-programs on
/// open, the user finishes every set and rates the session "just right", and the completion service records
/// it and any phase it earned. The clock is injected, so a year of training runs in seconds.
enum SteadyTraining {
    static let calendar = TrainingDayFixtures.calendar

    /// Monday 14 December 2026, 6 PM UTC: day 0 of every playthrough.
    static let start = calendar.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 18))!

    /// Monday, Wednesday and Friday.
    static let sessionDays: Set<Int> = [0, 2, 4]

    static func date(day: Int) -> Date {
        calendar.date(byAdding: .day, value: day, to: start)!
    }

    static func day(of date: Date) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: start), to: calendar.startOfDay(for: date)).day!
    }

    struct Session {
        let day: Int
        let workout: Workout
        /// The re-program triggers the Programmer found due when the day opened.
        let triggers: [ReprogramTrigger.Kind]
        /// The persisted phase once the session was recorded.
        let phase: Phase
    }

    struct Playthrough {
        var sessions: [Session] = []
        var logs: [WorkoutLog] = []
        var user: User
        /// The day the persisted phase first read Strength.
        var strengthDay: Int?

        /// The first day `exerciseId` was served on a station that advances its ladder.
        func firstDay(serving exerciseId: String) -> Int? {
            sessions.first { session in
                session.workout.blocks.flatMap(\.exercises).contains {
                    $0.exercise.id == exerciseId && $0.role?.advancesProgression == true
                }
            }?.day
        }
    }

    private final class Clock {
        var now: Date
        init(_ now: Date) { self.now = now }
    }

    /// A fresh user at `level`, onboarded on day 0.
    static func newUser(level: FitnessLevel) -> User {
        TrainingDayFixtures.user(level: level, asOf: start)
    }

    /// Plays every day in `days` whose weekday (`day % 7`, 0 for Monday) is in `sessionDays`, at `minutes`.
    /// `logs` and `policy` carry an existing history; with no policy the user is onboarded first, which
    /// seeds one.
    @MainActor
    static func play(
        user: User,
        minutes: Int,
        days: Range<Int>,
        sessionDays: Set<Int> = SteadyTraining.sessionDays,
        logs: [WorkoutLog] = [],
        policy: SessionPolicy? = nil
    ) async throws -> Playthrough {
        try await play(
            user: user,
            minutes: minutes,
            onDays: days.filter { sessionDays.contains($0 % 7) },
            logs: logs,
            policy: policy
        )
    }

    /// Plays a session on each of `onDays`, in order, at `minutes`.
    @MainActor
    static func play(
        user: User,
        minutes: Int,
        onDays: [Int],
        logs: [WorkoutLog] = [],
        policy: SessionPolicy? = nil
    ) async throws -> Playthrough {
        let exerciseService = try MockExerciseService()
        let userService = MockUserService(user: user)
        let logService = MockWorkoutLogService(logs: logs)
        let store = InMemorySessionPolicyStore()
        let policyService = DeterministicSessionPolicyService(
            store: store, exerciseService: exerciseService, userService: userService
        )
        if let policy {
            try await store.save(policy, for: user.id)
        } else {
            _ = try await policyService.seedInitialPolicy(for: user)
        }
        let clock = Clock(date(day: onDays.first ?? 0))
        let engine = OnDeviceWorkoutEngine(exerciseService: exerciseService, now: { clock.now })
        let defaultsSuite = "SteadyTraining.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: defaultsSuite)!
        defer { defaults.removePersistentDomain(forName: defaultsSuite) }
        let completion = SessionCompletionService(
            workoutLogService: logService,
            userService: userService,
            consistencyService: ConsistencyScoreService(now: { clock.now }, calendar: calendar),
            phaseService: PhaseEvaluatorService(exerciseService: exerciseService, now: { clock.now }, calendar: calendar),
            policyStore: store,
            userDefaults: defaults
        )

        var playthrough = Playthrough(user: user)
        for day in onDays {
            clock.now = date(day: day)
            let user = try await userService.currentUser()!
            let history = try await logService.workoutLogs(from: nil, to: nil)
            let windowStart = calendar.date(byAdding: .day, value: -ReadyViewModel.recentLogLookbackDays, to: clock.now)!
            let window = history.filter { $0.completedAt >= windowStart }

            let policy = try await policyService.currentPolicy(for: user)
            let plan = try await engine.trainingPlan(
                user: user, recentLogs: window, history: history, activities: [], asOf: clock.now
            )
            let workout = try await engine.generateWorkout(
                requestedMinutes: minutes,
                user: user,
                recentLogs: window,
                history: history,
                activities: [],
                sessionPolicy: policy,
                variation: .none,
                trainingDay: plan.trainingDay
            )
            let triggers = try await policyService.dueTriggers(
                user: user, recentLogs: window, history: history, asOf: clock.now
            )
            if let trigger = triggers.first {
                _ = try await policyService.reprogram(user: user, recentLogs: window, trigger: trigger)
            }

            let log = finished(workout, minutes: minutes, at: clock.now)
            try await completion.recordCompletedSession(log, user: user, recentLogs: window)
            try await completion.recordPerceivedDifficulty(.justRight, forLog: log)
            try await completion.recordEarnedPhase()

            let after = try await userService.currentUser()!
            playthrough.sessions.append(
                Session(day: day, workout: workout, triggers: triggers.map(\.kind), phase: after.phase)
            )
            if after.phase == .strength, playthrough.strengthDay == nil { playthrough.strengthDay = day }
        }
        playthrough.logs = try await logService.workoutLogs(from: nil, to: nil)
        playthrough.user = try await userService.currentUser()!
        return playthrough
    }

    /// The log the player writes when every set of `workout` is done, before the rating is given.
    static func finished(_ workout: Workout, minutes: Int, at date: Date) -> WorkoutLog {
        WorkoutLog(
            id: UUID(),
            workoutId: workout.id,
            completedAt: date,
            requestedMinutes: minutes,
            durationMinutes: min(minutes, max(1, (SessionAssembly.plannedSeconds(of: workout) + 30) / 60)),
            wasReturn: workout.wasReturn,
            shape: workout.shape,
            focusPillar: workout.focusPillar,
            perceivedDifficulty: nil,
            exercises: workout.blocks.flatMap(\.exercises).map { station in
                LoggedExercise(
                    id: UUID(),
                    exerciseId: station.exercise.id,
                    pillar: station.exercise.pillar,
                    movementPattern: station.exercise.movementPattern,
                    completedSets: Array(
                        repeating: CompletedSet(reps: station.reps, durationSeconds: station.durationSeconds),
                        count: station.sets
                    ),
                    skipped: false,
                    role: station.role,
                    earnedReps: station.earnedReps,
                    earnedDurationSeconds: station.earnedDurationSeconds
                )
            }
        )
    }
}

/// A user who trained under the earlier clearing rule: the sessions the app wrote for them, and where their
/// account stood when the rule changed. Read from `SessionsUnderTheEarlierClearingRule.json`, written by the
/// earlier engine playing the same schedule (three sessions a week, every set finished, rated just right)
/// for 120 days.
struct EarlierRuleHistory {
    let level: FitnessLevel
    let minutes: Int
    let user: User
    let policy: SessionPolicy
    let logs: [WorkoutLog]

    /// The day of the last session under the earlier rule.
    var lastDay: Int { SteadyTraining.day(of: logs.last!.completedAt) }

    private struct File: Decodable {
        let players: [Player]
    }

    private struct Player: Decodable {
        let level: FitnessLevel
        let minutes: Int
        let user: User
        let policy: SessionPolicy
        let sessions: [Session]
    }

    private struct Session: Decodable {
        let day: Int
        let shape: SessionShape
        /// `[exercise id, role or "", value per set, Earned Reps or 0, sets]`.
        let stations: [[Station]]
    }

    private enum Station: Decodable {
        case text(String)
        case number(Int)

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let number = try? container.decode(Int.self) {
                self = .number(number)
            } else {
                self = .text(try container.decode(String.self))
            }
        }

        var text: String {
            if case let .text(value) = self { return value }
            preconditionFailure("expected text, found \(self)")
        }

        var number: Int {
            if case let .number(value) = self { return value }
            preconditionFailure("expected a number, found \(self)")
        }
    }

    static func all(library: [Exercise]) throws -> [EarlierRuleHistory] {
        final class Anchor {}
        let url = try unwrap(
            Bundle(for: Anchor.self).url(forResource: "SessionsUnderTheEarlierClearingRule", withExtension: "json")
        )
        let file = try JSONDecoder().decode(File.self, from: Data(contentsOf: url))
        let byId = Dictionary(uniqueKeysWithValues: library.map { ($0.id, $0) })
        return file.players.map { player in
            EarlierRuleHistory(
                level: player.level,
                minutes: player.minutes,
                user: player.user,
                policy: player.policy,
                logs: player.sessions.map { session in
                    WorkoutLog(
                        id: UUID(),
                        workoutId: UUID(),
                        completedAt: SteadyTraining.date(day: session.day),
                        requestedMinutes: player.minutes,
                        durationMinutes: player.minutes,
                        shape: session.shape,
                        focusPillar: nil,
                        perceivedDifficulty: .justRight,
                        exercises: session.stations.map { fields in
                            let exercise = byId[fields[0].text]!
                            let role = fields[1].text.isEmpty ? nil : StationRole(rawValue: fields[1].text)!
                            let value = fields[2].number
                            let earned = fields[3].number == 0 ? nil : fields[3].number
                            return LoggedExercise(
                                id: UUID(),
                                exerciseId: exercise.id,
                                pillar: exercise.pillar,
                                movementPattern: exercise.movementPattern,
                                completedSets: Array(
                                    repeating: exercise.isHold
                                        ? CompletedSet(reps: nil, durationSeconds: value)
                                        : CompletedSet(reps: value, durationSeconds: nil),
                                    count: fields[4].number
                                ),
                                skipped: false,
                                role: role,
                                earnedReps: exercise.isHold ? nil : earned,
                                earnedDurationSeconds: exercise.isHold ? earned : nil
                            )
                        }
                    )
                }
            )
        }
    }

    private struct MissingFixture: Error {}

    private static func unwrap(_ url: URL?) throws -> URL {
        guard let url else { throw MissingFixture() }
        return url
    }
}
