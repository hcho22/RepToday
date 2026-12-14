import Foundation

/// A moment of a session the voice speaks at (US-VC02).
enum SpokenCoachingMoment: Equatable {
    /// A rest has begun; `next` is the move it leads to.
    case rest(next: PrescribedExercise)
    /// The short beat between the two sides of a hold.
    case switchSides
    /// A work window or a hold leg has begun. `announcing` is its move when the user has not heard it named
    /// yet: the first move, or one reached by a skip, a swap or a cut rest.
    case effort(announcing: PrescribedExercise?)
    /// The voice was turned on part-way through an effort: the move on screen.
    case current(PrescribedExercise)
    case halfway
    /// One of the last three seconds of an effort or a rest.
    case count(Int)
    case sessionComplete

    /// The move this moment names, if any.
    var namedMove: PrescribedExercise? {
        switch self {
        case .rest(let move), .current(let move): return move
        case .effort(let move): return move
        case .switchSides, .halfway, .count, .sessionComplete: return nil
        }
    }

    /// Whether a pause that cuts this off should have it said again on resume. A count or a midpoint is
    /// about an instant that has gone by.
    var isRepeatedAfterPause: Bool {
        switch self {
        case .rest, .switchSides, .effort, .current: return true
        case .halfway, .count, .sessionComplete: return false
        }
    }
}

/// What the spoken coaching says at each moment, as plain text (US-VC02). It names moves and
/// counts time; it never counts reps and never gives form advice.
enum SpokenCoachingScript {

    static func line(for moment: SpokenCoachingMoment) -> String {
        switch moment {
        case .rest(let next): return "Rest. \(nextUp(next))"
        case .switchSides: return "Switch sides."
        case .effort(let move?): return "\(nextUp(move)) Go."
        case .effort(nil): return "Go."
        case .current(let move): return "\(nameAndTarget(move))."
        case .halfway: return "Halfway."
        case .count(let seconds): return "\(countWord(seconds))."
        case .sessionComplete: return "Session complete."
        }
    }

    private static func nextUp(_ move: PrescribedExercise) -> String { "Next: \(nameAndTarget(move))." }

    /// "Wide Push-Up, 15 reps", "Side Plank, 30 seconds per side": one set's target, since the voice leads
    /// one set at a time. A move the user typed is named as they typed it (`displayName`).
    private static func nameAndTarget(_ move: PrescribedExercise) -> String {
        let name = move.exercise.displayName
        let side = ActiveSessionView.perSideSuffix(move)
        if let reps = move.reps {
            return "\(name), \(CountWording.phrase(reps, singular: "rep", plural: "reps"))\(side)"
        }
        if let seconds = move.durationSeconds {
            return "\(name), \(CountWording.phrase(seconds, singular: "second", plural: "seconds"))\(side)"
        }
        return name
    }

    private static func countWord(_ seconds: Int) -> String {
        switch seconds {
        case 3: return "Three"
        case 2: return "Two"
        default: return "One"
        }
    }

    /// How long the built-in voice takes to say `line`, in seconds, to within half a second. `SpokenCoach` uses
    /// it to keep a count from talking over a line still being said, so it has to hold with no audio running.
    static func estimatedSeconds(_ line: String) -> TimeInterval {
        let pauses = line.filter { ".,:".contains($0) }.count
        return 0.4 + Double(line.count) / 15 + Double(pauses) * 0.2
    }
}
