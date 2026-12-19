@preconcurrency import CoreBluetooth
import DiagnosticsCore
import Observation

/// Finds trainers over Bluetooth, and passes on what happens to their connections.
@MainActor @Observable
final class BluetoothCenter: NSObject {
    struct Found: Identifiable {
        let id: UUID
        let name: String
        var signal: Int?
        /// Found through a connection that another app on this Mac has.
        var isInUse: Bool
    }

    private(set) var found: [Found] = []
    private(set) var isSearching = false
    private(set) var problem: String?

    @ObservationIgnored private var central: CBCentralManager?
    @ObservationIgnored private var trainers: [UUID: BluetoothTrainer] = [:]

    static let fitnessMachine = CBUUID(string: GATT.fitnessMachine)

    func search() {
        found = []
        problem = nil
        isSearching = true
        if let central {
            stateChanged(central)
        } else {
            // Creating the manager asks for Bluetooth permission; the delegate then searches.
            central = CBCentralManager(delegate: self, queue: nil)
        }
    }

    func stopSearching() {
        isSearching = false
        if central?.state == .poweredOn { central?.stopScan() }
    }

    func trainer(_ found: Found) -> BluetoothTrainer {
        if let known = trainers[found.id] { return known }
        let trainer = BluetoothTrainer(id: found.id, name: found.name, center: self)
        trainers[found.id] = trainer
        return trainer
    }

    /// Asks for a connection, or says why it cannot.
    func connect(_ trainer: BluetoothTrainer) -> CBPeripheral? {
        guard let central, central.state == .poweredOn,
              let peripheral = central.retrievePeripherals(withIdentifiers: [trainer.id]).first
        else { return nil }
        peripheral.delegate = trainer
        central.connect(peripheral)
        return peripheral
    }

    func cancel(_ peripheral: CBPeripheral) {
        guard central?.state == .poweredOn else { return }
        central?.cancelPeripheralConnection(peripheral)
    }

    private func add(_ peripheral: CBPeripheral, signal: Int?, isInUse: Bool) {
        if let index = found.firstIndex(where: { $0.id == peripheral.identifier }) {
            if let signal { found[index].signal = signal }
        } else {
            found.append(Found(id: peripheral.identifier, name: peripheral.name ?? "Unnamed Device",
                               signal: signal, isInUse: isInUse))
        }
    }

    private func stateChanged(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            problem = nil
            guard isSearching else { return }
            for peripheral in central.retrieveConnectedPeripherals(withServices: [Self.fitnessMachine]) {
                add(peripheral, signal: nil, isInUse: true)
            }
            central.scanForPeripherals(withServices: [Self.fitnessMachine])
        case .unauthorized:
            stop("Bluetooth access is denied. Allow it in System Settings › Privacy & Security.")
        case .unsupported:
            stop("This Mac does not support Bluetooth LE.")
        case .poweredOff, .resetting:
            stop("Bluetooth is off. Turn it on and search again.")
        default:
            break
        }
    }

    private func stop(_ text: String) {
        problem = text
        isSearching = false
        found = []
        // Every device object is void now, and no disconnection is reported for it.
        for trainer in trainers.values { trainer.linkDown("Bluetooth went off") }
    }
}

// The manager is created with a nil queue, so all callbacks arrive on the main thread.
extension BluetoothCenter: @preconcurrency CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        stateChanged(central)
    }

    func centralManager(
        _ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any], rssi RSSI: NSNumber
    ) {
        add(peripheral, signal: RSSI.intValue == 127 ? nil : RSSI.intValue, isInUse: false)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        trainers[peripheral.identifier]?.linkUp(peripheral)
    }

    func centralManager(
        _ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?
    ) {
        trainers[peripheral.identifier]?.linkDown("could not connect" + describe(error))
    }

    func centralManager(
        _ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?
    ) {
        trainers[peripheral.identifier]?.linkDown(error.map { _ in "the link ended" + describe(error) })
    }
}

/// The error's text, with its code: CoreBluetooth names few of the codes a trainer may use.
func describe(_ error: Error?) -> String {
    guard let error = error as NSError? else { return "" }
    let code = error.domain == CBATTError.errorDomain
        ? String(format: "ATT error 0x%02X", error.code) : "\(error.domain) \(error.code)"
    return ": \(error.localizedDescription) (\(code))"
}
