import Foundation

/// The forgiving, Return-protected Consistency Score (US-H01): the deterministic, on-device
/// measure of **showing up**. It replaces the fragile streak entirely - there is no XP, no
/// levels, no badges, and no single miss that zeroes the number. A user is "someone who moves,"
/// and a bad week dents the score modestly; it never punishes them for being human.
///
/// The model is a weighted rolling average of weekly adherence:
///
/// - `weeklyAdherence(week) = min(1, workoutsCompleted / weeklyGoal)` - a 5-minute session is a
///   full show-up (any completed log counts as one workout, regardless of its duration), so the
///   ceiling is met by *showing up*, not by training hard or long.
/// - `score = weightedRollingAverage(weeklyAdherence over recentWeeks) * 100`, with more recent
///   weeks weighted more heavily, so the number tracks who the user is *now* while still
///   remembering the momentum they built.
///
/// Two forgiveness rules keep the score honest without being punitive:
///
/// - **New users aren't penalized for not existing yet.** The window starts at the user's first
///   activity, so the empty weeks before they ever opened the app never drag the average down.
/// - **A Return (US-E06) protects the Score - it neither costs nor earns (ADR-0038).** The empty
///   "gap weeks" that a Return closed are left out of the score altogether: they take no place among
///   the weeks it reads, which reach back past them to the weeks before the break. The week the user
///   came back counts as the score they left with, or as what it holds when that is more, so a user
///   whose weeks were full comes back to a full week. A comeback therefore *cannot* reduce the score,
///   and it cannot raise it above what the same rhythm without the break would read either.
///
/// `longestChain` is tracked and surfaced as an earned point of pride - the longest run of
/// consecutive on-goal weeks the user has *ever* achieved. Because it is a historical maximum, a
/// broken chain lowers only the (unsurfaced) current run; the celebrated number never falls, so
/// the chain is a source of pride and never a threat.
///
/// Like the engine's steps, this is a pure function of its inputs - `asOf` is injected, never a
/// wall-clock read - so it is fully deterministic and unit-testable. The concrete
/// `ConsistencyServiceProtocol` implementation (`ConsistencyScoreService`) reads the real clock
/// once at the boundary and delegates every computation here.
enum ConsistencyScore {

    // MARK: - Tuning constants

    /// Sessions that make a full week, for every account (ADR-0037): two, the muscle-strengthening days a week
    /// adult activity guidelines ask for. Onboarding writes it; a record saved under the earlier 3 reads as it
    /// (`Consistency.init(from:)`).
    static let defaultWeeklyGoal = 2

    /// The number of recent weeks the rolling average spans. Weeks older than this fall out of the
    /// window entirely, so the score reflects recent behavior; the window still starts no earlier
    /// than the user's first activity.
    static let recentWeeksWindow = 8

    // MARK: - Evaluation

    /// The forgiving Consistency Score as of `asOf`, computed purely from completed `logs`.
    ///
    /// `logs` are the user's completed sessions (any log is a show-up - logs are only written on
    /// completion - except a Rest Day's Recovery flow, which is not a session and is left out, US-TD05).
    /// `activities` are the logged Outside Activities (US-HO04): each counts as showing up in its week -
    /// for adherence, this week's count and the chain - exactly as a session does, while the session
    /// totals (`totalWorkoutsCompleted`, `totalMinutesExercised`) stay Rep Today's own.
    /// `weeklyGoal` defaults to `defaultWeeklyGoal` and is clamped to at least 1 so
    /// adherence is always well-defined. An empty history yields a zeroed `Consistency` (score 0,
    /// chain 0) - a fresh user has simply not started yet, which is neither punished nor celebrated.
    static func evaluate(
        logs: [WorkoutLog],
        activities: [OutsideActivity] = [],
        weeklyGoal: Int = defaultWeeklyGoal,
        asOf: Date,
        calendar: Calendar = .current
    ) -> Consistency {
        let logs = logs.filter { !$0.isRecovery }
        let goal = max(1, weeklyGoal)
        let totalWorkouts = logs.count
        let totalMinutes = logs.reduce(0) { $0 + $1.durationMinutes }

        guard !logs.isEmpty || !activities.isEmpty else {
            return Consistency(
                weeklyGoal: goal,
                score: 0,
                workoutsThisWeek: 0,
                longestChain: 0,
                totalWorkoutsCompleted: 0,
                totalMinutesExercised: 0
            )
        }

        let (workoutsByWeek, returnWeeks) = buckets(
            activeWeeks(logs: logs, activities: activities, calendar: calendar), asOf: asOf, calendar: calendar
        )
        let workoutsThisWeek = workoutsByWeek[0] ?? 0
        let longestChain = longestChain(workoutsByWeek: workoutsByWeek, returnWeeks: returnWeeks, goal: goal)

        return Consistency(
            weeklyGoal: goal,
            score: score(workoutsByWeek: workoutsByWeek, returnWeeks: returnWeeks, goal: goal),
            workoutsThisWeek: workoutsThisWeek,
            longestChain: longestChain,
            totalWorkoutsCompleted: totalWorkouts,
            totalMinutesExercised: totalMinutes
        )
    }

    // MARK: - Weeks of practice

    /// The weeks the score reads back to the user's first session, through `asOf`: every whole week of the
    /// span except the empty weeks a Return closed. The Strength Phase counts these as its weeks of steady
    /// practice, so a break never counts toward the eight weeks it asks for (ADR-0038). `0` with no
    /// sessions. Reads Rep Today sessions only, as the gate does; a Recovery flow is none.
    static func weeksOfPractice(logs: [WorkoutLog], asOf: Date, calendar: Calendar = .current) -> Int {
        let (workoutsByWeek, returnWeeks) = buckets(
            activeWeeks(logs: logs, activities: [], calendar: calendar), asOf: asOf, calendar: calendar
        )
        return countedWeeks(workoutsByWeek: workoutsByWeek, returnWeeks: returnWeeks).count
    }

    /// What one calendar week holds.
    struct ActiveWeek {
        let start: Date
        fileprivate(set) var workouts = 0
        fileprivate(set) var holdsReturn = false
    }

    /// The weeks holding a session or an activity, in no order. A Recovery flow is no session.
    ///
    /// Finding a date's week is the slow part of the score, and it does not depend on the day the score is
    /// read as of, so the trend finds the weeks once and scores them as of each week it charts.
    static func activeWeeks(
        logs: [WorkoutLog],
        activities: [OutsideActivity],
        calendar: Calendar
    ) -> [ActiveWeek] {
        var weeks: [Date: ActiveWeek] = [:]
        for log in logs where !log.isRecovery {
            let start = startOfWeek(log.completedAt, calendar)
            weeks[start, default: ActiveWeek(start: start)].workouts += 1
            if log.wasReturn { weeks[start]?.holdsReturn = true }
        }
        for activity in activities {
            let start = startOfWeek(activity.date, calendar)
            weeks[start, default: ActiveWeek(start: start)].workouts += 1
        }
        return Array(weeks.values)
    }

    /// The score `weeks` held as of `asOf`.
    static func score(of weeks: [ActiveWeek], weeklyGoal: Int, asOf: Date, calendar: Calendar) -> Double {
        let (workoutsByWeek, returnWeeks) = buckets(weeks, asOf: asOf, calendar: calendar)
        return score(workoutsByWeek: workoutsByWeek, returnWeeks: returnWeeks, goal: max(1, weeklyGoal))
    }

    /// The active weeks by how many whole weeks ago they were (0 = this week), and which hold a Return.
    /// Future ones (weeksAgo < 0) are ignored so a clock skew can't invent activity.
    private static func buckets(
        _ weeks: [ActiveWeek],
        asOf: Date,
        calendar: Calendar
    ) -> (workoutsByWeek: [Int: Int], returnWeeks: Set<Int>) {
        let thisWeek = startOfWeek(asOf, calendar)
        var workoutsByWeek: [Int: Int] = [:]
        var returnWeeks: Set<Int> = []
        for week in weeks {
            let weeksAgo = wholeWeeks(from: week.start, to: thisWeek, calendar)
            guard weeksAgo >= 0 else { continue }
            workoutsByWeek[weeksAgo, default: 0] += week.workouts
            if week.holdsReturn { returnWeeks.insert(weeksAgo) }
        }
        return (workoutsByWeek, returnWeeks)
    }

    /// The weeks the score reads, newest first, as weeks ago: this week back to the oldest activity, except
    /// an empty week whose next active week holds a Return - the away time that comeback closed. That ties
    /// each left-out gap to exactly the comeback that ended it: an empty week before an ordinary session
    /// stays in as a miss, and an empty week still open (no session since) stays in until a Return closes it.
    private static func countedWeeks(workoutsByWeek: [Int: Int], returnWeeks: Set<Int>) -> [Int] {
        guard let oldestActivity = workoutsByWeek.keys.max() else { return [] }
        var weeks: [Int] = []
        // Walking back from this week, whether the nearest more recent active week holds a Return.
        var closedByReturn = false
        for weeksAgo in 0...oldestActivity {
            if (workoutsByWeek[weeksAgo] ?? 0) > 0 {
                weeks.append(weeksAgo)
                closedByReturn = returnWeeks.contains(weeksAgo)
            } else if !closedByReturn {
                weeks.append(weeksAgo)
            }
        }
        return weeks
    }

    // MARK: - Score (weighted rolling average of weekly adherence)

    private static func score(
        workoutsByWeek: [Int: Int],
        returnWeeks: Set<Int>,
        goal: Int
    ) -> Double {
        let weeks = countedWeeks(workoutsByWeek: workoutsByWeek, returnWeeks: returnWeeks)
        guard !weeks.isEmpty else { return 0 }

        // What each week is credited with, filled oldest first so a comeback week can read the score the
        // weeks before it left the user with.
        var credits = [Double](repeating: 0, count: weeks.count)
        for index in weeks.indices.reversed() {
            let weeksAgo = weeks[index]
            let held = min(1, Double(workoutsByWeek[weeksAgo] ?? 0) / Double(goal))
            guard returnWeeks.contains(weeksAgo) else {
                credits[index] = held
                continue
            }
            // The comeback week: the score as of the last week before the break (the next one back, since
            // the empty weeks between were left out), never less than the week holds; full when the logs
            // hold nothing before it. Counting it full for everyone let one comeback week and the one or two
            // weeks still in the window outscore the rhythm the user kept (ADR-0038).
            let leftWith = index + 1 < weeks.count ? rollingAverage(of: credits, from: index + 1) : 1
            credits[index] = max(held, leftWith)
        }
        return rollingAverage(of: credits, from: 0) * 100
    }

    /// The recency-weighted average of `credits` (newest first) over the `recentWeeksWindow` weeks from
    /// `start`: the score as of that week. Linear from `recentWeeksWindow` (the newest) down to `1` (the
    /// oldest in the window), so the score leans toward who the user is now without discarding earned
    /// momentum.
    private static func rollingAverage(of credits: [Double], from start: Int) -> Double {
        var weightedSum = 0.0
        var weightTotal = 0.0
        for (position, credit) in credits[start..<min(credits.count, start + recentWeeksWindow)].enumerated() {
            let weight = Double(recentWeeksWindow - position)
            weightedSum += weight * credit
            weightTotal += weight
        }
        return weightTotal > 0 ? weightedSum / weightTotal : 0
    }

    // MARK: - Longest chain (earned pride, never a threat)

    /// The longest run of consecutive on-goal weeks the user has *ever* achieved, scanned across all
    /// history (not just the rolling window). A week is on-goal when it met the weekly goal, or when
    /// it is a celebrated Return week. An empty non-Return week breaks the current run - but because
    /// this returns the historical maximum, a break never lowers the surfaced number.
    private static func longestChain(
        workoutsByWeek: [Int: Int],
        returnWeeks: Set<Int>,
        goal: Int
    ) -> Int {
        guard let oldestActivity = workoutsByWeek.keys.max() else { return 0 }
        var longest = 0
        var current = 0
        // Walk oldest -> newest so consecutive weeks are adjacent in the scan.
        for weeksAgo in stride(from: oldestActivity, through: 0, by: -1) {
            let count = workoutsByWeek[weeksAgo] ?? 0
            let onGoal = count >= goal || returnWeeks.contains(weeksAgo)
            if onGoal {
                current += 1
                longest = max(longest, current)
            } else {
                current = 0
            }
        }
        return longest
    }

    // MARK: - Week math

    /// Whole weeks between `date` and `asOf` (0 = same week). Negative when `date` is in a week after
    /// `asOf` (a future-dated log), which callers discard.
    ///
    /// Internal (not private) so the Consistency Score *trend* (`ConsistencyTrend`, US-M01) buckets by
    /// exactly the same week boundaries the score does - a single source of truth for "a week" so the
    /// Progress tab's trajectory can never disagree with the headline number about which week is which.
    static func weeksAgo(_ date: Date, from asOf: Date, _ calendar: Calendar) -> Int {
        wholeWeeks(from: startOfWeek(date, calendar), to: startOfWeek(asOf, calendar), calendar)
    }

    /// Whole weeks between two starts of a week.
    private static func wholeWeeks(from: Date, to: Date, _ calendar: Calendar) -> Int {
        calendar.dateComponents([.weekOfYear], from: from, to: to).weekOfYear ?? 0
    }

    static func startOfWeek(_ date: Date, _ calendar: Calendar) -> Date {
        calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? calendar.startOfDay(for: date)
    }
}

// MARK: - Service

/// The real `ConsistencyServiceProtocol` implementation backing the app, replacing
/// `MockConsistencyService` (US-H01). It reads the wall clock exactly once per call (the only
/// impurity) and delegates the entire computation to the pure, deterministic `ConsistencyScore`.
final class ConsistencyScoreService: ConsistencyServiceProtocol {

    /// A clock seam so the service stays deterministic under test; production uses `Date.init`.
    private let now: () -> Date
    private let calendar: Calendar

    init(now: @escaping () -> Date = Date.init, calendar: Calendar = .current) {
        self.now = now
        self.calendar = calendar
    }

    func consistency(for logs: [WorkoutLog], weeklyGoal: Int) async throws -> Consistency {
        ConsistencyScore.evaluate(logs: logs, weeklyGoal: weeklyGoal, asOf: now(), calendar: calendar)
    }

    func consistency(for logs: [WorkoutLog], activities: [OutsideActivity], weeklyGoal: Int) async throws -> Consistency {
        ConsistencyScore.evaluate(logs: logs, activities: activities, weeklyGoal: weeklyGoal, asOf: now(), calendar: calendar)
    }

    func updatedConsistency(after log: WorkoutLog, user: User, recentLogs: [WorkoutLog]) async throws -> Consistency {
        ConsistencyScore.evaluate(
            logs: recentLogs + [log],
            weeklyGoal: user.consistency.weeklyGoal,
            asOf: now(),
            calendar: calendar
        )
    }
}
