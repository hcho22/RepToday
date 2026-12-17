import XCTest
@testable import RepToday

/// Tests the post-session recorder (US-L01): the seam the player calls when a session completes.
///
/// It must durably write the `WorkoutLog`, refresh the forgiving Consistency Score onto the user
/// (US-H01), and drive the cold-start handoff (US-G04) - advancing the user's cold-start state and
/// clearing the now-inert policy contract once cold-start retires. These tests drive it with in-memory
/// stores and a fixed clock so every effect is observable and deterministic.
final class SessionCompletionServiceTests: XCTestCase {

    private let now = Date(timeIntervalSinceReferenceDate: 760_000_000)

    // MARK: - Fixtures

    private func makeUser(sessionsLogged: Int = 0, active: Bool = true, weeklyGoal: Int = 3) -> User {
        var user = MockPersistence.sampleUser
        user.id = "u1"
        user.coldStart = User.ColdStart(sessionsLogged: sessionsLogged, active: active)
        user.consistency = Consistency(
            weeklyGoal: weeklyGoal, score: 0, workoutsThisWeek: 0,
            longestChain: 0, totalWorkoutsCompleted: 0, totalMinutesExercised: 0
        )
        return user
    }

    private func makeLog(durationMinutes: Int = 14, requestedMinutes: Int = 20, wasReturn: Bool = false) -> WorkoutLog {
        WorkoutLog(
            id: UUID(),
            workoutId: UUID(),
            completedAt: now,
            requestedMinutes: requestedMinutes,
            durationMinutes: durationMinutes,
            wasReturn: wasReturn,
            shape: .blend,
            focusPillar: nil,
            perceivedDifficulty: nil,
            exercises: [
                LoggedExercise(
                    id: UUID(), exerciseId: "push_up", pillar: .strength, movementPattern: .push,
                    completedSets: [CompletedSet(reps: 12, durationSeconds: nil)], skipped: false
                )
            ]
        )
    }

    private func makeService(
        logService: MockWorkoutLogService,
        userService: MockUserService,
        store: InMemorySessionPolicyStore,
        phaseService: any PhaseServiceProtocol = StubPhaseService(earned: .discipline),
        healthKitService: (any HealthKitServiceProtocol)? = nil
    ) -> SessionCompletionService {
        SessionCompletionService(
            workoutLogService: logService,
            userService: userService,
            consistencyService: ConsistencyScoreService(now: { self.now }),
            phaseService: phaseService,
            policyStore: store,
            healthKitService: healthKitService
        )
    }

    /// A HealthKit spy that records the sessions written to Health and can be made to fail, so the tests
    /// can assert the mirror fires (US-N03) and that a HealthKit failure never disrupts the completion.
    private final class SpyHealthKitService: HealthKitServiceProtocol {
        private(set) var written: [(log: WorkoutLog, user: User)] = []
        var shouldThrow = false

        func authorizationStatus() async throws -> HealthKitAuthorizationStatus { .sharingAuthorized }
        func requestAuthorization() async throws -> HealthKitAuthorizationStatus { .sharingAuthorized }
        func saveWorkoutLog(_ log: WorkoutLog, user: User) async throws {
            if shouldThrow { throw NSError(domain: "health", code: 1) }
            written.append((log, user))
        }
    }

    // MARK: - Log write

    /// The completed session is written to the log service verbatim - the durable record (US-L01).
    func testRecordWritesLog() async throws {
        let logService = MockWorkoutLogService()
        let service = makeService(logService: logService, userService: MockUserService(user: makeUser()), store: InMemorySessionPolicyStore())
        let log = makeLog(durationMinutes: 14, requestedMinutes: 20)

        try await service.recordCompletedSession(log, user: makeUser(), recentLogs: [])

        let saved = try await logService.workoutLogs(from: nil, to: nil)
        XCTAssertEqual(saved.count, 1)
        XCTAssertEqual(saved.first?.requestedMinutes, 20)
        XCTAssertEqual(saved.first?.durationMinutes, 14, "the completed - not requested - duration is recorded")
    }

    // MARK: - Consistency refresh (US-H01)

    /// The forgiving Consistency Score is refreshed onto the user aggregate over the full persisted
    /// history (which now includes the just-saved log), counting the new session exactly once.
    func testRecordRefreshesConsistency() async throws {
        let userService = MockUserService(user: makeUser())
        let service = makeService(logService: MockWorkoutLogService(), userService: userService, store: InMemorySessionPolicyStore())

        try await service.recordCompletedSession(makeLog(), user: makeUser(), recentLogs: [])

        let saved = try await userService.currentUser()
        XCTAssertEqual(saved?.consistency.totalWorkoutsCompleted, 1, "the new session counts exactly once")
        XCTAssertGreaterThan(saved?.consistency.score ?? 0, 0, "showing up moves the score off zero")
    }

    /// Intent (ADR-0037): a stored goal of 3 from before the two-session week reads as 2 when it is decoded, and
    /// the next completed session saves the record under the current rule, so the account's copy moves too.
    func testTheNextSessionSavesAStoredGoalOf3AsTwoUnderTheCurrentRule() async throws {
        var user = makeUser()
        user.consistency = try JSONDecoder().decode(
            Consistency.self,
            from: Data(#"{"weeklyGoal":3,"score":67,"workoutsThisWeek":0,"longestChain":0,"totalWorkoutsCompleted":0,"totalMinutesExercised":0}"#.utf8)
        )
        let userService = MockUserService(user: user)
        let service = makeService(logService: MockWorkoutLogService(), userService: userService, store: InMemorySessionPolicyStore())

        try await service.recordCompletedSession(makeLog(), user: user, recentLogs: [])

        let saved = try await userService.currentUser()
        let json = try XCTUnwrap(String(data: JSONEncoder().encode(try XCTUnwrap(saved).consistency), encoding: .utf8))
        XCTAssertTrue(json.contains(#""weeklyGoal":2"#), json)
        XCTAssertTrue(json.contains(#""weeklyGoalRevision":1"#), json)
    }

    // MARK: - Earned-phase transition

    /// Completion evaluates the settled history *before* the session it just wrote - that session's own
    /// log waits for its rating and "couldn't finish" marks (ADR-0011) - and persists a phase that
    /// history earned on the same user aggregate downstream session generation reads.
    func testRecordEvaluatesTheSettledHistoryAndPersistsNewlyEarnedStrengthPhase() async throws {
        let priorLog = makeLog()
        let completedLog = makeLog()
        let logService = MockWorkoutLogService(logs: [priorLog])
        let userService = MockUserService(user: makeUser())
        let phaseService = RecordingPhaseService(earned: .strength)
        let service = makeService(
            logService: logService,
            userService: userService,
            store: InMemorySessionPolicyStore(),
            phaseService: phaseService
        )

        try await service.recordCompletedSession(completedLog, user: makeUser(), recentLogs: [])

        let saved = try await userService.currentUser()
        XCTAssertEqual(saved?.phase, .strength, "the earned phase is durable on the user aggregate")
        let evaluatedLogs = await phaseService.evaluatedLogs
        XCTAssertEqual(evaluatedLogs.map(\.id), [priorLog.id], "the just-completed session is not evaluated yet")
    }

    /// Once the completion screen closes, `recordEarnedPhase` evaluates the full history - now including
    /// the session with its final rating and marks - and persists a newly earned phase.
    func testRecordEarnedPhaseEvaluatesTheFullHistoryIncludingTheSession() async throws {
        let priorLog = makeLog()
        let completedLog = makeLog()
        let logService = MockWorkoutLogService(logs: [priorLog])
        let userService = MockUserService(user: makeUser())
        let phaseService = RecordingPhaseService(earned: .strength)
        let service = makeService(
            logService: logService,
            userService: userService,
            store: InMemorySessionPolicyStore(),
            phaseService: phaseService
        )
        try await logService.save(completedLog)

        try await service.recordEarnedPhase()

        let saved = try await userService.currentUser()
        XCTAssertEqual(saved?.phase, .strength)
        let evaluatedLogs = await phaseService.evaluatedLogs
        XCTAssertEqual(Set(evaluatedLogs.map(\.id)), Set([priorLog.id, completedLog.id]))
    }

    /// ADR-0011 end to end, through the real player, completion service and `PhaseEvaluatorService`: a
    /// sustained Discipline user clears their last Foundation entry rung this session, rates it "too
    /// hard" and taps that move as not finished, so the Strength Phase is not earned - neither at
    /// completion nor when the completion screen closes. The control plays the same session rated "just
    /// right" and earns it, so the fixture really is one cleared rung away.
    func testTappedLastFoundationRungDoesNotEarnStrength() async throws {
        let tapped = try await phaseAfterClearingLastFoundationRung { player, rungId in
            player.rate(.tooHard)
            player.toggleCouldNotFinish(rungId)
        }
        XCTAssertEqual(tapped, .discipline, "a move marked couldn't finish never clears its Foundation line")

        let control = try await phaseAfterClearingLastFoundationRung { player, _ in
            player.rate(.justRight)
        }
        XCTAssertEqual(control, .strength, "the same session, finished, earns the Strength Phase")
    }

    /// The Re-entry Ramp runs its documented sessions on the real completion path and then ends, though
    /// the stored policy still records the ramp the Programmer seeded at the Return (nothing counts it
    /// down). A beginner who last finished 4 x 20 squats at 20 earned returns after a 20-day gap with 25
    /// earned; each day the engine assembles a Legs Day from the stored logs, the player plays it to the
    /// end, the user rates it too easy, and the completion service writes the log. The Return and the
    /// three ramp sessions serve under Earned Reps (scaled 0.7, 0.7, 0.8 and 0.9, at least a step under)
    /// while each log records the Earned Reps it was built from, so "too easy" still climbs them a step -
    /// here to the top of the beginner range. Once the ramp ends the squat is served at its Earned Reps.
    func testReentryRampRunsItsSessionsThroughCompletionThenTheClimbResumes() async throws {
        let library = try await MockExerciseService().exercises()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        var user = MockPersistence.sampleUser
        user.profile.fitnessLevel = .beginner
        user.coldStart = User.ColdStart(sessionsLogged: 10, active: false)
        let preReturn = WorkoutLog(
            id: UUID(), workoutId: UUID(), completedAt: calendar.date(byAdding: .day, value: -20, to: now)!,
            requestedMinutes: 20, durationMinutes: 20, wasReturn: false, shape: .blend, focusPillar: nil,
            perceivedDifficulty: .justRight,
            exercises: [LoggedExercise(
                id: UUID(), exerciseId: "squat_bodyweight", pillar: .strength, movementPattern: .squat,
                completedSets: Array(repeating: CompletedSet(reps: 20, durationSeconds: nil), count: 4), skipped: false,
                role: .main, earnedReps: 20
            )]
        )
        let logService = MockWorkoutLogService(logs: [preReturn])
        let service = makeService(logService: logService, userService: MockUserService(user: user), store: InMemorySessionPolicyStore())
        var policy = SessionPolicy.default
        policy.varietyWindow = 0
        policy.reentry = SessionPolicy.Reentry(rampSessionsRemaining: ReturnOverride.rampSessions)

        var served: [Int] = []
        var earned: [Int] = []
        var returns: [Bool] = []
        for day in 0..<6 {
            let asOf = calendar.date(byAdding: .day, value: day, to: now)!
            let logs = try await logService.workoutLogs(from: nil, to: nil)
            let workout = SessionAssembly.assemble(
                requestedMinutes: 30, user: user, library: library, recentLogs: logs,
                sessionPolicy: policy, trainingDay: .legs, asOf: asOf, calendar: calendar
            )
            let squat = try XCTUnwrap(workout.blocks.flatMap(\.exercises).first { $0.exercise.id == "squat_bodyweight" })
            served.append(try XCTUnwrap(squat.reps))
            earned.append(try XCTUnwrap(squat.earnedReps))
            returns.append(workout.wasReturn)

            let player = ActiveSessionViewModel(
                workout: workout, user: user, recentLogs: logs, completionService: service, now: { asOf },
                cuePlayer: SilentCuePlayer(), voiceOverActive: { false }
            )
            player.start()
            while !player.isComplete { player.completeSet() }
            player.rate(.tooEasy)
            player.recordSessionEnd()
            await player.completionTask?.value
        }

        XCTAssertEqual(returns, [true, false, false, false, false, false])
        XCTAssertEqual(earned, [25, 30, 30, 30, 30, 30], "too easy climbs a step, held at the beginner top")
        XCTAssertEqual(served, [15, 20, 20, 25, 30, 30],
                       "held under Earned Reps through the Return and ramp, then served at them once it ends")
    }

    /// Plays one session of the push line's entry rung at the top of the user's range for a user whose
    /// history already clears every other Foundation line with sustained consistency, runs
    /// `onCompletionScreen` on the finished player, closes the completion screen, and returns the
    /// persisted phase once every write has landed.
    private func phaseAfterClearingLastFoundationRung(
        onCompletionScreen: (ActiveSessionViewModel, String) -> Void
    ) async throws -> Phase {
        let exerciseService = try MockExerciseService()
        let library = try await exerciseService.exercises()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let asOf = now

        let pushLine = try XCTUnwrap(StrengthFoundation.push.lines.first)
        let rung = try XCTUnwrap(pushLine.countingExercises(in: library).first { !$0.isHold })

        let sustained = (0..<10).flatMap { week in
            (0..<3).map { day in
                WorkoutLog(
                    id: UUID(), workoutId: UUID(),
                    completedAt: calendar.date(byAdding: .day, value: -(week * 7 + day + 1), to: asOf)!,
                    requestedMinutes: 15, durationMinutes: 15, wasReturn: false,
                    shape: .singleFocus, focusPillar: .strength, perceivedDifficulty: nil, exercises: []
                )
            }
        }
        let otherLinesCleared = StrengthFoundation.allLines.filter { $0.foundation != .push }.compactMap { line -> WorkoutLog? in
            guard let entry = line.countingExercises(in: library).first else { return nil }
            return WorkoutLog(
                id: UUID(), workoutId: UUID(),
                completedAt: calendar.date(byAdding: .day, value: -1, to: asOf)!,
                requestedMinutes: 20, durationMinutes: 20, wasReturn: false,
                shape: .singleFocus, focusPillar: .strength, perceivedDifficulty: nil,
                exercises: [LoggedExercise(
                    id: UUID(), exerciseId: entry.id, pillar: entry.pillar, movementPattern: line.pattern,
                    completedSets: Array(repeating: CompletedSet(reps: 1000, durationSeconds: 1000), count: 5),
                    skipped: false
                )]
            )
        }

        var user = MockPersistence.sampleUser
        user.phase = .discipline
        // Clearing a rung takes four sets at the top of the user's range, prescribed at Earned Reps that
        // have themselves reached it (`RepGrammar.isAdvancementMet`).
        let top = RepGrammar.earnedRange(for: rung, level: user.profile.fitnessLevel).upperBound
        let userService = MockUserService(user: user)
        let service = SessionCompletionService(
            workoutLogService: MockWorkoutLogService(logs: sustained + otherLinesCleared),
            userService: userService,
            consistencyService: ConsistencyScoreService(now: { asOf }),
            phaseService: PhaseEvaluatorService(exerciseService: exerciseService, now: { asOf }, calendar: calendar),
            policyStore: InMemorySessionPolicyStore()
        )
        let workout = Workout(
            id: UUID(), createdAt: asOf, shape: .singleFocus, focusPillar: .strength,
            requestedMinutes: 15, wasReturn: false,
            blocks: [WorkoutBlock(id: UUID(), title: "Strength", category: .strength, exercises: [
                PrescribedExercise(
                    id: UUID(), exercise: rung, sets: RepGrammar.setsPerStation, reps: top,
                    durationSeconds: nil, restSeconds: 15, role: .main, earnedReps: top
                )
            ])]
        )
        let player = ActiveSessionViewModel(
            workout: workout, user: user, completionService: service, now: { asOf },
            cuePlayer: SilentCuePlayer(), voiceOverActive: { false }
        )
        player.start()
        while !player.isComplete { player.completeSet() }
        await player.completionTask?.value
        let atCompletion = try await userService.currentUser()
        XCTAssertEqual(atCompletion?.phase, .discipline, "the session's own log is not evaluated before its rating")

        onCompletionScreen(player, rung.id)
        player.recordSessionEnd()
        await player.completionTask?.value
        let afterClose = try await userService.currentUser()
        return try XCTUnwrap(afterClose?.phase)
    }

    /// Strength is an earned milestone, not a rolling label: later completion processing skips phase
    /// evaluation once it is current and can never overwrite it with Discipline.
    func testRecordNeverReevaluatesOrDowngradesPersistedStrength() async throws {
        var strengthUser = makeUser()
        strengthUser.phase = .strength
        let userService = MockUserService(user: strengthUser)
        let phaseService = RecordingPhaseService(earned: .discipline)
        let service = makeService(
            logService: MockWorkoutLogService(),
            userService: userService,
            store: InMemorySessionPolicyStore(),
            phaseService: phaseService
        )

        try await service.recordCompletedSession(makeLog(), user: strengthUser, recentLogs: [])

        let saved = try await userService.currentUser()
        XCTAssertEqual(saved?.phase, .strength)
        let phaseCallCount = await phaseService.phaseCallCount
        XCTAssertEqual(phaseCallCount, 0, "a current earned phase needs no reevaluation")
    }

    // MARK: - Cold-start handoff (US-G04)

    /// Recording a completed session advances the user's cold-start counter.
    func testRecordAdvancesColdStart() async throws {
        let userService = MockUserService(user: makeUser(sessionsLogged: 1, active: true))
        let service = makeService(logService: MockWorkoutLogService(), userService: userService, store: InMemorySessionPolicyStore())

        try await service.recordCompletedSession(makeLog(), user: makeUser(sessionsLogged: 1, active: true), recentLogs: [])

        let saved = try await userService.currentUser()
        XCTAssertEqual(saved?.coldStart.sessionsLogged, 2)
        XCTAssertTrue(saved?.coldStart.active ?? false, "still in the cold-start window below the threshold")
    }

    /// A Recovery flow is not a session: it neither advances nor retires cold-start, even one below the
    /// threshold, and the stored contract survives it.
    func testARecoveryFlowNeverAdvancesColdStart() async throws {
        let store = InMemorySessionPolicyStore()
        try await store.save(.seeded(forFitnessLevel: .beginner), for: "u1")
        let user = makeUser(sessionsLogged: ColdStartHandoff.handoffThreshold - 1, active: true)
        let userService = MockUserService(user: user)
        let service = makeService(logService: MockWorkoutLogService(), userService: userService, store: store)

        try await service.recordCompletedSession(
            TrainingDayFixtures.recoveryLog(completedAt: TrainingDayFixtures.asOf),
            user: user,
            recentLogs: []
        )

        let saved = try await userService.currentUser()
        XCTAssertEqual(saved?.coldStart.sessionsLogged, ColdStartHandoff.handoffThreshold - 1)
        XCTAssertTrue(saved?.coldStart.active ?? false)
        let savedPolicy = try await store.policy(for: "u1")
        XCTAssertNotNil(savedPolicy?.coldStartContract)
    }

    /// The session that reaches the handoff threshold retires cold-start on the user *and* clears the
    /// now-inert cold-start contract from the stored policy (US-G04), so the engine runs the plain
    /// pipeline from the next open.
    func testRecordRetiresColdStartAndReconcilesPolicy() async throws {
        let store = InMemorySessionPolicyStore()
        try await store.save(.seeded(forFitnessLevel: .beginner), for: "u1")
        // One below the threshold (5), so this completed session flips cold-start off.
        let user = makeUser(sessionsLogged: ColdStartHandoff.handoffThreshold - 1, active: true)
        let userService = MockUserService(user: user)
        let service = makeService(logService: MockWorkoutLogService(), userService: userService, store: store)

        try await service.recordCompletedSession(makeLog(), user: user, recentLogs: [])

        let savedUser = try await userService.currentUser()
        XCTAssertEqual(savedUser?.coldStart.sessionsLogged, ColdStartHandoff.handoffThreshold)
        XCTAssertFalse(savedUser?.coldStart.active ?? true, "cold-start retires at the threshold")

        let savedPolicy = try await store.policy(for: "u1")
        XCTAssertNil(savedPolicy?.coldStartContract, "the retired contract is cleared from the stored policy")
    }

    /// While cold-start is still active, the policy is left untouched (the handoff is a no-op on it),
    /// so the contract that drives the First-Week overrides survives.
    func testRecordKeepsContractWhileColdStartActive() async throws {
        let store = InMemorySessionPolicyStore()
        try await store.save(.seeded(forFitnessLevel: .beginner), for: "u1")
        let user = makeUser(sessionsLogged: 1, active: true)
        let service = makeService(logService: MockWorkoutLogService(), userService: MockUserService(user: user), store: store)

        try await service.recordCompletedSession(makeLog(), user: user, recentLogs: [])

        let savedPolicy = try await store.policy(for: "u1")
        XCTAssertNotNil(savedPolicy?.coldStartContract, "an active cold-start keeps its contract")
    }

    // MARK: - Freshest-user read (second-writer safety)

    /// The user aggregate has a second writer - the on-open reprogram (US-J02/US-F03) can persist a
    /// learned `user.duration` between the Ready-Screen snapshot and session completion. The recorder
    /// must read-modify-write from the *freshest* persisted user, not the stale snapshot, so that
    /// learned duration survives rather than being clobbered.
    func testRecordPreservesDurationWrittenAfterSnapshot() async throws {
        let snapshot = makeUser()
        // The reprogram persisted a shorter learned default after the snapshot was captured.
        var fresher = snapshot
        fresher.duration = User.Duration(defaultMinutes: 10, onboardingSeedMinutes: 20, completedDurationEWMA: 11)
        let userService = MockUserService(user: fresher)
        let service = makeService(logService: MockWorkoutLogService(), userService: userService, store: InMemorySessionPolicyStore())

        try await service.recordCompletedSession(makeLog(), user: snapshot, recentLogs: [])

        let saved = try await userService.currentUser()
        XCTAssertEqual(saved?.duration.defaultMinutes, 10, "the learned duration written after the snapshot is preserved, not clobbered")
        XCTAssertEqual(saved?.duration.completedDurationEWMA, 11)
    }

    // MARK: - Perceived-difficulty rating (US-L02)

    /// The rating is written onto the existing log by its stable id (an upsert, not a second record),
    /// and it does not re-run the cold-start handoff - the counter the completion write already advanced
    /// stays put, so a rating given afterward never double-advances cold-start.
    func testRecordPerceivedDifficultyUpdatesLogInPlace() async throws {
        let logService = MockWorkoutLogService()
        let userService = MockUserService(user: makeUser(sessionsLogged: 1, active: true))
        let service = makeService(logService: logService, userService: userService, store: InMemorySessionPolicyStore())
        let log = makeLog()

        try await service.recordCompletedSession(log, user: makeUser(sessionsLogged: 1, active: true), recentLogs: [])
        try await service.recordPerceivedDifficulty(.tooHard, forLog: log)

        let saved = try await logService.workoutLogs(from: nil, to: nil)
        XCTAssertEqual(saved.count, 1, "the rating updates the same record rather than writing a second log")
        XCTAssertEqual(saved.first?.id, log.id)
        XCTAssertEqual(saved.first?.perceivedDifficulty, .tooHard)

        let savedUser = try await userService.currentUser()
        XCTAssertEqual(savedUser?.coldStart.sessionsLogged, 2, "rating does not re-advance the cold-start counter")
    }

    /// The whole ordering the production flow actually produces: the retiring session's log is written
    /// (and the band recorded) at `finish()`, and only then can the completion screen collect a rating.
    /// A `tooHard` there is the strongest signal the user can send about the cold-start week, so it has
    /// to reach the recorded band - without advancing the counter a second time (US-O02/US-L02).
    func testLateTooHardOnTheRetiringSessionEasesTheRecordedBand() async throws {
        let store = InMemorySessionPolicyStore()
        try await store.save(.seeded(forFitnessLevel: .advanced), for: "u1")
        let logService = MockWorkoutLogService()
        let user = makeUser(sessionsLogged: ColdStartHandoff.handoffThreshold - 1, active: true)
        let userService = MockUserService(user: user)
        let service = makeService(logService: logService, userService: userService, store: store)
        let log = makeLog()

        try await service.recordCompletedSession(log, user: user, recentLogs: [])
        let atHandoff = try await userService.currentUser()
        XCTAssertFalse(atHandoff?.coldStart.active ?? true, "the fifth session retires cold-start")
        XCTAssertEqual(
            atHandoff?.coldStart.bandFloorAtHandoff,
            SessionPolicy.ColdStartContract.startingDifficultyFloor(for: .advanced),
            "the session is still unrated here, so the full aim is recorded"
        )

        try await service.recordPerceivedDifficulty(.tooHard, forLog: log)

        let afterRating = try await userService.currentUser()
        XCTAssertEqual(
            afterRating?.coldStart.bandFloorAtHandoff,
            SessionPolicy.ColdStartContract.startingDifficultyFloor(for: .advanced) - 1,
            "the rating that could only arrive after the handoff still eases the recorded tier"
        )
        XCTAssertEqual(
            afterRating?.coldStart.sessionsLogged, ColdStartHandoff.handoffThreshold,
            "revising the band must not advance the counter"
        )
    }

    /// A rating on any other session leaves the recorded band alone - a skip or a rating well after the
    /// handoff is not evidence about a band that had already retired.
    func testRatingASessionOutsideTheColdStartWeekLeavesTheBandAlone() async throws {
        let store = InMemorySessionPolicyStore()
        try await store.save(.default, for: "u1")
        let logService = MockWorkoutLogService()
        var user = makeUser(sessionsLogged: ColdStartHandoff.handoffThreshold, active: false)
        user.coldStart.bandFloorAtHandoff = 3
        user.coldStart.bandAimAtHandoff = 3
        let userService = MockUserService(user: user)
        let service = makeService(logService: logService, userService: userService, store: store)

        // Five cold-start sessions already on record, then a sixth rated `tooHard`.
        for daysAgo in stride(from: 10, through: 6, by: -1) {
            var past = makeLog()
            past.id = UUID()
            past.completedAt = now.addingTimeInterval(TimeInterval(-86_400 * daysAgo))
            try await logService.save(past)
        }
        let sixth = makeLog()
        try await service.recordCompletedSession(sixth, user: user, recentLogs: [])
        try await service.recordPerceivedDifficulty(.tooHard, forLog: sixth)

        let saved = try await userService.currentUser()
        XCTAssertEqual(saved?.coldStart.bandFloorAtHandoff, 3, "the retired band is a closed fact")
    }

    /// A user already warmed up (cold-start inactive) advances no counter and the policy stays put.
    func testRecordNoOpColdStartWhenAlreadyRetired() async throws {
        let store = InMemorySessionPolicyStore()
        try await store.save(.default, for: "u1")
        let user = makeUser(sessionsLogged: ColdStartHandoff.handoffThreshold, active: false)
        let userService = MockUserService(user: user)
        let service = makeService(logService: MockWorkoutLogService(), userService: userService, store: store)

        try await service.recordCompletedSession(makeLog(), user: user, recentLogs: [])

        let savedUser = try await userService.currentUser()
        XCTAssertEqual(savedUser?.coldStart.sessionsLogged, ColdStartHandoff.handoffThreshold, "frozen once retired")
        XCTAssertFalse(savedUser?.coldStart.active ?? true)
    }

    // MARK: - HealthKit write (US-N03)

    /// When a HealthKit service is wired, the completed session is mirrored into Health as a workout,
    /// against the freshest persisted user (whose body weight feeds the energy estimate).
    func testRecordMirrorsSessionToHealthKit() async throws {
        let health = SpyHealthKitService()
        let userService = MockUserService(user: makeUser())
        let service = makeService(
            logService: MockWorkoutLogService(), userService: userService,
            store: InMemorySessionPolicyStore(), healthKitService: health
        )
        let log = makeLog()

        try await service.recordCompletedSession(log, user: makeUser(), recentLogs: [])

        XCTAssertEqual(health.written.count, 1, "the completed session is written to Health once")
        XCTAssertEqual(health.written.first?.log.id, log.id, "the same log is mirrored")
        XCTAssertEqual(health.written.first?.user.id, "u1", "the freshest persisted user is passed for the energy estimate")
    }

    /// A HealthKit failure is fully isolated: the log, the refreshed Consistency Score, and the cold-start
    /// handoff all still land, and the completion never throws (US-N03: a denied/failed write never blocks).
    func testHealthKitFailureDoesNotDisruptCompletion() async throws {
        let health = SpyHealthKitService()
        health.shouldThrow = true
        let logService = MockWorkoutLogService()
        let userService = MockUserService(user: makeUser())
        let service = makeService(
            logService: logService, userService: userService,
            store: InMemorySessionPolicyStore(), healthKitService: health
        )

        try await service.recordCompletedSession(makeLog(), user: makeUser(), recentLogs: [])

        let saved = try await logService.workoutLogs(from: nil, to: nil)
        XCTAssertEqual(saved.count, 1, "the durable log is written despite the HealthKit failure")
        let savedUser = try await userService.currentUser()
        XCTAssertEqual(savedUser?.consistency.totalWorkoutsCompleted, 1, "consistency still refreshes")
    }

    /// With no HealthKit service wired (previews / the in-memory mock), completion records nothing to
    /// Health and still writes the durable log.
    func testNoHealthKitServiceRecordsNothingToHealth() async throws {
        let logService = MockWorkoutLogService()
        let service = makeService(logService: logService, userService: MockUserService(user: makeUser()), store: InMemorySessionPolicyStore())

        try await service.recordCompletedSession(makeLog(), user: makeUser(), recentLogs: [])

        let saved = try await logService.workoutLogs(from: nil, to: nil)
        XCTAssertEqual(saved.count, 1)
    }
}

private struct SilentCuePlayer: SessionCuePlayer {
    func play(_ cue: SessionCue, suppressAudio: Bool) {}
}

private actor RecordingPhaseService: PhaseServiceProtocol {
    let earned: Phase
    private(set) var evaluatedLogs: [WorkoutLog] = []
    private(set) var phaseCallCount = 0

    init(earned: Phase) {
        self.earned = earned
    }

    func phase(for user: User, recentLogs: [WorkoutLog]) async throws -> Phase {
        phaseCallCount += 1
        evaluatedLogs = recentLogs
        return earned
    }

    func progress(for user: User, recentLogs: [WorkoutLog]) async throws -> PhaseProgress {
        PhaseProgress(
            activeWeeks: 0,
            requiredWeeks: PhaseEvaluator.sustainedWeeks,
            currentScore: 0,
            scoreThreshold: PhaseEvaluator.consistencyThreshold,
            foundations: []
        )
    }
}

private struct StubPhaseService: PhaseServiceProtocol {
    let earned: Phase

    func phase(for user: User, recentLogs: [WorkoutLog]) async throws -> Phase { earned }

    func progress(for user: User, recentLogs: [WorkoutLog]) async throws -> PhaseProgress {
        PhaseProgress(
            activeWeeks: 0,
            requiredWeeks: PhaseEvaluator.sustainedWeeks,
            currentScore: 0,
            scoreThreshold: PhaseEvaluator.consistencyThreshold,
            foundations: []
        )
    }
}
