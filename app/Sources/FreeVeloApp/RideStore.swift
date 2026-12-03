import Foundation
import VeloCore

/// A saved ride, as listed in the app.
struct SavedRide: Codable, Identifiable, Equatable {
    /// The file name without extension.
    var id: String
    var name: String
    var start: Date
    var timerSeconds: TimeInterval
    var distance: Double
    var averagePower: Int
    var averageHeartRate: Int?
    var isDemo: Bool
}

/// Rides on disk: a FIT activity file each, with a small summary beside it for the list.
struct RideStore {
    let folder: URL

    static var standard: RideStore {
        RideStore(folder: URL.applicationSupportDirectory
            .appending(path: "FreeVelo/Rides", directoryHint: .isDirectory))
    }

    func fitFile(_ id: String) -> URL {
        folder.appending(path: "\(id).fit")
    }

    private func summaryFile(_ id: String) -> URL {
        folder.appending(path: "\(id).json")
    }

    /// Writes the ride, replacing an earlier save of it, and returns its summary.
    @discardableResult
    func save(_ ride: RideActivity) throws -> SavedRide {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        // The file name says if it was a demo, so that it is not uploaded by mistake.
        let id = "\(formatter.string(from: ride.start)) "
            + WorkoutLibrary.fileStem(ride.name) + (ride.isDemo ? " (demo)" : "")
        let totals = ride.statistics
        let saved = SavedRide(
            id: id, name: ride.name, start: ride.start, timerSeconds: ride.timerSeconds,
            distance: ride.distance, averagePower: totals.averagePower,
            averageHeartRate: totals.averageHeartRate, isDemo: ride.isDemo)

        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FITActivityEncoder.encode(ride).write(to: fitFile(id), options: .atomic)
        try JSONEncoder().encode(saved).write(to: summaryFile(id), options: .atomic)
        return saved
    }

    /// Everything recorded of a listed ride, read from its FIT file.
    func load(_ ride: SavedRide) throws -> RideActivity {
        try FITActivityDecoder.decode(
            Data(contentsOf: fitFile(ride.id)), name: ride.name, isDemo: ride.isDemo)
    }

    /// The newest first.
    func list() -> [SavedRide] {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        return files
            .filter { $0.pathExtension == "json" }
            .compactMap { file -> SavedRide? in
                guard let data = try? Data(contentsOf: file),
                      let ride = try? JSONDecoder().decode(SavedRide.self, from: data),
                      FileManager.default.fileExists(atPath: fitFile(ride.id).path)
                else { return nil }
                return ride
            }
            .sorted { $0.start > $1.start }
    }

    func delete(_ id: String) throws {
        try FileManager.default.removeItem(at: fitFile(id))
        try? FileManager.default.removeItem(at: summaryFile(id))
    }
}
