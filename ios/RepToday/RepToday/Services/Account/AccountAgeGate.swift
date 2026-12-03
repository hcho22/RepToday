import Foundation

/// Whether the person on this phone may sign in to an account (ADR-0025).
enum AccountAgeStanding: Equatable, Sendable {
    /// 16 or over.
    case allowed
    /// No age is known, so it is asked first.
    case needsAge
    /// Under 16. Everything that needs no account keeps working.
    case tooYoung
}

/// The age check in front of every sign-in. `AccountSignInViewModel` is the one way to sign in, and it
/// asks this before every step that would reach Clerk, so nothing is sent for anyone under 16 or of
/// unknown age.
///
/// During setup an answer that was too young is kept on the phone (`keepRefusal`), so the same person
/// cannot go back and give a different one; erasing the phone's data clears it. After setup the profile
/// holds the answer, and no screen changes it.
@MainActor
struct AccountAgeGate {
    /// The age already known: the profile's, or the answer setup holds so far.
    let knownAge: () async -> Int?
    /// Keeps an answer to the age question where the app keeps the age.
    let saveAnswer: (Int) async -> Void
    /// An earlier answer that was too young, as an age today.
    let refusedAge: () -> Int?
    let keepRefusal: (Int) -> Void

    func standing() async -> AccountAgeStanding {
        if AgePolicy.rulesOutAccount(refusedAge()) { return .tooYoung }
        guard let age = await knownAge() else { return .needsAge }
        guard AgePolicy.mayHaveAccount(age) else {
            keepRefusal(age)
            return .tooYoung
        }
        return .allowed
    }

    /// Takes the answer to the age question. Only a missing age is ever asked for, so an answer never
    /// replaces one that is known.
    func answer(_ age: Int) async -> AccountAgeStanding {
        let current = await standing()
        guard current == .needsAge else { return current }
        await saveAnswer(age)
        guard AgePolicy.mayHaveAccount(age) else {
            keepRefusal(age)
            return .tooYoung
        }
        return .allowed
    }

    /// The gate for a phone that has finished setup: the age on the profile.
    static func live(
        userService: any UserServiceProtocol,
        appState: AppState,
        now: @escaping () -> Date = Date.init
    ) -> AccountAgeGate {
        AccountAgeGate(
            knownAge: { try? await userService.currentUser()?.age(asOf: now()) },
            saveAnswer: { await ProfileAge.save($0, through: userService, now: now()) },
            refusedAge: { appState.refusedAccountAge?.age(asOf: now()) },
            // The profile already holds the answer and when it was given.
            keepRefusal: { _ in }
        )
    }
}

/// Writes an age answered after setup onto the profile, when the profile holds no plausible one.
enum ProfileAge {
    static func save(_ age: Int, through userService: any UserServiceProtocol, now: Date) async {
        guard var user = try? await userService.currentUser(), user.age(asOf: now) == nil else { return }
        user.profile.age = age
        user.profile.ageRecordedAt = now
        try? await userService.save(user)
    }
}
