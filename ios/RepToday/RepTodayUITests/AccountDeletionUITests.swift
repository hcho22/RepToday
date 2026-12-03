import XCTest

/// The account-deletion path driven through the running app (US-AD01/US-AD03/US-AD04), out of
/// process: Profile tab -> Settings -> Delete Account -> confirm -> lands back on onboarding.
///
/// This is the one thing the in-process view-model and service tests cannot exercise - a real finger
/// pressing the shipped destructive control and the router actually swapping to onboarding. It launches
/// through the shared `TestApp` wrapper (`RepTodayUITests/TestApp.swift`), which owns the only
/// `XCUIApplication` in the bundle, naming the `.optedOutWithNoProbe` posture so the run is off the
/// telemetry wire (there is no account-deletion event, but every launch here must still carry a
/// posture - `UITestLaunchGuardTests` fails the build otherwise).
final class AccountDeletionUITests: XCTestCase {

    private var app: TestApp!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app = TestApp(self)
        // The app process survives from a previous case; terminate a leftover before this launch.
        app.terminate()
    }

    override func tearDown() {
        app = nil
        super.tearDown()
    }

    func testDeleteAccountFromSettingsRoutesBackToOnboarding() {
        app.launch(.optedOutWithNoProbe) // onboarded, lands on the main tabs

        // Profile -> Settings, the way a user reaches the control.
        openProfile()

        let settings = app.buttons["Settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 10), "Profile has no Settings row")
        settings.tap()

        // US-AD01: the destructive row is present and reachable by a finger.
        let deleteRow = app.buttons["Delete Account"]
        scrollUntilHittable(deleteRow, in: app)
        XCTAssertTrue(deleteRow.waitForExistence(timeout: 10), "Settings has no Delete Account control")
        XCTAssertTrue(deleteRow.isHittable, "the Delete Account row is not reachable by a finger")
        attachScreenshot(named: "01-settings-delete-account-row")
        deleteRow.tap()

        // US-AD04: the confirmation alert, with a destructive confirm distinct from Cancel.
        let confirm = app.alerts.buttons["Delete Account"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 10), "no confirmation alert was presented")
        XCTAssertTrue(
            app.alerts.buttons["Cancel"].exists,
            "the confirmation has no non-destructive Cancel"
        )
        let subscriptionWarning = app.alerts.staticTexts.matching(
            NSPredicate(
                format: "label CONTAINS %@",
                "Deleting your account does not cancel your App Store subscription."
            )
        ).firstMatch
        XCTAssertTrue(
            subscriptionWarning.exists,
            "the confirmation does not warn that account deletion leaves App Store billing active"
        )
        attachScreenshot(named: "02-delete-account-confirmation-alert")
        confirm.tap()

        // US-AD03: the teardown routes back to onboarding's first screen.
        XCTAssertTrue(
            app.staticTexts[Self.onboardingFirstScreenHeadline].waitForExistence(timeout: 20),
            "deleting the account did not route back to onboarding"
        )
        attachScreenshot(named: "03-routed-back-to-onboarding")
        // And the main tabs are gone - there is no Profile tab on the onboarding flow.
        XCTAssertFalse(
            app.tab("Profile").exists,
            "the main tabs were still present after account deletion"
        )
    }

    /// US-AD04: cancelling leaves the user on Settings with their data intact - the app stays on the
    /// main tabs and does not route to onboarding.
    func testCancellingDeletionLeavesTheUserSignedIn() {
        app.launch(.optedOutWithNoProbe)

        openProfile()

        let settings = app.buttons["Settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 10), "Profile has no Settings row")
        settings.tap()

        let deleteRow = app.buttons["Delete Account"]
        scrollUntilHittable(deleteRow, in: app)
        XCTAssertTrue(deleteRow.waitForExistence(timeout: 10), "Settings has no Delete Account control")
        deleteRow.tap()

        let cancel = app.alerts.buttons["Cancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 10), "no confirmation alert was presented")
        cancel.tap()

        // Still on Settings - its Delete Account row, scrolled into view above, is still there (the
        // Privacy toggle at the top of the lazy list may be out of the tree), and onboarding is not.
        XCTAssertTrue(
            deleteRow.waitForExistence(timeout: 10) && app.navigationBars["Settings"].exists,
            "cancelling should leave the user on the Settings screen"
        )
        XCTAssertFalse(
            app.staticTexts[Self.onboardingFirstScreenHeadline].exists,
            "cancelling must not route to onboarding"
        )
    }

    // MARK: - Ending Apple access (ADR-0025)

    /// Apple linked and its access ended: the confirmation says Apple asks next, and nothing is left for the
    /// person to do, so no steps show.
    func testDeletingAnAppleAccountWhoseAccessEndedShowsNoSteps() {
        app.launch(.optedOutWithNoProbe, accountMethod: "apple", appleDeletion: "ended")
        openDeleteConfirmation()
        XCTAssertTrue(confirmationText(contains: "Next, Apple asks you to confirm").exists)
        XCTAssertTrue(confirmationText(contains: "If you cancel there, your account is still deleted.").exists)
        attachScreenshot(named: "10-apple-confirmation")
        app.alerts.buttons["Delete Account"].tap()

        XCTAssertTrue(app.staticTexts[Self.onboardingFirstScreenHeadline].waitForExistence(timeout: 20))
        XCTAssertFalse(app.alerts["One more step"].waitForExistence(timeout: 3), "access ended, so nothing is left to do")
        attachScreenshot(named: "11-apple-ended-no-steps")
    }

    /// Cancelling Apple's sheet still deletes the account and shows Apple's steps, which come back after the
    /// app is closed on them, until they are answered.
    func testCancellingApplesSheetStillDeletesAndKeepsTheStepsUntilAnswered() {
        app.launch(.optedOutWithNoProbe, accountMethod: "apple", appleDeletion: "canceled")
        openDeleteConfirmation()
        app.alerts.buttons["Delete Account"].tap()
        assertAppleSteps(screenshot: "12-apple-steps")
        XCTAssertTrue(app.staticTexts[Self.onboardingFirstScreenHeadline].exists, "the account is deleted")

        app.terminate()
        app.launch(.optedOutWithNoProbe, onboarded: false, answersHealthPrompt: false)
        assertAppleSteps(screenshot: "13-apple-steps-after-relaunch")
        app.alerts.buttons["Done"].tap()

        app.terminate()
        app.launch(.optedOutWithNoProbe, onboarded: false, answersHealthPrompt: false)
        XCTAssertTrue(app.staticTexts[Self.onboardingFirstScreenHeadline].waitForExistence(timeout: 20))
        XCTAssertFalse(app.alerts["One more step"].waitForExistence(timeout: 3), "answered steps do not come back")
    }

    /// The server could not end it, and Apple's own page opens from the button.
    func testTheStepsButtonOpensApplesPage() {
        app.launch(.optedOutWithNoProbe, accountMethod: "apple", appleDeletion: "notEnded")
        openDeleteConfirmation()
        app.alerts.buttons["Delete Account"].tap()
        assertAppleSteps(screenshot: "14-apple-steps-not-ended")
        app.alerts.buttons["Apple's Instructions"].tap()
        let left = expectation(for: NSPredicate { _, _ in !self.app.isForeground }, evaluatedWith: nil)
        wait(for: [left], timeout: 15)
        attachScreenshot(named: "15-apples-page")
    }

    /// With no connection nothing is deleted, as before, and no steps show.
    func testOfflineDeletionOfAnAppleAccountDeletesNothing() {
        app.launch(.optedOutWithNoProbe, accountMethod: "apple", appleDeletion: "offline")
        openDeleteConfirmation()
        app.alerts.buttons["Delete Account"].tap()
        XCTAssertTrue(app.alerts["Couldn't delete your account"].waitForExistence(timeout: 20))
        attachScreenshot(named: "16-apple-offline")
        app.alerts.buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].exists, "nothing was deleted")
        XCTAssertFalse(app.alerts["One more step"].exists)
    }

    /// A Google account never hears about Apple.
    func testDeletingAGoogleAccountNeverMentionsApple() {
        app.launch(.optedOutWithNoProbe, accountMethod: "google", appleDeletion: "notEnded")
        openDeleteConfirmation()
        XCTAssertFalse(confirmationText(contains: "Apple asks").exists)
        attachScreenshot(named: "17-google-confirmation")
        app.alerts.buttons["Delete Account"].tap()
        XCTAssertTrue(app.staticTexts[Self.onboardingFirstScreenHeadline].waitForExistence(timeout: 20))
        XCTAssertFalse(app.alerts["One more step"].waitForExistence(timeout: 3))
    }

    private func openProfile() {
        XCTAssertTrue(app.buttons["Profile"].firstMatch.waitForExistence(timeout: 20), "the app never reached the main tabs")
        app.tab("Profile").tap()
    }

    private func openDeleteConfirmation() {
        openProfile()
        let settings = app.buttons["Settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 10), "Profile has no Settings row")
        settings.tap()
        let deleteRow = app.buttons["Delete Account"]
        scrollUntilHittable(deleteRow, in: app)
        deleteRow.tap()
        XCTAssertTrue(app.alerts.buttons["Delete Account"].waitForExistence(timeout: 10), "no confirmation alert was presented")
    }

    private func confirmationText(contains text: String) -> XCUIElement {
        app.alerts.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    private func assertAppleSteps(screenshot: String) {
        XCTAssertTrue(app.alerts["One more step"].waitForExistence(timeout: 20), "the manual steps did not show")
        XCTAssertTrue(
            confirmationText(contains: "open Settings, tap your name, then Sign in with Apple. Choose Rep Today, then Delete.").exists
        )
        XCTAssertTrue(app.alerts.buttons["Apple's Instructions"].exists)
        XCTAssertFalse(app.alerts.buttons["Open Settings"].exists, "that button opened Rep Today's own settings page")
        attachScreenshot(named: screenshot)
    }

    /// Files the running app's screen as a `.keepAlways` `.xcresult` attachment, so a reviewer opens a
    /// picture of the actual delete flow on a green run rather than reading a selector transcript.
    private func attachScreenshot(named name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
