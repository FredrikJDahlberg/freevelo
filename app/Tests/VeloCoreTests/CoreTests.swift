import Foundation
import Testing
@testable import VeloCore

@Suite struct BikeDataTests {
    @Test func readsFieldsAfterSkippedOnes() {
        // Flags: speed (bit 0 clear), cadence, distance, power, heart rate.
        let packet = Data([0x54, 0x02, 0x10, 0x27, 0xB4, 0x00, 0x01, 0x02, 0x03, 0xFA, 0x00, 0x8C])
        #expect(BikeData.parse(packet) == BikeData(power: 250, cadence: 90, heartRate: 140))
    }

    @Test func handlesMissingSpeedAndNegativePower() {
        // Bit 0 set: no speed field. Power -5 W is clamped to zero.
        #expect(BikeData.parse(Data([0x41, 0x00, 0xFB, 0xFF]))?.power == 0)
    }

    @Test func toleratesShortPackets() {
        #expect(BikeData.parse(Data([0x00])) == nil)
        #expect(BikeData.parse(Data([0x44, 0x00, 0x10]))?.power == nil)
        #expect(BikeData.parseCyclingPower(Data([0, 0, 0x2C, 0x01])) == 300)
        #expect(BikeData.parseCyclingPower(Data([0, 0, 1])) == nil)
    }
}

@Suite struct HeartRateTests {
    @Test func readsOneAndTwoByteValues() {
        #expect(HeartRate.parse(Data([0x00, 142])) == 142)
        #expect(HeartRate.parse(Data([0x01, 0x2C, 0x01])) == 300)
        // Contact detected, followed by an R-R interval that is not part of the value.
        #expect(HeartRate.parse(Data([0x16, 150, 0x90, 0x01])) == 150)
    }

    @Test(arguments: [
        [UInt8](), [0x00], [0x01, 142], [0x00, 0],
        [0x04, 142],  // contact supported but not detected
    ])
    func rejectsUnusablePackets(bytes: [UInt8]) {
        #expect(HeartRate.parse(Data(bytes)) == nil)
    }
}

@Suite struct ControlModeTests {
    @Test func ergHoldsTheTargetAndOtherwiseRidesFlat() {
        #expect(TrainerMode.select(.erg, targetWatts: 200, baseGrade: 3) == .erg(watts: 200))
        #expect(TrainerMode.select(.erg, targetWatts: nil, baseGrade: 3) == .simulation(grade: 0))
    }

    @Test(arguments: [200, nil])
    func resistanceModeIgnoresTheTarget(target: Int?) {
        #expect(TrainerMode.select(.resistance, targetWatts: target, baseGrade: 3)
            == .simulation(grade: 3))
    }
}

@Suite struct FreeRideTests {
    @Test func isOneStepWithoutATargetThatTheRiderEnds() {
        let workout = BuiltInWorkouts.freeRide
        #expect(workout.steps.map(\.duration) == [.open])
        #expect(workout.steps[0].power == nil)
        #expect(BuiltInWorkouts.all.contains(workout))
    }

    @Test func goesOnPastItsEstimatedLength() {
        var engine = WorkoutEngine(workout: BuiltInWorkouts.freeRide)
        engine.start()
        engine.tick(seconds: 100, metres: 0)
        #expect(engine.position == 100)
        engine.tick(seconds: 800, metres: 0)
        #expect(engine.state == .running)
        #expect(engine.position == 900)
    }
}

@Suite struct TrainerControllerTests {
    private func ok(_ opcode: UInt8) -> Data { Data([0x80, opcode, 0x01]) }

    /// A controller that has control and has been started.
    private func ready() -> TrainerController {
        var controller = TrainerController()
        _ = controller.nextCommand(now: 0)
        controller.handleResponse(ok(0x00))
        _ = controller.nextCommand(now: 1)
        controller.handleResponse(ok(0x07))
        return controller
    }

    @Test func requestsControlStartsThenSendsTheMode() {
        var controller = TrainerController()
        controller.desired = .erg(watts: 250)
        #expect(controller.nextCommand(now: 0) == Data([0x00]))
        #expect(controller.nextCommand(now: 1) == nil)  // awaiting the response
        controller.handleResponse(ok(0x00))
        #expect(controller.nextCommand(now: 1) == Data([0x07]))
        controller.handleResponse(ok(0x07))
        #expect(controller.nextCommand(now: 1.2) == nil)  // too soon
        #expect(controller.nextCommand(now: 2) == Data([0x05, 0xFA, 0x00]))
        controller.handleResponse(ok(0x05))
        #expect(controller.applied == .erg(watts: 250))
        #expect(controller.nextCommand(now: 3) == nil)  // nothing changed
    }

    @Test func encodesSimulationAndClampsGrade() {
        var controller = ready()
        controller.desired = .simulation(grade: -40)
        #expect(controller.nextCommand(now: 2) == Data([0x11, 0, 0, 0x18, 0xFC, 40, 51]))
    }

    @Test func switchesBetweenErgAndResistance() {
        var controller = ready()
        controller.desired = .erg(watts: 200)
        let erg = controller.nextCommand(now: 2)
        controller.handleResponse(ok(0x05))
        controller.desired = .simulation(grade: 2)
        #expect(controller.nextCommand(now: 3) == Data([0x11, 0, 0, 200, 0, 40, 51]))
        controller.handleResponse(ok(0x11))
        controller.desired = .erg(watts: 200)
        #expect(controller.nextCommand(now: 4) == erg)  // the same target is sent again
    }

    @Test func retriesAfterTimeoutAndWriteFailure() {
        var controller = ready()
        controller.desired = .erg(watts: 100)
        let command = controller.nextCommand(now: 2)
        #expect(controller.nextCommand(now: 4) == nil)
        #expect(controller.nextCommand(now: 5.1) == command)
        controller.writeFailed("busy")
        #expect(controller.nextCommand(now: 6) == command)
    }

    @Test func doesNotRepeatARejectedTarget() {
        var controller = ready()
        controller.desired = .erg(watts: 100)
        _ = controller.nextCommand(now: 2)
        controller.handleResponse(Data([0x80, 0x05, 0x02]))
        #expect(controller.problem != nil)
        #expect(controller.nextCommand(now: 3) == nil)
        #expect(controller.problem != nil)  // still not in the wanted mode
        controller.desired = .erg(watts: 110)
        #expect(controller.nextCommand(now: 4) != nil)
    }

    @Test func aProblemLastsUntilTheTrainerAcceptsACommand() {
        var controller = ready()
        controller.desired = .erg(watts: 100)
        _ = controller.nextCommand(now: 2)
        controller.handleResponse(Data([0x80, 0x05, 0x04]))
        #expect(controller.problem?.contains("target power") == true)
        controller.desired = .simulation(grade: 0)
        _ = controller.nextCommand(now: 3)
        #expect(controller.problem != nil)  // sending is not yet success
        controller.handleResponse(ok(0x11))
        #expect(controller.problem == nil)

        controller.desired = .erg(watts: 100)
        _ = controller.nextCommand(now: 4)
        controller.writeFailed("busy")
        #expect(controller.problem == "Command failed: busy")
        _ = controller.nextCommand(now: 5)
        controller.handleResponse(ok(0x05))
        #expect(controller.problem == nil)
    }

    @Test func regainingControlClearsTheWarning() {
        var controller = ready()
        controller.desired = .erg(watts: 100)
        _ = controller.nextCommand(now: 2)
        controller.handleResponse(Data([0x80, 0x05, 0x05]))
        #expect(controller.problem != nil)
        _ = controller.nextCommand(now: 3)
        controller.handleResponse(ok(0x00))
        #expect(controller.problem == nil)
    }

    @Test func resetClearsTheProblem() {
        var controller = ready()
        controller.writeFailed("gone")
        controller.reset()
        #expect(controller.problem == nil)
    }

    @Test func requestsControlAgainWhenWithdrawn() {
        var controller = ready()
        controller.desired = .erg(watts: 100)
        _ = controller.nextCommand(now: 2)
        controller.handleResponse(Data([0x80, 0x05, 0x05]))
        #expect(controller.nextCommand(now: 3) == Data([0x00]))
    }

    @Test func aResetIsFollowedAtOnceAndTheModeSentAgain() {
        var controller = ready()
        controller.desired = .simulation(grade: 2)
        _ = controller.nextCommand(now: 2)
        controller.handleResponse(ok(0x11))
        #expect(controller.nextCommand(now: 3) == nil)  // in the wanted mode
        controller.handleStatus(Data([0x01]), now: 3)
        #expect(controller.applied == nil)
        #expect(controller.problem == nil)
        #expect(controller.nextCommand(now: 4) == Data([0x00]))
        controller.handleResponse(ok(0x00))
        #expect(controller.nextCommand(now: 5) == Data([0x07]))
        controller.handleResponse(ok(0x07))
        #expect(controller.nextCommand(now: 6) == Data([0x11, 0, 0, 200, 0, 40, 51]))
    }

    @Test func controlTakenByAnotherAppIsAskedForAfterAWhile() {
        var controller = ready()
        controller.desired = .simulation(grade: 2)
        _ = controller.nextCommand(now: 2)
        controller.handleResponse(ok(0x11))
        controller.handleStatus(Data([0xFF]), now: 3)
        #expect(controller.problem == TrainerController.withdrewControl)
        #expect(controller.nextCommand(now: 4) == nil)
        #expect(controller.nextCommand(now: 7.9) == nil)
        #expect(controller.nextCommand(now: 8) == Data([0x00]))
        controller.handleResponse(ok(0x00))
        #expect(controller.problem == nil)
        _ = controller.nextCommand(now: 9)
        controller.handleResponse(ok(0x07))
        #expect(controller.nextCommand(now: 10) == Data([0x11, 0, 0, 200, 0, 40, 51]))
    }

    @Test func aStopByTheRiderStartsAgain() {
        var controller = ready()
        controller.desired = .erg(watts: 150)
        _ = controller.nextCommand(now: 2)
        controller.handleResponse(ok(0x05))
        controller.handleStatus(Data([0x02, 0x01]), now: 3)
        #expect(controller.nextCommand(now: 3) == Data([0x07]))
        controller.handleResponse(ok(0x07))
        #expect(controller.nextCommand(now: 4) == Data([0x05, 150, 0]))
        controller.handleStatus(Data([0x08, 150, 0]), now: 4)  // target power changed: no change
        controller.handleResponse(ok(0x05))
        #expect(controller.nextCommand(now: 5) == nil)
    }

    @Test func aResetWhileWaitingDoesNotWaitForTheReply() {
        var controller = ready()
        controller.desired = .erg(watts: 100)
        _ = controller.nextCommand(now: 2)
        controller.handleStatus(Data([0x01]), now: 2.2)
        #expect(controller.nextCommand(now: 2.5) == Data([0x00]))
    }

    @Test func aReplyDueAtAStopDoesNotCountAsApplied() {
        var controller = ready()
        controller.desired = .erg(watts: 100)
        let command = controller.nextCommand(now: 2)
        controller.handleStatus(Data([0x02, 0x01]), now: 2.1)
        controller.handleResponse(ok(0x05))  // to the command sent before the stop
        #expect(controller.applied == nil)
        #expect(controller.nextCommand(now: 3) == Data([0x07]))
        controller.handleResponse(ok(0x07))
        #expect(controller.nextCommand(now: 4) == command)
    }

    @Test func aRefusalOfControlIsAskedAgainAfterAWhile() {
        var controller = TrainerController()
        _ = controller.nextCommand(now: 0)
        controller.handleResponse(Data([0x80, 0x00, 0x05]))
        #expect(controller.problem == TrainerController.refusedControl)
        #expect(controller.nextCommand(now: 1) == nil)
        #expect(controller.nextCommand(now: 4.9) == nil)
        #expect(controller.nextCommand(now: 5) == Data([0x00]))
        controller.handleResponse(Data([0x80, 0x00, 0x04]))
        #expect(controller.nextCommand(now: 9.9) == nil)
        #expect(controller.nextCommand(now: 10) == Data([0x00]))
        controller.handleResponse(ok(0x00))
        #expect(controller.problem == nil)
    }

    @Test func aFailedRequestForControlWaitsLikeARefusal() {
        var controller = TrainerController()
        #expect(controller.nextCommand(now: 0) == Data([0x00]))
        controller.writeFailed("Unknown ATT error.")
        #expect(controller.problem == TrainerController.failedControlRequest)
        #expect(controller.nextCommand(now: 1) == nil)
        #expect(controller.nextCommand(now: 4.9) == nil)
        #expect(controller.nextCommand(now: 5) == Data([0x00]))
        controller.handleResponse(ok(0x00))
        #expect(controller.problem == nil)
    }

    @Test func aWithdrawalIsReportedAsSuch() {
        var controller = ready()
        _ = controller.nextCommand(now: 2)
        controller.handleResponse(Data([0x80, 0x11, 0x05]))
        #expect(controller.problem == TrainerController.withdrewControl)
    }

    @Test func aReplyThatMayBeLateIsNotTrusted() {
        var controller = ready()
        controller.desired = .erg(watts: 100)
        let command = controller.nextCommand(now: 2)
        #expect(controller.isAwaitingReply(now: 4.9))
        #expect(!controller.isAwaitingReply(now: 5))
        #expect(controller.nextCommand(now: 5) == command)  // the first was given up on
        // This may answer either command, so the second is sent again.
        controller.handleResponse(Data([0x80, 0x05, 0x02]))
        #expect(controller.problem == nil)
        #expect(controller.applied == nil)
        #expect(controller.nextCommand(now: 5.5) == command)
        controller.handleResponse(ok(0x05))
        #expect(controller.applied == .erg(watts: 100))
    }

    @Test func repliesAreTrustedAgainAfterAnUncertainOne() {
        var controller = ready()
        controller.desired = .erg(watts: 100)
        _ = controller.nextCommand(now: 2)
        _ = controller.nextCommand(now: 5)  // gives up, sends again
        controller.handleResponse(ok(0x05))  // ambiguous
        controller.desired = .simulation(grade: 1)
        _ = controller.nextCommand(now: 6)
        controller.handleResponse(ok(0x11))
        #expect(controller.applied == .simulation(grade: 1))
    }

    @Test func resetKeepsTheDesiredMode() {
        var controller = ready()
        controller.desired = .erg(watts: 100)
        controller.reset()
        #expect(controller.desired == .erg(watts: 100))
        #expect(controller.nextCommand(now: 0) == Data([0x00]))
    }
}

@Suite struct WorkoutEngineTests {
    private let workout = Workout(id: "t", name: "t", steps: [
        WorkoutStep(name: "a", duration: .time(10), power: .percentFTP(50...50)),
        WorkoutStep(name: "b", duration: .distance(100), power: .watts(200...220)),
        WorkoutStep(name: "c", duration: .open),
    ])

    @Test func advancesByTimeDistanceAndSkip() {
        var engine = WorkoutEngine(workout: workout)
        engine.tick(seconds: 5, metres: 0)
        #expect(engine.totalElapsed == 0)  // not started

        engine.start()
        #expect(engine.targetWatts(PowerProfile(ftp: 200)) == 100)
        engine.tick(seconds: 12, metres: 50)
        #expect(engine.stepIndex == 1)
        #expect(engine.stepElapsed == 2)  // overflow carries over
        engine.tick(seconds: 5, metres: 99)
        #expect(engine.stepIndex == 1)
        engine.tick(seconds: 1, metres: 1)
        #expect(engine.stepIndex == 2)
        engine.tick(seconds: 1000, metres: 1000)
        #expect(engine.state == .running)  // open steps wait for the rider
        #expect(engine.targetWatts(PowerProfile(ftp: 200)) == nil)
        engine.skip()
        #expect(engine.state == .finished)
        // The last step ran past its estimate: 22 s of earlier steps, then 1000 s.
        #expect(engine.position == 1022)
    }

    @Test func pauseStopsTheClock() {
        var engine = WorkoutEngine(workout: workout)
        engine.start()
        engine.tick(seconds: 4, metres: 0)
        engine.pause()
        engine.tick(seconds: 60, metres: 500)
        #expect(engine.totalElapsed == 4)
        engine.start()
        #expect(engine.stepElapsed == 4)  // resumed, not restarted
    }

    @Test func autoPausesAfterADelayAndResumesWhenPedaling() {
        var engine = WorkoutEngine(workout: workout)
        engine.start()
        engine.updateAutoPause(pedaling: false, seconds: 2)
        engine.updateAutoPause(pedaling: true, seconds: 1)  // starts the delay again
        engine.updateAutoPause(pedaling: false, seconds: 2)
        #expect(engine.state == .running)
        engine.updateAutoPause(pedaling: false, seconds: 1)
        #expect(engine.state == .paused)
        #expect(engine.isAutoPaused)

        engine.updateAutoPause(pedaling: true, seconds: 1)
        engine.updateAutoPause(pedaling: false, seconds: 1)  // starts the delay again
        engine.updateAutoPause(pedaling: true, seconds: 1)
        #expect(engine.state == .paused)
        engine.updateAutoPause(pedaling: true, seconds: 1)
        #expect(engine.state == .running)
        #expect(!engine.isAutoPaused)
    }

    @Test func aPauseForLostPowerResumesWhenPedaling() {
        var engine = WorkoutEngine(workout: workout)
        engine.pauseAutomatically()
        #expect(engine.state == .ready)  // nothing to pause
        engine.start()
        engine.pauseAutomatically()
        #expect(engine.state == .paused)
        #expect(engine.isAutoPaused)
        engine.updateAutoPause(pedaling: true, seconds: WorkoutEngine.autoResumeDelay)
        #expect(engine.state == .running)

        engine.hold()
        engine.pauseAutomatically()
        engine.release()
        #expect(engine.state == .running)  // a hold is left alone
        engine.pause()
        engine.pauseAutomatically()
        #expect(!engine.isAutoPaused)  // so is a manual pause
    }

    @Test func aManualPauseDoesNotResumeByItself() {
        var engine = WorkoutEngine(workout: workout)
        engine.updateAutoPause(pedaling: true, seconds: 60)
        #expect(engine.state == .ready)  // pedaling does not start a workout

        engine.start()
        engine.pause()
        engine.updateAutoPause(pedaling: true, seconds: 60)
        #expect(engine.state == .paused)

        // Pausing during an automatic pause, as when the trainer disconnects, makes it last.
        engine.start()
        engine.updateAutoPause(pedaling: false, seconds: 3)
        engine.pause()
        engine.updateAutoPause(pedaling: true, seconds: 60)
        #expect(engine.state == .paused)
        #expect(!engine.isAutoPaused)
    }

    @Test func endingOrFinishingClearsAnAutomaticPause() {
        var engine = WorkoutEngine(workout: workout)
        engine.start()
        engine.updateAutoPause(pedaling: false, seconds: 3)
        engine.reset()
        #expect(!engine.isAutoPaused)

        engine.start()
        engine.updateAutoPause(pedaling: false, seconds: 3)
        for _ in workout.steps { engine.skip() }
        #expect(engine.state == .finished)
        #expect(!engine.isAutoPaused)
    }

    @Test func aHoldStopsTheWorkoutUntilReleased() {
        var engine = WorkoutEngine(workout: workout)
        engine.start()
        engine.hold()
        engine.tick(seconds: 600, metres: 100)
        engine.updateAutoPause(pedaling: true, seconds: 60)
        #expect(engine.state == .paused)
        #expect(engine.totalElapsed == 0)
        engine.release()
        #expect(engine.state == .running)
    }

    @Test func anAutomaticPauseDoesNotResumeDuringAHold() {
        var engine = WorkoutEngine(workout: workout)
        engine.start()
        engine.updateAutoPause(pedaling: false, seconds: 3)
        engine.hold()
        engine.updateAutoPause(pedaling: true, seconds: 60)
        #expect(engine.state == .paused)
        engine.release()
        #expect(engine.isAutoPaused)
        engine.updateAutoPause(pedaling: true, seconds: 2)
        #expect(engine.state == .running)
    }

    @Test func releasingLeavesAManualPause() {
        var engine = WorkoutEngine(workout: workout)
        engine.start()
        engine.pause()
        engine.hold()
        engine.release()
        engine.updateAutoPause(pedaling: true, seconds: 60)
        #expect(engine.state == .paused)
    }

    @Test func onlyTheLastOfOverlappingHoldsResumes() {
        var engine = WorkoutEngine(workout: workout)
        engine.start()
        engine.hold()
        engine.hold()
        engine.release()
        #expect(engine.state == .paused)
        #expect(engine.isHeld)
        engine.release()
        #expect(engine.state == .running)
        #expect(!engine.isHeld)
    }

    @Test func pausingOrEndingDuringAHoldOutlastsIt() {
        var engine = WorkoutEngine(workout: workout)
        engine.start()
        engine.hold()
        engine.pause()  // as when the trainer disconnects
        engine.release()
        #expect(engine.state == .paused)

        engine.start()
        engine.hold()
        engine.reset()
        engine.release()
        #expect(engine.state == .ready)

        engine.start()
        engine.hold()
        for _ in workout.steps { engine.skip() }
        engine.release()
        #expect(engine.state == .finished)
    }

    @Test func finishingDoesNotCountExtraTime() {
        let short = Workout(id: "s", name: "s", steps: [WorkoutStep(name: "a", duration: .time(10))])
        var engine = WorkoutEngine(workout: short)
        engine.start()
        engine.tick(seconds: 12, metres: 0)
        #expect(engine.state == .finished)
        #expect(engine.totalElapsed == 10)
    }

    @Test func backRestartsThenStepsBack() {
        var engine = WorkoutEngine(workout: workout)
        engine.start()
        engine.skip()
        engine.tick(seconds: 20, metres: 10)
        engine.back()
        #expect(engine.stepIndex == 1)
        #expect(engine.stepElapsed == 0)
        engine.back()
        #expect(engine.stepIndex == 0)
    }

    @Test func intensityScalesTargetsWithinLimits() {
        var engine = WorkoutEngine(workout: workout)
        engine.start()
        engine.skip()
        engine.adjustIntensity(by: 10)
        #expect(engine.targetWatts(PowerProfile(ftp: 200)) == 231)
        engine.adjustIntensity(by: 500)
        #expect(engine.intensity == 150)
    }

}

@Suite struct PowerZoneTests {
    @Test func zonesCoverTheirOwnTargets() {
        let profile = PowerProfile(ftp: 200)
        for zone in 1...7 {
            let range = PowerTarget.zone(zone).wattRange(profile)
            let middle = (range.lowerBound + range.upperBound) / 2
            #expect(profile.zone(watts: middle) == zone)
        }
    }

    @Test func wattsFollowFTP() {
        #expect(PowerProfile(ftp: 200).wattRange(zone: 2) == 110...150)
        #expect(PowerProfile(ftp: 300).wattRange(zone: 2) == 165...225)
    }

    @Test func customZonesChangeTargetsAndClassification() throws {
        let zones = try #require(PowerZones(bounds: [0, 60, 70, 80, 90, 100, 110, 200]))
        let profile = PowerProfile(ftp: 200, zones: zones)
        #expect(PowerTarget.zone(2).wattRange(profile) == 120...140)
        #expect(profile.zone(watts: 119) == 1)
        #expect(profile.zone(watts: 120) == 2)
        #expect(profile.zone(watts: 1000) == 7)
    }

    @Test func aLimitStopsShortOfItsNeighbours() {
        var zones = PowerZones.standard
        zones.setBound(1, percent: 60)
        #expect(zones.bounds[1] == 60)
        zones.setBound(1, percent: 500)
        #expect(zones.bounds[1] == 74)
        zones.setBound(1, percent: 0)
        #expect(zones.bounds[1] == 41)
        zones.setBound(0, percent: -5)
        #expect(zones.bounds[0] == 0)
        zones.setBound(7, percent: .nan)
        zones.setBound(8, percent: 50)
        #expect(zones.bounds[7] == 180)
        #expect(PowerZones(bounds: zones.bounds) == zones)
    }

    @Test(arguments: [
        [40.0, 55, 75], [40, 55, 55, 90, 105, 120, 150, 180],
        [-1, 55, 75, 90, 105, 120, 150, 180], [40, 55, 75, 90, 105, 120, 150, 2000],
    ])
    func rejectsInvalidLimits(bounds: [Double]) {
        #expect(PowerZones(bounds: bounds) == nil)
    }
}

@Suite struct RideSimulatorTests {
    @Test func reachesAPlausibleSpeedAndCoasts() {
        var ride = RideSimulator()
        ride.step(watts: 200, riderMass: 75, dt: 300)
        #expect((8.5...10.5).contains(ride.speed))  // roughly 31–38 km/h on the flat
        ride.step(watts: 0, riderMass: 75, dt: 600)
        #expect(ride.speed == 0)
    }
}

@Suite struct ErgEntryTests {
    private func settle(_ entry: inout ErgEntry, target: Int = 186) {
        for _ in 0..<30 { _ = entry.watts(target: target, cadence: 80, power: 180, seconds: 0.25) }
    }

    @Test func asksForLittleAtLowCadenceThenRampsToTheTarget() {
        var entry = ErgEntry()
        #expect(entry.watts(target: 186, cadence: 14, power: 0, seconds: 0.25) == 40)
        #expect(entry.watts(target: 186, cadence: 30, power: 60, seconds: 0.25) == 60)
        #expect(entry.watts(target: 186, cadence: 39, power: 60, seconds: 0.25) == 78)
        #expect(entry.watts(target: 186, cadence: 40, power: 60, seconds: 0.25) == 104)
        settle(&entry)
        #expect(entry.watts(target: 186, cadence: 80, power: 180, seconds: 0.25) == 186)
    }

    @Test func neverAsksForMoreThanTheTarget() {
        var entry = ErgEntry()
        #expect(entry.watts(target: 30, cadence: 14, power: 0, seconds: 0.25) == 30)
        #expect(entry.watts(target: 60, cadence: 80, power: 60, seconds: 1) == 60)
    }

    @Test func aMomentaryZeroCadenceDoesNotStartOver() {
        var entry = ErgEntry()
        settle(&entry)
        #expect(entry.watts(target: 186, cadence: 0, power: 110, seconds: 0.25) == 186)
        #expect(entry.watts(target: 186, cadence: 0, power: 0, seconds: 1) == 186)
    }

    @Test func startsOverAfterThreeSecondsWithoutPedaling() {
        var entry = ErgEntry()
        settle(&entry)
        #expect(entry.watts(target: 186, cadence: 0, power: 0, seconds: 3) == 40)
        #expect(entry.watts(target: 186, cadence: 45, power: 50, seconds: 0.25) == 104)
    }

    @Test func aNewTargetWhileRidingIsHeldAtOnce() {
        var entry = ErgEntry()
        settle(&entry)
        #expect(entry.watts(target: 250, cadence: 85, power: 180, seconds: 0.25) == 250)
    }

    @Test func aStepWithoutATargetAsksForNothingAndRampsAgain() {
        var entry = ErgEntry()
        settle(&entry)
        #expect(entry.watts(target: nil, cadence: 80, power: 180, seconds: 0.25) == nil)
        #expect(entry.watts(target: 186, cadence: 80, power: 180, seconds: 0.25) == 104)
    }
}
