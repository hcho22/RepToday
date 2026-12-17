import XCTest

/// US-HO01: the Welcome Page on a real cold launch - shown before Today with the day and the Cycle strip,
/// passed with "Let's go", and never shown again on a resume from the background.
final class WelcomePageUITests: XCTestCase {

    override func setUp() {
        continueAfterFailure = false
    }

    func testAColdLaunchOpensOnTheWelcomePageAndAResumeDoesNot() {
        let app = TestApp(self)
        app.terminate()
        // The page names a day only once there is a plan, so a suite run first on a fresh simulator (or a
        // parallel clone) onboards before the cold launch it asserts.
        app.launch(.optedOutWithNoProbe, answersHealthPrompt: false)
        onboardIfNoProfile(in: app)
        app.terminate()
        app.launch(.optedOutWithNoProbe, answersHealthPrompt: false, passesWelcomePage: false)
        defer { app.terminate() }

        let letsGo = app.buttons["Let's go"]
        XCTAssertTrue(letsGo.waitForExistence(timeout: 20), "the Welcome Page replaces the launch spinner")
        XCTAssertTrue(
            app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Today is '")).firstMatch.exists,
            "the page names today's Training Day or Rest Day"
        )
        XCTAssertTrue(
            app.otherElements.matching(NSPredicate(format: "label BEGINSWITH 'This cycle: '")).firstMatch.exists
                || app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'This cycle: '")).firstMatch.exists,
            "the page shows the Cycle strip"
        )
        attach(XCUIScreen.main.screenshot(), named: "welcome-page.png")

        app.passWelcomePage()
        app.answerHealthPromptIfPresented()
        XCTAssertTrue(app.tabBars.buttons["Today"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.tabBars.buttons["Today"].isSelected, "Let's go opens Today")
        XCTAssertFalse(letsGo.exists)

        app.backgroundAndResume()
        XCTAssertTrue(app.tabBars.buttons["Today"].waitForExistence(timeout: 10))
        XCTAssertFalse(letsGo.waitForExistence(timeout: 3), "a resume from the background never shows the page")
    }

    /// While the page covers Today, VoiceOver and other assistive tech reach only the page, though Today is
    /// built behind it (US-HO01): not its Start, duration chips or tab bar. "Let's go" brings them back.
    func testOnlyThePageIsReachableWhileItCoversToday() {
        let app = TestApp(self)
        app.terminate()
        app.launch(.optedOutWithNoProbe, answersHealthPrompt: false)
        onboardIfNoProfile(in: app)
        app.terminate()
        app.launch(.optedOutWithNoProbe, answersHealthPrompt: false, passesWelcomePage: false)
        defer { app.terminate() }

        let letsGo = app.buttons["Let's go"]
        XCTAssertTrue(letsGo.waitForExistence(timeout: 20), "an onboarded cold launch opens on the Welcome Page")
        // "Let's go" is enabled only once Today has been built behind the page.
        let ready = expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: letsGo)
        wait(for: [ready], timeout: 20)

        assertOnlyThePageIsReachable(in: app)
        // The page stays up across a trip to the background, and Today stays out of reach behind it.
        app.backgroundAndResume()
        XCTAssertTrue(letsGo.waitForExistence(timeout: 10))
        assertOnlyThePageIsReachable(in: app)

        app.passWelcomePage()
        app.answerHealthPromptIfPresented()
        let profile = app.tab("Profile")
        XCTAssertTrue(profile.waitForExistence(timeout: 10), "Let's go brings the tab bar back")
        XCTAssertTrue(app.buttons["Log outside activity"].exists, "Let's go brings Today's controls back")
    }

    /// iPadOS draws the tabs as buttons at the top of the screen, so the list of buttons covers them there.
    private func assertOnlyThePageIsReachable(in app: TestApp, file: StaticString = #filePath, line: UInt = #line) {
        let buttons = app.buttons.allElementsBoundByIndex.map(\.label)
        XCTAssertEqual(
            buttons, ["Let's go"], "the page's own button is the only one assistive tech can reach",
            file: file, line: line
        )
        XCTAssertEqual(app.tabBars.count, 0, "the tab bar behind the page is out of reach", file: file, line: line)
    }

    private func attach(_ screenshot: XCUIScreenshot, named name: String) {
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
