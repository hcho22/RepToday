import SwiftUI
import UIKit
import XCTest
@testable import RepToday

/// Tests for `AccountDeletionViewModel` (US-AD04 confirmation + re-entrancy; US-AD05 and ADR-0025, what
/// Apple has to do with the account). The teardown is stubbed so these assert only the presentation logic:
/// what the confirmation names, what the teardown is told about Apple, and that a confirm runs it at most
/// once. Asking Apple and the manual steps are `AccountDeletionAccountTests`'.
@MainActor
final class AccountDeletionViewModelTests: XCTestCase {

    private var defaults: UserDefaults!
    private var suiteName: String!
    private var renderWindows: [UIWindow] = []
    private let confirmationSize = CGSize(width: 393, height: 852)
    private let evidenceStory = "account-deletion-subscription-warning"

    override func setUp() {
        super.setUp()
        suiteName = "AccountDeletionViewModelTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        renderWindows.forEach { HostedSurface.dismantle($0) }
        renderWindows = []
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    // MARK: - App Store subscription warning on the shipped confirmation

    /// The local-only confirmation renders the billing warning before the destructive action. This
    /// reads the production alert's live accessibility output and captures its pixels; it does not
    /// inspect SettingsView source or invoke the teardown.
    func testLocalConfirmationWarnsBeforeDestructiveAction() async throws {
        try await assertConfirmationSurface(
            method: .email,
            auth: MockAuthService(userIdentifier: nil),
            credentialStatus: .authorized,
            expectedMessage: SettingsView.confirmMessageLocal,
            excludesAppleLink: true,
            evidenceName: "01-local-account-confirmation.png"
        )
    }

    /// The Apple-linked confirmation says Apple asks next and that cancelling there does not stop the
    /// deletion, and adds the same billing warning before the destructive action.
    func testAppleLinkedConfirmationWarnsBeforeDestructiveAction() async throws {
        try await assertConfirmationSurface(
            method: .apple,
            auth: MockAuthService(userIdentifier: nil),
            credentialStatus: .notFound,
            expectedMessage: SettingsView.confirmMessageApple,
            excludesAppleLink: false,
            evidenceName: "02-apple-linked-confirmation.png"
        )
    }

    // MARK: - What Apple has to do with the account (US-AD05, ADR-0025)

    /// Apple linked to the account, whichever method was used last: it is asked.
    func testAppleLinkedToTheAccountIsAsked() async throws {
        for (method, linked) in [(AccountSignInMethod.apple, false), (.google, true), (.email, true)] {
            let spy = SpyAccountDeletionService()
            let model = try await tappedModel(service: spy, method: method, appleLinked: linked)
            XCTAssertEqual(model.appleAccess, .linkedToAccount, "\(method)")
            XCTAssertTrue(model.isConfirmationPresented)
            await model.confirmDeletion()
            XCTAssertEqual(spy.appleAccess, [.linkedToAccount])
        }
    }

    func testGoogleAndEmailAccountsWithoutAppleAreNotAsked() async throws {
        for method in [AccountSignInMethod.google, .email] {
            let spy = SpyAccountDeletionService()
            let model = try await tappedModel(service: spy, method: method)
            XCTAssertEqual(model.appleAccess, .none)
            await model.confirmDeletion()
            XCTAssertEqual(spy.appleAccess, [.none])
        }
    }

    /// A build that cannot ask, or an account another device is already deleting, goes to the manual steps
    /// and never promises that Apple will ask.
    func testAppleThatCannotBeAskedFallsToTheManualSteps() async throws {
        let cannot = SpyAccountDeletionService()
        cannot.canEndAppleAccess = false
        let noBackend = try await tappedModel(service: cannot, method: .apple)
        XCTAssertEqual(noBackend.appleAccess, .manualSteps)

        let beingDeleted = makeAppState()
        beingDeleted.markLinkedAccountBeingDeleted()
        let model = try await tappedModel(service: SpyAccountDeletionService(), appState: beingDeleted, method: .apple)
        XCTAssertEqual(model.appleAccess, .manualSteps)
    }

    /// An Apple identifier kept from before accounts belongs to no account the server can check.
    func testAnIdentifierFromBeforeAccountsGetsTheManualSteps() async throws {
        let model = makeModel(auth: MockAuthService(userIdentifier: "apple-user-123"), credentialStatus: .authorized)
        await model.deleteAccountTapped()
        XCTAssertEqual(model.appleAccess, .manualSteps)
        XCTAssertTrue(model.isConfirmationPresented, "the confirmation was not presented")
    }

    func testLocalUUIDAccountHasNothingToDoWithApple() async {
        let model = makeModel(
            auth: MockAuthService(userIdentifier: nil), // never signed in with Apple
            credentialStatus: .authorized // irrelevant: no stored identifier to query
        )
        await model.deleteAccountTapped()
        XCTAssertEqual(model.appleAccess, .none)
    }

    /// A stored identifier Apple no longer recognizes (`.notFound`) is treated as "no Apple credential
    /// in play", so no steps - they are for genuinely still-linked accounts.
    func testStoredIdentifierAppleReportsNotFoundHasNothingToDoWithApple() async {
        let model = makeModel(auth: MockAuthService(userIdentifier: "stale-apple-id"), credentialStatus: .notFound)
        await model.deleteAccountTapped()
        XCTAssertEqual(model.appleAccess, .none)
    }

    /// Nothing is asked of Apple, or deleted, before the person confirms.
    func testTappingTheRowDeletesNothing() async throws {
        let spy = SpyAccountDeletionService()
        _ = try await tappedModel(service: spy, method: .apple)
        XCTAssertEqual(spy.callCount, 0)
    }

    // MARK: - Failure surfacing: a thrown teardown must not route to onboarding and must be visible

    /// A teardown that throws leaves the user onboarded (the service's routing reset is its last step,
    /// so it never ran) and arms the failure alert, rather than silently dismissing the confirmation.
    func testTeardownFailureSurfacesAlertAndDoesNotRouteToOnboarding() async {
        let appState = makeAppState()
        appState.isOnboarded = true
        let spy = SpyAccountDeletionService()
        spy.errorToThrow = SpyTeardownError.boom
        let model = makeModel(service: spy, appState: appState, auth: MockAuthService(userIdentifier: nil))

        await model.confirmDeletion()

        XCTAssertEqual(spy.callCount, 1, "the teardown must have been attempted")
        XCTAssertTrue(model.isFailureAlertPresented, "a thrown teardown must surface the failure alert")
        XCTAssertTrue(appState.isOnboarded, "a failed teardown must not route the user to onboarding")
        XCTAssertFalse(model.isDeleting, "the re-entrancy guard must be released so the user can retry")
    }

    // MARK: - US-AD04: re-entrancy

    /// Confirming twice while the first teardown is still in flight runs it exactly once.
    func testConfirmDeletionRunsTeardownOnceEvenOnDoubleTap() async {
        let spy = SpyAccountDeletionService()
        spy.block = true
        let model = makeModel(service: spy, auth: MockAuthService(userIdentifier: nil))

        let first = Task { await model.confirmDeletion() }
        let second = Task { await model.confirmDeletion() }

        // Let both invocations reach the guard: the first sets `isDeleting` and suspends in the
        // blocked teardown, the second must see the guard and return without a second call.
        try? await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertEqual(spy.callCount, 1, "the destructive teardown ran more than once on a double-tap")

        spy.release()
        _ = await first.value
        _ = await second.value
        XCTAssertEqual(spy.callCount, 1, "a second teardown ran after the first completed")
    }

    /// A second tap while the first is still looking up Apple does nothing, so the confirmation cannot come
    /// back after Cancel.
    func testASecondTapDuringTheAppleLookupDoesNothing() async throws {
        let appState = makeAppState()
        try appState.linkAccount(AccountIdentity(userId: "user_tapped", email: nil, method: .google))
        let lookup = HeldLookup()
        let model = makeModel(appState: appState, accountAuth: LinkedAppleAuthService(appleLinked: false, lookup: lookup))

        let first = Task { await model.deleteAccountTapped() }
        await lookup.waitUntilAsked()
        XCTAssertTrue(model.isResolving, "Settings holds both account rows still during the lookup")
        let second = Task { await model.deleteAccountTapped() }
        try await Task.sleep(nanoseconds: 150_000_000)
        let asked = await lookup.askCount
        XCTAssertEqual(asked, 1, "the second tap started another lookup")

        await lookup.release()
        _ = await first.value
        XCTAssertTrue(model.isConfirmationPresented)
        XCTAssertFalse(model.isResolving)
        model.isConfirmationPresented = false
        _ = await second.value
        XCTAssertFalse(model.isConfirmationPresented, "the confirmation came back after Cancel")

        await model.deleteAccountTapped()
        XCTAssertTrue(model.isConfirmationPresented, "a later tap works again")
    }

    /// A tap while a deletion runs does not put the confirmation over it.
    func testATapDuringDeletionDoesNothing() async {
        let spy = SpyAccountDeletionService()
        spy.block = true
        let model = makeModel(service: spy)
        let deletion = Task { await model.confirmDeletion() }
        while spy.callCount == 0 { await Task.yield() }
        await model.deleteAccountTapped()
        XCTAssertFalse(model.isConfirmationPresented)
        spy.release()
        _ = await deletion.value
    }

    /// The stand-in lets a teardown through when `release()` ran before it began waiting.
    func testAReleaseBeforeTheTeardownWaitsIsNotLost() async {
        let spy = SpyAccountDeletionService()
        spy.block = true
        spy.release()
        let finished = expectation(description: "the teardown finished")
        let appState = makeAppState()
        Task {
            try? await spy.deleteAccount(appState: appState, appleAccess: .none)
            finished.fulfill()
        }
        await fulfillment(of: [finished], timeout: 5)
    }

    // MARK: - Factories

    private func makeAppState() -> AppState {
        AppState(userDefaults: defaults)
    }

    private func assertConfirmationSurface(
        method: AccountSignInMethod,
        auth: MockAuthService,
        credentialStatus: AppleCredentialStatus,
        expectedMessage: String,
        excludesAppleLink: Bool,
        evidenceName: String
    ) async throws {
        let deletionService = SpyAccountDeletionService()
        let appState = makeAppState()
        // Deleting an account is what these words are about; with none, Settings deletes the phone's data.
        try appState.linkAccount(AccountIdentity(userId: "user_confirm", email: nil, method: method))
        let model = makeModel(
            service: deletionService,
            appState: appState,
            auth: auth,
            credentialStatus: credentialStatus
        )
        await model.deleteAccountTapped()

        let surface = hostConfirmationSurface(
            NavigationStack { SettingsView(deletion: model) }
                .environment(\.services, ServiceContainer.mock())
                .environment(appState)
        )
        renderWindows.append(surface.window)

        let spoken = AccessibilityTree.spokenStrings(in: surface.window)
        let warning = "Deleting your account does not cancel your App Store subscription."
        XCTAssertTrue(
            spoken.contains(expectedMessage),
            "the shipped confirmation did not speak its complete variant: \(spoken)"
        )
        XCTAssertTrue(
            spoken.contains { $0.contains(warning) },
            "the shipped confirmation did not plainly warn that App Store billing continues: \(spoken)"
        )
        XCTAssertEqual(
            spoken.contains { $0.contains("Next, Apple asks you to confirm") && $0.contains("If you cancel there, your account is still deleted.") },
            !excludesAppleLink,
            "the confirmation drifted between the Apple-linked and local-only variants: \(spoken)"
        )
        XCTAssertNotNil(
            AccessibilityTree.element(labeled: "Delete Account", in: surface.window),
            "the warning did not appear alongside the destructive confirmation"
        )
        XCTAssertNotNil(
            AccessibilityTree.element(labeled: "Cancel", in: surface.window),
            "the confirmation lost its non-destructive escape"
        )
        XCTAssertEqual(
            deletionService.callCount,
            0,
            "presenting the warning invoked account deletion before confirmation"
        )

        let image = captureDisplayedSurface(surface.window)
        let path = try EvidenceOutput.write(image, named: evidenceName, for: evidenceStory)
        print("ACCOUNT DELETION SUBSCRIPTION WARNING EVIDENCE: \(path)")
    }

    /// `UIAlertController` uses visual-effect views. The shared offscreen `layer.render` path is the
    /// right default for tall SwiftUI evidence, but it omits that material; this surface fits on one
    /// screen, so hierarchy drawing captures the alert exactly as UIKit displays it.
    private func captureDisplayedSurface(_ window: UIWindow) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = HostedSurface.captureScale
        return UIGraphicsImageRenderer(size: confirmationSize, format: format).image { _ in
            window.drawHierarchy(in: CGRect(origin: .zero, size: confirmationSize), afterScreenUpdates: true)
        }
    }

    /// Unlike the shared long-surface host, this one-screen UIKit alert must belong to the test
    /// application's live scene. That lets `drawHierarchy` composite the system material as it is
    /// actually displayed instead of asking an unattached offscreen window for a blank snapshot.
    private func hostConfirmationSurface<V: View>(
        _ view: V
    ) -> (host: UIHostingController<V>, window: UIWindow) {
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first
        else {
            preconditionFailure("the hosted confirmation needs the test application's live window scene")
        }

        let host = UIHostingController(rootView: view)
        host.overrideUserInterfaceStyle = .dark
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: confirmationSize)
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        HostedSurface.pumpUntilStill(quietFor: ScreenStillness.arrival, in: window)
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        return (host, window)
    }

    /// A model over a linked account, with the Delete Account row tapped.
    private func tappedModel(
        service: SpyAccountDeletionService,
        appState: AppState? = nil,
        method: AccountSignInMethod,
        appleLinked: Bool = false
    ) async throws -> AccountDeletionViewModel {
        let appState = appState ?? makeAppState()
        try appState.linkAccount(AccountIdentity(userId: "user_tapped", email: nil, method: method))
        let model = makeModel(service: service, appState: appState, accountAuth: LinkedAppleAuthService(appleLinked: appleLinked))
        await model.deleteAccountTapped()
        return model
    }

    private func makeModel(
        service: any AccountDeletionServiceProtocol = SpyAccountDeletionService(),
        appState: AppState? = nil,
        auth: MockAuthService = MockAuthService(userIdentifier: nil),
        accountAuth: any AccountAuthServiceProtocol = StubAccountAuthService(),
        credentialStatus: AppleCredentialStatus = .authorized
    ) -> AccountDeletionViewModel {
        AccountDeletionViewModel(
            accountDeletionService: service,
            authService: auth,
            accountAuthService: accountAuth,
            appState: appState ?? AppState(userDefaults: defaults),
            credentialStateProvider: StubCredentialStateProvider(status: credentialStatus)
        )
    }
}

/// A stubbed credential-state provider (US-AD05) so the Apple-vs-local decision is tested without
/// AuthenticationServices or a live Apple service.
private struct StubCredentialStateProvider: AppleCredentialStateProviding {
    let status: AppleCredentialStatus
    func credentialStatus(forUserID userID: String) async -> AppleCredentialStatus { status }
}

/// A signed-in account with Apple linked beside its last-used method, or not.
private struct LinkedAppleAuthService: AccountAuthServiceProtocol {
    let appleLinked: Bool
    var lookup: HeldLookup?
    let isConfigured = true
    func hasAppleSignIn(forLinkedAccount account: AccountIdentity) async -> Bool {
        await lookup?.ask()
        return account.method == .apple || appleLinked
    }
    func currentIdentity() async -> AccountIdentity? { nil }
    func signInWithApple() async throws -> AccountIdentity { throw AccountAuthError.notConfigured }
    func signInWithGoogle() async throws -> AccountIdentity { throw AccountAuthError.notConfigured }
    func sendEmailCode(to email: String) async throws -> EmailCodeChallenge { throw AccountAuthError.notConfigured }
    func verifyEmailCode(_ code: String, for challenge: EmailCodeChallenge) async throws -> AccountIdentity {
        throw AccountAuthError.notConfigured
    }
    func sessionToken() async throws -> String? { nil }
    func signOut() async {}
}

/// An Apple lookup that waits, as on a slow connection, until released.
private actor HeldLookup {
    private(set) var askCount = 0
    private var isReleased = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func ask() async {
        askCount += 1
        guard !isReleased else { return }
        await withCheckedContinuation { waiting.append($0) }
    }

    func waitUntilAsked() async {
        while askCount == 0 { await Task.yield() }
    }

    func release() {
        isReleased = true
        waiting.forEach { $0.resume() }
        waiting = []
    }
}

/// A teardown spy that counts calls and can block mid-teardown, so the re-entrancy guard (US-AD04)
/// is provable: a blocked first call keeps `isDeleting` true while a second call is attempted.
/// The teardown runs off the main actor while the test reads and releases on it, so what both sides
/// touch is behind the lock, and a release that comes before the wait is remembered.
private final class SpyAccountDeletionService: AccountDeletionServiceProtocol, @unchecked Sendable {
    var callCount: Int { lock.withLock { requests.count } }
    var appleAccess: [AppleAccessAtDeletion] { lock.withLock { requests } }
    // Set by a test before its teardown starts, and only read after that.
    var canEndAppleAccess = true
    var block = false
    var errorToThrow: Error?
    private let lock = NSLock()
    private var requests: [AppleAccessAtDeletion] = []
    private var isReleased = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func deleteAccount(appState: AppState, appleAccess: AppleAccessAtDeletion) async throws {
        lock.withLock { requests.append(appleAccess) }
        if block {
            await withCheckedContinuation { continuation in
                let alreadyReleased = lock.withLock {
                    if !isReleased { waiting.append(continuation) }
                    return isReleased
                }
                if alreadyReleased { continuation.resume() }
            }
        }
        if let errorToThrow {
            throw errorToThrow
        }
    }

    func eraseThisDevice(appState: AppState) async throws {}

    func resumeRequestedDeletion(appState: AppState) async throws {}

    func release() {
        let released = lock.withLock {
            isReleased = true
            defer { waiting = [] }
            return waiting
        }
        released.forEach { $0.resume() }
    }
}

/// A stand-in teardown failure so the view model's failure path can be driven without a real store.
private enum SpyTeardownError: Error {
    case boom
}
