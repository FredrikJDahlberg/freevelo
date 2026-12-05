import SwiftUI
import VeloCore

/// In Settings: the meters behind the recent rides, how they compare with the trainer, and
/// corrections that bring them to one scale.
struct PowerMeterSection: View {
    @Bindable var model: AppModel

    var body: some View {
        Section("Power Meters") {
            meterDifferences
            corrections
        }
    }

    @ViewBuilder
    private var corrections: some View {
        SubHeading(title: "Corrections")
        ForEach(meters, id: \.self) { meter in
            row(meter)
        }
        Button("Reset to Measured Values") { model.meterCorrections.clearEntries() }
            .disabled(!model.meterCorrections.hasEntries)
        Picker("Reference", selection: reference) {
            ForEach(meters.filter { $0 != .unknown }, id: \.self) { meter in
                Text(meter.name).tag(meter)
            }
        }
        Text("""
            A correction is applied to a meter's readings in the estimate, to match the \
            reference. A meter recorded alongside the trainer gets the measured correction \
            until you enter another. A trainer measures after the drivetrain, so it reads \
            systematically lower than pedal or crank power meters. Press Return to apply a value.
            """)
            .font(.callout).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .multilineTextAlignment(.leading)
    }

    /// The meters found on the bike, and how much each has read above or below the trainer.
    @ViewBuilder
    private var meterDifferences: some View {
        let measured = model.powerSummary?.differences ?? []
        let detected = Set(model.powerSummary?.recent.map(\.meter) ?? [])
            .union(measured.map(\.meter))
            .filter { if case .onBike = $0 { true } else { false } }
            .sorted { ($0.name, $0.key) < ($1.name, $1.key) }
        if !detected.isEmpty {
            SubHeading(title: "Power Meters, Compared with the Trainer")
            ColumnRow(columns: ["Meter", "Difference", "Compared"])
                .foregroundStyle(.secondary)
            ColumnRow(columns: ["Trainer", "base", ""], spoken: "Trainer, the base of the comparison")
            ForEach(detected, id: \.self) { meter in
                if let difference = measured.first(where: { $0.meter == meter }) {
                    let count = difference.rides == 1 ? "1 ride" : "\(difference.rides) rides"
                    let minutes = difference.seconds / 60
                    ColumnRow(
                        columns: [meter.name, signed(difference.percent), "\(count), \(minutes) min"],
                        spoken: "\(meter.name) read \(signed(difference.percent)) against the "
                            + "trainer, over \(count), \(minutes) minutes")
                } else {
                    ColumnRow(
                        columns: [meter.name, "–", "not measured"],
                        spoken: "\(meter.name) has not been compared with the trainer")
                }
            }
        }
    }

    private func signed(_ percent: Double) -> String {
        percent.formatted(
            .number.precision(.fractionLength(1)).sign(strategy: .always(includingZero: false))
                .locale(Locale(identifier: "en_US"))) + " %"
    }

    /// The trainer, the reference and whatever measured a recent ride.
    private var meters: [PowerMeter] {
        var found = Set(model.powerSummary?.recent.map(\.meter) ?? [])
        found.formUnion([.trainer, model.meterCorrections.reference])
        return found.sorted { order($0) < order($1) }
    }

    private func order(_ meter: PowerMeter) -> String {
        switch meter {
        case .trainer: "0"
        case .onBike: "1\(meter.name)\(meter.key)"
        case .unknown: "2"
        }
    }

    private var reference: Binding<PowerMeter> {
        Binding(
            get: { model.meterCorrections.reference },
            set: { model.meterCorrections.setReference($0) })
    }

    private func row(_ meter: PowerMeter) -> some View {
        let count = model.powerSummary?.recent.filter { $0.meter == meter }.count ?? 0
        var note = count == 1 ? "1 ride" : "\(count) rides"
        if case .onBike = meter {
            if model.meterCorrections.isEntered(meter) {
                note += ", entered"
            } else if model.powerSummary?.differences.contains(where: { $0.meter == meter }) == true {
                note += ", measured"
            } else {
                note += ", not measured"
            }
        }
        return LabeledContent {
            HStack(spacing: 4) {
                if meter == .unknown {
                    Text("not corrected").foregroundStyle(.secondary)
                } else if meter == model.meterCorrections.reference {
                    Text("reference").foregroundStyle(.secondary)
                } else {
                    NumberField(
                        label: "\(meter.name) correction in percent",
                        value: model.appliedCorrections.percent(meter), decimals: 1
                    ) { entered in
                        model.meterCorrections.setPercent(
                            entered, for: meter, measured: model.powerSummary?.differences ?? [])
                        return model.appliedCorrections.percent(meter)
                    }
                    Text("%").frame(width: 20, alignment: .leading)
                }
            }
        } label: {
            Text(meter.name)
            Text(note)
        }
    }
}
