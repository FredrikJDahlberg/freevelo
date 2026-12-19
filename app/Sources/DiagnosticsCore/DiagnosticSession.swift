import Foundation
import Observation
import VeloCore

/// What became of a command.
public enum CommandOutcome: Equatable, Sendable {
    /// The result code (1 is success) and how long the reply took. The time is `nil` if the reply
    /// may belong to an earlier command that had gone unanswered.
    case reply(code: UInt8, latency: TimeInterval?)
    case noReply
    case writeFailed(String)
    case linkLost
    case notSent(String)

    public var succeeded: Bool {
        if case .reply(0x01, _) = self { true } else { false }
    }

    public var text: String {
        switch self {
        case .reply(let code, let latency):
            let result = switch code {
            case 0x01: "success"
            case 0x02: "not supported"
            case 0x03: "invalid parameter"
            case 0x04: "failed"
            case 0x05: "control not permitted"
            default: "result \(code)"
            }
            return latency.map { "\(result) after \(Text.seconds($0, digits: 2))" } ?? result
        case .noReply: return "no reply within \(Int(DiagnosticSession.replyTimeout)) s"
        case .writeFailed(let reason): return "write failed: \(reason)"
        case .linkLost: return "the connection was lost"
        case .notSent(let reason): return "not sent: \(reason)"
        }
    }
}

/// A line of what has passed between the app and the trainer.
public struct TrafficEntry: Identifiable, Equatable, Sendable {
    public enum Kind: Sendable {
        case sent, received, data, event, problem
    }

    public let id: Int
    public let time: Date
    public let kind: Kind
    public let text: String
    public let bytes: Data?

    /// As in the log file.
    public var line: String {
        let mark = switch kind {
        case .sent: "->"
        case .received, .data: "<-"
        case .event: "--"
        case .problem: "!!"
        }
        return "\(mark) \(text)" + (bytes.map { " [\(FTMSText.hex($0))]" } ?? "")
    }
}

/// A connection to one trainer, with a record of everything that passes. It sends one command at a
/// time and only what it is told to: unlike `TrainerController` it never retries, asks for control
/// by itself or connects again, as that would hide what the trainer does.
@MainActor @Observable
public final class DiagnosticSession {
    public enum Link: Equatable, Sendable {
        case disconnected, connecting, settingUp, ready, releasing
    }

    /// A target sent to the trainer and accepted; no watts means a road or a resistance level.
    public struct TargetChange: Equatable, Sendable {
        public let time: TimeInterval
        public let watts: Int?
    }

    public nonisolated static let replyTimeout: TimeInterval = 3
    /// How long a released trainer stays connected; see `TrainerConnection.releasePause`.
    public nonisolated static let safeReleasePause: TimeInterval = 3
    private static let signalInterval: TimeInterval = 2
    private static let maximumTraffic = 5000
    private static let maximumPackets = 2000
    private static let maximumSamples = 4000

    public private(set) var link = Link.disconnected
    /// The trainer connected now or last.
    public private(set) var profile: TrainerProfile?
    /// Commands, replies and events.
    public private(set) var traffic: [TrafficEntry] = []
    /// Data packets, kept apart so that they do not push the rest out.
    public private(set) var packets: [TrafficEntry] = []
    public private(set) var samples: [Sample] = []
    public private(set) var targets: [TargetChange] = []
    public private(set) var latest: BikeDataPacket?
    public private(set) var signal: Int?
    public private(set) var monitor: ConnectionMonitor?
    public private(set) var isAwaitingReply = false
    public private(set) var lastOutcome: (command: String, outcome: CommandOutcome)?
    /// When the link came up and when setup was done, on the transport's clock.
    public private(set) var linkUpAt: TimeInterval?
    public private(set) var readyAt: TimeInterval?
    /// A load may still be set on the trainer.
    public private(set) var mayHoldLoad = false

    @ObservationIgnored private var transport: TrainerTransport?
    @ObservationIgnored private let log: TrainerLog?
    @ObservationIgnored private var pending: (opcode: UInt8, sentAt: TimeInterval, outcome: CommandOutcome?)?
    /// The operation of a command that went unanswered, whose reply may still come.
    @ObservationIgnored private var unanswered: UInt8?
    @ObservationIgnored private var hasSentCommands = false
    @ObservationIgnored private var hasBikePower = false
    @ObservationIgnored private var signalReadAt: TimeInterval?
    @ObservationIgnored private var release: Task<Void, Never>?
    @ObservationIgnored private var nextID = 0

    public init(log: TrainerLog? = nil) {
        self.log = log
    }

    public var now: TimeInterval { transport?.now ?? 0 }
    public var canSend: Bool { link == .ready && profile?.canControl == true && !isAwaitingReply }

    // MARK: Connection

    public func connect(to transport: TrainerTransport) {
        guard link == .disconnected, release == nil else { return }
        self.transport?.onEvent = nil
        self.transport = transport
        transport.onEvent = { [weak self] in self?.handle($0) }
        profile = TrainerProfile(name: transport.name, isSimulated: transport.isSimulated)
        connectAgain()
    }

    /// Connects to the same trainer as before.
    public func connectAgain() {
        guard link == .disconnected, release == nil, let transport else { return }
        pending = nil
        isAwaitingReply = false
        unanswered = nil
        hasSentCommands = false
        hasBikePower = false
        mayHoldLoad = false
        samples = []
        targets = []
        latest = nil
        signal = nil
        signalReadAt = nil
        linkUpAt = nil
        readyAt = nil
        lastOutcome = nil
        profile?.canControl = false
        link = .connecting
        monitor = ConnectionMonitor(startedAt: transport.now)
        record(.event, "Connecting to \(transport.name)")
        transport.connect()
    }

    /// Waits for a connection begun with `connectAgain`; false if it failed or took too long.
    public func waitUntilReady(within limit: TimeInterval) async throws -> Bool {
        let deadline = now + limit
        while link != .ready {
            guard link != .disconnected, now < deadline else { return false }
            try await wait(0.05)
        }
        return true
    }

    /// Lets go of the trainer: a flat road, a pause and then the disconnection. A Flux 2 that was
    /// disconnected without the pause has gone on to refuse control until its power was cut. Goes
    /// through to the end even if the calling task is cancelled.
    public func disconnect(pause: TimeInterval = DiagnosticSession.safeReleasePause) async {
        if let release { return await release.value }
        guard link != .disconnected, let transport else { return }
        let task = Task { [self] in
            let canRelease = link == .ready && hasSentCommands
            if canRelease {
                while pending != nil, link == .ready { await rest(0.02) }
                if link == .ready {
                    link = .releasing
                    _ = await transmit(ControlCommand.flatRoad.data)
                    await rest(pause)
                }
            }
            guard link != .disconnected else { return }
            link = .releasing
            transport.disconnect()
            let deadline = now + 3
            while link != .disconnected, now < deadline { await rest(0.02) }
            if link != .disconnected {
                record(.problem, "The disconnection was not confirmed")
                link = .disconnected
            }
        }
        release = task
        await task.value
        release = nil
    }

    private func rest(_ seconds: TimeInterval) async {
        try? await transport?.sleep(seconds)
    }

    // MARK: Time

    /// Call several times a second.
    public func tick() {
        guard let transport else { return }
        transport.tick()
        guard link == .ready else { return }
        if let signalReadAt, now - signalReadAt < Self.signalInterval { return }
        signalReadAt = now
        transport.readSignal()
    }

    public func wait(_ seconds: TimeInterval) async throws {
        guard let transport else { return }
        let end = now + seconds
        while now < end {
            try await transport.sleep(min(0.1, max(end - now, 0.001)))
            tick()
        }
    }

    /// Starts counting packets and signal readings afresh.
    public func restartMonitor() {
        monitor = ConnectionMonitor(startedAt: now)
    }

    // MARK: Commands

    @discardableResult
    public func send(_ command: ControlCommand) async -> CommandOutcome {
        await send(command.data)
    }

    /// Sends a command and waits for its reply. A command once sent is waited for even if the
    /// calling task is cancelled, as the next may not be sent before that.
    @discardableResult
    public func send(_ data: Data) async -> CommandOutcome {
        guard link == .ready else { return .notSent("the trainer is not connected") }
        guard profile?.canControl == true else {
            return .notSent("the trainer has no working Control Point")
        }
        guard pending == nil else { return .notSent("the last command has had no reply yet") }
        guard !data.isEmpty else { return .notSent("the command is empty") }
        return await Task { await transmit(data) }.value
    }

    private func transmit(_ data: Data) async -> CommandOutcome {
        guard let transport, let opcode = data.first, profile?.canControl == true else {
            return .notSent("the trainer has no working Control Point")
        }
        let text = FTMSText.command(data)
        record(.sent, text, data)
        let isFlatRoad = data == ControlCommand.flatRoad.data
        if [0x04, 0x05, 0x11].contains(opcode), !isFlatRoad { mayHoldLoad = true }
        hasSentCommands = true
        let sentAt = now
        pending = (opcode, sentAt, nil)
        isAwaitingReply = true
        transport.write(data)
        while pending?.outcome == nil, now - sentAt < Self.replyTimeout { await rest(0.01) }

        let outcome = pending?.outcome ?? .noReply
        pending = nil
        isAwaitingReply = false
        if outcome == .noReply {
            unanswered = opcode
            record(.problem, "No reply to: \(text)")
        }
        if outcome.succeeded {
            if isFlatRoad { mayHoldLoad = false }
            noteTarget(data)
        }
        lastOutcome = (text, outcome)
        return outcome
    }

    private func noteTarget(_ data: Data) {
        let bytes = [UInt8](data)
        switch bytes[0] {
        case 0x05 where bytes.count >= 3:
            let watts = Int(Int16(bitPattern: UInt16(bytes[1]) | UInt16(bytes[2]) << 8))
            targets.append(TargetChange(time: now, watts: watts))
        case 0x01, 0x04, 0x08, 0x11:
            targets.append(TargetChange(time: now, watts: nil))
        default:
            break
        }
    }

    // MARK: Events

    private func handle(_ event: TransportEvent) {
        switch event {
        case .linkUp:
            guard link == .connecting else { return }
            linkUpAt = now
            link = .settingUp
            record(.event, "Connected, looking for services")
        case .services(let services):
            profile?.services = services
            for service in services {
                let list = service.characteristics
                    .map { "\($0.uuid) (\($0.properties.sorted().joined(separator: " ")))" }
                record(.event, "Service \(service.uuid): \(list.joined(separator: ", "))")
            }
        case .ready(let canControl):
            guard link == .settingUp else { return }
            profile?.canControl = canControl
            readyAt = now
            link = .ready
            record(.event, canControl ? "Ready" : "Ready, but the trainer cannot be controlled")
        case .linkDown(let reason):
            linkDown(reason)
        case .value(let uuid, let data):
            receive(uuid, data)
        case .writeFailed(let reason):
            record(.problem, "Write failed: \(reason)")
            if pending != nil { pending?.outcome = .writeFailed(reason) }
        case .signal(let strength):
            signal = strength
            monitor?.add(signal: strength)
            record(.data, "signal \(strength) dBm")
        case .problem(let text):
            record(.problem, text)
        }
    }

    private func linkDown(_ reason: String?) {
        guard link != .disconnected else { return }
        let expected = link == .releasing
        link = .disconnected
        if pending != nil { pending?.outcome = .linkLost }
        if expected {
            record(.event, "Disconnected")
        } else {
            let strength = signal.map { ". The last signal was \($0) dBm" } ?? ""
            record(.problem, "Connection lost: \(reason ?? "no reason given")\(strength)")
        }
    }

    private func receive(_ uuid: String, _ data: Data) {
        switch uuid {
        case GATT.controlPoint:
            receiveReply(data)
        case GATT.bikeData:
            monitor?.add(uuid, at: now)
            guard let packet = BikeDataPacket(data) else {
                record(.problem, "Unreadable bike data", data)
                return
            }
            latest = packet
            record(.data, "bike data: \(packet.text)", data)
            if let power = packet.power {
                hasBikePower = true
                add(Sample(time: now, power: power, cadence: packet.cadence))
            }
        case GATT.cyclingPowerMeasurement:
            monitor?.add(uuid, at: now)
            let power = BikeData.parseCyclingPower(data)
            record(.data, "cycling power: \(power.map { "\($0) W" } ?? "unreadable")", data)
            // The same power comes in the bike data of most trainers.
            if let power, !hasBikePower {
                add(Sample(time: now, power: Double(power), cadence: latest?.cadence))
            }
        case GATT.machineStatus:
            record(.received, "status: \(FTMSText.status(data))", data)
        default:
            profile?.values[uuid] = data
            let text = switch uuid {
            case GATT.feature: FTMSText.features(data)
            case GATT.powerRange: "power range \(FTMSText.powerRange(data))"
            default: GATT.name(uuid).map { name in
                FTMSText.deviceInformation(uuid, data).hasSuffix("]")
                    ? name.lowercased() : FTMSText.deviceInformation(uuid, data)
            } ?? uuid
            }
            record(.received, text, data)
        }
    }

    private func receiveReply(_ data: Data) {
        let bytes = [UInt8](data)
        guard bytes.count >= 3, bytes[0] == 0x80 else {
            record(.problem, "Unreadable reply", data)
            return
        }
        guard let sent = pending, sent.outcome == nil, sent.opcode == bytes[1] else {
            if unanswered == bytes[1] { unanswered = nil }
            record(.problem, "Late or unexpected reply, \(FTMSText.response(data))", data)
            return
        }
        // After an unanswered command of the same kind, this may be the reply to that one.
        let isAmbiguous = unanswered == bytes[1]
        unanswered = nil
        record(.received, FTMSText.response(data), data)
        pending?.outcome = .reply(code: bytes[2], latency: isAmbiguous ? nil : now - sent.sentAt)
    }

    private func add(_ sample: Sample) {
        samples.append(sample)
        if samples.count > Self.maximumSamples { samples.removeFirst(Self.maximumSamples / 4) }
    }

    // MARK: Record

    public func record(_ kind: TrafficEntry.Kind, _ text: String, _ bytes: Data? = nil) {
        let entry = TrafficEntry(id: nextID, time: Date(), kind: kind, text: text, bytes: bytes)
        nextID += 1
        if kind == .data {
            packets.append(entry)
            if packets.count > Self.maximumPackets { packets.removeFirst(Self.maximumPackets / 4) }
        } else {
            traffic.append(entry)
            if traffic.count > Self.maximumTraffic { traffic.removeFirst(Self.maximumTraffic / 4) }
        }
        log?.write(entry.line, at: entry.time)
    }

    /// Empties the lists on screen; the log file keeps everything.
    public func clearTraffic() {
        traffic = []
        packets = []
    }
}

enum Text {
    static func number(_ value: Double, digits: Int = 0) -> String {
        value.formatted(.number.precision(.fractionLength(digits)).grouping(.never)
            .locale(Locale(identifier: "en_US")))
    }

    static func seconds(_ value: TimeInterval, digits: Int = 1) -> String {
        "\(number(value, digits: digits)) s"
    }
}
