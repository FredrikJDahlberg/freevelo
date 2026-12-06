import Foundation
import Testing
@testable import VeloCore

@Suite struct CyclingPowerTests {
    @Test func parsesPowerBalanceAndCrank() throws {
        // Flags: balance present (left reference) + crank data. 250 W, balance 100 (= 50 %).
        let data = Data([0x23, 0x00, 0xFA, 0x00, 100, 0x0A, 0x00, 0x00, 0x04])
        let measurement = try #require(CyclingPowerMeasurement(data))
        #expect(measurement.power == 250)
        #expect(measurement.rightBalance == 50)
        #expect(measurement.crank == .init(revolutions: 10, time: 1024))
    }

    @Test func skipsFieldsInFlagOrder() throws {
        // Torque (2) and wheel (6) bytes come before the crank data.
        let data = Data([0x34, 0, 0x2C, 0x01, 1, 2, 1, 2, 3, 4, 5, 6, 7, 0, 8, 0])
        let measurement = try #require(CyclingPowerMeasurement(data))
        #expect(measurement.power == 300)
        #expect(measurement.crank == .init(revolutions: 7, time: 8))
    }

    @Test func rejectsShortData() {
        #expect(CyclingPowerMeasurement(Data([0, 0, 1])) == nil)
        #expect(CyclingPowerMeasurement(Data([0x20, 0, 0, 0, 1, 0])) == nil)
    }

    @Test func cadenceFromCrankEvents() {
        var calculator = CadenceCalculator()
        #expect(calculator.update(.init(revolutions: 100, time: 0), at: 0) == 0)
        // One revolution in 2/3 s is 90 rpm.
        #expect(calculator.update(.init(revolutions: 101, time: 683), at: 1) == 90)
        // The same event repeated keeps the cadence, then times out.
        #expect(calculator.update(.init(revolutions: 101, time: 683), at: 2) == 90)
        #expect(calculator.update(.init(revolutions: 101, time: 683), at: 4) == 0)
    }

    @Test func cadenceSurvivesWrapAround() {
        var calculator = CadenceCalculator()
        _ = calculator.update(.init(revolutions: 65535, time: 65000), at: 0)
        // 1 revolution in (1024 + 536 - 65000 + 65536 = ) 1024 ticks: 60 rpm.
        #expect(calculator.update(.init(revolutions: 0, time: 488), at: 1) == 60)
    }
}
