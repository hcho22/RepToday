import AVFoundation

/// Says one line at a time (US-VC03). Tests record the lines instead.
protocol SpokenCoachingSpeaker: AnyObject {
    /// Say `line` now, cutting off whatever is still being said.
    func speak(_ line: String)
    /// Stop mid-word.
    func stop()
}

/// Says nothing: the mock container's speaker, for tests and previews.
final class SilentSpokenCoachingSpeaker: SpokenCoachingSpeaker {
    func speak(_ line: String) {}
    func stop() {}
}

/// The iPhone's own English voice. It needs no network, and it lowers the user's music or podcast while it
/// talks rather than stopping it (`SessionAudioDucking`).
final class SystemSpokenCoachingSpeaker: NSObject, SpokenCoachingSpeaker, AVSpeechSynthesizerDelegate {

    /// How long other audio stays lowered after a line. The gaps inside "three, two, one" are shorter, so
    /// music does not rise and fall between the words.
    private static let duckTail: DispatchTimeInterval = .milliseconds(1200)
    /// Longer than any line: releases the music even if the synthesizer never reports the end of one.
    private static let duckSafetyTimeout: DispatchTimeInterval = .seconds(20)

    private let queue = SessionAudioDucking.queue
    // Everything below is confined to `queue`.
    private lazy var synthesizer: AVSpeechSynthesizer = {
        let synthesizer = AVSpeechSynthesizer()
        synthesizer.delegate = self
        return synthesizer
    }()
    private lazy var voice = AVSpeechSynthesisVoice(language: "en-US")
    private var current: AVSpeechUtterance?
    private var duck: SessionAudioDucking.Token?

    func speak(_ line: String) {
        queue.async { [self] in
            let utterance = AVSpeechUtterance(string: line)
            utterance.voice = voice
            // Set before stopping, so the stopped line's callback is recognised as an old one.
            current = utterance
            if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
            // The new hold begins before the old one ends, so the music stays down across the two lines.
            let previous = duck
            duck = SessionAudioDucking.begin(timeout: Self.duckSafetyTimeout)
            if let previous { SessionAudioDucking.end(previous) }
            synthesizer.speak(utterance)
        }
    }

    func stop() {
        queue.async { [self] in
            current = nil
            if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
            if let duck { SessionAudioDucking.end(duck) }
            duck = nil
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        lineEnded(utterance)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        lineEnded(utterance)
    }

    private func lineEnded(_ utterance: AVSpeechUtterance) {
        queue.async { [self] in
            guard current === utterance, let finished = duck else { return }
            current = nil
            queue.asyncAfter(deadline: .now() + Self.duckTail) { [self] in
                SessionAudioDucking.end(finished)
                if duck == finished { duck = nil }
            }
        }
    }
}
