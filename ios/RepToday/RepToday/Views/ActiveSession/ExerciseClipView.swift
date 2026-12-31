import AVFoundation
import SwiftUI

private struct ExerciseClipsKey: EnvironmentKey {
    static let defaultValue = ExerciseClipLibrary.bundled
}

extension EnvironmentValues {
    /// The clips the exercise card may play.
    var exerciseClips: ExerciseClipLibrary {
        get { self[ExerciseClipsKey.self] }
        set { self[ExerciseClipsKey.self] = newValue }
    }
}

/// The Trainer's clip on the stage (ADR-0039): the whole movement, silent and looping, over the day's floor
/// glow. The clip is shown whole, never cropped, and its background is see-through.
@available(iOS 17.4, *)
struct ExerciseClipView: View {
    let exerciseName: String
    let clip: TrainerClip
    let isPaused: Bool
    let onFailure: () -> Void

    @Environment(\.dayTone) private var tone

    var body: some View {
        ZStack {
            GeometryReader { proxy in
                FloorGlow(tone: tone, frame: proxy.size, width: proxy.size.width * 0.86)
            }
            // Another clip is another player, so nothing of the last one can show under it.
            ClipPlayer(clip: clip, isPaused: isPaused, onFailure: onFailure)
                .id(clip.file)
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(TrainerPoseCopy.clipAccessibilityLabel(exerciseName: exerciseName))
    }
}

@available(iOS 17.4, *)
private struct ClipPlayer: UIViewRepresentable {
    let clip: TrainerClip
    let isPaused: Bool
    let onFailure: () -> Void

    func makeUIView(context: Context) -> ClipPlayerView { ClipPlayerView(clip: clip) }

    func updateUIView(_ view: ClipPlayerView, context: Context) {
        view.onFailure = onFailure
        view.isPaused = isPaused
    }

    static func dismantleUIView(_ view: ClipPlayerView, coordinator: ()) { view.close() }
}

/// Plays one clip on a display layer with a clock of its own. It uses no `AVPlayer` and no audio session, so
/// it can never interrupt the user's music or the workout voice.
@available(iOS 17.4, *)
final class ClipPlayerView: UIView {
    var onFailure: () -> Void = {}

    /// Stops the clip on the frame it shows, and goes on from there.
    var isPaused = false {
        didSet { if isPaused != oldValue, isPlaying { runClock() } }
    }

    /// The clip's own clock: how long it has played since its first frame.
    let clock: CMTimebase
    /// Whether frames are being sent. A paused clip still counts: only its clock stands still.
    private(set) var isPlaying = false
    /// Whether the clip has a picture of its own. Until then its poster shows, never both: the clip is
    /// see-through, so the poster would show behind the moving Trainer.
    var showsClip: Bool { poster.isHidden }

    private let clip: TrainerClip
    private let display = AVSampleBufferDisplayLayer()
    private let poster = UIImageView()
    private let queue = DispatchQueue(label: "exercise-clip", qos: .userInitiated)
    private var frames: ExerciseClip?
    private var isAway = UIApplication.shared.applicationState == .background
    private var observers: [NSObjectProtocol] = []
    private var statusWatch: NSKeyValueObservation?

    /// The one player whose clip is open. A new card can appear before the old one is taken down.
    private static weak var open: ClipPlayerView?

    init(clip: TrainerClip) {
        self.clip = clip
        var made: CMTimebase?
        CMTimebaseCreateWithSourceClock(allocator: nil, sourceClock: CMClockGetHostTimeClock(), timebaseOut: &made)
        // It fails only when memory is exhausted.
        clock = made!
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        poster.image = UIImage(contentsOfFile: clip.poster.path)
        poster.contentMode = .scaleAspectFit
        addSubview(poster)
        display.videoGravity = .resizeAspect
        // The session decides when the phone may lock (`ActiveSessionView`).
        display.preventsDisplaySleepDuringVideoPlayback = false
        display.controlTimebase = clock
        layer.addSublayer(display)
        observe()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    override func layoutSubviews() {
        super.layoutSubviews()
        poster.frame = bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        display.frame = bounds
        CATransaction.commit()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { close() } else { play() }
    }

    /// Stops the clip and lets its frames go.
    func close() {
        stop()
        frames = nil
        if Self.open === self { Self.open = nil }
    }

    /// Plays from the first frame, once the clip is read.
    private func play() {
        guard window != nil, !isAway else { return }
        if Self.open !== self {
            Self.open?.close()
            Self.open = self
        }
        guard let frames else {
            Task { [weak self, file = clip.file] in
                let read = await ExerciseClip.load(file)
                guard let self, Self.open === self, self.frames == nil else { return }
                guard let read else { return self.onFailure() }
                self.frames = read
                self.play()
            }
            return
        }
        guard var feed = ClipFeed(frames, playback: clip.playback) else { return onFailure() }
        stop()
        CMTimebaseSetTime(clock, time: .zero)
        isPlaying = true
        let renderer = display.sampleBufferRenderer
        renderer.requestMediaDataWhenReady(on: queue) {
            while renderer.isReadyForMoreMediaData {
                guard let sample = feed.nextSample() else { return renderer.stopRequestingMediaData() }
                renderer.enqueue(sample)
            }
        }
        runClock()
    }

    private func stop() {
        isPlaying = false
        CMTimebaseSetRate(clock, rate: 0)
        poster.isHidden = false
        let renderer = display.sampleBufferRenderer
        // On the queue the frames are sent from: a frame sent after the flush would play over the next start.
        queue.sync {
            renderer.stopRequestingMediaData()
            renderer.flush(removingDisplayedImage: true)
        }
    }

    private func runClock() { CMTimebaseSetRate(clock, rate: isPaused ? 0 : 1) }

    private func observe() {
        func on(_ name: Notification.Name, _ object: Any? = nil, _ action: @escaping @MainActor (ClipPlayerView) -> Void) {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { if let self { action(self) } }
            })
        }
        on(UIApplication.didEnterBackgroundNotification) { view in
            view.isAway = true
            view.stop()
        }
        on(UIApplication.willEnterForegroundNotification) { view in
            view.isAway = false
            view.play()
        }
        on(.AVSampleBufferDisplayLayerReadyForDisplayDidChange, display) { view in
            view.poster.isHidden = view.isPlaying && view.display.isReadyForDisplay
        }
        statusWatch = display.sampleBufferRenderer.observe(\.status) { [weak self] renderer, _ in
            guard renderer.status == .failed else { return }
            DispatchQueue.main.async { self?.rendererFailed() }
        }
    }

    /// iOS also fails the renderer when it takes the video decoder away as the app leaves. That is no fault of
    /// the clip, which starts again on return.
    private func rendererFailed() {
        guard isPlaying, UIApplication.shared.applicationState != .background else { return }
        close()
        onFailure()
    }
}
