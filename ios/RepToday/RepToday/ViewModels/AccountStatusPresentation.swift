import Foundation

/// What the Account screen says about the account and its sync (M3, ADR-0016), as plain values so the
/// copy is testable without hosting the screen.
///
/// The words are calm and factual: what is saved, what is waiting, and the one thing to do when there
/// is one. Nothing is ever described as lost, because nothing is - the phone keeps every change until
/// the account has it.
struct AccountStatusPresentation: Equatable {
    /// How the user signs in ("Signed in with Apple").
    let accountLine: String
    /// The account's email address, on its own line so a long one wraps cleanly.
    let accountDetail: String?
    /// Where the data stands.
    let headline: String
    /// A second line, when there is something more to say.
    let detail: String?
    /// The icon beside the headline.
    let icon: AppIcon
    /// Whether the screen offers signing in again.
    let offersSignIn: Bool
    /// Whether the screen offers signing in for the first time: the app is used without an account.
    let offersFirstSignIn: Bool
    /// The lines under the cards: where the data lives, and whose the purchases are.
    let footer: String?
    /// Whether the screen leads to Settings, where a held-back account is signed out or deleted.
    let offersSettings: Bool
    /// Whether the screen offers erasing this phone's data, the only way on from an account being
    /// deleted.
    let offersErase: Bool

    init(
        account: AccountIdentity?,
        status: AccountSyncCoordinator.Status,
        pendingCount: Int,
        lastSyncedAt: Date?,
        migrationStage: LegacyAccountMigrationStage?,
        isTooYoung: Bool = false,
        now: Date
    ) {
        accountLine = account.map { Self.methodLine($0.method) } ?? "Not signed in"
        accountDetail = account?.email.flatMap { $0.isEmpty ? nil : $0 }
        offersSignIn = status == .needsSignIn
        offersFirstSignIn = account == nil && !isTooYoung
        footer = status == .ageRestricted || (account == nil && isTooYoung) ? nil : account == nil
            ? "Your plan, workouts and progress work on this \(DeviceWording.current.phone) without an account. Buying Premium and using the coach need one; restoring a purchase uses your App Store account."
            : "Your plan and sessions live on this \(DeviceWording.current.phone) first and save to your account whenever you're connected. Premium purchases and restores use your App Store account."
        offersErase = status == .accountBeingDeleted
        offersSettings = status == .ageRestricted

        let moving = migrationStage == .queuingUpload || migrationStage == .uploading
        let waiting = Self.waitingPhrase(pendingCount)
        switch status {
        case .upToDate:
            headline = "Everything is saved to your account."
            detail = lastSyncedAt.map { "Last saved \(Self.relative($0, now: now))." }
            icon = .check
        case .syncing:
            headline = moving ? "Moving your history to your account." : "Saving to your account."
            detail = pendingCount > 0 ? "\(waiting) to go. You can keep training while it saves." : nil
            icon = .refresh
        case .waitingForConnection:
            headline = pendingCount > 0 ? "\(waiting) will save when you're online." : "Waiting for a connection."
            detail = "Everything stays on this \(DeviceWording.current.phone) until then."
            icon = .clock
        case .retrying:
            headline = pendingCount > 0 ? "\(waiting) waiting to save." : "Saving to your account."
            detail = "We'll keep trying. Everything stays on this \(DeviceWording.current.phone) until then."
            icon = .refresh
        case .needsSignIn:
            headline = "Sign in again to keep saving to your account."
            detail = "Everything stays on this \(DeviceWording.current.phone) until you do."
            icon = .profile
        case .accountBeingDeleted:
            headline = "This account is being deleted."
            detail = "That finishes on its own. This \(DeviceWording.current.phone) keeps its plan and sessions until you erase them. Erasing them lets you set up with another account, starting fresh on this \(DeviceWording.current.phone)."
            icon = .trash
        case .ageRestricted:
            headline = AgeRulesCopy.heldTitle
            detail = AgeRulesCopy.heldText + " " + AgeRulesCopy.heldChoice
            icon = .lock
        case .localOnly:
            headline = "This build keeps your data on this \(DeviceWording.current.phone) only."
            detail = nil
            icon = .lock
        case .signedOut:
            headline = "Your plan and sessions are on this \(DeviceWording.current.phone) only."
            detail = isTooYoung
                ? AgeRulesCopy.noAccountNote
                : "Sign in to save them to an account, so they're there on your next \(DeviceWording.current.phone)."
            icon = .lock
        }
    }

    private static func methodLine(_ method: AccountSignInMethod) -> String {
        switch method {
        case .apple: return "Signed in with Apple"
        case .google: return "Signed in with Google"
        case .email: return "Signed in with email"
        }
    }

    private static func waitingPhrase(_ count: Int) -> String {
        count == 1 ? "1 change" : "\(count) changes"
    }

    private static func relative(_ date: Date, now: Date) -> String {
        if now.timeIntervalSince(date) < 60 {
            return "just now"
        }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return formatter.localizedString(for: date, relativeTo: now)
    }
}
