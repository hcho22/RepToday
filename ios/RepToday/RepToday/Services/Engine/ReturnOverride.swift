import Foundation

/// The Return override and the Re-entry Ramp of the deterministic engine (US-E06): the mechanism by
/// which **discipline overrides optimization** after a gap. A user who has been away is never made to
/// feel behind - their first session back is served easy, winnable, and celebrated regardless of the
/// fitness they lost, and the readjustment for that lost time is spread across the following sessions,
/// never loaded onto the Return itself.
///
/// It runs alongside the Step 0 cold-start override (`ColdStartOverride`) and, like it, is a thin
/// override rather than a second engine - it touches the same three pipeline inputs the rest of the
/// pipeline already consumes and leaves everything else to Steps 1-6:
///
/// - **The Return** (a fresh gap detected at generation time, `isReturn`) serves the day easy and
///   winnable *regardless of staleness or the policy's optimization levers*. The session already leads
///   **strength** structurally (US-005/US-M01: every session builds a leading strength block in
///   `SessionAssembly`), so the Return no longer carries a pillar-lead override; its whole contribution
///   is the two gentleness rails that flank that lead - `returnPool` caps the eligible difficulty so a
///   strong pre-gap history can't serve a punishing tier, and `reentryScale` eases Step 6's volume to
///   the gentle floor. The Return itself carries no readjustment - it is uniformly gentle.
/// - **The Re-entry Ramp** walks difficulty back up over the `rampSessions` sessions that follow the
///   most recent Return session (`wasReturn`) in the logs: `reentryScale` starts at the same gentle
///   floor and climbs toward neutral with each session completed since that Return, so the user is
///   eased back to their real level gradually rather than in one jump, and the ramp ends once those
///   sessions are done. Its position is read from the logs (`rampSessionsRemaining(recentLogs:)`), not
///   from the stored `SessionPolicy.reentry` the Programmer seeds after a Return (US-F03), which nothing
///   counts down and the engine no longer reads. Only Step 6's volume is held - the tier and pillar
///   selection resume normally, exactly as the PRD's "Step 6 holds difficulty below normal" describes -
///   and the held sessions never count as capacity (`splitHeld`), so each is held against the user's
///   real level rather than the hold before it.
///
/// The Return and the cold-start override are mutually exclusive by construction: the caller gates the
/// Return off while cold-start is active (`ColdStartOverride.isActive`), since cold-start already
/// serves gentle, capped, contrast sessions. Like every other step this is a pure function of its
/// inputs - the "gap" is a calendar-day difference against the injected `asOf`, never a wall-clock
/// read - so it stays deterministic and unit-testable.
enum ReturnOverride {

    // MARK: - Tuning constants

    /// The shortest gap since the last completed session that can make the next session a Return (PRD
    /// provisional `>= 7`); a shorter gap is just a normal session. A user with a rhythm of their own needs
    /// a longer one (`returnGapDays`, ADR-0036).
    static let returnThresholdDays = 7

    /// A gap this many times the user's usual gap between session days is a break from their own rhythm
    /// (ADR-0036). At one and a half, every rhythm of two or more sessions a week - a usual gap of four days
    /// or less - stays on the week-long floor, while a steady once-a-week rhythm needs 11 days.
    static let rhythmGapMultiplier = 1.5

    /// The fewest gaps between session days that show a rhythm: three session days. With fewer in the
    /// window, the latest three in the whole history show it; with fewer there too, the week-long floor
    /// alone decides.
    static let rhythmMinimumGaps = 2

    /// Sessions the Re-entry Ramp walks difficulty back up over after a Return (PRD provisional 3): the
    /// ramp covers the first this-many sessions completed after the Return session, then ends.
    static let rampSessions = 3

    /// The volume floor a Return (and the start of its Re-entry Ramp) serves at: the eased per-set
    /// target is scaled to this fraction of what Step 6 would otherwise prescribe, so a returning user
    /// gets a clearly gentler, winnable session. The ramp climbs from this floor back to neutral `1.0`.
    static let reentryFloorScale = 0.7

    /// The difficulty ceiling a Return serves beneath: the eligible pool is capped here so a strong
    /// pre-gap history that advanced onto a hard tier can never make the first session back feel
    /// punishing. Served at the gentle end of the band by Step 5's existing selection, as in cold start.
    static let returnMaxDifficulty = 2

    // MARK: - Return detection

    /// Whether the next session is a Return: the gap since the most recent completed session in
    /// `history` reaches `returnGapDays` - a week, or longer for a user whose own rhythm is slower
    /// (ADR-0036). Someone who trains every Monday, or every four weeks, is keeping their rhythm, not coming
    /// back, so their sessions are neither eased nor held and their weeks are scored as they are. Pure over
    /// `(recentLogs, history, asOf)` - the gap is a calendar-day difference, no wall clock. A fresh user
    /// with no history is never "returning" (cold start owns their first sessions), so an empty log set
    /// returns `false`. The gap is read from the whole `history`, never the bounded `recentLogs` window, so a
    /// last session older than the window still makes a Return; the rhythm is read from the window when it
    /// holds one (`usualGapDays`).
    ///
    /// This detection is the one seam US-F01's `return` trigger detection also reads, so it lives here
    /// as a pure, reusable function rather than buried inside assembly.
    static func isReturn(
        recentLogs: [WorkoutLog],
        history: [WorkoutLog],
        asOf: Date,
        calendar: Calendar = .current
    ) -> Bool {
        guard let gap = daysSinceLastSession(in: history, asOf: asOf, calendar: calendar) else {
            return false
        }
        return Double(gap) >= returnGapDays(recentLogs: recentLogs, history: history, calendar: calendar)
    }

    /// The gap, in days, after which the next session is a Return: `returnThresholdDays`, or
    /// `rhythmGapMultiplier` times the user's usual gap (`usualGapDays`) when that is longer.
    static func returnGapDays(
        recentLogs: [WorkoutLog],
        history: [WorkoutLog],
        calendar: Calendar = .current
    ) -> Double {
        let floor = Double(returnThresholdDays)
        guard let usual = usualGapDays(recentLogs: recentLogs, history: history, calendar: calendar) else {
            return floor
        }
        return max(floor, rhythmGapMultiplier * Double(usual))
    }

    /// The user's usual gap between session days: the median of the gaps between consecutive days that
    /// hold a session in `recentLogs`. When `recentLogs` holds too few session days to show a rhythm (fewer
    /// than `rhythmMinimumGaps` gaps), it is read from the latest `rhythmMinimumGaps + 1` session days of the
    /// whole `history` instead, so a steady rhythm slower than the window (every four weeks) is still the
    /// user's rhythm rather than a Return every time; `nil` when the history holds too few as well. Several
    /// sessions on one day are one session day, and a Recovery flow is none. The median, not the mean, so one
    /// long break in the logs does not stretch the rhythm it interrupted; with an even count, the lower
    /// middle gap, so a mixed rhythm reads as its quicker half and a break keeps counting as one - which is
    /// what keeps a real break from a faster rhythm a Return when the history fallback reads it.
    static func usualGapDays(
        recentLogs: [WorkoutLog],
        history: [WorkoutLog],
        calendar: Calendar = .current
    ) -> Int? {
        var days = sessionDays(in: recentLogs, calendar: calendar)
        if days.count <= rhythmMinimumGaps {
            days = Array(sessionDays(in: history, calendar: calendar).suffix(rhythmMinimumGaps + 1))
        }
        guard days.count > rhythmMinimumGaps else { return nil }
        let gaps = zip(days, days.dropFirst())
            .map { calendar.dateComponents([.day], from: $0, to: $1).day ?? 0 }
            .sorted()
        return gaps[(gaps.count - 1) / 2]
    }

    /// The distinct days holding a session (not a Recovery flow), oldest first.
    private static func sessionDays(in logs: [WorkoutLog], calendar: Calendar) -> [Date] {
        Set(logs.filter { !$0.isRecovery }.map { calendar.startOfDay(for: $0.completedAt) }).sorted()
    }

    /// Calendar days since the most recent session in `logs`, or `nil` when they hold none. A log is
    /// a show-up (it is only written on completion), so any log - even a fully-skipped one - counts as
    /// the last time the user was here. A Recovery flow is not a session (`WorkoutLog.isRecovery`), so
    /// it counts toward none of the Return rules here.
    static func daysSinceLastSession(
        in logs: [WorkoutLog],
        asOf: Date,
        calendar: Calendar = .current
    ) -> Int? {
        guard let last = logs.filter({ !$0.isRecovery }).map(\.completedAt).max() else { return nil }
        let days = calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: last),
            to: calendar.startOfDay(for: asOf)
        ).day ?? 0
        return max(0, days)
    }

    // MARK: - Return override (discipline over optimization)

    /// The eligible pool capped for a Return: only movements at or below `returnMaxDifficulty` survive,
    /// so a strong pre-gap history never serves a punishing tier on the first session back. A no-op
    /// when this is not a Return. Mirrors `ColdStartOverride.cappedPool`: if the cap would empty the
    /// pool it returns the uncapped pool rather than break generation.
    static func returnPool(_ pool: [Exercise], isReturn: Bool) -> [Exercise] {
        guard isReturn else { return pool }
        let capped = pool.filter { $0.difficulty <= returnMaxDifficulty }
        return capped.isEmpty ? pool : capped
    }

    // MARK: - Re-entry Ramp (Step 6 volume ease)

    /// The Step 6 volume scale for this session: the Return and its Re-entry Ramp hold the per-set
    /// target below what Adaptive Overload would otherwise prescribe, and `1.0` (neutral) otherwise.
    ///
    /// - A **Return** serves the gentle floor (`reentryFloorScale`) - uniformly easy, carrying no
    ///   readjustment.
    /// - An active **Re-entry Ramp** (`rampSessionsRemaining(recentLogs:) > 0`) climbs from that floor
    ///   back toward neutral with each session completed since the Return (`rampScale`).
    /// - Otherwise the ramp is inactive and this is `AdaptiveOverload.neutralReentryScale` (a no-op).
    static func reentryScale(isReturn: Bool, recentLogs: [WorkoutLog]) -> Double {
        if isReturn { return reentryFloorScale }
        let remaining = rampSessionsRemaining(recentLogs: recentLogs)
        guard remaining > 0 else { return AdaptiveOverload.neutralReentryScale }
        return rampScale(remaining: remaining)
    }

    /// The Re-entry Ramp sessions still to come, read from the logs: `rampSessions` less the sessions
    /// completed after the most recent Return session (`wasReturn`), never below zero. Zero when
    /// `recentLogs` holds no Return session, so a Return older than the logs the engine is given leaves
    /// no ramp. Pure over the logs, like the Return detection it follows.
    static func rampSessionsRemaining(recentLogs: [WorkoutLog]) -> Int {
        guard let returnedAt = recentLogs.filter(\.wasReturn).map(\.completedAt).max() else { return 0 }
        return max(0, rampSessions - recentLogs.filter { $0.completedAt > returnedAt && !$0.isRecovery }.count)
    }

    /// `recentLogs` split into the sessions that show the user's capacity and the **held** ones: every
    /// Return session (`wasReturn`) and the `rampSessions` sessions completed after it (fewer when a
    /// later Return cuts its ramp short). A held session logged what the Return or its Re-entry Ramp
    /// served, not what the user can do, so Step 6 never reads it as capacity
    /// (`AdaptiveOverload.target`): the Return and every ramp session are held against the latest
    /// session that was not held, a user who lapses twice is held against the capacity from before the
    /// first Return, and once a ramp is over the sessions after it count as capacity again. Pure over the
    /// logs, and judged within them, so a Return older than the logs the engine is given holds nothing.
    static func splitHeld(_ recentLogs: [WorkoutLog]) -> (capacity: [WorkoutLog], held: [WorkoutLog]) {
        var capacity: [WorkoutLog] = []
        var held: [WorkoutLog] = []
        var rampLeft = 0
        for log in recentLogs.filter({ !$0.isRecovery }).sorted(by: { $0.completedAt < $1.completedAt }) {
            if log.wasReturn {
                rampLeft = rampSessions
                held.append(log)
            } else if rampLeft > 0 {
                rampLeft -= 1
                held.append(log)
            } else {
                capacity.append(log)
            }
        }
        return (capacity, held)
    }

    /// The climbing volume scale for a Re-entry Ramp session: the gentle floor when `remaining` is
    /// largest (right after the Return) rising linearly to neutral `1.0` as the ramp's sessions are
    /// completed, so difficulty is walked back up over the ramp rather than restored in one jump.
    /// `remaining` is clamped to `0...rampSessions` so it can never over- or under-shoot.
    static func rampScale(remaining: Int) -> Double {
        let clamped = min(max(remaining, 0), rampSessions)
        return 1.0 - (Double(clamped) / Double(rampSessions)) * (1.0 - reentryFloorScale)
    }
}
