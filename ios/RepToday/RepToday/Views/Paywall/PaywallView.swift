import SwiftUI

/// The premium paywall (US-N04) - a dismissible sheet the free user opens from the Progress tab's
/// upsell. It prices the plans from StoreKit, lets the user buy one or restore a prior purchase, and
/// carries the App Store-required auto-renewal disclosure.
///
/// It never gates the core loop: it is a sheet the user can dismiss at any time, and the free tier is
/// unlimited forever. On a successful unlock it synchronously accepts the exact verified
/// `SubscriptionGrant` into the shared application-session authority before passing its Subscription
/// projection to `onUnlock` and dismissing. Every token comes from `Theme`;
/// there is no XP, no levels, no badges.
struct PaywallView: View {
    @Environment(\.dismiss) private var dismiss

    @State private var viewModel: PaywallViewModel
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var isSignInPresented = false
    /// The laid-out height of the purchase/restore answer's text, which sizes its pinned area.
    @State private var messageHeight: CGFloat = 0
    private let premiumSessionAuthority: PremiumSessionAuthority
    private let onUnlock: (Subscription) -> Void

    init(
        subscriptionService: any SubscriptionServiceProtocol,
        premiumSessionAuthority: PremiumSessionAuthority,
        analyticsService: (any AnalyticsServiceProtocol)? = nil,
        entryPoint: EntryPoint = .progressUpsell,
        entitlements: (any PremiumEntitlementServiceProtocol)? = nil,
        isAccountLinked: @escaping () -> Bool = { true },
        mayOfferPremium: @escaping () async throws -> Bool = { true },
        onUnlock: @escaping (Subscription) -> Void = { _ in }
    ) {
        _viewModel = State(
            initialValue: PaywallViewModel(
                subscriptionService: subscriptionService,
                analytics: analyticsService,
                entryPoint: entryPoint,
                entitlements: entitlements,
                isAccountLinked: isAccountLinked,
                mayOfferPremium: mayOfferPremium
            )
        )
        self.premiumSessionAuthority = premiumSessionAuthority
        self.onUnlock = onUnlock
    }

    /// Test/preview seam so a pre-seeded view model can be injected.
    init(
        viewModel: PaywallViewModel,
        premiumSessionAuthority: PremiumSessionAuthority = PremiumSessionAuthority(),
        onUnlock: @escaping (Subscription) -> Void = { _ in }
    ) {
        _viewModel = State(initialValue: viewModel)
        self.premiumSessionAuthority = premiumSessionAuthority
        self.onUnlock = onUnlock
    }

    var body: some View {
        NavigationStack {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .floatingSheetSurface()
                .navigationTitle("Premium")
                // The sheet draws its own top row (Close and the "Premium" title), so the bar stays hidden.
                .toolbar(.hidden, for: .navigationBar)
        }
        .tallSheetOnPad()
        .task { await viewModel.load() }
        // Buying Premium asks for sign-in (ADR-0024). Closing the sheet returns here with nothing bought;
        // signing in carries straight on with the plan that was tapped.
        .sheet(isPresented: $isSignInPresented, onDismiss: { Task { await viewModel.signInEnded() } }) {
            AccountSignInSheet(reason: .premium)
        }
        .onChange(of: viewModel.planAwaitingSignIn) { _, plan in
            if plan != nil { isSignInPresented = true }
        }
        .onChange(of: viewModel.unlockedGrant) { _, grant in
            guard let grant else { return }
            premiumSessionAuthority.acceptGrant(grant)
            onUnlock(grant.subscription)
            dismiss()
        }
        .onChange(of: viewModel.message) { _, message in
            if let message {
                AccessibilityNotification.Announcement(message).post()
            }
        }
    }

    private var content: some View {
        GeometryReader { sheet in
            content(
                messageMaxHeight: sheet.size.height * Self.messageMaxHeightFraction,
                // A short iPad sheet gives the decorative mark's room to the plans.
                showsMark: !(DeviceWording.current.isPad && sheet.size.height < Self.shortPadSheetHeight)
            )
        }
    }

    /// The most of the sheet's height the answer to a purchase or restore may take, so at the largest
    /// text sizes it never crowds out the plans; a longer answer scrolls within that space.
    private static let messageMaxHeightFraction: CGFloat = 0.3

    /// Below this height an iPad's sheet cannot show every plan under the mark.
    private static let shortPadSheetHeight: CGFloat = 740

    private func content(messageMaxHeight: CGFloat, showsMark: Bool) -> some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                    topRow
                    if DeviceWording.current.isPad && dynamicTypeSize.isAccessibilitySize {
                        // The largest text would push every price below the fold, so the plans come first.
                        title
                        plansSection
                        catalogMessage
                        pitch
                        benefits
                    } else {
                        headline(showsMark: showsMark)
                        benefits
                        plansSection
                        catalogMessage
                    }
                    disclosure
                    legalLinks
                }
                .screenColumn()
                .padding(.top, Theme.Spacing.xs)
                .padding(.bottom, Theme.Spacing.sm)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            // The answer to a purchase or a restore sits with the pinned button, outside the scroll
            // area: below the plans it was drawn under the button, off screen, so a restore that found
            // nothing looked like nothing happened.
            VStack(spacing: Theme.Spacing.xs) {
                if let message = viewModel.message {
                    resultMessage(message, maxHeight: messageMaxHeight)
                }
                restoreButton
            }
            .screenColumn(alignment: .center)
            .padding(.top, Theme.Spacing.sm)
            .padding(.bottom, Theme.Spacing.sm)
        }
    }

    /// What became of the last purchase or restore, as tall as its text up to `maxHeight` and scrolling
    /// in place past it. It appears without moving VoiceOver's focus, so it is also announced (`body`'s
    /// `onChange(of: viewModel.message)`).
    private func resultMessage(_ message: String, maxHeight: CGFloat) -> some View {
        ScrollView {
            Text(message)
                .font(Theme.Typography.footnote)
                .foregroundStyle(Theme.Colors.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
                .accessibilityLabel(message)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { messageHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicatorsFlash(trigger: messageHeight > maxHeight)
        .frame(height: min(messageHeight, maxHeight))
    }

    /// Close on the left, the sheet's name centered over the whole row.
    private var topRow: some View {
        ZStack {
            Text("Premium")
                .font(Theme.Typography.headline.weight(.bold))
                .foregroundStyle(Theme.Colors.textSecondary)
                .padding(.horizontal, Theme.Spacing.minTouchTarget + Theme.Spacing.sm)
                .accessibilityAddTraits(.isHeader)
            HStack {
                Button { dismiss() } label: {
                    IconView(icon: .close, size: 22)
                }
                .circleIconButtonStyle()
                .accessibilityLabel("Close")
                Spacer(minLength: 0)
            }
        }
    }

    private func headline(showsMark: Bool) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            if showsMark {
                DayMarkView(mark: .bubble, color: Theme.Colors.sun, size: 84)
                    .padding(.bottom, Theme.Spacing.sm)
            }
            title
            pitch
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var title: some View {
        Text("Go deeper with Premium")
            .cappedDisplayFont(size: 44)
            .foregroundStyle(Theme.Colors.textPrimary)
            .keepsWordsWhole("Go deeper with Premium")
            .fixedSize(horizontal: false, vertical: true)
    }

    private var pitch: some View {
        Text("Every daily session is free, always. Premium adds more for when you want it.")
            .font(Theme.Typography.body)
            .foregroundStyle(Theme.Colors.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// Why no plans are listed, and the way to try again.
    @ViewBuilder
    private var catalogMessage: some View {
        if let message = viewModel.catalogMessage {
            Text(message)
                .font(Theme.Typography.footnote)
                .foregroundStyle(Theme.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Retry plans") { Task { await viewModel.load() } }
                .font(Theme.Typography.callout.weight(.bold))
                .foregroundStyle(Theme.Colors.accent)
                .frame(minHeight: Theme.Spacing.minTouchTarget)
                .disabled(viewModel.isBusy)
                .accessibilityHint("Loads available Premium plans from the App Store")
        }
    }

    /// What Premium holds (ADR-0031): the three it gained before launch, then the Coach and the deeper
    /// Progress view. Each line names a feature the app gates on Premium; a line with no feature behind
    /// it is a false claim on a purchase screen.
    private var benefits: some View {
        VStack(alignment: .leading, spacing: 10) {
            PaywallBenefitRow(icon: .map,
                              text: "A plan to one harder move, such as a first one-arm push-up, with an estimated date")
            PaywallBenefitRow(icon: .plus, text: "Build your own workouts, save them and replay them from Today")
            PaywallBenefitRow(icon: .sound,
                              text: "A voice that names each move and counts down the clock, even with your phone locked")
            PaywallBenefitRow(icon: .coach,
                              text: "A coach that knows your training - it logs a run, adjusts today and writes workouts, with your OK")
            PaywallBenefitRow(icon: .chart,
                              text: "The deeper view on Progress: pattern balance, weekly volume and how your sessions have felt")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var plansSection: some View {
        if viewModel.isLoading {
            HStack {
                Spacer()
                SwiftUI.ProgressView().tint(Theme.Colors.accent)
                Spacer()
            }
            .padding(.vertical, Theme.Spacing.lg)
        } else {
            VStack(spacing: Theme.Spacing.sm) {
                ForEach(viewModel.plans) { plan in
                    PaywallPlanButton(
                        plan: plan,
                        isPurchasing: viewModel.purchasingPlanID == plan.id,
                        isDisabled: viewModel.isBusy && viewModel.purchasingPlanID != plan.id,
                        action: { Task { await viewModel.purchase(plan) } }
                    )
                }
                if viewModel.asksForSignInToBuy && !viewModel.plans.isEmpty {
                    Text("You'll sign in before you buy. Restoring a purchase you already own needs no sign-in.")
                        .font(Theme.Typography.footnote)
                        .foregroundStyle(Theme.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private var restoreButton: some View {
        Button(action: { Task { await viewModel.restore() } }) {
            HStack(spacing: Theme.Spacing.xs) {
                if viewModel.isRestoring {
                    SwiftUI.ProgressView().tint(Theme.Colors.textSecondary)
                }
                Text("Restore purchases")
                    .font(Theme.Typography.callout.weight(.bold))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
            .frame(minHeight: Theme.Spacing.minTouchTarget)
        }
        .ghostButtonStyle()
        .disabled(viewModel.isBusy)
        .accessibilityLabel("Restore purchases")
    }

    private var disclosure: some View {
        Text("Subscriptions bill through your Apple ID and renew automatically unless canceled at least 24 hours before the period ends. Manage or cancel anytime in Settings. Any free trial's unused portion is forfeited when you buy a subscription.")
            .font(ThemeFont(Theme.Typography.FontName.textRegular, size: 12, relativeTo: .caption))
            .foregroundStyle(Theme.Colors.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel("Subscriptions bill through your Apple ID and renew automatically unless canceled at least 24 hours before the period ends. Manage or cancel anytime in Settings.")
    }

    /// The Terms of Use (EULA) and Privacy Policy links App Store Review Guideline 3.1.2 requires on an
    /// auto-renewable subscription paywall. Both come from `LegalLinks`, which is also what the US-T06
    /// telemetry disclosure links to - one privacy-policy URL for the whole app, so the placeholder
    /// cannot be replaced in one surface and left stale in the other.
    private var legalLinks: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Theme.Spacing.lg) {
                termsLink
                privacyLink
            }
            VStack(spacing: 0) {
                termsLink
                privacyLink
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var termsLink: some View {
        Link(destination: LegalLinks.termsOfUse) {
            Text("Terms of Use")
                .font(Theme.Typography.footnote.weight(.semibold))
                .foregroundStyle(Theme.Colors.accent)
                .frame(minHeight: Theme.Spacing.minTouchTarget)
        }
        .accessibilityLabel("Terms of Use")
    }

    private var privacyLink: some View {
        Link(destination: LegalLinks.privacyPolicy) {
            Text("Privacy Policy")
                .font(Theme.Typography.footnote.weight(.semibold))
                .foregroundStyle(Theme.Colors.accent)
                .frame(minHeight: Theme.Spacing.minTouchTarget)
        }
        .accessibilityLabel("Privacy Policy")
    }
}

// MARK: - Benefit row

private struct PaywallBenefitRow: View {
    let icon: AppIcon
    let text: String

    var body: some View {
        IconTextRow(icon: icon, text: text)
            .accessibilityLabel(text)
    }
}

// MARK: - Plan button

/// A plan, tapped to buy it: a `sun` card (a primary action outside a session) with the period, the
/// price in Bricolage and any trial, in black.
private struct PaywallPlanButton: View {
    let plan: SubscriptionPlan
    let isPurchasing: Bool
    let isDisabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.Spacing.smd) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(plan.period.displayName)
                        .font(Theme.Typography.callout.weight(.bold))
                        .foregroundStyle(Theme.Colors.onAccent)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(plan.priceLine)
                        .font(ThemeFont(Theme.Typography.FontName.displaySmall, size: 24, relativeTo: .title2))
                        .monospacedDigit()
                        .foregroundStyle(Theme.Colors.onAccentSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let trial = plan.trialDescription {
                        Text(trial)
                            .font(Theme.Typography.footnote.weight(.bold))
                            .foregroundStyle(Theme.Colors.onAccentSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if isPurchasing {
                    SwiftUI.ProgressView().tint(Theme.Colors.onAccent)
                } else {
                    IconView(icon: .chevr, size: 22)
                        .foregroundStyle(Theme.Colors.onAccentSecondary)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, minHeight: 76, alignment: .leading)
            .background(Theme.Colors.accentFill, in: RoundedRectangle(cornerRadius: 22))
            .contentShape(RoundedRectangle(cornerRadius: 22))
        }
        .buttonStyle(.plain)
        .disabled(isDisabled || isPurchasing)
        .opacity(isDisabled ? 0.5 : 1)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(plan.period.displayName), \(plan.priceLine)\(plan.trialDescription.map { ", \($0)" } ?? "")")
        .accessibilityAddTraits(.isButton)
    }
}

#Preview("Plans") {
    PaywallView(
        subscriptionService: MockSubscriptionService(),
        premiumSessionAuthority: PremiumSessionAuthority()
    )
}

#Preview("Unavailable") {
    PaywallView(
        subscriptionService: MockSubscriptionService(plans: [], simulatesPurchase: false),
        premiumSessionAuthority: PremiumSessionAuthority()
    )
}
