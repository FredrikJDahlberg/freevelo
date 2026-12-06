import SwiftUI

struct ContentView: View {
    var model: RecorderModel
    @State private var choosing = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if model.isRestored {
                        Text("The last ride was interrupted. Resume to carry on with it in the same file, or Finish to keep it as it is.")
                            .font(.footnote).foregroundStyle(.orange)
                    }
                    live
                    controls
                }
                Section("Power Meter") { meterSection }
                Section("Rides") {
                    if model.rides.isEmpty {
                        Text("No rides yet").foregroundStyle(.secondary)
                    }
                    ForEach(model.rides) { ride in
                        ShareLink(item: ride.url) {
                            Label(ride.name, systemImage: "square.and.arrow.up")
                        }
                        .swipeActions {
                            Button("Delete", role: .destructive) { model.delete(ride) }
                        }
                    }
                }
                if let problem = model.problem {
                    Section { Text(problem).foregroundStyle(.red) }
                }
            }
            .navigationTitle("Pedal Recorder")
            .sheet(isPresented: $choosing) { DevicePicker(meter: model.meter) }
        }
    }

    private var live: some View {
        VStack(spacing: 4) {
            Text("\(model.power)").font(.system(size: 88, weight: .bold, design: .rounded))
                .monospacedDigit()
            Text("watts").foregroundStyle(.secondary)
            HStack(spacing: 24) {
                stat("Cadence", "\(model.cadence) rpm")
                stat("Average", "\(model.averagePower) W")
                stat("Time", Self.clock(model.timerSeconds))
                if let right = model.rightBalance {
                    stat("L/R", "\(Int((100 - right).rounded()))/\(Int(right.rounded()))")
                }
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Power \(model.power) watts, cadence \(model.cadence) rpm")
    }

    private var controls: some View {
        HStack {
            switch model.state {
            case .idle:
                Button("Start", systemImage: "play.fill") { model.start() }
                    .disabled(!model.meter.isConnected)
            case .recording:
                Button("Pause", systemImage: "pause.fill") { model.pause() }
                Button("Finish", systemImage: "stop.fill", role: .destructive) { model.finish() }
            case .paused:
                Button("Resume", systemImage: "play.fill") { model.start() }
                Button("Finish", systemImage: "stop.fill", role: .destructive) { model.finish() }
            }
        }
        .buttonStyle(.borderedProminent)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private var meterSection: some View {
        switch model.meter.state {
        case .connected(let name):
            LabeledContent("Connected", value: name)
            Button("Disconnect") { model.meter.disconnect() }
            Button("Forget", role: .destructive) { model.meter.forget() }
        case .connecting(let name):
            LabeledContent("Connecting", value: name)
            Button("Cancel") { model.meter.disconnect() }
        default:
            Button("Find Power Meter") { choosing = true }
        }
        if let message = model.meter.message {
            Text(message).foregroundStyle(.orange)
        }
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack {
            Text(value).font(.headline).monospacedDigit()
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
    }

    static func clock(_ seconds: TimeInterval) -> String {
        let total = Int(seconds)
        return String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60)
    }
}

struct DevicePicker: View {
    var meter: PowerMeterConnection
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if meter.found.isEmpty {
                    HStack { ProgressView(); Text("Wake the pedals by turning the cranks…") }
                }
                ForEach(meter.found) { device in
                    Button(device.name) {
                        meter.connect(device)
                        dismiss()
                    }
                }
            }
            .navigationTitle("Power Meters")
            .toolbar { Button("Cancel") { dismiss() } }
            .onAppear { meter.startScan() }
            .onDisappear { meter.stopScan() }
        }
    }
}

extension PowerMeterConnection {
    var isConnected: Bool { if case .connected = state { true } else { false } }
}
