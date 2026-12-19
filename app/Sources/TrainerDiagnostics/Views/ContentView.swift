import DiagnosticsCore
import SwiftUI

struct ContentView: View {
    @Bindable var model: DiagnosticsModel

    var body: some View {
        NavigationSplitView {
            List(selection: $model.page) {
                Label("Trainer", systemImage: "info.circle").tag(Page.trainer)
                Label("Live and Control", systemImage: "waveform.path.ecg").tag(Page.live)
                Section("Checks") {
                    ForEach(CheckKind.allCases) { kind in
                        CheckRow(checks: model.checks, kind: kind).tag(Page.check(kind))
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210)
            .safeAreaInset(edge: .bottom) { ConnectionStatus(model: model) }
        } detail: {
            VSplitView {
                page
                    .frame(maxWidth: .infinity, minHeight: 400, idealHeight: 560, maxHeight: .infinity)
                TrafficView(session: model.session)
                    .frame(maxWidth: .infinity, minHeight: 130, idealHeight: 220, maxHeight: 280)
            }
        }
        .toolbar {
            Button("Save Report…", systemImage: "square.and.arrow.up") { model.saveReport() }
                .disabled(model.session.profile == nil)
                .help("Save the findings as a Markdown file")
        }
        .alert("The report could not be saved", isPresented: Binding(
            get: { model.saveProblem != nil }, set: { if !$0 { model.saveProblem = nil } })
        ) {} message: { Text(model.saveProblem ?? "") }
    }

    @ViewBuilder private var page: some View {
        switch model.page ?? .trainer {
        case .trainer: TrainerView(model: model)
        case .live: LiveView(session: model.session, isChecking: model.checks.running != nil)
        case .check(let kind): CheckView(model: model, kind: kind).id(kind)
        }
    }
}

private struct CheckRow: View {
    let checks: CheckRunner
    let kind: CheckKind

    var body: some View {
        HStack {
            Label(kind.title, systemImage: kind.systemImage)
            Spacer()
            if checks.running == kind {
                ProgressView().controlSize(.small).accessibilityLabel("Running")
            } else if let verdict = checks.reports[kind]?.verdict {
                VerdictIcon(verdict: verdict)
            }
        }
    }
}

/// The state of the connection, at the foot of the sidebar.
private struct ConnectionStatus: View {
    let model: DiagnosticsModel

    var body: some View {
        let session = model.session
        HStack(spacing: 8) {
            Circle()
                .fill(session.link == .ready ? Color.green : session.link == .disconnected ? .gray : .orange)
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(session.link.text).font(.callout)
                if session.link != .disconnected, let name = session.profile?.name {
                    Text(name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer()
            if session.link != .disconnected {
                Button("Disconnect", systemImage: "xmark.circle") { model.disconnect() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .disabled(session.link == .releasing)
                    .help("Set a flat road, wait 3 s and disconnect")
            }
        }
        .padding(12)
    }
}

extension DiagnosticSession.Link {
    var text: String {
        switch self {
        case .disconnected: "Not Connected"
        case .connecting: "Connecting…"
        case .settingUp: "Reading Services…"
        case .ready: "Connected"
        case .releasing: "Releasing…"
        }
    }
}

extension CheckKind {
    var systemImage: String {
        switch self {
        case .services: "list.bullet.rectangle"
        case .control: "slider.horizontal.3"
        case .connection: "antenna.radiowaves.left.and.right"
        case .erg: "gauge.with.needle"
        case .reconnect: "arrow.triangle.2.circlepath"
        }
    }
}

struct VerdictIcon: View {
    let verdict: Verdict

    var body: some View {
        Image(systemName: symbol).foregroundStyle(color).accessibilityLabel(label)
    }

    private var symbol: String {
        switch verdict {
        case .information: "info.circle"
        case .passed: "checkmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .failed: "xmark.octagon.fill"
        }
    }

    private var color: Color {
        switch verdict {
        case .information: .secondary
        case .passed: .green
        case .warning: .yellow
        case .failed: .red
        }
    }

    private var label: String {
        switch verdict {
        case .information: "Note"
        case .passed: "Passed"
        case .warning: "Warning"
        case .failed: "Failed"
        }
    }
}

/// A titled block on a page.
struct Panel<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
    }
}
