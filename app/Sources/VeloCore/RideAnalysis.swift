import Foundation

/// One lap of a recorded ride with its totals.
public struct LapSummary: Equatable, Sendable, Identifiable {
    /// Counting from 1.
    public var number: Int
    public var timerSeconds: TimeInterval
    public var statistics: RideStatistics

    public var id: Int { number }
}

/// How hard a ride was for a rider with a given FTP.
public struct RideLoad: Equatable, Sendable {
    /// Normalized power as a share of FTP.
    public var intensity: Double
    /// 100 is an hour at FTP.
    public var score: Int
}

extension RideActivity {
    public var lapSummaries: [LapSummary] {
        let byLap = Dictionary(grouping: samples, by: \.lap)
        return laps.enumerated().map { index, lap in
            LapSummary(
                number: index + 1, timerSeconds: lap.timerSeconds,
                statistics: RideStatistics(
                    samples: byLap[index] ?? [], timerSeconds: lap.timerSeconds,
                    distance: lap.distance))
        }
    }

    /// Seconds ridden in each of zones 1...7, one for each sample.
    public func secondsInZones(_ profile: PowerProfile) -> [Int] {
        var seconds = Array(repeating: 0, count: 7)
        for sample in samples {
            seconds[profile.zone(watts: Double(sample.power)) - 1] += 1
        }
        return seconds
    }

    /// `nil` for a ride too short to have a normalized power.
    public func load(ftp: Int) -> RideLoad? {
        guard let power = statistics.normalizedPower, ftp > 0 else { return nil }
        let intensity = Double(power) / Double(ftp)
        return RideLoad(
            intensity: intensity,
            score: Int((timerSeconds / 3600 * intensity * intensity * 100).rounded()))
    }
}
