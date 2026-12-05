import Foundation

/// One ride recorded both by FreeVelo, from the trainer, and by a Garmin device with a power
/// meter on the bike.
public struct PowerComparison: Codable, Equatable, Sendable {
    /// When the Garmin recording and FreeVelo's began.
    public var start: Date
    public var trainerStart: Date
    public var meter: PowerMeter
    /// The seconds compared: those with both reading at least `pedaling`.
    public var seconds: Int
    /// The power of each, summed over those seconds.
    public var trainerSum: Int
    public var meterSum: Int

    /// Below this, in watts, the pedals are taken to be still.
    private static let pedaling = 50
    /// The shortest overlap worth comparing.
    private static let shortest = 300
    /// The most the two clocks are taken to differ by, in seconds.
    private static let clockError = 20

    /// `nil` unless the two recordings overlap long enough. The offset between the clocks is
    /// the one at which the readings follow each other best.
    init?(
        meter: PowerMeter, start: Date, points: [(second: Int, power: Int?)], trainer: RideActivity
    ) {
        let own = Dictionary(
            trainer.samples.map { (Int($0.time.timeIntervalSince1970), $0.power) },
            uniquingKeysWith: { first, _ in first })
        func pairs(_ offset: Int) -> [(trainer: Int, meter: Int)] {
            points.compactMap { point in
                guard let power = point.power, let other = own[point.second + offset] else {
                    return nil
                }
                return (other, power)
            }
        }
        var best: (score: Double, pairs: [(trainer: Int, meter: Int)])?
        // The nearest offset comes first, and wins when the readings do not tell them apart.
        for offset in (-Self.clockError...Self.clockError).sorted(by: { abs($0) < abs($1) }) {
            let matched = pairs(offset)
            guard matched.count >= Self.shortest else { continue }
            let score = Self.correlation(matched)
            if score > best?.score ?? -.infinity { best = (score, matched) }
        }
        let pedaled = best?.pairs.filter {
            $0.trainer >= Self.pedaling && $0.meter >= Self.pedaling
        } ?? []
        guard pedaled.count >= Self.shortest else { return nil }
        self.meter = meter
        self.start = start
        trainerStart = trainer.start
        seconds = pedaled.count
        trainerSum = pedaled.reduce(0) { $0 + $1.trainer }
        meterSum = pedaled.reduce(0) { $0 + $1.meter }
    }

    private static func correlation(_ pairs: [(trainer: Int, meter: Int)]) -> Double {
        let count = Double(pairs.count)
        let meanX = Double(pairs.reduce(0) { $0 + $1.trainer }) / count
        let meanY = Double(pairs.reduce(0) { $0 + $1.meter }) / count
        var (xy, xx, yy) = (0.0, 0.0, 0.0)
        for pair in pairs {
            let (x, y) = (Double(pair.trainer) - meanX, Double(pair.meter) - meanY)
            xy += x * y
            xx += x * x
            yy += y * y
        }
        return xx > 0 && yy > 0 ? xy / (xx * yy).squareRoot() : 0
    }
}

/// How a meter has read against the trainer over the rides that both recorded.
public struct MeterDifference: Equatable, Sendable {
    public var meter: PowerMeter
    public var rides: Int
    public var seconds: Int
    /// How much more the meter read than the trainer, in percent.
    public var percent: Double
    /// The correction, in percent, that would bring the meter to the trainer.
    public var correction: Double { (100 / (100 + percent) - 1) * 100 }

    /// One for each meter compared within the estimate's period, weighted by time.
    public static func measured(_ comparisons: [PowerComparison], now: Date) -> [MeterDifference] {
        let earliest = now.addingTimeInterval(-Double(PowerEstimate.days) * 86400)
        return Dictionary(grouping: comparisons.filter { $0.start >= earliest }, by: \.meter)
            .map { meter, rides in
                let trainer = rides.reduce(0) { $0 + $1.trainerSum }
                let other = rides.reduce(0) { $0 + $1.meterSum }
                return MeterDifference(
                    meter: meter, rides: rides.count,
                    seconds: rides.reduce(0) { $0 + $1.seconds },
                    percent: (Double(other) / Double(trainer) - 1) * 100)
            }
            .sorted { $0.meter.key < $1.meter.key }
    }
}
