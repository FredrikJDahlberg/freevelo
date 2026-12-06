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

/// The efforts behind the power estimate, and where the imported ones came from.
struct PowerSummary: Equatable, Sendable {
    /// As measured, before any correction.
    var rides: [RideEfforts]
    var date: Date
    var recent: [RideEfforts] { PowerEstimate.recent(rides, now: date) }
    var comparisons: [PowerComparison]
    var differences: [MeterDifference] { MeterDifference.measured(comparisons, now: date) }
    var device: String?
    var imported: Date?
}

/// Rides on disk: a FIT activity file each, with a small summary beside it for the list.
struct RideStore: Sendable {
    let folder: URL

    static var standard: RideStore {
#if os(macOS)
        RideStore(folder: URL.applicationSupportDirectory
            .appending(path: "FreeVelo/Rides", directoryHint: .isDirectory))
#else
        // In Documents, which the Files app shows, so that the rides can be copied out.
        RideStore(folder: URL.documentsDirectory
            .appending(path: "Rides", directoryHint: .isDirectory))
#endif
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

    /// Kept in a folder of its own among the rides, so a temporary store has its own too.
    private var historyFile: URL {
        folder.appending(path: "Imported/garmin.json")
    }

    /// What has been read from Garmin devices.
    func powerHistory() -> PowerHistory {
        (try? JSONDecoder().decode(PowerHistory.self, from: Data(contentsOf: historyFile)))
            ?? PowerHistory()
    }

    func save(_ history: PowerHistory) throws {
        try FileManager.default.createDirectory(
            at: historyFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(history).write(to: historyFile, options: .atomic)
    }

    /// The efforts of these saved rides and of what has been imported.
    func powerSummary(of rides: [SavedRide], now: Date) -> PowerSummary {
        let own = recent(rides, now: now, atLeast: RideEfforts.shortestFreeVeloRide)
            .compactMap(RideEfforts.init)
        let history = powerHistory()
        return PowerSummary(
            rides: own + history.rides, date: now,
            comparisons: history.comparisons, device: history.device, imported: history.imported)
    }

    /// The saved rides, other than demos, within the estimate's period.
    func recent(
        _ rides: [SavedRide], now: Date, atLeast seconds: TimeInterval = 0
    ) -> [RideActivity] {
        let earliest = now.addingTimeInterval(-Double(PowerEstimate.days) * 86400)
        return rides
            .filter { !$0.isDemo && $0.start >= earliest && $0.timerSeconds >= seconds }
            .compactMap { try? load($0) }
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
