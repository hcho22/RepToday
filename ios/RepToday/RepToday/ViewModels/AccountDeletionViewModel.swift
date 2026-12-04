import Foundation
import Observation

/// Drives the Settings "Delete Account" control (US-AD01/US-AD04/US-AD05): it resolves what Apple has to do
/// with the account, presents the confirmation, and runs the US-AD03 teardown exactly once. The teardown
/// asks Apple and decides whether the manual Apple steps follow (ADR-0025).
///
/// The teardown itself lives in `AccountDeletionServiceProtocol`; this type owns only the presentation
/// and the re-entrancy guard, so a double-tap (or a confirm arriving while a delete is in flight)
/// cannot run the destructive teardown twice.
@Observable
@MainActor
final class AccountDeletionViewModel {
    /// Whether the destructive confirmation alert is showing (US-AD04). Bound by `SettingsView`.
    var isConfirmationPresented = false

    /// What Apple has to do with the account being deleted (US-AD05, ADR-0025). Drives the confirmation
    /// copy, which says Apple will ask only when it will, and goes to the teardown. Resolved when the row is
    /// tapped, before the alert is shown.
    private(set) var appleAccess = AppleAccessAtDeletion.none

    /// Re-entrancy guard (US-AD04): the teardown runs at most once, even if `confirmDeletion()` is
    /// invoked again while the first run is still in flight.
    private(set) var isDeleting = false

    /// Whether a tap on the row is still looking up Apple, which can wait on the network.
    private(set) var isResolving = false

    /// Whether the teardown failed and the failure alert should show. Bound by `SettingsView`. Set when
    /// `deleteAccount(appState:)` throws, so the user is told deletion did not complete rather than being
    /// left with a silently dismissed confirmation. The teardown is idempotent, so retrying is safe.
    var isFailureAlertPresented = false

    /// The failure body for the last attempt, or `nil` for the generic one (`SettingsView`).
    private(set) var failureMessage: String?

    private let accountDeletionService: any AccountDeletionServiceProtocol
    private let authService: any AuthServiceProtocol
    private let accountAuthService: any AccountAuthServiceProtocol
    private let credentialStateProvider: any AppleCredentialStateProviding
    private let appState: AppState

    init(
        accountDeletionService: any AccountDeletionServiceProtocol,
        authService: any AuthServiceProtocol,
        accountAuthService: any AccountAuthServiceProtocol,
        appState: AppState,
        credentialStateProvider: any AppleCredentialStateProviding = LiveAppleCredentialStateProvider()
    ) {
        self.accountDeletionService = accountDeletionService
        self.authService = authService
        self.accountAuthService = accountAuthService
        self.appState = appState
        self.credentialStateProvider = credentialStateProvider
    }

    /// The user tapped the destructive "Delete Account" row. Resolve the Apple case first (so the
    /// confirmation can say whether Apple will ask), then present the confirmation.
    func deleteAccountTapped() async {
        guard !isResolving, !isDeleting, !isConfirmationPresented else { return }
        isResolving = true
        defer { isResolving = false }
        appleAccess = await resolveAppleAccess()
        isConfirmationPresented = true
    }

    /// The user confirmed. Run the US-AD03 teardown once; it asks Apple first when Apple is linked.
    func confirmDeletion() async {
        guard !isDeleting else { return }
        isDeleting = true
        defer { isDeleting = false }

        do {
            try await accountDeletionService.deleteAccount(appState: appState, appleAccess: appleAccess)
        } catch {
            switch error as? AccountDeletionError {
            case .needsConnection: failureMessage = SettingsView.deleteNeedsConnectionMessage
            case .needsSignIn: failureMessage = SettingsView.deleteNeedsSignInMessage
            case .unavailable: failureMessage = SettingsView.deleteUnavailableMessage
            case nil: failureMessage = nil
            }
            // The teardown deletes durable records first and saves each step, and the routing reset is
            // its last step - so a throw leaves the user on Settings still onboarded, but a late-step
            // throw may already have deleted some records. The teardown is idempotent, so a retry
            // completes it. Surface an honest failure alert so the user knows deletion did not fully
            // complete and can retry, instead of a silently dismissed confirmation that looks like
            // nothing happened.
            isFailureAlertPresented = true
        }
    }

    /// What Apple has to do with this account. Apple linked to it - whichever method was used last - can be
    /// ended by the server when a request will be sent. An identifier kept from before accounts, which
    /// Apple still recognizes, belongs to no account the server can check, so only the manual steps apply.
    private func resolveAppleAccess() async -> AppleAccessAtDeletion {
        if let account = appState.account, await accountAuthService.hasAppleSignIn(forLinkedAccount: account) {
            let sendsRequest = accountDeletionService.canEndAppleAccess && !appState.isLinkedAccountBeingDeleted
            return sendsRequest ? .linkedToAccount : .manualSteps
        }
        guard let appleUserId = try? await authService.currentUserIdentifier(),
              !appleUserId.isEmpty else {
            return .none
        }
        let status = await credentialStateProvider.credentialStatus(forUserID: appleUserId)
        return status == .notFound ? .none : .manualSteps
    }
}
