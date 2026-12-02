import Foundation

/// What to signal to the rider around a change of step.
public enum StepCue: Equatable, Sendable {
    /// The step ends in this many seconds.
    case countdown(Int)
    /// A new step has begun, or the workout is over.
    case change
}

extension WorkoutEngine {
    public static let countdownLength = 5

    /// The seconds to count down, from `countdownLength` to 1, while a running step is about to end, and
    /// otherwise `nil`. The end of a distance step is estimated from the speed in m/s. A
    /// lap-button step ends without warning.
    public func countdown(speed: Double) -> Int? {
        guard state == .running else { return nil }
        let left: TimeInterval
        switch currentStep.duration {
        case .time(let length):
            left = length - stepElapsed
        case .distance(let length):
            // Too slow to say when the step will end.
            guard speed >= 1 else { return nil }
            left = (length - stepDistance) / speed
        case .open:
            return nil
        }
        // The margin keeps rounding errors from delaying a count.
        let count = (left - 1e-6).rounded(.up)
        guard count >= 1 && count <= Double(Self.countdownLength) else { return nil }
        return Int(count)
    }
}

/// Turns the progress of a workout into cues. Show it the engine after every tick.
public struct StepCueTracker: Sendable {
    private var state = WorkoutEngine.State.ready
    private var step = 0
    private var stepElapsed: TimeInterval = 0
    /// The last count given in this step, so that none is repeated.
    private var lastCount: Int?

    public init() {}

    public mutating func update(_ engine: WorkoutEngine, speed: Double) -> StepCue? {
        let wasActive = state == .running || state == .paused
        let begun = wasActive && engine.state == .running && engine.stepIndex != step
        let finished = state == .running && engine.state == .finished
        // A new or restarted step is counted down afresh.
        if engine.stepIndex != step || engine.stepElapsed < stepElapsed { lastCount = nil }
        state = engine.state
        step = engine.stepIndex
        stepElapsed = engine.stepElapsed

        // A count that is also due waits for the next update.
        if begun || finished { return .change }
        guard let count = engine.countdown(speed: speed), count < lastCount ?? .max
        else { return nil }
        lastCount = count
        return .countdown(count)
    }
}
