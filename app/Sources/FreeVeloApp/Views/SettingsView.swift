import SwiftUI
import VeloCore

/// FTP, the power zones it generates, auto-pause, countdown sounds and the rider's weight.
struct SettingsView: View {
    private enum Unit: String {
        case watts, percent
    }

    @Bindable var model: AppModel
    @AppStorage("zoneUnit") private var unit = Unit.watts

    var body: some View {
        Form {
            Section("Rider") {
                LabeledContent("Weight, without the bike") {
                    value(Double(model.weight), unit: "kg", label: "Rider weight") { kilos in
                        model.weight = Int(min(max(kilos.rounded(), 30), 200))
                        return Double(model.weight)
                    }
                }
            }

            Section("Workout") {
                Toggle("Auto-pause when you stop pedaling", isOn: $model.autoPause)
                Toggle("Countdown sounds before each step", isOn: $model.countdownSounds)
            }

            Section("Power") {
                LabeledContent {
                    value(Double(model.profile.ftp), unit: "W", label: "FTP") { watts in
                        let range = PowerProfile.ftpRange
                        model.profile.ftp = Int(min(
                            max(watts.rounded(), Double(range.lowerBound)),
                            Double(range.upperBound)))
                        return Double(model.profile.ftp)
                    }
                } label: {
                    Text("Functional Threshold Power")
                    if let ftpNote { Text(ftpNote) }
                }
                Picker("Reference Power Meter", selection: reference) {
                    ForEach(model.selectableMeters.filter { $0 != .unknown }, id: \.self) { meter in
                        Text(meter.name).tag(meter)
                    }
                }
                // A ride keeps the conversion and the FTP it began with.
                .disabled(model.isRiding)
                PowerEstimateGroup(model: model)
                PowerMeterGroup(model: model)
            }

            Section {
                Picker("Edit zones in", selection: $unit) {
                    Text("Watts").tag(Unit.watts)
                    Text("% of FTP").tag(Unit.percent)
                }
                .pickerStyle(.segmented)

                ForEach(1...7, id: \.self) { zone in
                    zoneRow("Zone \(zone)", zone: zone, bound: zone - 1)
                }
                zoneRow("Zone 7 upper limit", zone: 7, bound: 7)

                Button("Reset Zones to Defaults") { model.profile.zones = .standard }
                    .disabled(model.profile.zones == .standard)
            } header: {
                Text("Power Zones")
            } footer: {
                Text("""
                    Each value is where its zone starts. Zones are stored as % of FTP, so the \
                    watts follow when you change your FTP. Press Return to apply a value.
                    """)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .multilineTextAlignment(.leading)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460, height: 876)
    }

    private var reference: Binding<PowerMeter> {
        Binding(
            get: { model.meterCorrections.reference },
            set: { model.meterCorrections.setReference($0) })
    }

    /// What FTP was entered as, and how it reaches the trainer.
    private var ftpNote: String? {
        let reference = model.meterCorrections.reference
        let entered = model.enteredFTP
        var notes: [String] = []
        if entered.meter != reference {
            let unrelated = model.appliedCorrections.ratio(from: entered.meter) == nil
            notes.append(
                "Entered as \(entered.watts) W \(entered.meter.name)"
                    + (unrelated ? ", and used unchanged." : "."))
        }
        if reference != .trainer {
            if let conversion = model.availableConversion {
                notes.append("The trainer \(Format.difference(conversion)).")
            } else {
                notes.append(
                    "\(reference.name) has not been compared with the trainer, so the trainer "
                        + "is sent targets unchanged.")
            }
        }
        return notes.isEmpty ? nil : notes.joined(separator: " ")
    }

    private func zoneRow(_ title: String, zone: Int, bound: Int) -> some View {
        let percent = model.profile.zones.bounds[bound]
        let inWatts = unit == .watts
        return LabeledContent {
            HStack(spacing: 12) {
                // The zone's extent in the other unit. The last row is only a limit.
                if bound < 7 {
                    Text(extent(zone))
                        .font(.callout).monospacedDigit().foregroundStyle(.secondary)
                }
                value(
                    // Rounded halves upwards, like the targets on the ride screen.
                    inWatts ? model.profile.watts(percent: percent).rounded() : percent,
                    unit: inWatts ? "W" : "%", label: title, decimals: inWatts ? 0 : 1
                ) { entered in
                    model.profile.zones.setBound(
                        bound,
                        percent: inWatts ? model.profile.percent(watts: entered) : entered)
                    let stored = model.profile.zones.bounds[bound]
                    return inWatts ? model.profile.watts(percent: stored).rounded() : stored
                }
            }
        } label: {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(ZoneStyle.colour(zone: zone))
                    .frame(width: 5, height: 18)
                Text(title)
            }
        }
    }

    /// Percent when editing watts, and whole watts when editing percent.
    private func extent(_ zone: Int) -> String {
        if unit == .watts {
            let range = model.profile.zones.percentRange(zone)
            return "\(number(range.lowerBound, 1))–\(number(range.upperBound, 1)) %"
        }
        let range = model.profile.wattRange(zone: zone)
        let low = Int(range.lowerBound.rounded())
        // A zone ends just below where the next one starts.
        let high = Int(range.upperBound.rounded()) - (zone < 7 ? 1 : 0)
        return "\(low)–\(max(high, low)) W"
    }

    private func number(_ value: Double, _ decimals: Int) -> String {
        value.formatted(.number.precision(.fractionLength(0...decimals)).grouping(.never))
    }

    private func value(
        _ current: Double, unit: String, label: String, decimals: Int = 0,
        commit: @escaping (Double) -> Double
    ) -> some View {
        HStack(spacing: 4) {
            NumberField(label: label, value: current, decimals: decimals, commit: commit)
            Text(unit).frame(width: 20, alignment: .leading)
        }
    }
}

/// A number that is applied on Return or when the field loses focus, not on every keystroke,
/// so that limits do not interfere with typing.
struct NumberField: View {
    let label: String
    let value: Double
    let decimals: Int
    /// Applies an entry and returns the value that was accepted.
    let commit: (Double) -> Double

    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField(label, text: $text)
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            .multilineTextAlignment(.trailing)
            .monospacedDigit()
            .frame(width: 64)
            .focused($focused)
            .onAppear { text = format(value) }
            .onChange(of: value) { _, new in text = format(new) }
            .onChange(of: focused) { _, isFocused in
                if !isFocused { apply() }
            }
            .onSubmit(apply)
            .onDisappear(perform: apply)
    }

    private func apply() {
        // An untouched field must not replace the exact value with its rounded text.
        guard text != format(value) else { return }
        if let entered = Double(
            text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")),
            entered.isFinite {
            text = format(commit(entered))
        } else {
            text = format(value)
        }
    }

    private func format(_ number: Double) -> String {
        number.formatted(.number.precision(.fractionLength(0...decimals)).grouping(.never))
    }
}
