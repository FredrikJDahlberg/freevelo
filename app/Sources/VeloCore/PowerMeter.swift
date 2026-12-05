import Foundation

/// What measured a ride's power.
public enum PowerMeter: Codable, Hashable, Sendable {
    /// The smart trainer.
    case trainer
    /// A power meter on the bike, by its FIT manufacturer and product numbers.
    case onBike(manufacturer: Int, product: Int)
    /// The file does not say, or lists more than one.
    case unknown

    private static let tacx = 89
    private static let makers = [
        1: "Garmin", 6: "SRM", 7: "Quarq", 9: "PowerTap", 32: "Wahoo", 41: "Shimano",
        69: "Stages", 263: "Favero",
    ]

    /// Names this meter where it is stored.
    public var key: String {
        switch self {
        case .trainer: "trainer"
        case .onBike(let manufacturer, let product): "\(manufacturer)-\(product)"
        case .unknown: "unknown"
        }
    }

    public var name: String {
        switch self {
        case .trainer: "Trainer"
        case .onBike(let manufacturer, _):
            Self.makers[manufacturer] ?? "Maker \(manufacturer)"
        case .unknown: "Unknown"
        }
    }

    /// The meter behind a ride, from the ANT+ sensors that a Garmin device lists in its file:
    /// the power meter if there is one, and otherwise a trainer.
    static func from(powerMeters: Set<PowerMeter>, hasTrainer: Bool) -> PowerMeter {
        if powerMeters.count == 1, let meter = powerMeters.first { return meter }
        return powerMeters.isEmpty && hasTrainer ? .trainer : .unknown
    }

    static func listed(manufacturer: Int, product: Int) -> PowerMeter {
        manufacturer == tacx ? .trainer : .onBike(manufacturer: manufacturer, product: product)
    }
}

/// How the rider's power meters are brought to one scale: that of the reference meter.
public struct PowerCorrections: Codable, Equatable, Sendable {
    /// The most a correction can be, in percent either way.
    public static let limit = 20.0

    /// The meter whose readings are left as they are.
    public private(set) var reference = PowerMeter.trainer
    /// What each meter's readings are multiplied by, on a common scale. Absent means 1.
    private var factors: [String: Double] = [:]

    public init() {}

    private func factor(_ meter: PowerMeter) -> Double {
        factors[meter.key] ?? 1
    }

    /// What a meter's readings are multiplied by to match the reference. A reading from an
    /// unknown meter is left as it is.
    public func scale(_ meter: PowerMeter) -> Double {
        meter == .unknown ? 1 : factor(meter) / factor(reference)
    }

    /// The correction of a meter in percent.
    public func percent(_ meter: PowerMeter) -> Double {
        (scale(meter) - 1) * 100
    }

    /// True if the rider has entered any correction.
    public var hasEntries: Bool { !factors.isEmpty }

    public func isEntered(_ meter: PowerMeter) -> Bool {
        factors[meter.key] != nil
    }

    /// Forgets what the rider entered, so that measured corrections apply again.
    public mutating func clearEntries() {
        factors = [:]
    }

    /// These corrections, with each meter that the rider has not set brought to the trainer as
    /// measured.
    public func filled(with measured: [MeterDifference]) -> PowerCorrections {
        var result = self
        for difference in measured where !isEntered(difference.meter) {
            // An entry for the trainer against this meter already says how the two relate.
            if difference.meter == reference && isEntered(.trainer) { continue }
            result.factors[difference.meter.key] = factor(.trainer) * (1 + difference.correction / 100)
        }
        return result
    }

    /// Enters a correction as shown beside the measured ones.
    public mutating func setPercent(
        _ percent: Double, for meter: PowerMeter, measured: [MeterDifference]
    ) {
        guard meter != reference, meter != .unknown, percent.isFinite else { return }
        // The entry is against the reference as it now stands, measured or not.
        factors[reference.key] = filled(with: measured).factor(reference)
        setPercent(percent, for: meter)
    }

    public mutating func setPercent(_ percent: Double, for meter: PowerMeter) {
        guard meter != reference, meter != .unknown, percent.isFinite else { return }
        let limited = min(max(percent, -Self.limit), Self.limit)
        factors[meter.key] = factor(reference) * (1 + limited / 100)
    }

    /// Another reference keeps how the meters relate to each other.
    public mutating func setReference(_ meter: PowerMeter) {
        if meter != .unknown { reference = meter }
    }

    public func corrected(_ ride: RideEfforts) -> RideEfforts {
        let scale = scale(ride.meter)
        func apply(_ watts: Int) -> Int { Int((Double(watts) * scale).rounded()) }
        var result = ride
        result.best = ride.best.mapValues(apply)
        result.normalizedPower = ride.normalizedPower.map(apply)
        return result
    }
}
