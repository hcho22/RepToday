import XCTest

/// How a launch keeps itself off the wire. **Every launch in `RepTodayUITests` must pick one**, and
/// the point of modelling it as an enum is that "neither" is not representable: there is no case that
/// leaves a launch able to reach the network, and `TestApp.launch(_:)` - the suite's only launch path -
/// takes one of these by value, so a launch that named no posture would not compile.
///
/// The invariant is **not** "consent is always off". Two `TelemetryOptOutUITests` legs need the gate
/// genuinely open - the positive control, without which the zero-attempts assertion is vacuous, and
/// the runtime-toggle test - and they are safe because the probe harness swaps the transport's
/// `URLSession` for an in-process counting `URLProtocol`. So there are two ways to be safe, and each
/// case below carries at least one of them.
enum TelemetryPosture {
    /// Consent pinned off by `-AppState.analyticsEnabled NO`, and **no probe harness** - so nothing
    /// can be dispatched, and no HUD stands over the screen. This is the posture for renders, where
    /// the probe overlay would be in the picture, and for `OnboardingImperialUITests`, which walks the
    /// real onboarding flow and only needs to be off the wire.
    case optedOutWithNoProbe

    /// Probe harness on, consent left at the shipped default (on). The gate is open and the
    /// interceptor is what keeps the run off the network.
    case probeWithConsentDefaultOn

    /// Probe harness on *and* consent pinned off - both guards, for the tests that assert the gate
    /// closes.
    case probeWithConsentOff

    /// The launch arguments this posture contributes, beyond onboarding routing.
    var arguments: [String] {
        switch self {
        case .optedOutWithNoProbe:
            return ["-AppState.analyticsEnabled", "NO"]
        case .probeWithConsentDefaultOn:
            return ["-RepTodayTelemetryProbe", "YES"]
        case .probeWithConsentOff:
            return ["-RepTodayTelemetryProbe", "YES", "-AppState.analyticsEnabled", "NO"]
        }
    }
}

/// The suite's **sole** launchable application. `RepTodayUITests` used to hand every test a raw
/// `XCUIApplication`, and the launch guard sat *behind* that: a `TelemetryPosture` enum plus a
/// runtime detector (`assertNobodyLaunchedBehindOurBack`) that tried to notice a launch which skipped
/// the sanctioned helper. That net *detected* rather than *prevented*, and it leaked - four
/// corrections each closed one launch ordering and revealed another, and a standalone bare
/// `app.launch()` was caught in one ordering but not the other, root cause undiagnosed. The signature
/// of an approach that leaks by nature.
///
/// `TestApp` closes that structurally by owning the only `XCUIApplication` in the bundle. It is
/// `private let`, exposed only through the posture-typed `launch(_:)` and the read-only element
/// queries a test legitimately needs - so a test cannot hold a launchable app to begin with, and the
/// enum stays the only way to express a launch. What that does **not** achieve on its own is a compile
/// error for `let a = XCUIApplication(); a.launch()` written straight into a test: `XCUIApplication` is
/// an Apple framework type any file can import and construct, so the type system alone cannot forbid a
/// second instance. The guarantee is therefore "**cannot ship a bypass**", not "cannot type one":
/// `UITestLaunchGuardTests` in the unit bundle scans every `RepTodayUITests` source and fails the
/// default test run if `XCUIApplication(` is constructed anywhere but this file. So a bypass fails the
/// build rather than being detected at runtime after the fact - which is why the old detector is
/// retired rather than kept as defence in depth: with no raw application constructible in a test,
/// there is nothing to launch behind anyone's back, and a second net over a hole that can no longer
/// exist is only more surface to drift.
final class TestApp {

    /// The one `XCUIApplication` the bundle is allowed to build. Kept private: the whole point is that
    /// no test ever holds a launchable app, so launching goes through `launch(_:)` and nothing else.
    private let app: XCUIApplication

    /// Held so the shared `answerHealthAccessSheetIfPresented(in:)` seam (an `XCTestCase` extension)
    /// can run its `XCTAssert`s and file failures against the owning test. `unowned` because the test
    /// owns the wrapper, not the other way round, and they share a lifetime.
    private unowned let testCase: XCTestCase

    init(_ testCase: XCTestCase) {
        self.testCase = testCase
        self.app = XCUIApplication()
    }

    // MARK: - Launching

    /// The **only** way to launch in this suite. Every call names its telemetry posture, and no
    /// posture leaves the app able to reach the network.
    ///
    /// `UserDefaults` reads the argument domain ahead of the persisted one, so `-AppState.*` values
    /// land without the test reaching into the installed app's container - a run never inherits what
    /// the previous one's toggling left behind.
    ///
    /// - Parameters:
    ///   - posture: the telemetry guard this launch carries; there is no "neither" case.
    ///   - onboarded: `false` parks the app on onboarding, for the disclosure render and for
    ///     `OnboardingImperialUITests`, which walks the flow from its first screen.
    ///   - answersHealthPrompt: whether to dismiss the Health share sheet the main tabs raise on
    ///     arrival. `true` for launches that land on the tabs; `false` for a launch that parks on
    ///     onboarding, where there is no sheet and the wait would only cost time.
    ///   - passesWelcomePage: whether to tap "Let's go" on the Welcome Page an onboarded cold launch
    ///     opens on (US-HO01), so the launch lands on the main tabs like it did before the page existed.
    ///     `false` for the suite that asserts the page itself.
    ///   - liveAccount: `true` only for the opt-in `AccountEndToEndUITests`, which sign in to the real
    ///     Clerk development instance and sync to the development backend. Every other launch signs in
    ///     on the device only.
    ///   - linkedAccount: `false` launches an onboarded app with no account, for `SkipSignInUITests`.
    ///   - offersSignIn: forgets an earlier skip for this launch, as on an install from before accounts.
    ///   - accountMethod: how the linked account signs in (`apple`, `google`); an email account when `nil`.
    ///   - appleDeletion: stands in for the Apple step of deleting the account (`AppleDeletionStandIn`,
    ///     Debug builds only), which the Simulator cannot run for real.
    ///   - keepsRefusedAge: keeps an answer under 16 an earlier launch left on the simulator (ADR-0026),
    ///     for the suite that asserts it is kept. Every other launch starts without one.
    ///   - voiceOff: starts with the spoken coaching off, whatever an earlier launch left on the simulator.
    ///   - syncOffline: takes the account backend offline for this launch (Debug builds only), the
    ///     Simulator's stand-in for airplane mode.
    ///   - subscription: the tier this launch has (`premium`, `free`; Debug builds only), for the screens a
    ///     StoreKit test session cannot open here. `nil` asks StoreKit, as the shipped app does.
    func launch(
        _ posture: TelemetryPosture,
        onboarded: Bool = true,
        answersHealthPrompt: Bool = true,
        passesWelcomePage: Bool = true,
        liveAccount: Bool = false,
        linkedAccount: Bool = true,
        offersSignIn: Bool = false,
        accountMethod: String? = nil,
        appleDeletion: String? = nil,
        voiceOff: Bool = false,
        syncOffline: Bool = false,
        keepsRefusedAge: Bool = false,
        subscription: String? = nil
    ) {
        // Sign-in is the on-device stub (`-RepTodayAccountStub YES`): no XCUITest talks to Clerk, and
        // with no session token nothing syncs. An onboarded launch is also linked to an account, so it
        // opens past the one-time sign-in offer a pre-account user would meet.
        // Built one statement at a time: as one long expression it is too slow to type-check in CI.
        var arguments = ["-AppState.isOnboarded", onboarded ? "YES" : "NO"]
        if !liveAccount {
            arguments += ["-RepTodayAccountStub", "YES"]
        }
        if onboarded && !liveAccount && linkedAccount {
            arguments += ["-AppState.accountUserId", "uitest-account"]
        }
        if offersSignIn {
            arguments += ["-AppState.hasSkippedAccountSignIn", "NO"]
        }
        if let accountMethod {
            arguments += ["-AppState.accountMethod", accountMethod]
        }
        if let appleDeletion {
            arguments += ["-RepTodayAppleDeletion", appleDeletion]
        }
        if !keepsRefusedAge {
            arguments += ["-AppState.refusedAccountAge", "none"]
        }
        if voiceOff {
            arguments += ["-AppState.spokenCoachingEnabled", "NO"]
        }
        if syncOffline {
            arguments += ["-RepTodaySyncOffline", "YES"]
        }
        if let subscription {
            arguments += ["-RepTodaySubscription", subscription]
        }
        app.launchArguments = arguments + posture.arguments
        app.launch()
        if onboarded && passesWelcomePage {
            passWelcomePage()
        }
        if answersHealthPrompt {
            answerHealthPromptIfPresented()
        }
    }

    /// Taps "Let's go" on the Welcome Page once the app behind it is ready (US-HO01), and returns once the
    /// page has gone.
    func passWelcomePage() {
        let letsGo = app.buttons["Let's go"]
        XCTAssertTrue(letsGo.waitForExistence(timeout: 20), "an onboarded cold launch opens on the Welcome Page")
        let ready = testCase.expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: letsGo)
        testCase.wait(for: [ready], timeout: 20)
        letsGo.tap()
        // The page fades out still taking every touch, and leaves the accessibility tree when the fade ends.
        // XCTest's wait for the app to go idle does not cover that fade, so a press made before the page has
        // left lands on it, not on the tab under it.
        XCTAssertTrue(letsGo.waitForNonExistence(timeout: 10), "the Welcome Page never left after Let's go")
    }

    /// Sends the app to the background and brings it back - a resume, not a launch.
    func backgroundAndResume() {
        XCUIDevice.shared.press(.home)
        app.activate()
    }

    /// Brings the app back from the background - a resume, not a launch.
    func activate() {
        app.activate()
    }

    /// Terminates the running app, for the tests that relaunch mid-case into a different posture.
    func terminate() {
        app.terminate()
    }

    /// Sends the app to the background and leaves it there, so system UI over the Home Screen (a
    /// delivered notification) is what is on screen.
    func goHome() {
        XCUIDevice.shared.press(.home)
    }

    // MARK: - System UI

    /// SpringBoard, which draws system alerts and notification banners. Held privately like `app`: it
    /// is only ever queried, never launched, and no test holds it.
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    /// Taps "Allow" on a system permission alert (notifications, for the Coach's first reminder),
    /// returning whether one appeared within `timeout`.
    func allowSystemAlert(timeout: TimeInterval) -> Bool {
        let alert = springboard.alerts.firstMatch
        guard alert.waitForExistence(timeout: timeout) else { return false }
        for title in ["Allow", "Allow Notifications"] where alert.buttons[title].exists {
            alert.buttons[title].tap()
            return true
        }
        return false
    }

    /// The first SpringBoard element whose label contains any of `texts`: a delivered notification banner,
    /// found by its own text (an app's name would also match its Home Screen icon).
    func springboardElement(matchingAnyOf texts: [String]) -> XCUIElement {
        let predicates = texts.map { NSPredicate(format: "label CONTAINS %@", $0) }
        return springboard.descendants(matching: .any)
            .matching(NSCompoundPredicate(orPredicateWithSubpredicates: predicates)).firstMatch
    }

    /// Answers the Health share prompt the main tabs raise as they appear (US-N03), via the shared
    /// `RepTodayUITests/HealthAccessPrompt.swift` seam. The private `app` never leaves the wrapper
    /// except into that trusted helper, which only queries the sheet and never launches.
    func answerHealthPromptIfPresented() {
        testCase.answerHealthAccessSheetIfPresented(in: app)
    }

    // MARK: - Reading the running app

    // Read-only query surfaces forwarded from the private application. None of these can launch; they
    // are how a test reaches the live element tree without ever holding the app itself.

    /// One of the main tabs' buttons. iPadOS draws the tabs at the top of the screen and reports no tab bar.
    func tab(_ name: String) -> XCUIElement {
        app.tabBars.firstMatch.exists ? app.tabBars.buttons[name] : app.buttons[name].firstMatch
    }

    var isForeground: Bool { app.state == .runningForeground }
    var staticTexts: XCUIElementQuery { app.staticTexts }
    var buttons: XCUIElementQuery { app.buttons }
    var alerts: XCUIElementQuery { app.alerts }
    var sheets: XCUIElementQuery { app.sheets }
    var switches: XCUIElementQuery { app.switches }
    var tabBars: XCUIElementQuery { app.tabBars }
    var navigationBars: XCUIElementQuery { app.navigationBars }
    var links: XCUIElementQuery { app.links }
    var textFields: XCUIElementQuery { app.textFields }
    var keyboards: XCUIElementQuery { app.keyboards }
    var otherElements: XCUIElementQuery { app.otherElements }

    func descendants(matching type: XCUIElement.ElementType) -> XCUIElementQuery {
        app.descendants(matching: type)
    }

    func coordinate(withNormalizedOffset offset: CGVector) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: offset)
    }
}
