import Foundation

/// The session lengths Rep Today offers, and the longest one: the one owner of the length vocabulary
/// (the 30-minute session cap, US-SC01).
///
/// Every surface that offers a length reads `choices` (the Ready Screen's chips, onboarding's
/// "How long do you usually have?" grid and its story strip), and every place a stored, learned or
/// requested length enters snaps or clamps through here (`User.Duration` decoding and seeding, Default
/// Duration learning, today's choices, the engine's entry), so no length longer than `longest` reaches
/// the engine, the Ready Screen or the Coach. A length outside the choices is snapped silently: nothing
/// about it is shown to the user.
///
/// Past records are not lengths on offer and are never rewritten through here: a `WorkoutLog`'s
/// `requestedMinutes`, an Outside Activity's 1-600 minutes and `UserProfile.typicalAvailableMinutes`
/// keep what was stored, and a session saved before the cap plays out as built.
enum SessionLength {
    /// The lengths on offer, ascending. Ascending order is what makes `snapped(_:)` resolve a tie to the
    /// shorter, gentler length.
    static let choices = [5, 10, 15, 20, 30]

    /// The shortest and longest lengths, as a range (`5...30`).
    static let range = shortest...longest

    /// The shortest length on offer.
    static var shortest: Int { choices[0] }

    /// The longest length on offer: no session is built longer than this.
    static var longest: Int { choices[choices.count - 1] }

    /// Whether `minutes` is one of the lengths on offer.
    static func isOffered(_ minutes: Int) -> Bool {
        choices.contains(minutes)
    }

    /// The length on offer nearest to `minutes`. A value exactly between two lengths resolves to the
    /// shorter one (`min(by:)` keeps the first of equal distances, and `choices` is ascending), and
    /// anything past `longest` snaps to it.
    static func snapped(_ minutes: Double) -> Int {
        choices.min { abs(Double($0) - minutes) < abs(Double($1) - minutes) } ?? shortest
    }

    /// The length on offer nearest to `minutes`; see `snapped(_:)` for the tie-break.
    static func snapped(_ minutes: Int) -> Int {
        snapped(Double(minutes))
    }

    /// `minutes` held inside `range`, for the engine's entry: a request inside the range is sized as
    /// asked, one outside it is sized at the nearest end.
    static func clamped(_ minutes: Int) -> Int {
        min(max(minutes, range.lowerBound), range.upperBound)
    }
}
