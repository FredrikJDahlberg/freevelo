import Foundation

/// One power reading from the trainer.
public struct Sample: Equatable, Sendable {
    public let time: TimeInterval
    public let power: Double
    public let cadence: Double?

    public init(time: TimeInterval, power: Double, cadence: Double?) {
        self.time = time
        self.power = power
        self.cadence = cadence
    }
}

/// How regularly packets arrive.
public struct PacketStatistics: Equatable, Sendable {
    public private(set) var count = 0
    public private(set) var first: TimeInterval?
    public private(set) var last: TimeInterval?
    private var longest: TimeInterval = 0

    public init() {}

    public mutating func add(at time: TimeInterval) {
        if let last { longest = max(longest, time - last) }
        if first == nil { first = time }
        last = time
        count += 1
    }

    /// Packets a second.
    public var rate: Double? {
        guard count > 1, let first, let last, last > first else { return nil }
        return Double(count - 1) / (last - first)
    }

    /// The longest time without a packet from `start` to `end`, counting the waits before the
    /// first packet and after the last.
    public func longestGap(from start: TimeInterval, to end: TimeInterval) -> TimeInterval {
        guard let first, let last else { return end - start }
        return max(longest, first - start, end - last)
    }
}

/// What arrives over a stretch of time: data packets and signal strength.
public struct ConnectionMonitor: Equatable, Sendable {
    public let startedAt: TimeInterval
    public private(set) var packets: [String: PacketStatistics] = [:]
    public private(set) var signals: [Int] = []

    public init(startedAt: TimeInterval) {
        self.startedAt = startedAt
    }

    public mutating func add(_ uuid: String, at time: TimeInterval) {
        packets[uuid, default: PacketStatistics()].add(at: time)
    }

    public mutating func add(signal: Int) {
        signals.append(signal)
    }
}

/// How a trainer in ERG followed a change of target, by its own readings.
public struct StepResponse: Equatable, Sendable {
    /// Seconds until the power stayed near the target; `nil` if it never did.
    public let settledAfter: TimeInterval?
    /// Mean and spread once settled, or over the last 15 s if it never settled.
    public let average: Double
    public let deviation: Double
    /// Falls to under 80 % of the target after settling.
    public let drops: Int

    static let smoothing: TimeInterval = 3
    static let holding: TimeInterval = 5

    /// How far from the target still counts as near it.
    public static func tolerance(_ target: Double) -> Double { max(10, target * 0.07) }

    /// `nil` without enough readings to say anything.
    public init?(samples: [Sample], target: Double, start: TimeInterval) {
        let samples = samples.filter { $0.time >= start }
        guard samples.count >= 5, let end = samples.last?.time, end - start >= Self.holding
        else { return nil }

        // A trailing mean, so that the unevenness of a pedal stroke does not count.
        var isNear: [Bool] = []
        var first = 0
        var sum = 0.0
        for (index, sample) in samples.enumerated() {
            sum += sample.power
            while samples[first].time < sample.time - Self.smoothing {
                sum -= samples[first].power
                first += 1
            }
            isNear.append(abs(sum / Double(index - first + 1) - target) <= Self.tolerance(target))
        }
        var settled: TimeInterval?
        var since: TimeInterval?
        for (sample, near) in zip(samples, isNear) {
            guard near else {
                since = nil
                continue
            }
            let from = since ?? sample.time
            since = from
            if sample.time - from >= Self.holding {
                settled = from
                break
            }
        }

        let steady = samples.filter { $0.time >= settled ?? (end - 15) }.map(\.power)
        let mean = steady.reduce(0, +) / Double(steady.count)
        let variance = steady.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(steady.count)
        settledAfter = settled.map { $0 - start }
        average = mean
        deviation = variance.squareRoot()

        var drops = 0
        if settled != nil {
            var isLow = false
            for power in steady {
                let low = power < target * 0.8
                if low && !isLow { drops += 1 }
                isLow = low
            }
        }
        self.drops = drops
    }
}
