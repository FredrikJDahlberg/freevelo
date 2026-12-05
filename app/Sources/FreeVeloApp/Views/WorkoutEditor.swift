import SwiftUI
import VeloCore

/// What to open the editor with.
@MainActor
struct EditorRequest: Identifiable {
    let id = UUID()
    /// The draft as it was when the editor opened.
    let draft: WorkoutDraft
    /// The draft being edited.
    let editor: DraftEditor
    /// The stored workout that saving overwrites, or `nil` to create a new one.
    var replacing: String?
    var notice: String?

    init(draft: WorkoutDraft, replacing: String? = nil, notice: String? = nil) {
        self.draft = draft
        editor = DraftEditor(draft)
        self.replacing = replacing
        self.notice = notice
    }

    static func new() -> EditorRequest {
        EditorRequest(draft: WorkoutDraft())
    }

    static func copy(of workout: Workout) -> EditorRequest {
        var draft = WorkoutDraft(workout)
        draft.name += " (copy)"
        return EditorRequest(draft: draft, notice: notice(for: workout))
    }

    /// Edits one of the rider's own workouts in place. Others, and files that saving would
    /// strip, are edited as copies.
    static func editing(_ workout: Workout, isOwn: Bool) -> EditorRequest {
        guard isOwn, !workout.hasUnsupportedFeatures else { return copy(of: workout) }
        return EditorRequest(draft: WorkoutDraft(workout), replacing: workout.id)
    }

    private static func notice(for workout: Workout) -> String? {
        workout.hasUnsupportedFeatures
            ? "The original file has features the editor cannot keep, such as unsupported targets "
                + "or end conditions. Saving makes a copy without them."
            : nil
    }
}

/// Builds a workout from steps and repeat blocks, much as Garmin Connect does.
struct WorkoutEditor: View {
    let model: AppModel
    let request: EditorRequest

    @Environment(\.dismiss) private var dismiss
    @State private var selected: UUID?
    @State private var confirmingDiscard = false
    @State private var saveError: String?

    private var editor: DraftEditor { request.editor }

    /// Every change goes through the editor, which records it for undo.
    private var draft: WorkoutDraft {
        get { editor.draft }
        nonmutating set { editor.draft = newValue }
    }

    /// A new workout or copy is unsaved even before it is changed, but nothing is lost with it.
    private var hasChanges: Bool { draft != request.draft }

    var body: some View {
        @Bindable var editor = editor
        return VStack(spacing: 12) {
            header
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(draft.blocks) { block in
                            BlockCard(
                                block: block, draft: $editor.draft, selected: $selected,
                                profile: model.profile)
                        }
                        DropZone(label: "Drag a step here to move it to the end") { id in
                            draft.move(id, toEndOf: nil)
                        }
                        .id("end")
                    }
                    .padding(.trailing, 4)
                }
                .onChange(of: draft.blocks.map(\.id)) { old, new in
                    // A block added at the end is brought into view.
                    if new.count > old.count, let last = new.last, !old.contains(last) {
                        withAnimation { proxy.scrollTo("end") }
                    }
                }
            }
            footer
        }
        .padding(16)
        .frame(width: 760, height: 640)
        .interactiveDismissDisabled(hasChanges)
        .confirmationDialog("Discard your changes?", isPresented: $confirmingDiscard) {
            Button("Discard Changes", role: .destructive) { dismiss() }
        }
    }

    private var header: some View {
        let workout = draft.workout(id: "preview")
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                TextField(
                    "Workout name",
                    text: Binding(get: { draft.name }, set: { draft.name = $0 }))
                    .accessibilityLabel("Workout name")
                    .textFieldStyle(.roundedBorder)
                    .font(.title2)
                if let workout {
                    Text("\(workout.hasExactDuration ? "" : "≈ ")"
                        + "\(Format.clock(workout.estimatedSeconds)) · \(workout.steps.count) steps")
                        .monospacedDigit().foregroundStyle(.secondary)
                }
            }
            if let notice = request.notice {
                Text(notice).font(.callout).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Group {
                if let workout {
                    WorkoutGraph(
                        workout: workout, profile: model.profile, showsFTP: true,
                        ftpMeter: model.meterCorrections.reference)
                } else {
                    Color.clear
                }
            }
            .frame(height: 90)
            .panel()
        }
    }

    private var footer: some View {
        HStack {
            Button("Add Step", systemImage: "plus") { selected = draft.addStep() }
            Button("Add Repeat", systemImage: "repeat") {
                draft.addRepeat()
                selected = nil
            }
            Spacer()
            if let problem = saveError ?? draft.problems.first {
                Text(problem).font(.callout).foregroundStyle(.orange).lineLimit(2)
            }
            Button("Cancel") {
                if hasChanges { confirmingDiscard = true } else { dismiss() }
            }
            .keyboardShortcut(.cancelAction)
            Button("Save", action: commitAndSave)
                .buttonStyle(.borderedProminent)
                // Return, as for any dialog's main button.
                .keyboardShortcut(.defaultAction)
                .disabled(!draft.problems.isEmpty)
                .background {
                    // A button has one shortcut, so ⌘S needs a button of its own.
                    Button("Save", action: commitAndSave)
                        .keyboardShortcut("s", modifiers: .command)
                        .disabled(!draft.problems.isEmpty)
                        .opacity(0)
                        .accessibilityHidden(true)
                }
        }
        .controlSize(.large)
    }

    /// Ends any typing first: some entries are applied only when their field loses focus,
    /// and a keyboard shortcut leaves it focused.
    private func commitAndSave() {
        NSApp.keyWindow?.makeFirstResponder(nil)
        // The field applies its entry in the next update.
        DispatchQueue.main.async(execute: save)
    }

    private func save() {
        guard draft.problems.isEmpty, let workout = draft.workout(id: "draft") else { return }
        do {
            try model.save(workout, replacing: request.replacing)
            dismiss()
        } catch {
            saveError = "Could not save: \(error.localizedDescription)"
        }
    }
}

/// A step, or a repeat block with the cards inside it.
private struct BlockCard: View {
    let block: DraftBlock
    @Binding var draft: WorkoutDraft
    @Binding var selected: UUID?
    let profile: PowerProfile

    var body: some View {
        switch block.content {
        case .step(let step): stepCard(step)
        case .repeating(let times, let children): repeatCard(times, children)
        }
    }

    private func stepCard(_ step: WorkoutStep) -> some View {
        let open = selected == block.id
        return VStack(alignment: .leading, spacing: 10) {
            header {
                RoundedRectangle(cornerRadius: 2)
                    .fill(colour(step))
                    .frame(width: 5, height: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title(step)).lineLimit(1)
                    Text(StepSummary.text(step, profile: profile))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Image(systemName: open ? "chevron.up" : "chevron.down")
                    .foregroundStyle(.secondary)
            } controls: {
                EmptyView()
            } tapped: {
                selected = open ? nil : block.id
            }
                as: {
                    CardDescription(
                        title: title(step),
                        value: StepSummary.text(step, profile: profile)
                            + (open ? ", expanded" : ", collapsed"),
                        opens: true)
                }
            if open {
                Divider()
                StepForm(
                    step: Binding(
                        get: {
                            if case .step(let current) = draft.block(block.id)?.content {
                                current
                            } else {
                                step
                            }
                        },
                        set: { draft.setStep(block.id, to: $0) }),
                    profile: profile)
            }
        }
        .padding(10)
        .background(
            Color.primary.opacity(open ? 0.12 : 0.07), in: RoundedRectangle(cornerRadius: 10))
    }

    private func title(_ step: WorkoutStep) -> String {
        step.name.isEmpty ? step.intensity.title : step.name
    }

    private func repeatCard(_ times: Int, _ children: [DraftBlock]) -> some View {
        VStack(spacing: 8) {
            header {
                Image(systemName: "repeat")
                Text("Repeat").bold()
            } controls: {
                Stepper(
                    value: Binding(
                        get: { times }, set: { draft.setRepeatCount(block.id, to: $0) }),
                    in: WorkoutDraft.repeatRange
                ) {
                    LiveField(
                        label: "Repetitions", value: Double(times),
                        range: Double(WorkoutDraft.repeatRange.lowerBound)
                            ... Double(WorkoutDraft.repeatRange.upperBound)
                    ) { draft.setRepeatCount(block.id, to: Int($0)) }
                }
                .accessibilityLabel("Repetitions")
                Text(times == 1 ? "time" : "times")
                Spacer()
            } as: {
                CardDescription(
                    title: "Repeat block",
                    value: "\(times) \(times == 1 ? "time" : "times"), "
                        + "\(children.count) \(children.count == 1 ? "item" : "items")",
                    opens: false)
            }
            ForEach(children) { child in
                // Erasing the type lets cards contain cards.
                AnyView(BlockCard(
                    block: child, draft: $draft, selected: $selected, profile: profile))
            }
            HStack {
                Button("Add Step", systemImage: "plus") {
                    selected = draft.addStep(to: block.id)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Add Step to Repeat Block")
                DropZone(label: "Drag a step here to add it to this repeat") { id in
                    draft.move(id, toEndOf: block.id)
                }
            }
        }
        .padding(10)
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.accentColor.opacity(0.6), lineWidth: 1.5))
    }

    /// What VoiceOver is told about a card.
    private struct CardDescription {
        var title: String
        var value: String
        /// True if activating it opens and closes it.
        var opens: Bool
    }

    /// The top line of a card: a summary to drag it by, its controls, and the actions on it.
    private func header(
        @ViewBuilder summary: () -> some View, @ViewBuilder controls: () -> some View,
        tapped: @escaping () -> Void = {}, as describe: () -> CardDescription
    ) -> some View {
        let description = describe()
        return HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "line.3.horizontal")
                    .foregroundStyle(.secondary)
                    .help("Drag to move")
                summary()
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: tapped)
            .draggable(block.id.uuidString)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(description.title)
            .accessibilityValue(description.value)
            .accessibilityAddTraits(description.opens ? .isButton : [])
            .accessibilityAction { tapped() }
            // Dragging is the other way into and out of a repeat block.
            .accessibilityActions {
                ForEach(
                    Array(draft.repeatBlocks.enumerated()), id: \.element.id
                ) { index, container in
                    if draft.canMove(block.id, into: container.id) {
                        Button("Move into Repeat Block \(index + 1)") {
                            draft.move(block.id, toEndOf: container.id)
                        }
                    }
                }
                if draft.parent(of: block.id) != nil {
                    Button("Move out of Repeat Block") { draft.moveOut(block.id) }
                }
            }
            controls()
            let name = description.title
            action("Move Up", of: name, "arrow.up") { draft.move(block.id, by: -1) }
            action("Move Down", of: name, "arrow.down") { draft.move(block.id, by: 1) }
            action("Duplicate", of: name, "plus.square.on.square") { draft.duplicate(block.id) }
            action("Delete", of: name, "trash") { draft.remove(block.id) }
        }
        .contentShape(Rectangle())
        // A card dropped on another goes in front of it.
        .dropDestination(for: String.self) { items, _ in
            guard let id = items.first.flatMap(UUID.init) else { return false }
            draft.move(id, before: block.id)
            return true
        }
    }

    private func action(
        _ label: String, of name: String, _ image: String, _ perform: @escaping () -> Void
    ) -> some View {
        Button(label, systemImage: image, action: perform)
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .help(label)
            // Every card has the same buttons, so VoiceOver also needs to hear which card.
            .accessibilityLabel("\(label) \(name)")
    }

    private func colour(_ step: WorkoutStep) -> Color {
        guard let power = step.power else { return .gray }
        let range = power.wattRange(profile)
        return ZoneStyle.colour(
            watts: (range.lowerBound + range.upperBound) / 2, profile: profile)
    }
}

private struct DropZone: View {
    let label: String
    let drop: (UUID) -> Void

    @State private var targeted = false

    var body: some View {
        Text(label)
            .font(.caption).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .padding(6)
            .background(
                Color.accentColor.opacity(targeted ? 0.3 : 0),
                in: RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    .foregroundStyle(.secondary.opacity(0.5)))
            .contentShape(Rectangle())
            .dropDestination(for: String.self) { items, _ in
                guard let id = items.first.flatMap(UUID.init) else { return false }
                drop(id)
                return true
            } isTargeted: { targeted = $0 }
            // Of use only when dragging. VoiceOver has actions on the cards instead.
            .accessibilityHidden(true)
    }
}
