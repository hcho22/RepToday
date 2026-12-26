import SwiftUI
import UIKit
import XCTest
@testable import RepToday

/// The Coach tab's message box, typed into on the production `CoachTabView`.
@MainActor
final class CoachComposerTests: XCTestCase {

    private var windows: [UIWindow] = []

    override func tearDown() {
        windows = []
        super.tearDown()
    }

    /// The bug: every key redrew the whole conversation, so typing got slower as the conversation grew.
    /// A workout card still waiting for an answer shows it, because a redraw replaces the layers of its rows.
    func testTypingLeavesTheConversationAsItWasDrawn() async throws {
        let fixture = CoachFixture(coach: MockCoachService(now: { CoachFixture.now }) { _ in
            ("Here's a short workout.", [CoachFixture.proposal(.customWorkout(CoachFixture.draft))])
        })
        await fixture.viewModel.load()
        fixture.viewModel.draft = "Write me a workout"
        await fixture.viewModel.send()
        let root = await host(fixture)
        XCTAssertTrue(
            AccessibilityTree.labels(in: root).contains { $0.contains("Standard Push-Up, 3 sets of 10 reps") },
            "the workout card is not on screen: \(AccessibilityTree.labels(in: root))"
        )
        let conversation = try XCTUnwrap(
            views(UIScrollView.self, in: root).filter { !($0 is UITextView) }.max { $0.contentSize.height < $1.contentSize.height }
        )
        let field = try messageField(in: root)
        // Kept, not only identified: a layer made later could otherwise reuse the address of a freed one.
        let drawn = layers(in: conversation.layer)

        for key in "knees" {
            field.insertText(String(key))
            await HostedSurface.settleUntilStill()
        }

        XCTAssertEqual(fixture.viewModel.draft, "knees")
        let stillThere = Set(layers(in: conversation.layer).map(ObjectIdentifier.init))
        XCTAssertEqual(drawn.filter { !stillThere.contains(ObjectIdentifier($0)) }.count, 0, "of \(drawn.count) layers were replaced")
    }

    /// US-CA06 and ADR-0017: what is typed can be sent once, sending puts the keyboard away and shows that the
    /// Coach is thinking, and a message the Coach refuses comes back to the box to be changed.
    func testTheMessageBoxFollowsTheDraftThroughATurn() async throws {
        let coach = HeldCoach()
        let fixture = CoachFixture(service: coach)
        await fixture.viewModel.load()
        let root = await host(fixture)
        let field = try messageField(in: root)
        XCTAssertFalse(try canPressSend(in: root), "Send is on with nothing to send")

        XCTAssertTrue(field.becomeFirstResponder())
        field.insertText("My knees are fine")
        await HostedSurface.settleUntilStill()
        XCTAssertEqual(fixture.viewModel.draft, "My knees are fine")
        XCTAssertTrue(try canPressSend(in: root))

        XCTAssertTrue(try send(in: root).accessibilityActivate())
        await coach.waitUntilAsked()
        try await HostedSurface.settle(until: { !field.isFirstResponder && field.text.isEmpty })
        XCTAssertNotNil(AccessibilityTree.element(labeled: "Coach is thinking", in: root))
        XCTAssertNotNil(AccessibilityTree.element(labeled: "You said: My knees are fine", in: root))
        XCTAssertFalse(try canPressSend(in: root))

        await coach.answer(.success("Good to hear."))
        try await HostedSurface.settle(until: { !fixture.viewModel.isSending })
        await HostedSurface.settleUntilStill()
        XCTAssertNotNil(AccessibilityTree.element(labeled: "Coach said: Good to hear.", in: root))
        XCTAssertNil(AccessibilityTree.element(labeled: "Coach is thinking", in: root))

        try messageField(in: root).insertText("Far too long")
        await HostedSurface.settleUntilStill()
        XCTAssertTrue(try send(in: root).accessibilityActivate())
        await coach.waitUntilAsked()
        try await HostedSurface.settle(until: { field.text.isEmpty })
        await coach.answer(.failure(.invalidMessage))
        try await HostedSurface.settle(until: { !fixture.viewModel.isSending })
        await HostedSurface.settleUntilStill()
        XCTAssertEqual(try messageField(in: root).text, "Far too long")
        XCTAssertTrue(try canPressSend(in: root))

        fixture.viewModel.draft = ""
        await HostedSurface.settleUntilStill()
        XCTAssertEqual(try messageField(in: root).text, "")
        XCTAssertFalse(try canPressSend(in: root))
        let asked = await coach.asked
        XCTAssertEqual(asked, ["My knees are fine", "Far too long"])
    }

    // MARK: - Reading the screen

    private func host(_ fixture: CoachFixture) async -> UIView {
        let (host, window) = await HostedSurface.host(
            CoachTabView(viewModel: fixture.viewModel).environment(\.services, ServiceContainer.mock()),
            size: CGSize(width: 393, height: 1400)
        )
        windows.append(window)
        return host.view
    }

    private func messageField(in root: UIView) throws -> UITextView {
        try XCTUnwrap(views(UITextView.self, in: root).first, "the message field is not on screen")
    }

    private func send(in root: UIView) throws -> NSObject {
        try XCTUnwrap(AccessibilityTree.element(labeled: "Send", in: root))
    }

    private func canPressSend(in root: UIView) throws -> Bool {
        try !send(in: root).accessibilityTraits.contains(.notEnabled)
    }

    private func views<V: UIView>(_ type: V.Type, in root: UIView) -> [V] {
        ((root as? V).map { [$0] } ?? []) + root.subviews.flatMap { views(type, in: $0) }
    }

    private func layers(in root: CALayer) -> [CALayer] {
        [root] + (root.sublayers ?? []).flatMap(layers)
    }
}

/// A Coach that answers a turn only when the test says so, so the screen can be read while it is thinking.
private actor HeldCoach: CoachServiceProtocol {
    private(set) var asked: [String] = []
    private var turn: CheckedContinuation<Result<String, CoachServiceError>, Never>?
    private var turnArrived: CheckedContinuation<Void, Never>?

    func waitUntilAsked() async {
        if turn != nil { return }
        await withCheckedContinuation { turnArrived = $0 }
    }

    func answer(_ result: Result<String, CoachServiceError>) {
        turn?.resume(returning: result)
        turn = nil
    }

    func history() async throws -> [CoachMessage] { [] }

    func send(clientMessageId: UUID, message: String, today: CoachTodaySnapshot?) async throws -> CoachTurn {
        asked.append(message)
        let result = await withCheckedContinuation { continuation in
            turn = continuation
            turnArrived?.resume()
            turnArrived = nil
        }
        let id = clientMessageId.uuidString
        return CoachTurn(
            user: CoachMessage(id: id, role: .user, text: message, createdAt: CoachFixture.now, proposals: []),
            coach: CoachMessage(id: "\(id)-reply", role: .coach, text: try result.get(), createdAt: CoachFixture.now, proposals: [])
        )
    }

    func recordOutcome(messageId: String, proposalId: String, status: CoachProposal.Status) async throws {}
}
