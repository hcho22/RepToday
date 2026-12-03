import SwiftUI
import UIKit

/// The Account screen (M3): who is signed in and how much of the device's data is on the account.
///
/// Someone using Rep Today without an account (ADR-0024) can sign in here (`AccountSignInSheet`).
/// Otherwise the one action it can offer is signing in again, when the account no longer accepts this
/// device's session; the data stays on the phone until then. Signing in to a different account than the one this phone
/// saves to is refused - two accounts' data never mix - and offers erasing this phone's data instead.
/// Premium stays with the App Store account.
struct AccountView: View {
    @Environment(\.services) private var services
    @Environment(AppState.self) private var appState
    @Environment(AccountSyncCoordinator.self) private var syncCoordinator: AccountSyncCoordinator?
    /// The profile photo, shown beside the account when one is set. Optional so hosted test surfaces
    /// without one still render.
    @Environment(ProfilePhotoModel.self) private var profilePhoto: ProfilePhotoModel?
    @State private var isSignInPresented = false
    @State private var reSignIn: AccountSignInViewModel?
    @State private var isEraseConfirmationPresented = false
    @State private var isErasing = false
    @State private var eraseFailed = false
    /// Whether the person here is under 16, so no account is offered (ADR-0025).
    @State private var isTooYoung = false

    var body: some View {
        let presentation = AccountStatusPresentation(
            account: appState.account,
            status: appState.account == nil ? .signedOut
                : appState.isAccountAgeRestricted ? .ageRestricted
                : syncCoordinator?.status ?? .localOnly,
            pendingCount: syncCoordinator?.pendingCount ?? 0,
            lastSyncedAt: syncCoordinator?.lastSyncedAt,
            migrationStage: appState.legacyMigrationStage,
            now: Date()
        )
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                card {
                    row(
                        icon: appState.account?.method == .email ? .mail : .profile,
                        photo: profilePhoto?.image,
                        title: presentation.accountLine,
                        detail: presentation.accountDetail,
                        detailIsAddress: true
                    )
                }

                card {
                    row(
                        icon: presentation.icon,
                        iconColor: presentation.icon == .check ? Theme.Colors.legs : Theme.Colors.text2,
                        title: presentation.headline,
                        detail: presentation.detail
                    )
                }

                if presentation.offersSignIn, let reSignIn {
                    AccountSignInPanel(viewModel: reSignIn)
                }

                if presentation.offersFirstSignIn && isTooYoung {
                    Text(AgeRulesCopy.noAccountNote)
                        .font(Theme.Typography.callout)
                        .foregroundStyle(Theme.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, Theme.Spacing.xs)
                        .padding(.top, Theme.Spacing.xs)
                } else if presentation.offersFirstSignIn {
                    Button { isSignInPresented = true } label: {
                        Text("Sign in")
                            .font(Theme.Typography.button)
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: Theme.Spacing.buttonHeight)
                    }
                    .accentFilledButtonStyle()
                    .accessibilityHint("Saves your plan and sessions to an account")
                }

                if presentation.offersErase {
                    eraseButton
                }

                if presentation.offersSettings {
                    NavigationLink { SettingsView() } label: {
                        Text(AgeRulesCopy.heldOpenSettings)
                            .font(Theme.Typography.button)
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: Theme.Spacing.buttonHeight)
                    }
                    .accentFilledButtonStyle()
                    .accessibilityHint("Sign out or delete your account there")
                }

                if let footer = presentation.footer, !(presentation.offersFirstSignIn && isTooYoung) {
                    Text(footer)
                        .font(Theme.Typography.callout)
                        .foregroundStyle(Theme.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, Theme.Spacing.xs)
                        .padding(.top, Theme.Spacing.xs)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .screenColumn()
            .padding(.bottom, Theme.Spacing.mlg)
        }
        .foregroundStyle(Theme.Colors.textPrimary)
        .background(Theme.Colors.background)
        .screenTitle("Account")
        .alert(AccountSignInPanel.eraseConfirmationTitle, isPresented: $isEraseConfirmationPresented) {
            Button("Erase", role: .destructive) { Task { await eraseThisDevice() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(AccountSignInPanel.eraseConfirmationMessage)
        }
        .sheet(isPresented: $isSignInPresented) { AccountSignInSheet(reason: .save) }
        .onAppear {
            if reSignIn == nil {
                let deletionService = services.accountDeletionService
                reSignIn = AccountSignInViewModel(
                    auth: services.accountAuthService,
                    ageGate: .live(userService: services.userService, appState: appState),
                    context: .existingUser,
                    eraseThisDevice: { [appState] in try await deletionService.eraseThisDevice(appState: appState) }
                ) { identity in
                    if let syncCoordinator {
                        try syncCoordinator.linkAccount(identity)
                    } else {
                        try appState.linkAccount(identity)
                    }
                }
            }
        }
        .task {
            let age = try? await services.userService.currentUser()?.age(asOf: Date())
            isTooYoung = AgePolicy.rulesOutAccount(age)
            await syncCoordinator?.syncNow()
        }
    }

    /// Erasing this phone's data, offered once the account it saves to is being deleted.
    private var eraseButton: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            Button(role: .destructive) {
                isEraseConfirmationPresented = true
            } label: {
                HStack(spacing: Theme.Spacing.smd) {
                    if isErasing {
                        ProgressView()
                            .tint(Theme.Colors.danger)
                    } else {
                        ScaledIcon(icon: .trash, size: 22, relativeTo: .headline)
                    }
                    Text("Erase this \(DeviceWording.current.phone)'s Rep Today data")
                        .font(Theme.Typography.headline)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, minHeight: Theme.Spacing.rowHeight, alignment: .leading)
                .padding(.horizontal, 18)
                .cardSurface()
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.Colors.danger)
            .disabled(isErasing)
            .accessibilityHint("Asks you to confirm first")
            if eraseFailed {
                Text("We couldn't erase this \(DeviceWording.current.phone)'s data. Please try again.")
                    .font(Theme.Typography.callout)
                    .foregroundStyle(Theme.Colors.textPrimary)
                    .padding(.horizontal, Theme.Spacing.xs)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func eraseThisDevice() async {
        isErasing = true
        eraseFailed = false
        defer { isErasing = false }
        do {
            try await services.accountDeletionService.eraseThisDevice(appState: appState)
        } catch {
            eraseFailed = true
        }
    }

    /// An icon beside a title and an optional second line, the second line aligned under the title.
    /// An address stays on one line, shortened in the middle if it must be: wrapping would hyphenate
    /// it and misstate it. VoiceOver reads it in full.
    private func row(
        icon: AppIcon, iconColor: Color = Theme.Colors.text2, photo: UIImage? = nil, title: String, detail: String?,
        detailIsAddress: Bool = false
    ) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(Theme.Typography.headline)
                    .foregroundStyle(Theme.Colors.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail, detailIsAddress {
                    Text(detail)
                        .font(Theme.Typography.callout)
                        .foregroundStyle(Theme.Colors.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .minimumScaleFactor(0.5)
                } else if let detail {
                    Text(detail)
                        .font(Theme.Typography.callout)
                        .foregroundStyle(Theme.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } icon: {
            if let photo {
                ProfileAvatar(image: photo, diameter: 40)
            } else {
                ScaledIcon(icon: icon, size: 24, relativeTo: .headline)
                    .foregroundStyle(iconColor)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            }
        }
        .labelStyle(AccountRowLabelStyle())
        .accessibilityElement(children: .combine)
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .frame(maxWidth: .infinity, minHeight: Theme.Spacing.rowHeight, alignment: .leading)
            .padding(.horizontal, 18)
            .padding(.vertical, Theme.Spacing.md)
            .cardSurface()
    }
}

/// An Account row's icon centered on its text, 14 pt from it; at accessibility text sizes the icon sits
/// above the text so the text, an address above all, keeps the row's full width.
private struct AccountRowLabelStyle: LabelStyle {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    func makeBody(configuration: Configuration) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.Spacing.sm))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 14))
        layout {
            configuration.icon
            configuration.title
        }
    }
}
