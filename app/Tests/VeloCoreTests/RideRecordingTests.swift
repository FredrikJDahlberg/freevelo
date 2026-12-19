import Foundation
import Testing
@testable import VeloCore

private let begin = Date(timeIntervalSince1970: 1_800_000_000)

private func moment(
    _ second: Double, timer: Double, running: Bool = true, step: Int = 0, power: Int = 200,
    heartRate: Int? = 140
) -> RideRecorder.Moment {
    RideRecorder.Moment(
        time: begin.addingTimeInterval(second), timerSeconds: timer, isRunning: running,
        step: step, power: power, cadence: 90, heartRate: heartRate, speed: 9,
        distance: timer * 9)
}

/// 60 s on step 0, a 30 s pause, then 40 s on step 1, with updates four times a second.
private func recordedRide() -> RideRecorder {
    var recorder = RideRecorder(name: "Test", first: moment(0, timer: 0))
    for tick in 1...240 {
        let t = Double(tick) / 4
        recorder.update(moment(t, timer: t, power: 100))
    }
    for tick in 241...360 {
        recorder.update(moment(Double(tick) / 4, timer: 60, running: false, power: 0))
    }
    for tick in 361...520 {
        let t = Double(tick) / 4
        recorder.update(moment(t, timer: t - 30, step: 1, power: 300, heartRate: nil))
    }
    return recorder
}

@Suite struct RideRecorderTests {
    @Test func samplesOnceASecondOnlyWhileRunning() throws {
        let ride = try #require(recordedRide().activity)
        #expect(Set(ride.samples.map(\.time)).count == ride.samples.count)
        #expect(ride.samples.count == 102)  // seconds 0...60 and 90...130
        #expect(ride.timerSeconds == 100)
        #expect(ride.end.timeIntervalSince(ride.start) == 130)
        #expect(ride.events.map(\.running) == [true, false, true, false])
    }

    @Test func makesALapForEachRiddenStep() throws {
        var recorder = recordedRide()
        // Skipping two steps while paused adds no empty lap.
        recorder.update(moment(131, timer: 100, running: false, step: 2))
        recorder.update(moment(132, timer: 100, running: false, step: 3))
        let ride = try #require(recorder.activity)
        #expect(ride.laps.count == 2)
        #expect(ride.laps.map(\.timerSeconds).reduce(0, +) == ride.timerSeconds)
        #expect(ride.laps.map(\.distance).reduce(0, +) == ride.distance)
    }

    @Test func hasNothingToSaveBeforeAnyRiding() {
        #expect(RideRecorder(name: "x", first: moment(0, timer: 0)).activity == nil)
    }

    @Test func summarisesTheSamples() throws {
        let totals = try #require(recordedRide().activity).statistics
        #expect(totals.maximumPower == 300)
        #expect((175...185).contains(totals.averagePower))
        #expect(totals.averageHeartRate == 140)  // missing readings are left out
        #expect(totals.work == totals.averagePower * 100)
        #expect(try #require(totals.normalizedPower) > totals.averagePower)
    }

    @Test func normalizedPowerOfASteadyRideIsItsPower() {
        let samples = (0..<120).map { second in
            RideSample(
                time: begin.addingTimeInterval(Double(second)), power: 250, cadence: 0,
                heartRate: nil, speed: 9, distance: 0, lap: 0)
        }
        let totals = RideStatistics(samples: samples, timerSeconds: 120, distance: 1000)
        #expect(totals.normalizedPower == 250)
        #expect(totals.averageCadence == nil)
        #expect(
            RideStatistics(samples: Array(samples.prefix(29)), timerSeconds: 29, distance: 1)
                .normalizedPower == nil)
    }
}

@Suite struct FITActivityEncoderTests {
    private func value(_ record: FITWorkoutDecoder.Record, _ field: Int) -> Int? {
        record.uint(field).map(Int.init)
    }

    @Test func writesAReadableActivity() throws {
        let ride = try #require(recordedRide().activity)
        let data = FITActivityEncoder.encode(ride, timeZone: TimeZone(secondsFromGMT: 3600)!)
        // The reader checks the header, the lengths and the checksum.
        let messages = try FITWorkoutDecoder.readMessages([UInt8](data))
        func all(_ number: Int) -> [FITWorkoutDecoder.Record] {
            messages.filter { $0.number == number }
        }

        #expect(messages.first?.number == 0)
        #expect(value(all(0)[0], 0) == 4)  // an activity file
        #expect(all(20).count == ride.samples.count)
        #expect(all(19).count == 2)
        #expect(all(21).compactMap { value($0, 1) } == [0, 1, 0, 4])

        let session = try #require(all(18).first)
        #expect(value(session, 5) == 2)
        #expect(value(session, 6) == 6)
        #expect(value(session, 7) == 130_000)
        #expect(value(session, 8) == 100_000)
        #expect(value(session, 9) == 90_000)
        #expect(value(session, 21) == 300)
        #expect(value(session, 26) == 2)

        let start = FITWriter.timestamp(ride.start)
        #expect(value(all(20)[0], 253) == start)
        #expect(value(all(20)[0], 3) == 140)
        #expect(value(all(20).last!, 3) == nil)  // no heart rate reading
        let activity = try #require(all(34).first)
        #expect(value(activity, 5) == value(activity, 253)! + 3600)

        // Records and events are in time order, and each lap follows its records.
        let timed = messages.filter { $0.number == 20 || $0.number == 21 }
        let times = timed.compactMap { value($0, 253) }
        #expect(times == times.sorted())
        let firstLap = try #require(messages.firstIndex { $0.number == 19 })
        #expect(messages[..<firstLap].filter { $0.number == 20 }.count == 61)
    }

    @Test func isNotMistakenForAWorkout() throws {
        let data = FITActivityEncoder.encode(try #require(recordedRide().activity))
        #expect(throws: FITError.notWorkout) {
            try FITWorkoutDecoder.decode(data, id: "r", fallbackName: "r")
        }
    }
}

@Suite struct RideResumeTests {
    @Test func carriesOnASavedRide() throws {
        var first = RideRecorder(name: "Test", first: moment(0, timer: 0))
        for tick in 1...120 {
            let t = Double(tick) / 4
            first.update(moment(t, timer: t, power: 100))
        }
        // Saved, read back, and the app relaunched 100 s after the ride began.
        let saved = try #require(first.activity)
        let read = try FITActivityDecoder.decode(
            FITActivityEncoder.encode(saved), name: "Test", isDemo: false)
        let resumedAt = moment(100, timer: read.timerSeconds, power: 250)
        var recorder = try #require(RideRecorder(resuming: read, first: resumedAt))
        for tick in 1...80 {
            let t = Double(tick) / 4
            recorder.update(moment(100 + t, timer: read.timerSeconds + t, power: 250))
        }
        let ride = try #require(recorder.activity)
        #expect(ride.start == read.start)
        #expect(ride.timerSeconds == read.timerSeconds + 20)
        #expect(Set(ride.samples.map(\.time)).count == ride.samples.count)
        #expect(ride.samples.count > read.samples.count)
        #expect(ride.samples.allSatisfy { $0.lap == 0 })
        #expect(ride.laps.count == 1)
        #expect(ride.laps[0].start == read.start)
        #expect(ride.laps[0].timerSeconds == ride.timerSeconds)
        // The gap is a pause: the timer stopped, then started again, then stopped.
        #expect(ride.events.map(\.running) == [true, false, true, false])
        // And the result is a file that reads back.
        let again = try FITActivityDecoder.decode(
            FITActivityEncoder.encode(ride), name: "Test", isDemo: false)
        #expect(again.samples.count == ride.samples.count)
    }

    @Test func cannotResumeAnEmptyRide() {
        let empty = RideActivity(
            name: "x", isDemo: false, start: begin, end: begin, timerSeconds: 0, distance: 0,
            samples: [], laps: [], events: [])
        #expect(RideRecorder(resuming: empty, first: moment(1, timer: 0)) == nil)
    }
}

@Suite struct RideMeterTests {
    private func ride(meter: PowerMeter?) throws -> RideActivity {
        var recorder = RideRecorder(name: "Test", first: moment(0, timer: 0, power: 150))
        recorder.powerMeter = meter
        for tick in 1...60 { recorder.update(moment(Double(tick), timer: Double(tick), power: 150)) }
        return try #require(recorder.activity)
    }

    @Test func writesTheMeterIntoTheFileAndReadsItBack() throws {
        let favero = PowerMeter.onBike(manufacturer: 263, product: 0)
        let data = FITActivityEncoder.encode(try ride(meter: favero))
        let decoded = try FITActivityDecoder.decode(data, name: "x", isDemo: false)
        #expect(decoded.powerMeter == favero)
        // The same file read as a Garmin device's: the meter is known there too.
        let garmin = try GarminActivity.cyclingRides(in: data)
        #expect(garmin.first?.meter == favero)
    }

    @Test func leavesOutWhatItDoesNotKnow() throws {
        let data = FITActivityEncoder.encode(try ride(meter: nil))
        #expect(try FITActivityDecoder.decode(data, name: "x", isDemo: false).powerMeter == nil)
        let messages = try FITWorkoutDecoder.readMessages([UInt8](data))
        #expect(!messages.contains { $0.number == 23 })
    }

    @Test func aResumedRideKeepsItsMeter() throws {
        let favero = PowerMeter.onBike(manufacturer: 263, product: 0)
        let saved = try ride(meter: favero)
        let resumed = try #require(RideRecorder(resuming: saved, first: moment(70, timer: 61)))
        #expect(resumed.activity?.powerMeter == favero)
    }

    @Test func namesTheMakerFromABluetoothName() {
        #expect(PowerMeter.bluetooth(manufacturerName: "Favero Electronics Srl")
            == .onBike(manufacturer: 263, product: 0))
        #expect(PowerMeter.bluetooth(manufacturerName: "Nobody") == nil)
    }
}

@Suite struct RideBalanceTests {
    @Test func balanceSurvivesTheFile() throws {
        var recorder = RideRecorder(
            name: "Balance",
            first: RideRecorder.Moment(
                time: begin, timerSeconds: 0, isRunning: true, step: 0, power: 200, cadence: 90,
                heartRate: nil, speed: 0, distance: 0, rightBalance: 44.2))
        for second in 1...5 {
            recorder.update(RideRecorder.Moment(
                time: begin.addingTimeInterval(Double(second)), timerSeconds: Double(second),
                isRunning: true, step: 0, power: 200, cadence: 90, heartRate: nil, speed: 0,
                distance: 0, rightBalance: second == 3 ? nil : 44.2))
        }
        let ride = try #require(recorder.activity)
        let data = FITActivityEncoder.encode(ride)
        let messages = try FITWorkoutDecoder.readMessages([UInt8](data))
        let records = messages.filter { $0.number == 20 }
        #expect(records.first?.uint(30).map(Int.init) == 0x80 | 44)  // right pedal, 44 %
        #expect(records[3].uint(30).map(Int.init) == nil)  // no reading, no field

        let back = try FITActivityDecoder.decode(data, name: "Balance", isDemo: false)
        #expect(back.samples.map(\.rightBalance) == [44, 44, 44, nil, 44, 44])
    }

    @Test func aValueWithoutTheRightFlagIsTheLeftPedals() {
        #expect(FITActivityEncoder.balanceByte(56) == 0x80 | 56)
    }
}
