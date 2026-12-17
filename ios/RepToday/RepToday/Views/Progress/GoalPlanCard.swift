import SwiftUI

/// Every word the Goal Plan (M5) shows or speaks, shared by the card, the picker and the tests. A plan never
/// says it failed or fell behind: a later date is only a later date.
enum GoalPlanCopy {
    static let inviteTitle = "Follow one goal"
    static let pickTitle = "Pick a goal"
    static let pickDetail = "Choose one harder move, like your first one-arm push-up, and see the rungs to it, "
        + "your next checkpoint and an estimated date."
    static let pickButton = "Pick a goal"
    static let changeButton = "Change goal"

    static let overline = "Your goal"
    static let sessionsUnchanged = "Your daily sessions stay the same with or without a goal."

    static let estimateLabel = "Estimated date"
    static let estimateNote = "An estimate from how often you train this ladder. It moves as you do."
    static func around(_ date: Date, calendar: Calendar) -> String { "Around \(day(date, calendar: calendar))" }
    static func waiting(on areas: [InjuryOption]) -> String {
        "No date while you have \(list(areas)) flagged. The Strength Phase needs every Foundation, and your sessions leave one out for now."
    }

    static let waitingOnCoreLength = "No date yet. This goal needs core work, which comes in sessions of "
        + "\(SessionAssembly.shortestCoreSessionMinutes) minutes or longer. Pick one now and then to bring it in."

    static let here = "You're here"
    static let nextCheckpoint = "Next checkpoint"
    static let goal = "Your goal"
    static let ahead = "Coming up"
    static let afterStrength = "Opens with the Strength Phase"
    static let strengthStep = "Earn the Strength Phase"

    static func pausedTitle(_ areas: [InjuryOption]) -> String {
        areas.isEmpty ? "Paused while an injury area is flagged" : "Paused while you have \(list(areas)) flagged"
    }
    static let pausedDetail = "Your sessions leave this ladder out until you switch the flag off in Settings. Your goal is kept."

    static func reachedTitle(_ name: String) -> String { "You reached \(name)" }
    static func reachedDetail(_ date: Date, calendar: Calendar) -> String {
        "You did it as your own rung on \(day(date, calendar: calendar)). You cleared the rung below, then you did this one."
    }
    static let nextGoalButton = "Pick your next goal"
    static let doneButton = "Done for now"

    static let topMoves = "Top moves"
    static let close = "Close"
    static let remove = "Remove goal"
    static let needsStrength = "Needs the Strength Phase"
    static let saveFailed = "We couldn't save that. Please try again."

    /// What still stands between the user and the Strength Phase, from the gate's own signals.
    static func missing(_ progress: PhaseProgress) -> [String] {
        var parts: [String] = []
        if progress.activeWeeks < progress.requiredWeeks {
            parts.append("Steady practice: \(progress.weeksSustained) of \(progress.requiredWeeks) weeks.")
        }
        if !progress.meetsScoreThreshold {
            parts.append("Session consistency: \(Int(progress.currentScore)), building toward \(Int(progress.scoreThreshold)). \(progress.weeklyGoalSentence)")
        }
        let foundations = progress.foundations.filter { !$0.isCleared }.map { foundation -> String in
            guard foundation.clearedLineCount > 0 else { return foundation.foundation.displayName }
            return foundation.lines.filter { !$0.isCleared }.map(\.line.spokenName).joined(separator: " and ")
        }
        if !foundations.isEmpty {
            parts.append("Foundations to clear: \(foundations.formatted(.list(type: .and))).")
        }
        return parts
    }

    private static func list(_ areas: [InjuryOption]) -> String {
        areas.map(\.label).formatted(.list(type: .and))
    }

    private static func day(_ date: Date, calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.setLocalizedDateFormatFromTemplate("MMMMdyyyy")
        return formatter.string(from: date)
    }
}

/// The Goal Plan on Progress (M5, Premium): an invitation to pick a goal, the way to it, or the moment it is
/// reached. Like the progression map it is a readout: its only controls pick, change or remove the goal, and
/// nothing on it starts or changes a session.
struct GoalPlanCard: View {
    let plan: GoalPlan?
    /// Whether any move is left to pick, so a button never opens an empty picker.
    let hasChoices: Bool
    let calendar: Calendar
    let onPick: () -> Void
    /// Removes the goal; returns whether that was saved.
    let onRemove: () async -> Bool

    @State private var removeFailed = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.md) {
            if let plan {
                switch plan.status {
                case .reached(let date): reached(plan, on: date)
                case .climbing(let estimate): climbing(plan, estimate: estimate)
                case .paused(let areas): paused(plan, areas: areas)
                }
            } else {
                CardHeader(title: GoalPlanCopy.inviteTitle, detail: "\(GoalPlanCopy.pickDetail) \(GoalPlanCopy.sessionsUnchanged)")
                pickButton(GoalPlanCopy.pickButton).accentFilledButtonStyle()
            }
        }
        .progressCard()
        .accessibilityElement(children: .contain)
    }

    // MARK: States

    @ViewBuilder
    private func climbing(_ plan: GoalPlan, estimate: GoalPlan.Estimate) -> some View {
        goalHeader(plan)
        switch estimate {
        case .around(let date):
            panel {
                Text(GoalPlanCopy.estimateLabel)
                    .font(Theme.Typography.callout.weight(.semibold))
                    .foregroundStyle(Theme.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                let around = GoalPlanCopy.around(date, calendar: calendar)
                Text(around)
                    .font(Theme.Typography.title)
                    .foregroundStyle(Theme.Colors.textPrimary)
                    .keepsWordsWhole(around)
                    .fixedSize(horizontal: false, vertical: true)
                footnote(GoalPlanCopy.estimateNote)
            }
        case .waiting(let areas):
            panel { footnote(GoalPlanCopy.waiting(on: areas)) }
        case .waitingOnCoreLength:
            panel { footnote(GoalPlanCopy.waitingOnCoreLength) }
        }
        ladder(plan)
        planFooter
    }

    @ViewBuilder
    private func paused(_ plan: GoalPlan, areas: [InjuryOption]) -> some View {
        goalHeader(plan)
        panel {
            Text(GoalPlanCopy.pausedTitle(areas))
                .font(Theme.Typography.headline)
                .foregroundStyle(Theme.Colors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            footnote(GoalPlanCopy.pausedDetail)
        }
        ladder(plan)
        planFooter
    }

    @ViewBuilder
    private func reached(_ plan: GoalPlan, on date: Date) -> some View {
        DayMarkView(mark: plan.foundation.mark, color: plan.foundation.tone.color, size: 44)
            .accessibilityHidden(true)
        CardHeader(title: GoalPlanCopy.reachedTitle(plan.goalName), detail: GoalPlanCopy.reachedDetail(date, calendar: calendar))
            .accessibilityElement(children: .combine)
        VStack(spacing: Theme.Spacing.sm) {
            if hasChoices {
                pickButton(GoalPlanCopy.nextGoalButton).accentFilledButtonStyle()
            }
            Button {
                Task { removeFailed = !(await onRemove()) }
            } label: {
                buttonLabel(GoalPlanCopy.doneButton)
            }
            .secondaryButtonStyle()
            if removeFailed {
                GroupFooter(GoalPlanCopy.saveFailed, color: Theme.Colors.danger)
            }
        }
    }

    // MARK: Parts

    private func goalHeader(_ plan: GoalPlan) -> some View {
        HStack(alignment: .center, spacing: 14) {
            DayMarkView(mark: plan.foundation.mark, color: plan.foundation.tone.color, size: 44)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(GoalPlanCopy.overline.uppercased())
                    .overlineStyle()
                    .foregroundStyle(plan.foundation.tone.color)
                Text(plan.goalName)
                    .font(Theme.Typography.title)
                    .foregroundStyle(Theme.Colors.textPrimary)
                    .keepsWordsWhole(plan.goalName)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(GoalPlanCopy.overline): \(plan.goalName)")
        .accessibilityAddTraits(.isHeader)
    }

    private func ladder(_ plan: GoalPlan) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            ForEach(plan.steps) { step in
                let isLast = step.id == plan.steps.last?.id
                switch step {
                case .rung(let rung, let isGoal, let isNext):
                    LadderRungRow(
                        rung: rung,
                        tone: plan.foundation.tone,
                        isLast: isLast,
                        planNote: Self.note(for: rung, isGoal: isGoal, isNextCheckpoint: isNext),
                        isNextCheckpoint: isNext
                    )
                case .strengthPhase(let progress, let isNext):
                    StrengthPhaseStepRow(progress: progress, tone: plan.foundation.tone, isNextCheckpoint: isNext, isLast: isLast)
                }
            }
        }
    }

    static func note(for rung: LadderRung, isGoal: Bool, isNextCheckpoint: Bool) -> String {
        let parts = [
            rung.state == .current ? GoalPlanCopy.here : nil,
            isNextCheckpoint && rung.state != .current ? GoalPlanCopy.nextCheckpoint : nil,
            isGoal ? GoalPlanCopy.goal : nil,
            rung.isLocked ? GoalPlanCopy.afterStrength : nil,
        ].compactMap { $0 }
        guard let first = parts.first else { return GoalPlanCopy.ahead }
        return parts.dropFirst().reduce(first) { "\($0) - \($1.prefix(1).lowercased() + $1.dropFirst())" }
    }

    @ViewBuilder
    private var planFooter: some View {
        footnote(GoalPlanCopy.sessionsUnchanged)
        pickButton(GoalPlanCopy.changeButton).secondaryButtonStyle()
    }

    private func pickButton(_ title: String) -> Button<some View> {
        Button(action: onPick) { buttonLabel(title) }
    }

    private func buttonLabel(_ title: String) -> some View {
        Text(title)
            .font(Theme.Typography.button)
            .multilineTextAlignment(.center)
            .capsuleLabelInset(title)
            .frame(maxWidth: .infinity)
            .frame(minHeight: Theme.Spacing.buttonHeight)
    }

    private func footnote(_ text: String) -> some View {
        Text(text)
            .font(Theme.Typography.footnote)
            .foregroundStyle(Theme.Colors.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func panel(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs, content: content)
            .padding(Theme.Spacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.Colors.surface2, in: RoundedRectangle(cornerRadius: Theme.Spacing.tileCornerRadius))
            .accessibilityElement(children: .combine)
    }
}

/// Earning the Strength Phase as a step on the plan, with what is still missing.
private struct StrengthPhaseStepRow: View {
    let progress: PhaseProgress
    let tone: DayTone
    let isNextCheckpoint: Bool
    let isLast: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            LadderRail(marker: .ahead, connector: isLast ? nil : Theme.Colors.surface3)
            VStack(alignment: .leading, spacing: 1) {
                Text(GoalPlanCopy.strengthStep)
                    .font(Theme.Typography.body.weight(.medium))
                    .foregroundStyle(Theme.Colors.textPrimary)
                if isNextCheckpoint {
                    Text(GoalPlanCopy.nextCheckpoint)
                        .font(Theme.Typography.footnote.weight(.heavy))
                        .foregroundStyle(tone.color)
                }
                ForEach(GoalPlanCopy.missing(progress), id: \.self) { line in
                    Text(line)
                        .font(Theme.Typography.footnote.weight(.medium))
                        .foregroundStyle(Theme.Colors.textSecondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.bottom, isLast ? 0 : 14)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            ([GoalPlanCopy.strengthStep + (isNextCheckpoint ? ", \(GoalPlanCopy.nextCheckpoint)." : ".")] + GoalPlanCopy.missing(progress))
                .joined(separator: " ")
        )
    }
}

// MARK: - Picker

/// Picks, changes or removes the goal. A tap saves and closes; a save that fails says so and stays open.
struct GoalPickerView: View {
    let choices: GoalChoices
    let currentGoalId: String?
    /// Saves the goal, or removes it with `nil`; returns whether that was saved.
    let save: (String?) async -> Bool

    @Environment(\.dismiss) private var dismiss
    @State private var isSaving = false
    @State private var saveFailed = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Theme.Spacing.smd) {
                    if saveFailed {
                        GroupFooter(GoalPlanCopy.saveFailed, color: Theme.Colors.danger)
                    }
                    group(GoalPlanCopy.topMoves, choices.topMoves, namesFoundation: true)
                    ForEach(StrengthFoundation.displayOrder) { foundation in
                        group(foundation.displayName, choices.others.filter { $0.foundation == foundation }, namesFoundation: false)
                    }
                    GroupFooter(GoalPlanCopy.sessionsUnchanged)
                    if currentGoalId != nil {
                        Button { commit(nil) } label: {
                            Text(GoalPlanCopy.remove)
                                .font(Theme.Typography.button)
                                .capsuleLabelInset(GoalPlanCopy.remove)
                                .frame(maxWidth: .infinity)
                                .frame(minHeight: Theme.Spacing.buttonHeight)
                        }
                        .secondaryButtonStyle()
                        .disabled(isSaving)
                        .padding(.top, Theme.Spacing.sm)
                    }
                }
                .screenColumn()
                .padding(.bottom, Theme.Spacing.mlg)
            }
            .background(Theme.Colors.background)
            .navigationTitle(GoalPlanCopy.pickTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Theme.Colors.background, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(GoalPlanCopy.pickTitle)
                        .font(Theme.Typography.headline)
                        .foregroundStyle(Theme.Colors.text1)
                        .accessibilityAddTraits(.isHeader)
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button(GoalPlanCopy.close) { dismiss() }
                        .font(Theme.Typography.headline.weight(.semibold))
                        .foregroundStyle(Theme.Colors.text2)
                        .disabled(isSaving)
                }
                .plainToolbarItemBackground()
            }
        }
        .presentationBackground(Theme.Colors.background)
        .presentationDragIndicator(.visible)
    }

    private func commit(_ exerciseId: String?) {
        isSaving = true
        saveFailed = false
        Task {
            if await save(exerciseId) { dismiss() } else { saveFailed = true }
            isSaving = false
        }
    }

    @ViewBuilder
    private func group(_ title: String, _ members: [GoalChoice], namesFoundation: Bool) -> some View {
        if !members.isEmpty {
            GroupHeader(title)
            RowGroup {
                VStack(spacing: 0) {
                    ForEach(members) { choice in
                        if choice != members.first { GroupSeparator() }
                        row(choice, namesFoundation: namesFoundation)
                    }
                }
                .padding(.vertical, Theme.Spacing.xs)
            }
        }
    }

    private func row(_ choice: GoalChoice, namesFoundation: Bool) -> some View {
        let isSelected = choice.exerciseId == currentGoalId
        let details = [
            namesFoundation ? choice.foundation.displayName : nil,
            choice.needsStrengthPhase ? GoalPlanCopy.needsStrength : nil,
            choice.pausedAreas.isEmpty ? nil : GoalPlanCopy.pausedTitle(choice.pausedAreas),
        ].compactMap { $0 }
        return Button { commit(choice.exerciseId) } label: {
            HStack(spacing: Theme.Spacing.md) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(choice.displayName)
                        .font(Theme.Typography.headline)
                        .foregroundStyle(Theme.Colors.textPrimary)
                        .keepsWordsWhole(choice.displayName)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(details, id: \.self) { detail in
                        Text(detail)
                            .font(Theme.Typography.callout)
                            .foregroundStyle(Theme.Colors.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                SelectionCheck(isSelected: isSelected)
            }
            .padding(.vertical, Theme.Spacing.smd)
            .frame(minHeight: Theme.Spacing.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isSaving)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(choice.displayName)
        .accessibilityValue(details.joined(separator: ", "))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}
