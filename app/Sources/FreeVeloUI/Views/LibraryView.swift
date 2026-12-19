import SwiftUI
import VeloCore

/// The sidebar: workouts to choose from, and the way to the settings.
struct LibraryView: View {
    let model: AppModel
    @Bindable var screen: Screen

    var body: some View {
        List(selection: selection) {
            Section("My Workouts") {
                ForEach(model.imported) { workout in
                    row(workout)
                        .contextMenu { menu(workout, isOwn: true) }
                        .accessibilityActions {
                            moveActions(workout, in: model.imported, move: model.moveImported)
                        }
                }
                .onMove { model.moveImported(fromOffsets: $0, toOffset: $1) }
                Button("New Workout…", systemImage: "plus") { screen.editing = .new() }
                    .buttonStyle(.borderless)
                editButton
                Button("Import FIT Files…", systemImage: "square.and.arrow.down") {
                    screen.importing = true
                }
                .buttonStyle(.borderless)
                .help("Choose workout files, or a folder such as Garmin/Workouts on an Edge")
            }
            Section("Built In") {
                ForEach(model.builtIn) { workout in
                    row(workout)
                        .contextMenu { menu(workout, isOwn: false) }
                        .accessibilityActions {
                            moveActions(workout, in: model.builtIn, move: model.moveBuiltIn)
                        }
                }
                .onMove { model.moveBuiltIn(fromOffsets: $0, toOffset: $1) }
            }
            Section("Rides") { rides }
        }
        .safeAreaInset(edge: .bottom) { settings }
        .confirmationDialog(
            "Delete “\(screen.deletingWorkout?.name ?? "")”?",
            isPresented: Binding(
                get: { screen.deletingWorkout != nil },
                set: { if !$0 { screen.deletingWorkout = nil } }),
            presenting: screen.deletingWorkout
        ) { workout in
            Button("Delete", role: .destructive) { model.remove(workout) }
        } message: { _ in
            Text("It is removed from FreeVelo. Files elsewhere, such as on an Edge, are not touched.")
        }
        .confirmationDialog(
            "Delete this ride?",
            isPresented: Binding(
                get: { screen.deletingRide != nil },
                set: { if !$0 { screen.deletingRide = nil } }),
            presenting: screen.deletingRide
        ) { ride in
            Button("Delete", role: .destructive) { model.deleteRide(ride.id) }
        } message: { ride in
            Text("\(ride.name), \(ride.start.formatted(date: .abbreviated, time: .shortened)). "
                + "This cannot be undone.")
        }
    }

    @ViewBuilder
    private var rides: some View {
        if model.rides.isEmpty {
            Text("Saved rides appear here.")
                .font(.caption).foregroundStyle(.secondary)
                .selectionDisabled()
        } else {
#if os(macOS)
            Button("Show Ride Files in Finder", systemImage: "folder") {
                FileActions.showInFinder(model.rides[0], from: model)
            }
            .buttonStyle(.borderless)
#endif
        }
        ForEach(model.rides) { ride in
            VStack(alignment: .leading, spacing: 2) {
                Text(ride.isDemo ? "\(ride.name) (demo)" : ride.name).lineLimit(1)
                Text(ride.start.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption).foregroundStyle(.secondary)
                Text(rideSummary(ride))
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(.vertical, 2)
            .accessibilityElement(children: .combine)
            .accessibilityActions {
#if os(macOS)
                Button("Show in Finder") { FileActions.showInFinder(ride, from: model) }
#endif
                Button("Export FIT File…") { FileActions.export(ride, from: model) }
                Button("Delete…") { screen.deletingRide = ride }
            }
            .tag(Self.rideTag + ride.id)
            .selectionDisabled(model.isRiding)
            .opacity(model.isRiding ? 0.4 : 1)
            .help("Select to see this ride’s details")
            .contextMenu {
#if os(macOS)
                Button("Show in Finder") { FileActions.showInFinder(ride, from: model) }
#endif
                Button("Export FIT File…") { FileActions.export(ride, from: model) }
                Divider()
                Button("Delete…", role: .destructive) { screen.deletingRide = ride }
            }
        }
    }

    private func rideSummary(_ ride: SavedRide) -> String {
        var parts = [
            Format.clock(ride.timerSeconds), Format.distance(ride.distance),
            "\(model.conversion(forRideInDemo: ride.isDemo).reference(trainer: ride.averagePower)) W",
        ]
        if let heartRate = ride.averageHeartRate { parts.append("\(heartRate) bpm") }
        return parts.joined(separator: " · ")
    }

    /// Edits the selected workout; a built-in one is edited as a copy.
    private var editButton: some View {
        let workout = model.selectedWorkout
        let isOwn = model.isOwn(workout)
        return Button(isOwn ? "Edit Workout…" : "Edit a Copy…", systemImage: "pencil") {
            screen.editing = .editing(workout, isOwn: isOwn)
        }
        .buttonStyle(.borderless)
        .disabled(model.isRiding)
        .help("Edit “\(workout.name)”")
    }

    @ViewBuilder
    private func menu(_ workout: Workout, isOwn: Bool) -> some View {
        let riding = model.isRiding && model.selectedWorkout.id == workout.id
        if isOwn {
            Button("Edit…") { screen.editing = .editing(workout, isOwn: true) }.disabled(riding)
        }
        Button("Duplicate and Edit…") { screen.editing = .copy(of: workout) }
        Button("Export FIT File…") { FileActions.export(workout, from: model) }
        ForEach(model.garmin.drives) { drive in
            Button("Send to \(drive.name)") {
                FileActions.send(workout, to: drive, from: model, screen: screen)
            }
        }
        if isOwn {
            Divider()
            Button("Delete…", role: .destructive) { screen.deletingWorkout = workout }
                .disabled(riding)
        }
    }

    /// Dragging is the way to reorder workouts; these are VoiceOver's way.
    @ViewBuilder
    private func moveActions(
        _ workout: Workout, in list: [Workout], move: @escaping (IndexSet, Int) -> Void
    ) -> some View {
        if let index = list.firstIndex(where: { $0.id == workout.id }) {
            if index > 0 {
                Button("Move Up") { move([index], index - 1) }
            }
            if index < list.count - 1 {
                Button("Move Down") { move([index], index + 2) }
            }
        }
    }

    /// Sets the rides' selection tags apart from the workouts'.
    private static let rideTag = "ride:"

    private var selection: Binding<String?> {
        Binding(
            get: { screen.viewedRide(model).map { Self.rideTag + $0.id } ?? model.selectedWorkout.id },
            set: { id in
                if let id, id.hasPrefix(Self.rideTag) {
                    screen.viewedRideID = String(id.dropFirst(Self.rideTag.count))
                } else if let workout = (model.imported + model.builtIn).first(where: { $0.id == id }) {
                    screen.viewedRideID = nil
                    if workout.id != model.selectedWorkout.id { model.select(workout) }
                }
            })
    }

    private func row(_ workout: Workout) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(workout.name).lineLimit(1)
            WorkoutGraph(workout: workout, profile: model.profile)
                .frame(height: 22)
                // The name and length below it are enough in a list.
                .accessibilityHidden(true)
            Text("\(workout.hasExactDuration ? "" : "≈ ")\(Format.minutes(workout.estimatedSeconds))")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
        .tag(workout.id)
        // The workout cannot be changed during a ride.
        .selectionDisabled(model.isRiding)
        .opacity(model.isRiding && workout.id != model.selectedWorkout.id ? 0.4 : 1)
    }

    private var settings: some View {
        VStack(spacing: 8) {
            Divider()
            HStack {
                Text("FTP \(model.profile.ftp) W · \(model.meterCorrections.reference.name)")
                Spacer()
#if os(macOS)
                SettingsLink {
                    Label("Settings", systemImage: "gearshape")
                }
                .help("FTP, power zones and rider weight (⌘,)")
#else
                Button("Settings", systemImage: "gearshape") { screen.showingSettings = true }
#endif
            }
        }
        .padding([.horizontal, .bottom], 12)
        .background(.bar)
    }
}
