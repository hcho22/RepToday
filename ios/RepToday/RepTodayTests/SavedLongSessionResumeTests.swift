import XCTest
@testable import RepToday

/// A session saved at 45 or 60 minutes before the 30-minute cap plays out as built (US-SC03).
///
/// The two fixtures beside this file are `ActiveSessionState` snapshots the engine built and the player
/// persisted on `main` before the cap (`a232244`), each part played (the warm-up and two stations of round
/// one) and paused, so their shape stays pinned after the engine can no longer build them:
///
/// - `Saved45MinuteBeginnerPushDay.json`: a 45-minute beginner Push Day - four main and Practice
///   stations, two Core Sprinkles, round rests of 0:20 and the standard 0:15 pause between stations.
/// - `Saved60MinuteBeginnerPullDay.json`: a 60-minute beginner Pull Day - four main and Practice stations,
///   two Core Sprinkles, two-minute round rests and the pause between stations grown to 1:00. A 45-minute
///   beginner session on `main` fills with reps before rest and never reaches the two-minute rest, so this
///   is the saved session that carries it.
///
/// Resume replays the stored lineup: the player reads each block's own pause and each station's own
/// rest, never the engine's caps or slot counts, so the only engine constant on the path is
/// `SessionAssembly.maxRestSeconds`, which must stay 120.
@MainActor
final class SavedLongSessionResumeTests: XCTestCase {

    private func fixture(_ name: String) throws -> ActiveSessionState {
        let bundle = Bundle(for: Self.self)
        let url = try XCTUnwrap(bundle.url(forResource: name, withExtension: "json"), "\(name).json is in the test bundle")
        return try PersistenceCoder.decoder.decode(ActiveSessionState.self, from: Data(contentsOf: url))
    }

    private final class SilentCuePlayer: SessionCuePlayer {
        func play(_ cue: SessionCue, suppressAudio: Bool) {}
    }

    private struct PlayedRest: Equatable {
        let seconds: Int
        let cue: SessionCue?
    }

    /// Resumes `state` and plays it to the end hands-free, running every countdown out, and returns the
    /// log and every rest the player opened inside the circuit.
    private func playToCompletion(_ state: ActiveSessionState) throws -> (WorkoutLog, [PlayedRest]) {
        var clock = try XCTUnwrap(state.startedAt).addingTimeInterval(3600)
        let vm = ActiveSessionViewModel(state: state, now: { clock }, cuePlayer: SilentCuePlayer(), voiceOverActive: { false })
        vm.start()
        var rests: [PlayedRest] = []
        var wasResting = false
        var categoryBefore: ExerciseCategory?
        var guardCount = 0
        while !vm.isComplete, guardCount < 400 {
            guardCount += 1
            // A rest opened between two circuit sets: a pause between stations or a round rest.
            if vm.isResting, !wasResting, categoryBefore == .strength, vm.currentStep?.blockCategory == .strength,
               vm.restCue == .transition || vm.restCue == .roundRest {
                rests.append(PlayedRest(seconds: vm.restTotalSeconds, cue: vm.restCue))
            }
            wasResting = vm.isResting
            categoryBefore = vm.currentStep?.blockCategory
            if vm.isHolding {
                clock = clock.addingTimeInterval(TimeInterval(vm.holdSecondsPerSide ?? 0))
                vm.completeHoldIfElapsed(asOf: clock)
            } else if vm.isResting {
                clock = clock.addingTimeInterval(TimeInterval(vm.restTotalSeconds))
                vm.completeRestIfElapsed(asOf: clock)
                wasResting = false
            } else if vm.isRunningWorkWindow {
                clock = clock.addingTimeInterval(TimeInterval(vm.workWindowTotalSeconds))
                vm.completeWorkWindowIfElapsed(asOf: clock)
            } else {
                XCTFail("the resumed session stalled at \(vm.currentStep?.prescription.exercise.id ?? "nil")")
                break
            }
        }
        XCTAssertTrue(vm.isComplete, "the resumed session plays to the end")
        return (try XCTUnwrap(vm.completionLog()), rests)
    }

    private func assertPlaysOutAsBuilt(
        _ name: String,
        requestedMinutes: Int,
        roundRest: Int,
        pause: Int,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let state = try fixture(name)
        XCTAssertEqual(state.workout.requestedMinutes, requestedMinutes, file: file, line: line)
        let circuit = try XCTUnwrap(state.workout.blocks.first { $0.category == .strength }, file: file, line: line)
        XCTAssertEqual(circuit.exercises.filter { $0.role == .main || $0.role == .practice }.count, 4,
                       "four main and Practice stations", file: file, line: line)
        XCTAssertEqual(circuit.exercises.filter { $0.role == .core }.count, 2, "two Core Sprinkles", file: file, line: line)
        XCTAssertTrue(circuit.exercises.allSatisfy { $0.restSeconds == roundRest }, file: file, line: line)
        XCTAssertEqual(circuit.transitionSeconds, pause, file: file, line: line)
        XCTAssertFalse(state.completedSets.isEmpty, "the fixture was paused part played", file: file, line: line)

        let (log, rests) = try playToCompletion(state)

        XCTAssertEqual(log.requestedMinutes, requestedMinutes, "the log records the length as played", file: file, line: line)
        XCTAssertEqual(log.workoutId, state.workout.id, file: file, line: line)
        XCTAssertEqual(log.exercises.map(\.exerciseId), state.slots.map(\.prescription.exercise.id),
                       "every stored station is logged, in order", file: file, line: line)
        for slot in state.slots {
            let logged = try XCTUnwrap(log.exercises.first { $0.exerciseId == slot.prescription.exercise.id }, file: file, line: line)
            XCTAssertFalse(logged.skipped, file: file, line: line)
            XCTAssertEqual(logged.completedSets.count, slot.prescription.sets,
                           "\(slot.prescription.exercise.id) logs every set, before and after the pause", file: file, line: line)
            XCTAssertEqual(logged.role, slot.prescription.role, file: file, line: line)
        }

        let roundRests = rests.filter { $0.cue == .roundRest }
        let pauses = rests.filter { $0.cue == .transition }
        XCTAssertFalse(roundRests.isEmpty, file: file, line: line)
        XCTAssertFalse(pauses.isEmpty, file: file, line: line)
        XCTAssertTrue(roundRests.allSatisfy { $0.seconds == roundRest }, "no round rest was shortened: \(roundRests)", file: file, line: line)
        XCTAssertTrue(pauses.allSatisfy { $0.seconds == pause }, "no pause between stations was shortened: \(pauses)", file: file, line: line)
    }

    func testASaved45MinutePushDayResumesAndPlaysOutAsBuilt() throws {
        try assertPlaysOutAsBuilt("Saved45MinuteBeginnerPushDay", requestedMinutes: 45, roundRest: 20, pause: 15)
    }

    func testASaved60MinutePullDayPlaysItsTwoMinuteRoundRestsInFull() throws {
        try assertPlaysOutAsBuilt("Saved60MinuteBeginnerPullDay", requestedMinutes: 60, roundRest: 120, pause: 60)
    }

    /// The player's ceiling stays two minutes: a saved session's two-minute round rest is the longest rest
    /// any session carries, and lowering the ceiling would cut it short.
    func testThePlayersRestCeilingStaysTwoMinutes() {
        XCTAssertEqual(SessionAssembly.maxRestSeconds, 120)
    }

    /// Discarding a saved 45-minute session is still a give-up, reported as `session_abandoned` off the
    /// snapshot exactly as before the cap.
    func testDiscardingASaved45MinuteSessionStillReportsItAbandoned() async throws {
        let state = try fixture("Saved45MinuteBeginnerPushDay")
        let store = InMemoryActiveSessionStore()
        let user = MockPersistence.sampleUser
        try await store.save(state, for: user.id)
        let analytics = MockAnalyticsService()
        let vm = ReadyViewModel(
            userService: MockUserService(user: user),
            sessionPolicyService: MockSessionPolicyService(),
            workoutEngine: OnDeviceWorkoutEngine(exerciseService: try MockExerciseService(), now: { TrainingDayFixtures.asOf }),
            workoutLogService: MockWorkoutLogService(logs: []),
            activeSessionStore: store,
            analytics: analytics,
            now: { TrainingDayFixtures.asOf }
        )
        await vm.load()
        XCTAssertEqual(vm.resumableSession, state, "the saved 45-minute session is offered back, unchanged")

        await vm.discardResumableSession()

        let events = await analytics.recordedEvents
        let abandoned = try XCTUnwrap(events.first { $0.name == .sessionAbandoned })
        XCTAssertEqual(abandoned.properties["completed_minutes"], .int(try XCTUnwrap(state.exercisedMinutes)))
        XCTAssertEqual(abandoned.properties["abandon_point"], .string("mainWork"))
        let saved = try await store.load(for: user.id)
        XCTAssertNil(saved)
    }
}
