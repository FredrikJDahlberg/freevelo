import Foundation

/// A text file of what passes between the app and a trainer, for finding out afterwards why a
/// ride did not go as expected.
public struct TrainerLog: Sendable {
    /// A log this large is set aside at the next start, replacing the one set aside before.
    public static let maximumBytes = 5_000_000

    public let file: URL

    public init(file: URL) {
        self.file = file
    }

    /// `~/Library/Logs/FreeVelo/trainer.log` on the Mac; `Logs/trainer.log` in the iPad app's
    /// Documents folder, which the Files app shows.
    public static var standard: TrainerLog {
#if os(macOS)
        TrainerLog(file: URL.libraryDirectory.appending(path: "Logs/FreeVelo/trainer.log"))
#else
        TrainerLog(file: URL.documentsDirectory.appending(path: "Logs/trainer.log"))
#endif
    }

    public var previousFile: URL {
        file.deletingPathExtension().appendingPathExtension("previous.log")
    }

    /// Makes room if the log has grown large. Call once, when the app starts.
    public func rotate() {
        let files = FileManager.default
        let size = (try? files.attributesOfItem(atPath: file.path))?[.size] as? Int ?? 0
        guard size >= Self.maximumBytes else { return }
        try? files.removeItem(at: previousFile)
        try? files.moveItem(at: file, to: previousFile)
    }

    /// Adds a line with the time. A failure is ignored: logging must not disturb a ride.
    public func write(_ line: String, at time: Date = Date()) {
        let stamp = time.formatted(Date.ISO8601FormatStyle(
            includingFractionalSeconds: true, timeZone: .current))
        let data = Data("\(stamp) \(line)\n".utf8)
        let files = FileManager.default
        if !files.fileExists(atPath: file.path) {
            try? files.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            files.createFile(atPath: file.path, contents: nil)
        }
        guard let handle = try? FileHandle(forWritingTo: file) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: data)
    }
}

/// Picks which of a stream of data packets to log: the first, any with a new layout, and
/// otherwise one a second.
public struct PacketSampler: Sendable {
    public static let interval: TimeInterval = 1

    private var latest: (layout: [UInt8], at: TimeInterval)?

    public init() {}

    /// `now` is any monotonic time in seconds. The layout is the packet's two flag bytes.
    public mutating func shouldLog(_ data: Data, now: TimeInterval) -> Bool {
        let layout = Array(data.prefix(2))
        if let latest, latest.layout == layout, now - latest.at < Self.interval { return false }
        latest = (layout, now)
        return true
    }
}

/// FTMS values in words, for the log.
public enum FTMSText {
    /// A characteristic of the Device Information service (`180A`), by its 16-bit UUID. Text ones
    /// are shown as text, the rest as bytes.
    public static func deviceInformation(_ uuid: String, _ data: Data) -> String {
        let names = [
            "2A29": "manufacturer", "2A24": "model number", "2A25": "serial number",
            "2A27": "hardware revision", "2A26": "firmware revision",
            "2A28": "software revision", "2A23": "system ID", "2A50": "PnP ID",
        ]
        let name = names[uuid.uppercased()] ?? uuid
        let text = ["2A29", "2A24", "2A25", "2A27", "2A26", "2A28"].contains(uuid.uppercased())
        if text, let string = String(data: data, encoding: .utf8) {
            let clean = string.trimmingCharacters(in: CharacterSet(charactersIn: "\0 "))
            return "\(name): \(clean)"
        }
        return "\(name): [\(hex(data))]"
    }

    public static func hex(_ data: Data) -> String {
        data.map { String(format: "%02x", $0) }.joined(separator: " ")
    }

    /// A Control Point command.
    public static func command(_ data: Data) -> String {
        let bytes = [UInt8](data)
        switch bytes.first {
        case 0x05 where bytes.count >= 3: return "target power \(signed(bytes, at: 1)) W"
        case 0x11 where bytes.count >= 7:
            let grade = Double(signed(bytes, at: 3)) / 100
            return "road simulation, grade \(grade) %"
        case 0x04 where bytes.count == 2: return "resistance level \(Double(bytes[1]) / 10)"
        case 0x08 where bytes.count >= 2 && bytes[1] == 0x01: return "stop"
        case 0x08 where bytes.count >= 2 && bytes[1] == 0x02: return "pause"
        case let opcode?: return operation(opcode)
        case nil: return "empty command"
        }
    }

    /// A Control Point indication.
    public static func response(_ data: Data) -> String {
        let bytes = [UInt8](data)
        guard bytes.count >= 3, bytes[0] == 0x80 else { return "unknown reply" }
        let result =
            switch bytes[2] {
            case 0x01: "success"
            case 0x02: "not supported"
            case 0x03: "invalid parameter"
            case 0x04: "failed"
            case 0x05: "control not permitted"
            default: "result \(bytes[2])"
            }
        return "\(operation(bytes[1])): \(result)"
    }

    /// Fitness Machine Feature: what the trainer reports, and what can be set on it.
    public static func features(_ data: Data) -> String {
        let bytes = [UInt8](data)
        guard bytes.count >= 8 else { return "features too short" }
        func names(_ start: Int, _ known: [Int: String]) -> String {
            let bits = bytes[start..<(start + 4)].reversed().reduce(0) { $0 << 8 | Int($1) }
            let set = (0..<32).filter { bits & (1 << $0) != 0 }
            return set.isEmpty ? "none" : set.map { known[$0] ?? "bit \($0)" }.joined(separator: ", ")
        }
        let reports = names(0, [
            0: "average speed", 1: "cadence", 2: "total distance", 3: "inclination",
            7: "resistance level", 9: "energy", 10: "heart rate", 12: "elapsed time",
            14: "power",
        ])
        let settings = names(4, [
            0: "speed", 1: "inclination", 2: "resistance level", 3: "target power",
            4: "heart rate", 13: "road simulation", 14: "wheel circumference", 15: "spin down",
        ])
        return "reports: \(reports); can set: \(settings)"
    }

    /// Supported Power Range.
    public static func powerRange(_ data: Data) -> String {
        let bytes = [UInt8](data)
        guard bytes.count >= 6 else { return "power range too short" }
        let step = Int(bytes[4]) | Int(bytes[5]) << 8
        return "\(signed(bytes, at: 0)) to \(signed(bytes, at: 2)) W in steps of \(step) W"
    }

    /// Fitness Machine Status.
    public static func status(_ data: Data) -> String {
        switch data.first {
        case 0x01: "reset"
        case 0x02: "stopped or paused by the user"
        case 0x03: "stopped by the safety key"
        case 0x04: "started or resumed by the user"
        case 0x07: "target resistance changed"
        case 0x08: "target power changed"
        case 0x12: "road simulation changed"
        case 0x14: "spin down"
        case 0xFF: "control permission lost"
        case let opcode?: String(format: "status 0x%02x", opcode)
        case nil: "empty status"
        }
    }

    private static func operation(_ opcode: UInt8) -> String {
        switch opcode {
        case 0x00: "request control"
        case 0x01: "reset"
        case 0x04: "set resistance level"
        case 0x05: "set target power"
        case 0x07: "start"
        case 0x08: "stop or pause"
        case 0x11: "set road simulation"
        case 0x12: "set wheel circumference"
        case 0x13: "spin down"
        default: String(format: "operation 0x%02x", opcode)
        }
    }

    private static func signed(_ bytes: [UInt8], at index: Int) -> Int {
        Int(Int16(bitPattern: UInt16(bytes[index]) | UInt16(bytes[index + 1]) << 8))
    }
}
