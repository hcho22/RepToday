import SwiftUI
import XCTest
@testable import RepToday

/// PRD M4, VT-4.7 (US-OW01, US-OW02): Today, the My workouts list and the builder at the default and the
/// largest text, on a small phone, with every control on screen at a full touch target and the pictures
/// written out.
@MainActor
final class MyWorkoutsEvidenceTests: XCTestCase {

    private static let sizes: [(name: String, type: DynamicTypeSize, size: CGSize)] = [
        ("default", .large, CGSize(width: 375, height: 812)),
        ("largest", .accessibility5, CGSize(width: 375, height: 2600)),
    ]

    private var library: [Exercise] = []

    private func catalogStep(_ id: String, sets: Int = 3) throws -> CustomWorkoutStep {
        var step = CustomWorkoutStep.new(try XCTUnwrap(library.first { $0.id == id }, id))
        step.sets = sets
        return step
    }

    override func setUp() async throws {
        library = try await MockExerciseService().exercises()
    }

    private func builtWorkout() throws -> CustomWorkout {
        var workout = CustomWorkout.blank(now: Date().addingTimeInterval(-60))
        workout.title = "Garage circuit"
        workout.acceptedAt = workout.createdAt
        workout.steps = [
            try catalogStep("push_one_arm"),
            try catalogStep("core_forearm_plank"),
            CustomWorkoutStep(id: UUID(), name: "Bear crawl", exerciseId: nil, sets: 2, reps: nil, seconds: 40, perSide: false, restSeconds: 20),
        ]
        return workout
    }

    private func coachWorkout() -> CustomWorkout {
        var workout = CustomWorkout(draft: CoachFixture.draft, messageId: "m", proposalId: "p", library: library, now: Date().addingTimeInterval(-86_400))
        workout.acceptedAt = workout.createdAt
        return workout
    }

    private func services(premium: Bool, saved workouts: [CustomWorkout], restDay: Bool = false) async throws -> ServiceContainer {
        let services = ServiceContainer.mock()
        var user = MockPersistence.sampleUser
        user.profile.injuries = []
        try await services.userService.save(user)
        for workout in workouts { try await services.customWorkoutService.save(workout) }
        if premium {
            services.premiumSessionAuthority.acceptGrant(Subscription(tier: .premium, provider: .apple, expiresAt: nil, trialEndsAt: nil))
        }
        if restDay {
            for (day, daysAgo) in [(TrainingDay.push, 3), (.pull, 2), (.legs, 1)] {
                let noon = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
                let date = Calendar.current.date(byAdding: .day, value: -daysAgo, to: noon)!
                try await services.workoutLogService.save(TrainingDayFixtures.trainingLog(day, completedAt: date))
            }
        }
        return services
    }

    private func host<V: View>(_ view: V, type: DynamicTypeSize, size: CGSize, until label: String) async throws -> (UIView, UIWindow) {
        let (host, window) = await HostedSurface.host(view.environment(\.dynamicTypeSize, type), size: size, style: .dark)
        let root = host.view!
        try await HostedSurface.settle(until: { AccessibilityTree.element(labeled: label, in: root) != nil }, timeout: 10)
        await HostedSurface.settleUntilStill(upTo: 0.5)
        return (root, window)
    }

    private func assertReachable(_ labels: [String], in root: UIView, window: UIWindow, file: StaticString = #filePath, line: UInt = #line) throws {
        for label in labels {
            let element = try XCTUnwrap(AccessibilityTree.element(labeled: label, in: root), "\(label) missing from \(AccessibilityTree.labels(in: root))", file: file, line: line)
            let frame = element.accessibilityFrame
            XCTAssertGreaterThanOrEqual(frame.minX, window.frame.minX, "\(label) runs off the leading edge", file: file, line: line)
            XCTAssertLessThanOrEqual(frame.maxX, window.frame.maxX, "\(label) runs off the trailing edge", file: file, line: line)
            XCTAssertGreaterThanOrEqual(frame.height, 43.5, "\(label) keeps its touch target", file: file, line: line)
        }
    }

    func testTodayShowsTheRowUnderStart() async throws {
        for (name, type, size) in Self.sizes {
            let (root, window) = try await host(ReadyView(services: try await services(premium: true, saved: [])), type: type, size: size, until: MyWorkoutsCopy.title)
            try assertReachable(["Start", MyWorkoutsCopy.title], in: root, window: window)
            let start = try XCTUnwrap(AccessibilityTree.element(labeled: "Start", in: root)).accessibilityFrame
            let row = try XCTUnwrap(AccessibilityTree.element(labeled: MyWorkoutsCopy.title, in: root)).accessibilityFrame
            XCTAssertGreaterThanOrEqual(row.minY, start.maxY - 0.5, "the row sits under Start")
            try EvidenceOutput.write(HostedSurface.capture(root, size: size), named: "today-\(name).png", for: EvidenceOutput.Story.myWorkouts)
        }
    }

    func testARestDayShowsTheRowToo() async throws {
        for (name, type, size) in Self.sizes {
            let (root, window) = try await host(
                ReadyView(services: try await services(premium: false, saved: [try builtWorkout()], restDay: true)),
                type: type, size: size, until: MyWorkoutsCopy.title
            )
            XCTAssertNotNil(AccessibilityTree.element(labeled: "Rest Day", in: root))
            try assertReachable([MyWorkoutsCopy.title, "Train anyway"], in: root, window: window)
            try EvidenceOutput.write(HostedSurface.capture(root, size: size), named: "rest-day-\(name).png", for: EvidenceOutput.Story.myWorkouts)
        }
    }

    func testTheListPlaysEditsDeletesAndBuilds() async throws {
        let saved = [try builtWorkout(), coachWorkout()]
        for (name, type, size) in Self.sizes {
            for premium in [true, false] {
                let services = try await services(premium: premium, saved: saved)
                let viewModel = MyWorkoutsViewModel(services: services)
                await viewModel.load()
                let (root, window) = try await host(MyWorkoutsView(viewModel: viewModel, services: services), type: type, size: size, until: MyWorkoutsCopy.build)
                try assertReachable(
                    saved.flatMap { ["Play \($0.title)", "Edit \($0.title)", "Delete \($0.title)"] } + [MyWorkoutsCopy.build],
                    in: root, window: window
                )
                let spoken = AccessibilityTree.spokenStrings(in: root).joined(separator: " ")
                XCTAssertTrue(spoken.contains("Written by the Coach"), spoken)
                XCTAssertEqual(spoken.contains("Building and editing come with Premium."), !premium, spoken)
                try EvidenceOutput.write(
                    HostedSurface.capture(root, size: size), named: "list-\(premium ? "premium" : "lapsed")-\(name).png", for: EvidenceOutput.Story.myWorkouts
                )
            }
        }
    }

    func testTheBuilderHoldsItsStepsAndControls() async throws {
        for (name, type, size) in Self.sizes {
            let (root, window) = try await host(
                CustomWorkoutEditorView(building: try builtWorkout(), isNew: false, library: library, injuries: [], trainer: .female, onSave: { _ in true }),
                type: type, size: size, until: MyWorkoutsCopy.save
            )
            try assertReachable([MyWorkoutsCopy.save, MyWorkoutsCopy.addMovement, MyWorkoutsCopy.typeMove], in: root, window: window)
            let spoken = AccessibilityTree.spokenStrings(in: root).joined(separator: " ")
            for step in ["One-Arm Push-Up", "Forearm Plank", "Bear crawl"] {
                XCTAssertTrue(spoken.contains(step), "\(step) missing from \(spoken)")
            }
            try EvidenceOutput.write(HostedSurface.capture(root, size: size), named: "builder-\(name).png", for: EvidenceOutput.Story.myWorkouts)
        }
    }
}
