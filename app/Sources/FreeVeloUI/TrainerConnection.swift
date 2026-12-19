@preconcurrency import CoreBluetooth
import Observation
import VeloCore

/// Finds, connects to and controls an FTMS smart trainer.
@MainActor @Observable
final class TrainerConnection: NSObject, DeviceConnection {
    private(set) var state = DeviceState.idle
    private(set) var found: [FoundDevice] = []
    /// The latest problem, for display.
    private(set) var message: String?

    private static let fitnessMachine = CBUUID(string: "1826")
    private static let indoorBikeData = CBUUID(string: "2AD2")
    private static let controlPoint = CBUUID(string: "2AD9")
    // Read or watched only for the log.
    private static let machineFeature = CBUUID(string: "2ACC")
    private static let powerRange = CBUUID(string: "2AD8")
    private static let machineStatus = CBUUID(string: "2ADA")
    private static let cyclingPower = CBUUID(string: "1818")
    private static let cyclingPowerMeasurement = CBUUID(string: "2A63")
    /// Read only for the log: firmware, model and the like.
    private static let deviceInformation = CBUUID(string: "180A")
    /// Readings older than this count as zero.
    private static let staleAfter: TimeInterval = 3
    /// A trainer that has sent nothing for longer than this is not responding.
    private static let respondingWithin: TimeInterval = 1.5
    /// How long a trainer being released is given to answer a command, which may have to wait
    /// behind a step of `later`. The pause should not begin before the answer.
    private static let releaseReplyTimeout: TimeInterval = 2
    /// How long a released trainer stays connected after its reply, before disconnecting.
    private static let releasePause = Duration.seconds(3)
    /// How many times in a row setting up a remembered trainer may fail before it is given up.
    private static let setupAttempts = 5
    /// How often the signal strength of a connected trainer is read, for the log.
    private static let signalInterval: TimeInterval = 2

    @ObservationIgnored private var central: CBCentralManager?
    @ObservationIgnored private var peripheral: CBPeripheral?
    @ObservationIgnored private var control: CBCharacteristic?
    @ObservationIgnored private var controller = TrainerController()
    @ObservationIgnored private var wantsScan = false
    /// Trainers let go of whose release is not yet done, with the task doing it.
    @ObservationIgnored private var releases: [UUID: Task<Void, Never>] = [:]
    /// Trainers being released that still owe a reply on the control point.
    @ObservationIgnored private var owedReplies: Set<UUID> = []
    /// The device to connect to once Bluetooth is on.
    @ObservationIgnored private var awaited: AwaitedDevice?
    /// The remembered device, searched for because Bluetooth no longer knows it.
    @ObservationIgnored private var sought: AwaitedDevice?
    /// The trainer that dropped and is waited for with a scan as well as a pending connection:
    /// a pending connection alone can take tens of seconds to notice it advertising again.
    @ObservationIgnored private var rescanning: UUID?
    /// Set when a failed setup is broken off, so that the disconnection does not reconnect at
    /// once: `retry` does, after a moment.
    @ObservationIgnored private var isRestarting = false
    @ObservationIgnored private var setupFailures = 0
    @ObservationIgnored private let memory = RememberedDevice(key: "rememberedTrainer")
    @ObservationIgnored private var power: (value: Int, at: TimeInterval)?
    @ObservationIgnored private var cadence: (value: Double, at: TimeInterval)?
    @ObservationIgnored private var heartRate: (value: Int, at: TimeInterval)?

    @ObservationIgnored private let log: TrainerLog
    @ObservationIgnored private var bikeDataSampler = PacketSampler()
    @ObservationIgnored private var cyclingPowerSampler = PacketSampler()
    /// What can wait until the trainer is under control: the sooner it is, the sooner a ride
    /// goes on after a lost connection.
    private enum LaterStep: Equatable {
        case explore(CBService)
        case read(CBCharacteristic)
        case listen(CBCharacteristic)
    }
    @ObservationIgnored private var later = DeferredWork<LaterStep>()
    /// When the signal strength was last asked for.
    @ObservationIgnored private var signalReadAt: TimeInterval?
    /// The operation sent last, until its reply comes.
    @ObservationIgnored private var awaitingReply: String?

    /// Called after each power, cadence or heart rate reading arrives. The iPad app uses it to
    /// keep the ride going in the background, where its timer is not run.
    @ObservationIgnored var onReading: (@MainActor () -> Void)?

    init(log: TrainerLog) {
        self.log = log
        super.init()
    }

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    func readings() -> (power: Int, cadence: Int, heartRate: Int?) {
        func fresh<T>(_ reading: (value: T, at: TimeInterval)?) -> T? {
            guard let reading, now - reading.at < Self.staleAfter else { return nil }
            return reading.value
        }
        return (fresh(power) ?? 0, Int((fresh(cadence) ?? 0).rounded()), fresh(heartRate))
    }

    /// False while the trainer has sent no power or cadence for a moment, so that its zero
    /// readings then are not taken for the rider stopping.
    var isResponding: Bool {
        guard let latest = [power?.at, cadence?.at].compactMap({ $0 }).max() else { return false }
        return now - latest < Self.respondingWithin
    }

    var isRemembered: Bool { memory.saved != nil }

    func connectRemembered() {
        guard state == .idle, let saved = memory.saved else { return }
        message = nil
        setupFailures = 0
        awaited = AwaitedDevice(id: saved.id, name: saved.name)
        state = .connecting(saved.name)
        if let central {
            bluetoothChanged(central)
        } else {
            central = CBCentralManager(delegate: self, queue: nil)
        }
    }

    func dismissMessage() {
        message = nil
    }

    func forgetDevice() {
        memory.clear()
        disconnect()
    }

    func startScan() {
        guard state == .idle || state == .scanning else { return }
        message = nil
        found = []
        wantsScan = true
        state = .scanning
        log.write("Searching for trainers")
        if let central {
            bluetoothChanged(central)
        } else {
            // Creating the manager asks for Bluetooth permission; the delegate then scans.
            central = CBCentralManager(delegate: self, queue: nil)
        }
    }

    func stopScan() {
        wantsScan = false
        // A search for the remembered trainer goes on.
        if sought == nil, rescanning == nil { central?.stopScan() }
        if state == .scanning { state = .idle }
    }

    func connect(_ trainer: FoundDevice) {
        stopScan()
        setupFailures = 0
        state = .connecting(trainer.name)
        start(trainer.peripheral)
    }

    private func start(_ trainer: CBPeripheral) {
        peripheral = trainer
        // One still being released is connected when that is done, or the release would drop
        // the new connection.
        guard releases[trainer.identifier] == nil else { return }
        log.write("Connecting to \(describe(trainer))")
        trainer.delegate = self
        central?.connect(trainer)
    }

    private func finishRelease(of released: CBPeripheral) {
        let id = released.identifier
        guard let task = releases.removeValue(forKey: id) else { return }
        task.cancel()
        owedReplies.remove(id)
        released.delegate = nil
        guard let peripheral, peripheral.identifier == id else { return }
        // It has been asked for again meanwhile.
        start(peripheral)
    }

    /// Releases the trainer to a flat road and disconnects.
    func disconnect() {
        awaited = nil
        stopSeeking()
        stopRescanning()
        guard let peripheral else {
            if case .connecting = state { state = .idle }
            message = nil
            return
        }
        let id = peripheral.identifier
        // A trainer waiting for its release to finish has nothing more to let go of.
        guard releases[id] == nil else {
            forget()
            state = .idle
            message = nil
            return
        }
        log.write("Disconnecting from \(describe(peripheral))")
        // One command at a time: a reply still due is waited for before the release is sent.
        if controller.isAwaitingReply(now: now) { owedReplies.insert(id) }
        let control = control
        releases[id] = Task { [weak self] in
            await self?.release(peripheral, control: control)
        }
        // The delegate stays while the release goes on, to hear the trainer's replies.
        forget()
        state = .idle
        message = nil
    }

    /// Sets the trainer to a flat road once it has answered any command in flight, and
    /// disconnects after a pause. A Flux 2 disconnected without one has gone on to refuse
    /// control until its power was cut.
    private func release(_ trainer: CBPeripheral, control: CBCharacteristic?) async {
        let id = trainer.identifier
        do {
            try await waitForReply(from: id)
            if let control {
                let flatRoad = TrainerMode.simulation(grade: 0).command
                log.write("Send \(FTMSText.command(flatRoad)) to release the trainer "
                    + "[\(FTMSText.hex(flatRoad))]")
                owedReplies.insert(id)
                trainer.writeValue(flatRoad, for: control, type: .withResponse)
                try await waitForReply(from: id)
                try await Task.sleep(for: Self.releasePause)
            }
            central?.cancelPeripheralConnection(trainer)
            // In case no word of the disconnection comes, as when it was never connected.
            try await Task.sleep(for: .seconds(1))
        } catch {
            // Bluetooth went off, or the disconnection has been reported.
            return
        }
        finishRelease(of: trainer)
    }

    /// Waits until a trainer being released has replied, or the reply is too late to wait for.
    private func waitForReply(from id: UUID) async throws {
        try Task.checkCancellation()
        let deadline = now + Self.releaseReplyTimeout
        while owedReplies.contains(id) && now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        if owedReplies.remove(id) != nil { log.write("No reply while releasing") }
    }

    /// Waits until every trainer let go of has been released, or `limit` seconds have passed.
    func finishReleasing(within limit: TimeInterval) async {
        let deadline = now + limit
        while !releases.isEmpty && now < deadline {
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    /// Sends whatever is needed to reach `mode`. Call several times a second.
    func apply(_ mode: TrainerMode) {
        controller.desired = mode
        guard isConnected, let peripheral, let control else { return }
        readSignal(of: peripheral)
        if let command = controller.nextCommand(now: now) {
            logCommand(command)
            peripheral.writeValue(command, for: control, type: .withResponse)
        } else if !controller.isAwaitingReply(now: now) {
            doLaterStep(on: peripheral)
        }
    }

    private func doLaterStep(on trainer: CBPeripheral) {
        switch later.next(isControlled: controller.applied != nil, now: now) {
        case .explore(let service): trainer.discoverCharacteristics(nil, for: service)
        case .read(let characteristic): trainer.readValue(for: characteristic)
        case .listen(let characteristic): trainer.setNotifyValue(true, for: characteristic)
        case nil: break
        }
    }

    /// Asks for the signal strength every so often, so that the log shows what it was before a
    /// connection was lost.
    private func readSignal(of trainer: CBPeripheral) {
        if let signalReadAt, now - signalReadAt < Self.signalInterval { return }
        signalReadAt = now
        trainer.readRSSI()
    }

    private func logCommand(_ command: Data) {
        if let awaitingReply { log.write("No reply yet to: \(awaitingReply)") }
        let text = FTMSText.command(command)
        awaitingReply = text
        log.write("Send \(text) [\(FTMSText.hex(command))]")
    }

    private func describe(_ device: CBPeripheral) -> String {
        "\(device.name ?? "unnamed device") (\(device.identifier))"
    }

    /// The error's text, with its code: CoreBluetooth names few of the codes a trainer may use.
    private func describe(_ error: Error?) -> String {
        guard let error else { return "" }
        let code = (error as NSError).code
        let detail = (error as NSError).domain == CBATTError.errorDomain
            ? String(format: "ATT error 0x%02X", code)
            : "\((error as NSError).domain) \(code)"
        return ": \(error.localizedDescription) (\(detail))"
    }

    private func connectAwaited(_ central: CBCentralManager) {
        guard let target = awaited else { return }
        awaited = nil
        guard let known = central.retrievePeripherals(withIdentifiers: [target.id]).first else {
            // Bluetooth has forgotten it, so it is looked for among the trainers in range.
            log.write("Searching for \(target.name)")
            if message != nil { message = "Searching for \(target.name)…" }
            sought = target
            central.scanForPeripherals(withServices: [Self.fitnessMachine])
            return
        }
        if message != nil { message = "Reconnecting to \(target.name)…" }
        start(known)
    }

    private func stopSeeking() {
        guard sought != nil else { return }
        sought = nil
        if !wantsScan, rescanning == nil, central?.state == .poweredOn { central?.stopScan() }
    }

    private func stopRescanning() {
        guard rescanning != nil else { return }
        rescanning = nil
        if !wantsScan, sought == nil, central?.state == .poweredOn { central?.stopScan() }
    }

    /// Bluetooth has gone, and every device object with it. A device in use is waited for;
    /// a search is given up.
    private func suspend() {
        for task in releases.values { task.cancel() }
        releases = [:]
        owedReplies = []
        if let sought {
            awaited = sought
            self.sought = nil
        } else if let peripheral, case .connecting(let name) = state {
            awaited = AwaitedDevice(id: peripheral.identifier, name: name)
        } else if let peripheral, case .connected(let name) = state {
            awaited = AwaitedDevice(id: peripheral.identifier, name: name)
        }
        guard let awaited else {
            fail("Bluetooth is off.")
            return
        }
        forget()
        state = .connecting(awaited.name)
        message = bluetoothOffMessage
    }

    /// Tries again shortly, unless the attempt has been abandoned or Bluetooth is no longer on.
    private func retry(_ device: CBPeripheral) {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard let self, peripheral === device, central?.state == .poweredOn else { return }
            isRestarting = false
            central?.connect(device)
        }
    }

    /// Setting up the connection went wrong. A remembered trainer is connected again after a
    /// moment, since it may simply have dropped meanwhile; any other is given up.
    private func setupFailed(_ text: String, error: Error?, on trainer: CBPeripheral) {
        guard error != nil, memory.saved?.id == trainer.identifier,
              setupFailures < Self.setupAttempts
        else {
            fail(text + describe(error))
            return
        }
        setupFailures += 1
        log.write("\(text)\(describe(error)). Connecting again")
        clearReadings()
        let name = trainer.name ?? "Trainer"
        state = .connecting(name)
        message = "Reconnecting to \(name)…"
        isRestarting = true
        central?.cancelPeripheralConnection(trainer)
        retry(trainer)
    }

    private func bluetoothChanged(_ central: CBCentralManager) {
        let name = switch central.state {
        case .poweredOn: "on"
        case .poweredOff: "off"
        case .resetting: "restarting"
        case .unauthorized: "not authorized"
        case .unsupported: "not supported"
        default: "unknown"
        }
        log.write("Bluetooth is \(name)")
        switch central.state {
        case .poweredOn:
            connectAwaited(central)
            if wantsScan { central.scanForPeripherals(withServices: [Self.fitnessMachine]) }
        case .poweredOff, .resetting:
            suspend()
        case .unauthorized:
            fail("Bluetooth access is denied. Allow it in System Settings › Privacy & Security.")
        case .unsupported:
            fail("This Mac does not support Bluetooth LE.")
        default:
            break
        }
    }

    private func clearReadings() {
        control = nil
        power = nil
        cadence = nil
        heartRate = nil
        controller.reset()
        later = DeferredWork()
        awaitingReply = nil
        signalReadAt = nil
        bikeDataSampler = PacketSampler()
        cyclingPowerSampler = PacketSampler()
    }

    private func forget() {
        clearReadings()
        // A trainer being released keeps its delegate until the release is done.
        if let peripheral, releases[peripheral.identifier] == nil { peripheral.delegate = nil }
        peripheral = nil
        isRestarting = false
        stopRescanning()
    }

    private func fail(_ text: String) {
        log.write("Given up: \(text)")
        if let peripheral, releases[peripheral.identifier] == nil {
            central?.cancelPeripheralConnection(peripheral)
        }
        forget()
        wantsScan = false
        stopSeeking()
        awaited = nil
        found = []
        state = .idle
        message = text
    }
}

// The manager is created with a nil queue, so all callbacks arrive on the main thread.
extension TrainerConnection: @preconcurrency CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        // Stay quiet if Bluetooth changes while nothing is using it.
        if state != .idle { bluetoothChanged(central) }
    }

    func centralManager(
        _ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any], rssi RSSI: NSNumber
    ) {
        if let sought, peripheral.identifier == sought.id {
            log.write("Found \(describe(peripheral)), signal \(RSSI) dBm")
            stopSeeking()
            start(peripheral)
            return
        }
        if peripheral.identifier == rescanning {
            log.write("Seen advertising again, signal \(RSSI) dBm. Connecting")
            central.connect(peripheral)
            return
        }
        if !found.contains(where: { $0.id == peripheral.identifier }) {
            log.write("Found \(describe(peripheral)), signal \(RSSI) dBm")
            found.append(FoundDevice(peripheral: peripheral))
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral === self.peripheral, releases[peripheral.identifier] == nil
        else { return }
        stopRescanning()
        log.write("Connected, looking for services")
        // All services, so that the log shows what the trainer offers. Only the fitness machine,
        // cycling power and device information services are used. Naming them all takes a Flux 2
        // about a second; it is their characteristics that take long.
        peripheral.discoverServices(nil)
    }

    func centralManager(
        _ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?
    ) {
        log.write("Could not connect to \(describe(peripheral))\(describe(error))")
        if releases[peripheral.identifier] != nil {
            finishRelease(of: peripheral)
            return
        }
        guard peripheral === self.peripheral else { return }
        // A trainer that has connected before is not given up on. An attempt fails, for example,
        // when Bluetooth is on its way off: the trainer drops before the change is reported.
        if memory.saved?.id == peripheral.identifier {
            retry(peripheral)
        } else {
            fail("Could not connect: \(error?.localizedDescription ?? "unknown error")")
        }
    }

    func centralManager(
        _ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral,
        error: Error?
    ) {
        log.write("Disconnected from \(describe(peripheral))\(describe(error))")
        if releases[peripheral.identifier] != nil {
            finishRelease(of: peripheral)
            return
        }
        // With Bluetooth off, the change of its state takes care of reconnecting.
        guard peripheral === self.peripheral, central.state == .poweredOn else { return }
        // A setup broken off is tried again by `retry`, after a moment.
        guard !isRestarting else {
            isRestarting = false
            return
        }
        clearReadings()
        let name = peripheral.name ?? "Trainer"
        state = .connecting(name)
        message = "\(name) disconnected. Reconnecting…"
        // This request stays pending until the trainer is back or the user cancels. A scan
        // goes with it, which finds the trainer sooner than the pending request does.
        log.write("Reconnecting: connection requested, scanning for \(name)")
        rescanning = peripheral.identifier
        central.connect(peripheral)
        central.scanForPeripherals(withServices: [Self.fitnessMachine])
    }
}

extension TrainerConnection: @preconcurrency CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral === self.peripheral else { return }
        let services = peripheral.services ?? []
        log.write("Services: \(services.map(\.uuid.uuidString).joined(separator: ", "))"
            + describe(error))
        if error != nil {
            setupFailed("Could not read the trainer's services", error: error, on: peripheral)
            return
        }
        guard let machine = services.first(where: { $0.uuid == Self.fitnessMachine }) else {
            fail("The device has no fitness machine service.")
            return
        }
        // A trainer takes seconds to go through them all, so only the one needed for control is
        // asked about now. Power comes from the next on some trainers, and the rest is for the log.
        peripheral.discoverCharacteristics(nil, for: machine)
        for service in services where service.uuid == Self.cyclingPower {
            later.add(.explore(service))
        }
        for service in services
        where service.uuid != Self.cyclingPower && service.uuid != Self.fitnessMachine {
            later.add(.explore(service))
        }
    }

    func peripheral(
        _ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService,
        error: Error?
    ) {
        guard peripheral === self.peripheral else { return }
        later.finished(.explore(service))
        let characteristics = service.characteristics ?? []
        log.write("Service \(service.uuid.uuidString) has "
            + characteristics.map { "\($0.uuid.uuidString) (\($0.properties.names))" }
                .joined(separator: ", ") + describe(error))
        if service.uuid == Self.deviceInformation {
            for characteristic in characteristics where characteristic.properties.contains(.read) {
                later.add(.read(characteristic))
            }
        }
        for characteristic in characteristics {
            switch characteristic.uuid {
            case Self.machineFeature, Self.powerRange:
                later.add(.read(characteristic))
            case Self.cyclingPowerMeasurement:
                later.addFirst(.listen(characteristic))
            case Self.machineStatus, Self.indoorBikeData:
                peripheral.setNotifyValue(true, for: characteristic)
            case Self.controlPoint:
                control = characteristic
                peripheral.setNotifyValue(true, for: characteristic)
            default:
                break
            }
        }
        guard service.uuid == Self.fitnessMachine, control == nil else { return }
        if error != nil {
            setupFailed("Could not read the trainer's features", error: error, on: peripheral)
        } else {
            fail("The trainer cannot be controlled (no control point).")
        }
    }

    func peripheral(
        _ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        guard peripheral === self.peripheral else { return }
        later.finished(.listen(characteristic))
        log.write("Notifications from \(characteristic.uuid.uuidString) "
            + (characteristic.isNotifying ? "on" : "off") + describe(error))
        guard characteristic.uuid == Self.controlPoint else { return }
        if error != nil {
            setupFailed("Could not control the trainer", error: error, on: peripheral)
            return
        }
        // Commands may be sent once their responses can be received.
        setupFailures = 0
        message = nil
        let name = peripheral.name ?? "Trainer"
        memory.save(id: peripheral.identifier, name: name)
        later.connected(now: now)
        state = .connected(name)
    }

    func peripheral(
        _ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        if releases[peripheral.identifier] != nil {
            guard characteristic.uuid == Self.controlPoint else { return }
            let reply = characteristic.value.map {
                "\(FTMSText.response($0)) [\(FTMSText.hex($0))]"
            } ?? "none"
            log.write("Reply while releasing: \(reply)\(describe(error))")
            owedReplies.remove(peripheral.identifier)
            return
        }
        guard peripheral === self.peripheral else { return }
        later.finished(.read(characteristic))
        guard error == nil, let data = characteristic.value else {
            log.write("No value from \(characteristic.uuid.uuidString)\(describe(error))")
            return
        }
        switch characteristic.uuid {
        case Self.machineFeature:
            log.write("Trainer \(FTMSText.features(data)) [\(FTMSText.hex(data))]")
        case Self.powerRange:
            log.write("Trainer power range \(FTMSText.powerRange(data)) [\(FTMSText.hex(data))]")
        case Self.machineStatus:
            log.write("Trainer status: \(FTMSText.status(data)) [\(FTMSText.hex(data))]")
            controller.handleStatus(data, now: now)
            if let problem = controller.problem { message = problem }
        case Self.indoorBikeData:
            let bike = BikeData.parse(data)
            if bikeDataSampler.shouldLog(data, now: now) {
                let read = bike.map {
                    "power \($0.power.map(String.init) ?? "-"), "
                        + "cadence \($0.cadence.map { String($0) } ?? "-"), "
                        + "heart rate \($0.heartRate.map(String.init) ?? "-")"
                } ?? "unreadable"
                log.write("Bike data: \(read) [\(FTMSText.hex(data))]")
            }
            guard let bike else { return }
            if let value = bike.power { power = (value, now) }
            if let value = bike.cadence { cadence = (value, now) }
            if let value = bike.heartRate { heartRate = (value, now) }
            onReading?()
        case Self.cyclingPowerMeasurement:
            let value = BikeData.parseCyclingPower(data)
            if cyclingPowerSampler.shouldLog(data, now: now) {
                log.write("Cycling power: \(value.map(String.init) ?? "unreadable") "
                    + "[\(FTMSText.hex(data))]")
            }
            if let value {
                power = (value, now)
                onReading?()
            }
        case Self.controlPoint:
            log.write("Reply \(FTMSText.response(data)) [\(FTMSText.hex(data))]")
            awaitingReply = nil
            controller.handleResponse(data)
            // Cleared again once the trainer accepts a command.
            message = controller.problem
        default:
            if characteristic.service?.uuid == Self.deviceInformation {
                log.write("Device information, "
                    + FTMSText.deviceInformation(characteristic.uuid.uuidString, data))
            }
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didReadRSSI RSSI: NSNumber, error: Error?) {
        guard peripheral === self.peripheral else { return }
        // 127 stands for a strength that could not be read.
        if error == nil, RSSI.intValue != 127 {
            log.write("Signal \(RSSI) dBm")
        } else {
            log.write("No signal strength\(describe(error))")
        }
    }

    func peripheral(
        _ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?
    ) {
        if releases[peripheral.identifier] != nil {
            guard let error else { return }
            log.write("Write failed while releasing\(describe(error))")
            owedReplies.remove(peripheral.identifier)
            return
        }
        guard peripheral === self.peripheral, let error else { return }
        log.write("Write failed\(describe(error))")
        awaitingReply = nil
        controller.writeFailed(error.localizedDescription)
        message = controller.problem
    }
}

extension CBCharacteristicProperties {
    /// What can be done with a characteristic, for the log.
    fileprivate var names: String {
        let known: [(CBCharacteristicProperties, String)] = [
            (.read, "read"), (.write, "write"), (.writeWithoutResponse, "write without reply"),
            (.notify, "notify"), (.indicate, "indicate"),
        ]
        return known.filter { contains($0.0) }.map(\.1).joined(separator: " ")
    }
}
