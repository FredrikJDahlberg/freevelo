import Foundation

/// Builds a FIT file from messages, writing a definition whenever a message's layout changes.
struct FITWriter {
    struct Field {
        var number: UInt8
        var type: UInt8
        var bytes: [UInt8]

        static func enumeration(_ number: UInt8, _ value: UInt8) -> Field {
            Field(number: number, type: 0x00, bytes: [value])
        }

        /// `nil` is written as the type's invalid value.
        static func uint8(_ number: UInt8, _ value: Int?) -> Field {
            Field(number: number, type: 0x02, bytes: little(value, 1))
        }

        static func uint16(_ number: UInt8, _ value: Int?) -> Field {
            Field(number: number, type: 0x84, bytes: little(value, 2))
        }

        static func uint32(_ number: UInt8, _ value: Int?) -> Field {
            Field(number: number, type: 0x86, bytes: little(value, 4))
        }

        /// An unsigned value for which zero, not all ones, means invalid.
        static func uint32z(_ number: UInt8, _ value: Int) -> Field {
            Field(number: number, type: 0x8C, bytes: little(value, 4))
        }

        /// A null-terminated string padded to `size` bytes.
        static func string(_ number: UInt8, _ value: [UInt8], size: Int) -> Field {
            Field(
                number: number, type: 0x07,
                bytes: value + Array(repeating: 0, count: size - value.count))
        }

        /// Little-endian bytes. Values that do not fit are limited to the largest valid one.
        private static func little(_ value: Int?, _ count: Int) -> [UInt8] {
            let invalid = UInt64(1) << (count * 8) - 1
            let stored = value.map { min(UInt64(max($0, 0)), invalid - 1) } ?? invalid
            return FITWriter.little(stored, count)
        }
    }

    /// FIT time counts from 1989-12-31 00:00 UTC.
    static func timestamp(_ date: Date) -> Int {
        max(Int(date.timeIntervalSince1970.rounded(.down)) - 631_065_600, 0)
    }

    static func date(_ timestamp: Int) -> Date {
        Date(timeIntervalSince1970: Double(timestamp + 631_065_600))
    }

    private var body: [UInt8] = []
    private var definitions: [UInt8: [UInt8]] = [:]

    mutating func write(message: Int, local: UInt8, _ fields: [Field]) {
        var definition: [UInt8] =
            [0, 0] + Self.little(UInt64(message), 2) + [UInt8(fields.count)]
        for field in fields {
            definition += [field.number, UInt8(field.bytes.count), field.type]
        }
        if definitions[local] != definition {
            definitions[local] = definition
            body += [0x40 | local] + definition
        }
        body.append(local)
        body += fields.flatMap(\.bytes)
    }

    /// The complete file, with header and checksum.
    var data: Data {
        var header: [UInt8] = [14, 0x10] + Self.little(2100, 2) + Self.little(UInt64(body.count), 4)
        header += Array(".FIT".utf8)
        header += Self.little(UInt64(FITWorkoutDecoder.crc(header)), 2)
        let content = header + body
        return Data(content + Self.little(UInt64(FITWorkoutDecoder.crc(content)), 2))
    }

    private static func little(_ value: UInt64, _ count: Int) -> [UInt8] {
        (0..<count).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }
    }
}
