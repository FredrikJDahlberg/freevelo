import Foundation

/// How the trainer's watts relate to the reference meter's. FTP, targets and zones are in the
/// reference's watts; the trainer is sent, and a ride's file keeps, the trainer's own.
public struct PowerConversion: Equatable, Sendable {
    /// The reference meter.
    public var meter: PowerMeter
    /// The reference's watts for each of the trainer's.
    public var factor: Double

    /// The trainer as it is.
    public static let none = PowerConversion(meter: .trainer, factor: 1)

    public init(meter: PowerMeter, factor: Double) {
        self.meter = meter
        self.factor = factor
    }

    /// What the reference would read when the trainer reads this.
    public func reference(trainer watts: Int) -> Int {
        Int((Double(watts) * factor).rounded())
    }

    /// What to ask of the trainer for the reference to read this.
    public func trainer(reference watts: Int) -> Int {
        Int((Double(watts) / factor).rounded())
    }

    /// How much more the trainer reads than the reference, in percent; negative if less.
    public var trainerPercent: Double { (1 / factor - 1) * 100 }
}

/// FTP as the rider entered it: a number, and the meter whose watts it is in. Choosing another
/// reference changes how it is shown, not what is stored.
public struct EnteredFTP: Equatable, Sendable {
    public var watts: Int
    public var meter: PowerMeter

    public init(watts: Int, meter: PowerMeter) {
        self.watts = watts
        self.meter = meter
    }
}

extension RideActivity {
    /// This ride, as recorded from the trainer, with its power in the reference's watts.
    public func converted(_ conversion: PowerConversion) -> RideActivity {
        var ride = self
        for index in ride.samples.indices {
            ride.samples[index].power = conversion.reference(trainer: ride.samples[index].power)
        }
        return ride
    }
}
