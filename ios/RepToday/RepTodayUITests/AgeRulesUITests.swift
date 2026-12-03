import XCTest

/// The age rules (ADR-0025) on the real screens: no account under 16, and no Coach or Premium offer under
/// 18, at every place that offers one. Sign-in is the on-device stub, so nothing reaches Clerk.
final class AgeRulesUITests: XCTestCase {

    private var app: TestApp!

    private static let noAccountTitle = "You don't need an account"
    private static let coachTitle = "The coach is for people 18 and over"
    private static let heldTitle = "Accounts are for people 16 and over"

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

    func testSetupAt15FinishesWithoutAnAccountAndOffersNothingItMayNot() {
        resetThroughAccountDeletion(in: app)
        walkToBasics()
        snapshot("01-basics-unanswered")
        XCTAssertFalse(app.buttons["Continue"].isEnabled, "the age has to be answered")
        chooseAge(15, in: app)
        snapshot("02-basics-15")
        walkToLastStep(until: app.staticTexts[Self.noAccountTitle])
        assertNoSignInOptions()
        snapshot("03-save-your-plan-15")

        // Going back does not give another try.
        for _ in 0..<10 where !app.staticTexts["The basics"].waitForExistence(timeout: 2) {
            app.buttons["Back"].firstMatch.tap()
        }
        let row = ageRow(in: app)
        let before = row.value as? String
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: row.frame.maxX - 22, dy: row.frame.maxY - min(row.frame.height / 2, 34))).tap()
        XCTAssertEqual(row.value as? String, before)
        snapshot("04-basics-fixed")
        walkToLastStep(until: app.staticTexts[Self.noAccountTitle])
        app.buttons["Continue"].tap()
        app.answerHealthPromptIfPresented()
        XCTAssertTrue(app.tab("Today").waitForExistence(timeout: 20), "under 16 finishes setup without an account")

        assertCoachIsForAdults(named: "05-coach-15")
        assertNoPremiumOfferOnProgress(named: "06-progress-15")

        app.tab("Profile").tap()
        app.buttons["Account"].tap()
        XCTAssertTrue(text(containing: "Accounts are for people 16 and over").waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Sign in"].exists)
        XCTAssertFalse(text(containing: "Sign in to save").exists)
        snapshot("07-account-15")
        app.buttons["Back"].firstMatch.tap()
        app.buttons["Settings"].tap()
        let delete = app.buttons["Delete My Data"]
        scrollUntilHittable(delete, in: app)
        XCTAssertFalse(app.buttons["Sign In"].exists)
        snapshot("08-settings-15")
    }

    func testAnOlderInstallAt15IsNotOfferedSignIn() {
        onboard(age: 15)
        app.terminate()
        app.launch(.optedOutWithNoProbe, answersHealthPrompt: false, passesWelcomePage: false, linkedAccount: false, offersSignIn: true)
        XCTAssertTrue(app.staticTexts[Self.noAccountTitle].waitForExistence(timeout: 20))
        assertNoSignInOptions()
        snapshot("09-older-install-15")
        app.buttons["Continue"].tap()
        XCTAssertTrue(app.buttons["Let's go"].waitForExistence(timeout: 20))
    }

    func testSigningInFromTheFirstScreenAsksTheAgeFirst() {
        resetThroughAccountDeletion(in: app)
        openFirstScreenSignIn()
        assertNoSignInOptions()
        snapshot("10-first-screen-age")
        XCTAssertFalse(app.buttons["Continue"].isEnabled)
        chooseAge(15, in: app)
        app.buttons["Continue"].tap()
        XCTAssertTrue(app.staticTexts[Self.noAccountTitle].waitForExistence(timeout: 5))
        assertNoSignInOptions()
        snapshot("11-first-screen-15")

        // Not in a new flow either.
        app.terminate()
        app.launch(.optedOutWithNoProbe, onboarded: false, answersHealthPrompt: false, keepsRefusedAge: true)
        let link = app.buttons["Already have an account? Sign in"]
        XCTAssertTrue(link.waitForExistence(timeout: 10))
        if !link.isHittable { scrollUntilHittable(link, in: app) }
        link.tap()
        XCTAssertTrue(app.staticTexts[Self.noAccountTitle].waitForExistence(timeout: 10))
        app.buttons["Continue"].tap()
        XCTAssertTrue(app.staticTexts["The basics"].waitForExistence(timeout: 5))
        scrollUntil(app.otherElements["Age"].exists, in: app, from: 0.6, to: 0.4)
        XCTAssertEqual(app.otherElements["Age"].value as? String, "15 years", "the questions go on with the answer given")
        snapshot("12-first-screen-15-basics")
    }

    func testSigningInFromTheFirstScreenAt16ShowsTheOptions() {
        resetThroughAccountDeletion(in: app)
        // Deleting is what clears an answer under 16, so the question opens again here.
        openFirstScreenSignIn()
        chooseAge(16, in: app)
        app.buttons["Continue"].tap()
        XCTAssertTrue(app.buttons["Continue with email"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Save your plan"].exists)
        snapshot("13-first-screen-16")
    }

    func testAt17TheAccountWorksAndTheCoachAndPremiumAreNotOffered() {
        resetThroughAccountDeletion(in: app)
        walkToBasics()
        chooseAge(17, in: app)
        finishOnboardingThroughSaveYourPlan(in: app)
        app.answerHealthPromptIfPresented()
        XCTAssertTrue(app.tab("Today").waitForExistence(timeout: 30))
        assertCoachIsForAdults(named: "14-coach-17")
        playOneSession()
        assertNoPremiumOfferOnProgress(named: "15-progress-17")
    }

    func testAt18PremiumIsOfferedAsBefore() {
        resetThroughAccountDeletion(in: app)
        walkToBasics()
        chooseAge(18, in: app)
        finishOnboardingThroughSaveYourPlan(in: app)
        app.answerHealthPromptIfPresented()
        XCTAssertTrue(app.tab("Today").waitForExistence(timeout: 30))
        app.tab("Coach").tap()
        XCTAssertFalse(app.staticTexts[Self.coachTitle].waitForExistence(timeout: 3))
        snapshot("16-coach-18")
        playOneSession()
        app.tab("Progress").tap()
        let offer = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Go deeper with Premium")).firstMatch
        scrollUntilHittable(offer, in: app, maxSwipes: 150)
        XCTAssertTrue(offer.isHittable)
        offer.tap()
        XCTAssertTrue(app.buttons["Restore purchases"].waitForExistence(timeout: 10))
        snapshot("17-paywall-18")
    }

    func testAnAccountAlreadySignedInAt15IsHeldAndSigningOutKeepsThePlan() {
        onboard(age: 15)
        app.terminate()
        app.launch(.optedOutWithNoProbe, answersHealthPrompt: false)
        let note = app.alerts[Self.heldTitle]
        XCTAssertTrue(note.waitForExistence(timeout: 10), "a held account is said once")
        snapshot("18-held-note")
        note.buttons["Go to Profile"].tap()
        app.buttons["Account"].tap()
        XCTAssertTrue(text(containing: Self.heldTitle).waitForExistence(timeout: 10))
        snapshot("19-held-account")
        app.buttons["Open Settings"].tap()
        let signOut = app.buttons["Sign Out"]
        scrollUntilHittable(signOut, in: app)
        XCTAssertTrue(app.buttons["Delete Account"].exists)
        snapshot("20-held-settings")
        signOut.tap()
        let confirm = app.alerts["Sign out of Rep Today?"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        snapshot("21-held-sign-out")
        confirm.buttons["Sign Out"].tap()
        // The app stays open with its plan, now without an account.
        XCTAssertTrue(app.buttons["Delete My Data"].waitForExistence(timeout: 10))
        app.tab("Today").tap()
        XCTAssertTrue(app.buttons["Start"].waitForExistence(timeout: 20), "today's session is still here")
        snapshot("22-held-after-sign-out")
    }

    // MARK: - Steps

    private func walkToBasics() {
        walkOnboardingStory(in: app)
        let name = app.textFields.firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        focus(name, in: app)
        name.typeText("Riley\n")
    }

    private func walkToLastStep(until end: XCUIElement) {
        for _ in 0..<10 where !end.exists {
            guard app.buttons["Continue"].waitForExistence(timeout: 5) else { break }
            app.buttons["Continue"].tap()
            _ = end.waitForExistence(timeout: 1)
        }
        XCTAssertTrue(end.waitForExistence(timeout: 5))
    }

    private func onboard(age: Int) {
        resetThroughAccountDeletion(in: app)
        walkToBasics()
        chooseAge(age, in: app)
        walkToLastStep(until: app.staticTexts[Self.noAccountTitle])
        app.buttons["Continue"].tap()
        app.answerHealthPromptIfPresented()
        XCTAssertTrue(app.tab("Today").waitForExistence(timeout: 20))
    }

    private func openFirstScreenSignIn() {
        let link = app.buttons["Already have an account? Sign in"]
        XCTAssertTrue(link.waitForExistence(timeout: 10))
        if !link.isHittable { scrollUntilHittable(link, in: app) }
        link.tap()
        XCTAssertTrue(app.staticTexts["How old are you?"].waitForExistence(timeout: 5))
    }

    private func playOneSession() {
        app.tab("Today").tap()
        let short = app.buttons["5 minute session"]
        XCTAssertTrue(short.waitForExistence(timeout: 10))
        if !short.isHittable { scrollUntilHittable(short, in: app) }
        short.tap()
        app.buttons["Start"].tap()
        playSessionToCompletion(in: app)
    }

    private func assertNoSignInOptions() {
        for option in ["Continue with Apple", "Continue with Google", "Continue with email", "Skip for now"] {
            XCTAssertFalse(app.buttons[option].exists, "\(option) is offered")
        }
    }

    private func assertCoachIsForAdults(named name: String) {
        app.tab("Coach").tap()
        XCTAssertTrue(app.staticTexts[Self.coachTitle].waitForExistence(timeout: 10))
        for offer in ["See Premium plans", "Already on Premium? Sign in", "Sign in"] {
            XCTAssertFalse(app.buttons[offer].exists, "\(offer) is offered")
        }
        snapshot(name)
        let restore = app.buttons["Restore purchases"]
        scrollUntilHittable(restore, in: app)
        XCTAssertTrue(restore.isHittable)
    }

    private func assertNoPremiumOfferOnProgress(named name: String) {
        app.tab("Progress").tap()
        _ = app.staticTexts["Progress"].waitForExistence(timeout: 5)
        // To the end of the page: past its last card when there is a history, then a little more.
        let bests = app.staticTexts["Your bests"]
        if bests.exists { scrollUntil(bests.isHittable, in: app, maxSwipes: 150) }
        scrollUntil(false, in: app, maxSwipes: 12)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Go deeper with Premium")).firstMatch.exists)
        snapshot(name)
    }

    private func text(containing words: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
    }

    private func snapshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
