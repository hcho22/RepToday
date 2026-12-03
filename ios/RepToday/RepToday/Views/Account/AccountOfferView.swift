import SwiftUI

/// The one-time sign-in offer a user who onboarded before accounts meets on their next launch (M3,
/// US-AU04). Signing in moves their history to the account in the background and the app opens as before;
/// "Skip for now" (ADR-0024) opens it just the same with everything kept on this phone, and the offer
/// never comes back by itself.
///
/// Signing in links the device (`AccountLinker`); the upload then runs whenever the phone is online.
struct AccountOfferView: View {
    @State private var signIn: AccountSignInViewModel
    private let onSkip: @MainActor () -> Void

    init(
        auth: any AccountAuthServiceProtocol,
        ageGate: AccountAgeGate,
        onCombine: @escaping @MainActor (AccountIdentity) async throws -> Void = { _ in },
        onSkip: @escaping @MainActor () -> Void = {},
        onSignedIn: @escaping @MainActor (AccountIdentity) async throws -> Void
    ) {
        self.onSkip = onSkip
        _signIn = State(initialValue: AccountSignInViewModel(auth: auth, ageGate: ageGate, context: .existingUser, combine: onCombine) { identity in
            try await onSignedIn(identity)
        })
    }

    var body: some View {
        ZStack {
            Theme.Colors.background.ignoresSafeArea()

            VStack(spacing: 0) {
                CenteringScrollView {
                    VStack(alignment: .leading, spacing: Theme.Spacing.mlg) {
                        if signIn.showsScreenHeading {
                            IconView(icon: .profile, size: 56)
                                .foregroundStyle(Theme.Colors.sun)
                                .padding(.top, Theme.Spacing.xl)

                            AccountScreenHeader(
                                title: "Keep your history",
                                text: "Rep Today can now save to your account. Sign in and everything on this \(DeviceWording.current.phone) - your plan and every session you've finished - comes with you."
                            )
                        }

                        AccountSignInPanel(viewModel: signIn)
                            .padding(.top, signIn.showsScreenHeading ? 0 : Theme.Spacing.xl)

                        if !signIn.isAboutAge { VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                            Text("Your sessions stay on this \(DeviceWording.current.phone) while they save, and you can keep training offline.")
                                .font(Theme.Typography.fieldLabel.weight(.regular))
                                .foregroundStyle(Theme.Colors.text2)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(AccountSkipCopy.explanation)
                                .font(Theme.Typography.fieldLabel.weight(.regular))
                                .foregroundStyle(Theme.Colors.text2)
                                .fixedSize(horizontal: false, vertical: true)
                            Link(destination: LegalLinks.privacyPolicy) {
                                InlineLinkLabel(title: "Privacy Policy", font: Theme.Typography.fieldLabel)
                            }
                            .accessibilityLabel("Privacy Policy")
                        } }
                    }
                    .screenColumn()
                    .padding(.bottom, Theme.Spacing.xl)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollDismissesKeyboard(.interactively)

                Group {
                    if signIn.phase == .tooYoung {
                        ContinueWithoutAccountButton(isWorking: signIn.activity == .leaving) { skip() }
                    } else {
                        AccountSkipButton(isWorking: signIn.activity == .leaving) { skip() }
                    }
                }
                    .disabled(signIn.isWorking)
                    .screenColumn()
                    .padding(.top, 10)
                    .padding(.bottom, Theme.Spacing.sm)
            }
        }
        .statusBarBacking()
    }

    private func skip() {
        Task {
            await signIn.abandon { onSkip() }
        }
    }
}

/// The words of skipping sign-in, shared by "Save your plan" and the one-time offer.
enum AccountSkipCopy {
    static let title = "Skip for now"
    static let explanation = "Not ready? Skip for now. Your plan, workouts and progress all work on this \(DeviceWording.current.phone), and you can sign in later from Profile."
    static let hint = "Uses Rep Today without an account. You can sign in later from Profile"
}

/// "Skip for now": a full-size secondary button, so it is as easy to find and press as signing in.
struct AccountSkipButton: View {
    var isWorking = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                if isWorking {
                    ProgressView().tint(Theme.Colors.text1)
                } else {
                    Text(AccountSkipCopy.title)
                        .font(Theme.Typography.button)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, Theme.Spacing.sm)
            .frame(maxWidth: .infinity, minHeight: Theme.Spacing.buttonHeight)
        }
        .secondaryButtonStyle()
        .accessibilityLabel(AccountSkipCopy.title)
        .accessibilityHint(AccountSkipCopy.hint)
    }
}

/// The title and line of an account screen.
struct AccountScreenHeader: View {
    let title: String
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .cappedDisplayFont(size: 40)
                .foregroundStyle(Theme.Colors.text1)
                .keepsWordsWhole(title)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(text)
                .font(Theme.Typography.body)
                .foregroundStyle(Theme.Colors.text2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
