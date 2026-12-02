import Foundation

/// Where a user who onboarded before accounts (M3, US-AU04) is in their one-time move to an account.
///
/// Persisted on `AppState`. A user who onboarded on an account build has no stage at all.
enum LegacyAccountMigrationStage: String, CaseIterable, Sendable {
    /// Onboarded before accounts and not signed in yet. The app asks for the one-time sign-in.
    case awaitingSignIn
    /// Signed in; every record on the phone is about to be queued for upload. The raw value is the
    /// one persisted while this stage also waited for the old iCloud mirror (removed, ADR-0023), so an
    /// install that stopped here resumes here.
    case queuingUpload = "importingFromICloud"
    /// Everything is queued; the outbox is uploading to the account. Done when it is empty.
    case uploading
    /// Everything that was on the phone is on the account.
    case complete

    // MARK: - Persistence

    static let defaultsKey = "AppState.legacyMigrationStage"

    /// The stage for the install `defaults` describes. An install with no stored stage that is
    /// onboarded but not linked to an account predates accounts and starts at `awaitingSignIn`.
    static func resolved(in defaults: UserDefaults) -> LegacyAccountMigrationStage? {
        if let stored = defaults.string(forKey: defaultsKey).flatMap(LegacyAccountMigrationStage.init(rawValue:)) {
            return stored
        }
        let onboarded = defaults.bool(forKey: AppState.Keys.isOnboarded)
        let linked = !(defaults.string(forKey: AppState.Keys.accountUserId) ?? "").isEmpty
        return onboarded && !linked ? .awaitingSignIn : nil
    }
}
