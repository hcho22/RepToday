import Foundation

/// One point on the Consistency Score trend the Progress tab charts (US-M01): the forgiving score
/// as it stood at the end of one past week.
struct ConsistencyTrendPoint: Equatable, Identifiable {
    /// The start-of-week date this point represents (the chart's x value).
    let weekStart: Date
    /// The forgiving Consistency Score (0-100) as of that week's vantage.
    let score: Double

    var id: Date { weekStart }
}

/// The Consistency Score *over time* the Progress tab renders as a line chart (US-M01).
///
/// There is deliberately no separate trend algorithm here. A trend point is simply the real
/// forgiving score (`ConsistencyScore`, US-H01) computed as it *would have stood* at the end of each
/// past week - score the same logs with `asOf` walked back one week at a time. This
/// keeps a single source of truth for what "the score" means: the trajectory is the very same number
/// the headline shows, sampled at earlier vantages, so the chart can never drift from the headline.
///
/// Because it reuses the pure evaluator's own score, every forgiveness rule is honored automatically at
/// each vantage: the window starts at first activity, Returns are excused, recency is weighted. Logs after
/// a given week are future-dated relative to that week's `asOf` and the evaluator discards them, so
/// each point reflects only the history the user had accumulated by then.
///
/// Like the evaluator, this is a pure function of its inputs (`asOf` injected, never a wall-clock
/// read), so it is fully deterministic and unit-testable.
enum ConsistencyTrend {

    /// The Consistency Score trajectory as of `asOf`, one point per week from the user's first active
    /// week (capped at `maxWeeks`) through the current week, oldest first.
    ///
    /// `maxWeeks` defaults to `ConsistencyScore.recentWeeksWindow` so the trend spans exactly the
    /// rolling window the score itself averages over - older weeks have already fallen out of the
    /// number, so charting them would be misleading. An empty history yields no points (a fresh user
    /// has no trajectory yet, which the view surfaces as an encouraging empty state rather than a flat
    /// line at zero).
    static func trend(
        logs: [WorkoutLog],
        activities: [OutsideActivity] = [],
        weeklyGoal: Int = ConsistencyScore.defaultWeeklyGoal,
        maxWeeks: Int = ConsistencyScore.recentWeeksWindow,
        asOf: Date,
        calendar: Calendar = .current
    ) -> [ConsistencyTrendPoint] {
        guard !logs.isEmpty || !activities.isEmpty, maxWeeks >= 1 else { return [] }

        // How many whole weeks back the oldest session lands; a history that starts in the future (a clock
        // skew) starts this week, mirroring the evaluator.
        let oldest = (logs.map(\.completedAt) + activities.map(\.date)).min() ?? asOf
        let oldestWeeksAgo = max(0, ConsistencyScore.weeksAgo(oldest, from: asOf, calendar))
        let span = min(oldestWeeksAgo, maxWeeks - 1)

        let weeks = ConsistencyScore.activeWeeks(logs: logs, activities: activities, calendar: calendar)

        // Walk oldest -> newest (largest weeks-ago down to this week) so the points read left-to-right.
        return stride(from: span, through: 0, by: -1).map { weeksAgo in
            let vantage = calendar.date(byAdding: .weekOfYear, value: -weeksAgo, to: asOf) ?? asOf
            return ConsistencyTrendPoint(
                weekStart: ConsistencyScore.startOfWeek(vantage, calendar),
                score: ConsistencyScore.score(of: weeks, weeklyGoal: weeklyGoal, asOf: vantage, calendar: calendar)
            )
        }
    }
}
