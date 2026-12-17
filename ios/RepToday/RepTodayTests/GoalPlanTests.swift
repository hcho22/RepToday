import XCTest
@testable import RepToday

/// The Goal Plan (M5 of the goal plans PRD, ADR-0029): the validation tests VT-5.1 to VT-5.4 and VT-5.6,
/// plus the rules US-GP01 and US-GP04 set on which moves can be picked and when a plan pauses. Expected
/// dates and rungs are worked out by hand from the fixture's history and the published rep ranges.
final class GoalPlanTests: XCTestCase {
    private let calendar = GoalPlanFixtures.calendar
    private let asOf = GoalPlanFixtures.asOf

    private func plan(
        _ goal: String, for user: User, logs: [WorkoutLog], asOf: Date? = nil
    ) async throws -> GoalPlan {
        var user = user
        user.profile.goalExerciseId = goal
        let library = try await GoalPlanFixtures.library()
        return try XCTUnwrap(
            GoalPlan.make(for: user, logs: logs, library: library, asOf: asOf ?? self.asOf, calendar: calendar),
            "no plan for \(goal)"
        )
    }

    /// The plan as a reviewer reads it: `>` the rung the user is on, `*` the next checkpoint, `(locked)` a
    /// rung that needs the Strength Phase, `!` the goal.
    private func outline(_ plan: GoalPlan) -> [String] {
        plan.steps.map { step in
            switch step {
            case .rung(let rung, let isGoal, let isNext):
                return (rung.state == .current ? ">" : "") + (isNext ? "*" : "") + rung.displayName
                    + (rung.isLocked ? " (locked)" : "") + (isGoal ? "!" : "")
            case .strengthPhase(_, let isNext):
                return (isNext ? "*" : "") + "STRENGTH PHASE"
            }
        }
    }

    // MARK: - VT-5.1: no session reads a goal

    func testEverySessionIsIdenticalWithAndWithoutAGoal() async throws {
        let library = try await GoalPlanFixtures.library()
        let logs = GoalPlanFixtures.climber()
        let plain = GoalPlanFixtures.user()
        var withGoal = plain
        withGoal.profile.goalExerciseId = "push_one_arm"

        for minutes in [5, 10, 15, 20, 30] {
            // Every day, and `nil` for the one the Rotation picks.
            for day in [nil] + TrainingDay.rotation.map(Optional.some) {
                func session(_ user: User) -> [String] {
                    SessionAssembly.assemble(
                        requestedMinutes: minutes, user: user, library: library, recentLogs: logs,
                        trainingDay: day, asOf: asOf, calendar: calendar
                    ).blocks.flatMap { block in
                        block.exercises.map {
                            "\(block.title) \($0.exercise.id) \($0.sets)x\($0.reps ?? 0)/\($0.durationSeconds ?? 0)s rest \($0.restSeconds) \(String(describing: $0.role)) earned \($0.earnedReps ?? 0)/\($0.earnedDurationSeconds ?? 0)"
                        }
                    }
                }
                let expected = session(plain)
                XCTAssertFalse(expected.isEmpty, "\(minutes) min \(String(describing: day))")
                XCTAssertEqual(session(withGoal), expected, "\(minutes) min \(String(describing: day))")
            }
        }
    }

    // MARK: - VT-5.2: reached

    func testAGoalIsReachedOnlyByTheUsersOwnRung() async throws {
        let goal = "push_diamond"
        let user = GoalPlanFixtures.user()
        let before = GoalPlanFixtures.climber()

        // The move as the day's Practice Movement.
        let practiced = before + [GoalPlanFixtures.worked(goal, .push, at: 10, daysAgo: 0, role: .practice)]
        // The move prescribed and skipped, and a set the user marked "couldn't finish".
        let skipped = practiced + [GoalPlanFixtures.worked(goal, .push, at: 15, daysAgo: 0, skipped: true)]
        let unfinished = skipped + [GoalPlanFixtures.worked(goal, .push, at: 15, daysAgo: 0, couldNotFinish: true)]

        // The move inside a replayed Custom Workout, recorded by the player's own recorder.
        let logService = MockWorkoutLogService(logs: unfinished)
        let activities = InMemoryOutsideActivityService()
        let workout = CustomWorkout(
            id: UUID(), title: "Push again", note: "",
            steps: [CustomWorkoutStep(id: UUID(), name: "Diamond Push-Up", exerciseId: goal, sets: 4, reps: 15, seconds: nil, perSide: false, restSeconds: 30)],
            messageId: nil, proposalId: nil, createdAt: asOf, acceptedAt: asOf
        )
        let recorder = CustomWorkoutCompletionRecorder(
            workout: workout, library: try await GoalPlanFixtures.library(),
            outsideActivityService: activities, customWorkouts: InMemoryCustomWorkoutService(workouts: [workout])
        )
        try await recorder.recordCompletedSession(
            GoalPlanFixtures.worked(goal, .push, at: 15, daysAgo: 0), user: user, recentLogs: unfinished
        )
        let played = try await activities.activities(from: nil, to: nil)
        XCTAssertEqual(played.count, 1, "the replay was really recorded")
        let replayed = try await logService.workoutLogs(from: nil, to: nil)

        for (step, logs) in [("before", before), ("Practice", practiced), ("skipped", skipped), ("couldn't finish", unfinished), ("replay", replayed)] {
            let plan = try await plan(goal, for: user, logs: logs)
            guard case .climbing = plan.status else { return XCTFail("\(step) must not reach the goal: \(plan.status)") }
        }

        let done = GoalPlanFixtures.worked(goal, .push, at: 15, daysAgo: 0)
        let reached = try await plan(goal, for: user, logs: replayed + [done])
        XCTAssertEqual(reached.status, .reached(on: TrainingDayFixtures.date(daysAgo: 0)))

        // Doing it again later does not move the day it was reached.
        let later = GoalPlanFixtures.day(2026, 11, 20)
        let again = TrainingDayFixtures.log(done.exercises, completedAt: later)
        let stillReached = try await plan(goal, for: user, logs: replayed + [done, again], asOf: later)
        XCTAssertEqual(stillReached.status, .reached(on: TrainingDayFixtures.date(daysAgo: 0)))
    }

    // MARK: - VT-5.3: the date

    /// Wide Push-Up is cleared, so One-Legged Push-Up (15 to 30 in fives, 4 sessions) and one session of
    /// Diamond Push-Up are left: 5. The ladder was trained 4 times in the last 28 days, one session every 7
    /// days: 35 days. A week later with nothing trained, only 3 sessions are in the window, so the same 5
    /// take 47 days.
    func testTheDateFollowsTheClimbAndThePaceAndAMissedWeekOnlyMovesIt() async throws {
        let user = GoalPlanFixtures.user()
        let logs = GoalPlanFixtures.climber()
        let now = try await plan("push_diamond", for: user, logs: logs)
        XCTAssertEqual(now.status, .climbing(.around(GoalPlanFixtures.day(2026, 12, 15))))

        let aWeekLater = try await plan("push_diamond", for: user, logs: logs, asOf: GoalPlanFixtures.day(2026, 11, 17).addingTimeInterval(12 * 3600))
        XCTAssertEqual(aWeekLater.status, .climbing(.around(GoalPlanFixtures.day(2027, 1, 3))))
    }

    /// Supine Floor Row climbs 20, 25, 30: 3 sessions, 21 days. Beside it the Strength Phase waits on the
    /// squat side. Reverse Lunge, never trained, climbs 5, 10, 15 per side at the weekly goal's pace (2 sessions
    /// a week over the three-day Rotation, ADR-0037): 3 sessions, 32 days. The wall sit, at the 4 Legs Days in
    /// 28 days the history shows, clears sooner: 4 sessions, 28 days. Single-Arm Supine Floor Row opens only
    /// then and needs one session more: 35 days. A week later the missed week slows the rows and the wall sit
    /// to 3 sessions in 28 days, so Reverse Lunge clears soonest, in 32 days, and the row one 10 days on: 42.
    func testALockedGoalIsDatedAfterItsOpenRungsAndAMissedWeekOnlyMovesIt() async throws {
        let user = GoalPlanFixtures.user()
        let logs = GoalPlanFixtures.climber()
        let locked = try await plan("pull_floor_row_single_arm", for: user, logs: logs)
        XCTAssertEqual(locked.status, .climbing(.around(GoalPlanFixtures.day(2026, 12, 15))))

        let aWeekLater = try await plan("pull_floor_row_single_arm", for: user, logs: logs, asOf: GoalPlanFixtures.day(2026, 11, 17).addingTimeInterval(12 * 3600))
        XCTAssertEqual(aWeekLater.status, .climbing(.around(GoalPlanFixtures.day(2026, 12, 29))))
    }

    /// With no history the pace is the weekly goal: 2 sessions a week (ADR-0037) over a three-day Rotation bring
    /// the row ladder round 2 times in 21 days, and each of the two hinge ladders, which take turns, 2 times in
    /// 42. Wall Scapular Pull takes 4 sessions, 42 days, but the Strength Phase cannot be earned before a hinge
    /// ladder's first rung is cleared, 4 sessions and 84 days. Then one Supine Floor Row, 11 days: 95 days.
    func testANewUsersPaceIsTheWeeklyGoalAndALockedGoalWaitsForThePhase() async throws {
        let plan = try await plan("pull_floor_row", for: GoalPlanFixtures.user(level: .beginner), logs: [])
        XCTAssertEqual(plan.status, .climbing(.around(GoalPlanFixtures.day(2027, 2, 13))))
    }

    /// Every Foundation cleared, but only six weeks of history: the phase waits on its eighth week, the one
    /// from November 22 to 28. On its own the one session left would be dated November 16.
    func testALockedGoalWaitsForTheWeeksThePhaseNeeds() async throws {
        let cleared = GoalPlanFixtures.climber()
            + [GoalPlanFixtures.worked("squat_wall_sit", .squat, at: 60, daysAgo: 2, isHold: true)]
            + [GoalPlanFixtures.worked("pull_floor_row", .pull, at: 30, daysAgo: 1)]
        let plan = try await plan("pull_floor_row_single_arm", for: GoalPlanFixtures.user(), logs: cleared)
        // 18 days to November 28, then one session of a ladder trained 5 times in 28 days (6 days).
        XCTAssertEqual(plan.status, .climbing(.around(GoalPlanFixtures.day(2026, 12, 4))))
    }

    /// The Strength Phase needs every Foundation, so while Knees is flagged the squat side cannot be cleared
    /// and a date would be a guess.
    func testALockedGoalHasNoDateWhileAFlaggedAreaHoldsAFoundationBack() async throws {
        let plan = try await plan("push_one_arm", for: GoalPlanFixtures.user(injuries: ["knees"]), logs: GoalPlanFixtures.climber())
        XCTAssertEqual(plan.status, .climbing(.waiting(on: [.knees])))
    }

    /// The captain's answer (ADR-0033): Core comes only in sessions of 15 minutes or longer, so someone who
    /// has trained only shorter sessions lately is told so instead of given a date the Core line cannot meet.
    func testALockedGoalWaitsOnALongerSessionWhileRecentSessionsHoldNoCore() async throws {
        func sessions(minutes: Int) -> [WorkoutLog] {
            [9, 6, 3].map { daysAgo in
                TrainingDayFixtures.log(
                    [TrainingDayFixtures.station("push_standard", pattern: .push, value: 15, earned: 15)],
                    completedAt: TrainingDayFixtures.date(daysAgo: daysAgo),
                    requestedMinutes: minutes
                )
            }
        }
        let user = GoalPlanFixtures.user(level: .beginner)
        for minutes in [5, 10] {
            let short = try await plan("push_one_arm", for: user, logs: sessions(minutes: minutes))
            XCTAssertEqual(short.status, .climbing(.waitingOnCoreLength), "\(minutes) min")
        }
        let longer = try await plan("push_one_arm", for: user, logs: sessions(minutes: 15))
        XCTAssertNotEqual(longer.status, .climbing(.waitingOnCoreLength))
    }

    // MARK: - VT-5.4: the rungs

    func testTheRungsToAOneArmPushUpAtEveryLevel() async throws {
        let started = [GoalPlanFixtures.worked("push_standard", .push, at: 15, daysAgo: 1)]
        let expected: [FitnessLevel: [String]] = [
            .beginner: [
                ">Standard Push-Up", "*Wide Push-Up", "One-Legged Push-Up", "STRENGTH PHASE",
                "Diamond Push-Up (locked)", "Spider Push-Up (locked)", "Explosive Push-Up (locked)", "Burpee with Push-Up (locked)",
                "Archer Push-Up (locked)", "Assisted One-Arm Push-Up (locked)", "One-Arm Push-Up (locked)!",
            ],
            .intermediate: [
                ">Standard Push-Up", "*Wide Push-Up", "One-Legged Push-Up", "Diamond Push-Up", "Spider Push-Up",
                "Explosive Push-Up", "Burpee with Push-Up", "STRENGTH PHASE",
                "Archer Push-Up (locked)", "Assisted One-Arm Push-Up (locked)", "One-Arm Push-Up (locked)!",
            ],
            .advanced: [
                ">Standard Push-Up", "*Wide Push-Up", "One-Legged Push-Up", "Diamond Push-Up", "Spider Push-Up",
                "Explosive Push-Up", "Burpee with Push-Up", "Archer Push-Up", "STRENGTH PHASE",
                "Assisted One-Arm Push-Up (locked)", "One-Arm Push-Up (locked)!",
            ],
        ]
        for (level, rungs) in expected {
            let plan = try await plan("push_one_arm", for: GoalPlanFixtures.user(level: level), logs: started)
            XCTAssertEqual(outline(plan), rungs, "\(level)")
        }

        // Once the Strength Phase is earned there is nothing left to unlock.
        let strong = try await plan("push_one_arm", for: GoalPlanFixtures.user(level: .beginner, phase: .strength), logs: started)
        XCTAssertFalse(outline(strong).contains { $0.contains("STRENGTH") || $0.contains("locked") }, "\(outline(strong))")
        XCTAssertEqual(strong.steps.count, 10)
    }

    /// The session that clears Standard Push-Up moves Today to Wide Push-Up, and the plan moves with it: the
    /// cleared rung leaves the plan, Wide Push-Up is where the user is and One-Legged Push-Up is next.
    func testAfterARungClearsThePlanStandsOnTheRungTodayServes() async throws {
        // Four 10-minute Push Days as the app records them: served at 10 with Earned Reps 15, rated just right.
        let cleared = [22, 15, 8, 1].map { daysAgo in
            TrainingDayFixtures.log(
                [TrainingDayFixtures.station("push_standard", pattern: .push, value: 10, earned: 15)],
                completedAt: TrainingDayFixtures.date(daysAgo: daysAgo),
                requestedMinutes: 10
            )
        }
        let plan = try await plan("push_one_arm", for: GoalPlanFixtures.user(level: .beginner), logs: cleared)
        XCTAssertEqual(outline(plan), [
            ">Wide Push-Up", "*One-Legged Push-Up", "STRENGTH PHASE",
            "Diamond Push-Up (locked)", "Spider Push-Up (locked)", "Explosive Push-Up (locked)", "Burpee with Push-Up (locked)",
            "Archer Push-Up (locked)", "Assisted One-Arm Push-Up (locked)", "One-Arm Push-Up (locked)!",
        ])
    }

    /// A user on the last rung their level gets: the Strength Phase is what comes next.
    func testTheStrengthPhaseIsTheNextCheckpointWhenTheNextRungNeedsIt() async throws {
        let logs = [GoalPlanFixtures.worked("push_one_leg", .push, at: 15, daysAgo: 1)]
        let plan = try await plan("push_diamond", for: GoalPlanFixtures.user(level: .beginner), logs: logs)
        XCTAssertEqual(outline(plan), [">One-Legged Push-Up", "*STRENGTH PHASE", "Diamond Push-Up (locked)!"])
    }

    // MARK: - US-GP01: choices

    func testThePickerOffersEachLinesTopMoveFirstAndNeverAMoveTheUserHas() async throws {
        let library = try await GoalPlanFixtures.library()
        let fresh = GoalChoices.make(for: GoalPlanFixtures.user(level: .beginner), logs: [], library: library)
        XCTAssertEqual(fresh.topMoves.map(\.displayName), [
            "One-Arm Push-Up", "Single-Arm Supine Floor Row", "Pistol Squat", "Long-Lever Single-Leg Bridge", "L-Sit",
        ])

        let climber = GoalChoices.make(for: GoalPlanFixtures.user(), logs: GoalPlanFixtures.climber(), library: library)
        let offered = Set((climber.topMoves + climber.others).map(\.exerciseId))
        XCTAssertTrue(offered.isDisjoint(with: [
            "push_standard", "push_wide", "pull_wall_scapular_pull", "pull_floor_row", "squat_wall_sit", "hinge_glute_bridge", "core_forearm_plank",
        ]), "moves the user has done as their own rung")
        XCTAssertTrue(offered.isSuperset(of: ["push_one_leg", "push_diamond", "squat_bodyweight", "core_side_plank"]), "harder rungs are all there")
        let withdrawn = Set(library.filter(MovementAccess.isWithdrawn).map(\.id))
        XCTAssertTrue(offered.isDisjoint(with: withdrawn))
    }

    // MARK: - US-GP04: paused

    func testAGoalOnALadderAnInjuryLeavesOutIsPausedAndKept() async throws {
        let user = GoalPlanFixtures.user(injuries: ["wrists"])
        let paused = try await plan("push_one_arm", for: user, logs: GoalPlanFixtures.climber())
        XCTAssertEqual(paused.status, .paused([.wrists]))
        XCTAssertEqual(paused.goalId, "push_one_arm")
        let other = try await plan("squat_bodyweight", for: user, logs: GoalPlanFixtures.climber())
        guard case .climbing = other.status else { return XCTFail("wrists leave squats alone: \(other.status)") }
    }

    // MARK: - VT-5.6: the goal syncs

    func testAGoalSetOnOneDeviceIsTheSameOnTheOther() async throws {
        let server = FakeAccountServer()
        let phone = SyncTestStack(), tablet = SyncTestStack()
        let phoneSync = phone.engine(server), tabletSync = tablet.engine(server)
        try await phone.users.save(SyncFixtures.user())
        try await phoneSync.sync()
        try await tabletSync.sync()
        let beforeGoal = try await tablet.users.currentUser()
        XCTAssertNotNil(beforeGoal)
        XCTAssertNil(beforeGoal?.profile.goalExerciseId)

        try await phone.users.saveGoal("push_one_arm")
        try await phoneSync.sync()
        try await tabletSync.sync()
        let onTablet = try await tablet.users.currentUser()
        XCTAssertEqual(onTablet?.profile.goalExerciseId, "push_one_arm")

        try await tablet.users.saveGoal(nil)
        try await tabletSync.sync()
        try await phoneSync.sync()
        let onPhone = try await phone.users.currentUser()
        XCTAssertNotNil(onPhone)
        XCTAssertNil(onPhone?.profile.goalExerciseId, "removing it on one device removes it on the other")
    }

    /// A profile stored before goals existed still opens, with no goal.
    func testAProfileStoredBeforeGoalsDecodesWithoutOne() throws {
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(GoalPlanFixtures.user().profile)) as? [String: Any])
        json["goalExerciseId"] = nil
        let decoded = try JSONDecoder().decode(UserProfile.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(decoded.goalExerciseId)
        XCTAssertEqual(decoded.fitnessLevel, .intermediate)
    }

    /// Intent (ADR-0037): the Goal Plan's Strength step says what holds the bar: two sessions a week.
    func testTheStrengthStepSaysTwoSessionsAWeekHoldsTheBar() {
        let progress = PhaseProgress(activeWeeks: 10, requiredWeeks: 8, currentScore: 78, scoreThreshold: 80, foundations: [])
        XCTAssertEqual(
            GoalPlanCopy.missing(progress),
            ["Session consistency: 78, building toward 80. 2 sessions a week holds the bar."]
        )
    }

    /// Intent (ADR-0037): the Strength date assumes the user meets their weekly goal, now 2. Nine weeks of
    /// Mondays and Thursdays that clear every foundation leave only the phase between the user and Single-Arm
    /// Supine Floor Row: under the goal of 2 the score already holds the bar, so the date is the ladder's own,
    /// while under the earlier goal of 3 the same history scores 59 and waits 11 days more for the score. The
    /// plan reads the goal twice, for today's reading and for the weeks still owed, and either one moves the date.
    func testTheStrengthDateReadsTheTwoSessionWeek() async throws {
        let library = try await GoalPlanFixtures.library()
        let twiceAWeek = (0..<9).flatMap { weeksBack in
            [1, 5].map { daysAgo in
                TrainingDayFixtures.log(
                    [
                        TrainingDayFixtures.station("push_wide", pattern: .push, value: 30, earned: 30),
                        TrainingDayFixtures.station("pull_floor_row", pattern: .pull, value: 30, earned: 30),
                        TrainingDayFixtures.station("squat_wall_sit", pattern: .squat, value: 60, earned: 60, isHold: true),
                        TrainingDayFixtures.station("hinge_glute_bridge", pattern: .hinge, value: 30, earned: 30),
                        TrainingDayFixtures.station("core_forearm_plank", pattern: .core, role: .core, value: 60, earned: 60, isHold: true),
                    ],
                    completedAt: TrainingDayFixtures.date(daysAgo: daysAgo + 7 * weeksBack),
                    requestedMinutes: 20
                )
            }
        }
        func date(goal: Int) async throws -> Date {
            var user = GoalPlanFixtures.user()
            user.consistency.weeklyGoal = goal
            let plan = try await plan("pull_floor_row_single_arm", for: user, logs: twiceAWeek)
            guard case .climbing(.around(let date)) = plan.status else {
                XCTFail("goal \(goal): \(plan.status)")
                return .distantPast
            }
            return date
        }
        let underTwo = try await date(goal: 2)
        let underThree = try await date(goal: 3)
        XCTAssertLessThan(underTwo, underThree)
    }
}

