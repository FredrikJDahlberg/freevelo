import Foundation

/// The result of a ramp test: FTP estimated from the best minute of a ride whose target rises
/// until the rider cannot hold it.
public struct RampTestResult: Equatable, Sendable {
    /// The share of the best minute taken as FTP, as is usual for this test.
    public static let share = 0.75
    /// The warm up and the first minute of the ramp say nothing yet.
    public static let firstTellingStep = 2

    /// The highest average power over 60 seconds, in watts.
    public var bestMinute: Int
    public var estimatedFTP: Int { Int((Double(bestMinute) * Self.share).rounded()) }

    /// From power readings one second apart, or `nil` for less than a minute of them.
    public init?(watts: [Int]) {
        let window = 60
        guard watts.count >= window else { return nil }
        var sum = watts[..<window].reduce(0, +)
        var best = sum
        for index in window..<watts.count {
            sum += watts[index] - watts[index - window]
            best = max(best, sum)
        }
        bestMinute = Int((Double(best) / Double(window)).rounded())
    }

    /// The FTP this test would give if the rider's best minute were at `watts`.
    public static func ftp(atRamp watts: Double) -> Int { Int((watts * share).rounded()) }
}

/// Tells when the rider has given up in the built-in ramp test, which then ends by itself.
public struct RampTestStop: Sendable {
    /// Long enough to outlast a brief stop, as an ended test cannot be taken up again.
    public static let delay: TimeInterval = 5

    private var hasPedaled = false
    private var stopped: TimeInterval = 0
    /// False from a loss of readings until the test runs again: the rider may then have stopped
    /// because the trainer did.
    private var isRidersStop = false

    public init() {}

    /// True when the test should end. Call on every tick, before any automatic pause is updated:
    /// the time counts on through one.
    /// - Parameter isKnown: Whether the trainer is sending readings, so that it is known whether
    ///   the rider pedals.
    public mutating func update(
        _ engine: WorkoutEngine, isPedaling: Bool, isKnown: Bool, seconds: TimeInterval
    ) -> Bool {
        guard engine.workout.id == BuiltInWorkouts.rampTest.id, engine.isActive else {
            self = RampTestStop()
            return false
        }
        guard isKnown else {
            stopped = 0
            isRidersStop = false
            return false
        }
        if isPedaling { hasPedaled = true }
        if engine.state == .running { isRidersStop = true }
        // Stopping in the warm up, the first ramp minute or the cool down only pauses. So does
        // a pause by hand, or a question about the ride.
        let isOnRamp = engine.stepIndex >= RampTestResult.firstTellingStep
            && engine.currentStep.intensity == .interval
        guard !isPedaling, hasPedaled, isRidersStop, isOnRamp,
              engine.state == .running || engine.isAutoPaused
        else {
            stopped = 0
            return false
        }
        stopped += seconds
        return stopped >= Self.delay
    }
}
