import SwiftUI
import XCTest
@testable import RepToday

/// US-PW01 (M6 of the goal plans, own workouts and spoken coaching PRD): the Premium screen names what
/// Premium holds on release day - goal plans, building your own workouts and spoken coaching beside the
/// Coach and the deeper Progress view (ADR-0031) - and restates the free promise that every daily session
/// is free. The lines are typed here, not read from the view's copy, so a reworded or dropped claim fails.
@MainActor
final class PremiumScreenClaimsTests: XCTestCase {
    private let story = EvidenceOutput.Story.premiumScreen

    private let claims = [
        "A plan to one harder move, such as a first one-arm push-up, with an estimated date",
        "Build your own workouts, save them and replay them from Today",
        "A voice that names each move and counts down the clock, even with your phone locked",
        "A coach that knows your training - it logs a run, adjusts today and writes workouts, with your OK",
        "The deeper view on Progress: pattern balance, weekly volume and how your sessions have felt",
    ]
    private let freePromise = "Every daily session is free, always. Premium adds more for when you want it."

    func testThePremiumScreenListsWhatPremiumHoldsAndKeepsTheFreePromise() async throws {
        for (size, type, suffix) in [
            (CGSize(width: 393, height: 1180), DynamicTypeSize.large, ""),
            (CGSize(width: 375, height: 3600), .accessibility5, "-ax5-375"),
        ] {
            let paywall = PaywallViewModel(subscriptionService: MockSubscriptionService())
            let (sheet, _) = await HostedSurface.host(
                PaywallView(viewModel: paywall)
                    .environment(\.services, ServiceContainer.mock()).environment(\.dynamicTypeSize, type),
                size: size, style: .dark
            )
            try await HostedSurface.settle(until: { !paywall.plans.isEmpty })
            await HostedSurface.settleUntilStill(upTo: 1.0, quietFor: ScreenStillness.arrival)
            try EvidenceOutput.write(HostedSurface.capture(sheet.view, size: size), named: "premium-screen\(suffix).png", for: story)

            let labels = AccessibilityTree.labels(in: sheet.view)
            for claim in claims + [freePromise] {
                XCTAssertTrue(labels.contains(claim), "missing \"\(claim)\" at \(type): \(labels)")
            }
        }
    }
}
