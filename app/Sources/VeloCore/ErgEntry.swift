import Foundation

/// Eases the rider into ERG mode. A trainer in ERG holds the target at any cadence, so a step
/// that starts from a standstill asks for full power at 14 rpm. Until the rider is up to speed
/// this asks for a small power that grows with the cadence, then raises the target over a few
/// seconds. It starts over when the rider has stopped pedaling for a while. A reading of 0 rpm
/// for a moment, which a trainer gives at low cadence, does not count as stopping.
public struct ErgEntry: Sendable {
    /// The cadence, in rpm, at which the ramp to the target starts.
    public static let startCadence = 40
    /// Below this cadence and power the rider counts as not pedaling.
    public static let stopCadence = 20
    public static let stopPower = 20
    /// How long the rider must not pedal before the next target waits again.
    public static let stopSeconds: TimeInterval = 3
    /// The least power asked for while waiting, and the power the ramp starts from (or the
    /// target, if lower).
    public static let waitingWatts = 40
    public static let startWatts = 100
    public static let rampSeconds: TimeInterval = 5

    private var engaged = false
    private var elapsed: TimeInterval = 0
    private var idle: TimeInterval = 0

    public init() {}

    /// The power to ask of the trainer, or `nil` if the step has no target.
    /// - Parameters:
    ///   - target: The step's power target, or `nil` if it has none.
    ///   - cadence: The rider's cadence in rpm.
    ///   - power: The rider's power in watts.
    public mutating func watts(
        target: Int?, cadence: Int, power: Int, seconds: TimeInterval
    ) -> Int? {
        guard let target else {
            engaged = false
            return nil
        }
        let pedaling = cadence >= Self.stopCadence || power >= Self.stopPower
        idle = pedaling ? 0 : idle + seconds
        if engaged {
            if idle >= Self.stopSeconds { engaged = false }
        } else if cadence >= Self.startCadence {
            engaged = true
            elapsed = 0
        }
        guard engaged else {
            return min(target, max(Self.waitingWatts, 2 * cadence))
        }
        elapsed += seconds
        guard elapsed < Self.rampSeconds else { return target }
        let start = min(Self.startWatts, target)
        return start + Int((Double(target - start) * elapsed / Self.rampSeconds).rounded())
    }
}
