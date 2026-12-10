import Foundation

// MARK: - TrainingDay

/// One group of the fixed **Push -> Pull -> Legs** rotation (ADR-0012, `CONTEXT.md` "Training Day").
///
/// A Training Day trains one group only: a Push Day push, a Pull Day pull, a Legs Day squat and hinge.
/// Its only extras are the Core Sprinkle and the warm-up and cooldown bookends. The raw value is the
/// stored form.
enum TrainingDay: String, Codable, CaseIterable, Identifiable, Hashable {
    case push
    case pull
    case legs

    var id: String { rawValue }

    /// The rotation order. A Cycle is one pass through it.
    static let rotation: [TrainingDay] = [.push, .pull, .legs]

    /// The movement patterns this day trains. Groups never share a pattern, so a log's stations name
    /// exactly one day.
    var patterns: Set<MovementPattern> {
        switch self {
        case .push: return [.push]
        case .pull: return [.pull]
        case .legs: return [.squat, .hinge]
        }
    }

    /// The day's ladders (`progressionChainId`s) in their canonical order, the tie-break when two are
    /// equally due. A Push Day has two, so a 20-30 minute session's third main slot is a Practice
    /// Movement. A Pull Day has three but trains two at most (ADR-0028): the row ladder and **today's back
    /// accessory**, the posture ladder one Pull Day and the stability ladder the next, whichever is more due
    /// (`SessionAssembly`), with a Practice Movement in the third slot at 20-30 minutes. A Legs Day has four
    /// but trains three at most (ADR-0027): the squat and lunge ladders and **today's hinge**, the bridge
    /// ladder one Legs Day and the hip-hinge ladder the next, whichever was worked longer ago; a shorter Legs
    /// Day trains the stalest squat-side ladder and today's hinge.
    var ladders: [String] {
        switch self {
        case .push: return ["push_horizontal", "push_vertical"]
        case .pull: return [Self.pullRowLadder] + Self.pullAccessoryLadders
        case .legs: return Self.squatSideLadders + Self.hingeLadders
        }
    }

    /// A Pull Day's row ladder, trained on every Pull Day of 10 minutes or more: the only Pull ladder that
    /// counts toward the Pull Foundation (`FoundationLine.pullCountingChainId`).
    static let pullRowLadder = FoundationLine.pullCountingChainId

    /// A Pull Day's back-accessory ladders, in canonical order (posture wins a tie): one of them trains
    /// beside the row ladder each Pull Day, whichever is more due, so they take turns (ADR-0028). Neither
    /// counts toward a Foundation.
    static let pullAccessoryLadders = ["pull_postural", "pull_stability"]

    /// A Legs Day's squat-side ladders, in canonical order: the Squat side of the Legs Foundation.
    static let squatSideLadders = ["squat", "lunge"]

    /// A Legs Day's hinge ladders, in canonical order (the bridge ladder wins a tie): the Hinge side of
    /// the Legs Foundation, one of which is today's hinge on every Legs Day (ADR-0027).
    static let hingeLadders = ["hinge_bridge", "hinge_hip"]

    /// The line under Today's title: what the day works, in the user's words.
    var focusLine: String {
        switch self {
        case .push: return "Push work for chest, shoulders and arms."
        case .pull: return "Pull work for your back and posture."
        case .legs: return "Squats, lunges and hinges for legs and glutes."
        }
    }

    /// The name Today and the player show.
    var displayName: String {
        switch self {
        case .push: return "Push Day"
        case .pull: return "Pull Day"
        case .legs: return "Legs Day"
        }
    }
}

// MARK: - StationRole

/// What a station does in a session (US-TD02). Carried on the prescription and copied onto the log, so
/// progression can tell earned work from a preview: only `main` and `core` stations move a rung or the
/// Rep Ramp (`LoggedExercise.countsForProgression`).
enum StationRole: String, Codable, CaseIterable, Hashable {
    /// The current rung of one of the day's ladders.
    case main
    /// A Practice Movement: the next harder rung at low reps (or, with none, the rung below at volume
    /// reps). It never advances progression (ADR-0015).
    case practice
    /// The Core Sprinkle.
    case core
    /// A stretch in the Recovery flow offered on a Rest Day (US-TD05).
    case recovery

    /// Whether a station in this role may move a rung, the Rep Ramp or a Foundation: everything but a
    /// Practice Movement, which only previews the ladder.
    var advancesProgression: Bool {
        switch self {
        case .main, .core, .recovery: return true
        case .practice: return false
        }
    }
}
