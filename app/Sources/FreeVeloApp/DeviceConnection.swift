import CoreBluetooth

enum DeviceState: Equatable {
    case idle
    case scanning
    case connecting(String)
    case connected(String)
}

/// A device seen while scanning.
struct FoundDevice: Identifiable {
    let peripheral: CBPeripheral
    var id: UUID { peripheral.identifier }
    var name: String { peripheral.name ?? "Unnamed device" }
}

/// A device to connect to as soon as Bluetooth is ready.
struct AwaitedDevice {
    var id: UUID
    var name: String
}

/// Shown while Bluetooth is off and there is a device to go back to.
let bluetoothOffMessage = "Bluetooth is off. FreeVelo reconnects when it is on again."

/// The device to connect to automatically: the last one of its kind that connected.
struct RememberedDevice {
    /// The `UserDefaults` key.
    let key: String

    var saved: (id: UUID, name: String)? {
        guard let entry = UserDefaults.standard.dictionary(forKey: key) as? [String: String],
              let id = entry["id"].flatMap(UUID.init), let name = entry["name"]
        else { return nil }
        return (id, name)
    }

    func save(id: UUID, name: String) {
        UserDefaults.standard.set(["id": id.uuidString, "name": name], forKey: key)
    }

    func clear() {
        UserDefaults.standard.removeObject(forKey: key)
    }
}

/// What the screen needs in order to find and connect to a Bluetooth device.
@MainActor
protocol DeviceConnection: AnyObject {
    var state: DeviceState { get }
    var found: [FoundDevice] { get }
    /// The latest problem, for display.
    var message: String? { get }
    /// True if there is a device to connect to automatically.
    var isRemembered: Bool { get }

    func dismissMessage()
    func startScan()
    func stopScan()
    func connect(_ device: FoundDevice)
    /// Connects to the remembered device, waiting for as long as it takes for Bluetooth to be on
    /// and the device to appear.
    func connectRemembered()
    func disconnect()
    /// Disconnects, and stops connecting to the device automatically.
    func forgetDevice()
}

extension DeviceConnection {
    var isConnected: Bool { if case .connected = state { true } else { false } }
}
