import SwiftUI
import VeloCore

/// The workout screen: live data on top, the workout graph and step list below, controls at the foot.
struct RideView: View {
    let model: AppModel
    @Bindable var screen: Screen

    private var engine: WorkoutEngine { model.engine }

    var body: some View {
        VStack(spacing: 12) {
            // Device warnings have their own rows, so they never hide the ride's status.
            warning(model.trainer)
            warning(model.heartRateMonitor)
            if let status {
                Banner(text: status.text, colour: status.colour)
            }
            if let rampSummary {
                Banner(text: rampSummary, colour: .blue)
            }
            HStack(spacing: 12) {
                powerPanel
                intervalPanel
                dataGrid
            }
            .frame(height: 230)

            HStack(spacing: 12) {
                graphPanel
                StepList(
                    engine: engine, profile: model.profile,
                    freeRidePower: model.adjustsFreeRidePower ? model.targetRange : nil)
                    .frame(width: 270)
            }

            controls
        }
        .padding(14)
        .background(Color(red: 0.06, green: 0.09, blue: 0.16))
        // What appears on screen during a ride is also said by VoiceOver.
        .onChange(of: engine.stepIndex) {
            if engine.state == .running { announce(stepAnnouncement) }
        }
        .onChange(of: status?.text) { _, text in announce(text) }
        .onChange(of: rampSummary) { _, text in announce(text) }
        .onChange(of: model.trainer.message) { _, text in announce(text) }
        .onChange(of: model.heartRateMonitor.message) { _, text in announce(text) }
    }

    private func announce(_ text: String?) {
        if let text { AccessibilityNotification.Announcement(text).post() }
    }

    private var stepAnnouncement: String {
        let step = engine.currentStep
        var parts = [step.name, Spoken.duration(step.duration)]
        if let target = model.targetRange { parts.append(Spoken.watts(target)) }
        // The note may ask the rider to do something, such as change the mode.
        if let guidance = step.guidance { parts.append(guidance) }
        return parts.joined(separator: ", ")
    }

    @ViewBuilder
    private func warning(_ device: some DeviceConnection) -> some View {
        if let message = device.message {
            Banner(text: message, colour: .orange) { device.dismissMessage() }
        }
    }

    private var status: (text: String, colour: Color)? {
        if engine.state == .finished {
            let saved = model.hasUnsavedRide
                ? ". The ride is not saved yet."
                : model.lastSavedRide == nil ? "" : ". Ride saved."
            return ("Workout complete: \(Format.clock(engine.totalElapsed)), "
                + "\(model.averagePower) W average, \(Format.distance(model.distance))"
                + saved, model.hasUnsavedRide ? .orange : .green)
        }
        if !model.hasPowerSource {
            if engine.isActive {
                return ("Paused without a trainer. The workout goes on once it is back and "
                    + "you pedal.", .yellow)
            }
            return ("Connect your trainer, or turn on Demo, to start.", .blue)
        }
        if engine.isAutoPaused {
            return ("Auto-paused. Start pedaling to resume.", .yellow)
        }
        return nil
    }

    /// The ramp or FTP test's result, whenever the rider is not busy riding.
    private var rampSummary: String? {
        engine.state == .running ? nil : testSummary
    }

    private var testSummary: String? {
        model.rampResult.map(describe) ?? model.ftpTestResult.map(describe)
    }

    private func describe(_ result: FTPTestResult) -> String {
        "FTP test: estimated FTP \(result.estimatedFTP) W, 95 % of an average of "
            + "\(result.averagePower) W. You can set your FTP in Settings."
    }

    private func describe(_ result: RampTestResult) -> String {
        "Ramp test: estimated FTP \(result.estimatedFTP) W, from a best minute of "
            + "\(result.bestMinute) W. You can set your FTP in Settings."
    }

    private var endMessage: String {
        let saved = "A saved ride appears under Rides in the sidebar."
        return testSummary.map { "\($0)\n\n\(saved)" } ?? saved
    }

    private var powerPanel: some View {
        let target = model.targetRange
        let colour = ZoneStyle.colour(watts: Double(model.power), profile: model.profile)
        return VStack(spacing: 4) {
            caption("Power · Zone \(model.profile.zone(watts: Double(model.power)))")
            Text("\(model.power)")
                .font(.system(size: 96, weight: .heavy, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(colour)
                .minimumScaleFactor(0.6)
                .lineLimit(1)
            Text(String(format: "%.1f W/kg", Double(model.power) / Double(model.weight)))
                .foregroundStyle(.secondary)
            if let wattsNote {
                Text(wattsNote).font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            Spacer(minLength: 0)
            if let target {
                Text("Target \(Format.target(target))").font(.title2.bold()).monospacedDigit()
                TargetBar(power: Double(model.power), target: target)
                    .frame(height: 10)
            } else {
                Text("No power target").font(.title3).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .panel()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Power")
        .accessibilityValue(spokenPower(target))
        .accessibilityAddTraits(.updatesFrequently)
    }

    private func spokenPower(_ target: ClosedRange<Double>?) -> String {
        let watts = Double(model.power)
        var parts = ["\(model.power) watts", "zone \(model.profile.zone(watts: watts))"]
        if let target {
            parts.append(Spoken.status(TargetStatus(watts: watts, target: target)))
            parts.append("target \(Spoken.watts(target))")
        } else {
            parts.append("no power target")
        }
        parts.append(String(format: "%.1f watts per kilogram", watts / Double(model.weight)))
        if let wattsNote { parts.append(wattsNote) }
        return parts.joined(separator: ", ")
    }

    /// Whose watts are shown, when that needs saying.
    private var wattsNote: String? {
        let conversion = model.conversion
        if conversion != .none {
            return "\(conversion.meter.name) watts · trainer \(Format.difference(conversion))"
        }
        let reference = model.meterCorrections.reference
        guard !model.demoMode, model.availableConversion == nil else {
            return nil
        }
        return "Trainer watts · \(reference.name) not compared"
    }

    private var intervalPanel: some View {
        let step = engine.currentStep
        // The last seconds of a step stand out, with or without sound.
        let ending = engine.countdown(speed: model.ride.speed) != nil
        let highlight = Color.yellow
        return VStack(spacing: 4) {
            caption("Step \(engine.stepIndex + 1) of \(engine.workout.steps.count)")
            Text(step.name).font(.title.bold()).lineLimit(1)
            Text(remainingInStep)
                .font(.system(size: 76, weight: .bold, design: .rounded))
                .monospacedDigit()
                .minimumScaleFactor(0.5)
                .lineLimit(1)
                .foregroundStyle(ending ? highlight : .primary)
            ProgressView(value: engine.stepProgress)
            // During the countdown the next step's note takes this place, so that the rider
            // knows in time if it asks them to do something.
            if ending, let upcoming = engine.nextStep?.guidance {
                Text("Next step: \(upcoming)")
                    .font(.callout.bold()).foregroundStyle(highlight).lineLimit(2)
            } else if let guidance = step.guidance {
                Text(guidance).font(.callout).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 0)
            if let next = engine.nextStep {
                Text("Next: \(next.name) · \(Format.duration(next.duration))\(targetSuffix(next))")
                    .font(ending ? .title3.bold() : .body)
                    .foregroundStyle(ending ? highlight : .secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            } else {
                Text("Last step")
                    .font(ending ? .title3.bold() : .body)
                    .foregroundStyle(ending ? highlight : .secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .panel()
        .overlay {
            if ending {
                RoundedRectangle(cornerRadius: 14).strokeBorder(highlight, lineWidth: 3)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "Step \(engine.stepIndex + 1) of \(engine.workout.steps.count), \(step.name)")
        .accessibilityValue(spokenProgress)
        .accessibilityAddTraits(.updatesFrequently)
    }

    private var spokenProgress: String {
        let step = engine.currentStep
        let remaining =
            switch step.duration {
            case .time(let length):
                "\(Spoken.time((length - engine.stepElapsed).rounded(.up))) left"
            case .distance(let length):
                "\(Spoken.distance(max(length - engine.stepDistance, 0))) left"
            case .open:
                "\(Spoken.time(engine.stepElapsed)) so far, ends when you press Next"
            }
        var parts = [remaining]
        if let guidance = step.guidance { parts.append(guidance) }
        if let next = engine.nextStep {
            parts.append("next: \(next.name), \(Spoken.duration(next.duration))")
            if engine.countdown(speed: model.ride.speed) != nil, let upcoming = next.guidance {
                parts.append(upcoming)
            }
        } else {
            parts.append("last step")
        }
        return parts.joined(separator: ", ")
    }

    private var remainingInStep: String {
        switch engine.currentStep.duration {
        case .time(let length):
            // Round up, so a step shows its full length at the start and 0:00 only when over.
            Format.clock((length - engine.stepElapsed).rounded(.up))
        case .distance(let length):
            Format.distance(max(length - engine.stepDistance, 0))
        case .open:
            Format.clock(engine.stepElapsed)
        }
    }

    private func targetSuffix(_ step: WorkoutStep) -> String {
        guard let power = step.power else { return "" }
        let range = power.wattRange(model.profile)
        let scale = Double(engine.intensity) / 100
        return " · " + Format.target((range.lowerBound * scale)...(range.upperBound * scale))
    }

    private var dataGrid: some View {
        let cadenceTarget = engine.currentStep.cadence.map {
            $0.lowerBound == $0.upperBound
                ? "target \($0.lowerBound)" : "target \($0.lowerBound)–\($0.upperBound)"
        }
        let speed = String(format: "%.1f", model.ride.speed * 3.6)
        let remaining = engine.remainingSeconds.rounded(.up)
        return Grid(horizontalSpacing: 8, verticalSpacing: 8) {
            GridRow {
                metric(
                    "Cadence", "\(model.cadence)", cadenceTarget ?? "rpm",
                    spoken: "\(model.cadence) revolutions per minute"
                        + (cadenceTarget.map { ", \($0)" } ?? ""))
                metric(
                    "Heart rate", model.heartRate.map(String.init) ?? "–", "bpm",
                    spoken: model.heartRate.map { "\($0) beats per minute" } ?? "no reading")
            }
            GridRow {
                metric("Speed", speed, "km/h", spoken: "\(speed) kilometres per hour")
                metric(
                    "Distance", String(format: "%.2f", model.distance / 1000), "km",
                    spoken: Spoken.distance(model.distance))
            }
            GridRow {
                metric(
                    "Elapsed", Format.clock(engine.totalElapsed), "avg \(model.averagePower) W",
                    spoken: "\(Spoken.time(engine.totalElapsed)), "
                        + "average \(model.averagePower) watts")
                // A free ride has no end to count down to.
                metric(
                    "Remaining", model.isFreeRide ? "–" : Format.clock(remaining),
                    model.isFreeRide
                        ? "open" : engine.workout.hasExactDuration ? "workout" : "estimate",
                    spoken: model.isFreeRide
                        ? "no set end"
                        : (engine.workout.hasExactDuration ? "" : "about ")
                            + Spoken.time(remaining))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func metric(
        _ title: String, _ value: String, _ unit: String, spoken: String
    ) -> some View {
        VStack(spacing: 0) {
            caption(title)
            Text(value)
                .font(.system(size: 28, weight: .bold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(unit).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(spoken)
        .accessibilityAddTraits(.updatesFrequently)
    }

    private func caption(_ text: String) -> some View {
        Text(text.uppercased()).font(.caption).foregroundStyle(.secondary)
    }

    private var graphPanel: some View {
        WorkoutGraph(
            workout: engine.workout, profile: model.profile, intensity: engine.intensity,
            position: engine.state == .ready ? nil : engine.position,
            trace: model.trace, rampResult: model.rampResult, showsFTP: true, ftpMeter: model.meterCorrections.reference,
            scrolls: engine.isActive, stepLengths: engine.stepLengths)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .panel()
    }

    /// One row of controls. A narrower window shows only the icons of the transport buttons, and
    /// one too narrow even for that puts the adjustments on a row of their own.
    private var controls: some View {
        ViewThatFits(in: .horizontal) {
            controlRow.labelStyle(.titleAndIcon)
            controlRow.labelStyle(.iconOnly)
            VStack(spacing: 8) {
                HStack(spacing: 12) {
                    transportButtons
                    Spacer(minLength: 0)
                    modeSelector
                }
                HStack(spacing: 24) {
                    Spacer(minLength: 0)
                    adjustments
                }
            }
            .labelStyle(.iconOnly)
        }
        .onChange(of: screen.confirmingEnd) { _, asking in
            // However the question closes. After ending the ride this does nothing.
            if !asking { model.releaseRide() }
        }
        .confirmationDialog("End this workout?", isPresented: $screen.confirmingEnd) {
            Button("Save Ride") { model.end(saving: true) }
            Button("Discard Ride", role: .destructive) { model.end(saving: false) }
        } message: {
            Text(endMessage)
        }
    }

    private var controlRow: some View {
        HStack(spacing: 8) {
            transportButtons
            Spacer(minLength: 0)
            // Further apart than the rest, so that each pair of buttons stays with its value.
            HStack(spacing: 24) { adjustments }
            Spacer(minLength: 0)
            modeSelector
        }
    }

    private var modeSelector: some View {
        ModeSelector(mode: Binding(get: { model.controlMode }, set: { model.controlMode = $0 }))
            .help("ERG: the trainer holds the target. Resistance: you reach it with your gears.")
    }

    @ViewBuilder
    private var transportButtons: some View {
        Group {
            Button("Previous", systemImage: "backward.end.fill") { model.back() }
                .keyboardShortcut(.leftArrow, modifiers: [])
                .disabled(!engine.isActive)
            Button(
                engine.state.startTitle,
                systemImage: engine.state == .running ? "pause.fill" : "play.fill"
            ) {
                model.startOrPause()
            }
            .keyboardShortcut(.space, modifiers: [])
            .buttonStyle(BigButtonStyle(fill: .accentColor))
            .disabled(engine.state != .running && !model.hasPowerSource)
            Button("Next", systemImage: "forward.end.fill") { model.skip() }
                .keyboardShortcut(.rightArrow, modifiers: [])
                .disabled(!engine.isActive)
            Button("End", systemImage: "stop.fill") { screen.askToEnd(model) }
                .disabled(!engine.isActive)
        }
        .buttonStyle(BigButtonStyle())
    }

    /// The up and down keys belong to base resistance in resistance mode, to the power on a free
    /// ride, to the demo rider's power on a demo step without a target, and otherwise to
    /// intensity. A free ride has no targets for intensity to scale.
    @ViewBuilder
    private var adjustments: some View {
        let resistance = model.controlMode == .resistance
        if resistance {
            Adjuster(
                name: "Resistance", value: String(format: "%.1f %%", model.baseGrade),
                arrowKeys: engine.isActive
            ) { model.adjustBaseGrade($0) }
        }
        if model.adjustsFreeRidePower {
            Adjuster(
                name: "Power", value: "\(model.freeRidePower) W",
                arrowKeys: engine.isActive
            ) { model.adjustFreeRidePower($0) }
        } else if model.adjustsDemoPower {
            Adjuster(
                name: "Demo Power", value: "\(model.demoFreeWatts) W",
                arrowKeys: engine.isActive
            ) { model.adjustDemoPower($0) }
        } else if !model.isFreeRide {
            Adjuster(
                name: "Intensity", value: "\(engine.intensity) %",
                arrowKeys: engine.isActive && !resistance
            ) { model.adjustIntensity($0) }
        }
    }
}

extension WorkoutEngine.State {
    /// What the start button and menu item do in this state.
    var startTitle: String {
        switch self {
        case .ready: "Start"
        case .running: "Pause"
        case .paused: "Resume"
        case .finished: "Ride Again"
        }
    }
}

/// A message across the top of the ride screen.
private struct Banner: View {
    let text: String
    let colour: Color
    var dismiss: (() -> Void)?

    var body: some View {
        Text(text)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .padding(.horizontal, 32)
            .overlay(alignment: .trailing) {
                if let dismiss {
                    Button("Dismiss", systemImage: "xmark", action: dismiss)
                        .labelStyle(.iconOnly)
                        .accessibilityLabel("Dismiss: \(text)")
                        .buttonStyle(.borderless)
                        .padding(.trailing, 10)
                }
            }
            .background(colour.opacity(0.2), in: RoundedRectangle(cornerRadius: 10))
    }
}

/// A value between buttons to lower and raise it, optionally bound to the down and up keys.
private struct Adjuster: View {
    /// What is adjusted: shown above the value, and tells the buttons apart in VoiceOver.
    let name: String
    let value: String
    let arrowKeys: Bool
    let adjust: (Int) -> Void

    var body: some View {
        HStack(spacing: 4) {
            button("Lower", "minus", .downArrow, -1)
            VStack(spacing: 0) {
                Text(name).foregroundStyle(.secondary)
                Text(value).monospacedDigit()
            }
            // As the buttons' text.
            .font(.title2.weight(.semibold))
            .lineLimit(1)
            .fixedSize()
            .accessibilityElement(children: .combine)
            button("Raise", "plus", .upArrow, 1)
        }
    }

    private func button(
        _ label: String, _ image: String, _ key: KeyEquivalent, _ direction: Int
    ) -> some View {
        Button(label, systemImage: image) { adjust(direction) }
            .labelStyle(.iconOnly)
            .buttonStyle(BigButtonStyle())
            .accessibilityLabel("\(label) \(name)")
            .keyboardShortcut(arrowKeys ? KeyboardShortcut(key, modifiers: []) : nil)
    }
}

/// ERG or Resistance, as two large segments; the chosen one is filled.
private struct ModeSelector: View {
    @Binding var mode: ControlMode

    var body: some View {
        HStack(spacing: 4) {
            segment("ERG", .erg)
            segment("Resistance", .resistance)
        }
        .padding(4)
        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 15))
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Trainer mode")
    }

    private func segment(_ title: String, _ value: ControlMode) -> some View {
        let chosen = mode == value
        return Button(title) { mode = value }
            .buttonStyle(BigButtonStyle(fill: chosen ? .accentColor : .clear))
            .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

/// Shows where the current power sits relative to the target range.
private struct TargetBar: View {
    let power: Double
    let target: ClosedRange<Double>

    var body: some View {
        Canvas { context, size in
            let middle = (target.lowerBound + target.upperBound) / 2
            // The bar spans half to one and a half times the target.
            let span = max(middle, 1)
            func x(_ watts: Double) -> Double {
                min(max((watts - span * 0.5) / span, 0), 1) * size.width
            }
            let low = target.lowerBound * (1 - TargetStatus.tolerance)
            let high = target.upperBound * (1 + TargetStatus.tolerance)
            let onTarget = TargetStatus(watts: power, target: target) == .onTarget

            let track = Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 5)
            context.fill(track, with: .color(.white.opacity(0.1)))
            let zone = CGRect(x: x(low), y: 0, width: x(high) - x(low), height: size.height)
            context.fill(Path(zone), with: .color(.green.opacity(0.4)))
            let marker = CGRect(
                x: min(max(x(power) - 3, 0), size.width - 6), y: 0, width: 6, height: size.height)
            context.fill(
                Path(roundedRect: marker, cornerRadius: 3),
                with: .color(onTarget ? .green : .red))
        }
        // The power panel says the same in words.
        .accessibilityHidden(true)
    }
}

private struct StepList: View {
    let engine: WorkoutEngine
    let profile: PowerProfile
    /// The power held on a free ride in ERG mode, which its step does not name.
    let freeRidePower: ClosedRange<Double>?

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(Array(engine.workout.steps.enumerated()), id: \.offset) { index, step in
                        row(index, step).id(index)
                    }
                }
            }
            .onChange(of: engine.stepIndex) { _, index in
                withAnimation { proxy.scrollTo(index, anchor: .center) }
            }
            .onChange(of: engine.workout.id) { proxy.scrollTo(0, anchor: .top) }
        }
        .panel()
    }

    private func row(_ index: Int, _ step: WorkoutStep) -> some View {
        let current = index == engine.stepIndex && engine.state != .finished
        let done = engine.isDone(step: index)
        let range = step.power?.wattRange(profile)
        let scale = Double(engine.intensity) / 100
        let scaled = freeRidePower
            ?? range.map { ($0.lowerBound * scale)...($0.upperBound * scale) }
        return HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 2)
                .fill(scaled.map {
                    ZoneStyle.colour(watts: ($0.lowerBound + $0.upperBound) / 2, profile: profile)
                } ?? .gray)
                .frame(width: 5, height: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text(step.name).lineLimit(1)
                Text(scaled.map(Format.target) ?? step.heartRate?.text ?? "No power target")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text(Format.duration(step.duration)).monospacedDigit()
        }
        .padding(6)
        .background(current ? Color.white.opacity(0.14) : .clear,
                    in: RoundedRectangle(cornerRadius: 8))
        .opacity(done ? 0.4 : 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(index + 1), \(step.name)")
        .accessibilityValue([
            scaled.map {
                "\(Spoken.watts($0)), zone "
                    + "\(profile.zone(watts: ($0.lowerBound + $0.upperBound) / 2))"
            } ?? step.heartRate?.text ?? "no power target",
            Spoken.duration(step.duration),
            done ? "done" : current ? "current step"
                : engine.state == .finished ? "not completed" : "to come",
        ].joined(separator: ", "))
        .accessibilityAddTraits(current ? .isSelected : [])
    }
}
