import Foundation
import VeloCore

/// The standard Bluetooth services and characteristics of a smart trainer, by 16-bit UUID.
public enum GATT {
    public static let fitnessMachine = "1826"
    public static let cyclingPower = "1818"
    public static let deviceInformation = "180A"

    public static let feature = "2ACC"
    public static let bikeData = "2AD2"
    public static let trainingStatus = "2AD3"
    public static let resistanceRange = "2AD6"
    public static let powerRange = "2AD8"
    public static let controlPoint = "2AD9"
    public static let machineStatus = "2ADA"
    public static let cyclingPowerMeasurement = "2A63"

    private static let names = [
        fitnessMachine: "Fitness Machine", cyclingPower: "Cycling Power",
        deviceInformation: "Device Information", "180F": "Battery", "180D": "Heart Rate",
        "1816": "Cycling Speed and Cadence", "1800": "Generic Access", "1801": "Generic Attribute",
        feature: "Fitness Machine Feature", bikeData: "Indoor Bike Data",
        trainingStatus: "Training Status", resistanceRange: "Supported Resistance Range",
        powerRange: "Supported Power Range", controlPoint: "Control Point",
        machineStatus: "Fitness Machine Status", cyclingPowerMeasurement: "Cycling Power Measurement",
        "2A65": "Cycling Power Feature", "2A5D": "Sensor Location",
        "2A66": "Cycling Power Control Point", "2A19": "Battery Level",
        "2A29": "Manufacturer", "2A24": "Model Number", "2A25": "Serial Number",
        "2A27": "Hardware Revision", "2A26": "Firmware Revision", "2A28": "Software Revision",
        "2A23": "System ID", "2A50": "PnP ID",
    ]

    /// The standard name, or `nil` for a maker's own service or characteristic.
    public static func name(_ uuid: String) -> String? { names[uuid.uppercased()] }
}

/// Every field of an Indoor Bike Data packet (0x2AD2). `BikeData` in VeloCore reads only the ones
/// a ride needs; here the packet itself is under examination.
public struct BikeDataPacket: Equatable, Sendable {
    public struct Field: Equatable, Sendable {
        public let name: String
        public let value: Double
        public let unit: String
    }

    public private(set) var fields: [Field] = []
    /// The flags promise more bytes than the packet has.
    public private(set) var isTruncated = false
    /// Bytes after the last field the flags promise.
    public private(set) var extraBytes = 0

    public private(set) var speed: Double?
    public private(set) var cadence: Double?
    public private(set) var power: Double?
    public private(set) var heartRate: Double?

    public init?(_ data: Data) {
        let bytes = [UInt8](data)
        guard bytes.count >= 2 else { return nil }
        let flags = Int(bytes[0]) | Int(bytes[1]) << 8
        var offset = 2

        func read(_ name: String, _ size: Int, signed: Bool = false, scale: Double = 1,
                  _ unit: String) -> Double? {
            guard !isTruncated else { return nil }
            guard offset + size <= bytes.count else {
                isTruncated = true
                return nil
            }
            var raw = bytes[offset..<(offset + size)].reversed().reduce(0) { $0 << 8 | Int($1) }
            offset += size
            if signed, raw >= 1 << (size * 8 - 1) { raw -= 1 << (size * 8) }
            let value = Double(raw) * scale
            fields.append(Field(name: name, value: value, unit: unit))
            return value
        }
        func has(_ bit: Int) -> Bool { flags & (1 << bit) != 0 }

        // Bit 0 is inverted: speed is there when it is clear.
        if !has(0) { speed = read("Speed", 2, scale: 0.01, "km/h") }
        if has(1) { _ = read("Average speed", 2, scale: 0.01, "km/h") }
        if has(2) { cadence = read("Cadence", 2, scale: 0.5, "rpm") }
        if has(3) { _ = read("Average cadence", 2, scale: 0.5, "rpm") }
        if has(4) { _ = read("Distance", 3, "m") }
        if has(5) { _ = read("Resistance level", 2, signed: true, "") }
        if has(6) { power = read("Power", 2, signed: true, "W") }
        if has(7) { _ = read("Average power", 2, signed: true, "W") }
        if has(8) {
            _ = read("Energy", 2, "kcal")
            _ = read("Energy per hour", 2, "kcal")
            _ = read("Energy per minute", 1, "kcal")
        }
        if has(9) { heartRate = read("Heart rate", 1, "bpm") }
        if has(10) { _ = read("Metabolic equivalent", 1, scale: 0.1, "") }
        if has(11) { _ = read("Elapsed time", 2, "s") }
        if has(12) { _ = read("Remaining time", 2, "s") }
        extraBytes = isTruncated ? 0 : bytes.count - offset
    }

    public var text: String {
        var parts = fields.map { field in
            let number = field.value.formatted(
                .number.precision(.fractionLength(0...2)).grouping(.never)
                    .locale(Locale(identifier: "en_US")))
            return "\(field.name.lowercased()) \(number)\(field.unit.isEmpty ? "" : " " + field.unit)"
        }
        if isTruncated { parts.append("packet cut short") }
        if extraBytes > 0 { parts.append("\(extraBytes) unexpected bytes") }
        return parts.joined(separator: ", ")
    }
}

/// A command for the Control Point.
public enum ControlCommand: Equatable, Sendable {
    case requestControl, reset, start, stop, pause
    case mode(TrainerMode)
    /// Unitless, in tenths, as one byte: 0 to 25.5.
    case resistance(Double)
    case raw(Data)

    public static let flatRoad = ControlCommand.mode(.simulation(grade: 0))

    public var data: Data {
        switch self {
        case .requestControl: Data([0x00])
        case .reset: Data([0x01])
        case .start: Data([0x07])
        case .stop: Data([0x08, 0x01])
        case .pause: Data([0x08, 0x02])
        case .mode(let mode): mode.command
        case .resistance(let level): Data([0x04, UInt8((min(max(level, 0), 25.5) * 10).rounded())])
        case .raw(let data): data
        }
    }
}

public enum Hex {
    /// Reads bytes such as `05 64 00`, `056400` or `0x05, 0x64, 0x00`; `nil` if it is not that.
    public static func data(_ text: String) -> Data? {
        let parts = text.split { $0.isWhitespace || $0 == "," }
            .map { $0.lowercased().hasPrefix("0x") ? $0.dropFirst(2) : $0 }
        var bytes: [UInt8] = []
        for part in parts {
            // A lone digit is a byte of its own; otherwise digits come in pairs.
            guard !part.isEmpty, part.count == 1 || part.count.isMultiple(of: 2),
                  part.allSatisfy(\.isHexDigit) else { return nil }
            var rest = part
            while !rest.isEmpty {
                guard let byte = UInt8(rest.prefix(2), radix: 16) else { return nil }
                bytes.append(byte)
                rest = rest.dropFirst(2)
            }
        }
        return bytes.isEmpty ? nil : Data(bytes)
    }
}
