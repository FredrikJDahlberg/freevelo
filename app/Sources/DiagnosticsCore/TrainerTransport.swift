import Foundation

/// The link to a trainer: Bluetooth in the app, or `SimulatedTrainer`. It only carries bytes and
/// never retries or recovers, so that what the trainer does stays visible.
@MainActor
public protocol TrainerTransport: AnyObject {
    var name: String { get }
    var isSimulated: Bool { get }
    var onEvent: ((TransportEvent) -> Void)? { get set }

    /// Seconds on a clock that only goes forward.
    var now: TimeInterval { get }
    func sleep(_ seconds: TimeInterval) async throws

    func connect()
    func disconnect()
    /// Writes to the Control Point.
    func write(_ command: Data)
    /// Asks for the signal strength, which arrives as an event.
    func readSignal()
    /// Called several times a second, for a transport that needs time to pass.
    func tick()
}

public enum TransportEvent: Equatable, Sendable {
    /// Connected; services are being looked for.
    case linkUp
    case services([ServiceInfo])
    /// Setup is done. Control is impossible without a Control Point whose replies can be heard.
    case ready(canControl: Bool)
    /// With the reason, if the disconnection was not asked for.
    case linkDown(String?)
    case value(String, Data)
    case writeFailed(String)
    case signal(Int)
    case problem(String)
}
