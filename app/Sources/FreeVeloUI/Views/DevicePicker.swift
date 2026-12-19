import SwiftUI

/// Finds, chooses, disconnects and forgets one kind of Bluetooth device.
struct DevicePicker<Device: DeviceConnection>: View {
    let device: Device
    let noun: String
    let systemImage: String
    let hint: String
    let scan: () -> Void
    /// Called when the rider has chosen a device.
    let chosen: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch device.state {
            case .idle:
                Text("No \(noun) connected.")
                Button("Search Again", action: scan)
            case .scanning:
                if !device.found.isEmpty {
                    Text("Click your \(noun) to connect").font(.headline)
                    VStack(spacing: 6) {
                        ForEach(device.found) { found in
                            DeviceRow(name: found.name, systemImage: systemImage) {
                                device.connect(found)
                                chosen()
                            }
                        }
                    }
                }
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(device.found.isEmpty ? "Searching for a \(noun)…" : "Still searching…")
                        .foregroundStyle(.secondary)
                }
                caption(hint)
            case .connecting(let name):
                Text("Connecting to \(name)…")
                buttons("Cancel")
            case .connected(let name):
                Text("Connected to \(name).")
                buttons("Disconnect")
            }
            if let message = device.message {
                Text(message).font(.caption).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(width: 280, alignment: .leading)
        .padding()
    }

    @ViewBuilder
    private func buttons(_ disconnect: String) -> some View {
        HStack {
            Button(disconnect) { device.disconnect() }
            if device.isRemembered {
                Button("Forget") { device.forgetDevice() }
                    .help("Disconnect, and do not connect automatically again")
            }
        }
        if device.isRemembered {
            caption("FreeVelo connects to this \(noun) automatically when it opens.")
        }
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.caption).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// One device in the list, drawn so that it is plainly something to click.
private struct DeviceRow: View {
    let name: String
    let systemImage: String
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: systemImage).frame(width: 20).accessibilityHidden(true)
                Text(name).lineLimit(1)
                Spacer()
                Text("Connect").foregroundStyle(Color.accentColor)
                Image(systemName: "chevron.right").foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)
            }
            .padding(10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(
            Color.primary.opacity(hovering ? 0.18 : 0.08),
            in: RoundedRectangle(cornerRadius: 8))
        .onHover { hovering = $0 }
    }
}
