@preconcurrency import CoreBluetooth
import DiagnosticsCore
import Foundation

/// A trainer over Bluetooth. It reads and listens to the standard services only; a maker's own
/// ones are listed but left alone.
@MainActor
final class BluetoothTrainer: NSObject, TrainerTransport {
    let id: UUID
    let name: String
    let isSimulated = false
    var onEvent: ((TransportEvent) -> Void)?

    private unowned let center: BluetoothCenter
    private var peripheral: CBPeripheral?
    private var control: CBCharacteristic?
    /// Services whose characteristics are not yet known.
    private var unexplored = 0
    private var isReady = false

    private static let readServices: Set<String> = [
        GATT.deviceInformation, GATT.fitnessMachine, GATT.cyclingPower, "180F",
    ]
    private static let watched: Set<String> = [
        GATT.bikeData, GATT.machineStatus, GATT.cyclingPowerMeasurement,
    ]

    init(id: UUID, name: String, center: BluetoothCenter) {
        self.id = id
        self.name = name
        self.center = center
    }

    var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    func sleep(_ seconds: TimeInterval) async throws {
        try await Task.sleep(for: .seconds(seconds))
    }

    func tick() {}

    func connect() {
        control = nil
        isReady = false
        peripheral = center.connect(self)
        if peripheral == nil {
            onEvent?(.linkDown("Bluetooth is off or no longer knows the trainer; search for it again"))
        }
    }

    func disconnect() {
        guard let peripheral else {
            onEvent?(.linkDown(nil))
            return
        }
        let isPending = peripheral.state == .connecting
        center.cancel(peripheral)
        // No disconnection is reported for a connection that never came about.
        if isPending { linkDown(nil) }
    }

    func write(_ command: Data) {
        guard let peripheral, let control else {
            onEvent?(.writeFailed("there is no Control Point"))
            return
        }
        peripheral.writeValue(command, for: control, type: .withResponse)
    }

    func readSignal() {
        peripheral?.readRSSI()
    }

    func linkUp(_ peripheral: CBPeripheral) {
        guard peripheral === self.peripheral else { return }
        onEvent?(.linkUp)
        // All of them, to show what the trainer offers.
        peripheral.discoverServices(nil)
    }

    func linkDown(_ reason: String?) {
        guard let peripheral else { return }
        peripheral.delegate = nil
        self.peripheral = nil
        control = nil
        isReady = false
        onEvent?(.linkDown(reason))
    }

    private func becomeReady(canControl: Bool) {
        guard !isReady else { return }
        isReady = true
        onEvent?(.ready(canControl: canControl))
    }

    /// Every characteristic is known: reads what can be read and turns on what is listened to.
    private func setUp(_ peripheral: CBPeripheral) {
        let services = peripheral.services ?? []
        onEvent?(.services(services.map { service in
            ServiceInfo(
                uuid: service.uuid.uuidString,
                characteristics: (service.characteristics ?? []).map {
                    .init(uuid: $0.uuid.uuidString, properties: $0.properties.names)
                })
        }))
        for service in services where Self.readServices.contains(service.uuid.uuidString) {
            for characteristic in service.characteristics ?? [] {
                let uuid = characteristic.uuid.uuidString
                if characteristic.properties.contains(.read) { peripheral.readValue(for: characteristic) }
                if Self.watched.contains(uuid) { peripheral.setNotifyValue(true, for: characteristic) }
                if uuid == GATT.controlPoint { control = characteristic }
            }
        }
        if let control {
            // Commands may be sent once their replies can be received.
            peripheral.setNotifyValue(true, for: control)
        } else {
            becomeReady(canControl: false)
        }
    }
}

extension BluetoothTrainer: @preconcurrency CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral === self.peripheral else { return }
        if error != nil { onEvent?(.problem("Could not read the services" + describe(error))) }
        let services = peripheral.services ?? []
        unexplored = services.count
        if services.isEmpty { setUp(peripheral) }
        for service in services { peripheral.discoverCharacteristics(nil, for: service) }
    }

    func peripheral(
        _ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?
    ) {
        guard peripheral === self.peripheral else { return }
        if error != nil {
            onEvent?(.problem("Could not read service \(service.uuid.uuidString)" + describe(error)))
        }
        unexplored -= 1
        if unexplored == 0 { setUp(peripheral) }
    }

    func peripheral(
        _ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        guard peripheral === self.peripheral else { return }
        let uuid = characteristic.uuid.uuidString
        if error != nil {
            onEvent?(.problem("Could not listen to \(GATT.name(uuid) ?? uuid)" + describe(error)))
        }
        if uuid == GATT.controlPoint { becomeReady(canControl: error == nil) }
    }

    func peripheral(
        _ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?
    ) {
        guard peripheral === self.peripheral else { return }
        let uuid = characteristic.uuid.uuidString
        guard error == nil, let data = characteristic.value else {
            onEvent?(.problem("No value from \(GATT.name(uuid) ?? uuid)" + describe(error)))
            return
        }
        onEvent?(.value(uuid, data))
    }

    func peripheral(
        _ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?
    ) {
        guard peripheral === self.peripheral, let error else { return }
        onEvent?(.writeFailed(String(describe(error).dropFirst(2))))
    }

    func peripheral(_ peripheral: CBPeripheral, didReadRSSI RSSI: NSNumber, error: Error?) {
        // 127 stands for a strength that could not be read.
        guard peripheral === self.peripheral, error == nil, RSSI.intValue != 127 else { return }
        onEvent?(.signal(RSSI.intValue))
    }
}

extension CBCharacteristicProperties {
    fileprivate var names: Set<String> {
        let known: [(CBCharacteristicProperties, String)] = [
            (.read, "read"), (.write, "write"), (.writeWithoutResponse, "write without reply"),
            (.notify, "notify"), (.indicate, "indicate"),
        ]
        return Set(known.filter { contains($0.0) }.map(\.1))
    }
}
