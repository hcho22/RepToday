import SwiftUI
import UIKit
import XCTest
@testable import RepToday

/// Where the spoken coaching is turned on (US-VC01): the workout's speaker button and the Settings row, for a
/// Premium user and a free one, read off the production screens and pressed the way VoiceOver presses them.
@MainActor
final class SpokenCoachingControlsTests: XCTestCase {

    private var windows: [UIWindow] = []
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "RepToday.SpokenCoachingControlsTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        windows = []
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    // MARK: - The choice

    /// US-VC01: off until the user turns it on, then remembered on the phone.
    func testTheVoiceIsOffUntilTurnedOnAndTheChoiceSurvivesRelaunch() {
        XCTAssertFalse(AppState(userDefaults: defaults).spokenCoachingEnabled)

        AppState(userDefaults: defaults).spokenCoachingEnabled = true

        XCTAssertTrue(AppState(userDefaults: defaults).spokenCoachingEnabled)
    }

    // MARK: - The workout

    /// US-VC01: a Premium user's speaker button says its name and state, is at least 60 pt, and turns the
    /// voice on for this session and the next.
    func testAPremiumUserTurnsTheVoiceOnAndOffFromTheWorkout() throws {
        let (root, voice, appState) = try hostPlayer(premium: true)
        let button = try XCTUnwrap(speakerButton(in: root), "no speaker button: \(AccessibilityTree.labels(in: root))")
        XCTAssertEqual(button.accessibilityValue, "Off")
        XCTAssertGreaterThanOrEqual(button.accessibilityFrame.width, 60)
        XCTAssertGreaterThanOrEqual(button.accessibilityFrame.height, 60)
        XCTAssertEqual(voice.lines, [], "the voice spoke before it was turned on")

        XCTAssertTrue(button.accessibilityActivate())
        HostedSurface.pump(for: 0.5)
        XCTAssertEqual(speakerButton(in: root)?.accessibilityValue, "On")
        XCTAssertEqual(voice.lines, ["Wide Push-Up, 15 reps."])
        XCTAssertTrue(appState.spokenCoachingEnabled)

        XCTAssertTrue(try XCTUnwrap(speakerButton(in: root)).accessibilityActivate())
        HostedSurface.pump(for: 0.5)
        XCTAssertEqual(speakerButton(in: root)?.accessibilityValue, "Off")
        XCTAssertEqual(voice.stops, 1, "turning the voice off left it speaking")
        XCTAssertFalse(appState.spokenCoachingEnabled)
    }

    /// US-VC01: a free user sees no speaker button during a workout and hears nothing, even when the choice
    /// was left on by an earlier Premium period.
    func testAFreeUserSeesAndHearsNothingOfTheVoiceInAWorkout() throws {
        let (root, voice, _) = try hostPlayer(premium: false, isOn: true)
        HostedSurface.pump(for: 1) // longer than the voice takes to say its first line to a Premium user

        XCTAssertNotNil(AccessibilityTree.element(labeled: "Pause session", in: root), "the workout is not on screen")
        XCTAssertNil(speakerButton(in: root))
        XCTAssertEqual(voice.lines, [])
    }

    /// US-VC01: when Premium ends during a workout, the voice stops and its button goes.
    func testPremiumEndingMidWorkoutStopsTheVoiceAndRemovesTheButton() throws {
        let (root, voice, _) = try hostPlayer(premium: true, isOn: true)
        XCTAssertEqual(voice.lines, ["Next: Wide Push-Up, 15 reps. Go."])

        let update = authority.beginStoreKitUpdate(transaction(revokedAt: Date()))
        authority.acceptStoreKitUpdate(.free, token: update)
        HostedSurface.pump(for: 0.5)

        XCTAssertEqual(voice.stops, 1)
        XCTAssertNil(speakerButton(in: root))
        XCTAssertNotNil(AccessibilityTree.element(labeled: "Pause session", in: root), "the workout did not go on")
    }

    // MARK: - Accept and play in the Coach

    /// US-VC02: "Accept and play" opens the workout with its first line said whole. A player that appears
    /// while the review sheet is still closing goes again at once, and going stops the voice.
    func testAcceptAndPlayInTheCoachLeavesTheFirstLineWhole() async throws {
        let proposed = CoachMessage(
            id: "m1", role: .coach, text: "Try this short one.", createdAt: CoachFixture.now,
            proposals: [CoachFixture.proposal(.customWorkout(CoachFixture.draft))]
        )
        let fixture = CoachFixture(coach: MockCoachService(history: [proposed]))
        await fixture.viewModel.load()
        let appState = AppState(userDefaults: defaults)
        appState.markCoachDataSharingAcknowledged()
        appState.markContinuousCircuitExplainerSeen()
        appState.spokenCoachingEnabled = true
        let voice = RecordingVoice()
        var services = services(premium: true)
        services.spokenCoachingSpeaker = voice
        let root = host(
            CoachTabView(viewModel: fixture.viewModel).environment(\.services, services).environment(appState)
        )
        let tab = try XCTUnwrap(windows.last?.rootViewController)

        XCTAssertTrue(try XCTUnwrap(AccessibilityTree.element(labeled: "Review and accept", in: root)).accessibilityActivate())
        try await HostedSurface.settle(until: { tab.presentedViewController != nil }, timeout: 10)
        await HostedSurface.settleUntilStill()
        let review = try XCTUnwrap(tab.presentedViewController?.view)
        XCTAssertTrue(try XCTUnwrap(AccessibilityTree.element(labeled: "Accept and play", in: review)).accessibilityActivate())
        try await HostedSurface.settle(until: { !voice.lines.isEmpty }, timeout: 10)
        try await Task.sleep(for: .seconds(1)) // the player went within 20 ms of appearing

        XCTAssertEqual(voice.lines, ["Next: Standard Push-Up, 10 reps. Go."])
        XCTAssertEqual(voice.stops, 0, "the first line was cut off")
    }

    // MARK: - Settings

    /// US-VC01: a Premium user switches the voice on in Settings.
    func testAPremiumUserSwitchesTheVoiceOnInSettings() throws {
        let appState = AppState(userDefaults: defaults)
        let root = hostSettings(appState, premium: true)
        let toggle = try XCTUnwrap(speakerButton(in: root), "no Spoken coaching row")
        XCTAssertEqual(toggle.accessibilityValue, "0")

        XCTAssertTrue(toggle.accessibilityActivate())
        HostedSurface.pump(for: 0.5)

        XCTAssertTrue(appState.spokenCoachingEnabled)
    }

    /// US-VC01: a free user's row is marked Premium and opens the Premium screen instead of switching.
    func testAFreeUsersSettingsRowOpensThePremiumScreen() throws {
        let appState = AppState(userDefaults: defaults)
        let root = hostSettings(appState, premium: false)
        let row = try XCTUnwrap(speakerButton(in: root), "no Spoken coaching row")
        XCTAssertEqual(row.accessibilityValue, "Premium")

        XCTAssertTrue(row.accessibilityActivate())
        HostedSurface.pump(for: 1)

        XCTAssertNotNil(windows.last?.rootViewController?.presentedViewController, "the Premium screen did not open")
        XCTAssertFalse(appState.spokenCoachingEnabled)
    }

    // MARK: - Hosting

    private var authority = PremiumSessionAuthority()

    private func hostPlayer(premium: Bool, isOn: Bool = false) throws -> (UIView, RecordingVoice, AppState) {
        let appState = AppState(userDefaults: defaults)
        appState.markContinuousCircuitExplainerSeen()
        appState.spokenCoachingEnabled = isOn
        let voice = RecordingVoice()
        var services = services(premium: premium)
        services.spokenCoachingSpeaker = voice
        let root = host(
            ActiveSessionView(workout: try pushUpWorkout()).environment(\.services, services).environment(appState)
        )
        return (root, voice, appState)
    }

    private func hostSettings(_ appState: AppState, premium: Bool) -> UIView {
        host(
            NavigationStack { SettingsView() }
                .environment(\.services, services(premium: premium)).environment(appState)
        )
    }

    /// The row and the button carry the same name, so one lookup reads both.
    private func speakerButton(in root: UIView) -> NSObject? {
        AccessibilityTree.element(labeled: "Spoken coaching", in: root)
    }

    private func services(premium: Bool) -> ServiceContainer {
        let services = ServiceContainer.mock()
        authority = services.premiumSessionAuthority
        if premium {
            let purchase = transaction()
            authority.acceptGrant(SubscriptionGrant(
                subscription: Subscription(
                    tier: .premium, provider: .apple, expiresAt: purchase.expiresAt, trialEndsAt: nil
                ),
                provenance: purchase.grantProvenance
            ))
        }
        return services
    }

    private func transaction(revokedAt: Date? = nil) -> StoreSubscriptionTransaction {
        StoreSubscriptionTransaction(
            id: 1, originalID: 1, productID: SubscriptionPlan.ProductID.monthly,
            purchaseDate: Date().addingTimeInterval(-86_400), expiresAt: Date().addingTimeInterval(86_400),
            revokedAt: revokedAt, reason: .purchase, payment: .paid, isAutoRenewable: true, isPurchased: true,
            isUpgraded: false
        )
    }

    private func host<V: View>(_ view: V) -> UIView {
        let hosted = HostedSurface.host(view, size: CGSize(width: 393, height: 852))
        windows.append(hosted.window)
        return hosted.host.view
    }

    private func pushUpWorkout() throws -> Workout {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "Exercises", withExtension: "json"))
        let library = try JSONDecoder().decode([Exercise].self, from: Data(contentsOf: url))
        let exercise = try XCTUnwrap(library.first { $0.id == "push_wide" })
        let block = WorkoutBlock(id: UUID(), title: "Strength", category: .strength, exercises: [
            PrescribedExercise(
                id: UUID(), exercise: exercise, sets: 2, reps: 15, durationSeconds: nil,
                restSeconds: SessionAssembly.baseRoundRestSeconds
            )
        ])
        return Workout(
            id: UUID(), createdAt: Date(), shape: .blend, focusPillar: nil, requestedMinutes: 10, wasReturn: false,
            blocks: [block]
        )
    }
}

private final class RecordingVoice: SpokenCoachingSpeaker {
    private(set) var lines: [String] = []
    private(set) var stops = 0
    func speak(_ line: String) { lines.append(line) }
    func stop() { stops += 1 }
}
