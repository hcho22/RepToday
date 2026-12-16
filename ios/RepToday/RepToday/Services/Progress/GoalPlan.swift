import Foundation

/// A Premium user's **Goal Plan** (M5, ADR-0029, `CONTEXT.md` "Goal Plan"): the way from the rung they are
/// on to one harder move they picked, with the next checkpoint and an estimated date.
///
/// It only reads. No session, Rotation, climb or phase decision takes a goal as input, so removing the plan
/// changes nothing but this view. Where the user stands comes from `LadderStanding`, which the progression
/// map reads too, and the Strength Phase step from `PhaseEvaluator`, the gate itself, so the plan cannot
/// disagree with either.
///
/// A pure function of its inputs (`asOf` injected, never a wall-clock read).
struct GoalPlan: Equatable {
    let goalId: String
    let goalName: String
    let foundation: StrengthFoundation
    /// From the rung the user is on (or the ladder's first rung, when they have never trained it) to the
    /// goal, with earning the Strength Phase placed before the first rung that needs it.
    let steps: [Step]
    let status: Status

    enum Step: Equatable, Identifiable {
        case rung(LadderRung, isGoal: Bool, isNextCheckpoint: Bool)
        case strengthPhase(PhaseProgress, isNextCheckpoint: Bool)

        var id: String {
            switch self {
            case .rung(let rung, _, _): return rung.id
            case .strengthPhase: return "strength-phase"
            }
        }

        var isNextCheckpoint: Bool {
            switch self {
            case .rung(_, _, let isNext), .strengthPhase(_, let isNext): return isNext
            }
        }
    }

    enum Status: Equatable {
        case climbing(Estimate)
        /// The goal's ladder is left out of sessions by these flagged areas. Empty only for a stored tag
        /// the injury control has no option for.
        case paused([InjuryOption])
        /// The user completed the move as their own rung in the session that ended then.
        case reached(on: Date)
    }

    enum Estimate: Equatable {
        case around(Date)
        /// The goal waits on the Strength Phase, and a flagged area keeps one of its Foundations out of
        /// sessions, so no date can be given until the flag is off.
        case waiting(on: [InjuryOption])
        /// The goal waits on core work, through the Strength Phase or its own ladder, and every recent
        /// session was too short to hold any (`SessionAssembly.shortestCoreSessionMinutes`).
        case waitingOnCoreLength
    }

    /// The plan for the profile's stored goal, or `nil` when there is none, or when the stored id names no
    /// move this build can plan for (an id from a later catalog, or a move since withdrawn).
    ///
    /// `progressionRate` is the Session Policy's pace, which sessions climb the ladders at.
    static func make(
        for user: User,
        logs: [WorkoutLog],
        library: [Exercise],
        progressionRate: Double = AdaptiveOverload.neutralProgressionRate,
        asOf: Date,
        calendar: Calendar
    ) -> GoalPlan? {
        guard let goalId = user.profile.goalExerciseId,
              let goal = library.first(where: { $0.placementIds.contains(goalId) }),
              let line = StrengthFoundation.line(for: goal.movementPattern),
              !MovementAccess.isWithdrawn(goal) else { return nil }

        let ladder = Ladder(
            chainId: goal.progressionChainId, user: user, logs: logs, library: library, progressionRate: progressionRate
        )
        let phaseProgress = PhaseEvaluator.progress(
            logs: logs,
            weeklyGoal: user.consistency.weeklyGoal,
            library: library,
            level: user.profile.fitnessLevel,
            asOf: asOf,
            calendar: calendar
        )

        let status: Status
        if let reachedOn = ladder.firstCompletion(atOrAbove: goal, logs: logs) {
            status = .reached(on: reachedOn)
        } else if !ExercisePoolFilter.isInjurySafe(goal, injuries: user.profile.injuries) {
            status = .paused(flaggedAreas(user.profile.injuries, excludingAnyOf: [goal.movementPattern]))
        } else {
            let pace = Pace(user: user, logs: logs, library: library, asOf: asOf, calendar: calendar)
            status = .climbing(GoalEstimate(
                user: user, logs: logs, library: library, progressionRate: progressionRate, phaseProgress: phaseProgress,
                pace: pace, asOf: asOf, calendar: calendar
            ).estimate(for: goal, on: ladder))
        }

        return GoalPlan(
            goalId: goal.id,
            goalName: goal.displayName,
            foundation: line.foundation,
            steps: steps(to: goal, on: ladder, phaseProgress: phaseProgress),
            status: status
        )
    }

    private static func steps(to goal: Exercise, on ladder: Ladder, phaseProgress: PhaseProgress) -> [Step] {
        let rungs = ladder.rungs(to: goal)
        let next = rungs.first { $0.state == .ahead } ?? rungs.last
        let firstLocked = rungs.first(where: \.isLocked)
        let phaseIsNext = next != nil && next == firstLocked
        return rungs.flatMap { rung -> [Step] in
            let step = Step.rung(rung, isGoal: rung.exerciseId == goal.id, isNextCheckpoint: rung == next && !phaseIsNext)
            return rung == firstLocked ? [.strengthPhase(phaseProgress, isNextCheckpoint: phaseIsNext), step] : [step]
        }
    }

    /// The flagged areas that keep any of `patterns` out of sessions, in the injury control's order.
    static func flaggedAreas(_ injuries: [String], excludingAnyOf patterns: Set<MovementPattern>) -> [InjuryOption] {
        InjuryOption.allCases.filter {
            $0.isFlagged(in: injuries) && !InjuryContraindication.patterns(forInjury: $0.tag).isDisjoint(with: patterns)
        }
    }
}

// MARK: - Choices

/// A move the user may pick as their goal: any rung above the one they are on, on any strength ladder.
struct GoalChoice: Equatable, Identifiable {
    let exerciseId: String
    let displayName: String
    let foundation: StrengthFoundation
    /// Whether the user gets it only with the Strength Phase (`MovementAccess`).
    let needsStrengthPhase: Bool
    /// The flagged areas that keep its ladder out of sessions: choosable, but the plan starts paused.
    let pausedAreas: [InjuryOption]

    var id: String { exerciseId }
}

struct GoalChoices: Equatable {
    /// The hardest move still ahead on each Foundation line, in display order.
    let topMoves: [GoalChoice]
    /// Every other choice, by Foundation, easiest first along each ladder.
    let others: [GoalChoice]

    var isEmpty: Bool { topMoves.isEmpty && others.isEmpty }

    /// `progressionRate` is the Session Policy's pace, as for `GoalPlan.make`: the rung the user is on is the
    /// one their next session serves.
    static func make(
        for user: User,
        logs: [WorkoutLog],
        library: [Exercise],
        progressionRate: Double = AdaptiveOverload.neutralProgressionRate
    ) -> GoalChoices {
        var top: [GoalChoice] = []
        var others: [GoalChoice] = []
        for line in StrengthFoundation.allLines {
            let chains = Dictionary(grouping: library.filter { $0.movementPattern == line.pattern }, by: \.progressionChainId)
            let open = chains.keys.sorted().flatMap { chainId -> [Exercise] in
                Ladder(chainId: chainId, user: user, logs: logs, library: library, progressionRate: progressionRate)
                    .choosable(logs: logs)
            }
            // Only the line's counting ladders can hold its top move, so Pull's is a row.
            let hardest = open.filter(line.counts).max { ($0.difficulty, $0.progressionOrder, $1.id) < ($1.difficulty, $1.progressionOrder, $0.id) }
            for exercise in open {
                let choice = GoalChoice(
                    exerciseId: exercise.id,
                    displayName: exercise.displayName,
                    foundation: line.foundation,
                    needsStrengthPhase: !MovementAccess.isAvailable(exercise, for: user),
                    pausedAreas: GoalPlan.flaggedAreas(user.profile.injuries, excludingAnyOf: [exercise.movementPattern])
                )
                if exercise == hardest { top.append(choice) } else { others.append(choice) }
            }
        }
        return GoalChoices(topMoves: top, others: others)
    }
}

// MARK: - Ladder

/// One progression ladder as this user stands on it.
private struct Ladder {
    let chainId: String
    /// The rungs the app still offers anyone, entry first.
    let exercises: [Exercise]
    let standing: LadderStanding

    init(chainId: String, user: User, logs: [WorkoutLog], library: [Exercise], progressionRate: Double) {
        self.chainId = chainId
        exercises = library
            .filter { $0.progressionChainId == chainId && !MovementAccess.isWithdrawn($0) }
            .sorted { $0.progressionOrder < $1.progressionOrder }
        standing = LadderStanding(
            chain: exercises,
            logs: logs,
            level: user.profile.fitnessLevel,
            phase: user.phase,
            progressionRate: progressionRate
        )
    }

    func rungs(to goal: Exercise) -> [LadderRung] {
        let span = exercises.filter { $0.progressionOrder <= goal.progressionOrder }.map(\.id)
        return standing.rungs.filter { ($0.state != .cleared || $0.exerciseId == goal.id) && span.contains($0.exerciseId) }
    }

    /// When the user first completed `goal`, or a harder rung of its ladder, as their own rung: worked
    /// toward progression, so never a Practice Movement or a skip, and not marked "couldn't finish". A
    /// Custom Workout writes no log at all, so it can never be read here.
    func firstCompletion(atOrAbove goal: Exercise, logs: [WorkoutLog]) -> Date? {
        let ids = Set(exercises.filter { $0.progressionOrder >= goal.progressionOrder }.map(\.id))
        return logs.filter { log in
            log.exercises.contains {
                ids.contains($0.exerciseId) && $0.countsForProgression && $0.wasPerformed && $0.couldNotFinish != true
            }
        }
        .map(\.completedAt)
        .min()
    }

    /// The rungs above the one the user is on that they have not completed. A ladder they have never
    /// trained starts them on its first rung, so that one is not offered.
    func choosable(logs: [WorkoutLog]) -> [Exercise] {
        let start = standing.frontier?.progressionOrder ?? exercises.first?.progressionOrder ?? 0
        return exercises.filter { exercise in
            guard exercise.progressionOrder >= start,
                  firstCompletion(atOrAbove: exercise, logs: logs) == nil else { return false }
            return standing.frontier != nil || exercise.progressionOrder > start
        }
    }
}

// MARK: - Pace

/// How many days one session on a ladder takes this user, kept as a fraction so no rounding creeps into a
/// date before the last step.
private struct Pace {
    struct Rate {
        let days: Int
        let sessions: Int

        func days(for count: Int) -> Int {
            (count * days + sessions - 1) / sessions
        }
    }

    static let windowDays = 28
    /// Fewer sessions than this on the ladder in the window say nothing about a pace.
    static let minimumSessions = 2

    let user: User
    let logs: [WorkoutLog]
    let library: [Exercise]
    let asOf: Date
    let calendar: Calendar

    /// The sessions of the last 28 days.
    var recentLogs: [WorkoutLog] {
        let windowStart = calendar.date(byAdding: .day, value: -Self.windowDays, to: asOf) ?? asOf
        return logs.filter { $0.completedAt > windowStart && $0.completedAt <= asOf }
    }

    /// How often `chainId` was trained in the last 28 days; with too few such sessions, how often it comes
    /// round when the user meets their weekly goal.
    func rate(of chainId: String) -> Rate {
        let ids = Set(library.filter { $0.progressionChainId == chainId }.flatMap(\.placementIds))
        let trained = recentLogs.filter { log in
            log.exercises.contains { ids.contains($0.exerciseId) && $0.countsForProgression && $0.wasPerformed }
        }
        guard trained.count >= Self.minimumSessions else {
            return Rate(days: 7 * sessionsPerTurn(of: chainId), sessions: max(1, user.consistency.weeklyGoal))
        }
        return Rate(days: observedDays, sessions: trained.count)
    }

    /// The 28 days, or the whole weeks since the first session when the user is newer than that: spread over
    /// weeks they were not here for, a new user's first sessions would read as a slower pace.
    private var observedDays: Int {
        let first = logs.map(\.completedAt).filter { $0 <= asOf }.min() ?? asOf
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: first), to: calendar.startOfDay(for: asOf)).day ?? 0
        return min(Self.windowDays, (days / 7 + 1) * 7)
    }

    /// Sessions from one turn on the ladder to the next: the three days of the Rotation, longer for ladders
    /// that take turns on their day (ADR-0027, ADR-0028). The core ladders take turns by Cycle, so each
    /// averages one session in as many as there are core ladders this user trains.
    private func sessionsPerTurn(of chainId: String) -> Int {
        let days = TrainingDay.rotation.count
        if let sharing = [TrainingDay.pullAccessoryLadders, TrainingDay.hingeLadders].first(where: { $0.contains(chainId) }) {
            return days * trainedLadders(sharing, with: chainId)
        }
        if SessionAssembly.coreLadders.contains(chainId) {
            return trainedLadders(SessionAssembly.coreLadders, with: chainId)
        }
        return days
    }

    private func trainedLadders(_ ladders: [String], with chainId: String) -> Int {
        ladders.filter { ladder in
            ladder == chainId || library.contains { $0.progressionChainId == ladder && MovementAccess.isAvailable($0, for: user) }
        }.count
    }
}

// MARK: - Estimate

/// The estimated date (US-GP03): the sessions the engine's own count still asks for (`RepGrammar.climb`), at the user's pace.
private struct GoalEstimate {
    let user: User
    let logs: [WorkoutLog]
    let library: [Exercise]
    let progressionRate: Double
    let phaseProgress: PhaseProgress
    let pace: Pace
    let asOf: Date
    let calendar: Calendar

    private var level: FitnessLevel { user.profile.fitnessLevel }

    func estimate(for goal: Exercise, on ladder: Ladder) -> GoalPlan.Estimate {
        let rate = pace.rate(of: ladder.chainId)
        let (open, locked) = sessions(to: goal, on: ladder)
        if SessionAssembly.coreLadders.contains(ladder.chainId), recentSessionsHoldNoCore { return .waitingOnCoreLength }
        var days = rate.days(for: open + locked)
        if locked > 0 {
            // The open rungs and the phase are climbed side by side; the locked rungs only start after both.
            let blocking = blockedPhaseAreas
            guard blocking.isEmpty else { return .waiting(on: blocking) }
            if unclearedLines.contains(where: { $0.foundation == .core }), recentSessionsHoldNoCore { return .waitingOnCoreLength }
            let phase = daysToStrengthPhase
            if phase > rate.days(for: open) { days = phase + rate.days(for: locked) }
        }
        let today = calendar.startOfDay(for: asOf)
        return .around(calendar.date(byAdding: .day, value: days, to: today) ?? today)
    }

    /// The sessions left on the ladder before the goal is completed once, split at the first rung that needs
    /// the Strength Phase.
    private func sessions(to goal: Exercise, on ladder: Ladder) -> (open: Int, locked: Int) {
        let served = servedRung(on: ladder.exercises)
        let servedOrder = served?.progressionOrder ?? -1
        var open = 0
        var locked = 0
        if let served, served.progressionOrder < goal.progressionOrder { open = sessionsToClear(served) }
        for rung in ladder.exercises where rung.progressionOrder > servedOrder && rung.progressionOrder <= goal.progressionOrder {
            let needed = rung.id == goal.id
                ? 1
                : RepGrammar.climb(on: rung, in: [], level: level, progressionRate: progressionRate).sessionsLeft
            if isOpen(rung) { open += needed } else { locked += needed }
        }
        // Already served the goal (or, for a move marked "couldn't finish", back on it): one session does it.
        if servedOrder >= goal.progressionOrder { open = 1 }
        return (open, locked)
    }

    private func isOpen(_ exercise: Exercise) -> Bool { MovementAccess.isAvailable(exercise, for: user) }

    /// The rung of a ladder the user's next session on it serves.
    private func servedRung(on ladder: [Exercise]) -> Exercise? {
        ProgressionChainSelection.selectInChain(
            ladder,
            eligibleIds: Set(ladder.filter(isOpen).map(\.id)),
            recentLogs: logs,
            level: level,
            progressionRate: progressionRate
        )?.exercise
    }

    /// Sessions until the user clears the rung they are served.
    private func sessionsToClear(_ exercise: Exercise) -> Int {
        RepGrammar.climb(
            on: exercise,
            in: logs,
            level: level,
            progressionRate: progressionRate,
            since: ProgressionChainSelection.stepDownDate(onto: exercise, library: library, recentLogs: logs, level: level)
        ).sessionsLeft
    }

    /// Whether the user trained in the pace's window and every session there was too short for a Core
    /// Sprinkle, so core work has no pace a date could be built on.
    private var recentSessionsHoldNoCore: Bool {
        let recent = pace.recentLogs.filter { !$0.isRecovery }
        return !recent.isEmpty && recent.allSatisfy {
            SessionAssembly.coreSprinkleCount(forRequestedMinutes: $0.requestedMinutes) == 0
        }
    }

    // MARK: The Strength Phase

    private var unclearedLines: [FoundationLine] {
        phaseProgress.foundations.flatMap(\.lines).filter { !$0.isCleared }.map(\.line)
    }

    private var blockedPhaseAreas: [InjuryOption] {
        GoalPlan.flaggedAreas(user.profile.injuries, excludingAnyOf: Set(unclearedLines.map(\.pattern)))
    }

    /// Days until both of the phase's signals can hold: the uncleared Foundation line that takes longest, and
    /// the consistency signal.
    private var daysToStrengthPhase: Int {
        let competence = unclearedLines.map { line in
            // The gate reads a line over every log at the neutral pace, whatever the ladder's own pace is.
            Dictionary(grouping: line.countingExercises(in: library), by: \.progressionChainId)
                .compactMap { chainId, rungs in
                    servedRung(on: rungs).map { rung in
                        pace.rate(of: chainId).days(for: RepGrammar.climb(on: rung, in: logs, level: level).sessionsLeft)
                    }
                }
                .min() ?? 0
        }.max() ?? 0
        return max(competence, daysToSteadyPractice)
    }

    /// Days until the consistency signal holds if the user meets their weekly goal from this week on, asked
    /// of the gate itself at the end of each week. Eight full weeks always satisfy it.
    private var daysToSteadyPractice: Int {
        guard !phaseProgress.hasSustainedConsistency else { return 0 }
        let today = calendar.startOfDay(for: asOf)
        let goal = max(1, user.consistency.weeklyGoal)
        var simulated = logs
        var days = 0
        for week in 0..<phaseProgress.requiredWeeks {
            let start = ConsistencyScore.startOfWeek(calendar.date(byAdding: .weekOfYear, value: week, to: asOf) ?? asOf, calendar)
            let lastDay = calendar.date(byAdding: .day, value: 6, to: start) ?? asOf
            let done = simulated.filter { !$0.isRecovery && calendar.isDate($0.completedAt, equalTo: lastDay, toGranularity: .weekOfYear) }.count
            simulated += (0..<max(0, goal - done)).map { _ in
                WorkoutLog(
                    id: UUID(), workoutId: UUID(), completedAt: lastDay, requestedMinutes: 0, durationMinutes: 0,
                    shape: .blend, focusPillar: nil, perceivedDifficulty: nil, exercises: []
                )
            }
            days = calendar.dateComponents([.day], from: today, to: lastDay).day ?? days
            let progress = PhaseEvaluator.progress(
                logs: simulated, weeklyGoal: goal, library: [], level: level, asOf: lastDay, calendar: calendar
            )
            if progress.hasSustainedConsistency { break }
        }
        return days
    }
}

// MARK: - Storage

enum GoalSaveError: Error, Equatable {
    case noUser
}

extension UserServiceProtocol {
    /// The one write of the goal: set with a catalog id, removed with `nil`. Re-reads the stored user and
    /// changes only the goal, as `saveTrainerChoice(_:)` does and for the same reason.
    ///
    /// - Returns: the user as saved.
    @discardableResult
    func saveGoal(_ exerciseId: String?) async throws -> User {
        guard var user = try await currentUser() else { throw GoalSaveError.noUser }
        user.profile.goalExerciseId = exerciseId
        try await save(user)
        return user
    }
}
