import AVFoundation

/// Lowers the user's music or podcast while the session makes a sound, and restores it after (US-CC10,
/// US-VC03). The tones and the voice share it, so the app's one audio session is never released by one of
/// them while the other is still heard.
///
/// `.playback` with `.duckOthers` lowers other audio rather than stopping it, and is audible over the silent
/// switch; deactivating with `.notifyOthersOnDeactivation` brings it back to full volume. The session is
/// activated for the first sound and released after the last, so sounds in a row lower the music once.
enum SessionAudioDucking {
    typealias Token = Int

    /// Serializes every use of the audio session. `begin` and `end` run on it.
    static let queue = DispatchQueue(label: "com.reptoday.session-audio")

    private static var held: Set<Token> = []
    private static var nextToken: Token = 0
    private static var didConfigureCategory = false

    /// Lower other audio until `end` is called with the returned token, or until `timeout` passes, so a
    /// completion callback that never arrives cannot leave the user's music quiet.
    static func begin(timeout: DispatchTimeInterval) -> Token {
        dispatchPrecondition(condition: .onQueue(queue))
        if !didConfigureCategory {
            try? AVAudioSession.sharedInstance().setCategory(.playback, options: [.duckOthers])
            didConfigureCategory = true
        }
        if held.isEmpty { try? AVAudioSession.sharedInstance().setActive(true) }
        let token = nextToken
        nextToken += 1
        held.insert(token)
        queue.asyncAfter(deadline: .now() + timeout) { end(token) }
        return token
    }

    /// Release one sound. A second call for the same token does nothing.
    static func end(_ token: Token) {
        dispatchPrecondition(condition: .onQueue(queue))
        guard held.remove(token) != nil, held.isEmpty else { return }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
