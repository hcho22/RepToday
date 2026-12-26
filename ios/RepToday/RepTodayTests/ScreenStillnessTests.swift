import Combine
import XCTest
import SwiftUI
import UIKit
@testable import RepToday

/// `HostedSurface` hands a screen back as soon as it is still rather than after a fixed wait, and never
/// sooner: a test reads the same finished screen it read when every wait ran its full time.
///
/// The fixed waits were about half of the half hour the whole suite took, so each case here is a way a
/// screen can look finished before it is, or look unfinished when it is done.
@MainActor
final class ScreenStillnessTests: XCTestCase {

    private static let size = CGSize(width: 393, height: 400)

    /// A screen at rest is reported still. `false` would mean every wait still runs to its ceiling.
    func testAScreenAtRestIsStill() {
        let (_, window) = HostedSurface.host(Text("Push Day"), size: Self.size)
        XCTAssertTrue(HostedSurface.pumpUntilStill(upTo: 5, quietFor: ScreenStillness.arrival, in: window))
    }

    /// Content a screen loads without a spinner lands after its first draw, and is waited for.
    func testAScreenThatLoadsWithoutASpinnerIsReadAfterItLoads() async {
        let (host, window) = await HostedSurface.host(LoadsLate(), size: Self.size)
        defer { withExtendedLifetime(window) {} }
        XCTAssertEqual(AccessibilityTree.labels(in: host.view), ["Push Day"])
    }

    /// A spinner means the screen is not ready. It shows a new picture only ten times a second, so two looks
    /// in a row can find the same one, and it is still not at rest.
    func testASpinnerIsNeverStill() {
        let (_, window) = HostedSurface.host(ProgressView(), size: Self.size, settleFor: 0.5)
        XCTAssertFalse(HostedSurface.pumpUntilStill(upTo: 1, quietFor: ScreenStillness.look, in: window))
    }

    /// The workout timer changes every second and its bar moves in between, on every player screen. It does
    /// not hold the screen up, even for longer than a second, but something else still moving beside it does.
    func testARunningWorkoutTimerDoesNotHoldItsScreenUp() {
        let (_, still) = HostedSurface.host(RunningTimer(isLoading: false), size: Self.size)
        XCTAssertTrue(HostedSurface.pumpUntilStill(upTo: 10, quietFor: 1.2, in: still))

        let (_, loading) = HostedSurface.host(RunningTimer(isLoading: true), size: Self.size, settleFor: 0.5)
        XCTAssertFalse(HostedSurface.pumpUntilStill(upTo: 1, in: loading))
    }

    /// On iOS 26 a button in a navigation bar is drawn as glass, whose parts are held together by animations
    /// that never end. My workouts, the injury flags and every other screen with a Cancel button has one.
    func testAGlassButtonDoesNotHoldItsScreenUp() {
        let screen = NavigationStack { Text("Push Day").toolbar { Button("Cancel") {} } }
        let (_, window) = HostedSurface.host(screen, size: Self.size)
        XCTAssertTrue(HostedSurface.pumpUntilStill(upTo: 2, in: window))
    }

    /// A screen caught in a transition is captured once it has arrived: the picture taken then is the one
    /// a second longer gives.
    func testATransitionIsWaitedOut() throws {
        let position = Position()
        let (host, window) = HostedSurface.host(Moves(position: position), size: Self.size)
        let before = HostedSurface.capture(host.view, size: Self.size, afterScreenUpdates: true).pngData()

        position.isAtEnd = true
        XCTAssertTrue(HostedSurface.pumpUntilStill(upTo: 5, in: window))
        let whenStill = HostedSurface.capture(host.view, size: Self.size, afterScreenUpdates: true).pngData()
        HostedSurface.pump(for: 1)
        let later = HostedSurface.capture(host.view, size: Self.size, afterScreenUpdates: true).pngData()

        XCTAssertNotEqual(before, whenStill, "the move never showed")
        XCTAssertEqual(whenStill, later, "the screen was handed back while it was still moving")
    }

    /// An element read while its screen is changing is read once it has its final size and place. The numbers
    /// on the completion screen count up, and each pushes the next along as it grows.
    func testAnElementIsReadOnceItHasItsFinalSize() throws {
        let position = Position()
        let (host, window) = HostedSurface.host(CountsUp(position: position), size: Self.size)
        defer { withExtendedLifetime(window) {} }
        func width() throws -> CGFloat {
            try XCTUnwrap(AccessibilityTree.element(labeled: "100 sets", in: host.view)).accessibilityFrame.width
        }
        let before = try width()

        position.isAtEnd = true
        let read = try width()
        HostedSurface.pump(for: 1)
        XCTAssertEqual(read, try width(), accuracy: 0.5, "it was read while the number was still counting")
        XCTAssertGreaterThan(read, before, "the number never counted up")
    }

    /// A load that comes back to the main actor many times finishes while a test polls for what it shows.
    /// The Progress screen once kept its spinner for all of the 10 seconds a test polled for, on a slow Mac.
    func testALoadInManyStepsFinishesWhileATestPollsForIt() async throws {
        let (host, window) = await HostedSurface.host(LoadsInSteps(), size: Self.size, settleFor: 0)
        defer { withExtendedLifetime(window) {} }
        try await HostedSurface.settle(until: { AccessibilityTree.labels(in: host.view) == ["Push Day"] }, timeout: 5)
    }

    // MARK: - Screens

    private struct LoadsLate: View {
        @State private var title = "Loading"

        var body: some View {
            Text(title).task {
                try? await Task.sleep(for: .seconds(0.2))
                title = "Push Day"
            }
        }
    }

    private struct LoadsInSteps: View {
        @State private var isLoading = true

        var body: some View {
            Group {
                if isLoading { ProgressView() } else { Text("Push Day") }
            }
            .task {
                for _ in 1...15 { try? await Task.sleep(for: .seconds(0.02)) }
                isLoading = false
            }
        }
    }

    /// A work window driven the way the player drives it, a few seconds in: a full timer's bar is not drawn.
    private struct RunningTimer: View {
        let isLoading: Bool
        private let started = Date().addingTimeInterval(-10)
        private let ticker = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()
        @State private var now = Date()

        var body: some View {
            VStack {
                WorkoutTimerView(
                    kind: .work, remaining: 40 - Int(now.timeIntervalSince(started)), total: 40,
                    label: "Time left", spokenName: "Work window", tone: Theme.Colors.accent
                )
                .onReceive(ticker) { now = $0 }
                if isLoading { ProgressView() }
            }
        }
    }

    @Observable
    final class Position {
        var isAtEnd = false
    }

    private struct Moves: View {
        let position: Position

        var body: some View {
            Text("Push Day")
                .offset(y: position.isAtEnd ? 100 : 0)
                .animation(.linear(duration: 0.3), value: position.isAtEnd)
        }
    }

    /// Counts up the way the completion screen's numbers do, reaching its third digit only at the end.
    private struct CountsUp: View {
        let position: Position

        var body: some View {
            Color.clear
                .frame(width: 0, height: 0)
                .modifier(CountingNumber(animatableData: position.isAtEnd ? 100 : 0))
                .animation(.linear(duration: 0.5), value: position.isAtEnd)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("100 sets")
        }
    }

    private struct CountingNumber: ViewModifier, Animatable {
        nonisolated var animatableData: Double

        func body(content: Content) -> some View {
            Text("\(Int(animatableData.rounded()))")
        }
    }
}
