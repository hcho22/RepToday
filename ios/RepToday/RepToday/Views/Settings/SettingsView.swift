import SwiftUI

/// The app's Settings screen, pushed from the Profile tab.
///
/// It exists because US-T06 needs a reachable, clearly-labelled home for the anonymous-telemetry
/// opt-out, and burying that control would defeat the point of an opt-out. It is deliberately a real
/// sectioned Settings surface rather than an inline toggle on the Profile placeholder, so a later,
/// broader Profile/Settings story **extends** it - another header and row group - rather than replacing it, which
/// is how it has grown since: Privacy (US-T06), AI Coach (US-AC04), Reminders (US-CA08), Training
/// safety (US-AC08), Workouts (US-VC01), Trainer (US-TP11), and Account (US-AD01, with Sign Out since US-SO01). Nothing else
/// about Profile changes here.
struct SettingsView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.services) private var services

    /// The account-deletion flow's view model (US-AD01/US-AD04/US-AD05). Built lazily on first use
    /// from the environment (services + `AppState`), which a `@State` default cannot capture at init.
    @State private var deletion: AccountDeletionViewModel?

    /// The sign-out flow's view model (US-SO01), built lazily on first use like `deletion`.
    @State private var signOut: AccountSignOutViewModel?

    /// The Trainer row's model (US-TP11), built on first appearance from the environment's services.
    @State private var trainerSettings: TrainerSettingsViewModel?

    /// The Focus Areas row's value (US-HO02), re-read on every appearance so a save shows on return.
    @State private var focusAreas: [FocusArea] = []

    /// Whether the sign-in sheet is showing, for someone using Rep Today without an account.
    @State private var isSignInPresented = false

    /// Whether the Premium screen is showing, opened from the Spoken coaching row.
    @State private var isPaywallPresented = false

    /// Whether the person here is under 16, so no account is offered (ADR-0026).
    @State private var isTooYoung = false

    /// How many reminders are set (US-CA08), re-read on every appearance.
    @State private var reminderCount = 0

    /// "None", "1 reminder", "2 reminders".
    static func reminderSummary(_ count: Int) -> String {
        count == 0 ? "None" : CountWording.phrase(count, singular: "reminder", plural: "reminders")
    }

    /// Production creates the deletion model lazily from the environment. Focused hosted-surface
    /// coverage can inject the same model directly so both confirmation variants are renderable
    /// without reaching a live Sign in with Apple service.
    init(deletion: AccountDeletionViewModel? = nil, trainerSettings: TrainerSettingsViewModel? = nil) {
        _deletion = State(initialValue: deletion)
        _trainerSettings = State(initialValue: trainerSettings)
    }

    var body: some View {
        @Bindable var appState = appState

        ScrollView {
            VStack(spacing: Theme.Spacing.smd) {
                GroupHeader("Privacy")
                group {
                    SwitchRow(title: Self.toggleTitle, isOn: $appState.analyticsEnabled)
                        .accessibilityLabel(Self.toggleTitle)
                        .accessibilityHint(Self.toggleHint)
                    GroupSeparator()
                    Link(destination: LegalLinks.privacyPolicy) {
                        HStack(spacing: Theme.Spacing.smd) {
                            GroupRow(title: "Privacy Policy")
                            IconView(icon: .external, size: 20)
                                .foregroundStyle(Theme.Colors.text3)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Privacy Policy")
                    .accessibilityHint("Opens Rep Today's privacy policy in your browser")
                }
                GroupFooter(Self.explanation)

                // US-AC04: the coach data disclosure, mirrored into Settings so the same facts are
                // documented where a user looks for privacy choices. It is deliberately its **own** group,
                // separate from the telemetry opt-out above - it is informational (the consent gesture is
                // the one-time acknowledgement at first coach use, and using the coach at all is the opt-in),
                // and it neither reads nor writes the telemetry flag. The footer states the same disclosure
                // the pre-use modal shows.
                GroupHeader("AI Coach")
                group {
                    GroupRow(icon: .coach, title: CoachDataDisclosureCopy.settingsRowTitle)
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel(CoachDataDisclosureCopy.settingsRowTitle)
                }
                GroupFooter(CoachDataDisclosureCopy.settingsFooter)

                // US-CA08: the training reminders the Coach or the user set, listed, editable and deletable.
                group {
                    NavigationLink {
                        RemindersView(service: services.reminders)
                    } label: {
                        GroupRow(
                            icon: .bell,
                            title: CoachReminderCopy.settingsTitle,
                            value: Self.reminderSummary(reminderCount),
                            showsChevron: true
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(CoachReminderCopy.settingsTitle)
                    .accessibilityValue(Self.reminderSummary(reminderCount))
                    .accessibilityHint("See, change or delete your training reminders")
                    .accessibilityAddTraits(.isButton)
                }
                .padding(.top, Theme.Spacing.sm)

                // US-HO02: Focus Areas, the body parts a user wants a bit more attention on. A preference, not a
                // safety filter, so it sits apart from the injury control below.
                GroupHeader("Training")
                group {
                    NavigationLink {
                        FocusAreasView(services: services)
                    } label: {
                        GroupRow(
                            icon: .focus,
                            title: FocusAreasCopy.title,
                            value: FocusAreasCopy.summary(focusAreas),
                            showsChevron: true
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(FocusAreasCopy.title)
                    .accessibilityValue(FocusAreasCopy.summary(focusAreas))
                    .accessibilityHint("Choose the body parts you want a bit more attention on")
                    .accessibilityAddTraits(.isButton)
                    GroupSeparator()
                    SwitchRow(icon: .health, title: Self.healthToggleTitle, isOn: healthSuggestionsBinding)
                        .accessibilityLabel(Self.healthToggleTitle)
                        .accessibilityHint("Turns Apple Health workout suggestions on or off")
                }
                GroupFooter(Self.healthToggleFooter)

                // US-VC01: the voice that leads a workout, for Premium. A free user's row opens the Premium
                // screen, which is the only place the voice is offered.
                GroupHeader("Workouts")
                group {
                    spokenCoachingRow
                }
                GroupFooter(SpokenCoachingCopy.settingsFooter)

                // US-AC08: the injury control - the one place an injury safety filter is set or cleared
                // after onboarding, and the destination the coach's routing offer navigates to. It is a
                // real, findable Settings row precisely because the coach must never be the thing that
                // sets it; the footer says so plainly.
                GroupHeader("Training safety")
                group {
                    NavigationLink {
                        InjuryFlagsView(services: services)
                    } label: {
                        GroupRow(icon: .shield, title: InjuryFlagsCopy.title, showsChevron: true)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(InjuryFlagsCopy.title)
                    .accessibilityHint("Choose areas Rep Today should work around in future sessions")
                }
                GroupFooter(InjuryFlagsCopy.settingsFooter)

                // US-TP11: the Trainer who demonstrates each movement, switchable at any time. Its own group
                // above Account (captain, Open Question 5), so the destructive action stays last.
                GroupHeader(TrainerChoiceCopy.settingsTitle)
                group {
                    trainerRow
                }
                GroupFooter(
                    trainerSettings?.errorMessage ?? TrainerChoiceCopy.settingsFooter,
                    color: trainerSettings?.errorMessage == nil ? Theme.Colors.text2 : Theme.Colors.danger
                )

                // US-AD01: the mandatory account-deletion path (App Store Guideline 5.1.1(v)). A
                // destructive, clearly-labelled row in its own group, so it is findable in one tap from
                // the Profile tab's Settings and never mistaken for a benign control. US-SO01 puts Sign Out
                // above it, in plain styling (decision 13), for a signed-in user.
                GroupHeader("Account")
                group {
                    if appState.account != nil {
                        signOutRow
                        GroupSeparator()
                    } else if !isTooYoung {
                        Button { isSignInPresented = true } label: {
                            GroupRow(icon: .profile, title: Self.signInTitle, showsChevron: true)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(isAccountActionRunning)
                        .accessibilityLabel(Self.signInTitle)
                        .accessibilityHint("Saves your plan and sessions to an account")
                        GroupSeparator()
                    }

                    Button(role: .destructive) {
                        let model = deletionModel()
                        Task { await model.deleteAccountTapped() }
                    } label: {
                        GroupRow(icon: .trash, title: deleteTitle, titleColor: Theme.Colors.danger)
                    }
                    .buttonStyle(.plain)
                    .disabled(isAccountActionRunning)
                    .accessibilityLabel(deleteTitle)
                    .accessibilityHint("Permanently deletes your profile and workout history")
                }
                GroupFooter(accountFooter)
            }
            .screenColumn()
            .padding(.bottom, Theme.Spacing.mlg)
        }
        // Every appearance re-reads: the player's one-time choice may have stored a Trainer while
        // Settings sat open on the Profile tab.
        .task {
            await services.refreshPremiumAccess()
            await trainerModel().load()
            let user = try? await services.userService.currentUser()
            focusAreas = user?.profile.focusAreas ?? focusAreas
            isTooYoung = AgePolicy.rulesOutAccount(user?.age(asOf: Date()))
            reminderCount = await services.reminders.reminders().count
        }
        .background(Theme.Colors.background)
        .screenTitle("Settings")
        // US-AD04: the confirmation names exactly what is destroyed and warns that deleting the
        // account does not cancel an App Store subscription. The destructive button carries
        // `role: .destructive` so it renders red and is *not* the default; `.cancel` is. The message
        // says Apple will ask only when it will (ADR-0025), resolved before the alert is presented. The warning is disclosure only: this path never mutates StoreKit state.
        .alert(
            appState.account != nil ? "Delete your account?" : "Delete your data?",
            isPresented: Binding(
                get: { deletion?.isConfirmationPresented ?? false },
                set: { deletion?.isConfirmationPresented = $0 }
            )
        ) {
            Button(deleteTitle, role: .destructive) {
                if let deletion { Task { await deletion.confirmDeletion() } }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(appState.account == nil ? Self.confirmMessageNoAccount
                : deletion?.appleAccess == .linkedToAccount ? Self.confirmMessageApple : Self.confirmMessageLocal)
        }
        // US-SO01 (decision 13): sign out only after a plain confirmation. Confirming uploads first.
        .alert(
            Self.signOutConfirmTitle,
            isPresented: Binding(
                get: { signOut?.isConfirmationPresented ?? false },
                set: { signOut?.isConfirmationPresented = $0 }
            )
        ) {
            Button(Self.signOutTitle) {
                if let signOut { Task { await signOut.confirmSignOut() } }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(appState.isAccountAgeRestricted ? AgeRulesCopy.heldSignOutMessage : Self.signOutConfirmMessage)
        }
        // Decision 14: changes the upload could not save are lost only if the user says so. Cancel
        // changes nothing and leaves them signed in.
        .alert(
            Self.unsavedWarningTitle,
            isPresented: Binding(
                get: { signOut?.isUnsavedWarningPresented ?? false },
                set: { signOut?.isUnsavedWarningPresented = $0 }
            )
        ) {
            Button(Self.signOutAnywayTitle, role: .destructive) {
                if let signOut { Task { await signOut.signOut() } }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(Self.unsavedWarningMessage)
        }
        .alert(
            Self.signOutFailureTitle,
            isPresented: Binding(
                get: { signOut?.isFailureAlertPresented ?? false },
                set: { signOut?.isFailureAlertPresented = $0 }
            )
        ) {
            Button("Try Again") {
                if let signOut { Task { await signOut.signOut() } }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(Self.signOutFailureMessage)
        }
        // An honest failure surface: if the teardown throws, the routing reset (its last step) never
        // ran, so the user is still here and onboarded. Tell them deletion did not complete rather than
        // letting the confirmation dismiss silently. The teardown is idempotent, so "Try Again" is safe.
        .alert(
            appState.account != nil ? "Couldn't delete your account" : "Couldn't delete your data",
            isPresented: Binding(
                get: { deletion?.isFailureAlertPresented ?? false },
                set: { deletion?.isFailureAlertPresented = $0 }
            )
        ) {
            Button("Try Again") {
                if let deletion { Task { await deletion.confirmDeletion() } }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(deletion?.failureMessage ?? (appState.account != nil ? Self.deleteFailureMessage : Self.deleteDataFailureMessage))
        }
        .sheet(isPresented: $isSignInPresented) { AccountSignInSheet(reason: .save) }
        .sheet(isPresented: $isPaywallPresented) {
            PaywallView(
                subscriptionService: services.subscriptionService,
                premiumSessionAuthority: services.premiumSessionAuthority,
                analyticsService: services.analyticsService,
                entryPoint: .spokenCoaching,
                entitlements: services.premiumEntitlements,
                isAccountLinked: services.isAccountLinked,
                mayOfferPremium: services.mayOfferPremium
            )
        }
    }

    @ViewBuilder
    private var spokenCoachingRow: some View {
        if services.premiumSessionAuthority.subscription.tier == .premium {
            @Bindable var appState = appState
            SwitchRow(icon: .sound, title: SpokenCoachingCopy.title, isOn: $appState.spokenCoachingEnabled)
                .accessibilityLabel(SpokenCoachingCopy.title)
                .accessibilityHint(SpokenCoachingCopy.hint)
        } else {
            Button { isPaywallPresented = true } label: {
                GroupRow(icon: .sound, title: SpokenCoachingCopy.title, value: "Premium", showsChevron: true)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(SpokenCoachingCopy.title)
            .accessibilityValue("Premium")
            .accessibilityHint("Opens Rep Today Premium")
        }
    }

    /// What the delete row and its confirm button say: the account, or - with none - the data on this phone.
    private var deleteTitle: String {
        appState.account != nil ? Self.deleteAccountTitle : Self.deleteDataTitle
    }

    /// What the Account group says under its rows.
    private var accountFooter: String {
        if appState.account != nil {
            return (appState.isAccountAgeRestricted ? AgeRulesCopy.heldSignOutFooter : Self.signOutFooter)
                + "\n\n" + Self.deleteAccountFooter
        }
        return isTooYoung ? AgeRulesCopy.noAccountNote + "\n\n" + Self.deleteDataFooter : Self.deleteDataFooter
    }

    /// Whether a sign-out or an account deletion - or its Apple lookup - is under way, which holds both Account rows still.
    private var isAccountActionRunning: Bool {
        signOut?.isBusy == true || deletion?.isResolving == true || deletion?.isDeleting == true
    }

    /// The Sign Out row (US-SO01): plain, not destructive (decision 13). While the upload or the erase
    /// runs it says so with a spinner and takes no second tap.
    private var signOutRow: some View {
        let progress = Self.signOutProgress(signOut?.phase ?? .idle)
        return Button {
            signOutModel().signOutTapped()
        } label: {
            HStack(spacing: Theme.Spacing.sm) {
                GroupRow(
                    icon: .signout,
                    title: progress ?? Self.signOutTitle,
                    titleColor: progress == nil ? Theme.Colors.text1 : Theme.Colors.text2
                )
                if progress != nil {
                    ProgressView()
                        .tint(Theme.Colors.text2)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isAccountActionRunning)
        .accessibilityLabel(Self.signOutTitle)
        .accessibilityValue(progress ?? "")
        .accessibilityHint(appState.isAccountAgeRestricted
            ? "Signs you out and keeps your Rep Today data on this \(DeviceWording.current.iPhone)"
            : "Signs you out and removes your Rep Today data from this \(DeviceWording.current.iPhone)")
    }

    /// What the Sign Out row says while it works, or `nil` when it is idle.
    static func signOutProgress(_ phase: AccountSignOutViewModel.Phase) -> String? {
        switch phase {
        case .idle: return nil
        case .uploading: return "Saving your workouts\u{2026}"
        case .signingOut: return "Signing out\u{2026}"
        }
    }

    /// The Trainer row: the effective Trainer (or "Not chosen yet") as its value, opening a menu of the
    /// two Trainers. Choosing one writes it at once; the check marks the stored Trainer.
    private var trainerRow: some View {
        let model = trainerSettings
        return Menu {
            ForEach(Trainer.allCases) { trainer in
                Button {
                    let model = trainerModel()
                    Task { await model.select(trainer) }
                } label: {
                    if model?.trainer == trainer {
                        Label { Text(trainer.displayName) } icon: { AppIcon.check.fixedImage }
                    } else {
                        Text(trainer.displayName)
                    }
                }
            }
        } label: {
            GroupRow(
                icon: .profile,
                title: TrainerChoiceCopy.settingsTitle,
                value: model.flatMap { $0.valueText.isEmpty ? nil : $0.valueText },
                showsChevron: true
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(model?.isLoaded != true || model?.isSaving == true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(TrainerChoiceCopy.settingsTitle)
        .accessibilityValue(model?.valueText ?? "")
        .accessibilityHint("Choose who demonstrates each movement")
        .accessibilityAddTraits(.isButton)
    }

    /// A group of rows: the `RowGroup` card with its 4 pt inner top and bottom padding.
    private func group<Content: View>(@ViewBuilder _ content: @escaping () -> Content) -> some View {
        RowGroup {
            VStack(spacing: 0, content: content)
                .padding(.vertical, Theme.Spacing.xs)
        }
    }

    /// The Apple Health suggestions switch (US-HO05). Turning it on records the choice and asks for read
    /// access to workouts at that moment; turning it off stops reading. HealthKit never says whether
    /// read access was granted, so the switch reflects the choice.
    private var healthSuggestionsBinding: Binding<Bool> {
        Binding(
            get: { appState.healthWorkoutSuggestionsEnabled },
            set: { enabled in
                appState.healthWorkoutSuggestionsEnabled = enabled
                if enabled {
                    Task { try? await services.healthKitService.requestWorkoutReadAuthorization() }
                }
            }
        )
    }

    static let healthToggleTitle = "Suggest Apple Health workouts"

    static let healthToggleFooter = """
        Focus areas get a bit more attention on their days. With Apple Health suggestions on, Rep Today \
        reads the workouts you record there, like runs and swims, and offers them on Today. Nothing is \
        logged until you tap Add it.
        """

    /// Builds the Trainer row's model on first use and caches it, like `deletionModel()`.
    private func trainerModel() -> TrainerSettingsViewModel {
        if let trainerSettings { return trainerSettings }
        let model = TrainerSettingsViewModel(userService: services.userService)
        trainerSettings = model
        return model
    }

    /// Builds the deletion view model on first use and caches it. `@State` cannot capture the
    /// environment at init, so it is created here from the live `services` and `AppState`.
    private func deletionModel() -> AccountDeletionViewModel {
        if let deletion { return deletion }
        let model = AccountDeletionViewModel(
            accountDeletionService: services.accountDeletionService,
            authService: services.authService,
            accountAuthService: services.accountAuthService,
            appState: appState
        )
        deletion = model
        return model
    }

    /// Builds the sign-out view model on first use and caches it, like `deletionModel()`.
    private func signOutModel() -> AccountSignOutViewModel {
        if let signOut { return signOut }
        let model = AccountSignOutViewModel(service: services.accountSignOutService, appState: appState)
        signOut = model
        return model
    }

    /// The one label the Sign Out control and its confirm button are known by - to a reader, to
    /// VoiceOver, and to the XCUITest that presses them.
    static let signOutTitle = "Sign Out"

    static let signOutConfirmTitle = "Sign out of Rep Today?"

    static let signOutConfirmMessage = """
        Your plan and workouts stay saved to your account. Signing out removes them from this \(DeviceWording.current.iPhone) \
        until you sign in again.
        """

    static let unsavedWarningTitle = "Recent workouts aren't saved"

    /// Decision 14: what is at stake, said plainly, and how to keep it.
    static let unsavedWarningMessage = """
        Your most recent workouts haven't been saved to your account yet, and signing out now will \
        lose them. To keep them, cancel and sign out once you're connected.
        """

    static let signOutAnywayTitle = "Sign Out Anyway"

    static let signOutFailureTitle = "Couldn't sign out"

    static let signOutFailureMessage = """
        Something went wrong and you may not be fully signed out. Please try again.
        """

    /// The Account section footer's first paragraph, shown with the Sign Out row.
    static let signOutFooter = """
        Signing out removes your Rep Today data from this \(DeviceWording.current.iPhone). Your account keeps it, and it comes \
        back when you sign in again.
        """

    /// The one label the Delete Account control is known by - to a reader, to VoiceOver, and to the
    /// XCUITest that presses it (US-AD01) - so they cannot drift apart.
    static let deleteAccountTitle = "Delete Account"

    /// The first-sign-in row, shown instead of Sign Out while no account is linked (ADR-0024).
    static let signInTitle = "Sign In"

    /// The delete control with no account linked: there is only the data on this phone.
    static let deleteDataTitle = "Delete My Data"

    static let deleteDataFooter = """
        Your plan and workouts are on this \(DeviceWording.current.iPhone) only. Deleting permanently removes your profile and \
        workout history from it. This can't be undone.
        """

    static let confirmMessageNoAccount = """
        This permanently deletes your profile and workout history from this \(DeviceWording.current.iPhone). This can't be undone. \
        Deleting your data does not cancel your App Store subscription.
        """

    static let deleteDataFailureMessage = """
        Something went wrong and your data may not be fully deleted. Please try again.
        """

    /// The section footer (US-AU05): the account, its server data and this device. It does not assert
    /// a Sign in with Apple link; the confirmation names that only when it applies.
    static let deleteAccountFooter = """
        Permanently deletes your account, your profile and your workout history from Rep Today's \
        servers and this device. This can't be undone.
        """

    /// The confirmation body for an account with Apple linked (US-AD04/US-AD05, ADR-0025): it says Apple
    /// asks next, and that closing Apple's sheet does not stop the deletion.
    static let confirmMessageApple = """
        This permanently deletes your Rep Today account and your profile and workout history on Rep \
        Today's servers and this device. This can't be undone. Next, Apple asks you to confirm, so Rep \
        Today's access to your Apple Account can end. If you cancel there, your account is still deleted. \
        Deleting your account does not cancel your App Store subscription.
        """

    /// The failure body for a teardown that stopped part-way on the device. Honest about what
    /// happened - the device teardown deletes durable records first and saves each step, so a
    /// late-step throw may already have removed some data - and points at the safe next action, since
    /// the teardown is idempotent and a retry completes it.
    static let deleteFailureMessage = """
        Something went wrong and your account may not be fully deleted. Please try again.
        """

    /// The failure body when deletion needs a connection: the request never left the phone, so nothing
    /// was deleted anywhere.
    static let deleteNeedsConnectionMessage = """
        Deleting your account needs a connection. Nothing was deleted - try again when you're online.
        """

    /// The failure body when there is no session the server accepts for the linked account, so it
    /// deleted nothing.
    static let deleteNeedsSignInMessage = """
        Sign in again from Profile > Account, then delete your account. Nothing was deleted.
        """

    /// The failure body when the server refused before marking anything because deletion is not
    /// available on it.
    static let deleteUnavailableMessage = """
        Account deletion isn't available right now. Nothing was deleted - please try again later.
        """

    /// The confirmation body for an account with no Apple sign-in linked.
    static let confirmMessageLocal = """
        This permanently deletes your Rep Today account and your profile and workout history on Rep \
        Today's servers and this device. This can't be undone. Deleting your account does not \
        cancel your App Store subscription.
        """

    /// The one label the toggle is known by - to a reader, to VoiceOver, and to the XCUITest suite
    /// that presses it - so the three cannot drift apart.
    static let toggleTitle = "Share anonymous usage data"

    /// What activating the switch *does*, which is what a VoiceOver hint is for. It deliberately
    /// does not restate `explanation`: that sentence is the section's footer, which VoiceOver reads
    /// once, and repeating it here would make the screen speak the whole paragraph twice in a row.
    /// State-neutral because the switch already vends its own on/off value.
    static let toggleHint = "Turns sharing anonymous usage data on or off"

    /// Honest and identity-framed, never dark-patterned: it says what is collected, what it is for,
    /// and what it is *not* tied to, without arguing the user out of turning it off.
    ///
    /// It renders as the Privacy section's **footer** - where iOS natively puts explanatory text,
    /// where VoiceOver reads it exactly once, and where it does not look like another tappable row.
    static let explanation = """
        Anonymous usage data helps us see whether Rep Today is working. It's counted against a \
        random per-install number - never your name, your email, or your device.
        """
}

#Preview {
    NavigationStack {
        SettingsView()
    }
    .environment(\.services, ServiceContainer.mock())
    .environment(AppState.preview(isOnboarded: true, selectedTab: .profile))
}
