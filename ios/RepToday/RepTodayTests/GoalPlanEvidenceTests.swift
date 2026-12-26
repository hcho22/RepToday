import SwiftUI
import XCTest
@testable import RepToday

/// The Goal Plan on the production Progress tab (M5): VT-5.5, what a free, a Premium and a lapsed user see
/// with and without history, and VT-5.7, the plan and the picker at the default and the largest text size
/// and the order VoiceOver reads them in.
@MainActor
final class GoalPlanEvidenceTests: XCTestCase {
    private let calendar = GoalPlanFixtures.calendar
    private let asOf = GoalPlanFixtures.asOf
    private let width: CGFloat = 393
    private let upsell = "Go deeper with Premium"
    private var window: UIWindow?

    override func tearDown() {
        window = nil
        super.tearDown()
    }

    private func model(
        premium: Bool, goal: String? = nil, logs: [WorkoutLog] = GoalPlanFixtures.climber(), user: User = GoalPlanFixtures.user()
    ) async throws -> ProgressViewModel {
        var user = user
        user.profile.goalExerciseId = goal
        let asOf = asOf
        let model = ProgressViewModel(
            userService: MockUserService(user: user),
            workoutLogService: MockWorkoutLogService(logs: logs),
            exerciseService: try MockExerciseService(),
            subscriptionService: MockSubscriptionService(
                subscription: Subscription(tier: premium ? .premium : .free, provider: .apple, expiresAt: nil, trialEndsAt: nil)
            ),
            consistencyService: ConsistencyScoreService(now: { asOf }, calendar: calendar),
            now: { asOf },
            calendar: calendar
        )
        await model.load()
        return model
    }

    /// Hosts the tab and returns its labels once its own load has finished.
    @discardableResult
    private func show(_ model: ProgressViewModel, height: CGFloat = 5200, textSize: DynamicTypeSize = .large) async throws -> [String] {
        try await show(ProgressTabView(viewModel: model), height: height, textSize: textSize)
    }

    @discardableResult
    private func show(_ view: some View, height: CGFloat, textSize: DynamicTypeSize) async throws -> [String] {
        let (host, window) = await HostedSurface.host(view.environment(\.dynamicTypeSize, textSize), size: CGSize(width: width, height: height))
        self.window = window
        try await HostedSurface.settle(until: { AccessibilityTree.labels(in: host.view).count > 2 }, timeout: 10)
        return AccessibilityTree.labels(in: host.view)
    }

    /// Captures the hosted surface down to just under `label`.
    private func capture(through label: String, named name: String) throws {
        let root = try XCTUnwrap(window?.rootViewController?.view)
        let last = try XCTUnwrap(AccessibilityTree.element(labeled: label, in: root), "no \(label) to crop to")
        let size = CGSize(width: width, height: min(last.accessibilityFrame.maxY + 40, root.bounds.height))
        try EvidenceOutput.write(HostedSurface.capture(root, size: size), named: name, for: EvidenceOutput.Story.goalPlans)
    }

    private func assertOrder(_ expected: [String], in labels: [String], file: StaticString = #filePath, line: UInt = #line) {
        var rest = labels[...]
        for item in expected {
            guard let index = rest.firstIndex(of: item) else {
                return XCTFail("\"\(item)\" is missing, or not read after the ones before it: \(labels)", file: file, line: line)
            }
            rest = rest[rest.index(after: index)...]
        }
    }

    // MARK: - VT-5.5

    func testAFreeUserSeesTheUpsellWithAndWithoutHistory() async throws {
        for (name, logs) in [("free-history", GoalPlanFixtures.climber()), ("free-empty", [])] {
            let labels = try await show(try await model(premium: false, logs: logs), height: logs.isEmpty ? 852 : 5200)
            XCTAssertTrue(labels.contains { $0.hasPrefix(upsell) && $0.contains("plan to one goal move") }, "\(name): \(labels)")
            XCTAssertFalse(labels.contains("Pick a goal"), name)
            if logs.isEmpty {
                try capture(through: try XCTUnwrap(labels.first { $0.hasPrefix(upsell) }), named: "\(name).png")
            }
        }
    }

    func testAPremiumUserPicksAGoalWithAndWithoutHistory() async throws {
        for (name, logs) in [("premium-history", GoalPlanFixtures.climber()), ("premium-empty", [])] {
            let model = try await model(premium: true, logs: logs)
            let labels = try await show(model, height: 5200)
            XCTAssertTrue(labels.contains("Pick a goal"), "\(name): \(labels)")
            XCTAssertFalse(labels.contains { $0.hasPrefix(upsell) }, name)
            try capture(through: "Pick a goal", named: "\(name)-invitation.png")

            let saved = await model.saveGoal("push_one_arm")
            XCTAssertTrue(saved)
            let withGoal = try await show(model)
            XCTAssertTrue(withGoal.contains("Your goal: One-Arm Push-Up"), "\(name): \(withGoal)")
            XCTAssertTrue(withGoal.contains("Change goal"), name)
        }
    }

    func testALapsedUsersPlanIsHiddenAndReturnsWithPremium() async throws {
        for logs in [GoalPlanFixtures.climber(), []] {
            let lapsed = try await model(premium: false, goal: "push_one_arm", logs: logs)
            let hidden = try await show(lapsed)
            XCTAssertFalse(hidden.contains { $0.hasPrefix("Your goal") || $0 == "Change goal" }, "\(hidden)")
            XCTAssertTrue(hidden.contains { $0.hasPrefix(upsell) })
            let refused = await lapsed.saveGoal("squat_pistol")
            XCTAssertFalse(refused, "no goal is written without Premium")

            let renewed = try await show(try await model(premium: true, goal: "push_one_arm", logs: logs))
            XCTAssertTrue(renewed.contains("Your goal: One-Arm Push-Up"), "\(renewed)")
        }
    }

    // MARK: - US-GP04

    func testAReachedGoalSaysSoAndOffersTheNext() async throws {
        let done = GoalPlanFixtures.climber() + [GoalPlanFixtures.worked("push_one_leg", .push, at: 15, daysAgo: 0)]
        let model = try await model(premium: true, goal: "push_one_leg", logs: done)
        let labels = try await show(model)
        assertOrder(["Pick your next goal", "Done for now"], in: labels)
        XCTAssertTrue(labels.contains { $0.hasPrefix("You reached One-Legged Push-Up") && $0.contains("November 10, 2026") }, "\(labels)")
        try capture(through: "Done for now", named: "reached.png")

        let root = try XCTUnwrap(window?.rootViewController?.view)
        let doneForNow = try XCTUnwrap(AccessibilityTree.element(labeled: "Done for now", in: root))
        XCTAssertTrue(doneForNow.accessibilityActivate())
        try await HostedSurface.settle(until: { model.goalPlan == nil }, timeout: 5)
        let after = try await show(model)
        XCTAssertFalse(after.contains { $0.hasPrefix("You reached") }, "it says so once")
        XCTAssertTrue(after.contains("Pick a goal"))
    }

    /// ADR-0033 and the captain's answer: Core comes only in sessions of 15 minutes or longer, and Progress
    /// says so - on the Core row and, for someone on shorter sessions lately, in place of the goal's date.
    /// A beginner's three 10-minute Push Days, the last three days ago.
    private static let tenMinuteSessions = [9, 6, 3].map { daysAgo in
        TrainingDayFixtures.log(
            [TrainingDayFixtures.station("push_standard", pattern: .push, value: 15, earned: 15)],
            completedAt: TrainingDayFixtures.date(daysAgo: daysAgo),
            requestedMinutes: 10
        )
    }

    func testSomeoneOnShortSessionsIsToldCoreNeedsALongerOne() async throws {
        let model = try await model(
            premium: true, goal: "push_one_arm", logs: Self.tenMinuteSessions, user: GoalPlanFixtures.user(level: .beginner)
        )
        let labels = try await show(model)
        XCTAssertTrue(labels.contains { $0.contains("This goal needs core work, which comes in sessions of 15 minutes or longer") }, "\(labels)")
        XCTAssertFalse(labels.contains { $0.hasPrefix("Estimated date") })
        let coreRow = try XCTUnwrap(labels.first { $0.hasPrefix("Core, ") }, "\(labels)")
        XCTAssertTrue(coreRow.hasSuffix("Core needs a session of 15 minutes or longer."), coreRow)
        try capture(through: coreRow, named: "core-needs-fifteen-minutes.png")
    }

    /// Intent (a bug fixed): with a goal set, the goal plan card and the climb card below it read one session
    /// consistency number, the one the header reads when no Outside Activity is logged. These three sessions
    /// score between 46.5 and 47, where the goal card used to truncate to 46 beside the climb card's 47.
    func testTheGoalCardAndTheClimbCardReadOneSessionConsistencyNumber() async throws {
        let model = try await model(
            premium: true, goal: "push_one_arm", logs: Self.tenMinuteSessions, user: GoalPlanFixtures.user(level: .beginner)
        )
        let score = try XCTUnwrap(model.phaseProgress).currentScore
        XCTAssertTrue((46.5..<47).contains(score), "the fixture must score where truncating and rounding disagree, not \(score)")

        let labels = try await show(model)
        XCTAssertTrue(labels.contains { $0.contains("Consistency 47.") }, "the header reads 47: \(labels)")
        let goalStep = try XCTUnwrap(labels.first { $0.hasPrefix("Earn the Strength Phase") }, "\(labels)")
        XCTAssertTrue(goalStep.contains("Session consistency: 47, building toward 80+."), goalStep)
        let climb = try XCTUnwrap(labels.first { $0.hasPrefix("Steady practice, ") }, "\(labels)")
        XCTAssertTrue(climb.contains("Session consistency 47, building toward 80+."), climb)
    }

    func testAGoalAnInjuryLeavesOutIsShownPausedWithTheReason() async throws {
        let labels = try await show(try await model(premium: true, goal: "push_one_arm", user: GoalPlanFixtures.user(injuries: ["shoulders"])))
        XCTAssertTrue(labels.contains { $0.hasPrefix("Paused while you have Shoulders flagged") }, "\(labels)")
        XCTAssertTrue(labels.contains("Your goal: One-Arm Push-Up"))
        XCTAssertFalse(labels.contains { $0.hasPrefix("Estimated date") })
        try capture(through: "Change goal", named: "paused.png")
    }

    // MARK: - VT-5.7

    private static let planOrder = [
        "Your goal: One-Arm Push-Up",
        "Estimated date, Around May 11, 2027, An estimate from how often you train this ladder. It moves as you do.",
        "One-Legged Push-Up, You're here.",
        "Diamond Push-Up, Next checkpoint.",
        "Spider Push-Up, Coming up.",
        "Earn the Strength Phase. Steady practice: 6 of 8 weeks. Foundations to clear: Legs, squat side.",
        "Archer Push-Up, Opens with the Strength Phase.",
        "One-Arm Push-Up, Your goal - opens with the Strength Phase.",
        "Your daily sessions stay the same with or without a goal.",
        "Change goal",
    ]

    func testThePlanAtTheDefaultAndLargestTextSizesAndInVoiceOverOrder() async throws {
        let model = try await model(premium: true, goal: "push_one_arm")
        let labels = try await show(model)
        try capture(through: "Change goal", named: "plan-default.png")
        assertOrder(Self.planOrder, in: labels)

        let largest = try await show(model, height: 5200, textSize: .accessibility5)
        try capture(through: "Change goal", named: "plan-largest-text.png")
        assertOrder(Self.planOrder, in: largest)
    }

    func testThePickerAtTheDefaultAndLargestTextSizesAndInVoiceOverOrder() async throws {
        let model = try await model(premium: true, goal: "push_one_arm")
        let order = ["TOP MOVES", "One-Arm Push-Up", "Single-Arm Supine Floor Row", "Pistol Squat", "Long-Lever Single-Leg Bridge", "L-Sit",
                     "PUSH", "One-Legged Push-Up", "PULL", "LEGS", "CORE", "Remove goal"]
        for (name, textSize, height) in [("picker-default", DynamicTypeSize.large, CGFloat(3600)), ("picker-largest-text", .accessibility5, 8200)] {
            let labels = try await show(
                GoalPickerView(choices: model.goalChoices, currentGoalId: "push_one_arm", save: { _ in true }),
                height: height, textSize: textSize
            )
            assertOrder(order, in: labels)
            try capture(through: "Remove goal", named: "\(name).png")
        }
        let root = try XCTUnwrap(window?.rootViewController?.view)
        let goal = try XCTUnwrap(AccessibilityTree.element(labeled: "One-Arm Push-Up", in: root))
        XCTAssertTrue(goal.accessibilityTraits.contains([.button, .selected]))
        XCTAssertEqual(goal.accessibilityValue, "Push, Needs the Strength Phase")
    }
}
