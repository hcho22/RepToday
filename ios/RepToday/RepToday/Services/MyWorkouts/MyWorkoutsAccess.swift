import Foundation

/// Who sees My workouts on Today and what they can do there (US-OW02, US-OW03, ADR-0031).
///
/// Playing and deleting a saved workout are never gated: what a lapsed member saved stays theirs.
struct MyWorkoutsAccess: Equatable {
    /// What building and editing do.
    enum Building: Equatable {
        case allowed
        /// Opens the Premium screen.
        case opensPremium
        /// Not offered: Premium is for adults only (ADR-0026), so there is nothing to open.
        case hidden
    }

    /// Whether Today shows the My workouts row. Someone with neither Premium nor a saved workout sees Today
    /// as it was.
    let showsRow: Bool
    let building: Building

    init(isPremium: Bool, offersPremium: Bool, savedCount: Int) {
        showsRow = isPremium || savedCount > 0
        building = isPremium ? .allowed : (offersPremium ? .opensPremium : .hidden)
    }
}

/// The movements the workout builder offers (US-OW01).
enum MyWorkoutMovements {
    /// Every movement the app serves, whatever the user's level - a replay never advances a ladder, so the
    /// harder rungs are theirs to try - except those their injury areas exclude and those that may never
    /// share a session with one of `steps` (`Exercise.excludes`). The same movement may be added twice.
    static func offered(library: [Exercise], injuries: [String], alongside steps: [Exercise]) -> [Exercise] {
        library.filter { exercise in
            !MovementAccess.isWithdrawn(exercise)
                && ExercisePoolFilter.isBodyweight(exercise)
                && ExercisePoolFilter.isInjurySafe(exercise, injuries: injuries)
                && !steps.contains { exercise.excludes($0) }
        }
    }
}
