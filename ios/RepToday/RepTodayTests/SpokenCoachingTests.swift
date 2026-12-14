import SwiftUI
import XCTest
@testable import RepToday

/// The spoken coaching (milestone M2 of the goal plans, own workouts and spoken coaching PRD): what the voice
/// says and when (US-VC02), and how it lives with the tones and VoiceOver (US-VC03).
///
/// Every test plays a session through the player's view model on a half-second clock, as the screen does, and
/// reads back the lines a recording speaker was asked to say. The moves come from the bundled library.
@MainActor
final class SpokenCoachingTests: XCTestCase {

    private let start = Date(timeIntervalSinceReferenceDate: 760_000_000)

    // MARK: - The script (VT-2.1)

    /// US-VC02's table, in order, over a session with a rep move, a per-side rep move, a hold, a per-side hold
    /// and a move the user typed.
    func testASessionIsSpokenInTheWordsAndOrderThePRDLists() async throws {
        let typed = try await typedMove("Stairs with the dog", reps: 12)
        let session = try await Session([
            move("push_wide", reps: 15), move("lunge_reverse", reps: 10), move("core_forearm_plank", seconds: 30),
            move("core_side_plank", seconds: 20), typed
        ], start: start)

        session.playToEnd()

        XCTAssertEqual(session.voice.lines, [
            "Next: Wide Push-Up, 15 reps. Go.", "Halfway.", "Three.", "Two.", "One.",
            "Rest. Next: Reverse Lunge, 10 reps per side.", "Three.", "Two.", "One.",
            "Go.", "Halfway.", "Three.", "Two.", "One.",
            "Rest. Next: Forearm Plank, 30 seconds.", "Three.", "Two.", "One.",
            "Go.", "Halfway.", "Three.", "Two.", "One.",
            "Rest. Next: Side Plank, 20 seconds per side.", "Three.", "Two.", "One.",
            "Go.", "Halfway.", "Three.", "Two.", "One.",
            "Switch sides.", "Three.", "Two.", "One.",
            "Go.", "Halfway.", "Three.", "Two.", "One.",
            "Rest. Next: Stairs with the dog, 12 reps.", "Three.", "Two.", "One.",
            "Go.", "Halfway.", "Three.", "Two.", "One.",
            "Session complete."
        ])
    }

    /// US-VC02: the voice covers daily sessions, so a session the engine generates is played through. The
    /// first move is named before its "Go." and the count always runs three, two, one.
    func testAGeneratedDailySessionIsCountedInAndOutToItsEnd() async throws {
        let services = ServiceContainer.mock()
        let user = TrainingDayFixtures.user()
        let workout = try await services.workoutEngine.generateWorkout(
            requestedMinutes: 15, user: user, recentLogs: [], sessionPolicy: .default, variation: .none
        )
        let session = Session(workout: workout, start: start)

        session.playToEnd()

        let first = try XCTUnwrap(workout.blocks.first?.exercises.first)
        XCTAssertTrue(session.voice.lines[0].hasPrefix("Next: \(first.exercise.displayName), "), session.voice.lines[0])
        XCTAssertTrue(session.voice.lines[0].hasSuffix(" Go."), session.voice.lines[0])
        XCTAssertEqual(session.voice.lines.last, "Session complete.")
        let words = session.voice.lines
        for (index, word) in words.enumerated() where word == "Three." {
            XCTAssertEqual(Array(words[index...].prefix(3)), ["Three.", "Two.", "One."])
        }
        XCTAssertEqual(words.filter { $0 == "Three." }.count, words.filter { $0 == "One." }.count)
    }

    /// US-VC02: "Three, two, one." lands on the last three seconds, each word on its own second.
    func testTheCountLandsOnTheLastThreeSeconds() async throws {
        let session = try await Session([move("core_forearm_plank", seconds: 30), move("push_wide", reps: 15)], start: start)

        session.play(until: 32)

        XCTAssertEqual(session.voice.spoken.map { "\($0.second) \($0.line)" }, [
            "0.0 Next: Forearm Plank, 30 seconds. Go.", "15.0 Halfway.", "27.0 Three.", "28.0 Two.", "29.0 One.",
            "30.0 Rest. Next: Wide Push-Up, 15 reps."
        ])
    }

    // MARK: - Controls (VT-2.4)

    /// US-VC02: Skip never leaves an old sentence speaking. The next move is named at once.
    func testSkippingAMoveWhileItIsAnnouncedNamesTheNextOne() async throws {
        let session = try await Session([move("push_wide", reps: 15), move("squat_bodyweight", reps: 20)], start: start)

        session.play(until: 1)
        session.player.skipExercise()

        XCTAssertEqual(session.voice.lines, [
            "Next: Wide Push-Up, 15 reps. Go.", "Next: Bodyweight Squat, 20 reps. Go."
        ])
    }

    /// US-VC02: cutting a rest short mid-sentence still tells the user which move they are in.
    func testSkippingARestWhileItIsAnnouncedNamesTheMove() async throws {
        let session = try await Session([move("push_wide", reps: 15), move("squat_bodyweight", reps: 20)], start: start)
        session.player.completeSet()

        session.play(until: 1)
        session.player.skipRest()

        XCTAssertEqual(session.voice.lines.suffix(2), [
            "Rest. Next: Bodyweight Squat, 20 reps.", "Next: Bodyweight Squat, 20 reps. Go."
        ])
    }

    /// US-VC02: Swap silences the old move at once and names the one that replaces it.
    func testSwappingAMoveStopsItsNameAndSaysTheNewOne() async throws {
        let services = ServiceContainer.mock()
        let user = TrainingDayFixtures.user()
        let workout = try await services.workoutEngine.generateWorkout(
            requestedMinutes: 15, user: user, recentLogs: [], sessionPolicy: .default, variation: .none
        )
        let session = Session(workout: workout, start: start, engine: services.workoutEngine, user: user)
        let original = try XCTUnwrap(session.player.currentStep?.prescription.exercise.displayName)
        session.play(until: 1)
        let stops = session.voice.stops

        await session.swap()

        let swapped = try XCTUnwrap(session.player.currentStep?.prescription.exercise.displayName)
        XCTAssertNotEqual(swapped, original, "the swap found no other move, so this proves nothing")
        XCTAssertGreaterThan(session.voice.stops, stops, "the old name was left speaking")
        XCTAssertEqual(session.voice.lines.count, 2)
        let line = try XCTUnwrap(session.voice.lines.last)
        XCTAssertTrue(line.hasPrefix("Next: \(swapped), "), line)
    }

    /// US-VC02: Pause stops the voice mid-sentence, and Resume says the sentence again.
    func testPausingStopsTheSentenceAndResumingRepeatsIt() async throws {
        let session = try await Session([move("push_wide", reps: 15)], start: start)
        session.play(until: 1)

        session.player.pause(asOf: session.now)
        XCTAssertEqual(session.voice.stops, 1)
        session.play(until: 60)
        XCTAssertEqual(session.voice.lines, ["Next: Wide Push-Up, 15 reps. Go."], "the voice spoke during a pause")

        session.player.resume(asOf: session.now)
        XCTAssertEqual(session.voice.lines, ["Next: Wide Push-Up, 15 reps. Go.", "Next: Wide Push-Up, 15 reps. Go."])
    }

    /// US-VC02: a pause inside the countdown never leaves the old count firing. It goes on from the second the
    /// session resumes at.
    func testPausingInsideTheCountGoesOnFromTheSameSecond() async throws {
        let session = try await Session([move("core_forearm_plank", seconds: 30)], start: start)
        session.play(until: 27.5)
        XCTAssertEqual(session.voice.lines.last, "Three.")

        session.player.pause(asOf: session.now)
        session.play(until: 60)
        XCTAssertEqual(session.voice.lines.last, "Three.")
        session.player.resume(asOf: session.now)
        session.play(until: 70)

        XCTAssertEqual(session.voice.lines.suffix(4), ["Three.", "Two.", "One.", "Session complete."])
    }

    /// US-VC02: "+ More time" during the count stops it, and it runs again at the new end.
    func testMoreTimeDuringTheCountStopsItAndCountsTheNewEnd() async throws {
        let session = try await Session([move("core_forearm_plank", seconds: 30)], start: start)
        session.play(until: 28)
        XCTAssertEqual(session.voice.lines.last, "Two.")

        session.player.extendActiveCountdown(by: 15)
        XCTAssertEqual(session.voice.stops, 1)
        session.play(until: 42)

        XCTAssertEqual(session.voice.spoken.suffix(3).map { "\($0.second) \($0.line)" }, [
            "27.0 Three.", "28.0 Two.", "42.0 Three."
        ])
    }

    /// US-VC02: "+ More time" on a rest does the same.
    func testMoreRestDuringTheCountStopsItAndCountsTheNewEnd() async throws {
        let session = try await Session([move("push_wide", reps: 15), move("squat_bodyweight", reps: 20)], start: start)
        session.player.completeSet()
        session.play(until: 13)
        XCTAssertEqual(session.voice.lines.last, "Two.")

        session.player.extendRest()
        XCTAssertEqual(session.voice.stops, 1)
        session.play(until: 27)

        XCTAssertEqual(session.voice.spoken.suffix(3).map { "\($0.second) \($0.line)" }, [
            "12.0 Three.", "13.0 Two.", "27.0 Three."
        ])
    }

    /// US-VC02: leaving the app stops the voice; coming back says the cut sentence again.
    func testLeavingTheAppStopsTheVoice() async throws {
        let session = try await Session([move("push_wide", reps: 15)], start: start)
        session.play(until: 1)

        session.player.pauseForBackground(asOf: session.now)
        XCTAssertEqual(session.voice.stops, 1)
        session.play(until: 90)
        session.player.resumeFromForeground(asOf: session.now)

        XCTAssertEqual(session.voice.lines, ["Next: Wide Push-Up, 15 reps. Go.", "Next: Wide Push-Up, 15 reps. Go."])
    }

    // MARK: - Turning it on and off (US-VC01)

    /// US-VC01: the voice starts where the session is when it is turned on in the middle of it.
    func testTurningTheVoiceOnMidMoveNamesThatMove() async throws {
        let session = try await Session([move("push_wide", reps: 15)], start: start, isOn: false)
        session.play(until: 10)
        XCTAssertEqual(session.voice.lines, [])

        session.isOn = true
        session.player.spokenCoachingAudibilityChanged(asOf: session.now)

        XCTAssertEqual(session.voice.lines, ["Wide Push-Up, 15 reps."])
    }

    /// US-VC01: when Premium ends, or the user turns the voice off, it stops mid-word and the tones return.
    func testLosingTheVoiceMidSessionStopsItAndBringsTheTonesBack() async throws {
        let session = try await Session([move("push_wide", reps: 15), move("squat_bodyweight", reps: 20)], start: start)
        session.play(until: 1)

        session.isOn = false
        session.player.spokenCoachingAudibilityChanged(asOf: session.now)
        session.player.completeSet()

        XCTAssertEqual(session.voice.stops, 1)
        XCTAssertEqual(session.voice.lines.count, 1, "the voice went on speaking")
        XCTAssertEqual(session.cues.heard.map(\.hasTone), [false, true], "the rest's tone did not come back")
    }

    // MARK: - Other sound (US-VC03)

    /// US-VC03: the voice takes the place of the tones, and every vibration still fires.
    func testTheVoiceReplacesTheTonesAndKeepsTheVibrations() async throws {
        let moves = try await [move("push_wide", reps: 15), move("core_side_plank", seconds: 20)]
        let silent = Session(moves, start: start, isOn: false)
        let spoken = Session(moves, start: start)

        silent.playToEnd()
        spoken.playToEnd()

        XCTAssertEqual(spoken.cues.heard.map(\.cue), silent.cues.heard.map(\.cue), "a vibration was lost or added")
        XCTAssertEqual(silent.cues.heard.map(\.cue), [.go, .halfway, .done, .transition, .go, .done, .done])
        XCTAssertTrue(silent.cues.heard.allSatisfy(\.hasTone))
        XCTAssertFalse(spoken.cues.heard.contains(where: \.hasTone), "a tone played over the voice")
    }

    /// US-VC03 (VT-2.5): with VoiceOver running the voice says nothing, and the vibrations stay.
    func testTheVoiceIsSilentUnderVoiceOver() async throws {
        let session = try await Session([move("push_wide", reps: 15)], start: start, voiceOver: true)

        session.playToEnd()

        XCTAssertEqual(session.voice.lines, [])
        XCTAssertEqual(session.cues.heard.map(\.cue), [.go, .halfway, .done])
    }

    // MARK: - Moves

    private func move(_ id: String, reps: Int? = nil, seconds: Int? = nil) async throws -> PrescribedExercise {
        let library = try await MockExerciseService().exercises()
        let exercise = try XCTUnwrap(library.first { $0.id == id }, "the library has no \(id)")
        return PrescribedExercise(
            id: UUID(), exercise: exercise, sets: 1, reps: reps, durationSeconds: seconds,
            restSeconds: SessionAssembly.baseRoundRestSeconds
        )
    }

    /// A move that carries the name the user gave it.
    private func typedMove(_ name: String, reps: Int) async throws -> PrescribedExercise {
        let base = try await move("squat_bodyweight", reps: reps)
        var exercise = base.exercise
        exercise.displayName = name
        return PrescribedExercise(
            id: UUID(), exercise: exercise, sets: 1, reps: reps, durationSeconds: nil, restSeconds: base.restSeconds
        )
    }
}

// MARK: - A session on a half-second clock

/// Plays a session as `ActiveSessionView` does: a tick every half second that settles whichever countdown runs.
@MainActor
private final class Session {
    let voice = RecordingSpeaker()
    let cues = RecordingCuePlayer()
    private(set) var player: ActiveSessionViewModel!
    var isOn: Bool
    private(set) var now: Date
    private let start: Date

    convenience init(_ moves: [PrescribedExercise], start: Date, isOn: Bool = true, voiceOver: Bool = false) {
        let circuit = WorkoutBlock(id: UUID(), title: "Strength", category: .strength, exercises: moves)
        let workout = Workout(
            id: UUID(), createdAt: start, shape: .blend, focusPillar: nil, requestedMinutes: 10, wasReturn: false,
            blocks: [circuit]
        )
        self.init(workout: workout, start: start, isOn: isOn, voiceOver: voiceOver)
    }

    init(
        workout: Workout, start: Date, isOn: Bool = true, voiceOver: Bool = false,
        engine: (any WorkoutEngineProtocol)? = nil, user: User? = nil
    ) {
        self.start = start
        now = start
        self.isOn = isOn
        player = ActiveSessionViewModel(
            workout: workout, swapEngine: engine, user: user, recentLogs: [], sessionPolicy: .default,
            now: { [unowned self] in now }, cuePlayer: cues, voiceOverActive: { voiceOver }
        )
        voice.clock = { [unowned self] in now.timeIntervalSince(start) }
        player.attachSpokenCoaching(speaker: voice) { [unowned self] in self.isOn }
        player.start()
    }

    /// Run the clock to `second` of the session, ticking on the way.
    func play(until second: TimeInterval) {
        while now < start.addingTimeInterval(second) { tick() }
    }

    /// Swap the move on screen, then let the new one start itself, as the screen does once a swap settles.
    func swap() async {
        await player.swapCurrentExercise()
        player.autoStartHoldIfNeeded()
        player.startWorkWindow()
    }

    func playToEnd() {
        for _ in 0..<7200 where !player.isComplete { tick() }
        XCTAssertTrue(player.isComplete, "the session did not end within an hour")
    }

    private func tick() {
        now = now.addingTimeInterval(0.5)
        player.completeRestIfElapsed(asOf: now)
        player.completeHoldIfElapsed(asOf: now)
        player.fireWorkWindowHalfwayIfReached(asOf: now)
        player.completeWorkWindowIfElapsed(asOf: now)
    }
}

private final class RecordingSpeaker: SpokenCoachingSpeaker {
    var clock: () -> TimeInterval = { 0 }
    private(set) var spoken: [(second: TimeInterval, line: String)] = []
    private(set) var stops = 0
    var lines: [String] { spoken.map(\.line) }

    func speak(_ line: String) { spoken.append((clock(), line)) }
    func stop() { stops += 1 }
}

private final class RecordingCuePlayer: SessionCuePlayer {
    private(set) var heard: [(cue: SessionCue, hasTone: Bool)] = []
    func play(_ cue: SessionCue, suppressAudio: Bool) { heard.append((cue, !suppressAudio)) }
}
