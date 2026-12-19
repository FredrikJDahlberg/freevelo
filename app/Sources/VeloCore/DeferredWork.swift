import Foundation

/// Requests to a newly connected trainer that can wait until it is under control, such as reads
/// for the log. A trainer answers one request at a time, a Flux 2 in 0.3 to 1.7 s, so these are
/// handed out singly: a command then waits behind one of them at most.
public struct DeferredWork<Step: Equatable> {
    /// How long to wait for the trainer to be under control before going on without it.
    static var patience: TimeInterval { 5 }
    /// A step that has not been reported done after this long is given up on.
    static var stepTimeout: TimeInterval { 5 }

    private var steps: [Step] = []
    private var current: (step: Step, startedAt: TimeInterval)?
    private var connectedAt: TimeInterval?
    private var hasBegun = false

    public init() {}

    public mutating func add(_ step: Step) {
        steps.append(step)
    }

    /// Adds a step to do before the others.
    public mutating func addFirst(_ step: Step) {
        steps.insert(step, at: 0)
    }

    /// The connection can be used from now on. `now` is any monotonic time in seconds.
    public mutating func connected(now: TimeInterval) {
        connectedAt = now
    }

    /// The step to do now, if any. Call it when no command is waiting for its reply.
    /// - Parameter isControlled: Whether the trainer has accepted the mode asked for.
    public mutating func next(isControlled: Bool, now: TimeInterval) -> Step? {
        guard let connectedAt else { return nil }
        if !hasBegun {
            guard isControlled || now - connectedAt >= Self.patience else { return nil }
            hasBegun = true
        }
        if let current, now - current.startedAt < Self.stepTimeout { return nil }
        current = nil
        guard !steps.isEmpty else { return nil }
        let step = steps.removeFirst()
        current = (step, now)
        return step
    }

    /// Call when the trainer has answered, whether or not it was what was asked for last.
    public mutating func finished(_ step: Step) {
        if current?.step == step { current = nil }
    }
}
