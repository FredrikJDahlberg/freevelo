import SwiftUI
import VeloCore

/// In Settings, under the reference power meter, folded away until wanted: the meters behind the recent rides, how
/// they compare with the trainer, and corrections that bring them to one scale.
struct PowerMeterGroup: View {
    @Bindable var model: AppModel
    @AppStorage("showsPowerMeters") private var expanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            meterDifferences
            corrections
        } label: {
            HStack {
                Text("Power Meter Comparison")
                Spacer()
                Text(summary).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
        }
    }

    /// What the closed group says: how the reference compares with the trainer, or with the
    /// trainer as reference, how many meters have been compared with it.
    private var summary: String {
        let reference = model.meterCorrections.reference
        guard reference != .trainer else {
            return switch model.differences.count {
            case 0: "no meter measured"
            case 1: "1 meter measured"
            case let count: "\(count) meters measured"
            }
        }
        guard let difference = model.differences.first(where: { $0.meter == reference }) else {
            return "\(reference.name) not measured"
        }
        return "\(reference.name) \(signed(difference.percent)) vs trainer"
    }

    @ViewBuilder
    private var corrections: some View {
        SubHeading(title: "Corrections")
        ForEach(model.selectableMeters, id: \.self) { meter in
            row(meter)
        }
        Button("Reset to Measured Values") { model.meterCorrections.clearEntries() }
            .disabled(!model.meterCorrections.hasEntries)
        Text("A trainer reads systematically lower than pedal or crank meters.")
            .font(.callout).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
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
            SubHeading(title: "Compared with the Trainer")
            ColumnRow(columns: ["Power Meter", "Difference", "Compared"])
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

extension AppModel {
    /// The trainer, the reference and whatever measured a recent ride.
    var selectableMeters: [PowerMeter] {
        var found = Set(powerSummary?.recent.map(\.meter) ?? [])
        found.formUnion([.trainer, meterCorrections.reference])
        return found.sorted { order($0) < order($1) }
    }

    private func order(_ meter: PowerMeter) -> String {
        switch meter {
        case .trainer: "0"
        case .onBike: "1\(meter.name)\(meter.key)"
        case .unknown: "2"
        }
    }
}
