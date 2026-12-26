import XCTest
@testable import RepToday

/// The paywall ties purchases to the signed-in account (M4, US-CA02): every purchase carries the
/// account's App Store token, and a granted purchase - or Restore Purchases - sends its signed
/// transaction to the server, so the Coach's server-side entitlement follows the subscription.
@MainActor
final class PaywallAccountLinkTests: XCTestCase {

    private final class SpySubscriptionService: SubscriptionServiceProtocol, @unchecked Sendable {
        var subscription: Subscription = .free
        private(set) var purchaseTokens: [UUID?] = []
        private(set) var restores = 0

        func currentSubscription() async throws -> Subscription { subscription }
        func refreshEntitlements() async throws -> Subscription { subscription }
        func premiumPlans() async throws -> [SubscriptionPlan] { SubscriptionPlan.samples }
        func purchase(_ plan: SubscriptionPlan) async throws -> PurchaseOutcome { try await purchase(plan, appAccountToken: nil) }
        func purchase(_ plan: SubscriptionPlan, appAccountToken: UUID?) async throws -> PurchaseOutcome {
            purchaseTokens.append(appAccountToken)
            subscription = Subscription(tier: .premium, provider: .apple, expiresAt: nil, trialEndsAt: nil)
            return .resolved(SubscriptionGrant(subscription: subscription))
        }
        func purchasePremium() async throws -> Subscription { subscription }
        func restorePurchases() async throws -> Subscription {
            restores += 1
            subscription = Subscription(tier: .premium, provider: .apple, expiresAt: nil, trialEndsAt: nil)
            return subscription
        }
        func premiumTransactionJWS() async -> [String] {
            subscription.tier == .premium ? ["signed.premium.transaction"] : []
        }
    }

    func testAPurchaseCarriesTheAccountsTokenAndIsLinked() async throws {
        let subscriptions = SpySubscriptionService()
        let entitlements = MockPremiumEntitlementService()
        let token = try await entitlements.appAccountToken()
        let paywall = PaywallViewModel(subscriptionService: subscriptions, entryPoint: .coachUpsell, entitlements: entitlements)

        await paywall.purchase(try XCTUnwrap(SubscriptionPlan.samples.first))

        XCTAssertEqual(subscriptions.purchaseTokens, [token], "Apple names the account in this subscription's notifications")
        let linked = await entitlements.linked
        XCTAssertEqual(linked, ["signed.premium.transaction"])
        let status = try await entitlements.status()
        XCTAssertTrue(status.premium)
        XCTAssertTrue(paywall.didUnlockPremium)
    }

    func testRestorePurchasesLinksAnExistingSubscription() async throws {
        let subscriptions = SpySubscriptionService()
        let entitlements = MockPremiumEntitlementService()
        let paywall = PaywallViewModel(subscriptionService: subscriptions, entryPoint: .coachUpsell, entitlements: entitlements)

        await paywall.restore()

        XCTAssertEqual(subscriptions.restores, 1)
        let linked = await entitlements.linked
        XCTAssertEqual(linked, ["signed.premium.transaction"])
    }

    func testALinkFailureNeverBlocksTheOnDeviceUnlock() async throws {
        let subscriptions = SpySubscriptionService()
        let entitlements = MockPremiumEntitlementService()
        await entitlements.setLinkOutcome(nil, error: .offline)
        let paywall = PaywallViewModel(subscriptionService: subscriptions, entryPoint: .progressUpsell, entitlements: entitlements)

        await paywall.purchase(try XCTUnwrap(SubscriptionPlan.samples.first))

        XCTAssertTrue(paywall.didUnlockPremium, "StoreKit still unlocks the on-device Premium surfaces")
        XCTAssertNil(paywall.message)
    }

    /// `docs/implementation-log.md` (US-CA02): the paywall's on-device unlock never waits on the link.
    /// Everything these three places sell is on the phone.
    func testPremiumUnlocksWhileTheServerHasNotAnsweredTheLink() async throws {
        for entryPoint in [EntryPoint.progressUpsell, .myWorkouts, .spokenCoaching] {
            for action in GrantAction.allCases {
                let (unlockedWhileHeld, linked) = try await grantWithAHeldLink(action, from: entryPoint)
                XCTAssertTrue(unlockedWhileHeld, "\(action) from \(entryPoint) waited for the server")
                XCTAssertEqual(linked, ["signed.premium.transaction"], "\(action) from \(entryPoint) still links, once")
            }
        }
    }

    /// The Coach asks the server for Premium, so a paywall opened from it stays up until the account is
    /// linked instead of closing onto the free preview.
    func testAPaywallOpenedFromTheCoachUnlocksOnceTheAccountIsLinked() async throws {
        for action in GrantAction.allCases {
            let (unlockedWhileHeld, linked) = try await grantWithAHeldLink(action, from: .coachUpsell)
            XCTAssertFalse(unlockedWhileHeld, "\(action) unlocked before the account was linked")
            XCTAssertEqual(linked, ["signed.premium.transaction"])
        }
    }

    private enum GrantAction: CaseIterable { case purchase, restore }

    /// Buys or restores against a server that holds its answer to the link, and returns whether Premium
    /// was on at that point and what was linked once the server answered.
    private func grantWithAHeldLink(
        _ action: GrantAction, from entryPoint: EntryPoint
    ) async throws -> (unlockedWhileHeld: Bool, linked: [String]) {
        let entitlements = MockPremiumEntitlementService()
        await entitlements.holdLink()
        let paywall = PaywallViewModel(
            subscriptionService: SpySubscriptionService(), entryPoint: entryPoint, entitlements: entitlements
        )
        let plan = try XCTUnwrap(SubscriptionPlan.samples.first)
        var isFinished = false
        let work = Task {
            switch action {
            case .purchase: await paywall.purchase(plan)
            case .restore: await paywall.restore()
            }
            isFinished = true
        }
        while await entitlements.waitingOnLink == 0, !isFinished { await Task.yield() }
        XCTAssertFalse(isFinished, "\(action) from \(entryPoint) ended without waiting for its link")
        let unlockedWhileHeld = paywall.didUnlockPremium
        await entitlements.releaseLink()
        await work.value
        XCTAssertTrue(paywall.didUnlockPremium)
        return (unlockedWhileHeld, await entitlements.linked)
    }

    func testWithoutAnAccountBackendThePurchaseGoesAheadWithoutAToken() async throws {
        let subscriptions = SpySubscriptionService()
        let paywall = PaywallViewModel(subscriptionService: subscriptions)
        await paywall.purchase(try XCTUnwrap(SubscriptionPlan.samples.first))
        XCTAssertEqual(subscriptions.purchaseTokens, [nil])
        XCTAssertTrue(paywall.didUnlockPremium)
    }
}
