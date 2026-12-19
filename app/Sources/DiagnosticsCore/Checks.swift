import Foundation
import Observation
import VeloCore

public enum CheckKind: String, CaseIterable, Identifiable, Sendable {
    case services, control, connection, erg, reconnect

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .services: "Services"
        case .control: "Control"
        case .connection: "Connection"
        case .erg: "ERG Response"
        case .reconnect: "Reconnection"
        }
    }

    public var summary: String {
        switch self {
        case .services: "Compares what the trainer offers with the Bluetooth fitness machine standard. Sends nothing."
        case .control: "Asks for control and tries each kind of command once, timing the replies. Nobody needs to pedal."
        case .connection: "Watches for gaps in the data, weak signal and lost connections. Sends nothing. Pedal or not."
        case .erg: "Sets three power targets while you pedal, and measures how fast and how closely the trainer follows by its own readings."
        case .reconnect: "Disconnects and connects again several times, and checks that the trainer still gives control. Nobody needs to pedal."
        }
    }
}

public enum Verdict: Int, Comparable, Sendable {
    case information, passed, warning, failed

    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

public struct CheckResult: Identifiable, Equatable, Sendable {
    public let id: Int
    public let verdict: Verdict
    public let title: String
    public let detail: String
}

public struct CheckReport: Equatable, Sendable {
    public let kind: CheckKind
    public let startedAt: Date
    public internal(set) var results: [CheckResult] = []
    /// Stopped by the user before it was done.
    public internal(set) var wasStopped = false

    /// The worst of the results, or `nil` if they settle nothing.
    public var verdict: Verdict? {
        results.map(\.verdict).filter { $0 != .information }.max()
    }
}

public struct CheckOptions: Equatable, Sendable {
    public enum Load: String, CaseIterable, Sendable {
        case flat, climb, erg

        public var title: String {
            switch self {
            case .flat: "Flat Road"
            case .climb: "2 % Grade"
            case .erg: "ERG at 100 W"
            }
        }

        var command: ControlCommand {
            switch self {
            case .flat: .flatRoad
            case .climb: .mode(.simulation(grade: 2))
            case .erg: .mode(.erg(watts: 100))
            }
        }
    }

    /// Targets of the ERG check, which goes low, high, low.
    public var lowPower = 100
    public var highPower = 180
    public var stepDuration: TimeInterval = 40
    public var connectionDuration: TimeInterval = 60
    public var cycles = 3
    /// How long the trainer stays connected after its release.
    public var releasePause = DiagnosticSession.safeReleasePause
    /// What the trainer is doing when it is released.
    public var load = Load.flat

    public init() {}
}

/// Runs the checks on a session, one at a time.
@MainActor @Observable
public final class CheckRunner {
    /// Ends a check; the text says why.
    private struct Failure: Error {
        let title: String
        let detail: String
    }

    static let refusalAdvice = "Close other apps that use the trainer and stop any bike computer from "
        + "controlling it. If that does not help, unplug its power for 10 s."

    public private(set) var running: CheckKind?
    public private(set) var reports: [CheckKind: CheckReport] = [:]
    /// What is going on, or what the rider should do.
    public private(set) var instruction = ""
    /// From 0 to 1, or `nil` while there is no telling.
    public private(set) var progress: Double?
    public var options = CheckOptions()

    @ObservationIgnored private let session: DiagnosticSession
    @ObservationIgnored private var task: Task<Void, Never>?

    public init(session: DiagnosticSession) {
        self.session = session
    }

    public func start(_ kind: CheckKind) {
        guard running == nil else { return }
        task = Task { await run(kind) }
    }

    /// Stops the check and waits until the trainer has been set back to a flat road.
    public func stop() async {
        task?.cancel()
        await task?.value
    }

    /// Forgets the results, as when another trainer is connected.
    public func clear() {
        guard running == nil else { return }
        reports = [:]
    }

    public func run(_ kind: CheckKind) async {
        guard running == nil, session.link == .ready else { return }
        running = kind
        progress = nil
        instruction = ""
        reports[kind] = CheckReport(kind: kind, startedAt: Date())
        session.record(.event, "Check started: \(kind.title)")
        do {
            switch kind {
            case .services: try await checkServices()
            case .control: try await checkControl()
            case .connection: try await checkConnection()
            case .erg: try await checkErg()
            case .reconnect: try await checkReconnection()
            }
        } catch let failure as Failure {
            add(.failed, failure.title, failure.detail)
        } catch {
            reports[kind]?.wasStopped = true
        }
        await removeLoad()
        session.record(.event, "Check \(reports[kind]?.wasStopped == true ? "stopped" : "finished"): \(kind.title)")
        running = nil
        progress = nil
        instruction = ""
    }

    /// Whatever happened, nobody should be left pedaling against a load.
    private func removeLoad() async {
        guard session.link == .ready, session.mayHoldLoad else { return }
        let outcome = await session.send(.flatRoad)
        if !outcome.succeeded, session.link == .ready {
            add(.failed, "Return to a flat road",
                "\(outcome.text). The trainer may still hold its last load.")
        }
    }

    private func add(_ verdict: Verdict, _ title: String, _ detail: String) {
        guard let running, let count = reports[running]?.results.count else { return }
        reports[running]?.results.append(
            CheckResult(id: count, verdict: verdict, title: title, detail: detail))
        let word = switch verdict {
        case .information: "info"
        case .passed: "passed"
        case .warning: "warning"
        case .failed: "failed"
        }
        session.record(verdict == .failed ? .problem : .event, "Result, \(word): \(title): \(detail)")
    }

    /// Waits, and ends the check if the connection is lost meanwhile.
    private func wait(_ seconds: TimeInterval) async throws {
        let end = session.now + seconds
        while session.now < end {
            try await session.wait(min(0.25, max(end - session.now, 0.001)))
            try requireLink()
        }
    }

    private func requireLink() throws {
        guard session.link != .ready else { return }
        let signal = session.signal.map { " The last signal was \($0) dBm." } ?? ""
        throw Failure(title: "Connection", detail: "The connection was lost during the check.\(signal)")
    }

    private func command(_ command: ControlCommand) async throws -> CommandOutcome {
        let outcome = await session.send(command)
        try Task.checkCancellation()
        try requireLink()
        // The app leaves as long between commands.
        try await wait(0.5)
        return outcome
    }

    private func takeControl() async throws {
        let outcome = try await command(.requestControl)
        guard outcome.succeeded else {
            throw Failure(title: "Request control", detail: "\(outcome.text). \(Self.refusalAdvice)")
        }
        // A trainer that is already started may say that this failed, which is harmless.
        _ = try await command(.start)
    }

    // MARK: Services

    private func checkServices() async throws {
        // Values are read during setup, and the last may still be on their way.
        let deadline = session.now + 5
        while session.profile?.values[GATT.feature] == nil, session.now < deadline {
            instruction = "Reading the trainer's features…"
            try await wait(0.25)
        }
        guard let profile = session.profile else { return }

        guard profile.services.contains(where: { $0.uuid == GATT.fitnessMachine }) else {
            throw Failure(title: "Fitness Machine service",
                          detail: "Not found, so apps cannot control this device in the standard way.")
        }
        add(.passed, "Fitness Machine service", "Found.")

        func expect(_ uuid: String, _ properties: Set<String>, missing: Verdict, _ reason: String) {
            let name = GATT.name(uuid) ?? uuid
            guard let found = profile.characteristic(uuid) else {
                add(missing, name, "Not found. \(reason)")
                return
            }
            let lacking = properties.subtracting(found.properties).sorted()
            if lacking.isEmpty {
                add(.passed, name, "Found, with \(properties.sorted().joined(separator: " and ")).")
            } else {
                add(missing, name, "Found, but lacks \(lacking.joined(separator: " and ")). \(reason)")
            }
        }
        expect(GATT.feature, ["read"], missing: .failed, "The standard requires it.")
        expect(GATT.bikeData, ["notify"], missing: .failed, "Power and cadence come from it.")
        expect(GATT.controlPoint, ["write", "indicate"], missing: .failed, "Commands go through it.")
        expect(GATT.machineStatus, ["notify"], missing: .warning,
               "Apps are not told when the trainer resets or another app takes control.")
        if profile.characteristic(GATT.controlPoint) != nil, !profile.canControl {
            add(.failed, "Control Point replies", "Could not be turned on, so nothing can be sent.")
        }

        guard let features = profile.values[GATT.feature], features.count >= 8 else {
            add(.failed, "Features", "The trainer did not say what it can do.")
            return
        }
        add(.information, "Features", FTMSText.features(features))
        func setting(_ setting: TrainerProfile.Setting, _ name: String, range: String?, missing: String) {
            guard profile.supports(setting) == true else {
                add(.warning, name, missing)
                return
            }
            if let range, profile.characteristic(range) == nil {
                add(.warning, name, "Supported, but the trainer does not say its range, which the standard requires.")
            } else {
                add(.passed, name, "Supported.")
            }
        }
        setting(.power, "Target power", range: GATT.powerRange, missing: "Not supported, so there is no ERG mode.")
        setting(.simulation, "Road simulation", range: nil,
                missing: "Not supported, so the trainer cannot follow a road's grade.")
        if profile.supports(.resistance) == true, profile.characteristic(GATT.resistanceRange) == nil {
            add(.warning, "Resistance level", "Supported, but the trainer does not say its range, which the standard requires.")
        }
        if let range = profile.values[GATT.powerRange] {
            add(.information, "Power range", FTMSText.powerRange(range))
        }
    }

    // MARK: Control

    private func checkControl() async throws {
        var steps: [(String, ControlCommand)] = [("Request control", .requestControl), ("Start", .start)]
        if session.profile?.supports(.simulation) != false {
            steps += [("Flat road", .flatRoad), ("3 % grade", .mode(.simulation(grade: 3)))]
        }
        if session.profile?.supports(.power) != false {
            steps += [("Target of 100 W", .mode(.erg(watts: 100)))]
        }
        steps.append(("Back to a flat road", .flatRoad))

        for (index, (title, step)) in steps.enumerated() {
            instruction = "\(title)…"
            progress = Double(index) / Double(steps.count)
            let outcome = try await command(step)
            switch outcome {
            case .reply(0x01, let latency):
                let isSlow = (latency ?? 0) > 1
                add(isSlow ? .warning : .passed, title,
                    "\(outcome.text.capitalizedFirst).\(isSlow ? " Most trainers answer within 1 s." : "")")
            case _ where step == .requestControl:
                throw Failure(title: title, detail: "\(outcome.text.capitalizedFirst). \(Self.refusalAdvice)")
            case .reply where step == .start:
                add(.warning, title, "\(outcome.text.capitalizedFirst). Harmless if the trainer had already started.")
            default:
                add(.failed, title, "\(outcome.text.capitalizedFirst).")
            }
        }
    }

    // MARK: Connection

    private func checkConnection() async throws {
        let duration = options.connectionDuration
        session.restartMonitor()
        let start = session.now
        instruction = "Watching the connection…"
        while session.now - start < duration {
            progress = (session.now - start) / duration
            do {
                try await wait(min(0.5, max(duration - (session.now - start), 0.001)))
            } catch let failure as Failure {
                reportConnection(since: start)
                throw Failure(title: "Link", detail: "Lost after "
                    + "\(Text.seconds(session.now - start, digits: 0)). \(failure.detail)")
            }
        }
        reportConnection(since: start)
        add(.passed, "Link", "Held for \(Text.seconds(duration, digits: 0)).")
    }

    private func reportConnection(since start: TimeInterval) {
        guard let monitor = session.monitor else { return }
        for uuid in [GATT.bikeData, GATT.cyclingPowerMeasurement]
        where session.profile?.characteristic(uuid)?.properties.contains("notify") == true {
            let name = GATT.name(uuid) ?? uuid
            guard let packets = monitor.packets[uuid] else {
                add(.failed, name, "Nothing arrived.")
                continue
            }
            let gap = packets.longestGap(from: start, to: session.now)
            let rate = packets.rate.map { "\(Text.number($0, digits: 1)) packets a second, " } ?? ""
            // Over 1.5 s FreeVelo takes the trainer as not responding; after 3 s power counts as 0.
            let verdict: Verdict = gap > 3 ? .failed : gap > 1.5 ? .warning : .passed
            add(verdict, name, "\(rate)longest gap \(Text.seconds(gap)).".capitalizedFirst)
        }
        if let weakest = monitor.signals.min() {
            let mean = Double(monitor.signals.reduce(0, +)) / Double(monitor.signals.count)
            add(weakest < -80 ? .warning : .passed, "Signal",
                "\(Text.number(mean)) dBm on average, \(weakest) dBm at its weakest."
                    + (weakest < -80 ? " Move the Mac closer to the trainer." : ""))
        } else {
            add(.information, "Signal", "No strength was reported.")
        }
    }

    // MARK: ERG

    private func checkErg() async throws {
        guard session.profile?.supports(.power) != false else {
            throw Failure(title: "Target power", detail: "The trainer says it does not support ERG mode.")
        }
        let range = session.profile?.powerRange ?? 0...2000
        func allowed(_ watts: Int) -> Int { min(max(watts, range.lowerBound), range.upperBound) }
        let targets = [options.lowPower, options.highPower, options.lowPower].map(allowed)
        let duration = options.stepDuration

        try await takeControl()
        // Pedaling starts on a flat road: a trainer in ERG holds full power even from a standstill.
        _ = try await command(.flatRoad)
        try await waitForPedaling()

        for (index, target) in targets.enumerated() {
            instruction = "Holding \(target) W. Keep pedaling at a steady cadence."
            let start = session.now
            let outcome = await session.send(.mode(.erg(watts: target)))
            try Task.checkCancellation()
            try requireLink()
            guard outcome.succeeded else {
                throw Failure(title: "\(target) W", detail: "\(outcome.text.capitalizedFirst).")
            }
            while session.now - start < duration {
                progress = (Double(index) + (session.now - start) / duration) / Double(targets.count)
                try await wait(min(0.25, max(duration - (session.now - start), 0.001)))
                if hasStoppedPedaling(since: start) {
                    throw Failure(title: "\(target) W", detail: "You stopped pedaling, so the check "
                        + "ended and the trainer went back to a flat road.")
                }
            }
            judge(target: target, start: start)
        }
        add(.information, "What This Shows", "How the trainer follows a target by its own readings. "
            + "Whether those are right takes a power meter to tell.")
    }

    private func judge(target: Int, start: TimeInterval) {
        guard let response = StepResponse(samples: session.samples, target: Double(target), start: start)
        else {
            add(.failed, "\(target) W", "Too few power readings arrived to judge.")
            return
        }
        let error = response.average - Double(target)
        let percent = target == 0 ? 0 : error / Double(target) * 100
        let settled = response.settledAfter.map { "Settled after \(Text.seconds($0))" } ?? "Never settled"
        let average = "averaged \(Text.number(response.average)) W "
            + "(\(percent >= 0 ? "+" : "−")\(Text.number(abs(percent), digits: 1)) %), "
            + "varying by ±\(Text.number(response.deviation)) W"
        let drops = response.drops == 0 ? ""
            : " The power fell below 80 % of the target \(response.drops == 1 ? "once" : "\(response.drops) times")."
        let verdict: Verdict =
            if response.settledAfter == nil || (abs(percent) > 10 && abs(error) > 10) {
                .failed
            } else if response.settledAfter ?? 0 > 10 || response.drops > 0
                        || (abs(percent) > 5 && abs(error) > 5) {
                .warning
            } else {
                .passed
            }
        add(verdict, "\(target) W", "\(settled), \(average).\(drops)")
    }

    private func recent(_ seconds: TimeInterval) -> ArraySlice<Sample> {
        session.samples.suffix(while: { $0.time >= session.now - seconds })
    }

    private func waitForPedaling() async throws {
        instruction = "Start pedaling, at 60 rpm or more."
        let deadline = session.now + 60
        while session.now < deadline {
            try await wait(0.25)
            let samples = recent(3)
            if let first = samples.first, session.now - first.time > 2,
               samples.allSatisfy({ ($0.cadence ?? 60) >= 60 && $0.power > 20 }) { return }
        }
        throw Failure(title: "Pedaling", detail: "Nobody pedaled at 60 rpm or more within a minute.")
    }

    /// Readings of 0 rpm come for moments at low cadence, so one is not enough. Grinding on at a
    /// very low cadence ends the check too: ERG only gets heavier as it falls.
    private func hasStoppedPedaling(since start: TimeInterval) -> Bool {
        func all(_ seconds: TimeInterval, _ isLow: (Sample) -> Bool) -> Bool {
            guard session.now - start >= seconds else { return false }
            let samples = recent(seconds)
            return samples.count >= 2 && samples.allSatisfy(isLow)
        }
        return all(3) { ($0.cadence ?? 0) < 40 && $0.power < 40 }
            || all(6) { ($0.cadence ?? 90) < 40 }
    }

    // MARK: Reconnection

    private func checkReconnection() async throws {
        let options = options
        let cycles = max(options.cycles, 1)
        add(.information, "Release", "From \(options.load.title), connected for "
            + "\(Text.seconds(options.releasePause, digits: 0)) afterwards.")
        for cycle in 1...cycles {
            let title = "Round \(cycle)"
            progress = Double(cycle - 1) / Double(cycles)
            instruction = "Round \(cycle) of \(cycles): setting \(options.load.title)…"
            try await takeControl()
            let outcome = try await command(options.load.command)
            guard outcome.succeeded else {
                throw Failure(title: title, detail: "\(options.load.title): \(outcome.text).")
            }
            try await wait(2)

            instruction = "Round \(cycle) of \(cycles): disconnecting…"
            await session.disconnect(pause: options.releasePause)
            // Long enough for the trainer to be free again.
            try await session.wait(5)

            instruction = "Round \(cycle) of \(cycles): connecting again…"
            let start = session.now
            session.connectAgain()
            guard try await session.waitUntilReady(within: 60) else {
                await session.disconnect()
                throw Failure(title: title, detail: "The trainer did not connect again within a minute.")
            }
            let took = Text.seconds((session.readyAt ?? session.now) - start)

            // Asked more than once, as a busy trainer may give in: the app does the same.
            var last = CommandOutcome.noReply
            var requests = 0
            while requests < 4, !last.succeeded {
                if requests > 0 {
                    instruction = "Control refused. Asking again…"
                    try await wait(5)
                }
                requests += 1
                last = try await command(.requestControl)
            }
            guard last.succeeded else {
                throw Failure(title: title, detail: "Ready after \(took), but control was not given in "
                    + "\(requests) requests (\(last.text)). Unplug the trainer's power for 10 s.")
            }
            add(requests == 1 ? .passed : .warning, title, "Ready after \(took), control given "
                + (requests == 1 ? "at once." : "at request \(requests)."))
        }
    }
}

extension Array {
    /// The elements at the end that all meet a condition.
    fileprivate func suffix(while condition: (Element) -> Bool) -> ArraySlice<Element> {
        var start = endIndex
        while start > startIndex, condition(self[start - 1]) { start -= 1 }
        return self[start...]
    }
}

extension String {
    fileprivate var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
