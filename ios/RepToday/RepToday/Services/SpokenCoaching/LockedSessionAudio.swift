import AVFoundation
import MediaPlayer

/// What the audio of a voiced session reports to the player (US-VL02). Delivered on the main thread.
enum LockedSessionAudioEvent: Equatable {
    /// The headphone or lock-screen button: `true` play, `false` pause, `nil` toggle.
    case playPause(play: Bool?)
    /// A phone call or another app took the sound away. The session stays paused until the member resumes.
    case interrupted
}

/// The audio that keeps a voiced session going with the phone locked (US-VL01, ADR-0030), and the headphone
/// and lock-screen button that pauses it (US-VL02). Held only while a session with the voice on is running,
/// so the background audio mode is used for nothing else. Tests record the calls instead.
protocol LockedSessionAudio: AnyObject {
    var onEvent: ((LockedSessionAudioEvent) -> Void)? { get set }
    /// Hold the audio session for the session. Calling it again after an interruption takes it back.
    func start()
    /// `isPlaying`: a countdown is running, which the lock screen shows. `isTicking`: the app is off screen
    /// and counting, so the clock tick plays between lines.
    func update(isPlaying: Bool, isTicking: Bool)
    /// Let go of the audio session, after the line being said ends.
    func stop()
}

/// Holds nothing: the mock container's, for tests and previews.
final class SilentLockedSessionAudio: LockedSessionAudio {
    var onEvent: ((LockedSessionAudioEvent) -> Void)?
    func start() {}
    func update(isPlaying: Bool, isTicking: Bool) {}
    func stop() {}
}

/// Calls the player twice a second while the app is off screen, where no countdown view is drawn to do it.
protocol SessionTicker: AnyObject {
    func start(_ tick: @escaping () -> Void)
    func stop()
}

final class TimerSessionTicker: SessionTicker {
    private var timer: Timer?

    func start(_ tick: @escaping () -> Void) {
        timer?.invalidate()
        let timer = Timer(timeInterval: 0.5, repeats: true) { _ in tick() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }
}

/// The real audio: the `audio` background mode, an audio session held for the whole voiced session, and an
/// audio engine that plays a soft clock tick every five seconds while the app is off screen.
///
/// iOS keeps an app running off screen only while it plays audible content, and Apple's rules allow the
/// background audio mode only for that ("The app plays audible content in the background"). Between the
/// voice's lines the tick is that content; silence was not tried, because no Apple text allows it. This is
/// the technique the locked-phone check proved on a real iPhone (`artifacts/reports/US-LC01/validation.md`).
final class SystemLockedSessionAudio: LockedSessionAudio {
    var onEvent: ((LockedSessionAudioEvent) -> Void)?

    /// How long the audio session stays held after `stop`, so "Session complete." is said to its end.
    private static let releaseDelay: TimeInterval = 4
    private static let tickInterval: TimeInterval = 5

    private let queue = SessionAudioDucking.queue
    // Everything below is confined to `queue`.
    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var isHeld = false
    private var isPlaying = false
    private var isTicking = false
    /// Bumped by every `start` and `stop`, so a delayed release meant for an earlier session does nothing.
    private var generation = 0
    private var observers: [NSObjectProtocol] = []

    init() {
        SessionAudioDiagnostics.watchCalls()
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: nil
        ) { [weak self] note in self?.interruption(note) })
        observers.append(center.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: nil, queue: nil
        ) { [weak self] _ in self?.queue.async { self?.restartAfterRouteChange() } })
    }

    deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    func start() {
        queue.async { [self] in
            generation += 1
            let hold = SessionAudioDucking.holdForSession()
            isHeld = true
            SessionAudioDiagnostics.log("hold", ["mode": hold == .mixing ? "mixing" : "exclusive"])
            startEngine()
            DispatchQueue.main.async { [weak self] in self?.setRemoteCommands(enabled: hold == .exclusive) }
        }
    }

    func update(isPlaying: Bool, isTicking: Bool) {
        queue.async { [self] in
            guard isHeld else { return }
            self.isPlaying = isPlaying
            setTicking(isPlaying && isTicking)
            DispatchQueue.main.async { Self.setNowPlayingRate(isPlaying ? 1 : 0) }
        }
    }

    func stop() {
        queue.async { [self] in
            guard isHeld else { return }
            setTicking(false)
            generation += 1
            let ending = generation
            queue.asyncAfter(deadline: .now() + Self.releaseDelay) { [self] in
                guard generation == ending, isHeld else { return }
                isHeld = false
                engine?.stop()
                SessionAudioDucking.releaseSession()
                SessionAudioDiagnostics.log("release")
            }
            DispatchQueue.main.async { [weak self] in self?.setRemoteCommands(enabled: false) }
        }
    }

    // MARK: - The tick

    private func startEngine() {
        dispatchPrecondition(condition: .onQueue(queue))
        if engine == nil {
            let engine = AVAudioEngine()
            let player = AVAudioPlayerNode()
            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: Self.tickFormat)
            self.engine = engine
            self.player = player
        }
        guard let engine, !engine.isRunning else { return }
        engine.prepare()
        do { try engine.start() } catch { SessionAudioDiagnostics.log("engine-failed") }
    }

    /// `force` plays the tick afresh after the engine stopped under it.
    private func setTicking(_ on: Bool, force: Bool = false) {
        dispatchPrecondition(condition: .onQueue(queue))
        guard force || on != isTicking, let player else { return }
        isTicking = on
        player.stop()
        if on {
            if engine?.isRunning != true { startEngine() }
            player.scheduleBuffer(Self.tickLoop, at: nil, options: .loops)
            player.play()
        }
        SessionAudioDiagnostics.log(on ? "tick-on" : "tick-off")
    }

    /// A route change - headphones in or out - stops the engine; the tick carries on through the new route.
    private func restartAfterRouteChange() {
        guard isHeld, let engine, !engine.isRunning else { return }
        startEngine()
        setTicking(isTicking, force: true)
    }

    private static let tickFormat = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!

    /// Five seconds that open on a soft, short click and are otherwise silent, played on a loop.
    private static let tickLoop: AVAudioPCMBuffer = {
        let rate = tickFormat.sampleRate
        let frames = AVAudioFrameCount(rate * tickInterval)
        let buffer = AVAudioPCMBuffer(pcmFormat: tickFormat, frameCapacity: frames)!
        buffer.frameLength = frames
        let samples = buffer.floatChannelData![0]
        for frame in 0..<Int(frames) { samples[frame] = 0 }
        for frame in 0..<Int(rate * 0.04) {
            let t = Double(frame) / rate
            samples[frame] = Float(0.2 * sin(2 * .pi * 1_800 * t) * exp(-t / 0.008))
        }
        return buffer
    }()

    // MARK: - Interruptions

    private func interruption(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        queue.async { [self] in
            SessionAudioDiagnostics.log(type == .began ? "interruption-began" : "interruption-ended")
            // The session stays paused after a call until the member resumes (US-VL02), so the end of an
            // interruption changes nothing; resuming calls `start` again.
            guard type == .began, isHeld else { return }
            setTicking(false)
            DispatchQueue.main.async { [weak self] in self?.onEvent?(.interrupted) }
        }
    }

    // MARK: - The headphone and lock-screen button (main thread)

    private var commandTargets: [(MPRemoteCommand, Any)] = []

    /// Only play and pause, and only while the session does not mix: iOS gives those buttons to an app that
    /// mixes with other audio only when nothing else plays, and the member's music keeps them (US-VL02).
    private func setRemoteCommands(enabled: Bool) {
        dispatchPrecondition(condition: .onQueue(.main))
        let center = MPRemoteCommandCenter.shared()
        commandTargets.forEach { command, target in command.removeTarget(target) }
        commandTargets = []
        guard enabled else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        let handlers: [(MPRemoteCommand, Bool?)] = [
            (center.playCommand, true), (center.pauseCommand, false), (center.togglePlayPauseCommand, nil)
        ]
        for (command, play) in handlers {
            command.isEnabled = true
            let target = command.addTarget { [weak self] _ in
                SessionAudioDiagnostics.log("button", ["play": play.map { $0 ? "play" : "pause" } ?? "toggle"])
                self?.onEvent?(.playPause(play: play))
                return .success
            }
            commandTargets.append((command, target))
        }
        for command in [
            center.nextTrackCommand, center.previousTrackCommand, center.skipForwardCommand,
            center.skipBackwardCommand, center.seekForwardCommand, center.seekBackwardCommand,
            center.changePlaybackPositionCommand, center.changePlaybackRateCommand
        ] as [MPRemoteCommand] {
            command.isEnabled = false
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: Self.nowPlayingTitle,
            MPNowPlayingInfoPropertyPlaybackRate: 1.0
        ]
    }

    static let nowPlayingTitle = "Workout"

    private static func setNowPlayingRate(_ rate: Double) {
        guard var info = MPNowPlayingInfoCenter.default().nowPlayingInfo else { return }
        info[MPNowPlayingInfoPropertyPlaybackRate] = rate
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}
