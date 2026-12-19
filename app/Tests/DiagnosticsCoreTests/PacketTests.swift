import Foundation
import Testing
import VeloCore
@testable import DiagnosticsCore

@Suite struct PacketTests {
    @Test func readsAFlux2Packet() throws {
        // Flags 0x0044: speed, cadence and power.
        let packet = try #require(BikeDataPacket(Data([0x44, 0x00, 0xF0, 0x0A, 0xB0, 0x00, 0x78, 0x00])))
        #expect(packet.speed == 28)
        #expect(packet.cadence == 88)
        #expect(packet.power == 120)
        #expect(packet.heartRate == nil)
        #expect(!packet.isTruncated && packet.extraBytes == 0)
        #expect(packet.text == "speed 28 km/h, cadence 88 rpm, power 120 W")
    }

    @Test func walksEveryFieldInOrder() throws {
        // Every optional field, and no speed since bit 0 is set.
        var bytes: [UInt8] = [0xFF, 0x1F]
        bytes += [0x10, 0x0E, 0xB4, 0x00, 0xA0, 0x00, 0x01, 0x00, 0x01, 0xFE, 0xFF, 0xF6, 0xFF]
        bytes += [0x64, 0x00, 0x0A, 0x00, 0x58, 0x02, 0x0A, 0x96, 0x55, 0x3C, 0x00, 0x1E, 0x00]
        let packet = try #require(BikeDataPacket(Data(bytes)))
        #expect(packet.fields.map(\.name) == [
            "Average speed", "Cadence", "Average cadence", "Distance", "Resistance level", "Power",
            "Average power", "Energy", "Energy per hour", "Energy per minute", "Heart rate",
            "Metabolic equivalent", "Elapsed time", "Remaining time",
        ])
        #expect(packet.fields[0].value == 36)
        #expect(packet.fields[3].value == 65537)
        #expect(packet.fields[4].value == -2)
        #expect(packet.power == -10)
        #expect(packet.heartRate == 150)
        #expect(packet.fields.last?.value == 30)
        #expect(packet.extraBytes == 0)
    }

    @Test func noticesPacketsOfTheWrongLength() throws {
        let short = try #require(BikeDataPacket(Data([0x44, 0x00, 0, 0, 0xB0])))
        #expect(short.isTruncated)
        #expect(short.cadence == nil && short.power == nil)
        let long = try #require(BikeDataPacket(Data([0x00, 0x00, 0, 0, 1, 2])))
        #expect(long.extraBytes == 2)
        #expect(BikeDataPacket(Data([0x44])) == nil)
    }

    @Test func buildsCommands() {
        #expect(ControlCommand.requestControl.data == Data([0x00]))
        #expect(ControlCommand.stop.data == Data([0x08, 0x01]))
        #expect(ControlCommand.resistance(12.5).data == Data([0x04, 125]))
        #expect(ControlCommand.resistance(99).data == Data([0x04, 255]))
        #expect(ControlCommand.mode(.erg(watts: 180)).data == Data([0x05, 180, 0]))
        #expect(FTMSText.command(ControlCommand.pause.data) == "pause")
        #expect(FTMSText.command(ControlCommand.resistance(12.5).data) == "resistance level 12.5")
    }

    @Test func readsHexadecimal() {
        #expect(Hex.data("05 64 00") == Data([0x05, 0x64, 0x00]))
        #expect(Hex.data("0x05, 0x64,0x00") == Data([0x05, 0x64, 0x00]))
        #expect(Hex.data("056400") == Data([0x05, 0x64, 0x00]))
        #expect(Hex.data("7") == Data([0x07]))
        for text in ["", "  ", "056", "0x", "zz", "05 6g"] { #expect(Hex.data(text) == nil) }
    }
}

@Suite struct MeasurementTests {
    private func samples(_ power: (TimeInterval) -> Double) -> [Sample] {
        stride(from: 0.0, through: 40, by: 0.5).map { Sample(time: 100 + $0, power: power($0), cadence: 90) }
    }

    @Test func measuresACleanStep() throws {
        let step = try #require(StepResponse(
            samples: samples { $0 < 6 ? 100 : 202 }, target: 200, start: 100))
        let settled = try #require(step.settledAfter)
        // The 3 s mean follows the power.
        #expect(settled >= 6 && settled <= 9.5)
        #expect(abs(step.average - 202) < 0.01)
        #expect(step.drops == 0)
    }

    @Test func countsDropsAfterSettling() throws {
        let step = try #require(StepResponse(
            samples: samples { [20, 20.5, 30].contains($0) ? 120 : 200 }, target: 200, start: 100))
        #expect(step.settledAfter == 0)
        #expect(step.drops == 2)
    }

    @Test func saysWhenATargetIsNeverReached() throws {
        let step = try #require(StepResponse(samples: samples { _ in 150 }, target: 200, start: 100))
        #expect(step.settledAfter == nil)
        #expect(step.average == 150)
        #expect(StepResponse(samples: [], target: 200, start: 0) == nil)
    }

    @Test func findsGapsIncludingTheOnesAtTheEnds() {
        var packets = PacketStatistics()
        #expect(packets.longestGap(from: 0, to: 9) == 9)
        for time in [1.0, 2, 4, 5] { packets.add(at: time) }
        #expect(packets.rate == 0.75)
        #expect(packets.longestGap(from: 0, to: 5.5) == 2)
        #expect(packets.longestGap(from: 0, to: 12) == 7)
    }
}
