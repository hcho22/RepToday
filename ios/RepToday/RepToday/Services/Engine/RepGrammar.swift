import Foundation

/// The one owner of the Training Day set grammar (US-TD03, ADR-0013): how many sets a station runs,
/// which rep and hold numbers exist, how far a short session may go below Earned Reps, what a Practice
/// Movement is prescribed at, and what clears a rung.
///
/// - **Sets.** Every main, Practice and core station runs exactly `setsPerStation` (4) rounds, at every
///   length. Session length moves reps and rest, never sets.
/// - **Steps.** Every rep and hold number is a multiple of `step` (5), ADR-0011's grid.
/// - **Earned range** (decision 14), by kind and level: reps 15-30 for beginner and intermediate and
///   15-50 for advanced; reps per side 5-15; holds 20-60 seconds (advanced to 90), per side the same.
///   Earned Reps live inside it; Padding fills a long session up to its top.
/// - **Short-session floor** (decision 16): a short session may serve below Earned Reps, never below
///   10 reps, 5 reps per side, or a 10-second hold.
/// - **Practice** (decision 9): 4 x 10 reps, 4 x 5 per side, 15-second holds.
/// - **Advancement** (ADR-0033): every finished session on a rung adds a step, whatever number its length
///   cut it to, and the one finished at the top of the range clears the rung (`climb(on:in:level:)`).
/// - **Fixed Target** (ADR-0022): a movement whose catalog entry carries one (`Exercise.fixedTarget`) is
///   served its level's one number. Every question asked of a movement - its range, what it is served at,
///   its Practice value, its advancement bar - treats that number as the whole range, so it never climbs,
///   steps back or pads, and clears only at four clean sets at it in one session. A short session may still
///   cut it toward the short-session floor (the fit cuts it last, ADR-0033), and a Return still eases it
///   (`AdaptiveOverload.held`). Every other movement is unaffected.
///
/// Pure and clock-free like the rest of the engine.
enum RepGrammar {

    /// The rounds every Training Day station runs.
    static let setsPerStation = 4

    /// The grid every rep and hold number sits on.
    static let step = 5

    /// How a movement is counted, which decides its range, floor and Practice value.
    enum Kind: Equatable {
        /// Reps counted across both sides at once.
        case reps
        /// Reps counted per side (`Exercise.isPerSide`).
        case repsPerSide
        /// A timed hold, in seconds (per side when the movement is per side).
        case hold
    }

    static func kind(of exercise: Exercise) -> Kind {
        if exercise.isHold { return .hold }
        return exercise.isPerSide == true ? .repsPerSide : .reps
    }

    /// The range Earned Reps (or hold seconds) live in, and Padding fills up to (decision 14).
    static func earnedRange(for kind: Kind, level: FitnessLevel) -> ClosedRange<Int> {
        switch kind {
        case .reps: return 15...(level == .advanced ? 50 : 30)
        case .repsPerSide: return 5...15
        case .hold: return 20...(level == .advanced ? 90 : 60)
        }
    }

    /// The range `exercise`'s number lives in at `level`: its Fixed Target alone when it has one, else the
    /// earned range for its kind. Every engine caller asks this, never the kind-only form, so a Fixed Target
    /// can neither climb past its number nor be padded above it.
    static func earnedRange(for exercise: Exercise, level: FitnessLevel) -> ClosedRange<Int> {
        if let target = fixedTarget(for: exercise, level: level) { return target...target }
        return earnedRange(for: kind(of: exercise), level: level)
    }

    /// `exercise`'s Fixed Target at `level` (ADR-0022), or `nil` for a movement on Earned Reps.
    static func fixedTarget(for exercise: Exercise, level: FitnessLevel) -> Int? {
        exercise.fixedTarget?.value(for: level)
    }

    /// The lowest a short session may serve (decision 16), below the bottom of the earned range.
    static func shortSessionFloor(for kind: Kind) -> Int {
        switch kind {
        case .reps: return 10
        case .repsPerSide: return 5
        case .hold: return 10
        }
    }

    /// What a Practice Movement - the next harder rung - is prescribed at (decision 9).
    static func practiceValue(for kind: Kind) -> Int {
        switch kind {
        case .reps: return 10
        case .repsPerSide: return 5
        case .hold: return 15
        }
    }

    /// What `exercise` is prescribed at as a Practice Movement: its level's Fixed Target when it has one, so
    /// the preview matches what the rung will ask (ADR-0022), else the Practice value for its kind.
    static func practiceValue(for exercise: Exercise, level: FitnessLevel) -> Int {
        fixedTarget(for: exercise, level: level) ?? practiceValue(for: kind(of: exercise))
    }

    /// `value` floored onto the grid.
    static func floored(_ value: Int) -> Int {
        (max(0, value) / step) * step
    }

    /// `earned` as it is served: floored onto the grid and held inside the earned range. Earned Reps
    /// are stored as the engine computed them; a number logged before the grid (13) serves as 10, and
    /// the range then lifts it to its bottom.
    static func served(earned: Int, for kind: Kind, level: FitnessLevel) -> Int {
        clamped(floored(earned), to: earnedRange(for: kind, level: level))
    }

    /// `earned` as `exercise` serves it at `level`: its Fixed Target when it has one, else as `served(earned:
    /// for:level:)` serves its kind.
    static func served(earned: Int, for exercise: Exercise, level: FitnessLevel) -> Int {
        clamped(floored(earned), to: earnedRange(for: exercise, level: level))
    }

    private static func clamped(_ value: Int, to range: ClosedRange<Int>) -> Int {
        min(max(value, range.lowerBound), range.upperBound)
    }

    // MARK: Advancement

    /// Whether `logged` reached the full number in one session (decision 15): it counts toward advancement,
    /// the session was not rated too hard, at least four sets reached the top of the user's range, and the
    /// station was prescribed at earned reps that had themselves reached the top - so Padding can never
    /// clear a rung. This alone clears a Fixed Target, whose top is its target (ADR-0022), and it clears
    /// any other rung at once, ahead of the count in `climb(on:in:level:)`.
    static func isAdvancementMet(
        by logged: LoggedExercise,
        in log: WorkoutLog,
        exercise: Exercise,
        level: FitnessLevel
    ) -> Bool {
        isAdvancementMet(by: logged, in: log, exercise: exercise, top: earnedRange(for: exercise, level: level).upperBound)
    }

    private static func isAdvancementMet(
        by logged: LoggedExercise,
        in log: WorkoutLog,
        exercise: Exercise,
        top: Int
    ) -> Bool {
        guard logged.exerciseId == exercise.id,
              log.countsTowardAdvancement(logged),
              log.perceivedDifficulty != .tooHard else { return false }
        let atTop = logged.completedSets.filter { set in
            (exercise.isHold ? set.durationSeconds : set.reps).map { $0 >= top } ?? false
        }
        guard atTop.count >= setsPerStation else { return false }
        return (logged.earnedValue(isHold: exercise.isHold) ?? 0) >= top
    }

    /// Where a user stands on one rung (ADR-0033): what their finished sessions have added up to.
    struct Climb: Equatable {
        /// Sessions that cleared the rung. It never falls as later sessions are logged.
        fileprivate(set) var clearingSessions = 0
        /// Finished sessions still to do until the rung clears; zero once it has.
        fileprivate(set) var sessionsLeft: Int
        var isCleared: Bool { clearingSessions > 0 }
    }

    /// Replays the sessions on `exercise` as a climb (ADR-0033). A session is finished when all four sets
    /// were done and it counts toward advancement, was not rated too hard and was not eased by a Return. It
    /// adds one step however far its length cut the number, because the number served is the session's
    /// length, not the user's ability; at the top of the range it clears the rung instead.
    ///
    /// The climb opens at the first session's recorded Earned Reps and is never below what a later log
    /// recorded, so logs written before this count are read by the same rule. "Too hard", a skip and
    /// "couldn't finish" step back or hold as they do for Earned Reps (`AdaptiveOverload.signal`). Earned
    /// Reps themselves do not move: they still decide what is served.
    ///
    /// `logs` should be the whole history: a rung's sessions are about two weeks apart on ladders that take
    /// turns, so a recent window can hold fewer of them than a climb takes. `since` starts the climb over
    /// after a step down onto the rung. Eased sessions are still judged over all of `logs`, or one that
    /// follows a Return from before `since` would count.
    static func climb(
        on exercise: Exercise,
        in logs: [WorkoutLog],
        level: FitnessLevel,
        progressionRate: Double = AdaptiveOverload.neutralProgressionRate,
        since: Date? = nil
    ) -> Climb {
        let range = earnedRange(for: exercise, level: level)
        let sessionsPerStep = AdaptiveOverload.qualifyingSessionsToClimb(progressionRate: progressionRate)
        let isFixed = fixedTarget(for: exercise, level: level) != nil
        func sessions(from value: Int) -> Int {
            isFixed ? 1 : ((range.upperBound - value) / step + 1) * sessionsPerStep
        }

        var climb = Climb(sessionsLeft: sessions(from: range.lowerBound))
        let worked = logs
            .filter { log in since.map { log.completedAt > $0 } ?? true }
            .filter { log in log.exercises.contains { $0.exerciseId == exercise.id && $0.role?.advancesProgression != false } }
            .sorted { $0.completedAt < $1.completedAt }
        guard !worked.isEmpty else { return climb }

        let eased = Set(ReturnOverride.splitHeld(logs).held.map(\.id))
        var value: Int?
        var finishedInARow = 0
        var lastWasSkip = false
        for log in worked {
            guard let logged = log.exercises.first(where: { $0.exerciseId == exercise.id && $0.role?.advancesProgression != false })
            else { continue }
            if isAdvancementMet(by: logged, in: log, exercise: exercise, level: level) {
                climb.clearingSessions += 1
                value = range.upperBound
                finishedInARow = 0
                lastWasSkip = false
                continue
            }
            if logged.skipped {
                // Skips in a row are one step back, as they are for Earned Reps.
                if !lastWasSkip { value = value.map { max(range.lowerBound, $0 - step) } }
                finishedInARow = 0
                lastWasSkip = true
                continue
            }
            let recordsEarned = (exercise.isHold ? logged.earnedDurationSeconds : logged.earnedReps) != nil
            // A log from before Training Days records what it served, which a Return had eased.
            guard !isFixed, recordsEarned || !eased.contains(log.id),
                  let recorded = logged.earnedValue(isHold: exercise.isHold) else { continue }
            lastWasSkip = false
            let earned = clamped(floored(recorded), to: range)
            var current = max(value ?? earned, earned)
            switch AdaptiveOverload.signal(for: logged, in: log) {
            case .stepBack:
                current -= step
                finishedInARow = 0
            case .hold:
                finishedInARow = 0
            case .climbNow, .justRight:
                // "Too easy" is a whole step at any pace, as it is for Earned Reps.
                let setsDone = logged.completedSets.filter { (exercise.isHold ? $0.durationSeconds : $0.reps) ?? 0 > 0 }.count
                guard setsDone >= setsPerStation, log.countsTowardAdvancement(logged), !eased.contains(log.id) else { break }
                finishedInARow += AdaptiveOverload.signal(for: logged, in: log) == .climbNow ? sessionsPerStep : 1
                guard finishedInARow >= sessionsPerStep else { break }
                finishedInARow = 0
                if current >= range.upperBound { climb.clearingSessions += 1 } else { current += step }
            }
            value = clamped(current, to: range)
        }
        climb.sessionsLeft = climb.isCleared ? 0 : sessions(from: value ?? range.lowerBound) - (isFixed ? 0 : finishedInARow)
        return climb
    }

    /// Whether `logs` clear `exercise`'s rung for a user at `level`, at the neutral pace.
    static func hasCleared(_ exercise: Exercise, in logs: [WorkoutLog], level: FitnessLevel) -> Bool {
        climb(on: exercise, in: logs, level: level).isCleared
    }

    /// When Fixed Targets took effect (ADR-0022): the start of 2026-11-19 UTC, the day they were approved, so
    /// no log written under a Fixed Target is dated before it. Logs carry no schema version, so their
    /// recorded `completedAt` is what tells a log written before Fixed Targets from one written after.
    static let fixedTargetsTookEffect = Date(timeIntervalSince1970: 1_795_046_400)

    /// Whether any of `logs` clears `exercise`'s rung for its Foundation line: by `hasCleared`, or - for a
    /// Fixed Target movement only - by a log dated before `fixedTargetsTookEffect` that cleared under the
    /// earned range in force when it was written (an advanced 4 x 90s plank), so a foundation already
    /// cleared stays cleared (ADR-0022). Moving up a rung never reads this: old logs count toward that only
    /// when they reached the target.
    static func hasClearedFoundation(_ exercise: Exercise, in logs: [WorkoutLog], level: FitnessLevel) -> Bool {
        if hasCleared(exercise, in: logs, level: level) { return true }
        guard exercise.fixedTarget != nil else { return false }
        let earlierTop = earnedRange(for: kind(of: exercise), level: level).upperBound
        return logs.contains { log in
            log.completedAt < fixedTargetsTookEffect
                && log.exercises.contains { isAdvancementMet(by: $0, in: log, exercise: exercise, top: earlierTop) }
        }
    }
}
