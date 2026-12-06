import Foundation
import Testing
@testable import VeloCore

private let now = Date(timeIntervalSince1970: 1_800_000_000)

private func efforts(
    daysAgo: Double = 1, seconds: Int = 1500, power: (Int) -> Int?
) throws -> RideEfforts {
    try #require(RideEfforts(
        source: .garmin, meter: .trainer, start: now.addingTimeInterval(-daysAgo * 86400),
        timerSeconds: Double(seconds), distance: 20_000,
        points: (0..<seconds).map { ($0, power($0)) }))
}

/// A ride whose best efforts lie exactly on a curve.
private func onCurve(criticalPower: Double, reserve: Double) throws -> RideEfforts {
    var ride = try efforts { _ in 100 }
    for duration in RideEfforts.durations {
        ride.best[duration] = Int((criticalPower + reserve / Double(duration)).rounded())
    }
    return ride
}

private func long(hours: Double, normalized: Int) throws -> RideEfforts {
    var ride = try efforts(daysAgo: 2) { _ in 100 }
    ride.timerSeconds = hours * 3600
    ride.normalizedPower = normalized
    ride.best = [:]
    return ride
}

@Suite struct RideEffortsTests {
    @Test func findsTheBestStretch() throws {
        let ride = try efforts { (600..<780).contains($0) ? 300 : 100 }
        #expect(ride.best[180] == 300)
        #expect(ride.best[300] == 220)
    }

    @Test func aPauseEndsAnEffortButAShortGapDoesNot() throws {
        func ride(gap: Int) throws -> RideEfforts {
            try #require(RideEfforts(
                source: .garmin, meter: .trainer, start: now, timerSeconds: 200, distance: 0,
                points: (0..<200).map { ($0 < 100 ? $0 : $0 + gap, 200) }))
        }
        #expect(try ride(gap: 2).best[180] == 200)
        #expect(try ride(gap: 30).best[180] == nil)
    }

    @Test func missingPowerEndsAnEffort() throws {
        #expect(try efforts(seconds: 300) { $0 == 150 ? nil : 200 }.best[180] == nil)
        #expect(RideEfforts(
            source: .garmin, meter: .trainer, start: now, timerSeconds: 1, distance: 0, points: [(0, nil)]) == nil)
    }
}

@Suite struct PowerEstimateTests {
    @Test func recoversTheCurve() throws {
        let estimate = PowerEstimate(
            rides: [try onCurve(criticalPower: 220, reserve: 18_000)], now: now)
        guard case .curve(let curve) = estimate.outcome else {
            Issue.record("no curve")
            return
        }
        #expect(abs(curve.criticalPower - 220) < 0.5)
        #expect(abs(curve.reserve - 18_000) < 200)
        #expect(curve.ftp == 211)
        #expect(!estimate.likelyTooLow)
    }

    @Test func oldRidesDoNotCount() throws {
        let old = try efforts(daysAgo: 91) { _ in 400 }
        #expect(PowerEstimate(rides: [old], now: now).outcome == .notEnoughEfforts)
    }

    @Test func needsALongEnoughEffort() throws {
        let short = try efforts(seconds: 600) { _ in 200 }
        #expect(PowerEstimate(rides: [short], now: now).outcome == .notEnoughEfforts)
    }

    @Test func evenPowerIsNoCurve() throws {
        let even = try efforts { _ in 200 }
        #expect(PowerEstimate(rides: [even], now: now).outcome == .noFit)
    }

    @Test func aHardLongRideCastsDoubt() throws {
        let curve = try onCurve(criticalPower: 202, reserve: 15_800)
        let hard = PowerEstimate(rides: [curve, try long(hours: 4, normalized: 182)], now: now)
        #expect(hard.likelyTooLow)
        #expect(hard.longRides.map(\.normalizedPower) == [182])
        // An hour or so can be ridden close to FTP.
        let hour = PowerEstimate(rides: [curve, try long(hours: 1.2, normalized: 182)], now: now)
        #expect(!hour.likelyTooLow)
    }
}

private let favero = PowerMeter.onBike(manufacturer: 263, product: 22)

@Suite struct PowerCorrectionsTests {
    @Test func bringsMetersToTheReference() throws {
        var corrections = PowerCorrections()
        corrections.setPercent(-3, for: favero)
        var ride = try efforts { _ in 200 }
        ride.meter = favero
        #expect(corrections.corrected(ride).best[180] == 194)
        #expect(corrections.corrected(ride).normalizedPower == 194)
        let estimate = PowerEstimate(rides: [ride], now: now, corrections: corrections)
        #expect(estimate.efforts.first?.watts == 194)
    }

    @Test func anotherReferenceKeepsHowMetersRelate() {
        var corrections = PowerCorrections()
        corrections.setPercent(-3, for: favero)
        corrections.setReference(favero)
        #expect(corrections.percent(favero) == 0)
        #expect(abs(corrections.percent(.trainer) - 3.09) < 0.01)
        corrections.setPercent(5, for: .trainer)
        #expect(abs(corrections.percent(.trainer) - 5) < 0.001)
        corrections.setReference(.trainer)
        #expect(abs(corrections.percent(favero) + 4.76) < 0.01)
    }

    @Test func limitsCorrectionsAndLeavesUnknownMetersAlone() {
        var corrections = PowerCorrections()
        corrections.setPercent(50, for: favero)
        #expect(abs(corrections.percent(favero) - 20) < 0.001)
        corrections.setPercent(5, for: .unknown)
        corrections.setReference(.unknown)
        #expect(corrections.scale(.unknown) == 1)
        #expect(corrections.reference == .trainer)
    }

    @Test func measuredCorrectionsApplyUntilAnotherIsEntered() {
        let measured = [MeterDifference(meter: favero, rides: 1, seconds: 600, percent: 5)]
        var corrections = PowerCorrections()
        #expect(abs(corrections.filled(with: measured).percent(favero) + 4.76) < 0.01)
        #expect(!corrections.hasEntries)
        corrections.setPercent(0, for: favero, measured: measured)
        #expect(corrections.filled(with: measured).percent(favero) == 0)
        corrections.clearEntries()
        #expect(abs(corrections.filled(with: measured).percent(favero) + 4.76) < 0.01)
    }

    @Test func entriesAgainstAMeasuredReferenceHold() {
        let measured = [MeterDifference(meter: favero, rides: 1, seconds: 600, percent: 5)]
        var corrections = PowerCorrections()
        corrections.setReference(favero)
        #expect(abs(corrections.filled(with: measured).percent(.trainer) - 5) < 0.001)
        corrections.setPercent(2, for: .trainer, measured: measured)
        #expect(abs(corrections.filled(with: measured).percent(.trainer) - 2) < 0.001)
    }

    @Test func choosesTheMeterBehindARide() {
        #expect(PowerMeter.from(powerMeters: [favero], hasTrainer: true) == favero)
        #expect(PowerMeter.from(powerMeters: [], hasTrainer: true) == .trainer)
        #expect(PowerMeter.from(powerMeters: [], hasTrainer: false) == .unknown)
        let quarq = PowerMeter.onBike(manufacturer: 7, product: 1)
        #expect(PowerMeter.from(powerMeters: [favero, quarq], hasTrainer: false) == .unknown)
        #expect(favero.name == "Favero")
    }
}

@Suite struct PowerConversionTests {
    private let quarq = PowerMeter.onBike(manufacturer: 7, product: 1)
    private let measured = [MeterDifference(meter: favero, rides: 1, seconds: 600, percent: 5.5)]

    @Test func theTrainerAsReferenceChangesNothing() {
        #expect(PowerCorrections().filled(with: measured).conversion == PowerConversion.none)
    }

    @Test func convertsBothWaysWithAMeasuredReference() throws {
        var corrections = PowerCorrections()
        corrections.setReference(favero)
        let conversion = try #require(corrections.filled(with: measured).conversion)
        #expect(conversion.meter == favero)
        #expect(abs(conversion.factor - 1.055) < 0.0001)
        #expect(conversion.trainer(reference: 215) == 204)
        #expect(conversion.reference(trainer: 204) == 215)
        #expect(abs(conversion.trainerPercent + 5.21) < 0.01)
    }

    @Test func anUnrelatedReferenceGivesNone() {
        var corrections = PowerCorrections()
        corrections.setReference(quarq)
        #expect(corrections.filled(with: measured).conversion == nil)
        // Relating another meter to it says nothing about the trainer.
        corrections.setPercent(2, for: .onBike(manufacturer: 69, product: 1), measured: [])
        #expect(corrections.filled(with: measured).conversion == nil)
    }

    @Test func entriesRelateTheReference() throws {
        // Against a meter that has been measured.
        var corrections = PowerCorrections()
        corrections.setReference(quarq)
        corrections.setPercent(2, for: favero, measured: measured)
        #expect(corrections.filled(with: measured).conversion == nil)
        corrections.setPercent(3, for: .trainer, measured: measured)
        let conversion = try #require(corrections.filled(with: measured).conversion)
        #expect(abs(conversion.factor - 1.03) < 0.0001)

        // Entered against the trainer, then made the reference.
        var entered = PowerCorrections()
        entered.setPercent(-4, for: quarq)
        entered.setReference(quarq)
        #expect(abs(try #require(entered.conversion).factor - 1 / 0.96) < 0.0001)
    }

    @Test func anEnteredFTPIsShownInTheReferencesWatts() {
        let entered = EnteredFTP(watts: 215, meter: favero)
        var corrections = PowerCorrections()
        #expect(corrections.filled(with: measured).watts(entered) == 204)
        corrections.setReference(favero)
        #expect(corrections.filled(with: measured).watts(entered) == 215)
        // Nothing relates the Quarq to it.
        corrections.setReference(quarq)
        #expect(corrections.filled(with: measured).ratio(from: favero) == nil)
        #expect(corrections.filled(with: measured).watts(entered) == 215)
    }

    @Test func aRideIsConvertedOnlyForShowing() throws {
        let ride = trainerRide(seconds: 1500)
        let shown = ride.converted(PowerConversion(meter: favero, factor: 1.1))
        #expect(shown.samples[0].power == 165)
        #expect(ride.samples[0].power == 150)
    }
}

/// A ride on the trainer, a sample a second, in steps that change often enough to line up.
private func trainerRide(seconds: Int) -> RideActivity {
    let samples = (0..<seconds).map { second in
        RideSample(
            time: now.addingTimeInterval(Double(second)), power: 150 + (second / 60 % 3) * 50,
            cadence: 90, heartRate: nil, speed: 9, distance: 0, lap: 0)
    }
    return RideActivity(
        name: "Test", isDemo: false, start: now, end: now.addingTimeInterval(Double(seconds)),
        timerSeconds: Double(seconds), distance: 0, samples: samples, laps: [], events: [])
}

@Suite struct PowerComparisonTests {
    /// The meter reads 4 % more, with its clock 5 s ahead.
    private func points(_ ride: RideActivity) -> [(second: Int, power: Int?)] {
        ride.samples.map { (Int($0.time.timeIntervalSince1970) + 5, $0.power * 26 / 25) }
    }

    @Test func findsTheDifferenceAcrossClocks() throws {
        let ride = trainerRide(seconds: 900)
        let comparison = try #require(PowerComparison(
            meter: favero, start: now, points: points(ride), trainer: ride))
        let measured = MeterDifference.measured([comparison], now: now)
        #expect(measured.count == 1)
        #expect(abs((measured.first?.percent ?? 0) - 4) < 0.01)
        #expect(abs((measured.first?.correction ?? 0) + 3.85) < 0.01)
    }

    @Test func needsFiveMinutesTogether() {
        let ride = trainerRide(seconds: 250)
        #expect(PowerComparison(meter: favero, start: now, points: points(ride), trainer: ride) == nil)
    }
}

/// An activity file with one session of the given sport and distance, and a record a second.
private func activity(sport: UInt8, metres: Int) -> Data {
    var writer = FITWriter()
    let start = FITWriter.timestamp(Date())
    writer.write(message: 0, local: 0, [.enumeration(0, 4)])
    writer.write(message: 23, local: 3, [
        .uint8(1, 11), .uint16(2, 263), .uint16(4, 22), .enumeration(25, 1),
    ])
    for second in 0..<1300 {
        writer.write(message: 20, local: 1, [.uint32(253, start + second), .uint16(7, 210)])
    }
    writer.write(message: 18, local: 2, [
        .uint32(253, start + 1300), .uint32(2, start), .enumeration(5, sport),
        .uint32(8, 1_300_000), .uint32(9, metres * 100),
    ])
    return writer.data
}

@Suite struct PowerHistoryTests {
    @Test func importsLongCyclingRidesOnce() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try activity(sport: 2, metres: 20_000).write(to: folder.appending(path: "a.fit"))
        try activity(sport: 2, metres: 8_000).write(to: folder.appending(path: "b.fit"))
        try activity(sport: 1, metres: 20_000).write(to: folder.appending(path: "c.fit"))
        try Data("junk".utf8).write(to: folder.appending(path: "d.fit"))

        var history = PowerHistory()
        let first = try history.importActivities(from: folder, device: "Edge", now: Date())
        #expect(first == PowerHistory.Report(added: 1, short: 1, failed: 1))
        #expect(history.rides.first?.best[1200] == 210)
        #expect(history.rides.first?.meter == favero)
        let again = try history.importActivities(from: folder, device: "Edge", now: Date())
        #expect(again == PowerHistory.Report(added: 0, short: 0, failed: 1))
    }
}

@Suite struct RecorderImportTests {
    private func recording(
        minutes: Int, meter: PowerMeter?, begin: Date, power: Int = 200
    ) throws -> Data {
        func moment(_ t: Double) -> RideRecorder.Moment {
            RideRecorder.Moment(
                time: begin.addingTimeInterval(t), timerSeconds: t, isRunning: true, step: 0,
                power: power, cadence: 90, heartRate: nil, speed: 0, distance: 0)
        }
        var recorder = RideRecorder(name: "Power Ride", first: moment(0))
        recorder.powerMeter = meter
        for second in 1...(minutes * 60) { recorder.update(moment(Double(second))) }
        return FITActivityEncoder.encode(try #require(recorder.activity))
    }

    @Test func importsLongRecordingsOnceWithTheirMeter() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let now = Date()
        let favero = PowerMeter.onBike(manufacturer: 263, product: 0)
        let long = folder.appending(path: "long.fit")
        try recording(minutes: 30, meter: favero, begin: now.addingTimeInterval(-7200)).write(to: long)
        let short = folder.appending(path: "short.fit")
        try recording(minutes: 10, meter: favero, begin: now.addingTimeInterval(-3000)).write(to: short)
        let old = folder.appending(path: "old.fit")
        try recording(minutes: 30, meter: favero, begin: now.addingTimeInterval(-100 * 86400))
            .write(to: old)
        let junk = folder.appending(path: "junk.fit")
        try Data("junk".utf8).write(to: junk)

        var history = PowerHistory()
        let files = [long, short, old, junk]
        let first = history.importRecorderFiles(files, now: now)
        #expect(first == PowerHistory.Report(added: 1, short: 1, old: 1, failed: 1))
        #expect(history.rides.first?.meter == favero)
        #expect(history.rides.first?.source == .recorder)
        #expect(history.rides.first?.best[1200] == 200)
        let again = history.importRecorderFiles(files, now: now)
        #expect(again == PowerHistory.Report(added: 0, short: 0, old: 0, failed: 1))
    }

    @Test func comparesTheMeterWithTheTrainerRideOfTheSameTime() throws {
        let now = Date()
        let begin = now.addingTimeInterval(-7200)
        let favero = PowerMeter.onBike(manufacturer: 263, product: 0)
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).fit")
        defer { try? FileManager.default.removeItem(at: file) }
        try recording(minutes: 30, meter: favero, begin: begin, power: 186).write(to: file)

        // The trainer read 200 W over the same half hour.
        let samples = (0...1800).map {
            RideSample(
                time: Date(timeIntervalSince1970: begin.timeIntervalSince1970.rounded(.down)
                    + Double($0)),
                power: 200 + ($0 % 2 == 0 ? 10 : -10), cadence: 90, heartRate: nil, speed: 0,
                distance: 0, lap: 0)
        }
        let trainer = RideActivity(
            name: "t", isDemo: false, start: begin, end: begin.addingTimeInterval(1800),
            timerSeconds: 1800, distance: 0, samples: samples, laps: [], events: [])
        var history = PowerHistory()
        _ = history.importRecorderFiles([file], now: now, trainerRides: [trainer])
        let measured = MeterDifference.measured(history.comparisons, now: now)
        #expect(measured.first?.meter == favero)
        let percent = try #require(measured.first?.percent)
        #expect(abs(percent - -7) < 0.5)
    }
}
