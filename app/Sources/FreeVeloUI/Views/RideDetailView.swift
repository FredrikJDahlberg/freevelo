import SwiftUI
import VeloCore

/// A saved ride: its totals, its laps and what can be done with its file.
struct RideDetailView: View {
    let model: AppModel
    @Bindable var screen: Screen
    let ride: SavedRide

    @State private var contents: Result<RideActivity, Error>?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            switch contents {
            case .success(let activity):
                let conversion = model.conversion(forRideInDemo: activity.isDemo)
                let shown = activity.converted(conversion)
                totals(shown, conversion: conversion)
                laps(shown.lapSummaries)
            case .failure(let error):
                ContentUnavailableView(
                    "The ride cannot be read", systemImage: "exclamationmark.triangle",
                    description: Text(error.localizedDescription))
            case nil:
                Spacer()
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(red: 0.06, green: 0.09, blue: 0.16))
        .task(id: ride) {
            contents = Result { try model.rideStore.load(ride) }
        }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(ride.isDemo ? "\(ride.name) (demo)" : ride.name).font(.title.bold())
                Text(ride.start.formatted(date: .complete, time: .shortened))
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Spacer()
            Button("Export FIT File…", systemImage: "square.and.arrow.up") {
                FileActions.export(ride, from: model)
            }
#if os(macOS)
            Button("Show in Finder", systemImage: "folder") {
                FileActions.showInFinder(ride, from: model)
            }
#endif
            Button("Delete…", systemImage: "trash", role: .destructive) {
                screen.deletingRide = ride
            }
        }
        .controlSize(.large)
    }

    private func totals(_ activity: RideActivity, conversion: PowerConversion) -> some View {
        let totals = activity.statistics
        let load = activity.load(ftp: model.profile.ftp)
        return VStack(alignment: .leading, spacing: 6) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 8)], spacing: 8) {
                tile("Time", Format.clock(activity.timerSeconds),
                     spoken: Spoken.duration(.time(activity.timerSeconds)))
                tile("Distance", Format.distance(activity.distance))
                tile("Average Power", watts(totals.averagePower))
                tile("Normalized Power", totals.normalizedPower.map(watts))
                tile("Maximum Power", watts(totals.maximumPower))
                tile("Average W/kg", String(
                    format: "%.1f", Double(totals.averagePower) / Double(model.weight)))
                tile("Intensity", load.map { String(format: "%.2f", $0.intensity) })
                tile("Training Load", load.map { "\($0.score)" })
                tile("Average Cadence", totals.averageCadence.map { "\($0) rpm" })
                tile("Maximum Cadence", totals.maximumCadence.map { "\($0) rpm" })
                tile("Average Heart Rate", totals.averageHeartRate.map { "\($0) bpm" })
                tile("Maximum Heart Rate", totals.maximumHeartRate.map { "\($0) bpm" })
                tile("Work", "\(Int((Double(totals.work) / 1000).rounded())) kJ")
                tile("Calories", "\(totals.calories) kcal")
            }
            Group {
                Text("Intensity, training load and W/kg use the FTP and weight now in Settings.")
                if conversion != .none {
                    Text("""
                        Power is in \(conversion.meter.name) watts, the trainer's × \
                        \(String(format: "%.3f", conversion.factor)). The file keeps the \
                        trainer's readings.
                        """)
                }
            }
            .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func tile(_ title: String, _ value: String?, spoken: String? = nil) -> some View {
        VStack(spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value ?? "–").font(.title2.bold()).monospacedDigit()
        }
        .frame(maxWidth: .infinity)
        .panel()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(spoken ?? value ?? "not available")
    }

    private func laps(_ laps: [LapSummary]) -> some View {
        Table(laps) {
            TableColumn("Lap") { Text("\($0.number)") }
            TableColumn("Time") { lap in
                Text(Format.clock(lap.timerSeconds))
                    .accessibilityLabel(Spoken.duration(.time(lap.timerSeconds)))
            }
            TableColumn("Average Power") { Text(watts($0.statistics.averagePower)) }
            TableColumn("Maximum Power") { Text(watts($0.statistics.maximumPower)) }
            TableColumn("Cadence") { lap in
                Text(lap.statistics.averageCadence.map { "\($0) rpm" } ?? "–")
            }
            TableColumn("Heart Rate") { lap in
                Text(lap.statistics.averageHeartRate.map { "\($0) bpm" } ?? "–")
            }
        }
        .monospacedDigit()
        .accessibilityLabel("Laps")
    }

    private func watts(_ value: Int) -> String { "\(value) W" }
}
