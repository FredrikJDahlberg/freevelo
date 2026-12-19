import Foundation
import Observation
import VeloCore

/// Ties the trainer (or demo rider), the workout engine and the screen together.
@MainActor @Observable
final class AppModel {
    struct Sample {
        var position: TimeInterval
        var watts: Int
    }

    let trainer: TrainerConnection
    @ObservationIgnored private let trainerLog: TrainerLog
    /// What the log last said about the ride.
    @ObservationIgnored private var loggedRide = ""
    let heartRateMonitor = HeartRateConnection()
    let garmin = GarminDrives()

    /// The built-in workouts, in the order the rider has dragged them into.
    private(set) var builtIn = BuiltInWorkouts.all
    private(set) var imported: [Workout] = []
    private(set) var engine = WorkoutEngine(workout: BuiltInWorkouts.all[0]) {
        didSet { updateSelection() }
    }
    /// The engine's workout and whether it is being ridden. Unlike `engine`, which changes with
    /// every tick, these change only when their values do, so that the sidebar, which shows only
    /// these, is not redrawn four times a second: a redraw cancels a drag in its list.
    private(set) var selectedWorkout = BuiltInWorkouts.all[0]
    private(set) var isRiding = false
    var importProblems: [String] = []
    /// A failure to export or delete a workout, for display.
    var fileProblem: String?
    /// A file waiting for the rider to choose where to save it (iPad).
    var exportOffer: ExportOffer?
    /// True while the rider chooses Power Recorder rides to import (iPad).
    var choosingRecorderRides = false

    /// In the reference meter's watts, like FTP and the targets.
    private(set) var power = 0
    /// The same as the trainer reads it, for the ride's file and its virtual speed.
    @ObservationIgnored private var trainerPower = 0
    private(set) var cadence = 0
    private(set) var heartRate: Int?
    private(set) var ride = RideSimulator()
    /// One power reading per second of riding, for the graph.
    private(set) var trace: [Sample] = []
    private(set) var averagePower = 0
    /// What the latest ramp test says. It stays after the ride is ended, until another begins.
    private(set) var rampResult: RampTestResult?
    private(set) var ftpTestResult: FTPTestResult?
    /// Metres ridden in this workout, excluding anything coasted while paused.
    private(set) var distance = 0.0

    /// Saved rides, newest first, without the one being ridden.
    private(set) var rides: [SavedRide] = []
    /// The ride saved when the workout last finished.
    private(set) var lastSavedRide: SavedRide?
    @ObservationIgnored private var recorder: RideRecorder?
    /// The id the ride in progress has been saved under, and the riding time it covered.
    @ObservationIgnored private var autosaved: (id: String, timerSeconds: TimeInterval)?
    @ObservationIgnored private var reportedSaveProblem = false
    /// Finished rides that could not be written before their workout was left behind.
    @ObservationIgnored private var waiting: [(ride: RideActivity, replaces: String?)] = []
    /// True while a ride that is over has not been written in full.
    private(set) var hasUnsavedRide = false
    /// Why the latest attempt to save a ride failed.
    @ObservationIgnored private(set) var saveError: String?
    private static let autosaveInterval: TimeInterval = 30

    /// FTP, in the reference meter's watts, and power zones. Setting another FTP enters it in
    /// those watts.
    var profile: PowerProfile {
        get {
            PowerProfile(
                ftp: (isRiding ? rideFTP : nil) ?? appliedCorrections.watts(enteredFTP),
                zones: zones)
        }
        set {
            if newValue.ftp != profile.ftp {
                enteredFTP = EnteredFTP(watts: newValue.ftp, meter: meterCorrections.reference)
                if rideFTP != nil { rideFTP = newValue.ftp }
            }
            zones = newValue.zones
        }
    }
    /// FTP as it was entered, with the meter it was entered for.
    private(set) var enteredFTP: EnteredFTP {
        didSet {
            defaults.set(enteredFTP.watts, forKey: "ftp")
            defaults.set(try? JSONEncoder().encode(enteredFTP.meter), forKey: "ftpMeter")
        }
    }
    private var zones: PowerZones {
        didSet { defaults.set(zones.bounds, forKey: "zoneBounds") }
    }
    /// FTP as the ride in progress began with it, whatever is measured meanwhile.
    private var rideFTP: Int?
    var weight: Int { didSet { defaults.set(weight, forKey: "weight") } }
    /// Pause when the rider stops pedaling, and resume when they start again.
    var autoPause: Bool { didSet { defaults.set(autoPause, forKey: "autoPause") } }
    /// Beep during the last seconds of a step and when the next one begins.
    var countdownSounds: Bool {
        didSet { defaults.set(countdownSounds, forKey: "countdownSounds") }
    }
    var controlMode: ControlMode {
        didSet { defaults.set(controlMode.rawValue, forKey: "controlMode") }
    }
    /// The road grade, in percent, that resistance mode simulates.
    private(set) var baseGrade: Double {
        didSet { defaults.set(baseGrade, forKey: "baseGrade") }
    }
    /// The power, in watts, that ERG mode holds on a free ride.
    private(set) var freeRidePower: Int {
        didSet { defaults.set(freeRidePower, forKey: "freeRidePower") }
    }

    /// A simulated rider, for trying the app without a trainer.
    private(set) var demoMode = false
    private(set) var demoFreeWatts = 150
    @ObservationIgnored private var demoPower = 0.0

    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private let library: WorkoutLibrary
    @ObservationIgnored let rideStore: RideStore
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var loop: Task<Void, Never>?
    /// When the ride was last advanced, by the loop or, in the background, by a reading.
    @ObservationIgnored private var lastTickAt = ContinuousClock.now
    @ObservationIgnored private var isInBackground = false
    @ObservationIgnored private var activity: NSObjectProtocol?
    @ObservationIgnored private var energy = 0.0
    @ObservationIgnored private var lastSampleAt = -1.0
    @ObservationIgnored private var cues = StepCueTracker()
    @ObservationIgnored private let playCue: (StepCue) -> Void

    init(
        library: WorkoutLibrary = .standard, rideStore: RideStore = .standard,
        now: @escaping () -> Date = Date.init, playCue: ((StepCue) -> Void)? = nil,
        trainerLog: TrainerLog = .standard
    ) {
        self.trainerLog = trainerLog
        trainer = TrainerConnection(log: trainerLog)
        self.library = library
        self.rideStore = rideStore
        self.now = now
        self.playCue = playCue ?? CuePlayer().play
        zones = (defaults.array(forKey: "zoneBounds") as? [Double])
            .flatMap { PowerZones(bounds: $0) } ?? .standard
        let corrections = defaults.data(forKey: "meterCorrections")
            .flatMap { try? JSONDecoder().decode(PowerCorrections.self, from: $0) }
            ?? PowerCorrections()
        // An FTP saved without its meter was used in the reference's watts.
        enteredFTP = EnteredFTP(
            watts: defaults.object(forKey: "ftp") as? Int ?? 200,
            meter: defaults.data(forKey: "ftpMeter")
                .flatMap { try? JSONDecoder().decode(PowerMeter.self, from: $0) }
                ?? corrections.reference)
        weight = defaults.object(forKey: "weight") as? Int ?? 75
        autoPause = defaults.object(forKey: "autoPause") as? Bool ?? true
        countdownSounds = defaults.object(forKey: "countdownSounds") as? Bool ?? true
        controlMode = defaults.string(forKey: "controlMode").flatMap(ControlMode.init) ?? .erg
        baseGrade = defaults.object(forKey: "baseGrade") as? Double ?? 2
        freeRidePower = defaults.object(forKey: "freeRidePower") as? Int ?? 150
        meterCorrections = corrections
        builtIn = WorkoutOrder.apply(
            defaults.stringArray(forKey: "builtInOrder") ?? [], to: BuiltInWorkouts.all)
        // The first in the list is the one chosen at launch.
        engine = WorkoutEngine(workout: builtIn[0])
        loadImported()
        rides = rideStore.list()
        differences = MeterDifference.measured(rideStore.powerHistory().comparisons, now: now())
        // Setting the engine in the initializer does not call its `didSet`.
        updateSelection()
    }

    private func updateSelection() {
        if selectedWorkout != engine.workout { selectedWorkout = engine.workout }
        if isRiding != engine.isActive { isRiding = engine.isActive }
    }

    /// True for the rider's own workouts, as opposed to the built-in ones.
    func isOwn(_ workout: Workout) -> Bool {
        imported.contains { $0.id == workout.id }
    }

    /// Reorders the built-in workouts, as the list reports a drag, and remembers the order.
    func moveBuiltIn(fromOffsets offsets: IndexSet, toOffset destination: Int) {
        builtIn = WorkoutOrder.move(builtIn, fromOffsets: offsets, toOffset: destination)
        defaults.set(builtIn.map(\.id), forKey: "builtInOrder")
    }

    /// Reorders the rider's own workouts, as the list reports a drag, and remembers the order.
    func moveImported(fromOffsets offsets: IndexSet, toOffset destination: Int) {
        imported = WorkoutOrder.move(imported, fromOffsets: offsets, toOffset: destination)
        defaults.set(imported.map(\.id), forKey: "ownOrder")
    }

    /// The rider's own workouts by name, or in the order they were dragged into. Workouts added
    /// since then come last.
    private func loadImported() {
        imported = WorkoutOrder.apply(
            defaults.stringArray(forKey: "ownOrder") ?? [], to: library.load())
    }

    var hasPowerSource: Bool { demoMode || trainer.isConnected }

    func run() {
        guard loop == nil else { return }
        trainerLog.rotate()
        trainerLog.write("FreeVelo started")
        trainer.connectRemembered()
        heartRateMonitor.connectRemembered()
        garmin.watch()
        trainer.onReading = { [weak self] in self?.catchUp() }
        loop = Task { [weak self] in
            let clock = ContinuousClock()
            var due = clock.now
            while !Task.isCancelled {
                let last = due
                // A late tick moves the schedule on, so that missed ticks are not made up.
                due = max(last + .milliseconds(250), clock.now)
                try? await clock.sleep(until: due, tolerance: .milliseconds(10))
                // Time between the scheduled ticks, not the actual ones: the timer's small
                // delays would otherwise make the countdown uneven.
                let elapsed = (due - last) / .seconds(1)
                // The limit stops a sleeping Mac from skipping through the workout.
                self?.lastTickAt = clock.now
                self?.tick(min(elapsed, 5))
            }
        }
    }

    // MARK: Leaving and returning (iPad)

    /// The app is no longer on screen. Its timer may not run now, but the trainer's readings keep
    /// arriving while it is connected, so they move the ride on (`catchUp`). The ride is saved
    /// first, in case iPadOS ends the app.
    func enteredBackground() {
        isInBackground = true
        if engine.isActive { _ = saveRide() }
        saveFinishedRides()
    }

    /// Back on screen: the timer takes over again, and files changed meanwhile (workouts copied
    /// in with the Files app) are read, as is any ride that could not be saved before.
    func returnedToForeground() {
        isInBackground = false
        lastTickAt = ContinuousClock.now
        loadImported()
        if !isRiding { rides = rideStore.list() }
        saveFinishedRides()
    }

    /// The app is being ended: the ride is saved and the trainer let go, as far as there is time.
    func prepareToTerminate() {
        if engine.isActive { _ = saveRide() }
        saveFinishedRides()
        if trainer.isConnected { trainer.disconnect() }
    }

    /// Advances the ride on a trainer reading while in the background, by the time since the last
    /// tick, so that a ride goes on with the screen locked.
    private func catchUp() {
        guard isInBackground else { return }
        let clock = ContinuousClock.now
        let elapsed = (clock - lastTickAt) / .seconds(1)
        guard elapsed >= 0.25 else { return }
        lastTickAt = clock
        tick(min(elapsed, 5))
    }

    /// The target given to the trainer in ERG mode: the step's, after the entry ramp.
    private var ergTarget: Int?
    private var ergEntry = ErgEntry()

    func tick(_ dt: TimeInterval) {
        // Without a power source the workout cannot continue. It goes on once the rider pedals
        // with one again.
        if !hasPowerSource { engine.pauseAutomatically() }

        if demoMode {
            updateDemoRider(dt)
        } else {
            let readings = trainer.readings()
            trainerPower = readings.power
            power = conversion.reference(trainer: readings.power)
            cadence = readings.cadence
            heartRate = readings.heartRate
        }
        // A strap takes priority over a heart rate relayed by the trainer, also in demo mode.
        heartRate = heartRateMonitor.reading() ?? heartRate

        updateRampStop(dt)

        // With auto-pause off, only a pause made for want of a power source ends by itself.
        if autoPause || engine.isAutoPaused {
            // Either reading counts, in case the trainer reports no cadence.
            engine.updateAutoPause(pedaling: power >= 20 || cadence >= 20, seconds: dt)
        }

        let metres = ride.step(watts: Double(trainerPower), riderMass: Double(weight), dt: dt)
        if engine.state == .running {
            energy += Double(power) * dt
            distance += metres
            engine.tick(seconds: dt, metres: metres)
            if engine.totalElapsed > 0 { averagePower = Int(energy / engine.totalElapsed) }
            if engine.totalElapsed - lastSampleAt >= 1 {
                lastSampleAt = engine.totalElapsed
                trace.append(Sample(position: engine.position, watts: power))
                updateRampResult()
                updateFTPTestResult()
            }
        }
        if let cue = cues.update(engine, speed: ride.speed), countdownSounds { playCue(cue) }
        updateActivity()
        record()
        logRide()
        let target = engine.state == .running ? targetWatts : nil
        // The ramp test holds its target at any cadence, a low one included, so that the
        // rider's cadence does not change what is asked of them.
        ergTarget = engine.workout.id == BuiltInWorkouts.rampTest.id
            ? target
            : ergEntry.watts(target: target, cadence: cadence, power: power, seconds: dt)
        trainer.apply(trainerMode)
    }

    /// How long the rider has not pedaled during the ramp test, once they have.
    private var rampStopped: TimeInterval = 0
    private var rampPedaled = false
    /// The ramp test ends when the rider stops pedaling for this long, so End need not be pressed.
    /// Only with a trainer connected: a lost connection, a silent trainer or a demo rider is not the rider stopping.
    static let rampStopDelay: TimeInterval = 2

    private func updateRampStop(_ dt: TimeInterval) {
        guard engine.workout.id == BuiltInWorkouts.rampTest.id, engine.state == .running,
              trainer.isConnected, trainer.isResponding, !demoMode
        else {
            rampStopped = 0
            if engine.state == .ready || engine.state == .finished { rampPedaled = false }
            return
        }
        if power >= 20 || cadence >= 20 {
            rampPedaled = true
            rampStopped = 0
        } else if rampPedaled {
            rampStopped += dt
            if rampStopped >= Self.rampStopDelay {
                rampStopped = 0
                engine.finish()
            }
        }
    }

    /// Notes in the trainer log what the ride asks of the trainer, whenever that changes.
    private func logRide() {
        guard trainer.isConnected else {
            loggedRide = ""
            return
        }
        let state = engine.isAutoPaused ? "auto-paused" : "\(engine.state)"
        var wanted = switch trainerMode {
        case .erg(let watts): "ERG \(watts) W"
        case .simulation(let grade): "road \(grade) %"
        }
        if conversion != .none {
            let target = ergTarget.map { "\($0) W " } ?? ""
            wanted += " (\(target)in \(conversion.meter.name) watts, factor "
                + String(format: "%.3f)", conversion.factor)
        }
        let text = "Ride \(state), \(engine.workout.name), step \(engine.stepIndex + 1), "
            + "\(controlMode.rawValue) mode, wants \(wanted)"
        guard text != loggedRide else { return }
        loggedRide = text
        trainerLog.write(text)
    }

    /// In ERG mode: the target while riding a step that has one, or the chosen power on a free
    /// ride, and otherwise a flat road. In resistance mode: always the base resistance.
    private var trainerMode: TrainerMode {
        .select(
            controlMode,
            targetWatts: ergTarget.map(conversion.trainer(reference:)),
            baseGrade: baseGrade)
    }

    /// True when the selected workout is the free ride.
    var isFreeRide: Bool { engine.workout.id == BuiltInWorkouts.freeRide.id }

    /// True on a free ride in ERG mode, where the rider chooses the power to hold.
    var adjustsFreeRidePower: Bool { isFreeRide && controlMode == .erg }

    /// The power range to ride at: the current step's, or the chosen power on a free ride.
    var targetRange: ClosedRange<Double>? {
        adjustsFreeRidePower
            ? Double(freeRidePower)...Double(freeRidePower) : engine.targetRange(profile)
    }

    private var targetWatts: Int? {
        adjustsFreeRidePower ? freeRidePower : engine.targetWatts(profile)
    }

    private func updateDemoRider(_ dt: TimeInterval) {
        // In resistance mode the demo rider stays in one gear, so power follows the resistance.
        let riding = switch controlMode {
        case .erg: Double(targetWatts ?? demoFreeWatts)
        case .resistance: 100 + 40 * baseGrade
        }
        // The demo rider keeps going through an automatic pause, so that it can end one.
        let goal = engine.state == .running || engine.isAutoPaused ? riding : 0
        defer { trainerPower = power }
        demoPower += (goal - demoPower) * min(dt * 1.5, 1)
        let noise = goal > 0 ? Double.random(in: -4...4) : 0
        power = goal == 0 && demoPower < 5 ? 0 : max(0, Int((demoPower + noise).rounded()))
        cadence = power > 0 ? 88 : 0
        heartRate = nil
    }

    /// Keeps the Mac awake and the timer running at full rate during a ride.
    private func updateActivity() {
        // An automatic pause still needs the timer, to notice when pedaling starts again.
        let riding = engine.state == .running || engine.isAutoPaused
        if riding, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiated, .idleDisplaySleepDisabled], reason: "Workout in progress")
        } else if !riding, let current = activity {
            ProcessInfo.processInfo.endActivity(current)
            activity = nil
        }
    }

    // MARK: - Actions

    func select(_ workout: Workout) {
        guard !engine.isActive else { return }
        closeFinishedRecording()
        engine = WorkoutEngine(workout: workout)
        clearRecording()
        rampResult = nil
        ftpTestResult = nil
    }

    func startOrPause() {
        switch engine.state {
        case .running:
            engine.pause()
        case .paused:
            if hasPowerSource { engine.start() }
        case .ready, .finished:
            guard hasPowerSource else { return }
            closeFinishedRecording()
            clearRecording()
            rampResult = nil
            ftpTestResult = nil
            // Measurements age out of the period, so they are read again for each ride.
            differences = MeterDifference.measured(
                rideStore.powerHistory().comparisons, now: now())
            // Fixed for the ride, whatever is changed in Settings meanwhile.
            rideConversion = availableConversion ?? PowerConversion.none
            rideFTP = profile.ftp
            engine.start()
        }
        record()
    }

    /// Stops the ride while the rider is asked about it.
    func holdRide() {
        engine.hold()
        record()
    }

    /// Lets the ride go on as it was before the matching `holdRide`.
    func releaseRide() {
        engine.release()
        // Without a power source it stays paused until the rider pedals with one again.
        if !hasPowerSource { engine.pauseAutomatically() }
        record()
    }

    /// Pauses until the rider resumes, also after any holds are released.
    func pause() {
        engine.pause()
        record()
    }

    /// Ends the workout, keeping or deleting its recording. Returns false, and keeps the ride
    /// going, if it should have been saved but could not be.
    @discardableResult
    func end(saving: Bool) -> Bool {
        record()
        if saving {
            // The rider asked, so a failure is reported even if it has been before.
            reportedSaveProblem = false
            // A ride that has already finished was saved then.
            guard recorder == nil || saveRide() else { return false }
        } else if let id = autosaved?.id ?? lastSavedRide?.id {
            deleteRide(id)
        }
        recorder = nil
        autosaved = nil
        engine.reset()
        clearRecording()
        rides = rideStore.list()
        noteUnsavedRides()
        return true
    }

    func skip() {
        engine.skip()
        record()
    }

    func back() {
        engine.back()
        record()
        // Drop the part of the graph that is about to be ridden again.
        trace.removeAll { $0.position > engine.position }
    }

    /// True in a demo on a workout's step without a power target in ERG mode, where the
    /// rider's wattage is set by hand. A free ride has its own power setting.
    var adjustsDemoPower: Bool {
        demoMode && controlMode == .erg && engine.currentStep.power == nil && !isFreeRide
    }

    func adjustIntensity(_ direction: Int) {
        engine.adjustIntensity(by: direction * 5)
    }

    func adjustDemoPower(_ direction: Int) {
        demoFreeWatts = min(max(demoFreeWatts + direction * 20, 0), 800)
    }

    func adjustFreeRidePower(_ direction: Int) {
        let range = TrainerMode.freeRidePowerRange
        freeRidePower = min(max(freeRidePower + direction * 10, range.lowerBound), range.upperBound)
    }

    func adjustBaseGrade(_ direction: Int) {
        let range = TrainerMode.baseGradeRange
        baseGrade = min(max(baseGrade + Double(direction) * 0.5, range.lowerBound), range.upperBound)
    }

    func setDemoMode(_ on: Bool) {
        if on {
            trainer.stopScan()
            trainer.disconnect()
        }
        demoMode = on
        demoPower = 0
    }

    func scanForTrainer() {
        setDemoMode(false)
        trainer.startScan()
    }

    func importWorkouts(_ urls: [URL]) {
        let result = library.importFiles(urls)
        loadImported()
        importProblems = result.problems
        if let first = result.imported.first { select(first) }
    }

    /// Saves a workout from the editor and selects it, unless a ride is in progress.
    func save(_ workout: Workout, replacing id: String?) throws {
        precondition(!(engine.isActive && engine.workout.id == id))
        let saved = try library.save(workout, replacing: id)
        loadImported()
        select(saved)
    }

    func export(_ workout: Workout, to url: URL) {
        do {
            try library.fileData(for: workout).write(to: url, options: .atomic)
        } catch {
            fileProblem = error.localizedDescription
        }
    }

    /// Copies a workout to a connected Garmin device. Returns false if it could not.
    func send(_ workout: Workout, to drive: GarminDrives.Drive) -> Bool {
        do {
            try garmin.send(library.fileData(for: workout), named: workout.name, to: drive)
            return true
        } catch {
            fileProblem = "Could not send the workout to \(drive.name): \(error.localizedDescription)"
            return false
        }
    }

    /// How the power meters are brought to one scale for the estimate.
    var meterCorrections: PowerCorrections {
        didSet {
            defaults.set(try? JSONEncoder().encode(meterCorrections), forKey: "meterCorrections")
        }
    }

    /// The corrections in force: what the rider entered, and otherwise what has been measured.
    var appliedCorrections: PowerCorrections {
        meterCorrections.filled(with: differences)
    }

    /// How each meter has read against the trainer.
    private(set) var differences: [MeterDifference] = []

    /// How the trainer's watts would become the reference's in a ride begun now; `nil` if
    /// the reference has not been related to the trainer.
    var availableConversion: PowerConversion? { appliedCorrections.conversion }

    /// The conversion the ride in progress began with.
    private var rideConversion: PowerConversion?

    /// The conversion in force. The demo rider has no trainer to convert from.
    var conversion: PowerConversion {
        demoMode ? .none : (isRiding ? rideConversion : nil) ?? availableConversion ?? .none
    }

    /// How a saved ride's trainer watts are shown: in the present reference's.
    func conversion(forRideInDemo demo: Bool) -> PowerConversion {
        demo ? .none : availableConversion ?? .none
    }

    /// The estimate, with the corrections applied; `nil` until the rides have been read.
    var powerEstimate: PowerEstimate? {
        powerSummary.map {
            PowerEstimate(rides: $0.rides, now: $0.date, corrections: appliedCorrections)
        }
    }

    /// The efforts of the saved and imported rides; `nil` until first read.
    private(set) var powerSummary: PowerSummary?
    private(set) var isImportingRides = false
    /// How the latest import went.
    private(set) var rideImportMessage: String?

    func refreshPowerSummary() async {
        let (store, saved, date) = (rideStore, rides, now())
        let summary = await Task.detached { store.powerSummary(of: saved, now: date) }.value
        powerSummary = summary
        // Setting it redraws what shows FTP, the sidebar too.
        if differences != summary.differences { differences = summary.differences }
    }

    /// Reads the rides new on a connected Garmin device into the power estimate.
    func importRides(from drive: GarminDrives.Drive) async {
        guard !isImportingRides, let path = drive.device.activityFolder else { return }
        let folder = drive.id.appending(path: path)
        await importPower(from: drive.name, shortLimit: "under 10 km") { history, date, trainer in
            try history.importActivities(
                from: folder, device: drive.name, now: date, trainerRides: trainer)
        }
    }

    /// Reads rides recorded by the Power Recorder on a phone, in files or folders of them, into
    /// the power estimate.
    func importRecorderRides(_ urls: [URL]) async {
        guard !isImportingRides else { return }
        await importPower(from: "the Power Recorder", shortLimit: "under 20 minutes") {
            history, date, trainer in
            var files: [URL] = []
            for url in urls {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let isFolder =
                    (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
                files += isFolder
                    ? (try FileManager.default.contentsOfDirectory(
                        at: url, includingPropertiesForKeys: nil)) : [url]
            }
            return history.importRecorderFiles(files, now: date, trainerRides: trainer)
        }
    }

    private func importPower(
        from name: String, shortLimit: String,
        read: @escaping @Sendable (inout PowerHistory, Date, [RideActivity]) throws
            -> PowerHistory.Report
    ) async {
        isImportingRides = true
        rideImportMessage = nil
        defer { isImportingRides = false }
        let (store, saved, date) = (rideStore, rides, now())
        let before = availableConversion
        do {
            let report = try await Task.detached {
                var history = store.powerHistory()
                let report = try read(&history, date, store.recent(saved, now: date))
                try store.save(history)
                return report
            }.value
            var parts = [report.added == 1 ? "1 ride added" : "\(report.added) rides added"]
            if report.short > 0 { parts.append("\(report.short) \(shortLimit) left out") }
            if report.old > 0 { parts.append("\(report.old) older than 90 days left out") }
            if report.failed > 0 { parts.append("\(report.failed) could not be read") }
            rideImportMessage = parts.joined(separator: ", ") + "."
        } catch {
            rideImportMessage =
                "Could not import rides from \(name): \(error.localizedDescription)"
        }
        await refreshPowerSummary()
        if let after = availableConversion, after != before, after != .none {
            var change = " \(after.meter.name) watts are now the trainer's × "
                + String(format: "%.3f", after.factor)
            if let before, before.meter == after.meter {
                change += String(format: " (was %.3f)", before.factor)
            }
            rideImportMessage = (rideImportMessage ?? "") + change + "."
        }
    }

    func eject(_ drive: GarminDrives.Drive) {
        garmin.eject(drive) { [weak self] reason in
            self?.fileProblem = "Could not eject \(drive.name): \(reason)"
        }
    }

    func remove(_ workout: Workout) {
        guard !(engine.isActive && engine.workout.id == workout.id) else { return }
        do {
            try library.remove(workout)
        } catch {
            fileProblem = error.localizedDescription
        }
        loadImported()
        // A file imported later under the same name must not take the removed one's place.
        if defaults.stringArray(forKey: "ownOrder") != nil {
            defaults.set(imported.map(\.id), forKey: "ownOrder")
        }
        if engine.workout.id == workout.id { select(builtIn[0]) }
    }

    // MARK: - Ride recording

    /// Passes the present moment to the recorder, and saves the ride when it is due.
    private func record() {
        if recorder == nil && engine.state != .running { return }
        let moment = RideRecorder.Moment(
            time: now(), timerSeconds: engine.totalElapsed, isRunning: engine.state == .running,
            step: engine.stepIndex, power: trainerPower, cadence: cadence, heartRate: heartRate,
            speed: ride.speed, distance: distance)
        if recorder == nil {
            recorder = RideRecorder(name: engine.workout.name, first: moment)
            lastSavedRide = nil
            reportedSaveProblem = false
        } else if engine.state != .finished || recorder?.isRunning == true {
            // After the finish nothing is added, even if saving has to be tried again.
            recorder?.update(moment)
        }
        if demoMode { recorder?.isDemo = true }

        switch engine.state {
        case .finished:
            // If this fails the recorder is kept, and saving is tried again.
            finishRecording()
        case .running, .paused:
            // Saved along the way, so that a crash loses little. Pausing saves at once.
            let unsaved = engine.totalElapsed - (autosaved?.timerSeconds ?? 0)
            if unsaved >= Self.autosaveInterval || (engine.state == .paused && unsaved > 0) {
                saveRide()
            }
        case .ready:
            break
        }
        noteUnsavedRides()
    }

    /// Tries to write every ride that is over. Returns false if any is still unsaved.
    @discardableResult
    func saveFinishedRides() -> Bool {
        if recorder != nil && !engine.isActive { finishRecording() }
        saveWaitingRides()
        noteUnsavedRides()
        return !hasUnsavedRide
    }

    private func finishRecording() {
        guard saveRide() else { return }
        lastSavedRide = rides.first { $0.id == autosaved?.id }
        recorder = nil
        autosaved = nil
    }

    /// Before leaving a finished workout: saves its ride, or sets it aside to be saved later.
    private func closeFinishedRecording() {
        guard let finished = recorder, !engine.isActive else { return }
        if !saveRide(), let ride = finished.activity {
            waiting.append((ride, autosaved?.id))
        }
        recorder = nil
        autosaved = nil
        rides = rideStore.list()
        noteUnsavedRides()
    }

    private func saveWaitingRides() {
        let before = waiting.count
        waiting.removeAll { (try? write($0.ride, replacing: $0.replaces)) != nil }
        if waiting.count < before { rides = rideStore.list() }
    }

    private func noteUnsavedRides() {
        let unsaved = !waiting.isEmpty || (recorder != nil && engine.state == .finished)
        if unsaved != hasUnsavedRide { hasUnsavedRide = unsaved }
    }

    /// Saves a ride, removing an earlier save under another name.
    private func write(_ ride: RideActivity, replacing old: String?) throws -> SavedRide {
        let saved = try rideStore.save(ride)
        // Turning on the demo during a ride changes its file name.
        if let old, old != saved.id { try? rideStore.delete(old) }
        return saved
    }

    /// Writes the ride so far. Returns false if it could not be written.
    @discardableResult
    private func saveRide() -> Bool {
        guard let activity = recorder?.activity else { return true }
        do {
            let saved = try write(activity, replacing: autosaved?.id)
            // The disk works, so earlier rides may be saved now too.
            saveWaitingRides()
            autosaved = (saved.id, activity.timerSeconds)
            // The list shows the ride in progress only once it is over.
            rides = rideStore.list().filter { engine.state == .finished || $0.id != saved.id }
            return true
        } catch {
            saveError = error.localizedDescription
            if !reportedSaveProblem {
                fileProblem = "Could not save the ride: \(error.localizedDescription)"
                reportedSaveProblem = true
            }
            return false
        }
    }

    func deleteRide(_ id: String) {
        do {
            try rideStore.delete(id)
        } catch {
            fileProblem = error.localizedDescription
        }
        if lastSavedRide?.id == id { lastSavedRide = nil }
        rides = rideStore.list().filter { $0.id != autosaved?.id || recorder == nil }
    }

    /// The FIT file of a workout, as it is saved.
    func fileData(for workout: Workout) -> Data {
        library.fileData(for: workout)
    }

    /// Offers a file to be saved where the rider chooses, reporting a failure to make it.
    func offerExport(named name: String, data: () throws -> Data) {
        do {
            exportOffer = ExportOffer(name: name, data: try data())
        } catch {
            fileProblem = error.localizedDescription
        }
    }

    func exportRide(_ ride: SavedRide, to url: URL) {
        do {
            try Data(contentsOf: rideStore.fitFile(ride.id)).write(to: url, options: .atomic)
        } catch {
            fileProblem = error.localizedDescription
        }
    }

    private func updateFTPTestResult() {
        ftpTestResult = FTPTestResult.estimate(
            in: engine.workout, samples: trace.map { ($0.position, $0.watts) }) ?? ftpTestResult
    }

    private func updateRampResult() {
        guard engine.workout.id == BuiltInWorkouts.rampTest.id,
              engine.stepIndex >= RampTestResult.firstTellingStep
        else { return }
        rampResult = RampTestResult(watts: trace.map(\.watts)) ?? rampResult
    }

    private func clearRecording() {
        rideConversion = nil
        rideFTP = nil
        ride.resetDistance()
        distance = 0
        lastSavedRide = nil
        trace = []
        energy = 0
        averagePower = 0
        lastSampleAt = -1
    }
}
