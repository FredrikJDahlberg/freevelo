import DiagnosticsCore
import SwiftUI
import VeloCore

/// Finds a trainer, and then shows what it is and offers.
struct TrainerView: View {
    let model: DiagnosticsModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if model.isFreeVeloOpen {
                    Label("FreeVelo is open. Quit it first, or the two apps may compete for the trainer.",
                          systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.yellow)
                }
                if model.session.link == .disconnected { finder }
                if let profile = model.session.profile, !profile.services.isEmpty {
                    details(profile)
                }
            }
            .padding()
        }
    }

    private var finder: some View {
        Panel(title: "Connect a Trainer") {
            let bluetooth = model.bluetooth
            Text("Close other apps that use the trainer. Many trainers take one Bluetooth connection at a time.")
                .foregroundStyle(.secondary)
            ForEach(bluetooth.found) { found in
                HStack {
                    VStack(alignment: .leading) {
                        Text(found.name)
                        if found.isInUse {
                            Text("Another app on this Mac is connected to it")
                                .font(.caption).foregroundStyle(.yellow)
                        } else if let signal = found.signal {
                            Text("Signal \(signal) dBm").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Button("Connect") { model.connect(found) }
                        .accessibilityLabel("Connect to \(found.name)")
                }
                .padding(10)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
            }
            if let problem = bluetooth.problem { Text(problem).foregroundStyle(.orange) }
            HStack {
                if bluetooth.isSearching {
                    ProgressView().controlSize(.small)
                    Text("Searching…").foregroundStyle(.secondary)
                    Button("Stop") { bluetooth.stopSearching() }
                } else {
                    Button("Search for Trainers") { bluetooth.search() }
                        .buttonStyle(.borderedProminent)
                }
                Spacer()
                Button("Use Simulated Trainer") { model.connectSimulated() }
                    .help("Try the app without a trainer")
            }
        }
    }

    @ViewBuilder private func details(_ profile: TrainerProfile) -> some View {
        Panel(title: profile.name) {
            if model.session.link == .disconnected {
                Text("As it was when last connected.").font(.caption).foregroundStyle(.secondary)
            }
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 18, verticalSpacing: 6) {
                ForEach(["2A29", "2A24", "2A27", "2A26", "2A28"], id: \.self) { uuid in
                    if let value = profile.information(uuid) { row(GATT.name(uuid) ?? uuid, value) }
                }
                if let features = profile.values[GATT.feature] {
                    let parts = FTMSText.features(features).components(separatedBy: "; can set: ")
                    row("Reports", parts[0].replacingOccurrences(of: "reports: ", with: ""))
                    if parts.count > 1 { row("Can Set", parts[1]) }
                }
                if let range = profile.values[GATT.powerRange] {
                    row("Power Range", FTMSText.powerRange(range))
                }
            }
        }
        Panel(title: "Services") {
            ForEach(profile.services) { service in
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(GATT.name(service.uuid) ?? "Maker's Own Service").fontWeight(.medium)
                        Text(service.uuid).font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                    ForEach(service.characteristics) { characteristic in
                        HStack(alignment: .firstTextBaseline) {
                            Text(GATT.name(characteristic.uuid) ?? characteristic.uuid)
                            Text(characteristic.properties.sorted().joined(separator: ", "))
                                .foregroundStyle(.secondary)
                        }
                        .font(.callout)
                        .padding(.leading, 14)
                    }
                }
            }
        }
        .textSelection(.enabled)
    }

    private func row(_ name: String, _ value: String) -> some View {
        GridRow {
            Text(name).foregroundStyle(.secondary)
            Text(value).textSelection(.enabled)
        }
    }
}
