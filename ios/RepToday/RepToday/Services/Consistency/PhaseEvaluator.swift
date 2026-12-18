import Foundation

/// The deterministic, never-user-selectable `PhaseEvaluator` (US-H02): the rule that decides
/// whether a user has *earned* the Strength Phase, so Strength is a consequence of demonstrated
/// behavior, never a setting the user flips.
///
/// Every user starts in the **Discipline Phase** (showing up is the only goal). The Strength Phase
/// is earned only when *both* of two independent signals hold - one about **consistency** (the
/// habit is real) and one about **competence** (the body has demonstrably progressed):
///
/// - **Consistency** - the forgiving Consistency Score (US-H01) has been *sustained* above
///   `consistencyThreshold` (80) over a rolling `sustainedWeeks` window (~8 weeks). Because the
///   score is itself a recency-weighted rolling average, a single strong week cannot clear the bar:
///   the user must also have been active across the full window (`activeWeekSpan >= sustainedWeeks`),
///   so "sustained over ~8 weeks" is real, not a hot streak.
/// - **Competence** - the user has cleared every **foundation** (`StrengthFoundation`: Push, Pull,
///   Legs, Core). A foundation clears when each of its lines does, and a line clears when **any rung** of
///   one of its counting chains is cleared, so a user who started above the entry rung still clears it.
///   "Cleared" is the count Step 5 advances a chain on (`RepGrammar.climb(on:in:level:)`, ADR-0033), read
///   over every log at the neutral pace. One rung is enough - demonstrating a real push / squat / hinge /
///   core, not every variation. Legs has two
///   lines (Squat and Hinge) and needs both; Pull counts only its horizontal chain, so the posture and
///   stability ladders never clear it (ADR-0006, ADR-0028).
///
/// Consistency-only (a faithful shower-upper who has not progressed the foundations) or
/// competence-only (a strong-but-inconsistent user) both stay `.discipline`, as does a fresh user.
/// The promotion is framed to the user as a gradual, honest ramp - stewardship of a habit they
/// built, never a reward withheld and never a failure - but that framing lives in the surfacing
/// copy; the evaluator itself is a clean deterministic AND of the two signals.
///
/// Like `ConsistencyScore`, this is a pure function of its inputs - `asOf` is injected, never a
/// wall-clock read - so it is fully deterministic and unit-testable. The concrete
/// `PhaseServiceProtocol` implementation (`PhaseEvaluatorService`) reads the clock once at the
/// boundary and supplies the validated library, delegating every decision here.
enum PhaseEvaluator {

    // MARK: - Tuning constants

    /// The Consistency Score (0-100) the user must sustain to satisfy the consistency signal.
    static let consistencyThreshold = 80.0

    /// How many weeks of history the consistency signal must span before it counts as *sustained*.
    /// Matched to the Consistency Score's own rolling window so the score reflects a full window of
    /// behavior rather than one strong week.
    static let sustainedWeeks = ConsistencyScore.recentWeeksWindow

    // MARK: - Evaluation

    /// The phase the user has *earned* as of `asOf`, computed purely from their `logs` and the
    /// validated `library`. Returns `.strength` only when both the consistency and the competence
    /// signals hold; every other case (consistency-only, competence-only, or a fresh user) resolves
    /// to `.discipline`.
    ///
    /// The decision is *derived from* `progress(...)` rather than computed alongside it, so the gate
    /// and any surface that shows the climb toward it (US-SP04) provably read one source: a
    /// `PhaseProgress` whose `hasEarnedStrength` is exactly this `== .strength` outcome.
    ///
    /// `weeklyGoal` is the user's target sessions per week (defaulting to the Consistency Score's
    /// own default and clamped there); it feeds the consistency computation so the threshold is
    /// measured against the same adherence the user sees.
    static func evaluate(
        logs: [WorkoutLog],
        weeklyGoal: Int = ConsistencyScore.defaultWeeklyGoal,
        library: [Exercise],
        level: FitnessLevel = .beginner,
        asOf: Date,
        calendar: Calendar = .current
    ) -> Phase {
        progress(
            logs: logs,
            weeklyGoal: weeklyGoal,
            library: library,
            level: level,
            asOf: asOf,
            calendar: calendar
        ).hasEarnedStrength ? .strength : .discipline
    }

    /// The component earn signals the gate decides on, exposed as a value type so a read-only
    /// surface (US-SP04) can show the climb toward the Strength Phase from the *exact same* logic
    /// that gates it - never a parallel re-derivation that could disagree. `evaluate(...)` above is
    /// the sole authority for the boolean outcome, and it is literally
    /// `progress(...).hasEarnedStrength`, so the two can never drift.
    static func progress(
        logs: [WorkoutLog],
        weeklyGoal: Int = ConsistencyScore.defaultWeeklyGoal,
        library: [Exercise],
        level: FitnessLevel = .beginner,
        asOf: Date,
        calendar: Calendar = .current
    ) -> PhaseProgress {
        let activeWeeks = activeWeekSpan(logs: logs, asOf: asOf, calendar: calendar)
        let score = ConsistencyScore.evaluate(
            logs: logs,
            weeklyGoal: weeklyGoal,
            asOf: asOf,
            calendar: calendar
        ).score
        // The foundation set is `StrengthFoundation`'s alone - the gate keeps no list of its own.
        let foundations = StrengthFoundation.displayOrder.map { foundation in
            PhaseProgress.FoundationProgress(
                foundation: foundation,
                lines: foundation.lines.map { line in
                    PhaseProgress.LineProgress(
                        line: line,
                        isCleared: hasCleared(line, logs: logs, library: library, level: level)
                    )
                }
            )
        }
        return PhaseProgress(
            activeWeeks: activeWeeks,
            requiredWeeks: sustainedWeeks,
            currentScore: score,
            scoreThreshold: consistencyThreshold,
            foundations: foundations,
            weeklyGoal: max(1, weeklyGoal)
        )
    }

    /// The number of whole weeks from the user's first logged activity through `asOf`, inclusive
    /// (1 when all activity is in the current week). Future-dated logs are ignored so a clock skew
    /// cannot inflate the span. `0` when there is no activity at all.
    private static func activeWeekSpan(
        logs: [WorkoutLog],
        asOf: Date,
        calendar: Calendar
    ) -> Int {
        let weekOffsets = logs
            .map { weeksAgo($0.completedAt, from: asOf, calendar) }
            .filter { $0 >= 0 }
        guard let oldest = weekOffsets.max() else { return 0 }
        return oldest + 1
    }

    // MARK: - Competence signal

    /// Whether the user has cleared any rung of `line`'s counting chains. Pull's line counts only its
    /// horizontal chain, so a posture- or stability-ladder rung never satisfies it.
    private static func hasCleared(
        _ line: FoundationLine,
        logs: [WorkoutLog],
        library: [Exercise],
        level: FitnessLevel
    ) -> Bool {
        line.countingExercises(in: library).contains { RepGrammar.hasClearedFoundation($0, in: logs, level: level) }
    }

    // MARK: - Week math

    /// Whole weeks between `date` and `asOf` (0 = same week), mirroring `ConsistencyScore` so the
    /// span and the score agree on week boundaries. Negative for a future-dated log (callers discard).
    private static func weeksAgo(_ date: Date, from asOf: Date, _ calendar: Calendar) -> Int {
        let from = startOfWeek(date, calendar)
        let to = startOfWeek(asOf, calendar)
        return calendar.dateComponents([.weekOfYear], from: from, to: to).weekOfYear ?? 0
    }

    private static func startOfWeek(_ date: Date, _ calendar: Calendar) -> Date {
        calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? calendar.startOfDay(for: date)
    }
}

// MARK: - Component progress

/// The two Strength-Phase earn signals broken into their component values, so a read-only surface
/// (US-SP04, "the visible climb") can show a Discipline-Phase user how close they are *without*
/// re-deriving anything the gate does not. `PhaseEvaluator.evaluate(...)` is literally
/// `PhaseEvaluator.progress(...).hasEarnedStrength`, so the number the surface shows and the
/// decision the gate makes are the same computation - they cannot disagree.
///
/// The stored fields are exactly what the evaluator measures; the derived booleans below are the
/// same combinations the gate is built from (span-and-score for consistency, all-cleared for
/// competence). Presentation - copy, ordering, rounding - lives entirely in the view; this stays a
/// pure, `Equatable` value.
struct PhaseProgress: Equatable {

    /// One line of a foundation and whether it is cleared - the exact `PhaseEvaluator`
    /// competence test, reused rather than recomputed.
    struct LineProgress: Equatable, Identifiable {
        let line: FoundationLine
        /// Whether the user has cleared any rung of the line's counting chains.
        let isCleared: Bool

        var id: MovementPattern { line.pattern }
    }

    /// Per-foundation clear state, one entry per `StrengthFoundation` in display order (Push, Pull,
    /// Legs, Core). A foundation is cleared only when every one of its lines is - so Legs needs both
    /// its Squat and its Hinge line.
    struct FoundationProgress: Equatable, Identifiable {
        let foundation: StrengthFoundation
        let lines: [LineProgress]

        var id: StrengthFoundation { foundation }

        var isCleared: Bool { lines.allSatisfy(\.isCleared) }

        /// How many of this foundation's lines are cleared (Legs reads "1 of 2" until both are).
        var clearedLineCount: Int { lines.filter(\.isCleared).count }
        var lineCount: Int { lines.count }
    }

    /// Whole weeks from the user's first logged activity through now (0 for a user with no history) -
    /// the evaluator's `activeWeekSpan`.
    let activeWeeks: Int

    /// The full window the consistency signal must span before it counts as sustained
    /// (`PhaseEvaluator.sustainedWeeks`, ~8).
    let requiredWeeks: Int

    /// The current forgiving Consistency Score (0-100) the same `ConsistencyScore.evaluate` feeds the
    /// gate.
    let currentScore: Double

    /// The score the current score must clear for the consistency signal (`consistencyThreshold`, 80).
    let scoreThreshold: Double

    /// The four foundations and whether each is cleared, in display order (Push, Pull, Legs, Core).
    let foundations: [FoundationProgress]

    /// The sessions a week the score counts as a full week, so a surface can say what holds the bar.
    var weeklyGoal: Int = ConsistencyScore.defaultWeeklyGoal

    /// What holds the bar, said the same way on every surface: "2 sessions a week holds the bar." (ADR-0037)
    var weeklyGoalSentence: String {
        "\(CountWording.phrase(weeklyGoal, singular: "session", plural: "sessions")) a week holds the bar."
    }

    /// The session consistency number every surface shows: rounded, as the Consistency Score is wherever it
    /// appears, so the two read alike for someone with no Outside Activities. Below the bar it is held under
    /// the threshold, because rounding 79.6 up would print 80 beside "building toward 80+" while the gate
    /// still reads the bar as unmet.
    var shownScore: Int {
        let rounded = Int(currentScore.rounded())
        return meetsScoreThreshold ? rounded : min(rounded, Int(scoreThreshold.rounded(.up)) - 1)
    }

    /// The score against the bar, said the same way on every surface: "47, building toward 80+" or
    /// "83, holding above 80".
    var scoreReading: String {
        let threshold = Int(scoreThreshold.rounded())
        return meetsScoreThreshold
            ? "\(shownScore), holding above \(threshold)"
            : "\(shownScore), building toward \(threshold)+"
    }

    // MARK: Derived (the gate's own combinations)

    /// Weeks of steady practice to surface, capped at the required window so the display never reads
    /// "9 of 8". A user past the window shows the full `requiredWeeks`.
    var weeksSustained: Int { min(activeWeeks, requiredWeeks) }

    /// Whether the current score currently clears the bar (one half of the consistency signal).
    var meetsScoreThreshold: Bool { currentScore >= scoreThreshold }

    /// The consistency signal exactly as the gate reads it: active across the full window *and* the
    /// score clears the bar.
    var hasSustainedConsistency: Bool { activeWeeks >= requiredWeeks && meetsScoreThreshold }

    /// How many foundations are cleared, for the "N of 4" headline.
    var clearedFoundationCount: Int { foundations.filter(\.isCleared).count }

    /// The total foundations gating competence (four: Push, Pull, Legs, Core).
    var foundationCount: Int { foundations.count }

    /// The competence signal exactly as the gate reads it: every foundation cleared.
    var hasFoundationalCompetence: Bool { foundations.allSatisfy(\.isCleared) }

    /// The earned outcome - the sole thing `PhaseEvaluator.evaluate(...)` derives its `.strength`
    /// return from, so this boolean and the gate's decision are one computation.
    var hasEarnedStrength: Bool { hasSustainedConsistency && hasFoundationalCompetence }
}

// MARK: - Service

/// The real `PhaseServiceProtocol` implementation backing the app, replacing `MockPhaseService`
/// (US-H02). It reads the wall clock exactly once per call and supplies the validated exercise
/// library, delegating the entire decision to the pure, deterministic `PhaseEvaluator`.
final class PhaseEvaluatorService: PhaseServiceProtocol {

    /// Supplies the validated catalog the competence signal needs to resolve each foundation line's
    /// counting rungs.
    private let exerciseService: any ExerciseServiceProtocol

    /// A clock seam so the service stays deterministic under test; production uses `Date.init`.
    private let now: () -> Date
    private let calendar: Calendar

    init(
        exerciseService: any ExerciseServiceProtocol,
        now: @escaping () -> Date = Date.init,
        calendar: Calendar = .current
    ) {
        self.exerciseService = exerciseService
        self.now = now
        self.calendar = calendar
    }

    func phase(for user: User, recentLogs: [WorkoutLog]) async throws -> Phase {
        let library = try await exerciseService.exercises()
        return PhaseEvaluator.evaluate(
            logs: recentLogs,
            weeklyGoal: user.consistency.weeklyGoal,
            library: library,
            level: user.profile.fitnessLevel,
            asOf: now(),
            calendar: calendar
        )
    }

    func progress(for user: User, recentLogs: [WorkoutLog]) async throws -> PhaseProgress {
        let library = try await exerciseService.exercises()
        return PhaseEvaluator.progress(
            logs: recentLogs,
            weeklyGoal: user.consistency.weeklyGoal,
            library: library,
            level: user.profile.fitnessLevel,
            asOf: now(),
            calendar: calendar
        )
    }
}
