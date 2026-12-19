import DiagnosticsCore
import SwiftUI
import VeloCore

/// What the trainer sends now, and commands to send to it by hand.
struct LiveView: View {
    let session: DiagnosticSession
    let isChecking: Bool

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                Readings(session: session)
                Panel(title: "Power") { PowerChart(session: session).frame(height: 150) }
                ControlPanel(session: session, isChecking: isChecking)
            }
            .padding()
        }
    }
}

private struct Readings: View {
    let session: DiagnosticSession

    var body: some View {
        let latest = session.link == .ready ? session.latest : nil
        HStack(spacing: 10) {
            tile("Power", session.link == .ready ? session.samples.last?.power : nil, "W", "watts")
            tile("Cadence", latest?.cadence, "rpm", "revolutions per minute")
            tile("Speed", latest?.speed, "km/h", "kilometres per hour", digits: 1)
            tile("Signal", session.link == .ready ? session.signal.map(Double.init) : nil,
                 "dBm", "decibel milliwatts")
            tile("Bike Data", session.link == .ready
                 ? session.monitor?.packets[GATT.bikeData]?.rate : nil,
                 "a second", "packets a second", digits: 1)
        }
    }

    private func tile(
        _ name: String, _ value: Double?, _ unit: String, _ spokenUnit: String, digits: Int = 0
    ) -> some View {
        let number = value.map {
            $0.formatted(.number.precision(.fractionLength(digits)).locale(Locale(identifier: "en_US")))
        }
        return VStack(alignment: .leading, spacing: 2) {
            Text(name).font(.caption).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(number ?? "–").font(.title.weight(.semibold)).monospacedDigit()
                Text(unit).font(.caption).foregroundStyle(.secondary)
            }
            .lineLimit(1)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(number.map { "\($0) \(spokenUnit)" } ?? "No reading")
    }
}

private struct ControlPanel: View {
    let session: DiagnosticSession
    let isChecking: Bool

    @State private var watts = 100
    @State private var grade = 2.0
    @State private var level = 10.0
    @State private var bytes = ""

    var body: some View {
        Panel(title: "Send a Command") {
            Text("Only what you send goes to the trainer: it is not asked for control first, and "
                + "nothing is sent again. In ERG the trainer holds the power even at a standstill.")
                .font(.callout).foregroundStyle(.secondary)
            Group {
                HStack {
                    button("Request Control", .requestControl)
                    button("Start", .start)
                    button("Pause", .pause)
                    button("Stop", .stop)
                    button("Reset", .reset)
                    Spacer()
                    Button("Flat Road") { send(.flatRoad) }.buttonStyle(.borderedProminent)
                        .help("Takes the load off")
                }
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                    GridRow {
                        Text("Target Power")
                        Stepper(value: $watts, in: 0...1000, step: 10) {
                            Text("\(watts) W").monospacedDigit().frame(width: 70, alignment: .trailing)
                        }
                        button("Send Power", .mode(.erg(watts: watts)))
                    }
                    GridRow {
                        Text("Road Grade")
                        Stepper(value: $grade, in: -10...15, step: 0.5) {
                            Text("\(tenths(grade)) %").monospacedDigit()
                                .frame(width: 70, alignment: .trailing)
                        }
                        button("Send Grade", .mode(.simulation(grade: grade)))
                    }
                    GridRow {
                        Text("Resistance Level")
                        Stepper(value: $level, in: 0...25, step: 0.5) {
                            Text(tenths(level)).monospacedDigit()
                                .frame(width: 70, alignment: .trailing)
                        }
                        button("Send Level", .resistance(level))
                    }
                    GridRow {
                        Text("Bytes")
                        TextField("05 64 00", text: $bytes)
                            .font(.body.monospaced()).frame(width: 180)
                            .accessibilityLabel("Bytes in hexadecimal")
                        Button("Send Bytes") {
                            if let data = Hex.data(bytes) { send(.raw(data)) }
                        }
                        .disabled(Hex.data(bytes) == nil)
                        .help("Goes to the Control Point as it is. 13 starts a spin down, which can change the trainer's calibration.")
                    }
                }
            }
            .disabled(!session.canSend || isChecking)

            if isChecking {
                Text("A check is running.").foregroundStyle(.secondary)
            } else if let last = session.lastOutcome {
                Label("\(last.command): \(last.outcome.text)",
                      systemImage: last.outcome.succeeded ? "checkmark.circle" : "exclamationmark.triangle")
                    .foregroundStyle(last.outcome.succeeded ? Color.secondary : .yellow)
            }
        }
    }

    /// With a point, as in the traffic, whatever the system's language.
    private func tenths(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1)).locale(Locale(identifier: "en_US")))
    }

    private func button(_ title: String, _ command: ControlCommand) -> some View {
        Button(title) { send(command) }
    }

    private func send(_ command: ControlCommand) {
        Task { await session.send(command) }
    }
}
