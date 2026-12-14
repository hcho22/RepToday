import XCTest

/// Who is offered the spoken coaching, through the running app (US-VC01): a Premium user has a speaker button
/// in the workout that turns the voice on and off; a free user has none, and is offered it only in Settings.
/// `SpokenCoachingControlsTests` owns that the voice is off on a new install.
final class SpokenCoachingUITests: XCTestCase {

    private var app: TestApp!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app = TestApp(self)
        app.terminate()
    }

    override func tearDown() {
        app = nil
        super.tearDown()
    }

    /// Validation test 2.2 of the goal plans, own workouts and spoken coaching PRD.
    func testOnlyAPremiumUserHasTheSpeakerButtonInAWorkoutAndItTurnsTheVoiceOnAndOff() {
        app.launch(.optedOutWithNoProbe)
        onboardIfNoProfile(in: app)
        openWorkout()
        XCTAssertFalse(speaker.exists, "a free user was shown the speaker button")
        attachScreenshot(named: "01-free-workout")

        app.terminate()
        app.launch(.optedOutWithNoProbe, voiceOff: true, subscription: "premium")
        openWorkout()
        XCTAssertTrue(speaker.waitForExistence(timeout: 5), "a Premium user has no speaker button")
        XCTAssertEqual(speaker.value as? String, "Off")
        attachScreenshot(named: "02-premium-voice-off")

        speaker.tap()
        XCTAssertEqual(speaker.value as? String, "On")
        attachScreenshot(named: "03-premium-voice-on")
        speaker.tap()
        XCTAssertEqual(speaker.value as? String, "Off")
    }

    /// US-VC01: a free user's Settings row opens the Premium screen.
    func testAFreeUsersSettingsRowOpensThePremiumScreen() {
        app.launch(.optedOutWithNoProbe)
        onboardIfNoProfile(in: app)
        app.tab("Profile").tap()
        app.buttons["Settings"].tap()
        let row = app.buttons["Spoken coaching"]
        scrollUntilHittable(row, in: app)
        XCTAssertEqual(row.value as? String, "Premium")
        attachScreenshot(named: "01-free-settings-row")

        row.tap()

        XCTAssertTrue(app.staticTexts["Go deeper with Premium"].waitForExistence(timeout: 10), "the Premium screen did not open")
        attachScreenshot(named: "02-premium-screen")
    }

    // MARK: - Helpers

    private var speaker: XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Spoken coaching")).firstMatch
    }

    /// Opens today's workout, or the one an earlier test left unfinished, and gets past the first-run explainer.
    private func openWorkout() {
        let resume = app.buttons["Resume"]
        let start = app.buttons["Start"]
        XCTAssertTrue(start.waitForExistence(timeout: 20) || resume.exists, "Today offered no workout")
        (resume.exists ? resume : start).tap()
        if app.buttons["Got it"].waitForExistence(timeout: 4) { app.buttons["Got it"].tap() }
        XCTAssertTrue(app.buttons["Pause session"].waitForExistence(timeout: 10), "the workout did not open")
    }

    private func attachScreenshot(named name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
