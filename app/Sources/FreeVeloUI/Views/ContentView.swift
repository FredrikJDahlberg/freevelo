import SwiftUI
import UniformTypeIdentifiers
import VeloCore

struct ContentView: View {
    @Bindable var model: AppModel
    @Bindable var screen: Screen
#if os(macOS)
    @Environment(\.controlActiveState) private var windowState
#endif

    var body: some View {
        NavigationSplitView {
            LibraryView(model: model, screen: screen)
                .navigationSplitViewColumnWidth(min: 230, ideal: 260, max: 340)
        } detail: {
            Group {
                if let ride = screen.viewedRide(model) {
                    RideDetailView(model: model, screen: screen, ride: ride)
                        .navigationTitle(ride.name)
                } else {
                    RideView(model: model, screen: screen)
                        .navigationTitle(model.selectedWorkout.name)
                }
            }
            .toolbar { toolbar }
        }
#if os(macOS)
        .onChange(of: windowState, initial: true) { _, state in
            screen.isMainWindowKey = state == .key
        }
#endif
        // Once a ride starts the workout screen stays, also after it.
        .onChange(of: model.isRiding) { _, riding in
            if riding { screen.viewedRideID = nil }
        }
#if !os(macOS)
        .sheet(isPresented: $screen.showingSettings) {
            NavigationStack {
                SettingsView(model: model)
                    .navigationTitle("Settings")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { screen.showingSettings = false }
                        }
                    }
            }
            .preferredColorScheme(.dark)
        }
#endif
        .sheet(item: $screen.editing) { request in
            WorkoutEditor(model: model, request: request)
        }
        .alert(
            "Sent to \(screen.sent?.drive.name ?? "")",
            isPresented: Binding(
                get: { screen.sent != nil }, set: { if !$0 { screen.sent = nil } }),
            presenting: screen.sent
        ) { sent in
            Button("Eject") { model.eject(sent.drive) }
                .keyboardShortcut(.defaultAction)
            Button("Keep Connected", role: .cancel) {}
        } message: { sent in
            Text("Eject the device before unplugging it. “\(sent.name)” is then among its workouts.")
        }
        .alert(
            "The file operation failed",
            isPresented: Binding(
                get: { model.fileProblem != nil },
                set: { if !$0 { model.fileProblem = nil } })
        ) {
        } message: {
            Text(model.fileProblem ?? "")
        }
        // Each dialog has a view of its own: several on one view can silence each other.
        .background {
            Color.clear.fileExporter(
                isPresented: Binding(
                    get: { model.exportOffer != nil },
                    set: { if !$0 { model.exportOffer = nil } }),
                document: FITDocument(data: model.exportOffer?.data ?? Data()),
                contentType: FITDocument.fit,
                defaultFilename: model.exportOffer?.name
            ) { result in
                if case .failure(let error) = result {
                    model.fileProblem = error.localizedDescription
                }
            }
        }
        .background {
            Color.clear.fileImporter(
                isPresented: $model.choosingRecorderRides,
                allowedContentTypes: [FITDocument.fit, .folder],
                allowsMultipleSelection: true
            ) { result in
                switch result {
                case .success(let urls): Task { await model.importRecorderRides(urls) }
                case .failure(let error): model.importProblems = [error.localizedDescription]
                }
            }
        }
        .fileImporter(
            isPresented: $screen.importing,
            allowedContentTypes: [UTType(filenameExtension: "fit") ?? .data, .folder],
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls): model.importWorkouts(urls)
            case .failure(let error): model.importProblems = [error.localizedDescription]
            }
        }
        .alert(
            "Some files were not imported",
            isPresented: Binding(
                get: { !model.importProblems.isEmpty },
                set: { if !$0 { model.importProblems = [] } })
        ) {
        } message: {
            let shown = model.importProblems.prefix(8).joined(separator: "\n")
            let hidden = model.importProblems.count - 8
            Text(hidden > 0 ? "\(shown)\n…and \(hidden) more." : shown)
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem {
            Toggle("Demo", isOn: Binding(get: { model.demoMode }, set: { model.setDemoMode($0) }))
                .toggleStyle(.button)
                .help("Ride with a simulated trainer")
        }
        ToolbarItem {
            DeviceButton(
                isPresented: $screen.showingTrainer,
                device: model.trainer, noun: "trainer", title: "Connect Trainer",
                systemImage: "antenna.radiowaves.left.and.right",
                hint: "Pedal to wake the trainer, and close other apps that are using it.",
                scan: { model.scanForTrainer() })
        }
        ToolbarItem {
            DeviceButton(
                isPresented: $screen.showingHeartRate,
                device: model.heartRateMonitor, noun: "heart rate strap",
                title: "Connect Heart Rate", systemImage: "heart",
                hint: "Wear the strap to wake it. If it is missing, close other apps and "
                    + "devices that connect to it over Bluetooth.",
                scan: { model.heartRateMonitor.startScan() })
        }
    }
}

/// A toolbar button showing a device's connection, with a popover to find and choose one.
private struct DeviceButton<Device: DeviceConnection>: View {
    @Binding var isPresented: Bool
    let device: Device
    let noun: String
    /// The button's text while nothing is connected.
    let title: String
    let systemImage: String
    let hint: String
    let scan: () -> Void

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            Label(label, systemImage: systemImage)
                .labelStyle(.titleAndIcon)
        }
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            DevicePicker(
                device: device, noun: noun, systemImage: systemImage, hint: hint,
                scan: scan, chosen: { isPresented = false })
        }
        // Also when the menu bar opens it.
        .onChange(of: isPresented) { _, shown in
            if !shown {
                device.stopScan()
            } else if !device.isConnected {
                scan()
            }
        }
    }

    private var label: String {
        switch device.state {
        case .idle: title
        case .scanning: "Searching…"
        case .connecting(let name): "Connecting to \(name)…"
        case .connected(let name): name
        }
    }
}
