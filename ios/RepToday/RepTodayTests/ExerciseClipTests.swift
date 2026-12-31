import AVFoundation
import SwiftUI
import XCTest
@testable import RepToday

/// The Trainer's clips on the exercise card (ADR-0039): which clip a card plays, when it shows the two
/// pictures instead, and how a clip loops, holds its pose, pauses and comes back.
///
/// All but one run over three finished clips that `tools/import-exercise-clips.swift` made, in
/// `Fixtures/ExerciseClips`: a movement (Bodyweight Squat, 126 frames), a hold that loops (Wall Sit, frames
/// 33 to 117) and a hold that stops on one frame (Standing Forward Fold, frame 74).
@MainActor
final class ExerciseClipTests: XCTestCase {
    private static let frame = CMTime(value: 1, timescale: 30)
    /// A player whose window goes away closes its clip.
    private var windows: [UIWindow] = []

    override func tearDown() {
        windows = []
        super.tearDown()
    }

    private func fixtures() throws -> URL {
        try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ExerciseClips", withExtension: nil))
    }

    private func library() throws -> ExerciseClipLibrary { ExerciseClipLibrary(folder: try fixtures()) }

    private func clip(_ id: String, holdsPose: Bool = false) throws -> TrainerClip {
        try XCTUnwrap(try library().clip(exerciseId: id, trainer: .male, holdsPose: holdsPose), "no \(id) clip")
    }

    /// A folder holding the fixture clip under other names, with the app's own `clips.json`.
    private func folder(naming names: [String], files: [String] = ["mp4", "heic"]) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let bundled = try XCTUnwrap(Bundle(for: AppState.self).url(forResource: "ExerciseClips", withExtension: nil))
        try FileManager.default.copyItem(at: bundled.appending(path: "clips.json"), to: folder.appending(path: "clips.json"))
        for name in names {
            for type in files {
                try FileManager.default.copyItem(
                    at: try fixtures().appending(path: "squat_bodyweight-male.\(type)"), to: folder.appending(path: "\(name).\(type)")
                )
            }
        }
        return folder
    }

    // MARK: - Which clip

    func testAMovementPlaysItsOwnTrainersClip() throws {
        let clips = ExerciseClipLibrary(folder: try folder(naming: ["push_standard-male", "push_standard-female"]))
        XCTAssertEqual(clips.clip(exerciseId: "push_standard", trainer: .male, holdsPose: false)?.file.lastPathComponent, "push_standard-male.mp4")
        XCTAssertEqual(clips.clip(exerciseId: "push_standard", trainer: .female, holdsPose: false)?.file.lastPathComponent, "push_standard-female.mp4")
        XCTAssertNil(clips.clip(exerciseId: "push_diamond", trainer: .male, holdsPose: false))
    }

    func testTwoMovementsPlayTheirTwinsClip() throws {
        let clips = ExerciseClipLibrary(folder: try folder(naming: ["core_bird_dog-male", "squat_cossack-male"]))
        XCTAssertEqual(clips.clip(exerciseId: "pull_bird_dog", trainer: .male, holdsPose: false)?.file.lastPathComponent, "core_bird_dog-male.mp4")
        XCTAssertEqual(clips.clip(exerciseId: "mobility_cossack", trainer: .male, holdsPose: false)?.file.lastPathComponent, "squat_cossack-male.mp4")
    }

    /// Every exercise the app offers plays a clip for both Trainers, on the rest screen and in its own set, and
    /// each hold's stored frames fit the clip they belong to.
    func testEveryExerciseTheAppOffersHasAClipForBothTrainers() async throws {
        let offered = try await MockExerciseService().exercises()
        XCTAssertFalse(offered.isEmpty)
        for exercise in offered {
            for trainer in Trainer.allCases {
                let name = "\(exercise.id)-\(trainer.rawValue)"
                guard let whole = ExerciseClipLibrary.bundled.clip(exerciseId: exercise.id, trainer: trainer, holdsPose: false),
                      let set = ExerciseClipLibrary.bundled.clip(exerciseId: exercise.id, trainer: trainer, holdsPose: exercise.isHold),
                      let read = await ExerciseClip.load(whole.file) else {
                    XCTFail("\(name) plays no clip")
                    continue
                }
                XCTAssertNotNil(UIImage(contentsOfFile: whole.poster.path), "\(name) has no first picture")
                XCTAssertNotNil(ClipFeed(read, playback: set.playback), "\(name) cannot hold where clips.json says")
            }
        }
    }

    func testAClipWithoutItsFirstPictureIsNoClip() throws {
        let clips = ExerciseClipLibrary(folder: try folder(naming: ["push_standard-male"], files: ["mp4"]))
        XCTAssertNil(clips.clip(exerciseId: "push_standard", trainer: .male, holdsPose: false))
    }

    func testAHoldStaysInThePoseAndTheRestShowsTheWholeClip() throws {
        let clips = try library()
        XCTAssertEqual(clips.clip(exerciseId: "squat_wall_sit", trainer: .male, holdsPose: true)?.playback, .hold(.loop(from: 33, to: 117)))
        XCTAssertEqual(clips.clip(exerciseId: "mobility_forward_fold", trainer: .male, holdsPose: true)?.playback, .hold(.still(at: 74)))
        XCTAssertEqual(clips.clip(exerciseId: "squat_wall_sit", trainer: .male, holdsPose: false)?.playback, .whole)
        XCTAssertNil(
            clips.clip(exerciseId: "squat_bodyweight", trainer: .male, holdsPose: true),
            "a clip with no hold frames would leave the pose in the middle of a hold"
        )
    }

    // MARK: - Pictures instead

    func testEachReasonForPicturesTurnsTheClipOff() throws {
        let clips = try library()
        func shown(
            _ id: String = "squat_bodyweight", trainer: Trainer? = .male, reduceMotion: Bool = false, autoplays: Bool = true,
            failed: URL? = nil
        ) -> String? {
            ExerciseDemoView.clip(
                for: id, trainer: trainer, holdsPose: false, in: clips, reduceMotion: reduceMotion, autoplays: autoplays, failed: failed
            )?.file.lastPathComponent
        }
        XCTAssertEqual(shown(), "squat_bodyweight-male.mp4")
        XCTAssertNil(shown(reduceMotion: true))
        XCTAssertNil(shown(autoplays: false))
        XCTAssertNil(shown(failed: try clip("squat_bodyweight").file))
        XCTAssertNil(shown("push_standard"), "no clip for the movement")
        XCTAssertNil(shown(trainer: .female), "no clip for the Trainer")
        XCTAssertNil(shown(trainer: nil), "no Trainer chosen yet")
        XCTAssertEqual(shown(failed: try clip("squat_wall_sit").file), "squat_bodyweight-male.mp4", "another clip's failure")
    }

    func testTheCardShowsTheClipAndFallsBackToThePicturesWhenItCannotPlay() async throws {
        try requireClips()
        try await assertCard(plays: try library(), reads: "Bodyweight Squat, trainer showing the movement")

        let broken = try folder(naming: ["squat_bodyweight-male"])
        try Data("not a video".utf8).write(to: broken.appending(path: "squat_bodyweight-male.mp4"))
        try await assertCard(
            plays: ExerciseClipLibrary(folder: broken), reads: "Bodyweight Squat, trainer showing start and end positions"
        )
    }

    private func assertCard(plays clips: ExerciseClipLibrary, reads label: String, line: UInt = #line) async throws {
        let url = try XCTUnwrap(Bundle(for: AppState.self).url(forResource: "Exercises", withExtension: "json"))
        let exercise = try XCTUnwrap(JSONDecoder().decode([Exercise].self, from: Data(contentsOf: url)).first { $0.id == "squat_bodyweight" })
        let card = ExerciseDemoView(prescription: PrescribedExercise(id: UUID(), exercise: exercise, sets: 4, reps: 20, restSeconds: 60))
            .environment(\.trainer, .male)
            .environment(\.exerciseClips, clips)
        let (host, window) = await HostedSurface.host(card, size: CGSize(width: 361, height: 240), settleFor: 0.5)
        windows.append(window)
        try await HostedSurface.settle(until: { AccessibilityTree.labels(in: host.view) == [label] }, timeout: 5, line: line)
    }

    // MARK: - The order of the frames

    func testAClipLoopsWithTimesThatOnlyRise() async throws {
        let sent = try await times(of: clip("squat_bodyweight"), count: 126 * 3)
        XCTAssertEqual(sent, (0..<126 * 3).map { CMTimeMultiply(Self.frame, multiplier: Int32($0)) })
    }

    func testAHoldPlaysIntoThePoseAndThenOnlyThePose() async throws {
        let clip = try clip("squat_wall_sit", holdsPose: true)
        let sent = try await frames(of: clip, count: 117 + 84 * 2 + 1)
        let whole = try await frames(of: self.clip("squat_wall_sit"), count: 150)
        XCTAssertEqual(sent.map(\.presentationTimeStamp), sent.indices.map { CMTimeMultiply(Self.frame, multiplier: Int32($0)) })
        let order = Array(0..<117) + Array(33..<117) + Array(33..<117) + [33]
        XCTAssertEqual(try sent.map(picture), try order.map { try picture(whole[$0]) })
    }

    func testAHoldTooShortToLoopStopsOnItsFrame() async throws {
        let sent = try await times(of: clip("mobility_forward_fold", holdsPose: true), count: 500)
        XCTAssertEqual(sent.count, 75)
        XCTAssertEqual(sent.last, CMTimeMultiply(Self.frame, multiplier: 74))
    }

    func testAHoldThatDoesNotOpenOnAKeyframeOrLiesOutsideTheClipIsRefused() async throws {
        let clip = try await load(clip("squat_wall_sit"))
        XCTAssertNotNil(ClipFeed(clip, playback: .hold(.loop(from: 33, to: 117))))
        XCTAssertNil(ClipFeed(clip, playback: .hold(.loop(from: 34, to: 117))), "the picture would break up at the jump")
        XCTAssertNil(ClipFeed(clip, playback: .hold(.loop(from: 33, to: 151))))
        XCTAssertNil(ClipFeed(clip, playback: .hold(.still(at: 150))))
    }

    private func load(_ clip: TrainerClip) async throws -> ExerciseClip {
        let read = await ExerciseClip.load(clip.file)
        return try XCTUnwrap(read)
    }

    private func frames(of clip: TrainerClip, count: Int) async throws -> [CMSampleBuffer] {
        let read = try await load(clip)
        var feed = try XCTUnwrap(ClipFeed(read, playback: clip.playback))
        var sent: [CMSampleBuffer] = []
        while sent.count < count, let sample = feed.nextSample() { sent.append(sample) }
        return sent
    }

    private func times(of clip: TrainerClip, count: Int) async throws -> [CMTime] {
        try await frames(of: clip, count: count).map(\.presentationTimeStamp)
    }

    private func picture(_ sample: CMSampleBuffer) throws -> Data { try XCTUnwrap(sample.dataBuffer).dataBytes() }

    // MARK: - The player

    private func requireClips() throws {
        guard #available(iOS 17.4, *) else { throw XCTSkip("clips need iOS 17.4") }
    }

    @available(iOS 17.4, *)
    private func show(_ clip: TrainerClip, paused: Bool = false) async -> ClipPlayerView {
        let player = ClipPlayerView(clip: clip)
        player.isPaused = paused
        let hosted = await HostedSurface.host(Hosted(player: player), size: CGSize(width: 320, height: 180), settleFor: 0.1)
        windows.append(hosted.window)
        return player
    }

    @available(iOS 17.4, *)
    private struct Hosted: UIViewRepresentable {
        let player: ClipPlayerView
        func makeUIView(context: Context) -> ClipPlayerView { player }
        func updateUIView(_ view: ClipPlayerView, context: Context) {}
    }

    @available(iOS 17.4, *)
    private func waitForPicture(_ player: ClipPlayerView, line: UInt = #line) async throws {
        try await HostedSurface.settle(until: { player.showsClip }, timeout: 10, line: line)
    }

    func testOnlyOneClipIsOpenAtATime() async throws {
        guard #available(iOS 17.4, *) else { return try requireClips() }
        let rest = await show(try clip("squat_wall_sit"))
        try await waitForPicture(rest)
        let card = await show(try clip("squat_bodyweight"))
        try await waitForPicture(card)
        XCTAssertTrue(card.isPlaying)
        XCTAssertFalse(rest.isPlaying)
        XCTAssertFalse(rest.showsClip)
    }

    func testAPauseStopsTheClipOnItsFrameAndResumeGoesOnFromThere() async throws {
        guard #available(iOS 17.4, *) else { return try requireClips() }
        let player = await show(try clip("squat_bodyweight"))
        try await waitForPicture(player)
        try await HostedSurface.settle(until: { player.clock.time.seconds > 0.3 })
        player.isPaused = true
        let stopped = player.clock.time
        try await Task.sleep(for: .seconds(0.4))
        XCTAssertEqual(player.clock.time, stopped)
        XCTAssertTrue(player.showsClip, "the clip's own frame stays, not the first picture")
        player.isPaused = false
        let resumed = player.clock.time
        XCTAssertLessThan((resumed - stopped).seconds, 0.1)
        try await HostedSurface.settle(until: { player.clock.time > resumed })
    }

    func testAClipThatArrivesDuringAPauseStandsOnItsFirstFrame() async throws {
        guard #available(iOS 17.4, *) else { return try requireClips() }
        let player = await show(try clip("squat_bodyweight"), paused: true)
        try await waitForPicture(player)
        XCTAssertEqual(player.clock.time, .zero)
        player.isPaused = false
        try await HostedSurface.settle(until: { player.clock.time.seconds > 0.1 })
    }

    func testLeavingTheAppStopsTheClipAndComingBackStartsItFromTheFirstFrame() async throws {
        guard #available(iOS 17.4, *) else { return try requireClips() }
        let player = await show(try clip("squat_bodyweight"))
        try await waitForPicture(player)
        try await HostedSurface.settle(until: { player.clock.time.seconds > 0.5 })
        NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        XCTAssertFalse(player.isPlaying)
        XCTAssertFalse(player.showsClip)
        XCTAssertEqual(player.clock.rate, 0)
        NotificationCenter.default.post(name: UIApplication.willEnterForegroundNotification, object: nil)
        XCTAssertTrue(player.isPlaying)
        XCTAssertLessThan(player.clock.time.seconds, 0.3)
        try await waitForPicture(player)
    }
}
