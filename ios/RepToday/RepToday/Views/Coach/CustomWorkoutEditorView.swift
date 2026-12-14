import SwiftUI

/// Edits a Custom Workout's steps, in one of two modes (US-CA05, US-OW01): swap, remove and reorder them,
/// and change sets, reps, time or rest.
///
/// - **Review** a Coach proposal. Nothing is saved - and nothing can play - until **Accept** (FR-11);
///   **Cancel** keeps the Coach's proposal as it was.
/// - **Build** a workout, or edit a saved one: also name it, add movements from the app's list and type a
///   move of one's own. **Save workout** stores it on the phone.
struct CustomWorkoutEditorView: View {
    private enum Mode {
        /// The edited workout, and whether to play it straight away.
        case review(onAccept: (CustomWorkout, Bool) -> Void)
        /// Returns whether the workout was saved.
        case build(isNew: Bool, injuries: [String], onSave: (CustomWorkout) async -> Bool)
    }

    let library: [Exercise]
    let trainer: Trainer?
    private let mode: Mode
    private let original: CustomWorkout

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var workout: CustomWorkout
    @State private var editingStep: CustomWorkoutStep?
    @State private var swappingStep: CustomWorkoutStep?
    @State private var addingMovement = false
    @State private var typedStep: CustomWorkoutStep?
    @State private var confirmsDiscard = false
    @State private var isSaving = false
    @State private var saveFailed = false
    @FocusState private var nameFocused: Bool

    /// Reviews a Coach proposal.
    init(workout: CustomWorkout, library: [Exercise], trainer: Trainer?, onAccept: @escaping (CustomWorkout, Bool) -> Void) {
        self.init(workout: workout, library: library, trainer: trainer, mode: .review(onAccept: onAccept))
    }

    /// Builds a new workout, or edits a saved one.
    init(
        building workout: CustomWorkout,
        isNew: Bool,
        library: [Exercise],
        injuries: [String],
        trainer: Trainer?,
        onSave: @escaping (CustomWorkout) async -> Bool
    ) {
        self.init(workout: workout, library: library, trainer: trainer, mode: .build(isNew: isNew, injuries: injuries, onSave: onSave))
    }

    private init(workout: CustomWorkout, library: [Exercise], trainer: Trainer?, mode: Mode) {
        _workout = State(initialValue: workout)
        original = workout
        self.library = library
        self.trainer = trainer
        self.mode = mode
    }

    private var prescriptions: [PrescribedExercise] { workout.prescriptions(library: library) }

    private var isBuilding: Bool {
        if case .build = mode { return true }
        return false
    }

    private var title: String {
        guard case .build(let isNew, _, _) = mode else { return workout.title }
        return isNew ? MyWorkoutsCopy.newTitle : MyWorkoutsCopy.editTitle
    }

    private var hasUnsavedChanges: Bool { isBuilding && workout != original }

    /// The Coach's proposal keeps at least one step, since Accept is always on. A workout being built may be
    /// emptied and refilled: Save waits for a step.
    private var minimumSteps: Int { isBuilding ? 0 : 1 }

    var body: some View {
        NavigationStack {
            List {
                if isBuilding {
                    nameSection
                } else {
                    Section {
                        Text(workout.note)
                            .font(Theme.Typography.body)
                            .foregroundStyle(Theme.Colors.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("About \(workout.estimatedMinutes) min · plays hands-free · counts like an Outside Activity")
                            .font(Theme.Typography.footnote)
                            .foregroundStyle(Theme.Colors.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .listRowBackground(Theme.Colors.surface1)
                    .listRowSeparatorTint(Theme.Colors.line)
                }

                if !workout.steps.isEmpty { stepsSection }
                if isBuilding { addSection }
            }
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.Colors.background)
            .tint(Theme.Colors.sun)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        if hasUnsavedChanges { confirmsDiscard = true } else { dismiss() }
                    }
                    .disabled(isSaving)
                    .confirmationDialog(MyWorkoutsCopy.discardTitle, isPresented: $confirmsDiscard, titleVisibility: .visible) {
                        Button(MyWorkoutsCopy.discard, role: .destructive) { dismiss() }
                        Button(MyWorkoutsCopy.keepEditing, role: .cancel) {}
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    if !workout.steps.isEmpty { EditButton() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if isBuilding { saveBar } else { acceptBar }
            }
            .sheet(item: $editingStep) { step in
                CustomWorkoutStepEditor(
                    step: step,
                    purpose: .edit(
                        canRemove: workout.steps.count > minimumSteps,
                        rewritesTypedMove: isBuilding && step.exerciseId == nil,
                        onRemove: { workout.steps.removeAll { $0.id == step.id } },
                        onSwap: { swappingStep = step }
                    ),
                    onSave: { edited in replace(edited) }
                )
            }
            .sheet(item: $swappingStep) { step in
                MovementPickerView(title: "Swap movement", movements: movements(besides: step), current: step.exerciseId, footer: pickerFooter) { exercise in
                    replace(step.swapped(to: exercise))
                }
            }
            .sheet(isPresented: $addingMovement) {
                MovementPickerView(title: MyWorkoutsCopy.addMovement, movements: movements(besides: nil), current: nil, footer: pickerFooter) { exercise in
                    append(.new(exercise))
                }
            }
            .sheet(item: $typedStep) { step in
                CustomWorkoutStepEditor(step: step, purpose: .typeMove, onSave: append)
            }
        }
        .interactiveDismissDisabled(hasUnsavedChanges || isSaving)
    }

    private var stepsSection: some View {
        Section {
            ForEach(prescriptions) { prescription in
                Button {
                    editingStep = workout.steps.first { $0.id == prescription.id }
                } label: {
                    HStack {
                        CustomWorkoutStepRow(prescription: prescription, trainer: trainer)
                        IconView(icon: .chevr, size: 18)
                            .foregroundStyle(Theme.Colors.textTertiary)
                    }
                    .frame(minHeight: Theme.Spacing.minTouchTarget)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Change sets, reps or time, or swap this movement")
                .swipeActions(edge: .leading) {
                    Button("Swap") { swappingStep = workout.steps.first { $0.id == prescription.id } }
                        .tint(Theme.Colors.accentFill)
                }
            }
            .onMove { from, to in workout.steps.move(fromOffsets: from, toOffset: to) }
            .onDelete { offsets in
                guard workout.steps.count - offsets.count >= minimumSteps else { return }
                workout.steps.remove(atOffsets: offsets)
            }
        } header: {
            Text("Steps".uppercased())
                .overlineStyle()
                .foregroundStyle(Theme.Colors.textSecondary)
                .accessibilityLabel("Steps")
        } footer: {
            Text("Tap a step to change it. Use Edit to reorder or remove steps.")
                .font(Theme.Typography.footnote)
                .foregroundStyle(Theme.Colors.textSecondary)
        }
        .listRowBackground(Theme.Colors.surface1)
        .listRowSeparatorTint(Theme.Colors.line)
    }

    // MARK: - Build

    private var nameSection: some View {
        Section {
            WorkoutNameField(placeholder: CustomWorkout.defaultTitle, text: $workout.title, limit: CustomWorkout.maxTitleLength, isFocused: $nameFocused)
                .listRowInsets(EdgeInsets())
        } header: {
            FieldLabel(MyWorkoutsCopy.nameLabel)
                .textCase(nil)
                .accessibilityHidden(true)
        } footer: {
            if !workout.steps.isEmpty {
                Text("About \(workout.estimatedMinutes) min · plays hands-free")
                    .font(Theme.Typography.footnote)
                    .foregroundStyle(Theme.Colors.textSecondary)
            }
        }
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }

    private var addSection: some View {
        Section {
            if workout.steps.count < CustomWorkout.maxSteps {
                addRow(.plus, MyWorkoutsCopy.addMovement) { addingMovement = true }
                addRow(.other, MyWorkoutsCopy.typeMove) { typedStep = .blankTyped }
            }
        } footer: {
            if workout.steps.count >= CustomWorkout.maxSteps {
                Text(MyWorkoutsCopy.full)
                    .font(Theme.Typography.footnote)
                    .foregroundStyle(Theme.Colors.textSecondary)
            }
        }
        .listRowBackground(Theme.Colors.surface1)
        .listRowSeparatorTint(Theme.Colors.line)
    }

    private func addRow(_ icon: AppIcon, _ title: String, action: @escaping () -> Void) -> some View {
        Button {
            nameFocused = false
            action()
        } label: {
            // Stacked at the accessibility sizes, so the longest word keeps the row's whole width.
            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.Spacing.xs))
                : AnyLayout(HStackLayout(spacing: Theme.Spacing.smd))
            layout {
                ScaledIcon(icon: icon, size: 22)
                    .foregroundStyle(Theme.Colors.sun)
                Text(title)
                    .font(Theme.Typography.headline)
                    .foregroundStyle(Theme.Colors.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, minHeight: Theme.Spacing.minTouchTarget, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    private var saveBar: some View {
        VStack(spacing: Theme.Spacing.sm) {
            if saveFailed {
                Text(MyWorkoutsCopy.couldNotSave)
                    .font(Theme.Typography.footnote)
                    .foregroundStyle(Theme.Colors.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button(action: save) {
                Text(MyWorkoutsCopy.save)
                    .font(Theme.Typography.button)
                    .capsuleLabelInset(MyWorkoutsCopy.save)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: Theme.Spacing.buttonHeight)
            }
            .accentFilledButtonStyle()
            .disabled(workout.steps.isEmpty || isSaving)
            .accessibilityHint(workout.steps.isEmpty ? "Add a step first" : "")
        }
        .padding(.horizontal, Theme.Spacing.screenMargin)
        .padding(.vertical, Theme.Spacing.smd)
        .background(Theme.Colors.background)
    }

    private func save() {
        guard case .build(_, _, let onSave) = mode else { return }
        isSaving = true
        saveFailed = false
        Task {
            let saved = await onSave(workout)
            isSaving = false
            if saved { dismiss() } else { saveFailed = true }
        }
    }

    /// What the movement list offers: while reviewing, every served movement; while building, only those
    /// that suit the user's injuries and may share a workout with its other steps (`MyWorkoutMovements`).
    private func movements(besides step: CustomWorkoutStep?) -> [Exercise] {
        guard case .build(_, let injuries, _) = mode else {
            return library.filter { !MovementAccess.isWithdrawn($0) && $0.equipment.isEmpty }
        }
        var others = workout
        others.steps.removeAll { $0.id == step?.id }
        return MyWorkoutMovements.offered(library: library, injuries: injuries, alongside: others.movements(library: library))
    }

    private var pickerFooter: String? { isBuilding ? MyWorkoutsCopy.listLeavesOut : nil }

    private func append(_ step: CustomWorkoutStep) {
        guard workout.steps.count < CustomWorkout.maxSteps else { return }
        workout.steps.append(step)
    }

    // MARK: - Review

    private var acceptBar: some View {
        // Side by side while both labels fit on one line; otherwise stacked, so neither wraps.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Theme.Spacing.sm) {
                acceptButton(singleLine: true)
                acceptAndPlayButton(singleLine: true)
            }
            VStack(spacing: Theme.Spacing.sm) {
                acceptAndPlayButton(singleLine: false)
                acceptButton(singleLine: false)
            }
        }
        .padding(.horizontal, Theme.Spacing.screenMargin)
        .padding(.vertical, Theme.Spacing.smd)
        .background(Theme.Colors.background)
    }

    private func acceptButton(singleLine: Bool) -> some View {
        Button {
            accept(play: false)
            dismiss()
        } label: {
            Text("Accept")
                .font(Theme.Typography.button)
                .capsuleLabelInset("Accept")
                .fixedSize(horizontal: singleLine, vertical: false)
                .frame(maxWidth: .infinity)
                .frame(minHeight: Theme.Spacing.buttonHeight)
        }
        .secondaryButtonStyle()
        .accessibilityHint("Saves this workout. It does not start yet.")
    }

    private func acceptAndPlayButton(singleLine: Bool) -> some View {
        Button {
            accept(play: true)
            dismiss()
        } label: {
            HStack(spacing: Theme.Spacing.sm) {
                ScaledIcon(icon: .play, size: 20, relativeTo: .headline)
                Text("Accept and play")
                    .fixedSize(horizontal: singleLine, vertical: false)
            }
            .font(Theme.Typography.button)
            .capsuleLabelInset("Accept and play")
            .frame(maxWidth: .infinity)
            .frame(minHeight: Theme.Spacing.buttonHeight)
        }
        .accentFilledButtonStyle()
    }

    private func accept(play: Bool) {
        guard case .review(let onAccept) = mode else { return }
        onAccept(workout, play)
    }

    private func replace(_ step: CustomWorkoutStep) {
        guard let index = workout.steps.firstIndex(where: { $0.id == step.id }) else { return }
        workout.steps[index] = step
    }
}

/// The name of a workout or a typed move: one line of at most `limit` characters, which wraps at the
/// accessibility text sizes rather than being cut short.
private struct WorkoutNameField: View {
    let placeholder: String
    @Binding var text: String
    let limit: Int
    @FocusState.Binding var isFocused: Bool

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        TextField(placeholder, text: limited, axis: dynamicTypeSize.isAccessibilitySize ? .vertical : .horizontal)
            .focused($isFocused)
            .submitLabel(.done)
            .themeInputField(isFocused: isFocused)
            .accessibilityLabel(MyWorkoutsCopy.nameLabel)
    }

    private var limited: Binding<String> {
        Binding(get: { text }, set: { entered in
            text = String(entered.filter { !$0.isNewline }.prefix(limit))
            // A wrapping field types Return as a line break instead of submitting.
            if entered.last?.isNewline == true { isFocused = false }
        })
    }
}

extension CustomWorkoutStep {
    /// What a new step starts at, before the user changes it.
    private static let newSets = 3
    private static let newRestSeconds = 30

    /// A new step of a catalog movement, at that movement's own reps or time.
    static func new(_ exercise: Exercise) -> CustomWorkoutStep {
        CustomWorkoutStep(id: UUID(), name: "", exerciseId: nil, sets: newSets, reps: nil, seconds: nil, perSide: false, restSeconds: newRestSeconds)
            .swapped(to: exercise)
    }

    /// A new step for a move the user types. It names no catalog movement, so it shows as text only.
    static var blankTyped: CustomWorkoutStep {
        CustomWorkoutStep(id: UUID(), name: "", exerciseId: nil, sets: newSets, reps: 10, seconds: nil, perSide: false, restSeconds: newRestSeconds)
    }

    /// This step done as a different catalog movement: its name, its hold or rep shape and its per-side
    /// flag follow the new movement, while sets and rest stay.
    func swapped(to exercise: Exercise) -> CustomWorkoutStep {
        var step = self
        step.name = exercise.displayName
        step.exerciseId = exercise.id
        step.perSide = exercise.isPerSide == true
        if exercise.isHold {
            step.seconds = seconds ?? exercise.defaultDurationSeconds ?? 30
            step.reps = nil
        } else {
            step.reps = reps ?? exercise.defaultReps ?? 10
            step.seconds = nil
        }
        return step
    }
}

/// Edits one step's sets, reps or time and rest. A move the user typed also has its name, reps or time, and
/// sides to set.
private struct CustomWorkoutStepEditor: View {
    enum Purpose {
        /// `rewritesTypedMove`: the step is the user's own typed move, so its name, shape and sides can change.
        case edit(canRemove: Bool, rewritesTypedMove: Bool, onRemove: () -> Void, onSwap: () -> Void)
        case typeMove
    }

    let purpose: Purpose
    let onSave: (CustomWorkoutStep) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var step: CustomWorkoutStep
    @FocusState private var nameFocused: Bool

    init(step: CustomWorkoutStep, purpose: Purpose, onSave: @escaping (CustomWorkoutStep) -> Void) {
        _step = State(initialValue: step)
        self.purpose = purpose
        self.onSave = onSave
    }

    private var isNew: Bool {
        if case .typeMove = purpose { return true }
        return false
    }

    private var isTypedMove: Bool {
        if case .edit(_, let rewritesTypedMove, _, _) = purpose { return rewritesTypedMove }
        return true
    }

    private var cleanedName: String {
        CustomWorkout.singleLineName(step.name, limit: CustomWorkout.maxTypedNameLength)
    }

    var body: some View {
        NavigationStack {
            Form {
                if isTypedMove { typedMoveSection }

                Section {
                    stepper("Sets", value: $step.sets, range: CustomWorkout.setRange, step: 1) { "\($0)" }
                    if step.isTimed {
                        stepper("Time per set", value: secondsBinding, range: CustomWorkout.secondsRange, step: 5) { "\($0) sec" }
                    } else {
                        stepper("Reps per set", value: repsBinding, range: CustomWorkout.repRange, step: 1) { "\($0)" }
                    }
                    stepper("Rest after each set", value: $step.restSeconds, range: CustomWorkout.restRange, step: 5) { "\($0) sec" }
                    if isTypedMove {
                        Toggle("Per side", isOn: $step.perSide)
                            .toggleStyle(ThemeToggleStyle())
                            .font(Theme.Typography.headline)
                            .foregroundStyle(Theme.Colors.textPrimary)
                            .frame(minHeight: Theme.Spacing.minTouchTarget)
                    }
                } header: {
                    if !isTypedMove {
                        Text(step.name)
                            .font(Theme.Typography.footnote.weight(.semibold))
                            .foregroundStyle(Theme.Colors.textSecondary)
                            .textCase(nil)
                    }
                } footer: {
                    if step.perSide {
                        Text("Per side: each set is done on both sides.")
                            .font(Theme.Typography.footnote)
                            .foregroundStyle(Theme.Colors.textSecondary)
                    }
                }
                .listRowBackground(Theme.Colors.surface1)
                .listRowSeparatorTint(Theme.Colors.line)

                if case .edit(let canRemove, _, let onRemove, let onSwap) = purpose {
                    changeSection(canRemove: canRemove, onRemove: onRemove, onSwap: onSwap)
                }
            }
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.Colors.background)
            .navigationTitle(isNew ? MyWorkoutsCopy.typeMove : "Edit step")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isNew ? "Add" : "Done") {
                        if isTypedMove { step.name = cleanedName }
                        onSave(step)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .tint(Theme.Colors.sun)
                    .disabled(isTypedMove && cleanedName.isEmpty)
                }
            }
        }
        .presentationDetents(isTypedMove ? [.large] : [.medium, .large])
        .sheetSurface()
    }

    private var typedMoveSection: some View {
        Section {
            WorkoutNameField(placeholder: "Bear crawl", text: $step.name, limit: CustomWorkout.maxTypedNameLength, isFocused: $nameFocused)
                .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: Theme.Spacing.smd, trailing: 0))
            ThemeSegmentedPicker(label: "Reps or time", options: [false, true], selection: timedBinding) { $0 ? "Time" : "Reps" }
                .listRowInsets(EdgeInsets())
        } header: {
            FieldLabel(MyWorkoutsCopy.nameLabel)
                .textCase(nil)
                .accessibilityHidden(true)
        } footer: {
            Text(MyWorkoutsCopy.typedFooter)
                .font(Theme.Typography.footnote)
                .foregroundStyle(Theme.Colors.textSecondary)
        }
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }

    private func changeSection(canRemove: Bool, onRemove: @escaping () -> Void, onSwap: @escaping () -> Void) -> some View {
        Section {
            Button {
                dismiss()
                onSwap()
            } label: {
                HStack(spacing: Theme.Spacing.smd) {
                    ScaledIcon(icon: .swap, size: 22)
                        .foregroundStyle(Theme.Colors.textSecondary)
                    Text("Swap for another movement")
                        .font(Theme.Typography.headline)
                        .foregroundStyle(Theme.Colors.textPrimary)
                }
                .frame(minHeight: Theme.Spacing.minTouchTarget)
            }
            if canRemove {
                Button(role: .destructive) {
                    onRemove()
                    dismiss()
                } label: {
                    HStack(spacing: Theme.Spacing.smd) {
                        ScaledIcon(icon: .trash, size: 22)
                        Text("Remove this step")
                            .font(Theme.Typography.headline)
                    }
                    .foregroundStyle(Theme.Colors.danger)
                    .frame(minHeight: Theme.Spacing.minTouchTarget)
                }
            }
        }
        .listRowBackground(Theme.Colors.surface1)
        .listRowSeparatorTint(Theme.Colors.line)
    }

    private var timedBinding: Binding<Bool> {
        Binding(get: { step.isTimed }, set: { timed in
            guard timed != step.isTimed else { return }
            step.seconds = timed ? 30 : nil
            step.reps = timed ? nil : 10
        })
    }

    private var repsBinding: Binding<Int> {
        Binding(get: { step.reps ?? 10 }, set: { step.reps = $0 })
    }

    private var secondsBinding: Binding<Int> {
        Binding(get: { step.seconds ?? 30 }, set: { step.seconds = $0 })
    }

    private func stepper(_ title: String, value: Binding<Int>, range: ClosedRange<Int>, step: Int, format: @escaping (Int) -> String) -> some View {
        StepRowStepper(
            title: title,
            value: format(value.wrappedValue),
            canDecrement: value.wrappedValue > range.lowerBound,
            canIncrement: value.wrappedValue < range.upperBound,
            onDecrement: { value.wrappedValue = max(range.lowerBound, value.wrappedValue - step) },
            onIncrement: { value.wrappedValue = min(range.upperBound, value.wrappedValue + step) }
        )
        .frame(minHeight: Theme.Spacing.minTouchTarget)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(format(value.wrappedValue))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: value.wrappedValue = min(range.upperBound, value.wrappedValue + step)
            case .decrement: value.wrappedValue = max(range.lowerBound, value.wrappedValue - step)
            @unknown default: break
            }
        }
    }
}

/// DESIGN's stepper for a step's value: the label, the value in Bricolage, and two 44 pt round
/// `surface2` buttons; at accessibility sizes the value and buttons move under the label so nothing
/// truncates.
private struct StepRowStepper: View {
    let title: String
    let value: String
    let canDecrement: Bool
    let canIncrement: Bool
    let onDecrement: () -> Void
    let onIncrement: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.Spacing.sm))
            : AnyLayout(HStackLayout(spacing: Theme.Spacing.smd))
        layout {
            Text(title)
                .font(Theme.Typography.headline)
                .foregroundStyle(Theme.Colors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: Theme.Spacing.smd) {
                Text(value)
                    .font(Theme.Typography.value)
                    .monospacedDigit()
                    .foregroundStyle(Theme.Colors.textPrimary)
                    .fixedSize()
                if dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 0) }
                stepButton(.minus, enabled: canDecrement, action: onDecrement)
                stepButton(.plus, enabled: canIncrement, action: onIncrement)
            }
        }
        .padding(.vertical, Theme.Spacing.xs)
    }

    private func stepButton(_ icon: AppIcon, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            IconView(icon: icon, size: 20)
                .foregroundStyle(Theme.Colors.text1)
                .frame(width: Theme.Spacing.minTouchTarget, height: Theme.Spacing.minTouchTarget)
                .background(Theme.Colors.surface2, in: Circle())
        }
        .buttonStyle(.borderless)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
    }
}

/// Picks a catalog movement to add or to swap a step to: the movements offered, searchable, grouped by
/// pattern.
private struct MovementPickerView: View {
    let title: String
    let movements: [Exercise]
    let current: String?
    /// What the list leaves out, when it does.
    let footer: String?
    let onPick: (Exercise) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var shown: [Exercise] {
        movements
            .filter { query.isEmpty || $0.displayName.localizedCaseInsensitiveContains(query) }
            .sorted { ($0.movementPattern.rawValue, $0.difficulty, $0.displayName) < ($1.movementPattern.rawValue, $1.difficulty, $1.displayName) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(shown, id: \.id) { exercise in
                        Button {
                            onPick(exercise)
                            dismiss()
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(exercise.displayName)
                                        .font(Theme.Typography.body)
                                        .foregroundStyle(Theme.Colors.textPrimary)
                                    Text(exercise.movementPattern.rawValue.capitalized)
                                        .font(Theme.Typography.footnote)
                                        .foregroundStyle(Theme.Colors.textSecondary)
                                }
                                Spacer(minLength: Theme.Spacing.sm)
                                if exercise.id == current {
                                    IconView(icon: .check, size: 20)
                                        .foregroundStyle(Theme.Colors.accent)
                                }
                            }
                            .frame(minHeight: Theme.Spacing.minTouchTarget)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(exercise.id == current ? [.isButton, .isSelected] : .isButton)
                        .listRowBackground(Theme.Colors.surface1)
                        .listRowSeparatorTint(Theme.Colors.line)
                    }
                } footer: {
                    if let footer {
                        Text(footer)
                            .font(Theme.Typography.footnote)
                            .foregroundStyle(Theme.Colors.textSecondary)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.Colors.background)
            .searchable(text: $query, prompt: "Search movements")
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}
