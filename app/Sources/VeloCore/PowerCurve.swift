import Foundation

/// One ride's best efforts: all the power estimate needs of it.
public struct RideEfforts: Codable, Equatable, Sendable {
    /// Where the ride was recorded. The two measure power in different places, and read
    /// differently.
    public enum Source: String, Codable, Sendable {
        case garmin, freeVelo
        /// A phone recording one power meter, such as the Power Recorder app.
        case recorder
    }

    /// The durations, in seconds, that the power curve is fitted to.
    public static let durations = [180, 300, 480, 720, 1200]
    /// The longest gap in the data, in seconds, that does not end an effort.
    private static let longestGap = 3

    public var source: Source
    public var meter: PowerMeter
    public var start: Date
    public var timerSeconds: TimeInterval
    /// Metres. FreeVelo's distances are virtual.
    public var distance: Double
    public var normalizedPower: Int?
    /// The best average power, in watts, by duration in seconds.
    public var best: [Int: Int]

    /// `points` are power readings by the second, in order; `nil` is a reading without power.
    /// Returns `nil` if there is no power at all.
    public init?(
        source: Source, meter: PowerMeter, start: Date, timerSeconds: TimeInterval,
        distance: Double, points: [(second: Int, power: Int?)]
    ) {
        // Stretches without a pause or missing data, one value a second.
        var runs: [[Int]] = [[]]
        var previous: Int?
        for point in points {
            let gap = previous.map { point.second - $0 } ?? 1
            guard gap > 0 else { continue }
            previous = point.second
            guard let power = point.power else {
                runs.append([])
                continue
            }
            if gap > Self.longestGap { runs.append([]) }
            runs[runs.count - 1] += Array(repeating: power, count: gap > Self.longestGap ? 1 : gap)
        }
        let all = runs.flatMap { $0 }
        guard all.contains(where: { $0 > 0 }) else { return nil }

        self.source = source
        self.meter = meter
        self.start = start
        self.timerSeconds = timerSeconds
        self.distance = distance
        normalizedPower = RideStatistics.normalized(all)
        best = [:]
        for duration in Self.durations {
            for run in runs where run.count >= duration {
                var sum = run[..<duration].reduce(0, +)
                var highest = sum
                for index in duration..<run.count {
                    sum += run[index] - run[index - duration]
                    highest = max(highest, sum)
                }
                let average = Int((Double(highest) / Double(duration)).rounded())
                best[duration] = max(best[duration] ?? 0, average)
            }
        }
    }

    /// A FreeVelo ride shorter than this is left out. Its distance, being virtual, says less.
    public static let shortestFreeVeloRide: TimeInterval = 20 * 60

    /// The efforts of a ride saved by FreeVelo, or `nil` if it does not count: a demo, or short.
    public init?(_ ride: RideActivity) {
        guard !ride.isDemo, ride.timerSeconds >= Self.shortestFreeVeloRide else { return nil }
        self.init(
            source: .freeVelo, meter: .trainer, start: ride.start, timerSeconds: ride.timerSeconds,
            distance: ride.distance,
            points: ride.samples.map { (Int($0.time.timeIntervalSince1970), $0.power) })
    }
}

/// What recent rides say about the rider's FTP, from the critical power model
/// P(t) = CP + W′ / t.
public struct PowerEstimate: Equatable, Sendable {
    public struct Effort: Equatable, Sendable {
        public var duration: Int
        public var watts: Int
        public var date: Date
        public var meter: PowerMeter
    }

    public struct Curve: Equatable, Sendable {
        /// Critical power in watts.
        public var criticalPower: Double
        /// The work, in joules, that can be done above critical power.
        public var reserve: Double
        /// A rule of thumb: critical power comes out a little above FTP.
        public var ftp: Int { Int((criticalPower * 0.96).rounded()) }
    }

    public enum Outcome: Equatable, Sendable {
        /// Too few best efforts, or none short or none long enough.
        case notEnoughEfforts
        /// The efforts do not lie on a believable curve, usually as some were not all-out.
        case noFit
        /// The curve. Efforts that were not all-out make it too low, so its FTP is a floor.
        case curve(Curve)
    }

    /// How far back rides count.
    public static let days = 90
    /// A ride this long counts as long.
    static let longRide: TimeInterval = 3600
    /// A ride this long is not often ridden above `hardestShare` of FTP.
    static let veryLongRide: TimeInterval = 2 * 3600
    static let hardestShare = 0.85
    private static let believableReserve = 5000.0...35000.0
    /// The most an effort may differ from the curve, as a share of its power.
    private static let worstMiss = 0.05

    /// The best effort of each duration, shortest first.
    public var efforts: [Effort]
    public var outcome: Outcome
    /// The long rides with the highest normalized power, hardest first, at most three.
    public var longRides: [RideEfforts]
    /// True if a very long ride was ridden harder than the curve's FTP makes likely.
    public var likelyTooLow: Bool

    /// The rides that count at a given time.
    public static func recent(_ rides: [RideEfforts], now: Date) -> [RideEfforts] {
        let earliest = now.addingTimeInterval(-Double(days) * 86400)
        return rides.filter { $0.start >= earliest }.sorted { $0.start < $1.start }
    }

    public init(rides: [RideEfforts], now: Date, corrections: PowerCorrections = .init()) {
        let recent = Self.recent(rides, now: now).map(corrections.corrected)

        efforts = RideEfforts.durations.compactMap { duration in
            var best: Effort?
            for ride in recent {
                if let watts = ride.best[duration], watts > best?.watts ?? 0 {
                    best = Effort(
                        duration: duration, watts: watts, date: ride.start, meter: ride.meter)
                }
            }
            return best
        }
        outcome = Self.fit(efforts)

        let long = recent.filter { $0.timerSeconds >= Self.longRide && $0.normalizedPower != nil }
        longRides = Array(
            long.sorted { $0.normalizedPower ?? 0 > $1.normalizedPower ?? 0 }.prefix(3))
        if case .curve(let curve) = outcome {
            likelyTooLow = long.contains {
                $0.timerSeconds >= Self.veryLongRide
                    && Double($0.normalizedPower ?? 0) > Self.hardestShare * Double(curve.ftp)
            }
        } else {
            likelyTooLow = false
        }
    }

    /// The least squares line of power against 1 / duration.
    private static func fit(_ efforts: [Effort]) -> Outcome {
        guard efforts.count >= 3, let shortest = efforts.first, let longest = efforts.last,
              shortest.duration <= 300, longest.duration >= 720
        else { return .notEnoughEfforts }
        let points = efforts.map { (x: 1 / Double($0.duration), y: Double($0.watts)) }
        let count = Double(points.count)
        let meanX = points.map(\.x).reduce(0, +) / count
        let meanY = points.map(\.y).reduce(0, +) / count
        let slope = points.map { ($0.x - meanX) * ($0.y - meanY) }.reduce(0, +)
            / points.map { ($0.x - meanX) * ($0.x - meanX) }.reduce(0, +)
        let intercept = meanY - slope * meanX
        guard intercept > 0, believableReserve.contains(slope),
              points.allSatisfy({ abs($0.y - intercept - slope * $0.x) <= worstMiss * $0.y })
        else { return .noFit }
        return .curve(Curve(criticalPower: intercept, reserve: slope))
    }
}
