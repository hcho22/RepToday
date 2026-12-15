import XCTest

/// A workout with the app away, through the running app (US-VL01): with the voice on the session runs on while
/// the app is in the background, and with it off the session waits where it was. The Simulator never stops a
/// background app, so whether a locked iPhone keeps the app running is the device half of the PRD's VT-3.1;
/// this proves the app's own wiring from the scene change to the clock. `LockedSessionTests` owns the rules.
final class LockedSessionUITests: XCTestCase {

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

    /// US-VL01: with the voice on, twelve seconds on the Home Screen are twelve seconds of the workout.
    func testWithTheVoiceOnTheWorkoutRunsOnWhileTheAppIsAway() {
        app.launch(.optedOutWithNoProbe, subscription: "premium")
        onboardIfNoProfile(in: app)
        openWorkout()
        setVoice(on: true)

        let before = secondsLeft()
        awayFromTheApp(for: 12)
        let after = secondsLeft()

        XCTAssertTrue(
            after.name != before.name || before.seconds - after.seconds >= 10,
            "the workout did not run while the app was away: \(before) then \(after)"
        )
        setVoice(on: false)
    }

    /// US-VL01: with the voice off, the workout waits for the app to come back, as it always has.
    func testWithTheVoiceOffTheWorkoutWaitsWhileTheAppIsAway() {
        app.launch(.optedOutWithNoProbe, voiceOff: true, subscription: "premium")
        onboardIfNoProfile(in: app)
        openWorkout()

        let before = secondsLeft()
        awayFromTheApp(for: 12)
        let after = secondsLeft()

        XCTAssertEqual(after.name, before.name)
        XCTAssertLessThanOrEqual(before.seconds - after.seconds, 2, "the workout ran while the app was away with the voice off")
    }

    // MARK: - Helpers

    private var speaker: XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Spoken coaching")).firstMatch
    }

    private func setVoice(on: Bool) {
        XCTAssertTrue(speaker.waitForExistence(timeout: 5), "a Premium user has no speaker button")
        if (speaker.value as? String == "On") != on { speaker.tap() }
        XCTAssertEqual(speaker.value as? String, on ? "On" : "Off")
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

    private func awayFromTheApp(for seconds: TimeInterval) {
        app.goHome()
        Thread.sleep(forTimeInterval: seconds)
        app.activate()
        XCTAssertTrue(app.buttons["Pause session"].waitForExistence(timeout: 10), "the workout is not on screen")
    }

    /// The running timer, read off its spoken label: "Hold, 30 seconds remaining".
    private func secondsLeft() -> (name: String, seconds: Int) {
        let timer = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label ENDSWITH %@", " remaining")).firstMatch
        XCTAssertTrue(timer.waitForExistence(timeout: 5), "no running timer")
        let parts = timer.label.components(separatedBy: ", ")
        let seconds = Int(parts.last?.components(separatedBy: " ").first ?? "") ?? -1
        return (parts.first ?? "", seconds)
    }
}
