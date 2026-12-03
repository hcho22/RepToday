import XCTest

/// Flows several suites walk the same way, shared so they cannot drift: scrolling a lazy list until a row
/// is reachable, playing a session to its end, moving the Rotation to a given Training Day, and getting
/// past a launch that has no profile to show.
extension XCTestCase {

    /// The first onboarding story screen's headline: what a suite waits on to know a launch opened on
    /// onboarding.
    static let onboardingFirstScreenHeadline = "Built for the time you actually have."

    /// Walks the four onboarding story screens from the first - Continue on each, "Get started" on the
    /// last - to the basics question.
    func walkOnboardingStory(in app: TestApp, file: StaticString = #filePath, line: UInt = #line) {
        for screen in 1...3 {
            let next = app.buttons["Continue"]
            XCTAssertTrue(next.waitForExistence(timeout: 15), "story screen \(screen) has no Continue", file: file, line: line)
            next.tap()
        }
        let getStarted = app.buttons["Get started"]
        XCTAssertTrue(getStarted.waitForExistence(timeout: 5), "the last story screen has no Get started", file: file, line: line)
        getStarted.tap()
    }

    /// Answers the age question on the basics step (or before signing in), which opens with no answer:
    /// the first press of plus lands on the question's start, and plus or minus walks to `age` from there.
    func chooseAge(_ age: Int = 30, in app: TestApp, file: StaticString = #filePath, line: UInt = #line) {
        let row = ageRow(in: app, file: file, line: line)
        func press(_ button: Int) {
            // The row's two 44 pt buttons end it, plus last, 8 pt apart.
            let x = row.frame.maxX - 22 - CGFloat(button) * 52
            app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: x, dy: row.frame.maxY - min(row.frame.height / 2, 34)))
                .tap()
        }
        func current() -> Int? { (row.value as? String).flatMap { Int($0.prefix { $0.isNumber }) } }
        for _ in 0..<90 where current() != age {
            press((current() ?? 0) > age ? 1 : 0)
        }
        XCTAssertEqual(current(), age, "the age row never reached \(age)", file: file, line: line)
    }

    /// The Age row, scrolled clear of the pinned buttons, which at the largest text cover the bottom of
    /// the screen.
    func ageRow(in app: TestApp, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let row = app.otherElements["Age"]
        _ = row.waitForExistence(timeout: 5)
        let screen = app.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 1)).screenPoint.y
        scrollUntil(row.exists && row.frame.maxY < screen * 0.72, in: app, from: 0.6, to: 0.4)
        XCTAssertTrue(row.exists, "no Age row", file: file, line: line)
        return row
    }

    /// Walks the onboarding flow from wherever it is to "Save your plan" on the primary button, then
    /// signs in there with an email code - the stub sign-in every XCUITest launch uses accepts the one
    /// code it advertises, and so does a Clerk development test address - which finishes onboarding
    /// (US-AU02).
    func finishOnboardingThroughSaveYourPlan(
        in app: TestApp,
        email: String = "uitest@example.com",
        code: String = "424242",
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let saveYourPlan = app.staticTexts["Save your plan"]
        for _ in 0..<16 where !saveYourPlan.exists {
            // The last story screen's primary button reads "Get started"; every other one "Continue".
            if app.buttons["Get started"].exists {
                app.buttons["Get started"].tap()
                continue
            }
            guard app.buttons["Continue"].waitForExistence(timeout: 5) else { break }
            app.buttons["Continue"].tap()
        }
        XCTAssertTrue(saveYourPlan.waitForExistence(timeout: 5), "onboarding never reached Save your plan", file: file, line: line)
        // A session left on the device (the Keychain outlives an uninstall) is offered back first.
        let differentAccount = app.buttons["Use a different account"]
        if differentAccount.waitForExistence(timeout: 2) {
            differentAccount.tap()
        }
        let continueWithEmail = app.buttons["Continue with email"]
        XCTAssertTrue(continueWithEmail.waitForExistence(timeout: 10), "Save your plan never offered email sign-in", file: file, line: line)
        continueWithEmail.tap()
        let address = app.textFields["Email address"]
        XCTAssertTrue(address.waitForExistence(timeout: 5), file: file, line: line)
        focus(address, in: app, file: file, line: line)
        address.typeText(email)
        app.buttons["Send code"].tap()
        let codeField = app.textFields["Code from your email"]
        XCTAssertTrue(codeField.waitForExistence(timeout: 20), "the code screen never appeared", file: file, line: line)
        focus(codeField, in: app, file: file, line: line)
        codeField.typeText(code)
        app.buttons["Sign in"].tap()
    }

    /// Taps a text field until it holds keyboard focus. A tap that lands while onboarding's step is still
    /// sliding in can miss, and typing into a field that never took focus fails the test, so the tap is
    /// repeated (a few times at most) until the keyboard is up.
    func focus(_ field: XCUIElement, in app: TestApp, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<4 where !app.keyboards.firstMatch.exists {
            field.tap()
            _ = app.keyboards.firstMatch.waitForExistence(timeout: 3)
        }
        XCTAssertTrue(app.keyboards.firstMatch.exists, "\(field) never took keyboard focus", file: file, line: line)
    }

    /// Drags the screen upward until `element` exists and is reachable by a finger. Lazy lists keep
    /// rows below the fold out of the tree entirely, so existence alone is not enough to wait on. The
    /// loop stops as soon as the element is reachable; the default allows for Settings at the largest
    /// accessibility text size on an iPhone SE size screen, which runs well past ten swipes.
    /// Pass `area` to drag inside one scrolling element (a sheet's form, or a scroll view that ends above
    /// a pinned bar) rather than across the whole screen.
    func scrollUntilHittable(_ element: XCUIElement, in app: TestApp, within area: XCUIElement? = nil, maxSwipes: Int = 40) {
        scrollUntil(element.exists && element.isHittable, in: app, within: area, maxSwipes: maxSwipes)
    }

    /// Drags until `reached` holds, for a target that needs more than being hittable (a row clear of a
    /// pinned bar, say). `start` and `end` are vertical offsets within the dragged area: the default
    /// drags upward like `scrollUntilHittable`, a `start` above `end` drags back down, and a shorter
    /// span keeps the drag clear of a pinned bar.
    func scrollUntil(
        _ reached: @autoclosure () -> Bool,
        in app: TestApp,
        within area: XCUIElement? = nil,
        from start: CGFloat = 0.78,
        to end: CGFloat = 0.30,
        maxSwipes: Int = 40
    ) {
        let from = CGVector(dx: 0.5, dy: start)
        let to = CGVector(dx: 0.5, dy: end)
        for _ in 0..<maxSwipes where !reached() {
            if let area {
                area.coordinate(withNormalizedOffset: from)
                    .press(forDuration: 0.05, thenDragTo: area.coordinate(withNormalizedOffset: to))
            } else {
                app.coordinate(withNormalizedOffset: from)
                    .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: to))
            }
        }
    }

    /// Plays the session on screen to its completion screen, advancing every set early (each early
    /// advance records the set as done), then closes it back to Today.
    func playSessionToCompletion(in app: TestApp, file: StaticString = #filePath, line: UInt = #line) {
        let completion = app.staticTexts["You showed up."]
        for _ in 0..<200 where !completion.exists {
            for choice in ["Got it", "Start session"] where app.buttons[choice].exists {
                app.buttons[choice].tap()
            }
            if app.buttons["Skip rest"].exists {
                app.buttons["Skip rest"].tap()
            } else if let advance = ["Done", "Complete set", "Finish exercise", "Finish session"]
                .map({ app.buttons[$0] })
                .first(where: { $0.exists && $0.isHittable }) {
                advance.tap()
            } else if app.buttons["Start hold"].exists {
                app.buttons["Start hold"].tap()
            } else {
                _ = app.buttons["Done"].waitForExistence(timeout: 1)
            }
        }
        XCTAssertTrue(completion.exists, "the session never reached its completion screen", file: file, line: line)
        for close in ["Done", "Close"] where app.buttons[close].waitForExistence(timeout: 3) {
            app.buttons[close].tap()
            break
        }
    }

    /// Plays short sessions (or trains anyway on a Rest Day) until Today names `day`, so a suite does not
    /// depend on the history an earlier suite left on the simulator. Returns whether it got there.
    @discardableResult
    func advanceToTrainingDay(_ day: String, in app: TestApp, maxSessions: Int = 4) -> Bool {
        let title = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "\(day): ")).firstMatch
        for _ in 0...maxSessions {
            if title.waitForExistence(timeout: 10) { return true }
            if app.buttons["Train anyway"].exists {
                app.buttons["Train anyway"].tap()
                continue
            }
            guard app.buttons["5 minute session"].waitForExistence(timeout: 10) else { return false }
            app.buttons["5 minute session"].tap()
            app.buttons["Start"].tap()
            playSessionToCompletion(in: app)
        }
        return title.exists
    }

    /// An onboarded launch on an install with no saved profile (a fresh simulator, or one a deletion test
    /// just emptied) opens on an empty Today. Walk onboarding with its defaults so the launch lands on a
    /// real session, as the suite expects.
    func onboardIfNoProfile(in app: TestApp) {
        guard app.staticTexts["No profile found yet."].waitForExistence(timeout: 8) else { return }
        app.terminate()
        app.launch(.optedOutWithNoProbe, onboarded: false, answersHealthPrompt: false)
        walkOnboardingStory(in: app)
        XCTAssertTrue(app.textFields.firstMatch.waitForExistence(timeout: 5))
        focus(app.textFields.firstMatch, in: app)
        app.textFields.firstMatch.typeText("Riley\n")
        chooseAge(in: app)
        // Onboarding finishes by signing in on "Save your plan" (M3); there is no last "Start moving".
        finishOnboardingThroughSaveYourPlan(in: app)
        app.answerHealthPromptIfPresented()
    }

    /// Starts from a clean slate through the product's own account deletion, so a suite never inherits a
    /// profile, history or safety flag an earlier suite left on the simulator. Ends on onboarding.
    func resetThroughAccountDeletion(in app: TestApp) {
        app.terminate()
        app.launch(.optedOutWithNoProbe)
        let profile = app.tab("Profile")
        XCTAssertTrue(profile.waitForExistence(timeout: 20), "the app never reached the main tabs")
        profile.tap()
        app.buttons["Settings"].tap()
        let delete = app.buttons["Delete Account"]
        scrollUntilHittable(delete, in: app)
        XCTAssertTrue(delete.exists && delete.isHittable, "Settings never brought Delete Account into reach")
        delete.tap()
        let confirm = app.alerts.buttons["Delete Account"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "no deletion confirmation")
        confirm.tap()
        XCTAssertTrue(app.buttons["Continue"].waitForExistence(timeout: 15), "deletion did not route to onboarding")
    }
}
