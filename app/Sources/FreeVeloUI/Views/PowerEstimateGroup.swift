import SwiftUI
import VeloCore

/// In Settings, under FTP, folded away until wanted: what recent rides say about it, and
/// importing rides from a Garmin device.
struct PowerEstimateGroup: View {
    let model: AppModel
    @AppStorage("showsEstimate") private var expanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            if let estimate = model.powerEstimate {
                headline(estimate)
                if !estimate.efforts.isEmpty { efforts(estimate) }
            } else {
                Text("Reading your rides…").foregroundStyle(.secondary)
            }
            importing
        } label: {
            HStack {
                Text("FTP Estimate from Your Rides")
                Spacer()
                Text(summary).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
        }
        .task(id: model.rides) { await model.refreshPowerSummary() }
        .onAppear { model.garmin.watch() }
        // An import started from the menu shows how it goes.
        .onChange(of: model.isImportingRides, initial: true) { _, importing in
            if importing { expanded = true }
        }
    }

    /// What the closed group says.
    private var summary: String {
        guard let estimate = model.powerEstimate else { return "reading…" }
        guard case .curve(let curve) = estimate.outcome else { return "no estimate" }
        return "at least \(curve.ftp) W" + (estimate.likelyTooLow ? ", likely too low" : "")
    }

    @ViewBuilder
    private func headline(_ estimate: PowerEstimate) -> some View {
        switch estimate.outcome {
        case .notEnoughEfforts:
            Text("""
                Not enough hard efforts yet. An estimate needs best efforts of 5 minutes or \
                less and of 12 minutes or more.
                """)
        case .noFit:
            Text("Your best efforts do not fit a power curve, so there is no estimate.")
        case .curve(let curve):
            let range = PowerProfile.ftpRange
            let ftp = min(max(curve.ftp, range.lowerBound), range.upperBound)
            if ftp > model.profile.ftp {
                LabeledContent("Your rides suggest at least \(ftp) W") {
                    Button("Use \(ftp) W") { model.profile.ftp = ftp }
                }
            } else {
                // Efforts short of all-out make the curve too low, so lowering FTP is not offered.
                Text("At least \(curve.ftp) W from short efforts")
            }
            if estimate.likelyTooLow {
                Label(
                    "Likely too low: your long rides point higher.",
                    systemImage: "exclamationmark.triangle")
            }
        }
    }

    @ViewBuilder
    private func efforts(_ estimate: PowerEstimate) -> some View {
        SubHeading(title: "Best Efforts, Last \(PowerEstimate.days) Days")
        ForEach(estimate.efforts, id: \.duration) { effort in
            ColumnRow(
                columns: [
                    "\(effort.duration / 60) min", "\(effort.watts) W", day(effort.date),
                    effort.meter.name,
                ],
                spoken: "\(effort.duration / 60) minutes, \(effort.watts) watts, "
                    + "\(day(effort.date)), from \(effort.meter.name)")
        }
        if !estimate.longRides.isEmpty {
            SubHeading(title: "Long Rides")
            ColumnRow(columns: ["Date", "Time", "Normalized", "Of FTP"])
                .foregroundStyle(.secondary)
            ForEach(estimate.longRides, id: \.start) { ride in
                let power = ride.normalizedPower ?? 0
                let share = Int((Double(power) / Double(model.profile.ftp) * 100).rounded())
                let hours = (ride.timerSeconds / 3600)
                    .formatted(.number.precision(.fractionLength(1)))
                ColumnRow(
                    columns: [day(ride.start), "\(hours) h", "\(power) W", "\(share) %"],
                    spoken: "\(day(ride.start)), \(Spoken.time(ride.timerSeconds)), normalized "
                        + "power \(power) watts, \(share) percent of FTP, from \(ride.meter.name)")
            }
        }
    }

    @ViewBuilder
    private var importing: some View {
        let drives = model.garmin.drives.filter { $0.device.activityFolder != nil }
        ForEach(drives) { drive in
            Button("Import Rides from \(drive.name)") {
                Task { await model.importRides(from: drive) }
            }
            .disabled(model.isImportingRides)
        }
        Button("Import Power Recorder Rides…") {
            FileActions.importRecorderRides(from: model)
        }
        .disabled(model.isImportingRides)
        Group {
            if model.isImportingRides {
                Text("Importing rides…")
            } else if let message = model.rideImportMessage {
                Text(message)
            }
            if drives.isEmpty {
                Text("Connect your Edge with a USB cable to import new rides.")
            }
            if let device = model.powerSummary?.device, let date = model.powerSummary?.imported {
                Text("Last imported from \(device), \(day(date)).")
            }
        }
        .foregroundStyle(.secondary)
    }

    private func day(_ date: Date) -> String {
        date.formatted(.dateTime.day().month(.abbreviated).locale(Locale(identifier: "en_GB")))
    }
}

/// A heading within a section.
struct SubHeading: View {
    let title: String

    var body: some View {
        Text(title).font(.headline).accessibilityAddTraits(.isHeader)
    }
}

/// Columns of equal width, read by VoiceOver as one sentence.
struct ColumnRow: View {
    let columns: [String]
    var spoken: String?

    var body: some View {
        HStack {
            ForEach(Array(columns.enumerated()), id: \.offset) { _, text in
                Text(text).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .monospacedDigit()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken ?? columns.joined(separator: ", "))
    }
}
