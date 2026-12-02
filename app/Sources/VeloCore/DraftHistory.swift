import Foundation

/// A draft being edited, with the drafts that undo and redo go back to. Like the engine it has
/// no clock: the caller supplies the time of each change.
public struct DraftHistory: Sendable {
    /// Changes to one field closer together than this are undone together, so that a typed word
    /// is one step.
    public static let mergeInterval: TimeInterval = 2

    private struct Entry: Sendable {
        var draft: WorkoutDraft
        /// What the change was, for the menu.
        var name: String
    }

    public private(set) var draft: WorkoutDraft
    private var past: [Entry] = []
    private var future: [Entry] = []
    /// The field changed last, and when, while a further change to it would still be merged.
    private var latest: (field: String, time: Date)?

    public init(_ draft: WorkoutDraft) {
        self.draft = draft
    }

    /// The name of the change that `undo` would take back, or `nil` if there is none.
    public var undoName: String? { past.last?.name }
    public var redoName: String? { future.last?.name }

    public mutating func record(_ new: WorkoutDraft, at time: Date) {
        guard new != draft else { return }
        let change = new.change(since: draft)
        let merges = change.field != nil && change.field == latest?.field
            && time.timeIntervalSince(latest?.time ?? .distantPast) < Self.mergeInterval
        latest = change.field.map { ($0, time) }
        if !merges {
            past.append(Entry(draft: draft, name: change.name))
        } else if past.last?.draft == new {
            // Typed and then taken out again: nothing is left to undo.
            past.removeLast()
            latest = nil
        }
        draft = new
        future = []
    }

    public mutating func undo() {
        guard let entry = past.popLast() else { return }
        future.append(Entry(draft: draft, name: entry.name))
        draft = entry.draft
        latest = nil
    }

    public mutating func redo() {
        guard let entry = future.popLast() else { return }
        past.append(Entry(draft: draft, name: entry.name))
        draft = entry.draft
        latest = nil
    }
}

extension WorkoutDraft {
    /// One change between two drafts.
    struct Change: Equatable {
        var name: String
        /// Identifies the field, if the change was to the contents of one.
        var field: String?
    }

    func change(since old: WorkoutDraft) -> Change {
        func flatten(_ blocks: [DraftBlock], in parent: UUID?) -> [(block: DraftBlock, parent: UUID?)] {
            blocks.flatMap { [($0, parent)] + flatten($0.children, in: $0.id) }
        }
        let before = flatten(old.blocks, in: nil)
        let after = flatten(blocks, in: nil)
        let oldIDs = Set(before.map(\.block.id))
        let newIDs = Set(after.map(\.block.id))

        func kind(_ changed: [(block: DraftBlock, parent: UUID?)]) -> String {
            let isRepeat = changed.contains {
                if case .repeating = $0.block.content { true } else { false }
            }
            return isRepeat ? "Repeat" : "Step"
        }
        let removed = before.filter { !newIDs.contains($0.block.id) }
        if !removed.isEmpty { return Change(name: "Delete \(kind(removed))") }
        let added = after.filter { !oldIDs.contains($0.block.id) }
        if !added.isEmpty { return Change(name: "Add \(kind(added))") }
        let moved = zip(before, after).contains {
            $0.block.id != $1.block.id || $0.parent != $1.parent
        }
        if moved { return Change(name: "Move") }

        if name != old.name { return Change(name: "Change Name", field: "name") }
        for (previous, current) in zip(before, after) {
            let id = current.block.id.uuidString
            switch (previous.block.content, current.block.content) {
            case (.step(let a), .step(let b)) where a != b:
                let fields = [
                    ("name", a.name != b.name), ("duration", a.duration != b.duration),
                    ("power", a.power != b.power), ("heartRate", a.heartRate != b.heartRate),
                    ("cadence", a.cadence != b.cadence), ("note", a.note != b.note),
                    ("intensity", a.intensity != b.intensity),
                ].filter(\.1).map(\.0)
                return Change(name: "Change Step", field: "\(id) \(fields.joined(separator: " "))")
            case (.repeating(let a, _), .repeating(let b, _)) where a != b:
                return Change(name: "Change Repeat Count", field: "\(id) times")
            default:
                continue
            }
        }
        return Change(name: "Change")
    }
}
