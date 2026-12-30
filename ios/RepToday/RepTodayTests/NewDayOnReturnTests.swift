import SwiftUI
import XCTest
@testable import RepToday

/// Coming back to the app on a later day shows that day, without switching tabs or relaunching. Guards the
/// bug where Today kept yesterday's Rest Day after a night in memory: such a return is neither a launch nor
/// a tab appearing again, the two moments a screen loads.
@MainActor
final class NewDayOnReturnTests: XCTestCase {

    /// The phone around a hosted screen: its clock, and whether the app is in front.
    @Observable
    final class Phone {
        var date: Date
        var phase: ScenePhase = .active

        init(date: Date) { self.date = date }
    }

    private struct OnPhone<Content: View>: View {
        let phone: Phone
        let content: Content

        var body: some View { content.environment(\.scenePhase, phone.phase) }
    }

    private let calendar = Calendar.current

    /// Held for the whole test: without it the screen has no window, and `settleUntilStill` waits for nothing.
    private var window: UIWindow?

    override func tearDown() {
        window = nil
        super.tearDown()
    }

    private func date(_ day: Int, _ hour: Int, month: Int = 11) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
    }

    /// Push, Pull and Legs on 8, 9 and 10 November, so the 11th is the Rest Day and the 12th a Push Day.
    private var completedCycle: [WorkoutLog] {
        [
            TrainingDayFixtures.trainingLog(.push, completedAt: date(8, 18)),
            TrainingDayFixtures.trainingLog(.pull, completedAt: date(9, 18)),
            TrainingDayFixtures.trainingLog(.legs, completedAt: date(10, 18)),
        ]
    }

    private func services(logs: [WorkoutLog]) async throws -> ServiceContainer {
        let services = ServiceContainer.mock()
        try await services.userService.save(TrainingDayFixtures.user())
        for log in logs { try await services.workoutLogService.save(log) }
        return services
    }

    private func host(_ content: some View, on phone: Phone, height: CGFloat = 852) async -> UIView {
        let (host, window) = await HostedSurface.host(
            OnPhone(phone: phone, content: content), size: CGSize(width: 393, height: height)
        )
        self.window = window
        return host.view
    }

    /// Leaves the app, lets the clock run to `date` and comes back, as a phone that kept it in memory does.
    private func leave(_ phone: Phone, andReturnAt date: Date) async {
        phone.phase = .background
        await HostedSurface.settleUntilStill()
        phone.date = date
        phone.phase = .inactive
        await HostedSurface.settleUntilStill()
        phone.phase = .active
        await HostedSurface.settleUntilStill(quietFor: ScreenStillness.arrival)
    }

    private func assertReads(_ label: String, in root: UIView, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertNotNil(
            AccessibilityTree.element(whereLabel: { $0.hasPrefix(label) }, in: root),
            "\(message); the screen reads \(AccessibilityTree.labels(in: root))", file: file, line: line
        )
    }

    func testTodayShowsTheNewDaysPlanWhenTheAppComesBackOnALaterDay() async throws {
        let phone = Phone(date: date(11, 21))
        let root = await host(ReadyView(services: try await services(logs: completedCycle), now: { phone.date }), on: phone)
        assertReads("Rest Day", in: root, "the evening after a Cycle is its Rest Day")

        await leave(phone, andReturnAt: date(12, 7))

        assertReads("Push Day: ", in: root, "the next morning is a Push Day")
        XCTAssertNotNil(AccessibilityTree.element(labeled: "Start", in: root), "its session is ready to start")
        XCTAssertNil(AccessibilityTree.element(labeled: "Rest Day", in: root), "yesterday's Rest Day is gone")
    }

    func testTheWelcomePageNamesTheNewDayWhenTheAppComesBackOnALaterDay() async throws {
        let phone = Phone(date: date(11, 21))
        let services = try await services(logs: completedCycle)
        let viewModel = WelcomeViewModel(
            userService: services.userService,
            workoutLogService: services.workoutLogService,
            outsideActivityService: services.outsideActivityService,
            workoutEngine: services.workoutEngine,
            now: { phone.date }
        )
        let root = await host(WelcomePageView(viewModel: viewModel, isReady: true, onContinue: {}), on: phone)
        assertReads("Today is Rest Day", in: root, "the evening after a Cycle is its Rest Day")
        assertReads("Good evening", in: root, "it is 9 in the evening")

        await leave(phone, andReturnAt: date(12, 7))

        assertReads("Today is Push Day", in: root, "the next morning is a Push Day")
        assertReads("Good morning", in: root, "it is 7 in the morning")
    }

    /// The new day here is also a new month, which the calendar has to turn to.
    func testProgressMarksTheNewDayWhenTheAppComesBackOnALaterDay() async throws {
        let phone = Phone(date: date(30, 21))
        let services = try await services(logs: completedCycle)
        let viewModel = ProgressViewModel(
            userService: services.userService,
            workoutLogService: services.workoutLogService,
            exerciseService: services.exerciseService,
            subscriptionService: services.subscriptionService,
            now: { phone.date }
        )
        let root = await host(ProgressTabView(viewModel: viewModel), on: phone, height: 4600)
        XCTAssertEqual(try markedDay(in: root), "Monday, Nov 30, 2026, today, no session")

        await leave(phone, andReturnAt: date(1, 7, month: 12))

        XCTAssertEqual(try markedDay(in: root), "Tuesday, Dec 1, 2026, today, no session")
    }

    // MARK: - What Today carries over

    /// A Today on `phone`'s clock, in the calendar the fixtures' days are counted in.
    private func today(on phone: Phone, logs: [WorkoutLog]) async throws -> ReadyViewModel {
        let services = try await services(logs: logs)
        return ReadyViewModel(
            userService: services.userService,
            sessionPolicyService: services.sessionPolicyService,
            workoutEngine: services.workoutEngine,
            workoutLogService: services.workoutLogService,
            consistencyService: ConsistencyScoreService(now: { phone.date }),
            todayChoicesStore: services.todayChoices,
            now: { phone.date }
        )
    }

    /// A length and Different workout presses are choices about one day (US-CA03: "a new day starts with
    /// none"), so they last through the day and no longer.
    func testANewDayDropsYesterdaysLengthAndDifferentWorkout() async throws {
        let phone = Phone(date: date(12, 7))
        let today = try await today(on: phone, logs: completedCycle)
        await today.load()
        XCTAssertEqual(today.selectedMinutes, 15, "the length this user usually has")
        await today.selectDuration(5)
        await today.showDifferentWorkout()
        let presses = today.variation
        XCTAssertNotEqual(presses, .none)

        phone.date = date(12, 21)
        await today.load()
        XCTAssertEqual(today.selectedMinutes, 5, "the same day keeps the length chosen for it")
        XCTAssertEqual(today.variation, presses, "and the workout asked for")

        phone.date = date(13, 7)
        await today.load()
        XCTAssertEqual(today.selectedMinutes, 15)
        XCTAssertEqual(today.workout?.requestedMinutes, 15)
        XCTAssertEqual(today.variation, .none)
    }

    /// Three sessions make the week of 8 November full. A week later the new one holds none yet, so the
    /// score is that full week alone at its lower weight: 7 of 15, as a relaunch reads it.
    func testANewWeekIsInTheScoreWithoutARelaunch() async throws {
        let phone = Phone(date: date(12, 21))
        let today = try await today(on: phone, logs: completedCycle)
        await today.load()
        XCTAssertEqual(try XCTUnwrap(today.consistency).score, 100, accuracy: 0.01)

        phone.date = date(19, 7)
        await today.load()
        XCTAssertEqual(try XCTUnwrap(today.consistency).score, 100 * 7 / 15, accuracy: 0.01)
    }

    /// The one calendar day Progress marks as today.
    private func markedDay(in root: UIView) throws -> String {
        let days = AccessibilityTree.labels(in: root).filter { $0.contains(", today") }
        XCTAssertEqual(days.count, 1, "\(days)")
        return try XCTUnwrap(days.first)
    }
}
