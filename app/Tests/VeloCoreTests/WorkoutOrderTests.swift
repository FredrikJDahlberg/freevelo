import Foundation
import Testing
@testable import VeloCore

@Suite struct WorkoutOrderTests {
    private let workouts = ["a", "b", "c", "d"].map { Workout(id: $0, name: $0, steps: []) }

    private func ids(_ workouts: [Workout]) -> [String] { workouts.map(\.id) }

    @Test func keepsTheOriginalOrderWithoutASavedOne() {
        #expect(ids(WorkoutOrder.apply([], to: workouts)) == ["a", "b", "c", "d"])
    }

    @Test func followsTheSavedOrder() {
        #expect(ids(WorkoutOrder.apply(["c", "a", "d", "b"], to: workouts)) == ["c", "a", "d", "b"])
    }

    @Test func putsNewWorkoutsLastAndIgnoresRemovedOnes() {
        // "e" is gone; "b" and "d" were added after the order was saved.
        #expect(ids(WorkoutOrder.apply(["c", "e", "a"], to: workouts)) == ["c", "a", "b", "d"])
    }

    @Test func ignoresARepeatedId() {
        #expect(ids(WorkoutOrder.apply(["b", "a", "b"], to: workouts)) == ["b", "a", "c", "d"])
    }

    @Test func movesDown() {
        // Dropping "a" between "c" and "d".
        let moved = WorkoutOrder.move(workouts, fromOffsets: [0], toOffset: 3)
        #expect(ids(moved) == ["b", "c", "a", "d"])
    }

    @Test func movesUp() {
        let moved = WorkoutOrder.move(workouts, fromOffsets: [3], toOffset: 1)
        #expect(ids(moved) == ["a", "d", "b", "c"])
    }

    @Test func movesToTheEnd() {
        let moved = WorkoutOrder.move(workouts, fromOffsets: [1], toOffset: 4)
        #expect(ids(moved) == ["a", "c", "d", "b"])
    }

    @Test func movesSeveralTogether() {
        let moved = WorkoutOrder.move(workouts, fromOffsets: [0, 2], toOffset: 4)
        #expect(ids(moved) == ["b", "d", "a", "c"])
    }

    @Test func droppingInPlaceChangesNothing() {
        #expect(ids(WorkoutOrder.move(workouts, fromOffsets: [1], toOffset: 1)) == ids(workouts))
        #expect(ids(WorkoutOrder.move(workouts, fromOffsets: [1], toOffset: 2)) == ids(workouts))
    }
}
