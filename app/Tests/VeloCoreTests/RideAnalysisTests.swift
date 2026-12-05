import Foundation
import Testing
@testable import VeloCore

private let begin = Date(timeIntervalSince1970: 1_800_000_000)

/// Two laps with a pause between them: 60 s at 100 W, then 40 s at 300 W without heart rate.
private func ride() throws -> RideActivity {
    func moment(
        _ second: Int, timer: Int, running: Bool = true, step: Int = 0, power: Int = 100,
        heartRate: Int? = 140
    ) -> RideRecorder.Moment {
        RideRecorder.Moment(
            time: begin.addingTimeInterval(Double(second)), timerSeconds: Double(timer),
            isRunning: running, step: step, power: power, cadence: 90, heartRate: heartRate,
            speed: 9, distance: Double(timer) * 9)
    }
    var recorder = RideRecorder(name: "Test", first: moment(0, timer: 0))
    for second in 1...59 { recorder.update(moment(second, timer: second)) }
    recorder.update(moment(60, timer: 60, running: false))
    for second in 90...129 {
        recorder.update(moment(second, timer: second - 29, step: 1, power: 300, heartRate: nil))
    }
    return try #require(recorder.activity)
}

@Suite struct FITActivityDecoderTests {
    @Test func readsBackWhatTheEncoderWrites() throws {
        let original = try ride()
        let read = try FITActivityDecoder.decode(
            FITActivityEncoder.encode(original), name: "Test", isDemo: false)
        #expect(read.start == original.start)
        #expect(read.end == original.end)
        #expect(read.timerSeconds == original.timerSeconds)
        #expect(read.distance == original.distance)
        #expect(read.samples == original.samples)
        #expect(read.laps == original.laps)
        #expect(read.events == original.events)
    }

    @Test func refusesAWorkout() {
        let data = FITWorkoutEncoder.encode(BuiltInWorkouts.endurance)
        #expect(throws: FITError.notActivity) {
            try FITActivityDecoder.decode(data, name: "x", isDemo: false)
        }
    }
}

@Suite struct RideAnalysisTests {
    @Test func totalsEachLap() throws {
        let laps = try ride().lapSummaries
        #expect(laps.map(\.number) == [1, 2])
        #expect(laps.map(\.statistics.averagePower) == [100, 300])
        #expect(laps.map(\.statistics.averageHeartRate) == [140, nil])
        #expect(laps.map(\.timerSeconds).reduce(0, +) == 100)
    }

    @Test func countsTheSecondsInEachZone() throws {
        let ride = try ride()
        // At an FTP of 200 W, 100 W is zone 1 and 300 W (150 %) is zone 7.
        let seconds = ride.secondsInZones(PowerProfile(ftp: 200))
        #expect(seconds.reduce(0, +) == ride.samples.count)
        #expect(seconds[6] == 40)
        #expect(seconds[0] == ride.samples.count - 40)
    }

    @Test func scoresAnHourAtFTPAsAHundred() throws {
        var hour = try ride()
        hour.samples = (0..<3600).map { second in
            RideSample(
                time: begin.addingTimeInterval(Double(second)), power: 250, cadence: 90,
                heartRate: nil, speed: 9, distance: 0, lap: 0)
        }
        hour.timerSeconds = 3600
        #expect(hour.load(ftp: 250) == RideLoad(intensity: 1, score: 100))
        hour.samples = Array(hour.samples.prefix(10))
        #expect(hour.load(ftp: 250) == nil)
    }
}
