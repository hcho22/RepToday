import AuthenticationServices
#if canImport(UIKit)
import UIKit
#endif

/// The identity fields a successful Sign in with Apple authorization returns (US-N01).
///
/// `userIdentifier` is the stable, app-scoped `ASAuthorizationAppleIDCredential.user` string that
/// keys the user record; `fullName`/`email` are surfaced only on the very first authorization and
/// are captured opportunistically (the MVP keys purely on the identifier).
struct AppleSignInResult: Sendable, Equatable {
    let userIdentifier: String
    let fullName: PersonNameComponents?
    let email: String?
    /// Apple's single-use code for this authorization, valid for five minutes. Only account deletion reads
    /// it (`AppleDeletionConfirming`); it is never stored or logged.
    let authorizationCode: String?

    init(
        userIdentifier: String,
        fullName: PersonNameComponents? = nil,
        email: String? = nil,
        authorizationCode: String? = nil
    ) {
        self.userIdentifier = userIdentifier
        self.fullName = fullName
        self.email = email
        self.authorizationCode = authorizationCode
    }
}

/// Failures the auth layer can surface. Every case is non-fatal to the core loop: onboarding
/// swallows them and falls back to a locally-generated identifier, so sign-in never gates the
/// first session.
enum AuthError: Error, Equatable {
    /// The user dismissed the Apple sheet.
    case canceled
    /// The authorization returned a non-Apple-ID credential.
    case invalidCredential
    /// Any other failure (offline, missing entitlement, system error), message attached for logs.
    case failed(String)
}

/// Seam over the Sign in with Apple authorization ceremony.
///
/// The real ceremony (`ASAuthorizationController` + presentation anchor + delegate callbacks) is
/// UIKit- and main-actor-bound and cannot run in a unit test, so it lives behind this boundary.
/// `AppleAuthService` composes it, and tests inject a stub that returns a canned result or throws.
protocol AppleSignInAuthorizing: Sendable {
    func authorize() async throws -> AppleSignInResult
}

/// Production authorizer: drives the real Sign in with Apple sheet and bridges its delegate
/// callbacks into `async`/`await` via a checked continuation. Stateless, so it is `Sendable`.
final class AppleIDSignInAuthorizer: AppleSignInAuthorizing {
    private let requestedScopes: [ASAuthorization.Scope]

    init(requestedScopes: [ASAuthorization.Scope] = [.fullName, .email]) {
        self.requestedScopes = requestedScopes
    }

    func authorize() async throws -> AppleSignInResult {
        try await withCheckedThrowingContinuation { [requestedScopes] continuation in
            Task { @MainActor in
                AppleSignInCoordinator.start(requestedScopes: requestedScopes, continuation: continuation)
            }
        }
    }
}

/// Asks the person to confirm with Apple once more while deleting their account (ADR-0025), so the server
/// can end Rep Today's access to their Apple account.
protocol AppleDeletionConfirming: Sendable {
    /// Apple's single-use authorization code, or `nil` when there is none - the person closed Apple's sheet,
    /// or Apple failed. Deletion goes on either way.
    func authorizationCode() async -> String?
}

/// The production confirmation: Apple's own sheet, asking for no name and no email.
struct AppleIDDeletionConfirmation: AppleDeletionConfirming {
    var authorizer: any AppleSignInAuthorizing = AppleIDSignInAuthorizer(requestedScopes: [])

    func authorizationCode() async -> String? {
        guard let code = try? await authorizer.authorize().authorizationCode, !code.isEmpty else { return nil }
        return code
    }
}

/// Retains itself across the async delegate ceremony (an `ASAuthorizationController` does not
/// keep its delegate alive), then releases once it has resumed the continuation exactly once.
@MainActor
private final class AppleSignInCoordinator: NSObject,
    ASAuthorizationControllerDelegate,
    ASAuthorizationControllerPresentationContextProviding {

    private let continuation: CheckedContinuation<AppleSignInResult, Error>
    private var selfRetain: AppleSignInCoordinator?

    private init(continuation: CheckedContinuation<AppleSignInResult, Error>) {
        self.continuation = continuation
    }

    static func start(
        requestedScopes: [ASAuthorization.Scope],
        continuation: CheckedContinuation<AppleSignInResult, Error>
    ) {
        let coordinator = AppleSignInCoordinator(continuation: continuation)
        coordinator.selfRetain = coordinator

        let request = ASAuthorizationAppleIDProvider().createRequest()
        request.requestedScopes = requestedScopes

        let controller = ASAuthorizationController(authorizationRequests: [request])
        controller.delegate = coordinator
        controller.presentationContextProvider = coordinator
        controller.performRequests()
    }

    func authorizationController(
        controller: ASAuthorizationController,
        didCompleteWithAuthorization authorization: ASAuthorization
    ) {
        defer { selfRetain = nil }
        guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential else {
            continuation.resume(throwing: AuthError.invalidCredential)
            return
        }
        continuation.resume(returning: AppleSignInResult(
            userIdentifier: credential.user,
            fullName: credential.fullName,
            email: credential.email,
            authorizationCode: credential.authorizationCode.flatMap { String(data: $0, encoding: .utf8) }
        ))
    }

    func authorizationController(
        controller: ASAuthorizationController,
        didCompleteWithError error: Error
    ) {
        defer { selfRetain = nil }
        if let authError = error as? ASAuthorizationError, authError.code == .canceled {
            continuation.resume(throwing: AuthError.canceled)
        } else {
            continuation.resume(throwing: AuthError.failed(error.localizedDescription))
        }
    }

    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        #if canImport(UIKit)
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        if let window = scene?.keyWindow ?? scene?.windows.first {
            return window
        }
        #endif
        return ASPresentationAnchor()
    }
}
