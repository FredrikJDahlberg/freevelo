#if os(macOS)
import SwiftUI
import VeloCore

/// The menu bar: every command of the main window.
struct AppCommands: Commands {
    let model: AppModel
    let screen: Screen

    private var context: MenuContext { MenuContext(model: model, screen: screen) }

    var body: some Commands {
        SidebarCommands()
        CommandGroup(replacing: .undoRedo) { UndoItems(screen: screen) }
        CommandGroup(replacing: .newItem) { FileItems(context: context) }
        CommandMenu("Workout") { WorkoutItems(context: context) }
        CommandMenu("Ride") { RideItems(context: context) }
        CommandMenu("Devices") { DeviceItems(context: context) }
    }
}

@MainActor
private struct MenuContext {
    let model: AppModel
    let screen: Screen

    /// In another window, such as Settings, keys like Space and the arrows are left to it.
    var available: Bool { screen.isMainWindowKey && !screen.isBlocked(model) }

    /// Commands on the selected workout, which is out of sight while a saved ride shows.
    var workoutAvailable: Bool { available && screen.viewedRide(model) == nil }

    func perform(_ action: () -> Void) {
        // A dialog such as a save panel runs on its own, and must be answered first.
        if NSApp.modalWindow == nil { action() }
    }
}

/// Undo and Redo: the workout editor's history while it is open, and otherwise whatever is
/// being typed in.
private struct UndoItems: View {
    let screen: Screen

    var body: some View {
        let editor = screen.draftEditor
        Button(title("Undo", editor?.undoName)) {
            if let editor { editor.undo() } else { send("undo:") }
        }
        .keyboardShortcut("z")
        .disabled(editor != nil && editor?.undoName == nil)
        Button(title("Redo", editor?.redoName)) {
            if let editor { editor.redo() } else { send("redo:") }
        }
        .keyboardShortcut("z", modifiers: [.command, .shift])
        .disabled(editor != nil && editor?.redoName == nil)
    }

    private func title(_ verb: String, _ change: String?) -> String {
        change.map { "\(verb) \($0)" } ?? verb
    }

    /// Passes the command to the focused field, as the standard menu item would.
    private func send(_ action: String) {
        NSApp.sendAction(Selector((action)), to: nil, from: nil)
    }
}

private struct FileItems: View {
    let context: MenuContext
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        let model = context.model
        Group {
            Button("New Workout…") { context.perform { context.screen.editing = .new() } }
                .keyboardShortcut("n")
            Button("Import FIT Files…") { context.perform { context.screen.importing = true } }
                .keyboardShortcut("i", modifiers: [.command, .shift])
            Divider()
            // No shortcut: ⌘E would set off a ⇧⌘E one instead of editing the workout.
            Button("Export Workout…") {
                context.perform { FileActions.export(model.engine.workout, from: model) }
            }
            .disabled(!context.workoutAvailable)
            ForEach(model.garmin.drives) { drive in
                Button("Send to \(drive.name)") {
                    context.perform {
                        FileActions.send(
                            model.engine.workout, to: drive, from: model, screen: context.screen)
                    }
                }
                .disabled(!context.workoutAvailable)
            }
            if model.garmin.drives.isEmpty {
                Button("Send to Edge") {}.disabled(true)
            }
            ForEach(model.garmin.drives.filter { $0.device.activityFolder != nil }) { drive in
                Button("Import Rides from \(drive.name)") {
                    context.perform {
                        // The result shows with the estimate, in Settings.
                        openSettings()
                        Task { await model.importRides(from: drive) }
                    }
                }
                .disabled(model.isImportingRides)
            }
            if !model.garmin.drives.contains(where: { $0.device.activityFolder != nil }) {
                Button("Import Rides from Edge") {}.disabled(true)
            }
            Button("Import Power Recorder Rides…") {
                context.perform {
                    // The result shows with the estimate, in Settings.
                    openSettings()
                    FileActions.importRecorderRides(from: model)
                }
            }
            .disabled(model.isImportingRides)
            Divider()
            rideFileItems
            Button("Show Ride Files in Finder") {
                context.perform {
                    if let ride = model.rides.first {
                        FileActions.showInFinder(ride, from: model)
                    }
                }
            }
            .disabled(model.rides.isEmpty)
        }
        .disabled(!context.available)
    }

    /// Commands on the saved ride being shown.
    @ViewBuilder
    private var rideFileItems: some View {
        let model = context.model
        let ride = context.screen.viewedRide(model)
        Group {
            Button("Export Ride…") {
                context.perform { if let ride { FileActions.export(ride, from: model) } }
            }
            Button("Show Ride in Finder") {
                context.perform { if let ride { FileActions.showInFinder(ride, from: model) } }
            }
            Button("Delete Ride…") { context.perform { context.screen.deletingRide = ride } }
        }
        .disabled(ride == nil)
    }
}

/// Commands on the selected workout.
private struct WorkoutItems: View {
    let context: MenuContext

    var body: some View {
        let model = context.model
        let workout = model.engine.workout
        let isOwn = model.isOwn(workout)
        Group {
            Button(isOwn ? "Edit Workout…" : "Edit a Copy…") {
                context.perform { context.screen.editing = .editing(workout, isOwn: isOwn) }
            }
            .keyboardShortcut("e")
            .disabled(model.engine.isActive)
            Button("Duplicate and Edit…") {
                context.perform { context.screen.editing = .copy(of: workout) }
            }
            .keyboardShortcut("d")
            Divider()
            Button("Delete Workout…") {
                context.perform { context.screen.deletingWorkout = workout }
            }
            .disabled(!isOwn || model.engine.isActive)
        }
        .disabled(!context.workoutAvailable)
    }
}

private struct RideItems: View {
    let context: MenuContext

    var body: some View {
        let model = context.model
        let engine = model.engine
        // A menu takes an arrow key even for an item that is off, so the arrows are only
        // assigned while they act. Otherwise text fields and the sidebar need them.
        let arrows = context.workoutAvailable && engine.isActive
        Group {
            Button(engine.state.startTitle) { context.perform { model.startOrPause() } }
                .keyboardShortcut(.space, modifiers: [])
                .disabled(engine.state != .running && !model.hasPowerSource)
            Group {
                Button("Previous Step") { context.perform { model.back() } }
                    .keyboardShortcut(arrows ? KeyboardShortcut(.leftArrow, modifiers: []) : nil)
                Button("Next Step") { context.perform { model.skip() } }
                    .keyboardShortcut(arrows ? KeyboardShortcut(.rightArrow, modifiers: []) : nil)
                Button("End Workout…") { context.perform { context.screen.askToEnd(model) } }
            }
            .disabled(!engine.isActive)
            Divider()
            adjustments(arrows: arrows)
            Divider()
            Picker(
                "Trainer Mode",
                selection: Binding(get: { model.controlMode }, set: { model.controlMode = $0 })
            ) {
                Text("ERG").tag(ControlMode.erg)
                Text("Resistance").tag(ControlMode.resistance)
            }
        }
        .disabled(!context.workoutAvailable)
    }

    /// As in the window, the up and down keys belong to base resistance in resistance mode, to
    /// the power on a free ride, to the demo rider's power on a demo step without a target, and
    /// otherwise to intensity.
    @ViewBuilder
    private func adjustments(arrows: Bool) -> some View {
        let model = context.model
        let resistance = model.controlMode == .resistance
        let demo = model.adjustsDemoPower
        let power = model.adjustsFreeRidePower
        let intensity = !demo && !model.isFreeRide
        adjuster("Intensity", enabled: intensity, arrows: arrows && !resistance && intensity) {
            model.adjustIntensity($0)
        }
        adjuster("Resistance", enabled: resistance, arrows: arrows && resistance) {
            model.adjustBaseGrade($0)
        }
        adjuster("Power", enabled: power, arrows: arrows && power) {
            model.adjustFreeRidePower($0)
        }
        adjuster("Demo Power", enabled: demo, arrows: arrows && demo) {
            model.adjustDemoPower($0)
        }
    }

    @ViewBuilder
    private func adjuster(
        _ name: String, enabled: Bool, arrows: Bool, adjust: @escaping (Int) -> Void
    ) -> some View {
        Button("Increase \(name)") { context.perform { adjust(1) } }
            .keyboardShortcut(arrows ? KeyboardShortcut(.upArrow, modifiers: []) : nil)
            .disabled(!enabled)
        Button("Decrease \(name)") { context.perform { adjust(-1) } }
            .keyboardShortcut(arrows ? KeyboardShortcut(.downArrow, modifiers: []) : nil)
            .disabled(!enabled)
    }
}

private struct DeviceItems: View {
    let context: MenuContext

    var body: some View {
        let model = context.model
        Group {
            Button(model.trainer.isConnected ? "Trainer Connection…" : "Connect Trainer…") {
                context.perform { context.screen.showingTrainer = true }
            }
            Button(
                model.heartRateMonitor.isConnected
                    ? "Heart Rate Connection…" : "Connect Heart Rate…"
            ) {
                context.perform { context.screen.showingHeartRate = true }
            }
            Divider()
            Toggle(
                "Demo Mode",
                isOn: Binding(
                    get: { model.demoMode },
                    set: { on in context.perform { model.setDemoMode(on) } }))
        }
        .disabled(!context.available)
    }
}
#endif
