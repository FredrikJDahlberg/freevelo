@preconcurrency import CoreBluetooth
import Observation
import VeloCore

/// Finds and reads a heart rate strap.
@MainActor @Observable
final class HeartRateConnection: NSObject, DeviceConnection {
    private(set) var state = DeviceState.idle
    private(set) var found: [FoundDevice] = []
    private(set) var message: String?

    private static let heartRateService = CBUUID(string: "180D")
    private static let measurement = CBUUID(string: "2A37")
    /// Readings older than this are not shown.
    private static let staleAfter: TimeInterval = 5

    @ObservationIgnored private var central: CBCentralManager?
    @ObservationIgnored private var peripheral: CBPeripheral?
    @ObservationIgnored private var wantsScan = false
    /// Straps let go of whose disconnection is not yet done, with the task that waits for it.
    @ObservationIgnored private var releases: [UUID: Task<Void, Never>] = [:]
    /// The device to connect to once Bluetooth is on.
    @ObservationIgnored private var awaited: AwaitedDevice?
    /// The remembered device, searched for because Bluetooth no longer knows it.
    @ObservationIgnored private var sought: AwaitedDevice?
    @ObservationIgnored private let memory = RememberedDevice(key: "rememberedHeartRateStrap")
    @ObservationIgnored private var latest: (bpm: Int, at: TimeInterval)?

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    /// The current heart rate, or `nil` if there is no recent reading.
    func reading() -> Int? {
        guard let latest, now - latest.at < Self.staleAfter else { return nil }
        return latest.bpm
    }

    var isRemembered: Bool { memory.saved != nil }

    func connectRemembered() {
        guard state == .idle, let saved = memory.saved else { return }
        message = nil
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
        if let central {
            bluetoothChanged(central)
        } else {
            // The delegate starts the scan once Bluetooth is ready.
            central = CBCentralManager(delegate: self, queue: nil)
        }
    }

    func stopScan() {
        wantsScan = false
        // A search for the remembered strap goes on.
        if sought == nil { central?.stopScan() }
        if state == .scanning { state = .idle }
    }

    func connect(_ device: FoundDevice) {
        stopScan()
        state = .connecting(device.name)
        start(device.peripheral)
    }

    private func start(_ strap: CBPeripheral) {
        peripheral = strap
        // One still being disconnected is connected when that is done, or the disconnection
        // would drop the new connection.
        guard releases[strap.identifier] == nil else { return }
        strap.delegate = self
        central?.connect(strap)
    }

    func disconnect() {
        awaited = nil
        stopSeeking()
        if let peripheral, releases[peripheral.identifier] == nil {
            central?.cancelPeripheralConnection(peripheral)
            releases[peripheral.identifier] = Task { [weak self] in
                // In case no word of the disconnection comes, as when it was never connected.
                guard (try? await Task.sleep(for: .seconds(1))) != nil else { return }
                self?.finishRelease(of: peripheral)
            }
        }
        forget()
        state = .idle
        message = nil
    }

    private func finishRelease(of released: CBPeripheral) {
        let id = released.identifier
        guard let task = releases.removeValue(forKey: id) else { return }
        task.cancel()
        guard let peripheral, peripheral.identifier == id else { return }
        // It has been asked for again meanwhile.
        start(peripheral)
    }

    private func stopSeeking() {
        guard sought != nil else { return }
        sought = nil
        if !wantsScan, central?.state == .poweredOn { central?.stopScan() }
    }

    private func connectAwaited(_ central: CBCentralManager) {
        guard let target = awaited else { return }
        awaited = nil
        guard let known = central.retrievePeripherals(withIdentifiers: [target.id]).first else {
            // Bluetooth has forgotten it, so it is looked for among the straps in range.
            if message != nil { message = "Searching for \(target.name)…" }
            sought = target
            central.scanForPeripherals(withServices: [Self.heartRateService])
            return
        }
        if message != nil { message = "Reconnecting to \(target.name)…" }
        start(known)
    }

    /// Bluetooth has gone, and every device object with it. A device in use is waited for;
    /// a search is given up.
    private func suspend() {
        for task in releases.values { task.cancel() }
        releases = [:]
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
            central?.connect(device)
        }
    }

    private func bluetoothChanged(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            connectAwaited(central)
            guard wantsScan else { return }
            // A strap that another app on this Mac is using may no longer advertise.
            for known in central.retrieveConnectedPeripherals(
                withServices: [Self.heartRateService]) {
                add(known)
            }
            central.scanForPeripherals(withServices: [Self.heartRateService])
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

    private func add(_ peripheral: CBPeripheral) {
        if !found.contains(where: { $0.id == peripheral.identifier }) {
            found.append(FoundDevice(peripheral: peripheral))
        }
    }

    private func forget() {
        latest = nil
        peripheral?.delegate = nil
        peripheral = nil
    }

    private func fail(_ text: String) {
        disconnect()
        wantsScan = false
        found = []
        message = text
    }
}

// The manager is created with a nil queue, so all callbacks arrive on the main thread.
extension HeartRateConnection: @preconcurrency CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if state != .idle { bluetoothChanged(central) }
    }

    func centralManager(
        _ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any], rssi RSSI: NSNumber
    ) {
        if let sought, peripheral.identifier == sought.id {
            stopSeeking()
            start(peripheral)
            return
        }
        add(peripheral)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral === self.peripheral, releases[peripheral.identifier] == nil
        else { return }
        peripheral.discoverServices([Self.heartRateService])
    }

    func centralManager(
        _ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?
    ) {
        if releases[peripheral.identifier] != nil {
            finishRelease(of: peripheral)
            return
        }
        guard peripheral === self.peripheral else { return }
        // A strap that has connected before is not given up on. An attempt fails, for example,
        // when Bluetooth is on its way off: the strap drops before the change is reported.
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
        if releases[peripheral.identifier] != nil {
            finishRelease(of: peripheral)
            return
        }
        // With Bluetooth off, the change of its state takes care of reconnecting.
        guard peripheral === self.peripheral, central.state == .poweredOn else { return }
        latest = nil
        let name = peripheral.name ?? "Heart rate strap"
        state = .connecting(name)
        message = "\(name) disconnected. Reconnecting…"
        // This request stays pending until the strap is back or the user cancels.
        central.connect(peripheral)
    }
}

extension HeartRateConnection: @preconcurrency CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral === self.peripheral else { return }
        guard error == nil,
              let service = peripheral.services?.first(where: { $0.uuid == Self.heartRateService })
        else {
            fail("The device has no heart rate service.")
            return
        }
        peripheral.discoverCharacteristics([Self.measurement], for: service)
    }

    func peripheral(
        _ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService,
        error: Error?
    ) {
        guard peripheral === self.peripheral else { return }
        guard let measurement = service.characteristics?
            .first(where: { $0.uuid == Self.measurement })
        else {
            fail("The device does not report heart rate.")
            return
        }
        peripheral.setNotifyValue(true, for: measurement)
    }

    func peripheral(
        _ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        guard peripheral === self.peripheral else { return }
        if let error {
            fail("Could not read heart rate: \(error.localizedDescription)")
            return
        }
        message = nil
        let name = peripheral.name ?? "Heart rate strap"
        memory.save(id: peripheral.identifier, name: name)
        state = .connected(name)
    }

    func peripheral(
        _ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        guard peripheral === self.peripheral, error == nil, let data = characteristic.value
        else { return }
        if let bpm = HeartRate.parse(data) {
            latest = (bpm, now)
        } else {
            // The strap says it has no reading, for example because it lost skin contact.
            latest = nil
        }
    }
}
