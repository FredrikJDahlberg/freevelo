import Foundation

/// The best efforts of rides read from a Garmin device, kept so that the power estimate works
/// without the device.
public struct PowerHistory: Codable, Equatable, Sendable {
    public struct Report: Equatable, Sendable {
        /// Rides that now count towards the estimate.
        public var added = 0
        /// Cycling rides left out for being short.
        public var short = 0
        /// Rides left out for being before the estimate's period.
        public var old = 0
        /// Files that could not be read. They are tried again next time.
        public var failed = 0
    }

    /// A ride on a Garmin device shorter than this, in metres, is left out, such as a commute.
    public static let shortestDistance = 10_000.0

    public var rides: [RideEfforts] = []
    /// Rides that both the device and FreeVelo recorded.
    public var comparisons: [PowerComparison] = []
    /// The files already read, by name and size.
    public var seen: Set<String> = []
    /// The model of the device last read, and when.
    public var device: String?
    public var imported: Date?

    public init() {}

    /// Reads the activity files not yet seen in a device's folder, and compares them with the
    /// rides that FreeVelo recorded at the same time. Nothing is written to the device.
    public mutating func importActivities(
        from folder: URL, device name: String, now: Date, trainerRides: [RideActivity] = []
    ) throws -> Report {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
        let files = try FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)
        let earliest = now.addingTimeInterval(-Double(PowerEstimate.days) * 86400)
        var report = Report()
        for file in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
        where file.pathExtension.lowercased() == "fit" {
            let values = try? file.resourceValues(forKeys: keys)
            let key = "\(file.lastPathComponent):\(values?.fileSize ?? 0)"
            // A file last changed before the period holds no ride within it.
            if seen.contains(key) || values?.contentModificationDate ?? now < earliest { continue }
            do {
                for ride in try GarminActivity.cyclingRides(in: Data(contentsOf: file)) {
                    // However short: a ride on a trainer is the one to compare.
                    compare(ride, with: trainerRides)
                    if ride.distance < Self.shortestDistance {
                        report.short += 1
                    } else if let efforts = ride.efforts,
                              !rides.contains(where: { $0.start == efforts.start }) {
                        rides.append(efforts)
                        report.added += 1
                    }
                }
                seen.insert(key)
            } catch {
                report.failed += 1
            }
        }
        device = name
        imported = now
        return report
    }

    /// Reads files recorded by a phone from one power meter, such as the Power Recorder's. They
    /// are the rider's own, so any file is read, wherever it is. A ride counts if it lasted as
    /// long as a FreeVelo ride must, since it has no distance. It is compared with FreeVelo's
    /// rides at the same time, which measures the meter against the trainer.
    public mutating func importRecorderFiles(
        _ files: [URL], now: Date, trainerRides: [RideActivity] = []
    ) -> Report {
        let earliest = now.addingTimeInterval(-Double(PowerEstimate.days) * 86400)
        var report = Report()
        for file in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
        where file.pathExtension.lowercased() == "fit" {
            let size = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            let key = "recorder:\(file.lastPathComponent):\(size)"
            if seen.contains(key) { continue }
            do {
                for ride in try GarminActivity.cyclingRides(
                    in: Data(contentsOf: file), source: .recorder)
                {
                    if ride.start < earliest {
                        report.old += 1
                        continue
                    }
                    compare(ride, with: trainerRides)
                    guard let efforts = ride.efforts else { continue }
                    if efforts.timerSeconds < RideEfforts.shortestFreeVeloRide {
                        report.short += 1
                    } else if !rides.contains(where: { $0.start == efforts.start }) {
                        rides.append(efforts)
                        report.added += 1
                    }
                }
                seen.insert(key)
            } catch {
                report.failed += 1
            }
        }
        return report
    }

    private mutating func compare(_ ride: GarminActivity.Ride, with trainerRides: [RideActivity]) {
        guard case .onBike = ride.meter else { return }
        for trainer in trainerRides where !trainer.isDemo {
            guard !comparisons.contains(where: {
                      $0.start == ride.start && $0.trainerStart == trainer.start
                  }),
                  let comparison = PowerComparison(
                      meter: ride.meter, start: ride.start, points: ride.points, trainer: trainer)
            else { continue }
            comparisons.append(comparison)
        }
    }
}
