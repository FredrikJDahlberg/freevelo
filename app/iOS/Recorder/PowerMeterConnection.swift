@preconcurrency import CoreBluetooth
import Observation
import VeloCore

/// Finds and reads a Bluetooth power meter, such as Favero Assioma pedals, through the standard
/// Cycling Power service. The pair reports the power of both pedals through one connection.
@MainActor @Observable
final class PowerMeterConnection: NSObject {
    enum State: Equatable {
        case idle
        case scanning
        case connecting(String)
        case connected(String)
    }

    struct Found: Identifiable {
        let peripheral: CBPeripheral
        var id: UUID { peripheral.identifier }
        var name: String { peripheral.name ?? "Unnamed power meter" }
    }

    /// The latest reading with the time it arrived.
    struct Reading: Equatable {
        var power: Int
        var cadence: Int
        var rightBalance: Double?
        var at: TimeInterval
    }

    private(set) var state = State.idle
    private(set) var found: [Found] = []
    private(set) var message: String?
    private(set) var reading: Reading?
    /// What the connected meter says it is, once its device information has been read.
    private(set) var identity: PowerMeter?
    /// Called on the main actor with every measurement.
    @ObservationIgnored var onReading: (() -> Void)?

    private static let service = CBUUID(string: "1818")
    private static let measurement = CBUUID(string: "2A63")
    private static let information = CBUUID(string: "180A")
    private static let manufacturerName = CBUUID(string: "2A29")
    private static let savedKey = "rememberedPowerMeter"

    @ObservationIgnored private var central: CBCentralManager?
    @ObservationIgnored private var peripheral: CBPeripheral?
    @ObservationIgnored private var cadence = CadenceCalculator()
    /// What to do once Bluetooth is on.
    @ObservationIgnored private var wantsScan = false
    @ObservationIgnored private var wantedID: UUID?

    var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    var isRemembered: Bool { UserDefaults.standard.string(forKey: Self.savedKey) != nil }

    /// The latest reading, or `nil` if it is more than 3 s old.
    func freshReading() -> Reading? {
        guard let reading, now - reading.at < 3 else { return nil }
        return reading
    }

    func startScan() {
        guard state == .idle || state == .scanning else { return }
        message = nil
        found = []
        wantsScan = true
        state = .scanning
        if let central { bluetoothChanged(central) } else {
            central = CBCentralManager(delegate: self, queue: nil)
        }
    }

    func stopScan() {
        wantsScan = false
        central?.stopScan()
        if state == .scanning { state = .idle }
    }

    func connect(_ device: Found) {
        stopScan()
        state = .connecting(device.name)
        attach(device.peripheral)
    }

    /// Connects to the meter used last, for as long as it takes for it to appear.
    func connectRemembered() {
        guard state == .idle, let text = UserDefaults.standard.string(forKey: Self.savedKey),
              let id = UUID(uuidString: text) else { return }
        wantedID = id
        state = .connecting("last power meter")
        if let central { bluetoothChanged(central) } else {
            central = CBCentralManager(delegate: self, queue: nil)
        }
    }

    func disconnect() {
        wantedID = nil
        if let peripheral { central?.cancelPeripheralConnection(peripheral) }
        peripheral = nil
        reading = nil
        identity = nil
        state = .idle
    }

    func forget() {
        UserDefaults.standard.removeObject(forKey: Self.savedKey)
        disconnect()
    }

    private func attach(_ meter: CBPeripheral) {
        peripheral = meter
        meter.delegate = self
        cadence = CadenceCalculator()
        central?.connect(meter)
    }

    private func bluetoothChanged(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            if wantsScan {
                central.scanForPeripherals(withServices: [Self.service])
            }
            if let id = wantedID {
                if let known = central.retrievePeripherals(withIdentifiers: [id]).first {
                    attach(known)
                } else {
                    central.scanForPeripherals(withServices: [Self.service])
                }
            }
        case .unauthorized:
            message = "Bluetooth access is off. Allow it in Settings."
        case .poweredOff:
            message = "Bluetooth is off. The power meter reconnects when it is on again."
        default: break
        }
    }
}

extension PowerMeterConnection: CBCentralManagerDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        MainActor.assumeIsolated { bluetoothChanged(central) }
    }

    nonisolated func centralManager(
        _ central: CBCentralManager, didDiscover meter: CBPeripheral,
        advertisementData: [String: Any], rssi: NSNumber
    ) {
        MainActor.assumeIsolated {
            if meter.identifier == wantedID {
                central.stopScan()
                attach(meter)
            } else if !found.contains(where: { $0.id == meter.identifier }) {
                found.append(Found(peripheral: meter))
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect meter: CBPeripheral) {
        MainActor.assumeIsolated {
            message = nil
            state = .connected(meter.name ?? "Power meter")
            wantedID = meter.identifier
            UserDefaults.standard.set(meter.identifier.uuidString, forKey: Self.savedKey)
            meter.discoverServices([Self.service, Self.information])
        }
    }

    nonisolated func centralManager(
        _ central: CBCentralManager, didFailToConnect meter: CBPeripheral, error: Error?
    ) {
        MainActor.assumeIsolated {
            message = "Could not connect: \(error?.localizedDescription ?? "unknown error")"
            if wantedID != nil { central.connect(meter) } else { state = .idle }
        }
    }

    nonisolated func centralManager(
        _ central: CBCentralManager, didDisconnectPeripheral meter: CBPeripheral, error: Error?
    ) {
        MainActor.assumeIsolated {
            guard meter.identifier == peripheral?.identifier else { return }
            // Pedals drop out when they go to sleep or out of range: keep asking for them.
            if wantedID != nil {
                message = "Power meter lost. Waiting for it."
                state = .connecting(meter.name ?? "power meter")
                central.connect(meter)
            } else {
                state = .idle
            }
        }
    }
}

extension PowerMeterConnection: CBPeripheralDelegate {
    nonisolated func peripheral(_ meter: CBPeripheral, didDiscoverServices error: Error?) {
        MainActor.assumeIsolated {
            if let information = meter.services?.first(where: { $0.uuid == Self.information }) {
                meter.discoverCharacteristics([Self.manufacturerName], for: information)
            }
            guard let service = meter.services?.first(where: { $0.uuid == Self.service }) else {
                message = "This device has no power service."
                return
            }
            meter.discoverCharacteristics([Self.measurement], for: service)
        }
    }

    nonisolated func peripheral(
        _ meter: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?
    ) {
        MainActor.assumeIsolated {
            let characteristics = service.characteristics ?? []
            if let name = characteristics.first(where: { $0.uuid == Self.manufacturerName }) {
                meter.readValue(for: name)
            }
            if let measurement = characteristics.first(where: { $0.uuid == Self.measurement }) {
                meter.setNotifyValue(true, for: measurement)
            }
        }
    }

    nonisolated func peripheral(
        _ meter: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?
    ) {
        guard let data = characteristic.value else { return }
        MainActor.assumeIsolated {
            if characteristic.uuid == Self.manufacturerName {
                identity = String(data: data, encoding: .utf8)
                    .flatMap { PowerMeter.bluetooth(manufacturerName: $0) }
                return
            }
            guard let measurement = CyclingPowerMeasurement(data) else { return }
            let time = now
            reading = Reading(
                power: measurement.power,
                cadence: cadence.update(measurement.crank, at: time),
                rightBalance: measurement.rightBalance, at: time)
            onReading?()
        }
    }
}
