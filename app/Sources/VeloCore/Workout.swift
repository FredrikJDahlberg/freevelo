import Foundation

public enum Intensity: String, Sendable {
    case warmup, active, interval, rest, recovery, cooldown, other
}

public enum StepDuration: Equatable, Sendable {
    case time(TimeInterval)
    /// Metres of virtual distance.
    case distance(Double)
    /// Lasts until the rider moves on (Garmin's lap button).
    case open
}

public enum PowerTarget: Equatable, Sendable {
    case watts(ClosedRange<Double>)
    /// Percent of FTP, so 90 means 90 %.
    case percentFTP(ClosedRange<Double>)
    /// Power zone 1...7.
    case zone(Int)

    public func wattRange(_ profile: PowerProfile) -> ClosedRange<Double> {
        switch self {
        case .watts(let range):
            range
        case .percentFTP(let range):
            profile.watts(percent: range)
        case .zone(let zone):
            profile.wattRange(zone: zone)
        }
    }
}

/// The seven power zones, as percentages of FTP.
public struct PowerZones: Equatable, Sendable {
    public static let percentLimits = 0.0...1000.0
    /// The smallest width of a zone, in percent of FTP.
    private static let minimumWidth = 1.0

    /// The defaults.
    public static let standard = PowerZones()

    /// Eight limits: where each of zones 1...7 starts, followed by where zone 7 ends.
    public private(set) var bounds: [Double] = [40, 55, 75, 90, 105, 120, 150, 180]

    public init() {}

    /// Fails unless there are eight rising limits within `percentLimits`.
    public init?(bounds: [Double]) {
        guard bounds.count == 8,
              bounds.allSatisfy(Self.percentLimits.contains),
              zip(bounds, bounds.dropFirst())
                .allSatisfy({ $1 - $0 >= Self.minimumWidth - 1e-6 })
        else { return nil }
        self.bounds = bounds
    }

    public func percentRange(_ zone: Int) -> ClosedRange<Double> {
        let index = min(max(zone, 1), 7)
        return bounds[index - 1]...bounds[index]
    }

    /// Values below zone 1 count as zone 1, and values above zone 7 as zone 7.
    public func zone(percent: Double) -> Int {
        for zone in 1...6 where percent < bounds[zone] {
            return zone
        }
        return 7
    }

    /// Moves one of the eight limits, stopping short of its neighbours.
    public mutating func setBound(_ index: Int, percent: Double) {
        guard bounds.indices.contains(index), percent.isFinite else { return }
        let lowest = index == 0
            ? Self.percentLimits.lowerBound : bounds[index - 1] + Self.minimumWidth
        let highest = index == bounds.count - 1
            ? Self.percentLimits.upperBound : bounds[index + 1] - Self.minimumWidth
        bounds[index] = min(max(percent, lowest), highest)
    }
}

/// What turns relative targets into watts: the rider's FTP and zones.
public struct PowerProfile: Equatable, Sendable {
    public static let ftpRange = 50...600

    public var ftp: Int
    public var zones: PowerZones

    public init(ftp: Int, zones: PowerZones = .standard) {
        self.ftp = ftp
        self.zones = zones
    }

    public func watts(percent: Double) -> Double {
        percent * Double(ftp) / 100
    }

    public func percent(watts: Double) -> Double {
        watts / Double(max(ftp, 1)) * 100
    }

    public func watts(percent range: ClosedRange<Double>) -> ClosedRange<Double> {
        watts(percent: range.lowerBound)...watts(percent: range.upperBound)
    }

    public func wattRange(zone: Int) -> ClosedRange<Double> {
        watts(percent: zones.percentRange(zone))
    }

    public func zone(watts: Double) -> Int {
        zones.zone(percent: percent(watts: watts))
    }
}

public enum HeartRateTarget: Equatable, Sendable {
    /// Heart rate zone 1...5.
    case zone(Int)
    case bpm(ClosedRange<Int>)
    /// Percent of maximum heart rate.
    case percentMax(ClosedRange<Int>)

    public var text: String {
        switch self {
        case .zone(let zone): "Heart rate zone \(zone)"
        case .bpm(let range): "Heart rate \(range.lowerBound)–\(range.upperBound) bpm"
        case .percentMax(let range):
            "Heart rate \(range.lowerBound)–\(range.upperBound) % of max"
        }
    }
}

public struct WorkoutStep: Equatable, Sendable {
    public var name: String
    public var duration: StepDuration
    /// `nil` means no power target: the trainer is left on a flat road, except on the built-in
    /// free ride in ERG mode.
    public var power: PowerTarget?
    /// Cadence in rpm, shown as guidance.
    public var cadence: ClosedRange<Int>?
    /// Shown as guidance; it does not control the trainer.
    public var heartRate: HeartRateTarget?
    /// The author's notes.
    public var note: String?
    public var intensity: Intensity

    public init(
        name: String, duration: StepDuration, power: PowerTarget? = nil,
        cadence: ClosedRange<Int>? = nil, heartRate: HeartRateTarget? = nil,
        note: String? = nil, intensity: Intensity = .active
    ) {
        self.name = name
        self.duration = duration
        self.power = power
        self.cadence = cadence
        self.heartRate = heartRate
        self.note = note
        self.intensity = intensity
    }

    /// The heart rate target and notes, for display.
    public var guidance: String? {
        let parts = [heartRate?.text, note].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Duration used for graphs and totals. Distance steps assume 30 km/h, open steps 5 minutes.
    public var estimatedSeconds: TimeInterval {
        switch duration {
        case .time(let seconds): seconds
        case .distance(let metres): metres / (30 / 3.6)
        case .open: 300
        }
    }
}

/// A step, or a block of steps that is repeated.
public enum WorkoutBlock: Equatable, Sendable {
    case step(WorkoutStep)
    case repeating(times: Int, [WorkoutBlock])

    /// The steps in the order they are ridden.
    public var expanded: [WorkoutStep] {
        switch self {
        case .step(let step):
            [step]
        case .repeating(let times, let blocks):
            Array(Array(repeating: blocks.flatMap(\.expanded), count: max(times, 0)).joined())
        }
    }
}

public struct Workout: Equatable, Identifiable, Sendable {
    /// More steps than this, counting every repetition, are refused.
    public static let maximumSteps = 1000

    public let id: String
    public let name: String
    /// The structure as written, with repeat blocks.
    public let blocks: [WorkoutBlock]
    /// The steps as ridden, with repeat blocks expanded.
    public let steps: [WorkoutStep]
    /// True if the source file had features that would be lost by saving it again.
    public let hasUnsupportedFeatures: Bool

    public init(
        id: String, name: String, blocks: [WorkoutBlock], hasUnsupportedFeatures: Bool = false
    ) {
        self.id = id
        self.name = name
        self.blocks = blocks
        self.steps = blocks.flatMap(\.expanded)
        self.hasUnsupportedFeatures = hasUnsupportedFeatures
    }

    public init(id: String, name: String, steps: [WorkoutStep]) {
        self.init(id: id, name: name, blocks: steps.map(WorkoutBlock.step))
    }

    public var estimatedSeconds: TimeInterval {
        steps.reduce(0) { $0 + $1.estimatedSeconds }
    }

    /// False when `estimatedSeconds` depends on a guess.
    public var hasExactDuration: Bool {
        steps.allSatisfy { if case .time = $0.duration { true } else { false } }
    }
}

/// Where the power ridden stands against a target.
public enum TargetStatus: Equatable, Sendable {
    case below, onTarget, above

    /// How far outside the range, as a share of it, still counts as on target.
    public static let tolerance = 0.05

    public init(watts: Double, target: ClosedRange<Double>) {
        if watts < target.lowerBound * (1 - Self.tolerance) {
            self = .below
        } else if watts > target.upperBound * (1 + Self.tolerance) {
            self = .above
        } else {
            self = .onTarget
        }
    }
}
