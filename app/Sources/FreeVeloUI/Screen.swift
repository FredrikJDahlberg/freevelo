import Observation
import SwiftUI
import UniformTypeIdentifiers
import VeloCore
#if os(macOS)
import AppKit
#endif

/// What is open over the main window. The views and the menu bar share it.
@MainActor @Observable
final class Screen {
    /// True while the main window is the one in use.
    var isMainWindowKey = false
    var importing = false
    var editing: EditorRequest?
    /// The open editor's draft, for the Edit menu.
    var draftEditor: DraftEditor? { editing?.editor }
    /// True while the End question is open.
    var confirmingEnd = false
    var deletingWorkout: Workout?
    var deletingRide: SavedRide?
    /// The saved ride chosen in the sidebar, shown in place of the workout screen.
    var viewedRideID: SavedRide.ID?
    /// A workout just copied to a device, which the rider is told about.
    var sent: SentWorkout?
    var showingTrainer = false
    var showingHeartRate = false
    /// The Settings page, a sheet on the iPad; the Mac has a window for it.
    var showingSettings = false

    /// True while a sheet or a question waits for an answer, so that commands must not act.
    func isBlocked(_ model: AppModel) -> Bool {
        importing || editing != nil || confirmingEnd || deletingWorkout != nil
            || deletingRide != nil || sent != nil || model.exportOffer != nil
            || model.choosingRecorderRides
            || model.fileProblem != nil || !model.importProblems.isEmpty
            // The quit question holds the ride.
            || model.engine.isHeld
    }

    /// `nil` while the workout screen shows, as it always does during a ride.
    func viewedRide(_ model: AppModel) -> SavedRide? {
        model.isRiding ? nil : model.rides.first { $0.id == viewedRideID }
    }

    func askToEnd(_ model: AppModel) {
        // The ride must not move on, or finish, while the question is open.
        model.holdRide()
        confirmingEnd = true
    }
}

struct SentWorkout {
    var name: String
    var drive: GarminDrives.Drive
}

/// A FIT file offered to the rider to save, on the iPad, where a save panel is a sheet.
struct ExportOffer: Identifiable {
    var id: String { name }
    var name: String
    var data: Data
}

/// The document `fileExporter` writes: a FIT file already in memory.
struct FITDocument: FileDocument {
    static let fit = UTType(filenameExtension: "fit") ?? .data
    static var readableContentTypes: [UTType] { [fit] }
    var data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

/// Exporting, sending and showing files, from the sidebar and the menu bar.
@MainActor
enum FileActions {
    static func export(_ workout: Workout, from model: AppModel) {
        let name = "\(WorkoutLibrary.fileStem(workout.name)).fit"
#if os(macOS)
        let panel = NSSavePanel()
        panel.title = "Export Workout"
        panel.nameFieldStringValue = name
        panel.message = "To use it on a Garmin Edge, save it in the Edge's Garmin/NewFiles folder."
        if panel.runModal() == .OK, let url = panel.url {
            model.export(workout, to: url)
        }
#else
        model.offerExport(named: name) { model.fileData(for: workout) }
#endif
    }

    static func export(_ ride: SavedRide, from model: AppModel) {
#if os(macOS)
        let panel = NSSavePanel()
        panel.title = "Export Ride"
        panel.nameFieldStringValue = "\(ride.id).fit"
        if panel.runModal() == .OK, let url = panel.url {
            model.exportRide(ride, to: url)
        }
#else
        model.offerExport(named: "\(ride.id).fit") {
            try Data(contentsOf: model.rideStore.fitFile(ride.id))
        }
#endif
    }

    static func send(
        _ workout: Workout, to drive: GarminDrives.Drive, from model: AppModel, screen: Screen
    ) {
        if model.send(workout, to: drive) {
            screen.sent = SentWorkout(name: workout.name, drive: drive)
        }
    }

    /// Chooses rides recorded by the Power Recorder, and reads them into the power estimate.
    static func importRecorderRides(from model: AppModel) {
#if os(macOS)
        let panel = NSOpenPanel()
        panel.title = "Import Power Recorder Rides"
        panel.message = "Choose the FIT files from the Power Recorder, or a folder of them."
        panel.allowedContentTypes = [FITDocument.fit, .folder]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        if panel.runModal() == .OK {
            let urls = panel.urls
            Task { await model.importRecorderRides(urls) }
        }
#else
        model.choosingRecorderRides = true
#endif
    }

#if os(macOS)
    static func showInFinder(_ ride: SavedRide, from model: AppModel) {
        NSWorkspace.shared.activateFileViewerSelecting([model.rideStore.fitFile(ride.id)])
    }
#endif
}
