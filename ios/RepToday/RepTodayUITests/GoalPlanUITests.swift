import XCTest

/// The Goal Plan (M5) through the running app, VT-5.5: a free, a Premium and a lapsed user on Progress, on a
/// new account with no session yet, with the goal stored by the app and Today the same for all three.
final class GoalPlanUITests: XCTestCase {

    func testAGoalIsPickedKeptHiddenWithoutPremiumAndNeverChangesToday() throws {
        continueAfterFailure = false
        let app = TestApp(self)
        resetThroughAccountDeletion(in: app)
        walkOnboardingStory(in: app)
        XCTAssertTrue(app.textFields.firstMatch.waitForExistence(timeout: 5))
        focus(app.textFields.firstMatch, in: app)
        app.textFields.firstMatch.typeText("Riley\n")
        chooseAge(in: app)
        finishOnboardingThroughSaveYourPlan(in: app)
        app.answerHealthPromptIfPresented()

        // Free: the Upsell, and no goal.
        relaunch(app, subscription: "free")
        let today = session(in: app)
        XCTAssertFalse(today.isEmpty, "Today never showed a session")
        app.tab("Progress").tap()
        let upsell = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Go deeper with Premium")).firstMatch
        XCTAssertTrue(upsell.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Pick a goal"].exists)
        attachScreenshot(named: "01-free")

        // Premium: pick, from a list that opens on the top moves.
        relaunch(app, subscription: "premium")
        app.tab("Progress").tap()
        let pick = app.buttons["Pick a goal"]
        XCTAssertTrue(pick.waitForExistence(timeout: 10))
        XCTAssertFalse(upsell.exists)
        attachScreenshot(named: "02-premium-invitation")
        pick.tap()
        let oneArm = app.buttons["One-Arm Push-Up"]
        XCTAssertTrue(oneArm.waitForExistence(timeout: 10))
        attachScreenshot(named: "03-picker")
        oneArm.tap()
        let plan = app.descendants(matching: .any)["Your goal: One-Arm Push-Up"].firstMatch
        XCTAssertTrue(plan.waitForExistence(timeout: 10), "the plan never replaced the invitation")
        attachScreenshot(named: "04-plan")
        app.tab("Today").tap()
        XCTAssertEqual(session(in: app), today, "a goal changes nothing about the session")

        // Lapsed: hidden, and Today as before.
        relaunch(app, subscription: "free")
        XCTAssertEqual(session(in: app), today)
        app.tab("Progress").tap()
        XCTAssertTrue(upsell.waitForExistence(timeout: 10))
        XCTAssertFalse(plan.exists)
        attachScreenshot(named: "05-lapsed")

        // Renewed: back, still the same goal; then changed and removed.
        relaunch(app, subscription: "premium")
        XCTAssertEqual(session(in: app), today)
        app.tab("Progress").tap()
        XCTAssertTrue(plan.waitForExistence(timeout: 10), "the goal was not kept")
        let change = app.buttons["Change goal"]
        scrollUntilHittable(change, in: app)
        change.tap()
        let pistol = app.buttons["Pistol Squat"]
        XCTAssertTrue(pistol.waitForExistence(timeout: 10))
        pistol.tap()
        XCTAssertTrue(app.descendants(matching: .any)["Your goal: Pistol Squat"].firstMatch.waitForExistence(timeout: 10))
        scrollUntilHittable(change, in: app)
        change.tap()
        let remove = app.buttons["Remove goal"]
        XCTAssertTrue(pistol.waitForExistence(timeout: 10))
        scrollUntilHittable(remove, in: app)
        remove.tap()
        XCTAssertTrue(pick.waitForExistence(timeout: 10), "removing the goal never brought the invitation back")
    }

    private func relaunch(_ app: TestApp, subscription: String) {
        app.terminate()
        app.launch(.optedOutWithNoProbe, answersHealthPrompt: false, subscription: subscription)
        XCTAssertTrue(app.tab("Today").waitForExistence(timeout: 20))
    }

    /// Today's plan as its rows read: every movement with its sets and reps.
    private func session(in app: TestApp) -> [String] {
        XCTAssertTrue(app.buttons["Start"].waitForExistence(timeout: 20))
        return app.descendants(matching: .any)
            .matching(NSPredicate(format: "label MATCHES %@", ".+, [0-9]+ sets? of .+"))
            .allElementsBoundByIndex.map(\.label)
    }

    private func attachScreenshot(named name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
