import XCTest
import SwiftUI
import UIKit
@testable import RepToday

/// US-SC06 (ADR-0027): Today on two consecutive 20-minute Legs Days, rendered from the production
/// `ReadyView` over seeded histories. The first Legs Day lists the squat ladder, the
/// lunge ladder and a bridge-ladder movement; the next one, after a whole Cycle and its Rest Day, lists
/// squat, lunge and a hip-hinge-ladder movement. The app is dark only (`Theme`), so each screen renders
/// once. The PNGs land under `artifacts/reports/US-SC06/` when
/// regenerated with `REPTODAY_WRITE_EVIDENCE=1`; the rotation's rules are pinned in
/// `LegsHingeRotationTests`.
@MainActor
final class LegsHingeRotationEvidenceTests: XCTestCase {

    private let story = EvidenceOutput.Story.legsHingeRotation
    private var library: [Exercise] = []

    override func setUp() async throws {
        library = try await MockExerciseService().exercises()
    }

    /// Noon `daysAgo` days before today, on the calendar Today reads.
    private func day(_ daysAgo: Int) -> Date {
        let calendar = Calendar.current
        return calendar.date(byAdding: .day, value: -daysAgo, to: calendar.startOfDay(for: Date()))!.addingTimeInterval(12 * 3_600)
    }

    private func legs(_ ids: [(String, MovementPattern)], daysAgo: Int) -> WorkoutLog {
        TrainingDayFixtures.log(
            ids.map { TrainingDayFixtures.station($0.0, pattern: $0.1, earned: 15) }
                + [TrainingDayFixtures.station("core_forearm_plank", pattern: .core, role: .core, value: 20, earned: 20, isHold: true)],
            completedAt: day(daysAgo),
            requestedMinutes: 20
        )
    }

    /// The first Legs Day: Push two days ago and Pull yesterday, no Legs Day yet.
    private var firstLegsDay: [WorkoutLog] {
        [
            TrainingDayFixtures.trainingLog(.push, completedAt: day(2)),
            TrainingDayFixtures.trainingLog(.pull, completedAt: day(1)),
        ]
    }

    /// The next Legs Day: the first Cycle ended with squat, lunge and the bridge ladder, a session-free
    /// Rest Day followed, then Push and Pull again.
    private var secondLegsDay: [WorkoutLog] {
        [
            TrainingDayFixtures.trainingLog(.push, completedAt: day(7)),
            TrainingDayFixtures.trainingLog(.pull, completedAt: day(6)),
            legs([("squat_bodyweight", .squat), ("lunge_reverse", .squat), ("hinge_glute_bridge", .hinge)], daysAgo: 5),
            TrainingDayFixtures.trainingLog(.push, completedAt: day(2)),
            TrainingDayFixtures.trainingLog(.pull, completedAt: day(1)),
        ]
    }

    private func services(history: [WorkoutLog]) -> ServiceContainer {
        let services = ServiceContainer.mock()
        var user = MockPersistence.sampleUser
        user.profile.injuries = []
        user.profile.focusAreas = []
        user.duration = .seeded(minutes: 20)
        let saved = expectation(description: "a user on a Legs Day")
        Task {
            try await services.userService.save(user)
            for log in history { try await services.workoutLogService.save(log) }
            saved.fulfill()
        }
        wait(for: [saved], timeout: 5)
        return services
    }

    private func waitFor(_ label: String, in root: UIView, timeout: TimeInterval = 8) {
        let deadline = Date().addingTimeInterval(timeout)
        while AccessibilityTree.element(labeled: label, in: root) == nil, Date() < deadline {
            HostedSurface.pump(for: 0.1)
        }
        HostedSurface.pumpUntilStill(upTo: 0.3)
    }

    /// The ladders of the movements Today lists, read off the rows' spoken names.
    private func listedLadders(in root: UIView) -> [String] {
        let labels = AccessibilityTree.labels(in: root)
        return library.filter { exercise in
            exercise.pillar == .strength && labels.contains { $0.hasPrefix(exercise.displayName + ",") }
        }.map(\.progressionChainId)
    }

    private func render(_ history: [WorkoutLog], hinge: String, name: String) throws {
        do {
            let suffix = "dark"
            let size = CGSize(width: 393, height: 1500)
            let (host, window) = HostedSurface.host(ReadyView(services: services(history: history)), size: size)
            defer { withExtendedLifetime(window) {} }
            let root = host.view!
            waitFor("Start", in: root)
            let spoken = AccessibilityTree.spokenStrings(in: root).joined(separator: " ")
            XCTAssertTrue(spoken.contains("Legs Day"), "\(name) \(suffix): \(spoken)")
            let ladders = listedLadders(in: root)
            let legs = ladders.filter(TrainingDay.legs.ladders.contains)
            XCTAssertEqual(Set(legs), ["squat", "lunge", hinge], "\(name) \(suffix): \(ladders)")
            XCTAssertEqual(legs.count, 3, "\(name) \(suffix): \(ladders)")
            let path = try EvidenceOutput.write(HostedSurface.capture(root, size: size), named: "\(name)-\(suffix).png", for: story)
            print("LEGS HINGE EVIDENCE: \(name)-\(suffix).png -> \(path)")
        }
    }

    func testTheFirstLegsDayListsSquatLungeAndTheBridgeLadder() throws {
        try render(firstLegsDay, hinge: "hinge_bridge", name: "today-legs-day-1-bridge")
    }

    func testTheNextLegsDayListsSquatLungeAndTheHipHingeLadder() throws {
        try render(secondLegsDay, hinge: "hinge_hip", name: "today-legs-day-2-hip-hinge")
    }
}
