import Testing
@testable import VeloCore

@Suite struct RampTestTests {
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

@Suite struct PowerCheckTests {
    /// The test plan's table relies on these.
    @Test func matchesTheTestPlan() {
        let steps = BuiltInWorkouts.powerCheck.steps
        #expect(steps.map { Int($0.estimatedSeconds / 60) }
            == [10, 3, 3, 3, 3, 2, 3, 3, 2, 2, 2, 3, 3, 3])
        let watts: [Double?] = [
            120, 100, 150, 200, 230, 100, 120, 120, 200, 200, 200, nil, nil, nil,
        ]
        #expect(steps.map(\.power) == watts.map { $0.map { .watts($0...$0) } })
        #expect(steps[8].cadence == 65...75)
        #expect(steps.allSatisfy { ($0.note?.utf8.count ?? 0) <= FITWorkoutEncoder.maximumNoteBytes })
        #expect(BuiltInWorkouts.all.contains(BuiltInWorkouts.powerCheck))
    }
}

@Suite struct ConnectionCheckTests {
    @Test func everyStepSaysWhatToCheck() {
        let steps = BuiltInWorkouts.connectionCheck.steps
        #expect(steps.count == 10)
        #expect(steps.allSatisfy { $0.note != nil })
        #expect(steps.allSatisfy { ($0.note?.utf8.count ?? 0) <= FITWorkoutEncoder.maximumNoteBytes })
        // Steps that need the rider to act wait for Next.
        #expect(steps.filter { $0.duration == .open }.count == 6)
        #expect(BuiltInWorkouts.all.contains(BuiltInWorkouts.connectionCheck))
    }
}
