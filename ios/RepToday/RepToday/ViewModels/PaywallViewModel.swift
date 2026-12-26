import Foundation
import Observation

/// Backs the premium paywall (US-N04) - the sheet a free user opens from the Progress tab's upsell.
///
/// It loads the purchasable plans (priced by StoreKit), drives a purchase or a restore, and reflects
/// the resulting entitlement. Nothing here gates the core loop: the paywall is a dismissible sheet, a
/// load/purchase failure surfaces a gentle message (never a wall), and the free tier keeps working
/// unlimited. On a successful unlock `unlockedGrant` carries the exact verified subscription and
/// transaction provenance back to the presenter, so a lagging entitlement projection cannot erase it.
///
/// Like the other v6 view models it is `@Observable` and takes its service as a protocol, so previews
/// and tests inject the mock.
@MainActor
@Observable
final class PaywallViewModel {

    /// The purchasable plans, priced and ordered (monthly first). Empty until loaded or when the store
    /// has none available.
    private(set) var plans: [SubscriptionPlan] = []

    /// True while the plans are loading.
    private(set) var isLoading = false

    /// The plan id currently being purchased, or `nil` when idle - lets the view show a spinner on the
    /// tapped plan and disable the others without gating dismissal.
    private(set) var purchasingPlanID: String?

    /// True while a restore is in flight.
    private(set) var isRestoring = false

    /// The exact Premium subscription returned by a successful purchase or restore. The presenter
    /// observes this to dismiss and hand the authoritative grant directly to its gate instead of
    /// reconstructing it from an immediately repeated (and potentially lagging) entitlement read.
    private(set) var unlockedGrant: SubscriptionGrant?

    var unlockedSubscription: Subscription? { unlockedGrant?.subscription }

    /// Compatibility projection used by the focused view-model tests and any non-presentational
    /// consumers that only need the unlock decision.
    var didUnlockPremium: Bool { unlockedSubscription?.tier == .premium }

    /// Catalog availability is independent of the latest purchase/restore result.
    private(set) var catalogMessage: String?

    /// A gentle, user-facing message when a purchase/restore fails or a restore finds nothing.
    /// Never a blocking error - the sheet stays dismissible and the free tier is unaffected.
    private(set) var message: String?


    /// All store operations share one gate, including explicit catalog retries.
    var isBusy: Bool { isLoading || purchasingPlanID != nil || isRestoring }

    private let subscriptionService: any SubscriptionServiceProtocol

    /// Anonymous product telemetry sink (US-T12). Optional exactly like `ReadyViewModel.analytics`,
    /// defaulted `nil`, so previews and the unit suite inject a mock (or nothing) while production
    /// threads `services.analyticsService` in. Emission performs only bounded synchronous acceptance;
    /// storage and delivery never gate the paywall, purchase, or dismissal.
    private let analytics: (any AnalyticsServiceProtocol)?

    /// Where this paywall was opened from - the closed `entry_point` the `paywall_shown` event
    /// carries. Today there is exactly one presentation path (the Progress-tab upsell), so it
    /// defaults to `.progressUpsell`.
    private let entryPoint: EntryPoint

    /// The account's server-side entitlement (M4, US-CA02): a purchase carries the account's App Store
    /// token, and a granted purchase or restore is linked to the account so the Coach unlocks. Optional
    /// and best-effort: StoreKit still unlocks the on-device Premium surfaces whatever the server says.
    private let entitlements: (any PremiumEntitlementServiceProtocol)?

    /// Whether an account is linked. Buying Premium needs one (ADR-0024); restoring a purchase already
    /// owned never does.
    private let isAccountLinked: () -> Bool

    /// Whether this person may be offered Premium at all (ADR-0026). The places that open the paywall check
    /// it first; this is the second check, before anything is bought.
    private let mayOfferPremium: () async throws -> Bool

    /// The plan waiting for the user to sign in, or `nil`. Bound by the paywall's sign-in sheet.
    private(set) var planAwaitingSignIn: SubscriptionPlan?

    /// Whether the paywall says that buying asks for sign-in.
    var asksForSignInToBuy: Bool { !isAccountLinked() }

    /// Injected clock so the emitted millisecond client timestamps are deterministic under test,
    /// mirroring `ReadyViewModel`/`OnboardingViewModel`.
    private let now: () -> Date

    /// One-shot guard so a re-`load()` (the paywall's `.task` can run again on a re-appear) does not
    /// re-emit `paywall_shown`. Modeled on `ReadyViewModel.hasEmittedReadyScreenShown`; not persisted,
    /// because each new view model represents a distinct paywall presentation. Transport retries of
    /// one accepted emission are deduplicated separately by its stable `eventId`.
    private var hasEmittedPaywallShown = false

    init(
        subscriptionService: any SubscriptionServiceProtocol,
        analytics: (any AnalyticsServiceProtocol)? = nil,
        entryPoint: EntryPoint = .progressUpsell,
        entitlements: (any PremiumEntitlementServiceProtocol)? = nil,
        isAccountLinked: @escaping () -> Bool = { true },
        mayOfferPremium: @escaping () async throws -> Bool = { true },
        now: @escaping () -> Date = { Date() }
    ) {
        self.subscriptionService = subscriptionService
        self.analytics = analytics
        self.entryPoint = entryPoint
        self.entitlements = entitlements
        self.isAccountLinked = isAccountLinked
        self.mayOfferPremium = mayOfferPremium
        self.now = now
    }

    /// Load the purchasable plans. Idempotent - safe to call on every appear.
    func load() async {
        guard !isBusy else { return }
        // US-T12: `paywall_shown` fires once per paywall presentation, on the first `load()`,
        // carrying `entry_point`. Guarded like `ReadyViewModel`'s one-shots so a re-appear cannot
        // re-emit and inflate the funnel base. The sink swallows local/network failures and does not
        // await delivery here, so telemetry never gates plans loading or the purchase.
        if !hasEmittedPaywallShown {
            hasEmittedPaywallShown = true
            analytics?.record(
                AnalyticsEvent(
                    name: .paywallShown,
                    timestampMs: timestampMs(),
                    properties: ["entry_point": .string(entryPoint.rawValue)]
                )
            )
        }

        isLoading = true
        catalogMessage = nil
        defer { isLoading = false }

        do {
            plans = try await subscriptionService.premiumPlans()
            if plans.isEmpty {
                catalogMessage = "Plans aren't available right now. Every daily session is free - try again later."
            }
        } catch {
            plans = []
            catalogMessage = "We couldn't load plans right now. Every daily session is free - try again later."
        }
    }

    /// Purchase the selected plan. A user cancel is silent (no message, no unlock); a purchase left
    /// awaiting approval (Ask to Buy) surfaces a gentle "waiting" note without unlocking; a real
    /// failure surfaces a gentle message. On a granted entitlement `unlockedGrant` retains the exact
    /// verified value and provenance for the presenter.
    ///
    /// With no account linked nothing is bought: the plan waits in `planAwaitingSignIn` for the sign-in
    /// sheet, and `signInEnded()` carries on or puts it down.
    func purchase(_ plan: SubscriptionPlan) async {
        guard !isBusy else { return }
        do {
            guard try await mayOfferPremium() else {
                message = AgeRulesCopy.premiumAdultsOnly
                return
            }
        } catch {
            message = Self.purchaseFailedMessage
            return
        }
        guard !isBusy else { return }
        guard isAccountLinked() else {
            message = nil
            planAwaitingSignIn = plan
            return
        }
        purchasingPlanID = plan.id
        message = nil
        defer { purchasingPlanID = nil }

        do {
            // Best-effort: with no connection or no account the purchase goes ahead without a token, and
            // the transaction is linked later (after this purchase, or on Restore Purchases).
            let token = try? await entitlements?.appAccountToken()
            switch try await subscriptionService.purchase(plan, appAccountToken: token) {
            case .resolved(let grant):
                let isPremium = grant.subscription.tier == .premium
                if isPremium, linksBeforeUnlocking {
                    await linkPremiumToAccount()
                }
                reflect(grant)
                // US-T12: emit the monetization event only on a real grant. A user-cancel resolves
                // here too but with an unchanged (typically `.free`) entitlement, so keying off the
                // granted `.premium` tier means a cancelled or failed purchase emits nothing.
                if isPremium {
                    await emitPurchaseTelemetry(for: grant.subscription, plan: plan)
                }
                if isPremium, !linksBeforeUnlocking {
                    await linkPremiumToAccount()
                }
            case .pending:
                message = "This purchase needs approval before it unlocks. We'll switch on Premium as soon as it's approved - your workouts stay free in the meantime."
            }
        } catch {
            message = Self.purchaseFailedMessage
        }
    }

    /// The sign-in sheet closed: buy the waiting plan when the user signed in, or leave the paywall just
    /// as it was when they did not. An account that already has Premium is told so first, and tapping a
    /// plan again buys; if that cannot be checked the purchase goes on to Apple's confirmation.
    func signInEnded() async {
        guard let plan = planAwaitingSignIn else { return }
        planAwaitingSignIn = nil
        guard isAccountLinked(), !isBusy else { return }
        purchasingPlanID = plan.id
        let status = try? await entitlements?.status()
        purchasingPlanID = nil
        if status?.premium == true {
            message = Self.accountAlreadyPremiumMessage
            return
        }
        await purchase(plan)
    }

    static let purchaseFailedMessage = "The purchase didn't go through. No charge was made - your workouts stay free."
    static let accountAlreadyPremiumMessage = "This account already has Premium, so the coach is available. To use the Premium progress features on this \(DeviceWording.current.phone), use Restore Purchases with the Apple ID that bought it."

    /// Restore an existing purchase (App Store sync). Grants premium if the account owns it, else a
    /// gentle "nothing to restore" message.
    func restore() async {
        guard !isBusy else { return }
        isRestoring = true
        message = nil
        defer { isRestoring = false }

        do {
            let grant = try await subscriptionService.restorePurchaseGrant()
            let isPremium = grant.subscription.tier == .premium
            // Restore Purchases also links an existing subscription to the account (US-CA02).
            if isPremium, linksBeforeUnlocking {
                await linkPremiumToAccount()
            }
            reflect(grant)
            if isPremium, !linksBeforeUnlocking {
                await linkPremiumToAccount()
            }
            if !isPremium {
                message = "No active Premium subscription was found."
            }
        } catch {
            message = "We couldn't restore right now. Please try again later."
        }
    }

    /// The server's answer is what opens the Coach: unlocked sooner, a paywall opened from it would close
    /// onto the free preview. Everything else Premium sells is on the phone and must not wait for the server.
    private var linksBeforeUnlocking: Bool { entryPoint == .coachUpsell }

    /// Sends the current Premium transactions to the server to link them to the account. Best-effort:
    /// the Coach tab links again, and says so, when the account still shows no Premium.
    private func linkPremiumToAccount() async {
        guard let entitlements else { return }
        let transactions = await subscriptionService.premiumTransactionJWS()
        guard !transactions.isEmpty else { return }
        _ = try? await entitlements.link(transactions: transactions)
    }

    private func reflect(_ grant: SubscriptionGrant) {
        if grant.subscription.tier == .premium {
            unlockedGrant = grant
        }
    }

    /// Emit the monetization funnel event for a granted premium subscription (US-T12), branching on
    /// whether it carries a free trial. Called only from `purchase(_:)`'s resolved branch on a real
    /// `.premium` grant - never from `restore()`, which re-grants an already-owned entitlement rather
    /// than starting a new one, so restoring does not re-emit a subscribe.
    ///
    /// - A **trial-bearing** subscription (`trialEndsAt != nil`) emits `trial_started` (no
    ///   properties, per the schema).
    /// - A **direct paid** subscription (no trial) emits `subscribe` carrying `plan`.
    ///
    /// The schema defines `subscribe` as "paid subscription starts (trial converts or direct)". This
    /// call site owns the direct-purchase half. The later trial-to-paid half is deliberately separate:
    /// `TrialConversionObserver` receives verified StoreKit transaction updates and emits only for the
    /// first positive-price renewal of an introductory-free-trial chain. Keeping the sites distinct is
    /// what prevents the initial trial transaction from emitting both events.
    private func emitPurchaseTelemetry(for subscription: Subscription, plan: SubscriptionPlan) async {
        guard let analytics else { return }
        if subscription.trialEndsAt != nil {
            analytics.record(AnalyticsEvent(name: .trialStarted, timestampMs: timestampMs()))
        } else {
            analytics.record(
                AnalyticsEvent(
                    name: .subscribe,
                    timestampMs: timestampMs(),
                    properties: ["plan": .string(plan.id)]
                )
            )
        }
    }

    /// The current millisecond client timestamp off the injected clock (US-T12) - the same encoding
    /// `AnalyticsEvent` uses everywhere.
    private func timestampMs() -> Int {
        Int(now().timeIntervalSince1970 * 1000)
    }
}
