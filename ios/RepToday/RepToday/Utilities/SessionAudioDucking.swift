import AVFoundation

/// Owns the app's one audio session for the session's sounds: the tones (US-CC10), the voice (US-VC03) and
/// the audio that keeps a voiced session going with the phone locked (US-VL01).
///
/// For a tone or a line said with the app open, `.playback` with `.duckOthers` lowers other audio rather than
/// stopping it, and is audible over the silent switch; deactivating with `.notifyOthersOnDeactivation` brings
/// it back to full volume. The session is activated for the first sound and released after the last, so
/// sounds in a row lower the music once.
///
/// A voiced session instead holds the session for its whole length (`holdForSession`), because iOS keeps an
/// app running off screen only while its audio session is active and playing. While it is held, `begin` and
/// `end` leave the session alone.
enum SessionAudioDucking {
    typealias Token = Int

    /// How a voiced session holds the audio session (ADR-0030).
    enum SessionHold: Equatable {
        /// Other audio was playing: the session mixes with it, so the member's music never stops, and the
        /// voice is said in the system's own speech session, which lowers the music while it talks. The
        /// headphone and lock-screen button stay with the music, since iOS gives them only to an app that
        /// does not mix.
        case mixing
        /// Nothing else was playing: the session does not mix, so the headphone and lock-screen button
        /// pause and resume the workout.
        case exclusive
    }

    /// Serializes every use of the audio session. `begin`, `end`, `holdForSession` and `releaseSession` run
    /// on it.
    static let queue = DispatchQueue(label: "com.reptoday.session-audio")

    private static var held: Set<Token> = []
    private static var nextToken: Token = 0
    /// How the running voiced session holds the audio session, or `nil` when none does.
    private(set) static var sessionHold: SessionHold?

    /// Lower other audio until `end` is called with the returned token, or until `timeout` passes, so a
    /// completion callback that never arrives cannot leave the user's music quiet.
    static func begin(timeout: DispatchTimeInterval) -> Token {
        dispatchPrecondition(condition: .onQueue(queue))
        if held.isEmpty, sessionHold == nil {
            // Set each time: a voiced session that held the session before left it mixing without ducking.
            try? AVAudioSession.sharedInstance().setCategory(.playback, options: [.duckOthers])
            try? AVAudioSession.sharedInstance().setActive(true)
        }
        let token = nextToken
        nextToken += 1
        held.insert(token)
        queue.asyncAfter(deadline: .now() + timeout) { end(token) }
        return token
    }

    /// Release one sound. A second call for the same token does nothing.
    static func end(_ token: Token) {
        dispatchPrecondition(condition: .onQueue(queue))
        guard held.remove(token) != nil, held.isEmpty, sessionHold == nil else { return }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// Hold the audio session for a voiced session until `releaseSession`, mixing with other audio when some
    /// is playing and taking the session alone when none is. Called again after an interruption, it decides
    /// afresh: music started during the pause is mixed with, not stopped.
    @discardableResult
    static func holdForSession() -> SessionHold {
        dispatchPrecondition(condition: .onQueue(queue))
        let session = AVAudioSession.sharedInstance()
        let hold: SessionHold = session.isOtherAudioPlaying ? .mixing : .exclusive
        try? session.setCategory(.playback, mode: .default, options: hold == .mixing ? [.mixWithOthers] : [])
        try? session.setActive(true)
        sessionHold = hold
        return hold
    }

    /// End a voiced session's hold. Other audio returns to full volume unless a tone is still sounding.
    static func releaseSession() {
        dispatchPrecondition(condition: .onQueue(queue))
        guard sessionHold != nil else { return }
        sessionHold = nil
        if held.isEmpty {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }
}
