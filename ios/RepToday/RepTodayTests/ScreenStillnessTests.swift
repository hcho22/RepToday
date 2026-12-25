import XCTest
import SwiftUI
import UIKit
@testable import RepToday

/// `HostedSurface` hands a screen back as soon as it is still rather than after a fixed wait, and never
/// sooner: a test reads the same finished screen it read when every wait ran its full time.
///
/// The fixed waits were 22 of the 30 minutes a whole local run took, so each case here is a way a screen
/// can look finished before it is, or look unfinished when it is done.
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

    /// A spinner turns without its screen changing at all, and means the screen is not ready.
    func testASpinnerIsNeverStill() {
        let (_, window) = HostedSurface.host(ProgressView(), size: Self.size, settleFor: 0.5)
        XCTAssertFalse(HostedSurface.pumpUntilStill(upTo: 1, in: window))
    }

    /// The workout timer changes every second and its bar never stops, on every player screen. It does not
    /// hold the screen up, but something else still moving beside it does.
    func testARunningWorkoutTimerDoesNotHoldItsScreenUp() {
        let (_, still) = HostedSurface.host(RunningTimer(isLoading: false), size: Self.size)
        XCTAssertTrue(HostedSurface.pumpUntilStill(upTo: 5, in: still))

        let (_, loading) = HostedSurface.host(RunningTimer(isLoading: true), size: Self.size, settleFor: 0.5)
        XCTAssertFalse(HostedSurface.pumpUntilStill(upTo: 1, in: loading))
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

    private struct RunningTimer: View {
        let isLoading: Bool
        private let started = Date()

        var body: some View {
            VStack {
                TimelineView(.periodic(from: started, by: 0.2)) { timeline in
                    WorkoutTimerView(
                        kind: .work, remaining: 40 - Int(timeline.date.timeIntervalSince(started)), total: 40,
                        label: "Time left", spokenName: "Work window", tone: Theme.Colors.accent
                    )
                }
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
                .animation(.linear(duration: 0.6), value: position.isAtEnd)
        }
    }
}
