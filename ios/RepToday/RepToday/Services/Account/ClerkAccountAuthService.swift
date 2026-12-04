import AuthenticationServices
import ClerkKit
import Foundation

/// Sign-in through Clerk (M3, decision 23, ADR-0016): Apple, Google and email codes, using Clerk's
/// official iOS SDK (`ClerkKit`, its core target only - the sign-in screen is Rep Today's own).
///
/// The publishable key comes from the build (`RepTodayClerkPublishableKey` in `Info.plist`, expanded
/// from `REPTODAY_CLERK_PUBLISHABLE_KEY`). It is a public identifier, not a secret; no secret key ever
/// ships in the app. A build without one gets no instance of this type and uses
/// `StubAccountAuthService` instead (`ServiceContainer.live`).
///
/// It also keeps the account's profile image a copy of the phone's profile photo
/// (`AccountProfileImageServiceProtocol`, through `User.setProfileImage`/`deleteProfileImage`).
///
/// Clerk keeps the session in the Keychain and refreshes its short-lived session token itself;
/// `sessionToken()` hands the current one to the account backend, which verifies it against the
/// Clerk instance (`convex/auth.config.ts`). Clerk's SDK telemetry is switched off.
final class ClerkAccountAuthService: AccountAuthServiceProtocol, AccountProfileImageServiceProtocol, @unchecked Sendable {
    // Safe: the only mutable state is main-actor isolated; `publishableKey` is immutable.
    let isConfigured = true
    private let publishableKey: String

    /// An email sign-in waiting for its code: a sign-in for an existing account, or a sign-up.
    private enum PendingEmailFlow {
        case signIn(SignIn)
        case signUp(SignUp)
    }

    @MainActor private var pendingEmailFlow: PendingEmailFlow?
    @MainActor private var didConfigure = false
    private let defaults: UserDefaults

    /// Set while a Clerk session may be on this device: from the first sign-in attempt (or a launch with
    /// a linked account) until a sign-out. Without it nothing here starts Clerk, whose SDK contacts its
    /// server as soon as it is configured, so someone using Rep Today without an account sends Clerk
    /// nothing (ADR-0024).
    static let mayHaveSessionKey = "Account.clerkMayHaveSession"

    /// The `Info.plist` key carrying the publishable key.
    static let publishableKeyInfoKey = "RepTodayClerkPublishableKey"

    init(publishableKey: String, defaults: UserDefaults = .standard) {
        self.publishableKey = publishableKey
        self.defaults = defaults
    }

    /// The service for this build, or `nil` when the build carries no usable publishable key (empty, or
    /// the unexpanded build-setting reference).
    static func configured(bundle: Bundle = .main) -> ClerkAccountAuthService? {
        guard let key = bundle.object(forInfoDictionaryKey: publishableKeyInfoKey) as? String,
              let usable = usablePublishableKey(key) else {
            return nil
        }
        return ClerkAccountAuthService(publishableKey: usable)
    }

    /// A Clerk publishable key is `pk_test_...` or `pk_live_...`; anything else is not configuration.
    static func usablePublishableKey(_ raw: String) -> String? {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard key.hasPrefix("pk_test_") || key.hasPrefix("pk_live_"), key.count > "pk_test_".count else { return nil }
        return key
    }

    /// Whether a session may be on this device, answered without starting Clerk.
    var mayHaveSession: Bool { defaults.bool(forKey: Self.mayHaveSessionKey) }

    /// Configures the shared Clerk instance once, so it restores the cached session. Called at launch
    /// only with a linked account; otherwise the first sign-in attempt calls it.
    @MainActor
    func start() {
        defaults.set(true, forKey: Self.mayHaveSessionKey)
        guard !didConfigure else { return }
        didConfigure = true
        Clerk.configure(
            publishableKey: publishableKey,
            options: .init(telemetryEnabled: false, updateRequiredViewEnabled: false)
        )
    }

    // MARK: - AccountAuthServiceProtocol

    @MainActor
    func currentIdentity() async -> AccountIdentity? {
        guard mayHaveSession else { return nil }
        start()
        guard Clerk.shared.session?.status == .active, let user = Clerk.shared.user else { return nil }
        return Self.identity(of: user, method: nil)
    }

    @MainActor
    func signInWithApple() async throws -> AccountIdentity {
        await startFreshSignIn()
        return try await mapped(.apple) {
            // Only the email is asked for; Rep Today never stores a name from Apple.
            try await Clerk.shared.auth.signInWithApple(requestedScopes: [.email])
        }
    }

    @MainActor
    func signInWithGoogle() async throws -> AccountIdentity {
        await startFreshSignIn()
        return try await mapped(.google) {
            try await Clerk.shared.auth.signInWithOAuth(provider: .google)
        }
    }

    @MainActor
    func sendEmailCode(to email: String) async throws -> EmailCodeChallenge {
        await startFreshSignIn()
        let address = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !address.isEmpty else { throw AccountAuthError.invalidEmail }
        do {
            let signIn = try await Clerk.shared.auth.signInWithEmailCode(emailAddress: address)
            pendingEmailFlow = .signIn(signIn)
        } catch let error as ClerkAPIError where error.code == "form_identifier_not_found" {
            // No account yet: the same code screen creates one.
            do {
                let signUp = try await Clerk.shared.auth.signUp(emailAddress: address)
                pendingEmailFlow = .signUp(try await signUp.sendEmailCode())
            } catch {
                throw Self.mapped(error)
            }
        } catch {
            throw Self.mapped(error)
        }
        return EmailCodeChallenge(email: address)
    }

    @MainActor
    func verifyEmailCode(_ code: String, for challenge: EmailCodeChallenge) async throws -> AccountIdentity {
        guard let pendingEmailFlow else { throw AccountAuthError.invalidCode }
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            switch pendingEmailFlow {
            case .signIn(let signIn):
                let result = try await signIn.verifyCode(trimmed)
                guard result.status == .complete else { throw AccountAuthError.failed("Sign-in needs another step.") }
            case .signUp(let signUp):
                let result = try await signUp.verifyEmailCode(trimmed)
                guard result.status == .complete else { throw AccountAuthError.failed("Sign-up needs another step.") }
            }
        } catch let error as AccountAuthError {
            throw error
        } catch {
            throw Self.mapped(error)
        }
        self.pendingEmailFlow = nil
        return try signedInIdentity(method: .email)
    }

    @MainActor
    func sessionToken() async throws -> String? {
        guard mayHaveSession else { return nil }
        start()
        return try await Clerk.shared.auth.getToken()
    }

    @MainActor
    func hasAppleSignIn(forLinkedAccount account: AccountIdentity) async -> Bool {
        if account.method == .apple { return true }
        guard mayHaveSession, let cached = try? linkedUser(account.userId) else { return false }
        if Self.hasApple(cached) { return true }
        // Apple may have been linked from another device since the account was last read. The wait is
        // short: someone is waiting for the deletion's confirmation. A reload updates the cached user.
        await AccountSignOutService.run(for: Self.appleSignInLookupTimeout) {
            _ = try? await self.reloadedLinkedUser(account.userId)
        }
        return (try? linkedUser(account.userId)).map(Self.hasApple) ?? false
    }

    /// How long `hasAppleSignIn` waits for the account to answer.
    private static let appleSignInLookupTimeout: Duration = .seconds(3)

    private static func hasApple(_ user: ClerkKit.User) -> Bool {
        user.externalAccounts.contains { $0.provider.lowercased().contains("apple") }
    }

    @MainActor
    func signOut() async {
        guard mayHaveSession else { return }
        start()
        pendingEmailFlow = nil
        // A deleted account's session is already gone on the server; the local session is cleared
        // either way.
        try? await Clerk.shared.auth.signOut()
        if Clerk.shared.session == nil {
            defaults.removeObject(forKey: Self.mayHaveSessionKey)
        }
    }

    /// Starts Clerk for a sign-in the user just asked for. A session left on the device (the Keychain
    /// outlives a reinstall) is ended first: the user is choosing who to sign in as, and carrying on as
    /// whoever was signed in before could save this phone's history to the wrong account.
    @MainActor
    private func startFreshSignIn() async {
        start()
        if Clerk.shared.session?.status == .active {
            try? await Clerk.shared.auth.signOut()
        }
    }

    // MARK: - The account's profile image (AccountProfileImageServiceProtocol)

    @MainActor
    func accountImage(forLinkedAccount userId: String) async throws -> Data? {
        let user = try await reloadedLinkedUser(userId)
        // `hasImage` is false while Clerk shows its generated avatar, which is not the user's photo.
        guard user.hasImage, let url = URL(string: user.imageUrl) else { return nil }
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                throw AccountProfileImageError.failed("The account's image could not be read.")
            }
            return data
        } catch {
            throw Self.profileImageError(error)
        }
    }

    @MainActor
    func setAccountImage(_ jpeg: Data, forLinkedAccount userId: String) async throws {
        let user = try linkedUser(userId)
        do {
            try await user.setProfileImage(imageData: jpeg)
        } catch {
            throw Self.profileImageError(error)
        }
    }

    @MainActor
    func removeAccountImage(forLinkedAccount userId: String) async throws {
        let user = try await reloadedLinkedUser(userId)
        guard user.hasImage else { return }
        do {
            try await user.deleteProfileImage()
        } catch {
            throw Self.profileImageError(error)
        }
    }

    /// The signed-in Clerk user, only when it is the account this phone is linked to.
    @MainActor
    private func linkedUser(_ userId: String) throws -> ClerkKit.User {
        start()
        guard Clerk.shared.session?.status == .active, let user = Clerk.shared.user, user.id == userId else {
            throw AccountProfileImageError.notSignedIn
        }
        return user
    }

    /// `linkedUser`, read fresh from Clerk so its image fields are current.
    @MainActor
    private func reloadedLinkedUser(_ userId: String) async throws -> ClerkKit.User {
        let user = try linkedUser(userId)
        do {
            let reloaded = try await user.reload()
            guard reloaded.id == userId else { throw AccountProfileImageError.notSignedIn }
            return reloaded
        } catch {
            throw Self.profileImageError(error)
        }
    }

    private static func profileImageError(_ error: Error) -> AccountProfileImageError {
        if let error = error as? AccountProfileImageError {
            return error
        }
        if error is URLError {
            return .unreachable
        }
        if let error = error as? ClerkAPIError {
            if error.code.hasPrefix("authentication_") || error.code.hasPrefix("session_") {
                return .notSignedIn
            }
            return .failed(error.longMessage ?? error.message ?? error.code)
        }
        return .failed(error.localizedDescription)
    }

    // MARK: - Mapping

    /// Runs a Clerk flow that creates the account when it is new, then reads the signed-in identity.
    @MainActor
    private func mapped(_ method: AccountSignInMethod, _ flow: () async throws -> TransferFlowResult) async throws -> AccountIdentity {
        do {
            let result: TransferFlowResult
            do {
                result = try await flow()
            } catch let error as ClerkAPIError where error.code == "session_exists" {
                // A session restored while the sheet was up is not the one the user chose: end it, and
                // the next try signs in as the account they pick.
                try? await Clerk.shared.auth.signOut()
                throw AccountAuthError.failed("Another session was still on this device.")
            }
            switch result {
            case .signIn(let signIn) where signIn.status != .complete:
                throw AccountAuthError.failed("Sign-in needs another step.")
            case .signUp(let signUp) where signUp.status != .complete:
                throw AccountAuthError.failed("Sign-up needs another step.")
            default:
                break
            }
        } catch let error as AccountAuthError {
            throw error
        } catch {
            throw Self.mapped(error)
        }
        return try signedInIdentity(method: method)
    }

    @MainActor
    private func signedInIdentity(method: AccountSignInMethod) throws -> AccountIdentity {
        guard let user = Clerk.shared.user else {
            throw AccountAuthError.failed("Signed in, but no account came back.")
        }
        return Self.identity(of: user, method: method)
    }

    private static func identity(of user: ClerkKit.User, method: AccountSignInMethod?) -> AccountIdentity {
        let providers = user.externalAccounts.map { $0.provider.lowercased() }
        let resolved = method
            ?? (providers.contains { $0.contains("apple") } ? .apple
                : providers.contains { $0.contains("google") } ? .google
                : .email)
        return AccountIdentity(userId: user.id, email: user.primaryEmailAddress?.emailAddress, method: resolved)
    }

    private static func mapped(_ error: Error) -> AccountAuthError {
        if let error = error as? AccountAuthError {
            return error
        }
        if let error = error as? ASAuthorizationError, error.code == .canceled {
            return .canceled
        }
        if let error = error as? ASWebAuthenticationSessionError, error.code == .canceledLogin {
            return .canceled
        }
        if error is URLError {
            return .unreachable
        }
        if let error = error as? ClerkAPIError {
            switch error.code {
            case "form_code_incorrect", "verification_expired", "verification_failed":
                return .invalidCode
            case "form_param_format_invalid", "form_identifier_not_found":
                return .invalidEmail
            default:
                return .failed(error.longMessage ?? error.message ?? error.code)
            }
        }
        return .failed(error.localizedDescription)
    }
}
