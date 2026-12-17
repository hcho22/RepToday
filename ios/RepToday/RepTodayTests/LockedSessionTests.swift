import XCTest
@testable import RepToday

/// A voiced session with the phone locked (milestone M3 of the goal plans, own workouts and spoken coaching
/// PRD): it keeps running off screen only with the voice on and heard (US-VL01), the headphone and lock-screen
/// button pauses it, and a call pauses it until the member resumes (US-VL02).
///
/// Each test plays a session through the player's view model on a half-second clock. Off screen the clock is
/// driven only by the player's own ticker, as on a locked phone, where no countdown view is drawn. The audio is
/// a recorder, so these tests prove the player's decisions; what a real iPhone does with them is the device
/// half of VT-3.1 to VT-3.5 (`artifacts/reports/US-VL01/validation.md`).
@MainActor
final class LockedSessionTests: XCTestCase {

    private let start = Date(timeIntervalSinceReferenceDate: 760_000_000)

    // MARK: - The session keeps running (US-VL01)

    /// VT-3.1: a 30-minute daily session with the voice on, locked at its first move, runs to its end on the
    /// player's own clock, is said to its last line and is saved once, with the log it gets on screen.
    func testALockedVoicedSessionRunsToItsEndAndIsSavedOnceAsOnScreen() async throws {
        let workout = try await dailySession(minutes: 30)

        let onScreen = Player(workout: workout, start: start)
        onScreen.playOnScreenToEnd()
        await onScreen.player.completionTask?.value

        let pocket = Player(workout: workout, start: start)
        pocket.play(seconds: 1)
        pocket.player.appLeftScreen(asOf: pocket.now)
        pocket.runOffScreenToEnd()
        await pocket.player.completionTask?.value

        let saved = await pocket.completions.recorded
        let expected = await onScreen.completions.recorded
        XCTAssertEqual(saved.count, 1, "the session was not saved exactly once")
        XCTAssertEqual(
            saved.first.map(work), expected.first.map(work), "the locked session logged different work"
        )
        XCTAssertEqual(saved.first?.durationMinutes, expected.first?.durationMinutes)
        XCTAssertEqual(pocket.voice.lines, onScreen.voice.lines, "the voice said something different when locked")
        XCTAssertEqual(pocket.voice.lines.last, "Session complete.")
        XCTAssertTrue(pocket.audio.calls.contains(.update(isPlaying: true, isTicking: true)), "no clock tick while locked")
        XCTAssertEqual(pocket.audio.calls.last, .stop, "the audio was held after the session ended")
        XCTAssertFalse(pocket.ticker.isRunning, "the off-screen clock ran on after the session ended")
        XCTAssertEqual(onScreen.audio.calls.filter { $0 == .start }.count, 1)
    }

    /// VT-3.2: with the voice off, locking mid-set pauses the session as before; a minute later it resumes
    /// from the same second, and the audio that keeps a session running was never taken.
    func testWithTheVoiceOffLockingPausesAndResumesFromTheSameRemainder() async throws {
        let session = Player(workout: try await twoMoves(), start: start, isOn: false)
        session.play(seconds: 4)
        let remaining = session.player.workWindowRemaining(asOf: session.now)

        session.player.appLeftScreen(asOf: session.now)
        session.wait(seconds: 60)
        XCTAssertEqual(session.ticker.beats, 0, "the clock ran off screen with the voice off")
        session.player.appReturned(asOf: session.now)

        XCTAssertEqual(session.player.workWindowRemaining(asOf: session.now), remaining)
        XCTAssertEqual(session.player.currentStepIndex, 0, "the session advanced while locked")
        XCTAssertEqual(session.audio.calls, [], "the background audio was used with the voice off")
    }

    /// US-VL01: a voice silenced by VoiceOver pauses the session off screen too, since nothing is heard.
    func testUnderVoiceOverLockingPausesTheSession() async throws {
        let session = Player(workout: try await twoMoves(), start: start, voiceOver: true)
        session.play(seconds: 4)
        let remaining = session.player.workWindowRemaining(asOf: session.now)

        session.player.appLeftScreen(asOf: session.now)
        session.wait(seconds: 60)
        session.player.appReturned(asOf: session.now)

        XCTAssertEqual(session.player.workWindowRemaining(asOf: session.now), remaining)
        XCTAssertEqual(session.audio.calls, [])
    }

    /// US-VL01: coming back shows the step the voice is on.
    func testComingBackShowsTheStepTheVoiceIsOn() async throws {
        let session = Player(workout: try await twoMoves(), start: start)
        session.play(seconds: 1)
        session.player.appLeftScreen(asOf: session.now)
        session.runOffScreen { $0.currentStepIndex == 1 }
        session.runOffScreen(seconds: 2)
        session.player.appReturned(asOf: session.now)

        XCTAssertEqual(session.player.currentStepIndex, 1)
        let last = try XCTUnwrap(session.voice.lines.last { $0.hasPrefix("Next:") || $0.hasPrefix("Rest.") })
        XCTAssertTrue(last.contains(try XCTUnwrap(session.player.currentStep).prescription.exercise.displayName), last)
        XCTAssertEqual(session.ticker.isRunning, false, "the off-screen clock kept running on screen")
        XCTAssertEqual(session.audio.calls.last, .update(isPlaying: true, isTicking: false), "the tick played on screen")
    }

    /// US-VL01: the member's own Pause stays paused through locking and unlocking.
    func testAUserPauseStaysPausedThroughLockingAndUnlocking() async throws {
        let session = Player(workout: try await twoMoves(), start: start)
        session.play(seconds: 4)
        session.player.pause(asOf: session.now)
        let remaining = session.player.workWindowRemaining(asOf: session.now)

        session.player.appLeftScreen(asOf: session.now)
        session.runOffScreen(seconds: 120)
        session.player.appReturned(asOf: session.now)

        XCTAssertTrue(session.player.isUserPaused)
        XCTAssertEqual(session.player.workWindowRemaining(asOf: session.now), remaining)
        XCTAssertFalse(session.audio.calls.contains(.update(isPlaying: true, isTicking: true)), "a paused session ticked")
    }

    /// US-VL01: turning the voice off while locked - Premium ending - pauses the session, and unlocking resumes it.
    func testTheVoiceGoingOffWhileLockedPausesUntilTheScreenIsBack() async throws {
        let session = Player(workout: try await twoMoves(), start: start)
        session.play(seconds: 1)
        session.player.appLeftScreen(asOf: session.now)
        session.runOffScreen(seconds: 3)
        let remaining = session.player.workWindowRemaining(asOf: session.now)

        session.isOn = false
        session.player.spokenCoachingAudibilityChanged(asOf: session.now)
        session.wait(seconds: 60)
        session.player.appReturned(asOf: session.now)

        XCTAssertEqual(session.player.workWindowRemaining(asOf: session.now), remaining)
        XCTAssertFalse(session.player.isUserPaused)
        XCTAssertEqual(session.audio.calls.last, .stop)
        XCTAssertFalse(session.ticker.isRunning)
    }

    /// US-VL01: iOS stopped the whole app for a while (as around a call in the locked-phone check). The session
    /// pauses from the last moment it ran instead of jumping ahead through time nobody heard.
    func testAnAppStoppedByIOSPausesFromTheLastMomentItRan() async throws {
        let session = Player(workout: try await twoMoves(), start: start)
        session.play(seconds: 1)
        session.player.appLeftScreen(asOf: session.now)
        session.runOffScreen(seconds: 3)
        let remaining = session.player.workWindowRemaining(asOf: session.now)

        session.wait(seconds: 40)
        session.runOffScreen(seconds: 1)

        XCTAssertTrue(session.player.isUserPaused)
        XCTAssertEqual(session.player.currentStepIndex, 0, "the session advanced while the app was stopped")
        XCTAssertEqual(session.player.workWindowRemaining(asOf: session.now), remaining)
    }

    /// VT-3.5: the app force-quit while locked leaves the session saved at the step the voice was on, to be
    /// offered on reopening as today, and nothing logged as complete.
    func testAForceQuitWhileLockedLeavesTheSessionToResume() async throws {
        let store = InMemoryActiveSessionStore()
        let session = Player(workout: try await twoMoves(), start: start, store: store)
        session.play(seconds: 1)
        session.player.appLeftScreen(asOf: session.now)
        session.runOffScreen { $0.currentStepIndex == 1 }
        await session.player.persistenceTask?.value

        let saved = try await store.load(for: TrainingDayFixtures.user().id)
        XCTAssertEqual(saved?.currentStepIndex, 1, "the saved session is not where the voice was")
        let recorded = await session.completions.recorded
        XCTAssertEqual(recorded, [], "an unfinished session was logged")
    }

    // MARK: - Pause without unlocking (US-VL02)

    /// VT-3.3: the headphone button pauses a locked session, its countdown freezes, and pressing it again
    /// continues from the same second.
    func testTheHeadphoneButtonPausesAndResumesExactly() async throws {
        let session = Player(workout: try await twoMoves(), start: start)
        session.play(seconds: 1)
        session.player.appLeftScreen(asOf: session.now)
        session.runOffScreen(seconds: 5)
        let remaining = session.player.workWindowRemaining(asOf: session.now)

        session.audio.press(.playPause(play: nil))
        XCTAssertTrue(session.player.isUserPaused)
        XCTAssertEqual(session.audio.calls.last, .update(isPlaying: false, isTicking: false))
        session.runOffScreen(seconds: 30)
        XCTAssertEqual(session.player.workWindowRemaining(asOf: session.now), remaining, "time ran while paused")

        session.audio.press(.playPause(play: nil))
        XCTAssertFalse(session.player.isUserPaused)
        XCTAssertEqual(session.player.workWindowRemaining(asOf: session.now), remaining, "time was lost")
        XCTAssertEqual(session.audio.calls.last, .update(isPlaying: true, isTicking: true))
        session.runOffScreen(seconds: 2)
        XCTAssertEqual(session.player.workWindowRemaining(asOf: session.now), remaining - 2)
    }

    /// US-VL02: the lock screen's own play and pause buttons are not toggles: play never pauses, pause never
    /// resumes.
    func testLockScreenPlayAndPauseOnlyDoWhatTheySay() async throws {
        let session = Player(workout: try await twoMoves(), start: start)
        session.play(seconds: 1)

        session.audio.press(.playPause(play: true))
        XCTAssertFalse(session.player.isUserPaused)
        session.audio.press(.playPause(play: false))
        session.audio.press(.playPause(play: false))
        XCTAssertTrue(session.player.isUserPaused)
    }

    /// VT-3.4: a call mid-set pauses the session with nothing said during it, it stays paused after the call,
    /// and resuming takes the sound back.
    func testACallPausesTheSessionUntilTheMemberResumes() async throws {
        let session = Player(workout: try await twoMoves(), start: start)
        session.play(seconds: 1)
        session.player.appLeftScreen(asOf: session.now)
        session.runOffScreen(seconds: 5)
        let remaining = session.player.workWindowRemaining(asOf: session.now)
        let saidBefore = session.voice.lines.count

        session.audio.press(.interrupted)
        session.runOffScreen(seconds: 90)
        session.player.appReturned(asOf: session.now)

        XCTAssertTrue(session.player.isUserPaused)
        XCTAssertEqual(session.player.currentStepIndex, 0, "the session advanced during the call")
        XCTAssertEqual(session.player.workWindowRemaining(asOf: session.now), remaining)
        XCTAssertEqual(session.voice.lines.count, saidBefore, "the voice spoke during the call")
        let starts = session.audio.calls.filter { $0 == .start }.count

        session.player.resume(asOf: session.now)
        XCTAssertEqual(session.audio.calls.filter { $0 == .start }.count, starts + 1, "the sound was not taken back")
    }

    /// VT-3.4: when iOS stopped the app for the call and tells it only later, the pause dates from the last
    /// moment the app ran.
    func testACallReportedLatePausesFromTheLastMomentTheAppRan() async throws {
        let session = Player(workout: try await twoMoves(), start: start)
        session.play(seconds: 1)
        session.player.appLeftScreen(asOf: session.now)
        session.runOffScreen(seconds: 5)
        let remaining = session.player.workWindowRemaining(asOf: session.now)

        session.wait(seconds: 41)
        session.audio.press(.interrupted)

        XCTAssertTrue(session.player.isUserPaused)
        XCTAssertEqual(session.player.workWindowRemaining(asOf: session.now), remaining)
    }

    // MARK: - Only while a voiced session runs (US-VL01)

    /// US-VL01: the background audio is held only while a session with the voice on is running: taken at the
    /// start, let go when the voice is turned off, taken again when it is turned back on.
    func testTheAudioIsHeldOnlyWhileTheVoiceIsOn() async throws {
        let session = Player(workout: try await twoMoves(), start: start)
        XCTAssertEqual(session.audio.calls.first, .start)

        session.isOn = false
        session.player.spokenCoachingAudibilityChanged(asOf: session.now)
        XCTAssertEqual(session.audio.calls.last, .stop)

        session.isOn = true
        session.player.spokenCoachingAudibilityChanged(asOf: session.now)
        XCTAssertEqual(session.audio.calls.suffix(2), [.start, .update(isPlaying: true, isTicking: false)])

        session.player.stopSpokenCoaching()
        XCTAssertEqual(session.audio.calls.last, .stop)
    }

    // MARK: - The device log (VT-3.2 to VT-3.4)

    /// The Debug log read back after each real-iPhone run records where the session stands: the step, the set
    /// and the seconds the member sees, held while paused, so a run shows the session kept its place.
    func testTheDeviceLogRecordsTheSecondsTheMemberSees() async throws {
        let session = Player(workout: try await twoMoves(), start: start)
        session.play(seconds: 4)
        let remaining = session.player.workWindowRemaining(asOf: session.now)
        XCTAssertEqual(session.player.diagnosticPosition(asOf: session.now), [
            "step": "1/2", "set": "1", "countdown": "work", "remaining": "\(remaining)", "paused": "no",
            "complete": "no"
        ])

        session.audio.press(.interrupted)
        session.wait(seconds: 30)
        let paused = session.player.diagnosticPosition(asOf: session.now)
        XCTAssertEqual(paused["remaining"], "\(remaining)", "the log's seconds ran while paused")
        XCTAssertEqual(paused["paused"], "yes")

        session.player.resume(asOf: session.now)
        for _ in 0..<600 where !session.player.isResting { session.play(seconds: 0.5) }
        XCTAssertTrue(session.player.isResting, "the first move never reached its rest")
        let resting = session.player.diagnosticPosition(asOf: session.now)
        XCTAssertEqual(resting["countdown"], "rest")
        XCTAssertEqual(resting["remaining"], "\(session.player.restRemaining(asOf: session.now))")
    }

    // MARK: - Helpers

    /// A log's work, without the ids each log mints for its rows.
    private func work(_ log: WorkoutLog) -> [String] {
        log.exercises.map { "\($0.exerciseId) \($0.completedSets) \($0.skipped) \(String(describing: $0.role))" }
    }

    private func dailySession(minutes: Int) async throws -> Workout {
        try await ServiceContainer.mock().workoutEngine.generateWorkout(
            requestedMinutes: minutes, user: TrainingDayFixtures.user(), recentLogs: [], sessionPolicy: .default,
            variation: .none
        )
    }

    /// Two rep moves of one set each, so the second follows a rest.
    private func twoMoves() async throws -> Workout {
        let library = try await MockExerciseService().exercises()
        let moves = try ["push_wide", "squat_bodyweight"].map { id in
            let exercise = try XCTUnwrap(library.first { $0.id == id })
            return PrescribedExercise(
                id: UUID(), exercise: exercise, sets: 1, reps: 15, durationSeconds: nil,
                restSeconds: SessionAssembly.baseRoundRestSeconds
            )
        }
        let circuit = WorkoutBlock(id: UUID(), title: "Strength", category: .strength, exercises: moves)
        return Workout(
            id: UUID(), createdAt: start, shape: .blend, focusPillar: nil, requestedMinutes: 10, wasReturn: false,
            blocks: [circuit]
        )
    }
}

// MARK: - A session on a half-second clock

@MainActor
private final class Player {
    let voice = LineRecorder()
    let audio = AudioRecorder()
    let ticker = ManualTicker()
    let completions = CompletionRecorder()
    private(set) var player: ActiveSessionViewModel!
    var isOn: Bool
    private(set) var now: Date

    init(
        workout: Workout, start: Date, isOn: Bool = true, voiceOver: Bool = false,
        store: (any ActiveSessionStore)? = nil
    ) {
        now = start
        self.isOn = isOn
        let user = TrainingDayFixtures.user()
        player = ActiveSessionViewModel(
            workout: workout, user: user, store: store, userId: user.id, completionService: completions,
            now: { [unowned self] in now }, cuePlayer: SilentCues(), voiceOverActive: { voiceOver }
        )
        player.attachSpokenCoaching(speaker: voice) { [unowned self] in self.isOn }
        player.attachLockedSessionAudio(audio, ticker: ticker)
        player.start()
    }

    /// On screen: the countdown views tick the player.
    func play(seconds: TimeInterval) {
        let end = now.addingTimeInterval(seconds)
        while now < end {
            now = now.addingTimeInterval(0.5)
            player.completeRestIfElapsed(asOf: now)
            player.completeHoldIfElapsed(asOf: now)
            player.fireWorkWindowHalfwayIfReached(asOf: now)
            player.completeWorkWindowIfElapsed(asOf: now)
        }
    }

    func playOnScreenToEnd() {
        for _ in 0..<7200 where !player.isComplete { play(seconds: 0.5) }
        XCTAssertTrue(player.isComplete, "the session did not end within an hour")
    }

    /// Off screen: only the player's own ticker beats.
    func runOffScreen(seconds: TimeInterval) {
        let end = now.addingTimeInterval(seconds)
        while now < end {
            now = now.addingTimeInterval(0.5)
            ticker.beat()
        }
    }

    /// Off screen until `reached` holds, within an hour.
    func runOffScreen(until reached: (ActiveSessionViewModel) -> Bool) {
        for _ in 0..<7200 where !reached(player) { runOffScreen(seconds: 0.5) }
        XCTAssertTrue(reached(player), "the locked session never got there")
    }

    func runOffScreenToEnd() {
        for _ in 0..<7200 where !player.isComplete { runOffScreen(seconds: 0.5) }
        XCTAssertTrue(player.isComplete, "the locked session did not end within an hour")
    }

    /// Time passes with nothing running: the app paused, or stopped by iOS.
    func wait(seconds: TimeInterval) { now = now.addingTimeInterval(seconds) }
}

private final class LineRecorder: SpokenCoachingSpeaker {
    private(set) var lines: [String] = []
    func speak(_ line: String) { lines.append(line) }
    func stop() {}
}

private final class AudioRecorder: LockedSessionAudio {
    enum Call: Equatable {
        case start
        case update(isPlaying: Bool, isTicking: Bool)
        case stop
    }

    var onEvent: ((LockedSessionAudioEvent) -> Void)?
    private(set) var calls: [Call] = []

    func start() { calls.append(.start) }
    func update(isPlaying: Bool, isTicking: Bool) { calls.append(.update(isPlaying: isPlaying, isTicking: isTicking)) }
    func stop() { calls.append(.stop) }

    /// A button press or an interruption, as iOS reports it.
    func press(_ event: LockedSessionAudioEvent) { onEvent?(event) }
}

private final class ManualTicker: SessionTicker {
    private var tick: (() -> Void)?
    private(set) var beats = 0
    var isRunning: Bool { tick != nil }

    func start(_ tick: @escaping () -> Void) { self.tick = tick }
    func stop() { tick = nil }

    func beat() {
        guard let tick else { return }
        beats += 1
        tick()
    }
}

private struct SilentCues: SessionCuePlayer {
    func play(_ cue: SessionCue, suppressAudio: Bool) {}
}

private actor CompletionRecorder: SessionCompletionServiceProtocol {
    private(set) var recorded: [WorkoutLog] = []
    func recordCompletedSession(_ log: WorkoutLog, user: User, recentLogs: [WorkoutLog]) async throws {
        recorded.append(log)
    }
    func recordPerceivedDifficulty(_ difficulty: PerceivedDifficulty?, forLog log: WorkoutLog) async throws {}
    func recordEarnedPhase() async throws {}
}
