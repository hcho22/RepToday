import Foundation

/// Decides when the voice speaks during a session (US-VC02), for `ActiveSessionViewModel`.
///
/// The player tells it what happened and it picks the line. Every line replaces the one before, so the voice
/// never runs behind the clock, and the last three seconds are three separate words, each said on its own
/// second, so a pause, a skip or added time never leaves an old countdown running.
final class SpokenCoach {
    private let speaker: SpokenCoachingSpeaker
    /// Whether the user has Premium and turned the voice on, read at each moment.
    private let isOn: () -> Bool
    private let voiceOverActive: () -> Bool

    /// The line last spoken and when it should be over.
    private var said: (moment: SpokenCoachingMoment, ends: Date)?
    /// The line a pause cut off, said again on resume.
    private var interrupted: SpokenCoachingMoment?
    /// The prescription whose name the user has heard to the end, so its effort opens with "Go." alone.
    private var heardMoveID: UUID?
    /// The last second counted aloud in the running countdown.
    private var lastCount: Int?
    private var passedHalfway = false

    init(speaker: SpokenCoachingSpeaker, isOn: @escaping () -> Bool, voiceOverActive: @escaping () -> Bool) {
        self.speaker = speaker
        self.isOn = isOn
        self.voiceOverActive = voiceOverActive
    }

    /// Whether the voice speaks right now. While it does, the tones stay silent (US-VC03).
    var isAudible: Bool { isOn() && !voiceOverActive() }

    // MARK: - What happened in the session

    func restStarted(next: PrescribedExercise, isSwitchingSides: Bool, at date: Date) {
        resetCountdown()
        say(isSwitchingSides ? .switchSides : .rest(next: next), at: date)
    }

    func effortStarted(_ move: PrescribedExercise, at date: Date) {
        resetCountdown()
        noteHeardMove(asOf: date)
        say(.effort(announcing: heardMoveID == move.id ? nil : move), at: date)
    }

    func sessionCompleted(at date: Date) {
        resetCountdown()
        say(.sessionComplete, at: date)
    }

    /// Called on every tick of a running countdown: says the midpoint of an effort and the last three
    /// seconds of an effort or a rest, each once. A countdown the opening line leaves no room for is not
    /// started part-way.
    func tick(remaining: Int, total: Int, isEffort: Bool, at date: Date) {
        guard remaining > 0 else { return }
        let hasRoom = said.map { date >= $0.ends } ?? true

        if isEffort, !passedHalfway, 2 * remaining <= total {
            passedHalfway = true
            if hasRoom, remaining > Self.countFrom + 1 { say(.halfway, at: date) }
        }

        guard remaining <= Self.countFrom, isAudible else { return }
        if let lastCount {
            guard remaining < lastCount else { return }
        } else {
            guard remaining == Self.countFrom, hasRoom else { return }
        }
        lastCount = remaining
        say(.count(remaining), at: date)
    }

    /// The user added time: a count or a midpoint being said is no longer true, and comes again later.
    func timeAdded(at date: Date) {
        if lastCount != nil {
            lastCount = nil
            silence()
        } else if let said, said.moment == .halfway, date < said.ends {
            passedHalfway = false
            silence()
        }
    }

    /// The session paused: stop mid-word and keep the line for `resumed`.
    func paused(at date: Date) {
        noteHeardMove(asOf: date)
        if let said, date < said.ends, said.moment.isRepeatedAfterPause { interrupted = said.moment }
        silence()
    }

    func resumed(at date: Date) {
        guard let interrupted else { return }
        say(interrupted, at: date)
    }

    /// What was being said no longer holds and nothing replaces it yet: a swap asked for, a hold stopped, the
    /// session closed.
    func stop() {
        interrupted = nil
        heardMoveID = nil
        silence()
    }

    /// The voice went on or off mid-session: the button, Premium arriving or ending, VoiceOver. Off stops it;
    /// on says where the session is - now, or on resume when it is paused.
    func audibilityChanged(situation: SpokenCoachingMoment?, isPaused: Bool, at date: Date) {
        guard isAudible else { return stop() }
        guard let situation else { return }
        if isPaused {
            interrupted = situation
        } else {
            say(situation, at: date)
        }
    }

    // MARK: - Private

    private static let countFrom = 3

    private func say(_ moment: SpokenCoachingMoment, at date: Date) {
        interrupted = nil
        guard isAudible else { return }
        noteHeardMove(asOf: date)
        let line = SpokenCoachingScript.line(for: moment)
        said = (moment, date.addingTimeInterval(SpokenCoachingScript.estimatedSeconds(line)))
        speaker.speak(line)
    }

    private func silence() {
        said = nil
        speaker.stop()
    }

    private func resetCountdown() {
        lastCount = nil
        passedHalfway = false
    }

    private func noteHeardMove(asOf date: Date) {
        if let said, let move = said.moment.namedMove, date >= said.ends { heardMoveID = move.id }
    }
}
