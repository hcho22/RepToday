import Foundation

/// The one age policy (ADR-0025): the app from 13, an account from 16, the Coach and any Premium offer
/// from 18. An unknown age (`nil`) is treated as too young for all three account-side rules, never as an
/// adult. The server enforces the same numbers and the same ageing rule (`convex/agePolicy.ts`).
enum AgePolicy {
    /// The youngest age setup offers.
    static let appMinimum = 13
    /// The youngest age that may have an account. Clerk's terms bar younger people's data.
    static let accountMinimum = 16
    /// The youngest age that may use the Coach or be offered Premium. OpenAI's agreement bars minors.
    static let adultMinimum = 18

    /// The ages the app's age question offers.
    static let answerRange = appMinimum...100
    /// Where the age question's first press lands. Until then it has no answer.
    static let questionStart = 30

    static func mayHaveAccount(_ age: Int?) -> Bool { isAtLeast(accountMinimum, age) }
    static func mayUseCoach(_ age: Int?) -> Bool { isAtLeast(adultMinimum, age) }
    static func mayBeOfferedPremium(_ age: Int?) -> Bool { isAtLeast(adultMinimum, age) }

    /// Whether a recorded age rules an account out. Unlike `mayHaveAccount`, an unknown age does not: an
    /// account already signed in is only ever held back by an age someone gave.
    static func rulesOutAccount(_ age: Int?) -> Bool { age.map { $0 < accountMinimum } ?? false }

    private static func isAtLeast(_ minimum: Int, _ age: Int?) -> Bool { age.map { $0 >= minimum } ?? false }

    /// A year of the ageing rule: 366 days, so an age is never counted up too early.
    static let ageingYear: TimeInterval = 366 * 24 * 60 * 60
    /// An answer dated before this was not given in Rep Today (2026-01-01 UTC), so it is never aged.
    private static let earliestRecord = Date(timeIntervalSince1970: 1_767_225_600)

    /// The age now, from an answer given at `recordedAt`: the answer stays as it was given, so the full
    /// years since then are added. `nil` when the answer is not a plausible age.
    static func age(recorded: Int, at recordedAt: Date, asOf now: Date) -> Int? {
        guard (1...120).contains(recorded) else { return nil }
        guard recordedAt >= earliestRecord, recordedAt <= now else { return recorded }
        return recorded + Int(now.timeIntervalSince(recordedAt) / ageingYear)
    }
}

extension User {
    /// How old the user is, from the age they gave, or `nil` when the profile holds no plausible one.
    func age(asOf now: Date) -> Int? {
        AgePolicy.age(recorded: profile.age, at: profile.ageRecordedAt ?? createdAt, asOf: now)
    }
}

/// An age someone gave, and when.
struct AgeAnswer: Equatable, Sendable {
    let age: Int
    let givenAt: Date

    func age(asOf now: Date) -> Int? {
        AgePolicy.age(recorded: age, at: givenAt, asOf: now)
    }
}
