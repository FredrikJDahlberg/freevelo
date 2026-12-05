import Foundation

public enum FITError: Error, LocalizedError, Equatable {
    case notFIT
    case truncated
    case badChecksum
    case notWorkout
    case notActivity
    case noSteps
    case unsupported(String)

    public var errorDescription: String? {
        switch self {
        case .notFIT: "Not a FIT file."
        case .truncated: "The FIT file is incomplete."
        case .badChecksum: "The FIT file is damaged (checksum mismatch)."
        case .notWorkout: "This FIT file is not a workout (it may be a recorded activity)."
        case .notActivity: "This FIT file is not a recorded ride."
        case .noSteps: "The workout has no steps."
        case .unsupported(let what): "Unsupported workout feature: \(what)."
        }
    }
}

/// Reads Garmin FIT workout files. Only the parts of the protocol that workouts need are
/// interpreted; every other message and developer field is skipped.
public enum FITWorkoutDecoder {
    private enum Message {
        static let fileID = 0
        static let workout = 26
        static let workoutStep = 27
    }

    private static let workoutFileType: UInt32 = 5

    public static func decode(_ data: Data, id: String, fallbackName: String) throws -> Workout {
        let messages = try readMessages([UInt8](data))

        if let type = messages.first(where: { $0.number == Message.fileID })?.uint(0),
           type != workoutFileType {
            throw FITError.notWorkout
        }

        // A file may hold several versions of a workout, each a header followed by its steps.
        // An Edge shows the first.
        let headers = messages.indices.filter { messages[$0].number == Message.workout }
        let first = headers.count > 1 ? messages[headers[0]..<headers[1]] : messages[...]

        let records = first
            .filter { $0.number == Message.workoutStep }
            .enumerated()
            .map { position, message in
                // The top bits of message_index are flags.
                (index: message.uint(254).map { Int($0 & 0x0FFF) } ?? position, message: message)
            }
            .sorted { $0.index < $1.index }
        guard !records.isEmpty else { throw FITError.noSteps }

        // Sport 2 is cycling; saving would turn any other sport into it, and drop a description.
        // It would also drop the other versions.
        let header = headers.first.map { messages[$0] }
        var unsupported = headers.count > 1
            || header?.string(17) != nil || header?.uint(4).map { $0 != 2 } == true
        let blocks = try structure(records, unsupported: &unsupported)
        guard !blocks.isEmpty else { throw FITError.noSteps }
        return Workout(
            id: id, name: header?.string(8) ?? fallbackName, blocks: blocks,
            hasUnsupportedFeatures: unsupported)
    }

    // MARK: - Workout steps

    private static func structure(
        _ records: [(index: Int, message: Record)], unsupported: inout Bool
    ) throws -> [WorkoutBlock] {
        // The top level so far: each block's first message index and its expanded length.
        var blocks: [(start: Int, block: WorkoutBlock, length: Int)] = []
        var length = 0
        var number = 0
        let tooLong = FITError.unsupported("more than \(Workout.maximumSteps) steps")

        for (index, message) in records {
            let durationType = message.uint(1) ?? 5

            if durationType == 6 {
                // Repeat: go back to step `duration_value`, `target_value` rounds in total.
                guard let from = message.uint(2),
                      let first = blocks.firstIndex(where: { $0.start == Int(from) }),
                      let rounds = message.uint(4), rounds >= 1
                else { throw FITError.unsupported("malformed repeat block") }
                let inner = blocks[first...]
                let once = inner.reduce(0) { $0 + $1.length }
                let before = length - once
                guard Int(clamping: rounds) <= (Workout.maximumSteps - before) / once
                else { throw tooLong }
                let repeated = (
                    start: Int(from),
                    block: WorkoutBlock.repeating(times: Int(rounds), inner.map(\.block)),
                    length: once * Int(rounds))
                blocks.replaceSubrange(first..., with: [repeated])
                length = before + repeated.length
            } else if (7...13).contains(durationType) || [17, 18, 27].contains(durationType) {
                throw FITError.unsupported("repeat that ends on a condition")
            } else {
                guard length < Workout.maximumSteps else { throw tooLong }
                number += 1
                let step = step(from: message, number: number, unsupported: &unsupported)
                blocks.append((index, .step(step), 1))
                length += 1
            }
        }
        return blocks.map(\.block)
    }

    private static func step(
        from message: Record, number: Int, unsupported: inout Bool
    ) -> WorkoutStep {
        var notes: [String] = []

        let durationType = message.uint(1) ?? 5
        let durationValue = message.uint(2)
        let duration: StepDuration
        switch (durationType, durationValue) {
        case (0, let value?), (28, let value?), (31, let value?):
            duration = .time(Double(value) / 1000)
        case (1, let value?):
            duration = .distance(Double(value) / 100)
        case (5, _):
            duration = .open
        default:
            duration = .open
            notes.append("Original end condition is not supported: press Next to continue.")
            unsupported = true
        }

        var power: PowerTarget?
        var cadence: ClosedRange<Int>?
        var heartRate: HeartRateTarget?
        // Fields: target type, zone, custom low, custom high. Primary first, then secondary.
        for fields in [(3, 4, 5, 6), (19, 20, 21, 22)] {
            guard let type = message.uint(fields.0) else { continue }
            let zone = message.uint(fields.1).flatMap { $0 > 0 ? Int($0) : nil }
            let low = message.uint(fields.2).flatMap { $0 > 0 ? $0 : nil }
            let high = message.uint(fields.3).flatMap { $0 > 0 ? $0 : nil }
            let range = orderedRange(low ?? high, high ?? low)

            switch type {
            case 4, 7, 8, 9, 10:  // power, including averaged variants
                // Averaging is not kept, nor is a second power target.
                if type != 4 || power != nil { unsupported = true }
                guard power == nil else { break }
                if let zone {
                    power = .zone(zone)
                } else if let range {
                    power = powerTarget(range)
                }
            case 3:  // cadence
                if let range {
                    cadence = Int(range.lowerBound)...Int(range.upperBound)
                } else {
                    unsupported = true
                }
            case 1, 13:  // heart rate
                if type != 1 || heartRate != nil { unsupported = true }
                if let zone {
                    heartRate = .zone(zone)
                } else if let range {
                    heartRate = heartRateTarget(range)
                }
            case 2:  // open
                break
            default:
                notes.append("This step has a target type that is not supported.")
                unsupported = true
            }
        }

        if let text = message.string(8) { notes.insert(text, at: 0) }

        let intensity: Intensity =
            switch message.uint(7) {
            case 0: .active
            case 1: .rest
            case 2: .warmup
            case 3: .cooldown
            case 4: .recovery
            case 5: .interval
            default: .other
            }

        return WorkoutStep(
            name: message.string(0) ?? defaultName(intensity, number: number),
            duration: duration, power: power, cadence: cadence, heartRate: heartRate,
            note: notes.isEmpty ? nil : notes.joined(separator: " · "),
            intensity: intensity)
    }

    private static func orderedRange(_ a: UInt32?, _ b: UInt32?) -> ClosedRange<UInt32>? {
        guard let a, let b else { return nil }
        return min(a, b)...max(a, b)
    }

    /// Custom power values up to 1000 are percent of FTP; larger ones are watts + 1000.
    private static func powerTarget(_ range: ClosedRange<UInt32>) -> PowerTarget {
        if range.upperBound <= 1000 {
            return .percentFTP(Double(range.lowerBound)...Double(range.upperBound))
        }
        let low = max(Double(range.lowerBound) - 1000, 0)
        return .watts(low...(Double(range.upperBound) - 1000))
    }

    /// Custom heart rate values up to 100 are percent of maximum; larger ones are bpm + 100.
    private static func heartRateTarget(_ range: ClosedRange<UInt32>) -> HeartRateTarget {
        if range.upperBound <= 100 {
            return .percentMax(Int(range.lowerBound)...Int(range.upperBound))
        }
        let low = range.lowerBound > 100 ? Int(range.lowerBound) - 100 : 0
        return .bpm(low...(Int(range.upperBound) - 100))
    }

    private static func defaultName(_ intensity: Intensity, number: Int) -> String {
        switch intensity {
        case .warmup: "Warm up"
        case .cooldown: "Cool down"
        case .rest: "Rest"
        case .recovery: "Recover"
        case .interval: "Interval"
        case .active, .other: "Step \(number)"
        }
    }

    // MARK: - FIT container

    private struct Definition {
        var number: Int
        var bigEndian: Bool
        var fields: [(number: Int, size: Int)]
        var developerBytes: Int
    }

    struct Record {
        var number: Int
        var bigEndian: Bool
        var fields: [Int: [UInt8]]

        /// The value of a 1, 2 or 4 byte field, or `nil` if absent or marked invalid (all ones).
        func uint(_ field: Int) -> UInt32? {
            guard let bytes = fields[field], [1, 2, 4].contains(bytes.count),
                  !bytes.allSatisfy({ $0 == 0xFF })
            else { return nil }
            let ordered = bigEndian ? bytes : bytes.reversed()
            return ordered.reduce(0) { $0 << 8 | UInt32($1) }
        }

        func string(_ field: Int) -> String? {
            guard let bytes = fields[field] else { return nil }
            let text = String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : text
        }
    }

    static func readMessages(_ bytes: [UInt8]) throws -> [Record] {
        guard bytes.count >= 12 else { throw FITError.notFIT }
        let headerSize = Int(bytes[0])
        guard headerSize == 12 || headerSize == 14, bytes.count >= headerSize,
              Array(bytes[8..<12]) == Array(".FIT".utf8)
        else { throw FITError.notFIT }

        let dataSize = bytes[4..<8].reversed().reduce(0) { $0 << 8 | Int($1) }
        let end = headerSize + dataSize
        guard bytes.count >= end + 2 else { throw FITError.truncated }
        // Running the CRC over the data and its stored CRC gives zero.
        guard crc(bytes[0..<(end + 2)]) == 0 else { throw FITError.badChecksum }

        var offset = headerSize
        func take(_ count: Int) throws -> [UInt8] {
            guard offset + count <= end else { throw FITError.truncated }
            defer { offset += count }
            return Array(bytes[offset..<(offset + count)])
        }

        var definitions: [Int: Definition] = [:]
        var records: [Record] = []
        // The latest full timestamp, which a compressed header counts on from.
        var timestamp: UInt32 = 0
        while offset < end {
            let header = try take(1)[0]
            let compressed = header & 0x80 != 0
            let local = compressed ? Int(header >> 5 & 0x03) : Int(header & 0x0F)

            if !compressed && header & 0x40 != 0 {
                let fixed = try take(5)
                let bigEndian = fixed[1] == 1
                let number = bigEndian
                    ? Int(fixed[2]) << 8 | Int(fixed[3])
                    : Int(fixed[3]) << 8 | Int(fixed[2])
                var fields: [(Int, Int)] = []
                for _ in 0..<Int(fixed[4]) {
                    let field = try take(3)
                    fields.append((Int(field[0]), Int(field[1])))
                }
                var developerBytes = 0
                if header & 0x20 != 0 {
                    for _ in 0..<Int(try take(1)[0]) {
                        developerBytes += Int(try take(3)[1])
                    }
                }
                definitions[local] = Definition(
                    number: number, bigEndian: bigEndian,
                    fields: fields, developerBytes: developerBytes)
            } else {
                guard let definition = definitions[local] else { throw FITError.truncated }
                var values: [Int: [UInt8]] = [:]
                for field in definition.fields {
                    values[field.number] = try take(field.size)
                }
                _ = try take(definition.developerBytes)
                var record = Record(
                    number: definition.number, bigEndian: definition.bigEndian, fields: values)
                if compressed {
                    // The header holds the low five bits of the time.
                    timestamp &+= (UInt32(header & 0x1F) &- timestamp) & 0x1F
                    let bytes = (0..<4).map { UInt8(truncatingIfNeeded: timestamp >> ($0 * 8)) }
                    record.fields[253] = definition.bigEndian ? bytes.reversed() : bytes
                } else if let full = record.uint(253) {
                    timestamp = full
                }
                records.append(record)
            }
        }
        return records
    }

    /// CRC-16/ARC, as used by FIT.
    static func crc(_ bytes: some Sequence<UInt8>) -> UInt16 {
        bytes.reduce(0) { crc, byte in
            crc >> 8 ^ crcTable[Int(UInt8(truncatingIfNeeded: crc) ^ byte)]
        }
    }

    /// The checksum of each byte value, so that long activity files are not slow to check.
    private static let crcTable: [UInt16] = (0..<256).map { byte in
        (0..<8).reduce(UInt16(byte)) { value, _ in
            value & 1 != 0 ? value >> 1 ^ 0xA001 : value >> 1
        }
    }
}
