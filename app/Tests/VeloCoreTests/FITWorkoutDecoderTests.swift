import Foundation
import Testing
@testable import VeloCore

/// Builds small FIT files in memory.
private struct FITBuilder {
    enum Value {
        case u8(UInt8), u16(UInt16), u32(UInt32), text(String)
    }

    var bigEndian = false
    private var body: [UInt8] = []

    init(bigEndian: Bool = false) {
        self.bigEndian = bigEndian
    }

    /// Writes a definition followed by one data message.
    mutating func message(_ number: UInt16, _ fields: [(UInt8, Value)], developer: [UInt8] = []) {
        let flags: UInt8 = developer.isEmpty ? 0x40 : 0x60
        body += [flags, 0, bigEndian ? 1 : 0] + bytes(UInt64(number), 2) + [UInt8(fields.count)]
        var data: [UInt8] = [0]
        for (field, value) in fields {
            let encoded: [UInt8] =
                switch value {
                case .u8(let v): [v]
                case .u16(let v): bytes(UInt64(v), 2)
                case .u32(let v): bytes(UInt64(v), 4)
                case .text(let v): Array(v.utf8) + [0]
                }
            body += [field, UInt8(encoded.count), 0]
            data += encoded
        }
        if !developer.isEmpty {
            body += [1, 0, UInt8(developer.count), 0]
            data += developer
        }
        body += data
    }

    mutating func workout(named name: String, type: UInt8 = 5) {
        message(0, [(0, .u8(type))])
        message(26, [(8, .text(name))])
    }

    mutating func step(
        _ index: UInt16, durationType: UInt8, duration: UInt32, targetType: UInt8 = 2,
        target: UInt32 = 0, low: UInt32 = 0, high: UInt32 = 0, name: String? = nil
    ) {
        var fields: [(UInt8, Value)] = [
            (254, .u16(index)), (1, .u8(durationType)), (2, .u32(duration)),
            (3, .u8(targetType)), (4, .u32(target)), (5, .u32(low)), (6, .u32(high)),
        ]
        if let name { fields.append((0, .text(name))) }
        message(27, fields)
    }

    var data: Data {
        let size = UInt32(body.count)
        var file: [UInt8] = [12, 0x20, 0, 0]
        file += (0..<4).map { UInt8(size >> ($0 * 8) & 0xFF) }
        file += Array(".FIT".utf8) + body
        let crc = FITWorkoutDecoder.crc(file)
        return Data(file + [UInt8(crc & 0xFF), UInt8(crc >> 8)])
    }

    private func bytes(_ value: UInt64, _ count: Int) -> [UInt8] {
        let little = (0..<count).map { UInt8(value >> ($0 * 8) & 0xFF) }
        return bigEndian ? little.reversed() : little
    }
}

private func decode(_ builder: FITBuilder) throws -> Workout {
    try FITWorkoutDecoder.decode(builder.data, id: "test", fallbackName: "Fallback")
}

@Suite struct FITWorkoutDecoderTests {
    @Test(arguments: [false, true])
    func decodesStepsAndTargets(bigEndian: Bool) throws {
        var fit = FITBuilder(bigEndian: bigEndian)
        fit.workout(named: "Intervals")
        fit.step(0, durationType: 0, duration: 600_000, targetType: 4, target: 2, name: "Warm")
        fit.step(1, durationType: 1, duration: 500_000, targetType: 4, low: 1200, high: 1250)
        fit.step(2, durationType: 0, duration: 90_000, targetType: 4, low: 88, high: 94)
        fit.step(3, durationType: 5, duration: 0, targetType: 3, low: 90, high: 100)

        let workout = try decode(fit)

        #expect(workout.name == "Intervals")
        #expect(workout.steps.map(\.duration) == [.time(600), .distance(5000), .time(90), .open])
        #expect(workout.steps.map(\.power)
            == [.zone(2), .watts(200...250), .percentFTP(88...94), nil])
        #expect(workout.steps[0].name == "Warm")
        #expect(workout.steps[3].cadence == 90...100)
    }

    @Test func expandsNestedRepeats() throws {
        var fit = FITBuilder()
        fit.workout(named: "Repeats")
        fit.step(0, durationType: 0, duration: 1000, name: "a")
        fit.step(1, durationType: 0, duration: 1000, name: "b")
        fit.step(2, durationType: 6, duration: 1, target: 3)  // b × 3
        fit.step(3, durationType: 6, duration: 0, target: 2)  // everything so far × 2
        fit.step(4, durationType: 0, duration: 1000, name: "c")

        let names = try decode(fit).steps.map(\.name)

        #expect(names == ["a", "b", "b", "b", "a", "b", "b", "b", "c"])
    }

    @Test func readsOnlyTheFirstOfSeveralVersions() throws {
        // As found on an Edge 1030 Plus: one file, with the workout three times over.
        var fit = FITBuilder()
        fit.workout(named: "First")
        fit.step(0, durationType: 0, duration: 1000, name: "a")
        fit.step(1, durationType: 5, duration: 0, name: "free")
        fit.step(2, durationType: 6, duration: 0, target: 400)  // both × 400
        for name in ["Second", "Third"] {
            fit.message(26, [(8, .text(name))])
            fit.step(0, durationType: 0, duration: 1000, name: "a")
            fit.step(1, durationType: 5, duration: 0, targetType: 4, target: 2, name: "zone")
            fit.step(2, durationType: 6, duration: 0, target: 400)
        }

        // Together they would be too long.
        let workout = try decode(fit)

        #expect(workout.name == "First")
        #expect(workout.steps.count == 800)
        #expect(workout.steps.allSatisfy { $0.power == nil })
        // Saving would drop the other versions.
        #expect(workout.hasUnsupportedFeatures)
    }

    @Test func describesHeartRateTargetsAndUnsupportedDurations() throws {
        var fit = FITBuilder()
        fit.workout(named: "HR")
        fit.step(0, durationType: 2, duration: 220, targetType: 1, low: 230, high: 250)

        let step = try decode(fit).steps[0]

        #expect(step.duration == .open)
        #expect(step.power == nil)
        #expect(step.heartRate == .bpm(130...150))
        #expect(step.note?.contains("not supported") == true)
    }

    @Test func skipsDeveloperFieldsAndUsesFallbackName() throws {
        var fit = FITBuilder()
        fit.message(0, [(0, .u8(5))], developer: [1, 2, 3])
        fit.step(0, durationType: 0, duration: 1000)

        let workout = try decode(fit)

        #expect(workout.name == "Fallback")
        #expect(workout.steps.count == 1)
    }

    @Test func rejectsActivitiesAndBadFiles() {
        var activity = FITBuilder()
        activity.workout(named: "Ride", type: 4)
        #expect(throws: FITError.notWorkout) { try decode(activity) }

        var empty = FITBuilder()
        empty.workout(named: "Empty")
        #expect(throws: FITError.noSteps) { try decode(empty) }

        var valid = FITBuilder()
        valid.workout(named: "x")
        valid.step(0, durationType: 0, duration: 1000)
        var damaged = valid.data
        damaged[20] ^= 0xFF
        #expect(throws: FITError.badChecksum) {
            try FITWorkoutDecoder.decode(damaged, id: "d", fallbackName: "d")
        }
        #expect(throws: FITError.truncated) {
            try FITWorkoutDecoder.decode(valid.data.dropLast(5), id: "t", fallbackName: "t")
        }
        #expect(throws: FITError.notFIT) {
            try FITWorkoutDecoder.decode(Data("hello, world!".utf8), id: "n", fallbackName: "n")
        }
    }

    @Test func rejectsRunawayRepeats() {
        var fit = FITBuilder()
        fit.workout(named: "Huge")
        fit.step(0, durationType: 0, duration: 1000)
        fit.step(1, durationType: 6, duration: 0, target: 4_000_000_000)
        #expect(throws: FITError.self) { try decode(fit) }

        // A repeat that points at itself has nothing to repeat.
        var empty = FITBuilder()
        empty.workout(named: "Empty block")
        empty.step(0, durationType: 0, duration: 1000)
        empty.step(1, durationType: 6, duration: 1, target: 4_000_000_000)
        #expect(throws: FITError.self) { try decode(empty) }
    }

    @Test func checksumMatchesKnownValue() {
        // The standard check value for CRC-16/ARC.
        #expect(FITWorkoutDecoder.crc(Array("123456789".utf8)) == 0xBB3D)
    }
}
