import Foundation

/// The rider's own order for a list of workouts, kept as their ids.
public enum WorkoutOrder {
    /// The workouts in the order the ids give. Workouts the ids do not name, such as ones added
    /// in a later version, follow in their own order; ids of workouts that are gone are ignored.
    public static func apply(_ ids: [String], to workouts: [Workout]) -> [Workout] {
        let rank = Dictionary(ids.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        let named = workouts.filter { rank[$0.id] != nil }.sorted { rank[$0.id]! < rank[$1.id]! }
        return named + workouts.filter { rank[$0.id] == nil }
    }

    /// Moves the workouts at `offsets` to before the one at `destination`, as a list reports a
    /// drag: `destination` counts positions before the move, and may be the list's length.
    public static func move(
        _ workouts: [Workout], fromOffsets offsets: IndexSet, toOffset destination: Int
    ) -> [Workout] {
        let moving = offsets.map { workouts[$0] }
        var rest = workouts
        for offset in offsets.reversed() { rest.remove(at: offset) }
        let insertAt = destination - offsets.count(in: 0..<destination)
        rest.insert(contentsOf: moving, at: insertAt)
        return rest
    }
}
