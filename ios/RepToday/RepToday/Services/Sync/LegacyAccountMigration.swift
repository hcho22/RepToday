import Foundation

/// Where a user who finished onboarding without an account - they skipped signing in (ADR-0024), or
/// onboarded before accounts (M3, US-AU04) - is in their one-time move to one.
///
/// Persisted on `AppState`. A user who signed in during onboarding has no stage at all.
enum LegacyAccountMigrationStage: String, CaseIterable, Sendable {
    /// Onboarded with no account and not signed in yet. Everything stays on the phone until they are.
    case awaitingSignIn
    /// Signed in; the account's records are about to be read onto the phone, and then every record on
    /// the phone queued for upload. The raw value is the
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
    /// onboarded but not linked to an account starts at `awaitingSignIn`.
    static func resolved(in defaults: UserDefaults) -> LegacyAccountMigrationStage? {
        if let stored = defaults.string(forKey: defaultsKey).flatMap(LegacyAccountMigrationStage.init(rawValue:)) {
            return stored
        }
        let onboarded = defaults.bool(forKey: AppState.Keys.isOnboarded)
        let linked = !(defaults.string(forKey: AppState.Keys.accountUserId) ?? "").isEmpty
        return onboarded && !linked ? .awaitingSignIn : nil
    }
}
