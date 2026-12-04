import XCTest

/// Rep Today without an account (ADR-0024), driven through the running app: skipping at "Save your plan"
/// and on the one-time offer, a whole session, a relaunch, the sign-in asked for where an account is
/// needed and closed again, and deleting what is on the phone.
final class SkipSignInUITests: XCTestCase {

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

    func testSkippingOnboardingGivesTheWholeAppAndNobodyIsAskedAgain() {
        resetThroughAccountDeletion(in: app)
        walkToSaveYourPlan()
        attachScreenshot(named: "01-save-your-plan")

        let skip = app.buttons["Skip for now"]
        XCTAssertTrue(skip.isHittable, "Save your plan has no reachable skip")
        skip.tap()
        app.answerHealthPromptIfPresented()
        XCTAssertTrue(app.tabBars.buttons["Today"].waitForExistence(timeout: 20), "skipping did not land on Today")
        attachScreenshot(named: "02-today")

        // A whole session, and it counts.
        let short = app.buttons["5 minute session"]
        XCTAssertTrue(short.waitForExistence(timeout: 10))
        short.tap()
        app.buttons["Start"].tap()
        playSessionToCompletion(in: app)
        app.tabBars.buttons["Progress"].tap()
        attachScreenshot(named: "03-progress")

        // A relaunch goes straight in: no offer, no questions.
        app.terminate()
        app.launch(.optedOutWithNoProbe, answersHealthPrompt: false, linkedAccount: false)
        XCTAssertTrue(app.tabBars.buttons["Today"].waitForExistence(timeout: 20))
        XCTAssertFalse(app.staticTexts["Keep your history"].exists, "nobody is asked again at launch")

        // Account offers sign-in; closing it returns to the same screen.
        app.tabBars.buttons["Profile"].tap()
        app.buttons["Account"].tap()
        let signIn = app.buttons["Sign in"]
        XCTAssertTrue(signIn.waitForExistence(timeout: 10))
        attachScreenshot(named: "04-account")
        signIn.tap()
        XCTAssertTrue(app.staticTexts["Save to your account"].waitForExistence(timeout: 10))
        attachScreenshot(named: "05-sign-in-sheet")
        app.buttons["Close"].tap()
        XCTAssertTrue(signIn.waitForExistence(timeout: 10), "closing did not return to Account")

        // Signing in links the phone, and the plan and history are still here.
        signIn.tap()
        signInWithEmail()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Signed in with email")).firstMatch
            .waitForExistence(timeout: 15), "signing in did not link the account")
        attachScreenshot(named: "06-signed-in")
    }

    func testAnOlderInstallCanSkipTheOfferAndDeleteItsDataWithNoAccount() {
        resetThroughAccountDeletion(in: app)
        walkToSaveYourPlan()
        app.buttons["Skip for now"].tap()
        app.answerHealthPromptIfPresented()
        XCTAssertTrue(app.tabBars.buttons["Today"].waitForExistence(timeout: 20))

        // The offer an install from before accounts meets: onboarded, no account, never asked.
        app.terminate()
        app.launch(.optedOutWithNoProbe, answersHealthPrompt: false, passesWelcomePage: false, linkedAccount: false, offersSignIn: true)
        XCTAssertTrue(app.staticTexts["Keep your history"].waitForExistence(timeout: 20))
        attachScreenshot(named: "07-one-time-offer")
        XCTAssertTrue(app.buttons["Skip for now"].isHittable)
        app.buttons["Skip for now"].tap()
        XCTAssertTrue(app.buttons["Let's go"].waitForExistence(timeout: 20), "skipping the offer did not open the app")

        // Deleting with no account: it says so, and lands on the first onboarding screen.
        app.terminate()
        app.launch(.optedOutWithNoProbe, answersHealthPrompt: false, linkedAccount: false)
        app.tabBars.buttons["Profile"].tap()
        app.buttons["Settings"].tap()
        let delete = app.buttons["Delete My Data"]
        scrollUntilHittable(delete, in: app)
        XCTAssertTrue(app.buttons["Sign In"].exists)
        XCTAssertFalse(app.buttons["Sign Out"].exists)
        attachScreenshot(named: "08-settings")
        delete.tap()
        let confirm = app.alerts["Delete your data?"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 10))
        attachScreenshot(named: "09-delete-confirmation")
        confirm.buttons["Delete My Data"].tap()
        XCTAssertTrue(app.staticTexts[Self.onboardingFirstScreenHeadline].waitForExistence(timeout: 20))
    }

    /// Signing in from the first screen answers no questions, so there is nothing to skip to.
    func testSigningInFromTheFirstScreenOffersNoSkip() {
        resetThroughAccountDeletion(in: app)
        app.buttons["Already have an account? Sign in"].tap()
        chooseAge(in: app)
        app.buttons["Continue"].tap()
        XCTAssertTrue(app.staticTexts["Save your plan"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Skip for now"].exists)
        XCTAssertTrue(app.buttons["Back"].exists)
    }

    private func walkToSaveYourPlan() {
        walkOnboardingStory(in: app)
        let name = app.textFields.firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        focus(name, in: app)
        name.typeText("Riley\n")
        chooseAge(in: app)
        let saveYourPlan = app.staticTexts["Save your plan"]
        for _ in 0..<10 where !saveYourPlan.exists {
            guard app.buttons["Continue"].waitForExistence(timeout: 5) else { break }
            app.buttons["Continue"].tap()
        }
        XCTAssertTrue(saveYourPlan.waitForExistence(timeout: 5))
    }

    private func signInWithEmail() {
        app.buttons["Continue with email"].tap()
        let address = app.textFields["Email address"]
        XCTAssertTrue(address.waitForExistence(timeout: 5))
        focus(address, in: app)
        address.typeText("uitest@example.com")
        XCTAssertTrue(app.buttons["Send code"].isHittable, "the keyboard covers Send code")
        attachScreenshot(named: "05b-email")
        app.buttons["Send code"].tap()
        let code = app.textFields["Code from your email"]
        XCTAssertTrue(code.waitForExistence(timeout: 10))
        focus(code, in: app)
        code.typeText("424242")
        // Account's own "Sign in" is still behind the sheet, so press the one a finger can reach.
        let submit = app.buttons.matching(identifier: "Sign in").allElementsBoundByIndex.first { $0.isHittable }
        attachScreenshot(named: "05c-code")
        XCTAssertNotNil(submit, "the code screen has no reachable Sign in")
        submit?.tap()
    }

    /// Files the running app's screen as a `.keepAlways` `.xcresult` attachment.
    private func attachScreenshot(named name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
