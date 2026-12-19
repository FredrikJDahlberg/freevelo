import Foundation
import VeloCore

/// One service found on a trainer.
public struct ServiceInfo: Equatable, Identifiable, Sendable {
    public struct Characteristic: Equatable, Identifiable, Sendable {
        public let uuid: String
        /// Such as `read`, `notify` and `write`.
        public let properties: Set<String>
        public var id: String { uuid }

        public init(uuid: String, properties: Set<String>) {
            self.uuid = uuid
            self.properties = properties
        }
    }

    public let uuid: String
    public let characteristics: [Characteristic]
    public var id: String { uuid }

    public init(uuid: String, characteristics: [Characteristic]) {
        self.uuid = uuid
        self.characteristics = characteristics
    }
}

/// What a trainer is and says it can do.
public struct TrainerProfile: Equatable, Sendable {
    public var name: String
    public var isSimulated: Bool
    public var services: [ServiceInfo] = []
    /// Whether replies from the Control Point can be received, without which nothing is sent.
    public var canControl = false
    /// The latest value of each characteristic that was read.
    public var values: [String: Data] = [:]

    public init(name: String, isSimulated: Bool = false) {
        self.name = name
        self.isSimulated = isSimulated
    }

    public func characteristic(_ uuid: String) -> ServiceInfo.Characteristic? {
        services.lazy.flatMap(\.characteristics).first { $0.uuid == uuid }
    }

    /// Text from the Device Information service, such as the firmware revision.
    public func information(_ uuid: String) -> String? {
        guard let data = values[uuid], let text = String(data: data, encoding: .utf8) else { return nil }
        let clean = text.trimmingCharacters(in: CharacterSet(charactersIn: "\0 "))
        return clean.isEmpty ? nil : clean
    }

    /// Bits of the second half of the Fitness Machine Feature value.
    public enum Setting: Int, Sendable {
        case resistance = 2, power = 3, simulation = 13, spinDown = 15
    }

    /// `nil` while the trainer has not said what can be set on it.
    public func supports(_ setting: Setting) -> Bool? {
        guard let data = values[GATT.feature], data.count >= 8 else { return nil }
        let bytes = [UInt8](data)
        let bits = bytes[4..<8].reversed().reduce(0) { $0 << 8 | Int($1) }
        return bits & (1 << setting.rawValue) != 0
    }

    /// The powers the trainer says it can hold.
    public var powerRange: ClosedRange<Int>? {
        guard let data = values[GATT.powerRange], data.count >= 6 else { return nil }
        let bytes = [UInt8](data)
        let low = Int(Int16(bitPattern: UInt16(bytes[0]) | UInt16(bytes[1]) << 8))
        let high = Int(Int16(bitPattern: UInt16(bytes[2]) | UInt16(bytes[3]) << 8))
        return low <= high ? low...high : nil
    }
}
