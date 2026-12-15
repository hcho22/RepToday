import SwiftUI

// MARK: - Rows on Today

/// My workouts under Start (US-OW02): quiet, so Start stays the one dominant action.
struct MyWorkoutsStartRow: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.Spacing.xs) {
                Text(MyWorkoutsCopy.title)
                    .font(Theme.Typography.headline)
                    .foregroundStyle(Theme.Colors.text1)
                    .fixedSize(horizontal: false, vertical: true)
                IconView(icon: .chevr, size: 18)
                    .foregroundStyle(Theme.Colors.text3)
            }
            .frame(maxWidth: .infinity, minHeight: Theme.Spacing.minTouchTarget)
            // Capped with Start, which it is pinned beside.
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(MyWorkoutsCopy.title)
        .accessibilityHint(MyWorkoutsCopy.rowHint)
    }
}

/// My workouts on a Rest Day, where there is no Start to sit under.
struct MyWorkoutsRestDayRow: View {
    let action: () -> Void

    var body: some View {
        RowGroup {
            Button(action: action) {
                GroupRow(title: MyWorkoutsCopy.title, showsChevron: true)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(MyWorkoutsCopy.title)
            .accessibilityHint(MyWorkoutsCopy.rowHint)
        }
    }
}

// MARK: - The list

/// The saved workouts, built or Coach-written (US-OW02, US-OW03): play, edit or delete one, or build a new
/// one. Someone without Premium keeps Play and Delete; Build and Edit open the Premium screen.
struct MyWorkoutsView: View {
    let viewModel: MyWorkoutsViewModel
    let services: ServiceContainer

    /// Optional so hosted evidence surfaces can mount the list without an `AppState`.
    @Environment(AppState.self) private var appState: AppState?
    @Environment(\.dismiss) private var dismiss
    @State private var buildStep: MyWorkoutsViewModel.BuildStep?
    @State private var playback: CustomWorkoutPlayback?
    @State private var deleting: CustomWorkout?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                    if let errorMessage = viewModel.errorMessage {
                        note(errorMessage, color: Theme.Colors.danger)
                    }
                    if viewModel.workouts.isEmpty {
                        emptyState
                    } else {
                        if viewModel.access.building == .opensPremium {
                            note(MyWorkoutsCopy.lapsed)
                        }
                        ForEach(viewModel.workouts) { workout in
                            MyWorkoutCard(
                                workout: workout,
                                canEdit: viewModel.access.building != .hidden,
                                onPlay: { playback = viewModel.playback(of: workout) },
                                onEdit: { buildStep = viewModel.edit(workout) },
                                onDelete: { deleting = workout }
                            )
                        }
                        note(MyWorkoutsCopy.effect)
                    }
                }
                .screenColumn()
                .padding(.top, Theme.Spacing.sm)
                .padding(.bottom, Theme.Spacing.mlg)
            }
            .background(Theme.Colors.background)
            .safeAreaInset(edge: .bottom) {
                if viewModel.access.building != .hidden { buildBar }
            }
            .navigationTitle(MyWorkoutsCopy.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                        .tint(Theme.Colors.sun)
                }
            }
            .confirmationDialog(
                deleting.map { MyWorkoutsCopy.deleteConfirm($0.title) } ?? "",
                isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                titleVisibility: .visible,
                presenting: deleting
            ) { workout in
                Button(MyWorkoutsCopy.delete, role: .destructive) { Task { await viewModel.delete(workout) } }
                Button(MyWorkoutsCopy.cancel, role: .cancel) {}
            }
        }
        .sheet(item: $buildStep) { step in
            switch step {
            case .editor(let workout, let isNew):
                CustomWorkoutEditorView(
                    building: workout,
                    isNew: isNew,
                    library: viewModel.library,
                    injuries: viewModel.injuries,
                    trainer: viewModel.trainer,
                    onSave: { await viewModel.save($0) }
                )
            case .premium:
                PaywallView(
                    subscriptionService: services.subscriptionService,
                    premiumSessionAuthority: services.premiumSessionAuthority,
                    analyticsService: services.analyticsService,
                    entryPoint: .myWorkouts,
                    entitlements: services.premiumEntitlements,
                    isAccountLinked: services.isAccountLinked,
                    mayOfferPremium: services.mayOfferPremium
                ) { _ in
                    Task { await viewModel.load() }
                }
            }
        }
        .fullScreenCover(item: $playback) { playback in
            CustomWorkoutPlayerView(playback: playback, services: services) { completed in
                // Today rebuilds its plan around the activity this recorded.
                if completed { appState?.markPlanInputsChanged() }
            }
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            Text(MyWorkoutsCopy.emptyTitle)
                .font(Theme.Typography.cardTitle)
                .foregroundStyle(Theme.Colors.text1)
                .accessibilityAddTraits(.isHeader)
            Text(MyWorkoutsCopy.emptyBody)
                .font(Theme.Typography.callout)
                .foregroundStyle(Theme.Colors.text2)
            Text(MyWorkoutsCopy.effect)
                .font(Theme.Typography.callout)
                .foregroundStyle(Theme.Colors.text2)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
    }

    private func note(_ text: String, color: Color = Theme.Colors.text2) -> some View {
        Text(text)
            .font(Theme.Typography.footnote)
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var buildBar: some View {
        Button { buildStep = viewModel.build() } label: {
            HStack(spacing: Theme.Spacing.sm) {
                ScaledIcon(icon: .plus, size: 22, relativeTo: .headline)
                Text(MyWorkoutsCopy.build)
                    .font(Theme.Typography.button)
                    .capsuleLabelInset(MyWorkoutsCopy.build)
            }
            .frame(maxWidth: .infinity)
            .frame(minHeight: Theme.Spacing.buttonHeight)
        }
        .accentFilledButtonStyle()
        .accessibilityLabel(MyWorkoutsCopy.build)
        .screenColumn()
        .padding(.vertical, Theme.Spacing.smd)
        .background(Theme.Colors.background)
    }
}

private struct MyWorkoutCard: View {
    let workout: CustomWorkout
    let canEdit: Bool
    let onPlay: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.smd) {
            HStack(alignment: .top, spacing: Theme.Spacing.sm) {
                VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                    Text(workout.title)
                        .font(Theme.Typography.cardTitle)
                        .foregroundStyle(Theme.Colors.text1)
                    Text(MyWorkoutsCopy.summary(of: workout))
                        .font(Theme.Typography.callout)
                        .foregroundStyle(Theme.Colors.text2)
                    if workout.isCoachWritten {
                        Text(MyWorkoutsCopy.coachWritten)
                            .font(Theme.Typography.footnote)
                            .foregroundStyle(Theme.Colors.text2)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)

                Button(action: onDelete) {
                    IconView(icon: .trash, size: 22)
                        .foregroundStyle(Theme.Colors.text2)
                        .frame(width: Theme.Spacing.minTouchTarget, height: Theme.Spacing.minTouchTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Delete \(workout.title)")
                // The glyph lines up with the card's edge and title; its touch target reaches past them.
                .padding(.trailing, -11)
                .padding(.top, -8)
            }

            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: 10))
                : AnyLayout(HStackLayout(spacing: 10))
            layout {
                Button(action: onPlay) {
                    HStack(spacing: Theme.Spacing.sm) {
                        ScaledIcon(icon: .play, size: 20, relativeTo: .headline)
                        Text(MyWorkoutsCopy.play)
                            .font(Theme.Typography.button)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 48)
                }
                .accentFilledButtonStyle()
                .accessibilityLabel("Play \(workout.title)")

                if canEdit {
                    Button(action: onEdit) {
                        Text(MyWorkoutsCopy.edit)
                            .font(Theme.Typography.button)
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: 48)
                    }
                    .secondaryButtonStyle()
                    .accessibilityLabel("Edit \(workout.title)")
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
        .accessibilityElement(children: .contain)
    }
}
