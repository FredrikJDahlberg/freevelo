import Foundation
import Testing
@testable import VeloCore

@Suite struct StepCueTests {
    private func workout(_ durations: StepDuration...) -> Workout {
        Workout(
            id: "cues", name: "cues",
            steps: durations.map { WorkoutStep(name: "step", duration: $0) })
    }

    /// Rides in quarter seconds, as the app does, and returns the cues with the time of each.
    private func ride(
        _ engine: inout WorkoutEngine, _ tracker: inout StepCueTracker,
        seconds: Double, speed: Double = 0
    ) -> [(time: Double, cue: StepCue)] {
        var cues: [(Double, StepCue)] = []
        for _ in 0..<Int(seconds * 4) {
            engine.tick(seconds: 0.25, metres: speed * 0.25)
            if let cue = tracker.update(engine, speed: speed) {
                cues.append((engine.totalElapsed, cue))
            }
        }
        return cues
    }

    private func started(_ workout: Workout) -> (WorkoutEngine, StepCueTracker) {
        var engine = WorkoutEngine(workout: workout)
        var tracker = StepCueTracker()
        _ = tracker.update(engine, speed: 0)
        engine.start()
        _ = tracker.update(engine, speed: 0)
        return (engine, tracker)
    }

    @Test func countsDownToEachStepAndToTheFinish() {
        var (engine, tracker) = started(workout(.time(10), .time(8)))
        let cues = ride(&engine, &tracker, seconds: 30)
        #expect(cues.map(\.time) == [5, 6, 7, 8, 9, 10, 13, 14, 15, 16, 17, 18])
        #expect(cues.map(\.cue) == [
            .countdown(5), .countdown(4), .countdown(3), .countdown(2), .countdown(1), .change,
            .countdown(5), .countdown(4), .countdown(3), .countdown(2), .countdown(1), .change,
        ])
    }

    @Test func staysQuietWhilePausedWithoutRepeatingACount() {
        var (engine, tracker) = started(workout(.time(10), .time(60)))
        _ = ride(&engine, &tracker, seconds: 7.5)  // has counted down to 3
        engine.pause()
        #expect(ride(&engine, &tracker, seconds: 10).isEmpty)
        #expect(engine.countdown(speed: 0) == nil)
        engine.start()
        #expect(ride(&engine, &tracker, seconds: 2.5).map(\.cue) == [
            .countdown(2), .countdown(1), .change,
        ])
    }

    @Test func countsAgainWhenAStepIsRestarted() {
        var (engine, tracker) = started(workout(.time(10), .time(60)))
        _ = ride(&engine, &tracker, seconds: 8.5)
        engine.back()
        #expect(ride(&engine, &tracker, seconds: 10).map(\.cue) == [
            .countdown(5), .countdown(4), .countdown(3), .countdown(2), .countdown(1), .change,
        ])
    }

    @Test func signalsASkippedStep() {
        var (engine, tracker) = started(workout(.time(60), .time(60)))
        _ = ride(&engine, &tracker, seconds: 5)
        engine.skip()
        #expect(ride(&engine, &tracker, seconds: 1).map(\.cue) == [.change])
        engine.skip()  // past the last step
        #expect(ride(&engine, &tracker, seconds: 1).map(\.cue) == [.change])
    }

    @Test func aLapButtonStepHasNoCountdown() {
        var (engine, tracker) = started(workout(.open, .time(60)))
        #expect(ride(&engine, &tracker, seconds: 30).isEmpty)
        engine.skip()
        #expect(ride(&engine, &tracker, seconds: 1).map(\.cue) == [.change])
    }

    @Test func estimatesTheEndOfADistanceStepFromTheSpeed() {
        var (engine, tracker) = started(workout(.distance(100), .time(60)))
        let cues = ride(&engine, &tracker, seconds: 11, speed: 10)
        #expect(cues.map(\.time) == [5, 6, 7, 8, 9, 10])
        #expect(cues.last?.cue == .change)

        (engine, tracker) = started(workout(.distance(100)))
        engine.tick(seconds: 1, metres: 99)
        #expect(engine.countdown(speed: 0.5) == nil)  // barely moving
    }

    @Test func startingOverGivesNoCue() {
        var (engine, tracker) = started(workout(.time(10), .time(5)))
        _ = ride(&engine, &tracker, seconds: 15)
        engine.start()  // ride again
        #expect(ride(&engine, &tracker, seconds: 1).isEmpty)
        engine.reset()  // abandoned
        #expect(ride(&engine, &tracker, seconds: 1).isEmpty)
    }
}
