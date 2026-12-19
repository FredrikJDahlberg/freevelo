import Foundation
import VeloCore

/// A trainer made of software, for trying the app and testing the checks without hardware. It
/// answers like a Flux 2, whose packets and services it copies, with somebody pedaling steadily.
@MainActor
public final class SimulatedTrainer: TrainerTransport {
    /// Faults to show, all off at first.
    public struct Faults: Sendable {
        /// Refuse control for good once disconnected less than 3 s after a command.
        public var refusesControlAfterFastRelease = false
        /// Operations that get no reply.
        public var ignoredOperations: Set<UInt8> = []
        /// How far from its target the trainer holds the power, in watts.
        public var powerError = 0.0
        /// Seconds from setup to a lost connection.
        public var losesLinkAfter: TimeInterval?
        /// Seconds from setup until the rider stops pedaling.
        public var riderStopsAfter: TimeInterval?
        /// Seconds from setup until data stops, with the link still up.
        public var dataStopsAfter: TimeInterval?

        public init() {}
    }

    public enum Clock: Sendable {
        case real
        /// Time passes only in `sleep`, and takes none.
        case virtual
    }

    public let name = "Simulated Trainer"
    public let isSimulated = true
    public var onEvent: ((TransportEvent) -> Void)?
    public var faults: Faults

    private let clock: Clock
    private var virtualNow: TimeInterval = 0
    private var queue: [(at: TimeInterval, action: @MainActor () -> Void)] = []
    private var isUp = false
    private var isWedged = false
    private var hasControl = false
    private var readyAt: TimeInterval = 0
    private var lastWriteAt = -TimeInterval.infinity
    private var load = TrainerMode.simulation(grade: 0)
    private var power = 120.0
    private var noise: UInt32 = 1

    public init(clock: Clock = .real, faults: Faults = Faults()) {
        self.clock = clock
        self.faults = faults
    }

    /// Commands received, for tests.
    public private(set) var received: [Data] = []

    public var now: TimeInterval {
        clock == .real ? ProcessInfo.processInfo.systemUptime : virtualNow
    }

    public func sleep(_ seconds: TimeInterval) async throws {
        switch clock {
        case .real:
            try await Task.sleep(for: .seconds(seconds))
            tick()
        case .virtual:
            try Task.checkCancellation()
            await Task.yield()
            let end = virtualNow + seconds
            process(until: end)
            virtualNow = max(virtualNow, end)
        }
    }

    public func tick() {
        if clock == .real { process(until: now) }
    }

    private func process(until end: TimeInterval) {
        while let index = queue.indices.min(by: { queue[$0].at < queue[$1].at }), queue[index].at <= end {
            let item = queue.remove(at: index)
            if clock == .virtual { virtualNow = max(virtualNow, item.at) }
            item.action()
        }
    }

    private func after(_ delay: TimeInterval, _ action: @escaping @MainActor () -> Void) {
        queue.append((now + delay, action))
    }

    private func emit(_ event: TransportEvent) { onEvent?(event) }

    // MARK: Link

    public func connect() {
        queue = []
        hasControl = false
        load = .simulation(grade: 0)
        after(0.4) { [self] in
            isUp = true
            emit(.linkUp)
        }
        after(1) { [self] in
            emit(.services(Self.services))
            for (uuid, data) in Self.values { emit(.value(uuid, data)) }
        }
        after(1.4) { [self] in
            readyAt = now
            emit(.ready(canControl: true))
            sendData()
            if let delay = faults.losesLinkAfter {
                after(delay) { [self] in goDown("The connection has timed out unexpectedly.") }
            }
        }
    }

    public func disconnect() {
        if faults.refusesControlAfterFastRelease, now - lastWriteAt < 2.9 { isWedged = true }
        queue = []
        after(0.1) { [self] in goDown(nil) }
    }

    private func goDown(_ reason: String?) {
        queue = []
        isUp = false
        emit(.linkDown(reason))
    }

    public func readSignal() {
        guard isUp else { return }
        after(0.05) { [self] in emit(.signal(-56 + Int(random() * 4))) }
    }

    // MARK: Commands

    public func write(_ command: Data) {
        guard isUp, let opcode = command.first else { return }
        received.append(command)
        lastWriteAt = now
        guard !faults.ignoredOperations.contains(opcode) else { return }
        after(0.2) { [self] in answer(command, opcode) }
    }

    private func answer(_ command: Data, _ opcode: UInt8) {
        if isWedged, opcode == 0x00 {
            emit(.writeFailed("Unknown error (ATT error 0x80)"))
            return
        }
        let bytes = [UInt8](command)
        var result: UInt8 = 0x01
        var status: Data?
        switch opcode {
        case 0x00: hasControl = true
        case _ where !hasControl: result = 0x05
        case 0x01:
            hasControl = false
            load = .simulation(grade: 0)
            status = Data([0x01])
        case 0x05 where bytes.count == 3:
            let watts = Int(Int16(bitPattern: UInt16(bytes[1]) | UInt16(bytes[2]) << 8))
            if (0...800).contains(watts) {
                load = .erg(watts: watts)
                status = Data([0x08, bytes[1], bytes[2]])
            } else {
                result = 0x03
            }
        case 0x11 where bytes.count == 7:
            let grade = Double(Int16(bitPattern: UInt16(bytes[3]) | UInt16(bytes[4]) << 8)) / 100
            load = .simulation(grade: grade)
            status = Data([0x12] + bytes.dropFirst())
        case 0x05, 0x11: result = 0x03
        case 0x04, 0x07, 0x08: break
        default: result = 0x02
        }
        emit(.value(GATT.controlPoint, Data([0x80, opcode, result])))
        if let status, result == 0x01 { emit(.value(GATT.machineStatus, status)) }
    }

    // MARK: Data

    private func random() -> Double {
        noise = noise &* 1_664_525 &+ 1_013_904_223
        return Double(noise >> 8) / Double(1 << 24)
    }

    private func sendData() {
        let elapsed = now - readyAt
        if let end = faults.dataStopsAfter, elapsed >= end { return }
        let isPedaling = faults.riderStopsAfter.map { elapsed < $0 } ?? true
        let aim: Double = switch load {
        case .erg(let watts): Double(watts) + faults.powerError
        case .simulation(let grade): max(0, 120 + grade * 45)
        }
        power = isPedaling ? power + (aim - power) * 0.12 : 0
        let shown = isPedaling ? max(0, power + (random() - 0.5) * 8) : 0
        let cadence = isPedaling ? 86 + random() * 3 : 0
        let speed = isPedaling ? 28.0 : 0

        func uint16(_ value: Double) -> [UInt8] {
            let bits = UInt16(clamping: Int(value.rounded()))
            return [UInt8(bits & 0xFF), UInt8(bits >> 8)]
        }
        emit(.value(GATT.bikeData, Data(
            [0x44, 0x00] + uint16(speed * 100) + uint16(cadence * 2) + uint16(shown))))
        emit(.value(GATT.cyclingPowerMeasurement, Data([0x00, 0x00] + uint16(shown))))
        after(0.5) { [self] in sendData() }
    }

    private static let services = [
        ServiceInfo(uuid: GATT.deviceInformation, characteristics: [
            .init(uuid: "2A26", properties: ["read"]), .init(uuid: "2A29", properties: ["read"]),
            .init(uuid: "2A24", properties: ["read"]),
        ]),
        ServiceInfo(uuid: GATT.cyclingPower, characteristics: [
            .init(uuid: GATT.cyclingPowerMeasurement, properties: ["notify"]),
        ]),
        ServiceInfo(uuid: GATT.fitnessMachine, characteristics: [
            .init(uuid: GATT.bikeData, properties: ["notify"]),
            .init(uuid: GATT.feature, properties: ["read"]),
            .init(uuid: GATT.resistanceRange, properties: ["read"]),
            .init(uuid: GATT.powerRange, properties: ["read"]),
            .init(uuid: GATT.machineStatus, properties: ["notify"]),
            .init(uuid: GATT.controlPoint, properties: ["write", "indicate"]),
        ]),
    ]

    private static let values: [(String, Data)] = [
        ("2A29", Data("FreeVelo".utf8)), ("2A24", Data("Simulated".utf8)), ("2A26", Data("1.0".utf8)),
        (GATT.feature, Data([0x82, 0x40, 0, 0, 0x0C, 0x20, 0, 0])),
        (GATT.resistanceRange, Data([0, 0, 0xC8, 0, 1, 0])),
        (GATT.powerRange, Data([0, 0, 0x20, 0x03, 1, 0])),
    ]
}
