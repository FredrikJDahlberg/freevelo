import Foundation
import Testing
@testable import VeloCore

@Suite struct TrainerLogTests {
    private func temporaryLog() -> TrainerLog {
        TrainerLog(file: FileManager.default.temporaryDirectory
            .appending(path: "log-\(UUID())/Logs/trainer.log"))
    }

    @Test func appendsTimedLines() throws {
        let log = temporaryLog()
        defer { try? FileManager.default.removeItem(at: log.file.deletingLastPathComponent()) }
        log.write("first", at: Date(timeIntervalSince1970: 0))
        log.write("second")
        let lines = try String(contentsOf: log.file, encoding: .utf8).split(separator: "\n")
        #expect(lines.count == 2)
        #expect(lines[0].hasSuffix(" first"))
        #expect(lines[0].contains("1970-01-01T") || lines[0].contains("1969-12-31T"))
        #expect(lines[1].hasSuffix(" second"))
    }

    @Test func setsALargeLogAside() throws {
        let log = temporaryLog()
        defer { try? FileManager.default.removeItem(at: log.file.deletingLastPathComponent()) }
        log.write("small")
        log.rotate()
        #expect(FileManager.default.fileExists(atPath: log.file.path))

        try Data(count: TrainerLog.maximumBytes).write(to: log.file)
        try Data([1]).write(to: log.previousFile)
        log.rotate()
        #expect(!FileManager.default.fileExists(atPath: log.file.path))
        #expect(try Data(contentsOf: log.previousFile).count == TrainerLog.maximumBytes)
    }

    @Test func samplesOnePacketASecondAndEveryNewLayout() {
        var sampler = PacketSampler()
        let packets: [(flags: UInt8, at: TimeInterval)] = [
            (0x40, 0), (0x40, 0.5),
            (0x44, 0.6),  // other fields
            (0x44, 1.5), (0x44, 1.6),
        ]
        let logged = packets.map { sampler.shouldLog(Data([$0.flags, 0, 1, 0]), now: $0.at) }
        #expect(logged == [true, false, true, false, true])
    }

    @Test func putsCommandsAndRepliesIntoWords() {
        #expect(FTMSText.command(TrainerMode.erg(watts: 180).command) == "target power 180 W")
        #expect(FTMSText.command(TrainerMode.simulation(grade: -2.5).command)
            == "road simulation, grade -2.5 %")
        #expect(FTMSText.command(Data([0x00])) == "request control")
        #expect(FTMSText.response(Data([0x80, 0x05, 0x02])) == "set target power: not supported")
        #expect(FTMSText.response(Data([0x80, 0x00, 0x01])) == "request control: success")
        #expect(FTMSText.response(Data([0x01])) == "unknown reply")
        #expect(FTMSText.status(Data([0xFF])) == "control permission lost")
        #expect(FTMSText.hex(Data([0x00, 0xAB])) == "00 ab")
    }

    @Test func describesWhatTheTrainerSupports() {
        // Reports cadence and power; accepts a target power and road simulation.
        let features = Data([0x02, 0x40, 0, 0, 0x08, 0x20, 0, 0])
        #expect(FTMSText.features(features)
            == "reports: cadence, power; can set: target power, road simulation")
        #expect(FTMSText.features(Data([0, 0, 0, 0, 0, 0, 0, 0])) == "reports: none; can set: none")
        #expect(FTMSText.powerRange(Data([0, 0, 0xD0, 0x07, 1, 0]))
            == "0 to 2000 W in steps of 1 W")
        #expect(FTMSText.features(Data([1])) == "features too short")
    }
}

@Suite struct DeviceInformationTextTests {
    @Test func showsTextAndBytes() {
        #expect(FTMSText.deviceInformation("2A26", Data("4.50\0".utf8)) == "firmware revision: 4.50")
        #expect(FTMSText.deviceInformation("2a29", Data("Tacx".utf8)) == "manufacturer: Tacx")
        #expect(FTMSText.deviceInformation("2A50", Data([0x01, 0x0b, 0x00])) == "PnP ID: [01 0b 00]")
        #expect(FTMSText.deviceInformation("2AAA", Data([0xff])) == "2AAA: [ff]")
    }
}
