import Foundation

/// A step or repeat block while it is being edited. The identity survives moves and edits.
public struct DraftBlock: Identifiable, Equatable, Sendable {
    public indirect enum Content: Equatable, Sendable {
        case step(WorkoutStep)
        case repeating(times: Int, [DraftBlock])
    }

    public let id: UUID
    public var content: Content

    public init(_ content: Content) {
        id = UUID()
        self.content = content
    }

    public init(from block: WorkoutBlock) {
        switch block {
        case .step(let step):
            self.init(.step(step))
        case .repeating(let times, let blocks):
            self.init(.repeating(times: times, blocks.map { DraftBlock(from: $0) }))
        }
    }

    public var block: WorkoutBlock {
        switch content {
        case .step(let step): .step(step)
        case .repeating(let times, let blocks): .repeating(times: times, blocks.map(\.block))
        }
    }

    public var children: [DraftBlock] {
        if case .repeating(_, let blocks) = content { blocks } else { [] }
    }

    fileprivate func contains(_ other: UUID) -> Bool {
        id == other || children.contains { $0.contains(other) }
    }

    /// A deep copy with new identities.
    fileprivate func copy() -> DraftBlock {
        DraftBlock(from: block)
    }
}

/// A workout being created or changed.
public struct WorkoutDraft: Equatable, Sendable {
    public static let repeatRange = 1...99

    public var name: String
    public private(set) var blocks: [DraftBlock]

    public init(_ workout: Workout) {
        name = workout.name
        blocks = workout.blocks.map { DraftBlock(from: $0) }
    }

    /// A new workout starts with a warm up, one step and a cool down.
    public init(name: String = "New Workout") {
        self.name = name
        blocks = [
            DraftBlock(.step(Self.newStep(.warmup, seconds: 600, zone: 1))),
            DraftBlock(.step(Self.newStep(.active, seconds: 1200, zone: 2))),
            DraftBlock(.step(Self.newStep(.cooldown, seconds: 600, zone: 1))),
        ]
    }

    private static func newStep(_ intensity: Intensity, seconds: Double, zone: Int) -> WorkoutStep {
        WorkoutStep(
            name: intensity.title, duration: .time(seconds), power: .zone(zone),
            intensity: intensity)
    }

    // MARK: - Result

    /// Steps counting every repetition, capped just above the maximum so that it cannot overflow.
    public var stepCount: Int {
        func count(_ blocks: [DraftBlock]) -> Int {
            blocks.reduce(0) { total, block in
                let own: Int =
                    switch block.content {
                    case .step: 1
                    case .repeating(let times, let children): times * count(children)
                    }
                return min(total + own, Workout.maximumSteps + 1)
            }
        }
        return count(blocks)
    }

    /// The workout as drafted, or `nil` while it has no steps or far too many.
    public func workout(id: String) -> Workout? {
        guard (1...Workout.maximumSteps).contains(stepCount) else { return nil }
        return Workout(id: id, name: trimmedName, blocks: blocks.map(\.block))
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Why the draft cannot be saved yet.
    public var problems: [String] {
        var problems: [String] = []
        if trimmedName.isEmpty { problems.append("Give the workout a name.") }
        if blocks.isEmpty { problems.append("Add at least one step.") }

        // A FIT file has limited room, and saving must not silently drop anything.
        if trimmedName.utf8.count > FITWorkoutEncoder.maximumNameBytes {
            problems.append("The workout name is too long.")
        }

        var hasEmptyRepeat = false
        var hasEmptyStep = false
        var hasLongText = false
        var hasThreeTargets = false
        func check(_ blocks: [DraftBlock]) {
            for block in blocks {
                switch block.content {
                case .step(let step):
                    if step.name.utf8.count > FITWorkoutEncoder.maximumNameBytes
                        || (step.note?.utf8.count ?? 0) > FITWorkoutEncoder.maximumNoteBytes {
                        hasLongText = true
                    }
                    if step.power != nil && step.heartRate != nil && step.cadence != nil {
                        hasThreeTargets = true
                    }
                    switch step.duration {
                    case .time(let value), .distance(let value):
                        if value < 1 { hasEmptyStep = true }
                    case .open:
                        break
                    }
                case .repeating(_, let children):
                    if children.isEmpty { hasEmptyRepeat = true }
                    check(children)
                }
            }
        }
        check(blocks)
        if hasEmptyStep { problems.append("A step has no duration.") }
        if hasEmptyRepeat { problems.append("A repeat block is empty.") }
        if hasLongText { problems.append("A step name or note is too long.") }
        if hasThreeTargets {
            problems.append("A step can hold two targets: remove its cadence or heart rate.")
        }
        if stepCount > Workout.maximumSteps {
            problems.append("More than \(Workout.maximumSteps) steps in total.")
        }
        return problems
    }

    // MARK: - Editing

    public func block(_ id: UUID) -> DraftBlock? {
        func find(_ blocks: [DraftBlock]) -> DraftBlock? {
            for block in blocks {
                if block.id == id { return block }
                if let found = find(block.children) { return found }
            }
            return nil
        }
        return find(blocks)
    }

    /// Every repeat block, in the order they appear.
    public var repeatBlocks: [DraftBlock] {
        func find(_ blocks: [DraftBlock]) -> [DraftBlock] {
            blocks.flatMap { block -> [DraftBlock] in
                guard case .repeating = block.content else { return [] }
                return [block] + find(block.children)
            }
        }
        return find(blocks)
    }

    /// The repeat block that directly holds a block, or `nil` at the top of the workout.
    public func parent(of id: UUID) -> DraftBlock? {
        repeatBlocks.first { $0.children.contains { $0.id == id } }
    }

    /// True if `move(_:toEndOf:)` would put the block into a repeat block it is not in.
    public func canMove(_ id: UUID, into container: UUID) -> Bool {
        guard let moved = block(id), let target = block(container),
              case .repeating = target.content
        else { return false }
        return !moved.contains(container) && parent(of: id)?.id != container
    }

    /// Moves a block out of its repeat block, to just after it.
    public mutating func moveOut(_ id: UUID) {
        guard let moved = block(id), let container = parent(of: id) else { return }
        remove(id)
        withSiblings(of: container.id) { siblings, index in
            siblings.insert(moved, at: index + 1)
        }
    }

    public mutating func setStep(_ id: UUID, to step: WorkoutStep) {
        withSiblings(of: id) { siblings, index in
            if case .step = siblings[index].content { siblings[index].content = .step(step) }
        }
    }

    public mutating func setRepeatCount(_ id: UUID, to times: Int) {
        let range = Self.repeatRange
        let clamped = min(max(times, range.lowerBound), range.upperBound)
        withSiblings(of: id) { siblings, index in
            if case .repeating(_, let children) = siblings[index].content {
                siblings[index].content = .repeating(times: clamped, children)
            }
        }
    }

    /// Adds a step at the end of the workout, or of a repeat block, and returns its identity.
    @discardableResult
    public mutating func addStep(to parent: UUID? = nil) -> UUID {
        let block = DraftBlock(.step(Self.newStep(.active, seconds: 300, zone: 2)))
        append(block, to: parent)
        return block.id
    }

    /// Adds a repeat block with an interval and a recovery, and returns its identity.
    @discardableResult
    public mutating func addRepeat() -> UUID {
        let block = DraftBlock(.repeating(times: 3, [
            DraftBlock(.step(Self.newStep(.interval, seconds: 60, zone: 4))),
            DraftBlock(.step(Self.newStep(.recovery, seconds: 120, zone: 1))),
        ]))
        blocks.append(block)
        return block.id
    }

    public mutating func remove(_ id: UUID) {
        withSiblings(of: id) { siblings, index in _ = siblings.remove(at: index) }
    }

    public mutating func duplicate(_ id: UUID) {
        withSiblings(of: id) { siblings, index in
            siblings.insert(siblings[index].copy(), at: index + 1)
        }
    }

    /// Moves a block up (-1) or down (+1) among its siblings.
    public mutating func move(_ id: UUID, by offset: Int) {
        withSiblings(of: id) { siblings, index in
            let target = index + offset
            if siblings.indices.contains(target) { siblings.swapAt(index, target) }
        }
    }

    /// Moves a block to just before another one, wherever that one is.
    public mutating func move(_ id: UUID, before target: UUID) {
        // A block cannot be placed inside itself.
        guard let moved = block(id), !moved.contains(target), block(target) != nil else { return }
        remove(id)
        withSiblings(of: target) { siblings, index in siblings.insert(moved, at: index) }
    }

    /// Moves a block to the end of a repeat block, or of the workout when `parent` is `nil`.
    public mutating func move(_ id: UUID, toEndOf parent: UUID?) {
        guard let moved = block(id) else { return }
        if let parent {
            guard !moved.contains(parent), let container = block(parent),
                  case .repeating = container.content
            else { return }
        }
        remove(id)
        append(moved, to: parent)
    }

    private mutating func append(_ block: DraftBlock, to parent: UUID?) {
        guard let parent else {
            blocks.append(block)
            return
        }
        withSiblings(of: parent) { siblings, index in
            if case .repeating(let times, let children) = siblings[index].content {
                siblings[index].content = .repeating(times: times, children + [block])
            }
        }
    }

    /// Runs `body` on the list that directly holds the block, with the block's index in it.
    private mutating func withSiblings(
        of id: UUID, _ body: (inout [DraftBlock], Int) -> Void
    ) {
        func visit(_ blocks: inout [DraftBlock]) -> Bool {
            if let index = blocks.firstIndex(where: { $0.id == id }) {
                body(&blocks, index)
                return true
            }
            for index in blocks.indices {
                guard case .repeating(let times, var children) = blocks[index].content
                else { continue }
                if visit(&children) {
                    blocks[index].content = .repeating(times: times, children)
                    return true
                }
            }
            return false
        }
        _ = visit(&blocks)
    }
}

extension Intensity {
    /// The step type's name, also used as the default step name.
    public var title: String {
        switch self {
        case .warmup: "Warm up"
        case .active: "Work"
        case .interval: "Interval"
        case .recovery: "Recover"
        case .rest: "Rest"
        case .cooldown: "Cool down"
        case .other: "Other"
        }
    }
}

/// The single power or heart rate target a step can be given in the editor.
public enum TargetKind: CaseIterable, Sendable {
    case none, powerZone, powerWatts, powerPercent, heartRateZone, heartRateBPM, heartRatePercent
}

extension WorkoutStep {
    public var targetKind: TargetKind {
        switch (power, heartRate) {
        case (.zone, _): .powerZone
        case (.watts, _): .powerWatts
        case (.percentFTP, _): .powerPercent
        case (nil, .zone): .heartRateZone
        case (nil, .bpm): .heartRateBPM
        case (nil, .percentMax): .heartRatePercent
        case (nil, nil): .none
        }
    }

    /// Changes the kind of target. An existing power target is converted, not replaced.
    public mutating func setTargetKind(_ kind: TargetKind, profile: PowerProfile) {
        guard kind != targetKind else { return }
        let watts = (power ?? .zone(2)).wattRange(profile)
        func rounded(_ range: ClosedRange<Double>) -> ClosedRange<Double> {
            max(range.lowerBound.rounded(), 1)...max(range.upperBound.rounded(), 1)
        }
        power = nil
        heartRate = nil
        switch kind {
        case .none:
            break
        case .powerZone:
            power = .zone(profile.zone(watts: (watts.lowerBound + watts.upperBound) / 2))
        case .powerWatts:
            power = .watts(rounded(watts))
        case .powerPercent:
            power = .percentFTP(rounded(
                profile.percent(watts: watts.lowerBound)...profile.percent(watts: watts.upperBound)))
        case .heartRateZone:
            heartRate = .zone(2)
        case .heartRateBPM:
            heartRate = .bpm(120...140)
        case .heartRatePercent:
            heartRate = .percentMax(60...70)
        }
    }
}
