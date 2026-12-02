import Foundation

/// Values from FTMS Indoor Bike Data (0x2AD2). A `nil` value was not in the packet.
public struct BikeData: Equatable, Sendable {
    public var power: Int?
    public var cadence: Double?
    public var heartRate: Int?

    /// Optional fields follow the flags in bit order, so every present field moves the offset.
    /// The trainer's speed is skipped: the app computes speed from its own physics.
    public static func parse(_ data: Data) -> BikeData? {
        let bytes = [UInt8](data)
        guard bytes.count >= 2 else { return nil }
        let flags = UInt16(bytes[0]) | UInt16(bytes[1]) << 8
        var offset = 2
        var result = BikeData()

        func field(_ bit: Int, _ size: Int) -> Int? {
            // Bit 0 is inverted: instantaneous speed is present when it is clear.
            let isSet = flags & (1 << bit) != 0
            guard bit == 0 ? !isSet : isSet else { return nil }
            // After a truncated field, nothing that follows can be located.
            guard offset + size <= bytes.count else {
                offset = bytes.count
                return nil
            }
            defer { offset += size }
            return bytes[offset..<(offset + size)].reversed().reduce(0) { $0 << 8 | Int($1) }
        }

        _ = field(0, 2)  // speed
        _ = field(1, 2)  // average speed
        if let raw = field(2, 2) { result.cadence = Double(raw) * 0.5 }
        _ = field(3, 2)  // average cadence
        _ = field(4, 3)  // total distance
        _ = field(5, 2)  // resistance level
        if let raw = field(6, 2) {
            result.power = max(0, Int(Int16(bitPattern: UInt16(raw))))
        }
        _ = field(7, 2)  // average power
        _ = field(8, 5)  // expended energy
        if let raw = field(9, 1), raw > 0 { result.heartRate = raw }
        return result
    }

    /// Instantaneous power from Cycling Power Measurement (0x2A63).
    public static func parseCyclingPower(_ data: Data) -> Int? {
        let bytes = [UInt8](data)
        guard bytes.count >= 4 else { return nil }
        let raw = UInt16(bytes[2]) | UInt16(bytes[3]) << 8
        return max(0, Int(Int16(bitPattern: raw)))
    }
}

public enum TrainerMode: Equatable, Sendable {
    /// The trainer holds this power whatever the cadence.
    case erg(watts: Int)
    /// Road simulation at a grade in percent.
    case simulation(grade: Double)

    /// The FTMS Control Point command that selects this mode.
    public var command: Data {
        switch self {
        case .erg(let watts):
            let value = Int16(clamping: min(max(watts, 0), 2000))
            return Data([0x05] + littleEndian(value))
        case .simulation(let grade):
            let value = Int16((min(max(grade, -10), 15) * 100).rounded())
            // Wind 0, grade, Crr 0.004, Cw 0.51 kg/m.
            return Data([0x11, 0, 0] + littleEndian(value) + [40, 51])
        }
    }

    private func littleEndian(_ value: Int16) -> [UInt8] {
        let bits = UInt16(bitPattern: value)
        return [UInt8(bits & 0xFF), UInt8(bits >> 8)]
    }
}

/// How the rider wants the trainer to behave during a workout.
public enum ControlMode: String, CaseIterable, Sendable {
    /// The trainer holds each step's power target.
    case erg
    /// The trainer gives a base resistance, and the rider reaches targets with gears and cadence.
    case resistance
}

extension TrainerMode {
    /// The road grades, in percent, that can be chosen as base resistance.
    public static let baseGradeRange = 0.0...10.0
    /// The powers, in watts, that can be chosen for ERG mode on a free ride.
    public static let freeRidePowerRange = 50...800

    /// - Parameters:
    ///   - targetWatts: The target to hold now, or `nil` if not riding or the step has none.
    ///   - baseGrade: The base resistance for resistance mode, as a grade in percent.
    public static func select(
        _ control: ControlMode, targetWatts: Int?, baseGrade: Double
    ) -> TrainerMode {
        switch control {
        case .erg:
            targetWatts.map { .erg(watts: $0) } ?? .simulation(grade: 0)
        case .resistance:
            .simulation(grade: baseGrade)
        }
    }
}

/// Decides what to write to the FTMS Control Point (0x2AD9): requests control, starts, then keeps
/// the trainer in the desired mode with one command in flight at a time.
public struct TrainerController: Sendable {
    static let minimumInterval: TimeInterval = 0.5
    static let responseTimeout: TimeInterval = 3
    /// How long to wait before asking again for control that the trainer refused.
    static let controlRetryInterval: TimeInterval = 5

    static let refusedControl = "The trainer refused control. Close other apps that use it, "
        + "and stop a bike computer such as an Edge from controlling it over ANT+."
    static let withdrewControl = "The trainer withdrew control. Close other apps that use it, "
        + "and stop a bike computer such as an Edge from controlling it over ANT+."
    static let failedControlRequest =
        "The trainer would not give control. Unplug its power for 10 s and plug it in again."

    public var desired: TrainerMode = .simulation(grade: 0)
    /// The last mode the trainer confirmed.
    public private(set) var applied: TrainerMode?
    /// The latest refusal or failure, until the trainer next accepts a command.
    public private(set) var problem: String?

    private var hasControl = false
    private var isStarted = false
    private var pending: (opcode: UInt8, mode: TrainerMode?, sentAt: TimeInterval)?
    private var rejected: TrainerMode?
    private var lastSentAt = -TimeInterval.infinity
    private var controlRetryAt = -TimeInterval.infinity
    /// The operation of a command given up on for want of a reply, which may still come.
    private var unanswered: UInt8?

    public init() {}

    /// Call on every new connection.
    public mutating func reset() {
        self = TrainerController(desired: desired)
    }

    private init(desired: TrainerMode) {
        self.desired = desired
    }

    /// True while a command sent at most `responseTimeout` ago has had no reply.
    public func isAwaitingReply(now: TimeInterval) -> Bool {
        pending.map { now - $0.sentAt < Self.responseTimeout } ?? false
    }

    /// The command to write now, if any. `now` is any monotonic time in seconds.
    public mutating func nextCommand(now: TimeInterval) -> Data? {
        if let sent = pending {
            guard now - sent.sentAt >= Self.responseTimeout else { return nil }
            giveUpWaiting()
        }
        guard now - lastSentAt >= Self.minimumInterval else { return nil }

        let data: Data
        var mode: TrainerMode?
        if !hasControl {
            guard now >= controlRetryAt else { return nil }
            data = Data([0x00])
        } else if !isStarted {
            data = Data([0x07])
        } else if desired != applied && desired != rejected {
            data = desired.command
            mode = desired
        } else {
            return nil
        }
        pending = (data[data.startIndex], mode, now)
        lastSentAt = now
        return data
    }

    /// Handles a Control Point indication.
    public mutating func handleResponse(_ data: Data) {
        let bytes = [UInt8](data)
        guard bytes.count >= 3, bytes[0] == 0x80 else { return }
        let opcode = bytes[1]
        let result = bytes[2]
        if opcode == unanswered {
            unanswered = nil
            // The reply may be to the command given up on rather than to the one waiting, so
            // that one is sent again. Losing control is believed whichever it answers.
            if result != 0x05 {
                if pending?.opcode == opcode { pending = nil }
                return
            }
        }
        guard let sent = pending, opcode == sent.opcode else { return }
        pending = nil
        let succeeded = result == 0x01

        if result == 0x05 {  // control not permitted
            loseControl()
            if sent.opcode == 0x00 {
                refuseControl(sentAt: sent.sentAt)
            } else {
                // Asked for again at once: the trainer may have reset. Should another app
                // have control, the request is refused and then repeated only now and then.
                problem = Self.withdrewControl
            }
            return
        }
        switch sent.opcode {
        case 0x00:
            hasControl = succeeded
            if succeeded {
                problem = nil
            } else {
                refuseControl(sentAt: sent.sentAt)
            }
        case 0x07:
            // A trainer that is already started may report failure, which is harmless.
            isStarted = true
            if succeeded { problem = nil }
        default:
            if succeeded {
                applied = sent.mode
                rejected = nil
                problem = nil
                return
            }
            rejected = sent.mode
            let what = if case .erg = sent.mode { "target power" } else { "road simulation" }
            problem = "The trainer rejected the \(what) (result \(result))."
        }
    }

    /// Handles a Fitness Machine Status notification (0x2ADA). The trainer may have dropped
    /// what it was asked to do, which is then asked for again. `now` is the same clock as
    /// `nextCommand`'s.
    public mutating func handleStatus(_ data: Data, now: TimeInterval) {
        switch data.first {
        case 0x01:  // reset, which ends control
            loseControl()
        case 0xFF:  // control permission lost
            loseControl()
            problem = Self.withdrewControl
            // Another app has taken control. Taking it straight back would fight that app,
            // as many trainers obey whoever asked last.
            controlRetryAt = now + Self.controlRetryInterval
        case 0x02, 0x03:  // stopped or paused by the user, or by the safety key
            // A reply still due would mark the mode as applied before the trainer restarts.
            if pending != nil { giveUpWaiting() }
            isStarted = false
            applied = nil
        default:
            break
        }
    }

    public mutating func writeFailed(_ reason: String) {
        guard let sent = pending else {
            problem = "Command failed: \(reason)"
            return
        }
        pending = nil
        // A Flux 2 has failed the request with an error of its own (0x80) for minutes on end.
        // Asking again at once only repeats that, or fights another app, as with a refusal.
        if sent.opcode == 0x00 {
            refuseControl(sentAt: sent.sentAt, saying: Self.failedControlRequest)
        } else {
            problem = "Command failed: \(reason)"
        }
    }

    private mutating func giveUpWaiting() {
        unanswered = pending?.opcode
        pending = nil
    }

    private mutating func loseControl() {
        // A command waiting for its reply may never get one.
        if pending != nil { giveUpWaiting() }
        hasControl = false
        isStarted = false
        applied = nil
        rejected = nil
    }

    private mutating func refuseControl(
        sentAt: TimeInterval, saying warning: String = Self.refusedControl
    ) {
        problem = warning
        controlRetryAt = sentAt + Self.controlRetryInterval
    }
}
