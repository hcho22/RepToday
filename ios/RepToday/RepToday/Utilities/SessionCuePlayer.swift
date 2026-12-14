import Foundation

#if canImport(UIKit)
import UIKit
import AudioToolbox
#endif

/// A distinct, non-verbal state cue for the hands-free follow-along player (US-CC10).
///
/// Each state the flow transitions through is marked by its own tone (and its own haptic), so the states
/// are tellable apart by ear - and by touch when the tone is muted or withheld. While the Premium voice
/// is on it speaks in place of the tones (`SpokenCoach`, US-VC03) and the haptics stay. One case per state:
///
/// - `.go` - an effort begins; start the work now. Fires when a work window auto-starts (begin the
///   reps), and when a strength/primal training hold's first leg auto-starts (`autoStartHoldIfNeeded`,
///   begin the hold); a bookend hold and a per-side hold's later side stay silent.
/// - `.halfway` - the (optional) midpoint of a work window.
/// - `.transition` - a short between-station transition inside a circuit round has begun (US-CC04).
/// - `.roundRest` - the bounded between-round rest has begun (US-CC04).
/// - `.done` - a set or hold leg has completed.
///
/// There is deliberately no case for the US-CC05 "Switch sides" beat: it fires no cue at all, so the
/// only completion cue a per-side bookend hold produces is one `.done` per leg.
enum SessionCue: CaseIterable {
    case go
    case halfway
    case transition
    case roundRest
    case done
}

/// The player's sensory-cue seam (US-CC10). It evolved from the single-cue US-K02 `RestTimerFeedback`
/// (one undifferentiated `restDidComplete()`) into a per-state vocabulary, without changing the shape
/// that keeps the view model testable: a spy that just records the firings is injected in tests, and
/// the real `SystemSessionCuePlayer` does the UIKit/AVFoundation work at the app boundary.
///
/// Every cue is **always** accompanied by a haptic (the project's "haptics with an audio alternative"
/// convention), so a muted user - or one running VoiceOver, where the tone is withheld to avoid
/// talking over speech - still perceives the state change. `suppressAudio` carries that decision
/// (VoiceOver running, or the spoken coaching speaking instead) to the boundary so it is observable in tests through the same spy seam: when it is set the
/// haptic still fires but the tone does not.
protocol SessionCuePlayer {
    /// Fire the cue for `cue`: a distinct haptic always, plus a distinct audio tone unless
    /// `suppressAudio` is set (VoiceOver or the spoken coaching, so the tone would collide with speech).
    func play(_ cue: SessionCue, suppressAudio: Bool)
}

/// Whether VoiceOver is speaking right now, so the player can withhold a tone that would talk over it
/// (US-CC10). Read at fire time. `false` off UIKit (headless tests), where the injected spy stands in.
func isVoiceOverRunningNow() -> Bool {
    #if canImport(UIKit)
    return UIAccessibility.isVoiceOverRunning
    #else
    return false
    #endif
}

/// The real cue player: a distinct system sound per state that **ducks** the user's own audio for the
/// tone's duration (never stops it) plus a distinct haptic. On platforms without UIKit (or in a
/// headless test process) it is a no-op, so the view model can default to it everywhere without a
/// compile guard at the call site.
///
/// **Ducking (the load-bearing part of US-CC10's "lowers, does not stop"):** a tone lowers the user's
/// music or podcast while it plays and then restores it, through `SessionAudioDucking`, which owns the
/// audio session the tones and the voice share.
///
/// **VoiceOver coordination:** on-device this is only fully real with VoiceOver actually speaking; the
/// view model decides suppression from `UIAccessibility.isVoiceOverRunning` and passes it here as
/// `suppressAudio`, and this type withholds the tone (and its duck) while still firing the haptic.
struct SystemSessionCuePlayer: SessionCuePlayer {
    func play(_ cue: SessionCue, suppressAudio: Bool) {
        #if canImport(UIKit)
        // The haptic always fires - it never collides with VoiceOver speech and it is the accessible
        // alternative for a muted user, so it is what guarantees every state change is perceivable.
        Self.playHaptic(for: cue)
        guard !suppressAudio else { return }
        Self.playDuckedTone(Self.soundID(for: cue))
        #endif
    }

    #if canImport(UIKit)
    /// A distinct system sound per state so the five states are tellable apart by ear. The exact IDs
    /// are audibly-distinct built-ins (no bundled asset, so no `docs/asset-attribution.md` row is
    /// owed); final tone selection is device-verifiable QA, but distinctness is structural here.
    private static func soundID(for cue: SessionCue) -> SystemSoundID {
        switch cue {
        case .go:         return 1113 // begin-recording: a rising "start now"
        case .halfway:    return 1105 // a soft, unobtrusive midpoint tock
        case .transition: return 1057 // "Tink": the short between-station beat
        case .roundRest:  return 1075 // a lower, longer tone for the round break
        case .done:       return 1114 // end-recording: a settling "that's the set"
        }
    }

    /// A distinct haptic per state, so a user relying on touch (muted, or VoiceOver with the tone
    /// withheld) can still tell the states apart. `.done` is a success notification; the pacing cues
    /// use impact weights that rise with the significance of the boundary.
    private static func playHaptic(for cue: SessionCue) {
        switch cue {
        case .done:
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        case .go:
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        case .roundRest:
            UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
        case .transition:
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        case .halfway:
            UISelectionFeedbackGenerator().selectionChanged()
        }
    }

    /// Longer than any tone, so the music is released even if a completion callback never arrives.
    private static let toneSafetyTimeout: DispatchTimeInterval = .seconds(5)

    /// Lower the user's audio, play the tone, then restore the audio once the tone finishes.
    private static func playDuckedTone(_ id: SystemSoundID) {
        SessionAudioDucking.queue.async {
            let token = SessionAudioDucking.begin(timeout: toneSafetyTimeout)
            AudioServicesPlaySystemSoundWithCompletion(id) {
                SessionAudioDucking.queue.async { SessionAudioDucking.end(token) }
            }
        }
    }
    #endif
}
