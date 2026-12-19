import Foundation
import Testing
@testable import VeloCore

@Suite struct RampTestTests {
    @Test func ftpAtARampIsThreeQuartersOfIt() {
        #expect(RampTestResult.ftp(atRamp: 260) == 195)
    }

    @Test func takesThreeQuartersOfTheBestMinute() {
        // Rising minutes, then the rider stops.
        let watts = [200, 220, 240].flatMap { Array(repeating: $0, count: 60) }
            + Array(repeating: 0, count: 30)
        let result = RampTestResult(watts: watts)
        #expect(result?.bestMinute == 240)
        #expect(result?.estimatedFTP == 180)
    }

    @Test func theBestMinuteMaySpanTwoSteps() {
        // Half of the last step: the best minute is half 240 W and half 260 W.
        let watts = Array(repeating: 240, count: 60) + Array(repeating: 260, count: 30)
        #expect(RampTestResult(watts: watts)?.bestMinute == 250)
    }

    @Test func needsAWholeMinute() {
        #expect(RampTestResult(watts: Array(repeating: 300, count: 59)) == nil)
        #expect(RampTestResult(watts: Array(repeating: 300, count: 60))?.bestMinute == 300)
    }

    @Test func risesByTwentyWattsAMinute() {
        let steps = BuiltInWorkouts.rampTest.steps
        #expect(steps.count == 22)
        let ramp = steps.dropFirst().dropLast()
        #expect(ramp.allSatisfy { $0.duration == .time(60) })
        #expect(ramp.map(\.power) == (0..<20).map {
            let watts = 120 + Double($0) * 20
            return PowerTarget.watts(watts...watts)
        })
        #expect(BuiltInWorkouts.all.contains(BuiltInWorkouts.rampTest))
    }
}

/// The test workouts in `Samples`, for the rider to import.
private func sample(_ name: String) throws -> Workout {
    let file = URL(filePath: #filePath)
        .deletingLastPathComponent().appending(path: "../../Samples/\(name).fit")
    return try FITWorkoutDecoder.decode(Data(contentsOf: file), id: name, fallbackName: name)
}

@Suite struct PowerCheckTests {
    /// The test plan's table relies on these.
    @Test func matchesTheTestPlan() throws {
        let steps = try sample("Power Check").steps
        #expect(steps.map { Int($0.estimatedSeconds / 60) }
            == [10, 3, 3, 3, 3, 2, 3, 3, 2, 2, 2, 3, 3, 3])
        let watts: [Double?] = [
            120, 100, 150, 200, 230, 100, 120, 120, 200, 200, 200, nil, nil, nil,
        ]
        #expect(steps.map(\.power) == watts.map { $0.map { .watts($0...$0) } })
        #expect(steps[8].cadence == 65...75)
        #expect(steps.allSatisfy { ($0.note?.utf8.count ?? 0) <= FITWorkoutEncoder.maximumNoteBytes })
    }
}

@Suite struct CadenceTestTests {
    /// One target throughout, so that only the cadence changes between the two blocks.
    @Test func holdsOneTargetThroughSteadyAndChangingCadence() throws {
        let steps = try sample("Cadence Test").steps
        #expect(steps.map(\.estimatedSeconds)
            == [300, 300, 120] + Array(repeating: 30, count: 10) + [180])
        #expect(steps.dropFirst().dropLast().allSatisfy { $0.power == .watts(150...150) })
        #expect(steps[1].cadence == 85...95)
        #expect(steps[3...12].map(\.cadence)
            == Array(repeating: [75...85, 95...105], count: 5).flatMap { $0 })
        #expect(steps[3].name == "80 rpm, 1 of 5")
        #expect(steps[4].note == "Change smoothly to 100 rpm and hold it.")
        #expect(steps.allSatisfy { ($0.note?.utf8.count ?? 0) <= FITWorkoutEncoder.maximumNoteBytes })
        #expect(steps.allSatisfy { $0.name.utf8.count <= 47 })
    }
}

@Suite struct ConnectionCheckTests {
    @Test func everyStepSaysWhatToCheck() throws {
        let steps = try sample("Connection Check").steps
        #expect(steps.count == 10)
        #expect(steps.allSatisfy { $0.note != nil })
        #expect(steps.allSatisfy { ($0.note?.utf8.count ?? 0) <= FITWorkoutEncoder.maximumNoteBytes })
        // Steps that need the rider to act wait for Next.
        #expect(steps.filter { $0.duration == .open }.count == 6)
    }
}

@Suite struct FTPTestTests {
    @Test func takes95PercentOfTheEffortsAverage() {
        #expect(FTPTestResult(watts: Array(repeating: 260, count: 1200))?.estimatedFTP == 247)
        #expect(FTPTestResult(watts: Array(repeating: 260, count: 59)) == nil)
    }

    @Test func countsOnlyTheEffort() throws {
        let workout = BuiltInWorkouts.ftpTest
        let effort = try #require(FTPTestResult.effort(in: workout))
        #expect(effort.end - effort.start == 1200)
        #expect(workout.steps[effort.index].power == nil)
        // The warm up at 150 W does not count, nor does the cool down at 100 W.
        var samples = stride(from: 1.0, through: effort.start, by: 1).map { (position: $0, watts: 150) }
        #expect(FTPTestResult.estimate(in: workout, samples: samples) == nil)
        samples += stride(from: effort.start + 1, through: effort.end, by: 1).map { (position: $0, watts: 200) }
        samples += (1...300).map { (position: effort.end + Double($0), watts: 100) }
        #expect(FTPTestResult.estimate(in: workout, samples: samples)?.estimatedFTP == 190)
        #expect(FTPTestResult.estimate(in: BuiltInWorkouts.rampTest, samples: samples) == nil)
    }
}

@Suite struct RampTestStopTests {
    /// A ramp test being ridden, in the given step, ticked four times a second as in the app.
    private struct Ride {
        var engine = WorkoutEngine(workout: BuiltInWorkouts.rampTest)
        var stop = RampTestStop()
        var autoPause = true

        init(step: Int, workout: Workout = BuiltInWorkouts.rampTest) {
            engine = WorkoutEngine(workout: workout)
            engine.start()
            _ = ride(1, pedaling: true)
            for _ in 0..<step { engine.skip() }
        }

        /// Seconds until the test should end, or `nil` if it goes on throughout.
        mutating func ride(_ seconds: Double, pedaling: Bool, known: Bool = true) -> Double? {
            for tick in 1...Int(seconds * 4) {
                if stop.update(engine, isPedaling: pedaling, isKnown: known, seconds: 0.25) {
                    engine.finish()
                    return Double(tick) / 4
                }
                if autoPause || engine.isAutoPaused {
                    engine.updateAutoPause(pedaling: pedaling, seconds: 0.25)
                }
                engine.tick(seconds: 0.25, metres: 0)
            }
            return nil
        }
    }

    @Test(arguments: [true, false]) func endsFiveSecondsAfterTheRiderStops(autoPause: Bool) {
        var ride = Ride(step: 5)
        ride.autoPause = autoPause
        #expect(ride.ride(10, pedaling: true) == nil)
        #expect(ride.ride(20, pedaling: false) == 5)
        #expect(ride.engine.state == .finished)
        #expect(ride.engine.stepIndex == 5)
        // The step given up in and the ones after it are not done.
        #expect(ride.engine.isDone(step: 4))
        #expect(!ride.engine.isDone(step: 5) && !ride.engine.isDone(step: 21))
        #expect(ride.engine.stepProgress < 0.5)
        ride.engine.start()
        #expect(!ride.engine.endedEarly && ride.engine.stepIndex == 0)
    }

    @Test func survivesABriefStop() {
        var ride = Ride(step: 5)
        #expect(ride.ride(4.5, pedaling: false) == nil)
        #expect(ride.engine.isAutoPaused)
        #expect(ride.ride(1, pedaling: true) == nil)
        // The count starts over, also within the automatic pause.
        #expect(ride.ride(4.5, pedaling: false) == nil)
        #expect(ride.ride(3, pedaling: true) == nil)
        #expect(ride.engine.state == .running)
    }

    @Test(arguments: [0, 1, 21]) func onlyPausesOffTheTellingRamp(step: Int) {
        var ride = Ride(step: step)
        #expect(ride.ride(30, pedaling: false) == nil)
        #expect(ride.engine.isAutoPaused)
    }

    @Test func aLostTrainerDoesNotEndIt() {
        var ride = Ride(step: 5)
        ride.engine.pauseAutomatically()
        #expect(ride.ride(30, pedaling: false, known: false) == nil)
        // It is back, with the rider still waiting.
        #expect(ride.ride(30, pedaling: false) == nil)
        #expect(ride.ride(3, pedaling: true) == nil)
        #expect(ride.engine.state == .running)
        #expect(ride.ride(30, pedaling: false) == 5)
    }

    @Test func aPauseOrAQuestionDoesNotEndIt() {
        var paused = Ride(step: 5)
        paused.engine.pause()
        #expect(paused.ride(30, pedaling: false) == nil)
        var held = Ride(step: 5)
        held.engine.hold()
        #expect(held.ride(30, pedaling: false) == nil)
    }

    @Test func aTestRiddenToTheEndIsAllDone() {
        var engine = WorkoutEngine(workout: BuiltInWorkouts.rampTest)
        engine.start()
        for _ in BuiltInWorkouts.rampTest.steps { engine.skip() }
        #expect(engine.state == .finished && !engine.endedEarly)
        #expect(engine.isDone(step: 21) && engine.stepProgress == 1)
    }

    @Test func otherWorkoutsGoOn() {
        var ride = Ride(step: 2, workout: BuiltInWorkouts.vo2max)
        #expect(ride.ride(30, pedaling: false) == nil)
    }
}
