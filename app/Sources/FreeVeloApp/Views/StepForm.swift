import SwiftUI
import VeloCore

/// A one-line description of a step's length and targets.
enum StepSummary {
    static func text(_ step: WorkoutStep, profile: PowerProfile) -> String {
        var parts = [step.duration == .open ? "Until Next is pressed" : Format.duration(step.duration)]
        switch step.power {
        case .zone(let zone):
            parts.append("Power zone \(zone) (\(Format.target(profile.wattRange(zone: zone))))")
        case .watts(let range):
            parts.append(Format.target(range))
        case .percentFTP(let range):
            parts.append("\(Int(range.lowerBound.rounded()))–\(Int(range.upperBound.rounded())) % FTP "
                + "(\(Format.target(profile.watts(percent: range))))")
        case nil:
            break
        }
        if let heartRate = step.heartRate { parts.append(heartRate.text) }
        if let cadence = step.cadence {
            parts.append("\(cadence.lowerBound)–\(cadence.upperBound) rpm")
        }
        if let note = step.note { parts.append(note) }
        return parts.joined(separator: " · ")
    }
}

/// Edits one step.
struct StepForm: View {
    private enum DurationKind {
        case time, distance, open
    }

    @Binding var step: WorkoutStep
    let profile: PowerProfile

    var body: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 10) {
            GridRow {
                label("Step type")
                Picker("Step type", selection: intensity) {
                    ForEach(
                        [Intensity.warmup, .active, .interval, .recovery, .rest, .cooldown, .other],
                        id: \.self
                    ) { Text($0.title).tag($0) }
                }
                .labelsHidden().fixedSize()
            }
            GridRow {
                label("Name")
                TextField("Name", text: $step.name, prompt: Text(step.intensity.title))
                    .labelsHidden().textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Step name")
            }
            GridRow {
                label("Duration")
                HStack {
                    Picker("Duration", selection: durationKind) {
                        Text("Time").tag(DurationKind.time)
                        Text("Distance").tag(DurationKind.distance)
                        Text("Lap Button").tag(DurationKind.open)
                    }
                    .labelsHidden().fixedSize()
                    durationFields
                }
            }
            GridRow {
                label("Target")
                HStack {
                    Picker("Target", selection: targetKind) {
                        Text("No Target").tag(TargetKind.none)
                        Text("Power Zone").tag(TargetKind.powerZone)
                        Text("Power (W)").tag(TargetKind.powerWatts)
                        Text("Power (% FTP)").tag(TargetKind.powerPercent)
                        Text("Heart Rate Zone").tag(TargetKind.heartRateZone)
                        Text("Heart Rate (bpm)").tag(TargetKind.heartRateBPM)
                        Text("Heart Rate (% Max)").tag(TargetKind.heartRatePercent)
                    }
                    .labelsHidden().fixedSize()
                    targetFields
                }
            }
            if step.heartRate != nil {
                GridRow {
                    Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                    Text("Heart rate is shown as guidance. The trainer is not controlled by it.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            GridRow {
                label("Cadence")
                HStack {
                    Toggle("Cadence target", isOn: Binding(
                        get: { step.cadence != nil },
                        set: { step.cadence = $0 ? 85...95 : nil }))
                    .labelsHidden()
                    if let cadence = step.cadence {
                        rangeFields(
                            Double(cadence.lowerBound)...Double(cadence.upperBound),
                            limits: 1...250, unit: "rpm", of: "cadence"
                        ) { step.cadence = Int($0.lowerBound)...Int($0.upperBound) }
                    }
                }
            }
            GridRow {
                label("Notes")
                TextField("Notes", text: Binding(
                    get: { step.note ?? "" },
                    set: { step.note = $0.isEmpty ? nil : $0 }))
                .labelsHidden().textFieldStyle(.roundedBorder)
                .accessibilityLabel("Notes")
            }
        }
    }

    private func label(_ text: String) -> some View {
        Text(text).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
    }

    /// The name follows the step type until the rider writes their own.
    private var intensity: Binding<Intensity> {
        Binding(
            get: { step.intensity },
            set: { new in
                if step.name.isEmpty || step.name == step.intensity.title { step.name = new.title }
                step.intensity = new
            })
    }

    private var durationKind: Binding<DurationKind> {
        Binding(
            get: {
                switch step.duration {
                case .time: .time
                case .distance: .distance
                case .open: .open
                }
            },
            set: { kind in
                switch kind {
                case .time: step.duration = .time(300)
                case .distance: step.duration = .distance(1000)
                case .open: step.duration = .open
                }
            })
    }

    private var targetKind: Binding<TargetKind> {
        Binding(
            get: { step.targetKind },
            set: { step.setTargetKind($0, profile: profile) })
    }

    @ViewBuilder
    private var durationFields: some View {
        switch step.duration {
        case .time(let length):
            let total = Int(length.rounded())
            LiveField(label: "Minutes", value: Double(total / 60), range: 0...600) {
                step.duration = .time($0 * 60 + Double(total % 60))
            }
            Text("min")
            LiveField(label: "Seconds", value: Double(total % 60), range: 0...59) {
                step.duration = .time(Double(total / 60 * 60) + $0)
            }
            Text("s")
        case .distance(let metres):
            LiveField(label: "Kilometres", value: metres / 1000, range: 0.01...500, decimals: 2) {
                step.duration = .distance(($0 * 1000).rounded())
            }
            Text("km")
        case .open:
            Text("Ends when you press Next").font(.callout).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var targetFields: some View {
        switch (step.power, step.heartRate) {
        case (.zone(let zone), _):
            zonePicker(zone, count: 7) { step.power = .zone($0) }
            Text(Format.target(profile.wattRange(zone: zone))).foregroundStyle(.secondary)
        case (.watts(let range), _):
            rangeFields(range, limits: 1...2000, unit: "W", of: "power in watts") {
                step.power = .watts($0)
            }
        case (.percentFTP(let range), _):
            rangeFields(range, limits: 1...1000, unit: "%", of: "power in percent of FTP") {
                step.power = .percentFTP($0)
            }
        case (nil, .zone(let zone)):
            zonePicker(zone, count: 5) { step.heartRate = .zone($0) }
        case (nil, .bpm(let range)):
            rangeFields(
                Double(range.lowerBound)...Double(range.upperBound), limits: 30...250, unit: "bpm",
                of: "heart rate in beats per minute"
            ) { step.heartRate = .bpm(Int($0.lowerBound)...Int($0.upperBound)) }
        case (nil, .percentMax(let range)):
            rangeFields(
                Double(range.lowerBound)...Double(range.upperBound), limits: 1...100, unit: "%",
                of: "heart rate in percent of maximum"
            ) { step.heartRate = .percentMax(Int($0.lowerBound)...Int($0.upperBound)) }
        case (nil, nil):
            EmptyView()
        }
    }

    private func zonePicker(
        _ zone: Int, count: Int, set: @escaping (Int) -> Void
    ) -> some View {
        Picker("Zone", selection: Binding(get: { zone }, set: { set($0) })) {
            ForEach(1...count, id: \.self) { Text("Zone \($0)").tag($0) }
        }
        .labelsHidden().fixedSize()
    }

    /// Low and high fields. Entering one beyond the other moves the other along.
    private func rangeFields(
        _ range: ClosedRange<Double>, limits: ClosedRange<Double>, unit: String,
        of quantity: String, set: @escaping (ClosedRange<Double>) -> Void
    ) -> some View {
        // A file may hold values outside the usual limits.
        let low = min(limits.lowerBound, range.lowerBound)
        let high = max(limits.upperBound, range.upperBound)
        return HStack(spacing: 6) {
            LiveField(
                label: "Lowest \(quantity)", value: range.lowerBound, range: low...high,
                whileTyping: low...range.upperBound
            ) { set($0...max($0, range.upperBound)) }
            Text("–")
            LiveField(
                label: "Highest \(quantity)", value: range.upperBound, range: low...high,
                whileTyping: range.lowerBound...high
            ) { set(min($0, range.lowerBound)...$0) }
            Text(unit)
        }
    }
}

/// A number applied as it is typed, so that Save never misses an entry. Values that are only
/// acceptable once complete are applied on Return or when the field loses focus.
struct LiveField: View {
    let label: String
    let value: Double
    let range: ClosedRange<Double>
    var whileTyping: ClosedRange<Double>?
    var decimals = 0
    let set: (Double) -> Void

    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField(label, text: $text)
            .labelsHidden()
            .accessibilityLabel(label)
            .textFieldStyle(.roundedBorder)
            .multilineTextAlignment(.trailing)
            .monospacedDigit()
            .frame(width: 56)
            .focused($focused)
            .onAppear { text = format(value) }
            .onChange(of: text) { _, new in
                // Text that merely shows the value must not replace it with a rounded one.
                guard focused, new != format(value), let entered = parse(new),
                      (whileTyping ?? range).contains(entered)
                else { return }
                set(entered)
            }
            .onChange(of: value) { _, new in
                if !focused || parse(text) != new { text = format(new) }
            }
            .onChange(of: focused) { _, isFocused in
                if !isFocused { finish() }
            }
            .onSubmit {
                finish()
                // The next Return then reaches the dialog's default button.
                focused = false
            }
    }

    private func finish() {
        guard text != format(value) else { return }
        guard let entered = parse(text) else {
            text = format(value)
            return
        }
        let accepted = min(max(entered, range.lowerBound), range.upperBound)
        text = format(accepted)
        if accepted != value { set(accepted) }
    }

    private func parse(_ text: String) -> Double? {
        let number = Double(
            text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
        guard let number, number.isFinite else { return nil }
        let scale = pow(10, Double(decimals))
        return (number * scale).rounded() / scale
    }

    private func format(_ number: Double) -> String {
        number.formatted(.number.precision(.fractionLength(0...decimals)).grouping(.never))
    }
}
