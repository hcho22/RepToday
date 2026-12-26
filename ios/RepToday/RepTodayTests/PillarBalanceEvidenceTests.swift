import XCTest
import SwiftUI
import UIKit
@testable import RepToday

/// The Progress tab's "How you're balanced" card lists only the pillars a user can train today.
///
/// Primal is retired as a training family (ADR-0014), so a user whose history still holds crawl sessions
/// from before M1 must not see a "Primal" row or copy that names primal movement as something to train.
/// This hosts the production `ProgressTabView` over that kind of history, asserts the card on the live
/// accessibility tree, and captures the top of the tab to a PNG for a reviewer.
@MainActor
final class PillarBalanceEvidenceTests: XCTestCase {

    private var window: UIWindow?

    private let story = "pillar-balance"

    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 1
        return calendar
    }()

    private var asOf: Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 12))!
    }

    override func tearDown() {
        window = nil
        super.tearDown()
    }

    private func workLog(_ exerciseId: String, pillar: Pillar, pattern: MovementPattern, reps: Int, daysAgo: Int) -> WorkoutLog {
        WorkoutLog(
            id: UUID(), workoutId: UUID(),
            completedAt: calendar.date(byAdding: .day, value: -daysAgo, to: asOf)!,
            requestedMinutes: 20, durationMinutes: 20, wasReturn: false,
            shape: .singleFocus, focusPillar: .strength, perceivedDifficulty: nil,
            exercises: [
                LoggedExercise(id: UUID(), exerciseId: exerciseId, pillar: pillar, movementPattern: pattern,
                               completedSets: [CompletedSet(reps: reps, durationSeconds: nil)], skipped: false)
            ]
        )
    }

    /// Three strength sessions and one mobility session since M1, plus two crawl sessions logged before
    /// the primal pillar retired.
    private func history() -> [WorkoutLog] {
        [
            workLog("primal_bear_crawl", pillar: .primal, pattern: .locomotion, reps: 20, daysAgo: 30),
            workLog("primal_crab_walk", pillar: .primal, pattern: .locomotion, reps: 20, daysAgo: 28),
            workLog("push_standard", pillar: .strength, pattern: .push, reps: 15, daysAgo: 6),
            workLog("squat_bodyweight", pillar: .strength, pattern: .squat, reps: 20, daysAgo: 4),
            workLog("mobility_cat_cow", pillar: .mobility, pattern: .mobility, reps: 10, daysAgo: 3),
            workLog("push_standard", pillar: .strength, pattern: .push, reps: 20, daysAgo: 1),
        ]
    }

    private func labels() -> [String] {
        guard let root = window?.rootViewController?.view else { return [] }
        return AccessibilityTree.labels(in: root)
    }

    func testBalanceCardListsOnlyTrainablePillarsOverOldPrimalHistory() async throws {
        let viewModel = ProgressViewModel(
            userService: MockUserService(user: MockPersistence.sampleUser),
            workoutLogService: MockWorkoutLogService(logs: history()),
            exerciseService: try MockExerciseService(),
            subscriptionService: MockSubscriptionService(subscription: .free),
            consistencyService: ConsistencyScoreService(now: { self.asOf }, calendar: calendar),
            now: { self.asOf },
            calendar: calendar
        )
        await viewModel.load()

        let layoutSize = CGSize(width: 393, height: 4200)
        let (host, hostedWindow) = await HostedSurface.host(ProgressTabView(viewModel: viewModel), size: layoutSize)
        window = hostedWindow
        guard let root = hostedWindow.rootViewController?.view else { return XCTFail("no hosted surface") }

        // Capture the card and its neighbours before asserting, so a reviewer sees it whichever way the
        // assertions go.
        let header = try XCTUnwrap(AccessibilityTree.element(labeled: "How you're balanced", in: root))
        let cardTop = root.convert(header.accessibilityFrame, from: nil).minY
        let full = HostedSurface.capture(root, size: layoutSize)
        try EvidenceOutput.write(crop(full, fromY: cardTop - 160, height: 700), named: "01-progress-balance-card.png", for: story)

        // The card's own slice of the tree: from its header to the next card's.
        let tree = labels()
        let start = try XCTUnwrap(tree.firstIndex(of: "How you're balanced"))
        let end = try XCTUnwrap(tree.firstIndex(of: "Where you stand"))
        let card = Array(tree[start..<end])
        XCTAssertFalse(card.contains { $0.localizedCaseInsensitiveContains("primal") },
                       "the balance card must not present the retired primal pillar; card reads \(card)")
        // 3 strength + 1 mobility worked exercises since M1; the old crawls belong to no live pillar.
        XCTAssertEqual(card, [
            "How you're balanced",
            "The mix across strength and mobility.",
            "Strength, 75%",
            "Mobility, 25%",
        ])
        _ = host
    }

    /// A horizontal band of `image`, in points.
    private func crop(_ image: UIImage, fromY y: CGFloat, height: CGFloat) -> UIImage {
        let scale = image.scale
        let top = max(0, y)
        let rect = CGRect(x: 0, y: top * scale, width: image.size.width * scale,
                          height: min(height, image.size.height - top) * scale)
        guard let cg = image.cgImage?.cropping(to: rect) else { return image }
        return UIImage(cgImage: cg, scale: scale, orientation: .up)
    }
}
