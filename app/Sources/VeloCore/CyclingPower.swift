import Foundation

/// One Cycling Power Measurement (0x2A63), as sent by a pedal or crank power meter.
public struct CyclingPowerMeasurement: Equatable, Sendable {
    /// Cumulative crank revolutions and the time of the last one, in 1/1024 s. Both wrap at 65536.
    public struct Crank: Equatable, Sendable {
        public var revolutions: Int
        public var time: Int
    }

    public var power: Int
    /// Share of the power from the right pedal, in percent, if the meter says.
    public var rightBalance: Double?
    public var crank: Crank?

    public init?(_ data: Data) {
        let bytes = [UInt8](data)
        guard bytes.count >= 4 else { return nil }
        let flags = Int(bytes[0]) | Int(bytes[1]) << 8
        func uint16(_ at: Int) -> Int { Int(bytes[at]) | Int(bytes[at + 1]) << 8 }

        power = max(0, Int(Int16(bitPattern: UInt16(uint16(2)))))
        var offset = 4
        if flags & 0x01 != 0 {  // pedal power balance
            guard bytes.count >= offset + 1 else { return nil }
            // Bit 1 says what the balance refers to: 1 is the left pedal.
            if flags & 0x02 == 0 { rightBalance = nil } else {
                rightBalance = 100 - Double(bytes[offset]) / 2
            }
            offset += 1
        }
        if flags & 0x04 != 0 { offset += 2 }  // accumulated torque
        if flags & 0x10 != 0 { offset += 6 }  // wheel revolutions
        if flags & 0x20 != 0 {
            guard bytes.count >= offset + 4 else { return nil }
            crank = Crank(revolutions: uint16(offset), time: uint16(offset + 2))
        }
    }
}

/// Turns the crank counters of successive measurements into a cadence.
public struct CadenceCalculator: Sendable {
    /// A meter repeats its last crank event while the pedals stand still, so after this long
    /// without a new one the cadence is 0.
    public static let timeout: TimeInterval = 2

    private var last: CyclingPowerMeasurement.Crank?
    private var lastEvent: TimeInterval = 0
    private var cadence = 0

    public init() {}

    /// The cadence in rpm after a measurement that arrived at `time` (seconds, any clock).
    public mutating func update(_ crank: CyclingPowerMeasurement.Crank?, at time: TimeInterval) -> Int {
        guard let crank else { return 0 }
        defer { last = crank }
        guard let last else { return cadence }
        let revolutions = (crank.revolutions - last.revolutions) & 0xFFFF
        let ticks = (crank.time - last.time) & 0xFFFF
        if revolutions > 0 && ticks > 0 {
            cadence = Int((Double(revolutions) * 60 * 1024 / Double(ticks)).rounded())
            lastEvent = time
        } else if time - lastEvent > Self.timeout {
            cadence = 0
        }
        return cadence
    }

    /// The cadence if no measurement has arrived since `time`.
    public mutating func current(at time: TimeInterval) -> Int {
        if time - lastEvent > Self.timeout { cadence = 0 }
        return cadence
    }
}
