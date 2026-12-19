import Foundation
import Observation
import UIKit
import VeloCore

/// A recorded ride kept in the app's Documents folder, which the Files app shows.
struct RecordedRide: Identifiable, Equatable {
    let url: URL
    var id: URL { url }
    var name: String { url.deletingPathExtension().lastPathComponent }
}

/// Records the power meter's readings once a second into a FIT activity.
@MainActor @Observable
final class RecorderModel {
    enum State: Equatable { case idle, recording, paused }

    let meter = PowerMeterConnection()

    private(set) var state = State.idle
    private(set) var timerSeconds: TimeInterval = 0
    private(set) var rides: [RecordedRide] = []
    private(set) var problem: String?
    /// The reading shown on screen: power, with 0 while nothing is coming from the pedals.
    private(set) var power = 0
    private(set) var cadence = 0
    private(set) var rightBalance: Double?
    private(set) var averagePower = 0
    /// True when the ride on screen was found saved after the app was closed or stopped.
    private(set) var isRestored = false

    @ObservationIgnored private var recorder: RideRecorder?
    /// The meter the ride is recorded from, as far as it has said.
    @ObservationIgnored private var powerMeter: PowerMeter?
    @ObservationIgnored private var lastTick: Date?
    @ObservationIgnored private var lastSave = Date.distantPast
    @ObservationIgnored private var ticker: Timer?
    @ObservationIgnored private var fileURL: URL?
    /// A ride found saved at launch, until it is resumed or finished.
    @ObservationIgnored private var interrupted: RideActivity?

    /// The file of the ride in progress, kept until it is finished so that a relaunch can
    /// carry on with it.
    private static let inProgressKey = "rideInProgress"

    static let folder = URL.documentsDirectory

    init() {
        meter.onReading = { [weak self] in self?.tick() }
        // Readings drive the ride while the app is in the background, where timers are suspended.
        ticker = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        loadRides()
        restoreInterruptedRide()
        meter.connectRemembered()
    }

    func start() {
        guard state != .recording else { return }
        state = .recording
        lastTick = Date()
        isRestored = false
        UIApplication.shared.isIdleTimerDisabled = true
        tick()
    }

    func pause() {
        guard state == .recording else { return }
        tick()
        state = .paused
        lastTick = nil
        save()
        UIApplication.shared.isIdleTimerDisabled = false
    }

    /// Ends the ride and saves it. An empty ride is dropped.
    func finish() {
        guard state != .idle else { return }
        tick()
        state = .paused
        save()
        recorder = nil
        powerMeter = nil
        interrupted = nil
        isRestored = false
        fileURL = nil
        UserDefaults.standard.removeObject(forKey: Self.inProgressKey)
        timerSeconds = 0
        averagePower = 0
        state = .idle
        lastTick = nil
        UIApplication.shared.isIdleTimerDisabled = false
        loadRides()
    }

    func delete(_ ride: RecordedRide) {
        try? FileManager.default.removeItem(at: ride.url)
        loadRides()
    }

    private func tick() {
        let reading = meter.freshReading()
        if let identity = meter.identity { powerMeter = identity }
        power = reading?.power ?? 0
        cadence = reading?.cadence ?? 0
        rightBalance = reading?.rightBalance
        guard state == .recording, let previous = lastTick else { return }

        let now = Date()
        // A gap longer than this was spent suspended, not riding.
        timerSeconds += min(max(now.timeIntervalSince(previous), 0), 2)
        lastTick = now

        let moment = RideRecorder.Moment(
            time: now, timerSeconds: timerSeconds, isRunning: true, step: 0, power: power,
            cadence: cadence, heartRate: nil, speed: 0, distance: 0,
            rightBalance: reading?.rightBalance)
        if recorder == nil {
            // The saved ride's file goes on being written, so there is still only one.
            recorder = interrupted.flatMap { RideRecorder(resuming: $0, first: moment) }
                ?? RideRecorder(name: "Power Ride", first: moment)
            interrupted = nil
        } else {
            recorder?.update(moment)
        }
        if let powerMeter { recorder?.powerMeter = powerMeter }
        if let activity = recorder?.activity { averagePower = activity.statistics.averagePower }
        if now.timeIntervalSince(lastSave) >= 30 { save() }
    }

    /// Writes the ride so far, replacing the earlier save, so a crash loses at most 30 s.
    private func save() {
        lastSave = Date()
        guard let activity = recorder?.activity else { return }
        let url = fileURL ?? Self.folder.appending(path: Self.fileName(activity.start))
        do {
            try FITActivityEncoder.encode(activity).write(to: url, options: .atomic)
            fileURL = url
            UserDefaults.standard.set(url.lastPathComponent, forKey: Self.inProgressKey)
            problem = nil
        } catch {
            problem = "Could not save the ride: \(error.localizedDescription)"
        }
    }

    /// Brings back a ride that was saved but not finished, paused, to resume or finish.
    private func restoreInterruptedRide() {
        guard let file = UserDefaults.standard.string(forKey: Self.inProgressKey) else { return }
        let url = Self.folder.appending(path: file)
        guard let data = try? Data(contentsOf: url),
              let ride = try? FITActivityDecoder.decode(
                data, name: "Power Ride", isDemo: false),
              !ride.samples.isEmpty
        else {
            UserDefaults.standard.removeObject(forKey: Self.inProgressKey)
            return
        }
        interrupted = ride
        powerMeter = ride.powerMeter
        fileURL = url
        timerSeconds = ride.timerSeconds
        averagePower = ride.statistics.averagePower
        state = .paused
        isRestored = true
    }

    private static func fileName(_ start: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return "\(formatter.string(from: start)) Power Ride.fit"
    }

    private func loadRides() {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: Self.folder, includingPropertiesForKeys: nil)) ?? []
        rides = urls.filter { $0.pathExtension == "fit" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
            .map(RecordedRide.init)
    }
}
