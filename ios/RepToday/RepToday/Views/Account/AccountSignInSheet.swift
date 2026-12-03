import SwiftUI

/// Signing in later, from the places that need an account (ADR-0024): saving to one (Profile and
/// Settings), buying Premium, and the Coach. A dismissible sheet - Close, or a swipe, returns to exactly
/// where the person was, with nothing linked and nothing sent. Once signed in but not linked, only Close
/// leaves: it ends that session first, so nothing is still signing out after the sheet is gone.
struct AccountSignInSheet: View {
    /// Why sign-in is asked for, which is all that changes between the places that show it.
    enum Reason: String, Identifiable {
        case save, premium, coach

        var id: String { rawValue }

        var title: String {
            switch self {
            case .save: return "Save to your account"
            case .premium: return "Sign in to buy Premium"
            case .coach: return "Sign in to use the coach"
            }
        }

        var text: String {
            switch self {
            case .save:
                return "Sign in to keep your plan and every session you finish, on this \(DeviceWording.current.phone) and the next. What's on this \(DeviceWording.current.phone) comes with you."
            case .premium:
                return "Premium includes the coach, which works with your account. Sign in and you'll go straight on to your purchase. What's on this \(DeviceWording.current.phone) comes with you."
            case .coach:
                return "The coach remembers your training, so it works with your account. What's on this \(DeviceWording.current.phone) comes with you."
            }
        }
    }

    let reason: Reason
    @Environment(\.dismiss) private var dismiss
    @Environment(\.services) private var services
    @Environment(AppState.self) private var appState: AppState?
    @Environment(AccountSyncCoordinator.self) private var syncCoordinator: AccountSyncCoordinator?
    @State private var signIn: AccountSignInViewModel?

    init(reason: Reason) {
        self.reason = reason
    }

    /// Test entry with a pre-built view model.
    init(reason: Reason, signIn: AccountSignInViewModel) {
        self.reason = reason
        _signIn = State(initialValue: signIn)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.mlg) {
                HStack {
                    Button { close() } label: {
                        if signIn?.activity == .leaving {
                            ProgressView().tint(Theme.Colors.text1)
                        } else {
                            IconView(icon: .close, size: 22)
                        }
                    }
                    .circleIconButtonStyle()
                    .disabled(signIn?.isWorking == true)
                    .accessibilityLabel("Close")
                    .accessibilityHint("Goes back without signing in")
                    Spacer(minLength: 0)
                }

                if signIn?.showsScreenHeading == true {
                    AccountScreenHeader(title: reason.title, text: reason.text)
                }

                if let signIn {
                    AccountSignInPanel(viewModel: signIn)
                    if signIn.phase == .tooYoung {
                        ContinueWithoutAccountButton { close() }
                    }
                }

                Link(destination: LegalLinks.privacyPolicy) {
                    InlineLinkLabel(title: "Privacy Policy", font: Theme.Typography.fieldLabel)
                }
                .accessibilityLabel("Privacy Policy")
            }
            .screenColumn()
            .padding(.top, Theme.Spacing.md)
            .padding(.bottom, Theme.Spacing.xl)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollDismissesKeyboard(.interactively)
        .floatingSheetSurface()
        .presentationDragIndicator(.hidden)
        .interactiveDismissDisabled(signIn?.isWorking == true || signIn?.holdsUnlinkedSession == true)
        .onAppear(perform: prepare)
    }

    private func close() {
        // Closed without linking: a session signed in to along the way does not stay behind.
        guard let signIn, appState?.account == nil else { return dismiss() }
        Task {
            await signIn.abandon { dismiss() }
        }
    }

    private func prepare() {
        guard signIn == nil, let appState else { return }
        let linker = AccountLinker(services: services, appState: appState, syncCoordinator: syncCoordinator)
        signIn = AccountSignInViewModel(
            auth: services.accountAuthService,
            ageGate: .live(userService: services.userService, appState: appState),
            context: .existingUser,
            combine: { identity in
                try linker.combine(identity)
                dismiss()
            },
            onNotNow: { dismiss() }
        ) { identity in
            try await linker.link(identity)
            dismiss()
        }
    }
}
