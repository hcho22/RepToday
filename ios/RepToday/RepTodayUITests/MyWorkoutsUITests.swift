import XCTest

/// PRD M4, VT-4.1 (US-OW01 to US-OW03) on a real touch path, run on demand like the other XCUITests: a
/// Premium member builds a three-step workout (one step typed), saves it, finds it after a relaunch and
/// plays it to the end from Today. Then, with Premium gone, it still plays while Build opens the Premium
/// screen, and deleting it clears the row.
final class MyWorkoutsUITests: XCTestCase {

    private var app: TestApp!

    override func setUp() {
        continueAfterFailure = false
        app = TestApp(self)
    }

    func testBuildSaveRelaunchReplayAndLapse() {
        resetThroughAccountDeletion(in: app)
        defer { app.terminate() }
        walkOnboardingStory(in: app)
        let name = app.textFields.firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        focus(name, in: app)
        name.typeText("Riley\n")
        chooseAge(in: app)
        finishOnboardingThroughSaveYourPlan(in: app)
        app.answerHealthPromptIfPresented()
        XCTAssertTrue(app.buttons["Start"].waitForExistence(timeout: 20))
        XCTAssertFalse(app.buttons["My workouts"].waitForExistence(timeout: 3), "a free user with none sees Today unchanged")
        attach("01-today-free")

        relaunch(premium: true)
        attach("02-today-premium")
        openList()
        attach("03-list-empty")
        app.buttons["Build a workout"].tap()
        XCTAssertTrue(app.navigationBars["New workout"].waitForExistence(timeout: 5))
        let title = app.textFields["Name"]
        focus(title, in: app)
        title.typeText("Garage circuit\n")
        add("Standard Push-Up", searching: "standard push")
        add("Forearm Plank", searching: "forearm")
        app.buttons["Type a move"].tap()
        XCTAssertTrue(app.navigationBars["Type a move"].waitForExistence(timeout: 5))
        let move = app.textFields.matching(NSPredicate(format: "placeholderValue == 'Bear crawl'")).firstMatch
        focus(move, in: app)
        move.typeText("Crab walk\n")
        attach("04-type-a-move")
        app.navigationBars["Type a move"].buttons["Add"].tap()
        XCTAssertTrue(step("Crab walk").waitForExistence(timeout: 5))
        attach("05-builder")
        app.buttons["Save workout"].tap()
        XCTAssertTrue(app.buttons["Play Garage circuit"].waitForExistence(timeout: 10))
        attach("06-list")

        relaunch(premium: true)
        openList()
        XCTAssertTrue(app.buttons["Play Garage circuit"].waitForExistence(timeout: 10), "it is still there after a relaunch")
        app.buttons["Edit Garage circuit"].tap()
        for name in ["Standard Push-Up", "Forearm Plank", "Crab walk"] {
            XCTAssertTrue(step(name).waitForExistence(timeout: 5), "\(name) was lost")
        }
        app.navigationBars["Edit workout"].buttons["Cancel"].tap()
        app.buttons["Play Garage circuit"].tap()
        attach("07-player")
        playSessionToCompletion(in: app)
        XCTAssertTrue(app.navigationBars["My workouts"].waitForExistence(timeout: 10))
        app.navigationBars["My workouts"].buttons["Close"].tap()

        // One Outside Activity on Today, and no session: Progress is still the page of someone who has
        // not finished one.
        XCTAssertTrue(app.buttons["Play Garage circuit"].waitForNonExistence(timeout: 5))
        let activity = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Garage circuit'"))
        // From above the pinned bar, which My workouts makes taller under Start. "Log outside activity" ends
        // the card, so every row it holds is on screen.
        let log = app.buttons["Log outside activity"]
        scrollUntil(log.exists && log.isHittable, in: app, from: 0.65, to: 0.35)
        // XCUITest reports a row's button twice, one inside the other, so rows are told apart by place.
        let rows = Set(activity.allElementsBoundByIndex.map { Int($0.frame.midY) })
        XCTAssertEqual(rows.count, 1, "one Outside Activity, not rows at \(rows)")
        attach("08-today-after-replay")
        app.tab("Progress").tap()
        XCTAssertTrue(app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH 'Your history starts with your first session.'")).firstMatch.waitForExistence(timeout: 10), "a session log appeared")
        attach("09-progress-after-replay")

        relaunch(premium: false)
        openList()
        XCTAssertTrue(app.buttons["Play Garage circuit"].waitForExistence(timeout: 10), "a lapsed member keeps it")
        attach("10-list-lapsed")
        app.buttons["Build a workout"].tap()
        XCTAssertTrue(app.buttons["Restore purchases"].waitForExistence(timeout: 10), "Build opens the Premium screen")
        attach("11-premium-screen")
        app.buttons["Close"].firstMatch.tap()

        let delete = app.buttons["Delete Garage circuit"]
        XCTAssertTrue(delete.waitForExistence(timeout: 10))
        delete.tap()
        app.buttons["Delete workout"].firstMatch.tap()
        XCTAssertTrue(delete.waitForNonExistence(timeout: 5), "a lapsed member can delete it")
        app.navigationBars["My workouts"].buttons["Close"].tap()
        XCTAssertTrue(app.buttons["My workouts"].waitForNonExistence(timeout: 5), "with none saved and no Premium, Today is unchanged again")
    }

    // MARK: Helpers

    private func relaunch(premium: Bool) {
        app.terminate()
        app.launch(.optedOutWithNoProbe, subscription: premium ? "premium" : nil)
        XCTAssertTrue(app.buttons["Start"].waitForExistence(timeout: 20), "Today never offered a session")
    }

    private func openList() {
        let row = app.buttons["My workouts"]
        XCTAssertTrue(row.waitForExistence(timeout: 10), "Today shows no My workouts row")
        row.tap()
        XCTAssertTrue(app.navigationBars["My workouts"].waitForExistence(timeout: 5))
    }

    private func add(_ movement: String, searching query: String) {
        app.buttons["Add a movement"].tap()
        let bar = app.navigationBars["Add a movement"]
        XCTAssertTrue(bar.waitForExistence(timeout: 5))
        let search = app.descendants(matching: .searchField).firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        focus(search, in: app)
        search.typeText(query)
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", movement)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), "\(movement) is not offered")
        row.tap()
        XCTAssertTrue(bar.waitForNonExistence(timeout: 5))
        XCTAssertTrue(step(movement).waitForExistence(timeout: 5))
    }

    private func step(_ name: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
    }

    private func attach(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
