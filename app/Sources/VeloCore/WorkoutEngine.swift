import Foundation

/// Progress through a workout. It has no clock of its own: the caller feeds it time and distance.
public struct WorkoutEngine: Sendable {
    public enum State: Sendable { case ready, running, paused, finished }

    public static let intensityRange = 50...150
    /// How long the rider must stop before the workout pauses by itself.
    public static let autoPauseDelay: TimeInterval = 3
    /// How long the rider must pedal before it resumes, which gives time to spin up the trainer
    /// before ERG mode applies the target again.
    public static let autoResumeDelay: TimeInterval = 2

    public let workout: Workout
    /// True while paused because the rider stopped pedaling.
    public private(set) var isAutoPaused = false
    /// How long the rider has been doing what would change the automatic pause.
    private var autoPauseTimer: TimeInterval = 0
    /// How many holds are in effect, and what the first of them interrupted.
    private var holds = 0
    private var beforeHold = (state: State.paused, isAutoPaused: false)
    public private(set) var state = State.ready
    /// True once `finish` has ended the workout with steps left to ride.
    public private(set) var endedEarly = false
    public private(set) var stepIndex = 0
    public private(set) var stepElapsed: TimeInterval = 0
    public private(set) var stepDistance = 0.0
    /// Seconds that finished lap-button steps ran beyond their estimates, by step index.
    private var overrunSeconds: [Int: TimeInterval] = [:]
    /// Time spent riding, excluding pauses.
    public private(set) var totalElapsed: TimeInterval = 0
    /// Scales every power target, in percent.
    public private(set) var intensity = 100

    public init(workout: Workout) {
        precondition(!workout.steps.isEmpty)
        self.workout = workout
    }

    public var isActive: Bool { state == .running || state == .paused }
    /// True between `hold` and the last `release`.
    public var isHeld: Bool { holds > 0 }
    public var currentStep: WorkoutStep { workout.steps[stepIndex] }
    public var nextStep: WorkoutStep? {
        stepIndex + 1 < workout.steps.count ? workout.steps[stepIndex + 1] : nil
    }

    /// Starts from the beginning, or resumes if paused.
    public mutating func start() {
        if state == .ready || state == .finished {
            reset()
        }
        state = .running
        clearInterruptions()
    }

    /// Ends the workout where it stands. The current step and those after it stay undone.
    public mutating func finish() {
        guard isActive else { return }
        state = .finished
        endedEarly = true
        clearInterruptions()
    }

    /// Pauses until `start` is called. This also turns an automatic pause into a lasting one.
    public mutating func pause() {
        guard isActive else { return }
        state = .paused
        clearInterruptions()
    }

    /// Pauses until the matching `release`, for while the rider is asked about the workout.
    /// Nothing resumes it in the meantime. Holds may overlap.
    public mutating func hold() {
        guard isActive else { return }
        if holds == 0 { beforeHold = (state, isAutoPaused) }
        holds += 1
        state = .paused
        isAutoPaused = false
        autoPauseTimer = 0
    }

    /// Ends a hold. The last one leaves the workout as the first found it: running, paused or
    /// automatically paused. Does nothing if `start`, `pause` or `reset` was called meanwhile.
    public mutating func release() {
        guard holds > 0 else { return }
        holds -= 1
        if holds == 0 { (state, isAutoPaused) = beforeHold }
    }

    /// Pauses a running workout when the rider stops, and resumes it when they pedal again.
    /// A pause made with `pause` is left alone.
    public mutating func updateAutoPause(pedaling: Bool, seconds: TimeInterval) {
        switch state {
        case .running:
            autoPauseTimer = pedaling ? 0 : autoPauseTimer + seconds
            if autoPauseTimer >= Self.autoPauseDelay { pauseAutomatically() }
        case .paused where isAutoPaused:
            autoPauseTimer = pedaling ? autoPauseTimer + seconds : 0
            if autoPauseTimer >= Self.autoResumeDelay { start() }
        default:
            autoPauseTimer = 0
        }
    }

    /// Pauses a running workout as an automatic pause does, so that `updateAutoPause` resumes it
    /// once the rider pedals. For when the power readings are lost.
    public mutating func pauseAutomatically() {
        guard state == .running else { return }
        state = .paused
        isAutoPaused = true
        autoPauseTimer = 0
    }

    /// Forgets any automatic pause or hold, so that neither changes the state later.
    private mutating func clearInterruptions() {
        holds = 0
        isAutoPaused = false
        autoPauseTimer = 0
    }

    /// Abandons progress and returns to the start.
    public mutating func reset() {
        state = .ready
        endedEarly = false
        stepIndex = 0
        stepElapsed = 0
        stepDistance = 0
        totalElapsed = 0
        overrunSeconds = [:]
        clearInterruptions()
    }

    public mutating func adjustIntensity(by delta: Int) {
        intensity = min(max(intensity + delta, Self.intensityRange.lowerBound),
                        Self.intensityRange.upperBound)
    }

    public mutating func tick(seconds: TimeInterval, metres: Double) {
        guard state == .running else { return }
        totalElapsed += seconds
        stepElapsed += seconds
        stepDistance += metres

        while state == .running {
            switch currentStep.duration {
            case .time(let length) where stepElapsed >= length - 1e-6:
                let overflow = max(stepElapsed - length, 0)
                advance()
                if state == .running {
                    stepElapsed = overflow
                } else {
                    totalElapsed -= overflow
                }
            case .distance(let length) where stepDistance >= length:
                advance()
            default:
                return
            }
        }
    }

    public mutating func skip() {
        if isActive { advance() }
    }

    /// Restarts the current step, or goes to the previous one if this one has only just begun.
    public mutating func back() {
        guard isActive else { return }
        if stepElapsed <= 3 && stepIndex > 0 { stepIndex -= 1 }
        overrunSeconds[stepIndex] = nil
        stepElapsed = 0
        stepDistance = 0
    }

    private mutating func advance() {
        if nextStep == nil {
            state = .finished
            clearInterruptions()
            return
        }
        if currentStep.duration == .open, stepElapsed > currentStep.estimatedSeconds {
            overrunSeconds[stepIndex] = stepElapsed - currentStep.estimatedSeconds
        }
        stepIndex += 1
        stepElapsed = 0
        stepDistance = 0
    }

    // MARK: - Derived values

    /// The current step's power range in watts, with intensity applied.
    public func targetRange(_ profile: PowerProfile) -> ClosedRange<Double>? {
        guard let range = currentStep.power?.wattRange(profile) else { return nil }
        let scale = Double(intensity) / 100
        return (range.lowerBound * scale)...(range.upperBound * scale)
    }

    /// The power to hold in ERG mode: the middle of the target range.
    public func targetWatts(_ profile: PowerProfile) -> Int? {
        targetRange(profile).map { Int((($0.lowerBound + $0.upperBound) / 2).rounded()) }
    }

    /// Whether a step has been left behind, by riding it or skipping it.
    public func isDone(step index: Int) -> Bool {
        index < stepIndex || (state == .finished && !endedEarly)
    }

    /// How far through the current step, from 0 to 1.
    public var stepProgress: Double {
        if state == .finished && !endedEarly { return 1 }
        let progress =
            switch currentStep.duration {
            case .time(let length): stepElapsed / max(length, 0.001)
            case .distance(let length): stepDistance / max(length, 0.001)
            case .open: stepElapsed / currentStep.estimatedSeconds
            }
        return min(max(progress, 0), 1)
    }

    /// How long each step takes on the timeline: its estimate, or for a lap-button step that ran
    /// on (or is running on) the time it really took.
    public var stepLengths: [TimeInterval] {
        workout.steps.enumerated().map { index, step in
            var length = step.estimatedSeconds + (overrunSeconds[index] ?? 0)
            if index == stepIndex, isActive || state == .finished, step.duration == .open {
                length = max(length, stepElapsed)
            }
            return length
        }
    }

    /// Position on the timeline of `stepLengths`, for drawing progress.
    public var position: TimeInterval {
        let lengths = stepLengths
        let before = lengths[..<stepIndex].reduce(0, +)
        let inStep = stepProgress * currentStep.estimatedSeconds
        return before + (currentStep.duration == .open ? max(inStep, stepElapsed) : inStep)
    }

    public var remainingSeconds: TimeInterval {
        max(stepLengths.reduce(0, +) - position, 0)
    }
}
