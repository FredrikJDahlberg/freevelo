import Foundation
import Observation
import VeloCore
#if os(macOS)
import AppKit
#endif

/// The Garmin devices connected as drives, which workouts can be copied to.
///
/// Only the Mac sees mounted drives. On the iPad there are never any, so nothing here is offered.
@MainActor @Observable
final class GarminDrives {
    struct Drive: Identifiable, Equatable {
        /// The top of the drive.
        var id: URL
        var device: GarminDevice
        var name: String { device.name }
    }

    private(set) var drives: [Drive] = []

#if os(macOS)
    @ObservationIgnored private var watching = false

    /// Looks for connected devices now, and whenever a drive comes or goes.
    func watch() {
        guard !watching else { return }
        watching = true
        let center = NSWorkspace.shared.notificationCenter
        for name in [
            NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification,
            NSWorkspace.didRenameVolumeNotification,
        ] {
            // The object lives as long as the app, so the observers are never removed.
            _ = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
        }
        refresh()
    }

    private func refresh() {
        let volumes = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: [.volumeIsLocalKey], options: .skipHiddenVolumes)
        drives = (volumes ?? []).compactMap { volume in
            // A network drive could be slow to answer, and is not a device.
            guard (try? volume.resourceValues(forKeys: [.volumeIsLocalKey]))?.volumeIsLocal == true,
                  let data = try? Data(contentsOf: volume.appending(path: GarminDevice.descriptionPath)),
                  let device = GarminDevice(description: data)
            else { return nil }
            return Drive(id: volume, device: device)
        }
    }

    /// Copies a workout file to where the device looks for new ones.
    func send(_ data: Data, named name: String, to drive: Drive) throws {
        // Writing to a drive that has gone could create folders on the Mac instead.
        guard FileManager.default.fileExists(
            atPath: drive.id.appending(path: GarminDevice.descriptionPath).path)
        else { throw CocoaError(.fileNoSuchFile) }
        _ = try GarminDevice.add(
            data, named: name, to: drive.id.appending(path: drive.device.workoutFolder))
    }

    /// Ejects the drive, so that it can be unplugged. Reports why if it cannot.
    func eject(_ drive: Drive, failed: @escaping @MainActor (String) -> Void) {
        FileManager.default.unmountVolume(
            at: drive.id, options: [.allPartitionsAndEjectDisk, .withoutUI]
        ) { error in
            guard let reason = error?.localizedDescription else { return }
            Task { @MainActor in failed(reason) }
        }
    }
#else
    func watch() {}

    func send(_ data: Data, named name: String, to drive: Drive) throws {
        throw CocoaError(.featureUnsupported)
    }

    func eject(_ drive: Drive, failed: @escaping @MainActor (String) -> Void) {}
#endif
}
