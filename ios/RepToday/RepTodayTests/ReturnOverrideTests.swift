import XCTest
@testable import RepToday

/// Tests the Return override and the Re-entry Ramp (US-E06): the pure `ReturnOverride` module that
/// makes discipline override optimization after a gap.
///
/// Coverage mirrors the PRD acceptance criteria at the unit level: a Return is detected once the gap
/// since the last completed session crosses the threshold, which a user's own slower rhythm raises
/// (ADR-0036); a Return leads with strength (US-005) while
/// keeping the comeback gentle via the capped eligible difficulty and eased volume floor regardless of
/// staleness; and the Re-entry Ramp's volume scale starts at the gentle floor and climbs back to
/// neutral as the counter decrements. The end-to-end behavior over the real pipeline lives in
/// `SessionAssemblyTests`, and the Step 6 volume hold in `AdaptiveOverloadTests`.
final class ReturnOverrideTests: XCTestCase {

    // MARK: - Fixtures

    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private var asOf: Date {
        calendar.date(from: DateComponents(year: 2026, month: 6, day: 29, hour: 12))!
    }

    private func date(daysAgo: Int) -> Date {
        calendar.date(byAdding: .day, value: -daysAgo, to: asOf)!
    }

    /// A minimal completed session `daysAgo`; the contents don't matter for gap detection.
    private func log(daysAgo: Int) -> WorkoutLog {
        WorkoutLog(
            id: UUID(),
            workoutId: UUID(),
            completedAt: date(daysAgo: daysAgo),
            requestedMinutes: 10,
            durationMinutes: 10,
            shape: .singleFocus,
            focusPillar: .strength,
            perceivedDifficulty: nil,
            exercises: []
        )
    }

    private func exercise(id: String, difficulty: Int) -> Exercise {
        Exercise(
            id: id,
            displayName: id,
            pillar: .strength,
            movementPattern: .squat,
            category: .strength,
            difficulty: difficulty,
            phase: .discipline,
            equipment: [],
            isHold: false,
            defaultReps: 10,
            defaultDurationSeconds: nil,
            estimatedTimePerSetSeconds: 40,
            metValue: 4,
            progressionChainId: "chain",
            progressionOrder: difficulty,
            regressionId: nil,
            progressionId: nil,
            advancementCriteria: "3x15",
            apartmentFriendly: true
        )
    }

    // MARK: - Return detection

    func testGapAtOrAboveThresholdIsReturn() {
        XCTAssertTrue(ReturnOverride.isReturn(recentLogs: [log(daysAgo: 7)], history: [log(daysAgo: 7)], asOf: asOf, calendar: calendar),
                      "a gap exactly at the threshold is a Return")
        XCTAssertTrue(ReturnOverride.isReturn(recentLogs: [log(daysAgo: 10)], history: [log(daysAgo: 10)], asOf: asOf, calendar: calendar),
                      "a longer gap is a Return")
    }

    func testGapBelowThresholdIsNotReturn() {
        XCTAssertFalse(ReturnOverride.isReturn(recentLogs: [log(daysAgo: 6)], history: [log(daysAgo: 6)], asOf: asOf, calendar: calendar),
                       "a gap under the threshold is a normal session")
        XCTAssertFalse(ReturnOverride.isReturn(recentLogs: [log(daysAgo: 1)], history: [log(daysAgo: 1)], asOf: asOf, calendar: calendar),
                       "yesterday's session is not a Return")
    }

    func testNoHistoryIsNotReturn() {
        XCTAssertFalse(ReturnOverride.isReturn(recentLogs: [], history: [], asOf: asOf, calendar: calendar),
                       "a fresh user with no history is never returning")
        XCTAssertNil(ReturnOverride.daysSinceLastSession(in: [], asOf: asOf, calendar: calendar))
    }

    func testDaysSinceLastSessionUsesMostRecent() {
        // The most recent session (2 days ago) defines the gap, not the oldest (20 days ago).
        let logs = [log(daysAgo: 20), log(daysAgo: 2), log(daysAgo: 15)]
        XCTAssertEqual(ReturnOverride.daysSinceLastSession(in: logs, asOf: asOf, calendar: calendar), 2)
        XCTAssertFalse(ReturnOverride.isReturn(recentLogs: logs, history: logs, asOf: asOf, calendar: calendar),
                       "a recent session among older ones is not a Return")
    }

    // MARK: - A rhythm of the user's own (ADR-0036)

    private func isReturn(sessionsDaysAgo days: [Int]) -> Bool {
        let logs = days.map { log(daysAgo: $0) }
        return ReturnOverride.isReturn(recentLogs: logs, history: logs, asOf: asOf, calendar: calendar)
    }

    /// Someone who trains on the same days of every week: `latestWeek` holds how many days ago each of the
    /// latest week's sessions was, and each earlier week repeats them 7 days further back. Built with plain
    /// loops because a `flatMap` over integer literals here is more than the compiler type-checks in time.
    private func weeklySessionsDaysAgo(_ latestWeek: [Int], weeks: Int) -> [Int] {
        var daysAgo: [Int] = []
        for week in 0..<weeks {
            for day in latestWeek { daysAgo.append(week * 7 + day) }
        }
        return daysAgo
    }

    /// Someone who trains every Monday is keeping their rhythm, not coming back (ADR-0036): a week since the
    /// last session is not a Return, nor is running three days late. A gap of one and a half times their
    /// usual week, 11 days, is, and so is missing a week (US-E06).
    func testAOnceAWeekRhythmIsAReturnOnlyAfterElevenDays() {
        XCTAssertFalse(isReturn(sessionsDaysAgo: weeklySessionsDaysAgo([7], weeks: 8)), "the next Monday")
        XCTAssertFalse(isReturn(sessionsDaysAgo: weeklySessionsDaysAgo([10], weeks: 8)), "three days late")
        XCTAssertTrue(isReturn(sessionsDaysAgo: weeklySessionsDaysAgo([11], weeks: 8)), "four days late")
        XCTAssertTrue(isReturn(sessionsDaysAgo: weeklySessionsDaysAgo([14], weeks: 8)), "a missed week")
    }

    /// Two or three sessions a week keep the week-long threshold: their usual gap is four days or less,
    /// whichever way their three- and four-day gaps fall in the logs.
    func testTwoOrThreeSessionsAWeekAreAReturnAfterAWeek() {
        let mondayThursday = weeklySessionsDaysAgo([0, 4], weeks: 8)
        let thursdayMonday = weeklySessionsDaysAgo([0, 3], weeks: 8)
        let mondayWednesdayFriday = weeklySessionsDaysAgo([0, 2, 4], weeks: 8)
        for (name, rhythm) in [
            ("Mondays and Thursdays", mondayThursday),
            ("Thursdays and Mondays", thursdayMonday),
            ("Mondays, Wednesdays and Fridays", mondayWednesdayFriday),
        ] {
            let logs = rhythm.map { log(daysAgo: $0) }
            XCTAssertEqual(ReturnOverride.returnGapDays(recentLogs: logs, history: logs, calendar: calendar), 7, name)
            XCTAssertFalse(isReturn(sessionsDaysAgo: rhythm.map { $0 + 6 }), "\(name): six days")
            XCTAssertTrue(isReturn(sessionsDaysAgo: rhythm.map { $0 + 7 }), "\(name): a week")
        }
    }

    /// A rhythm takes three session days: with two in the whole history, a week since the last one is a
    /// Return whatever the gap between them. Two sessions on one day are one session day.
    func testARhythmTakesThreeSessionDays() {
        XCTAssertTrue(isReturn(sessionsDaysAgo: [7, 14]))
        XCTAssertTrue(isReturn(sessionsDaysAgo: [7, 14, 14]))
        XCTAssertFalse(isReturn(sessionsDaysAgo: [7, 14, 21]))
    }

    /// One long break in the logs does not slow the rhythm it interrupted: two weeks of three sessions a
    /// week either side of 40 days off, all inside the engine's 70 days, are still a Return after a week.
    /// Their mean gap, over five days, would have made it nine.
    func testOneLongBreakDoesNotSlowTheRhythm() {
        let recent = weeklySessionsDaysAgo([7, 9, 11], weeks: 2)
        let earlier = recent.map { $0 + 51 }
        XCTAssertEqual(earlier.first! - recent.last!, 40)
        XCTAssertTrue(isReturn(sessionsDaysAgo: recent + earlier))
    }

    // MARK: - A rhythm slower than the window (ADR-0036, amended)

    /// Whether a session today is a Return for someone whose engine window holds the sessions `windowDaysAgo`
    /// and whose whole history adds the older sessions `olderDaysAgo`.
    private func isReturn(windowDaysAgo window: [Int], olderDaysAgo older: [Int]) -> Bool {
        let recent = window.map { log(daysAgo: $0) }
        return ReturnOverride.isReturn(
            recentLogs: recent,
            history: older.map { log(daysAgo: $0) } + recent,
            asOf: asOf,
            calendar: calendar
        )
    }

    /// Someone who trains every 28 days has at most two session days in the 70-day window, so the window
    /// alone shows no rhythm. Read from their latest three session days, their usual gap is 28 days, so the
    /// next session is a Return only after 42 days.
    func testEveryFourWeeksReadsItsRhythmFromTheHistory() {
        XCTAssertFalse(isReturn(windowDaysAgo: [28, 56], olderDaysAgo: [84, 112]), "on schedule")
        XCTAssertFalse(isReturn(windowDaysAgo: [41, 69], olderDaysAgo: [97, 125]), "13 days late")
        XCTAssertTrue(isReturn(windowDaysAgo: [42], olderDaysAgo: [70, 98]), "14 days late")
        XCTAssertEqual(
            ReturnOverride.usualGapDays(
                recentLogs: [log(daysAgo: 28), log(daysAgo: 56)],
                history: [28, 56, 84, 112].map { log(daysAgo: $0) },
                calendar: calendar
            ),
            28
        )
    }

    /// A break from a faster rhythm stays a Return when the window is sparse: three sessions a week, nine
    /// weeks away, one session back, and another three weeks later. The latest three session days are 2 and
    /// 63 days apart, and the lower middle gap, 2, keeps the week-long threshold.
    func testABreakFromAFasterRhythmIsStillAReturnWithASparseWindow() {
        let beforeTheBreak = weeklySessionsDaysAgo([84, 86, 88], weeks: 8)
        XCTAssertTrue(isReturn(windowDaysAgo: [21], olderDaysAgo: beforeTheBreak))
    }

    /// A window that shows a rhythm is read whole, as before: older history never moves its threshold, and
    /// the window's median, not its latest three session days, decides. Here the window's gaps are 1, 2, 28
    /// and 28 (usual gap 2, a Return after a week), while its latest three alone would read 28.
    func testAWindowWithThreeSessionDaysIgnoresTheOlderHistory() {
        XCTAssertTrue(isReturn(windowDaysAgo: [10, 38, 66, 68, 69], olderDaysAgo: []))
        XCTAssertTrue(isReturn(windowDaysAgo: [10, 38, 66, 68, 69], olderDaysAgo: [97, 125, 153]))
    }

    // MARK: - A last session older than the window (ADR-0036, amended 2026-12-18)

    /// The time since the last session is read from the whole history, so someone back after twelve weeks
    /// away from three sessions a week - their last session 87 days ago, before the engine's 70-day window -
    /// is coming back, exactly as they would be after three weeks. Someone with no rhythm on record (two
    /// session days in their whole history) is coming back after 100 days too.
    func testALastSessionOlderThanTheWindowIsStillAReturn() {
        XCTAssertTrue(isReturn(windowDaysAgo: [], olderDaysAgo: weeklySessionsDaysAgo([87, 89, 91], weeks: 12)))
        XCTAssertTrue(isReturn(windowDaysAgo: [], olderDaysAgo: [100, 103]))
        XCTAssertEqual(
            ReturnOverride.daysSinceLastSession(in: [87, 89, 91].map { log(daysAgo: $0) }, asOf: asOf, calendar: calendar),
            87
        )
    }

    /// A steady rhythm slower than the window is still the user's own rhythm once the gap is read from the
    /// whole history: every 80 days is not a Return 80 or 119 days after the last session, and is one at
    /// 120, one and a half times the usual gap.
    func testARhythmSlowerThanTheWindowKeepsItsOwnReturnGap() {
        XCTAssertFalse(isReturn(windowDaysAgo: [], olderDaysAgo: [80, 160, 240]), "on schedule")
        XCTAssertFalse(isReturn(windowDaysAgo: [], olderDaysAgo: [119, 199, 279]), "39 days late")
        XCTAssertTrue(isReturn(windowDaysAgo: [], olderDaysAgo: [120, 200, 280]), "40 days late")
    }

    // MARK: - Difficulty cap

    func testReturnPoolCapsDifficulty() {
        let pool = [
            exercise(id: "easy", difficulty: 1),
            exercise(id: "cap", difficulty: 2),
            exercise(id: "hard", difficulty: 4),
        ]
        let capped = ReturnOverride.returnPool(pool, isReturn: true)
        XCTAssertTrue(capped.allSatisfy { $0.difficulty <= ReturnOverride.returnMaxDifficulty })
        XCTAssertFalse(capped.contains { $0.id == "hard" }, "an over-cap movement is dropped on a Return")

        // Not a Return: the pool is untouched.
        XCTAssertEqual(ReturnOverride.returnPool(pool, isReturn: false).count, pool.count)
    }

    /// The cap must never empty the pool - it returns the uncapped pool rather than break generation.
    func testReturnPoolNeverEmptiesThePool() {
        let onlyHard = [exercise(id: "hard", difficulty: 5)]
        XCTAssertEqual(
            ReturnOverride.returnPool(onlyHard, isReturn: true).count, 1,
            "when nothing meets the cap the uncapped pool is returned rather than an empty one"
        )
    }

    // MARK: - Strength lead is structural (US-M01)

    // The Return no longer carries a pillar-lead override: since US-M01 the strength lead is structural
    // in `SessionAssembly` (every session builds a leading strength block), so `ReturnOverride.overridePlan`
    // was removed. The Return's contribution is the two gentleness rails - the difficulty cap (`returnPool`,
    // above) and the volume floor (`reentryScale`, below). The end-to-end proof that a Return leads
    // strength lives in `SessionAssemblyTests.testReturnLeadsWithStrength`.

    // MARK: - Re-entry Ramp scale

    /// A session `daysAgo` that was served as a Return.
    private func returnLog(daysAgo: Int) -> WorkoutLog {
        var log = log(daysAgo: daysAgo)
        log.wasReturn = true
        return log
    }

    /// A Return serves the gentle volume floor.
    func testReturnUsesFloorScale() {
        XCTAssertEqual(ReturnOverride.reentryScale(isReturn: true, recentLogs: []), ReturnOverride.reentryFloorScale)
        // Even with a ramp in progress, a fresh Return takes precedence and serves the floor.
        XCTAssertEqual(
            ReturnOverride.reentryScale(isReturn: true, recentLogs: [returnLog(daysAgo: 9), log(daysAgo: 8)]),
            ReturnOverride.reentryFloorScale
        )
    }

    /// The ramp's position is read from the logs: the sessions completed after the most recent Return
    /// count it down, it lasts exactly `rampSessions` sessions and then ends, and logs before the Return
    /// do not count.
    func testRampPositionCountsTheSessionsCompletedSinceTheReturn() {
        var logs = [log(daysAgo: 30), returnLog(daysAgo: 10)]
        var remaining = [ReturnOverride.rampSessionsRemaining(recentLogs: logs)]
        for daysAgo in [9, 8, 7, 6] {
            logs.append(log(daysAgo: daysAgo))
            remaining.append(ReturnOverride.rampSessionsRemaining(recentLogs: logs))
        }
        XCTAssertEqual(remaining, [3, 2, 1, 0, 0])
        XCTAssertEqual(ReturnOverride.rampSessionsRemaining(recentLogs: [log(daysAgo: 1)]), 0,
                       "with no Return in the logs there is no ramp")
        XCTAssertEqual(ReturnOverride.rampSessionsRemaining(recentLogs: logs + [returnLog(daysAgo: 2)]), 3,
                       "a later Return starts a fresh ramp")
    }

    /// A Recovery flow is not a session: it neither closes a gap nor uses up a Re-entry Ramp session,
    /// and it is never held as one.
    func testARecoveryFlowCountsTowardNoReturnRule() {
        let recovery = TrainingDayFixtures.recoveryLog(completedAt: date(daysAgo: 1))
        XCTAssertTrue(ReturnOverride.isReturn(recentLogs: [log(daysAgo: 10), recovery], history: [log(daysAgo: 10), recovery], asOf: asOf, calendar: calendar))
        XCTAssertEqual(ReturnOverride.daysSinceLastSession(in: [log(daysAgo: 10), recovery], asOf: asOf, calendar: calendar), 10)

        let ramp = [returnLog(daysAgo: 3), log(daysAgo: 2), recovery]
        XCTAssertEqual(ReturnOverride.rampSessionsRemaining(recentLogs: ramp), ReturnOverride.rampSessions - 1)
        XCTAssertFalse(ReturnOverride.splitHeld(ramp).held.contains { $0.id == recovery.id })
    }

    /// The ramp climbs from the floor back to neutral as its sessions are completed.
    func testRampScaleClimbsAsRemainingDecrements() {
        let three = ReturnOverride.rampScale(remaining: 3)
        let two = ReturnOverride.rampScale(remaining: 2)
        let one = ReturnOverride.rampScale(remaining: 1)
        let zero = ReturnOverride.rampScale(remaining: 0)

        XCTAssertEqual(three, ReturnOverride.reentryFloorScale, accuracy: 0.0001, "the ramp starts at the floor")
        XCTAssertEqual(zero, 1.0, accuracy: 0.0001, "the ramp ends at neutral")
        XCTAssertLessThan(three, two)
        XCTAssertLessThan(two, one)
        XCTAssertLessThan(one, zero)
    }

    func testReentryScaleUsesRampWhenActiveAndNotReturn() {
        let scale = ReturnOverride.reentryScale(isReturn: false, recentLogs: [returnLog(daysAgo: 3), log(daysAgo: 2)])
        XCTAssertEqual(scale, ReturnOverride.rampScale(remaining: 2), accuracy: 0.0001)
        XCTAssertLessThan(scale, 1.0, "an active ramp still holds volume below normal")
    }

    func testReentryScaleNeutralWithNoRampOrReturn() {
        XCTAssertEqual(ReturnOverride.reentryScale(isReturn: false, recentLogs: [log(daysAgo: 1)]),
                       AdaptiveOverload.neutralReentryScale)
        let finished = [returnLog(daysAgo: 4), log(daysAgo: 3), log(daysAgo: 2), log(daysAgo: 1)]
        XCTAssertEqual(ReturnOverride.reentryScale(isReturn: false, recentLogs: finished),
                       AdaptiveOverload.neutralReentryScale, "a finished ramp is neutral")
    }

    /// A held session - a Return, and the ramp sessions completed after it - never counts as capacity.
    /// A later Return cuts the earlier ramp short and starts its own, and once a ramp is over the
    /// sessions after it count as capacity again. The split reads the logs in time order, whatever
    /// order they arrive in.
    func testSplitHeldMarksEveryReturnAndItsRampSessions() {
        let preReturn = log(daysAgo: 40)
        let return1 = returnLog(daysAgo: 30)
        let ramp1 = log(daysAgo: 29)
        let return2 = returnLog(daysAgo: 20)
        let ramp2 = [19, 18, 17].map { log(daysAgo: $0) }
        let after = log(daysAgo: 16)

        let split = ReturnOverride.splitHeld([after, return2, preReturn] + ramp2 + [ramp1, return1])
        XCTAssertEqual(split.capacity.map(\.id), [preReturn.id, after.id])
        XCTAssertEqual(split.held.map(\.id), [return1.id, ramp1.id, return2.id] + ramp2.map(\.id))
        XCTAssertEqual(ReturnOverride.splitHeld([log(daysAgo: 2), log(daysAgo: 1)]).held.count, 0,
                       "with no Return in the logs nothing is held")
    }

    func testRampScaleClampsOutOfRange() {
        XCTAssertEqual(ReturnOverride.rampScale(remaining: 99), ReturnOverride.reentryFloorScale, accuracy: 0.0001,
                       "an over-range counter never over-eases past the floor")
        XCTAssertEqual(ReturnOverride.rampScale(remaining: -5), 1.0, accuracy: 0.0001,
                       "a negative counter is neutral")
    }
}
