import DiagnosticsCore
import SwiftUI

/// One check: what it does, its settings, and what it found.
struct CheckView: View {
    let model: DiagnosticsModel
    let kind: CheckKind

    var body: some View {
        @Bindable var checks = model.checks
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Panel(title: kind.title) {
                    Text(kind.summary).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    settings($checks.options).disabled(checks.running != nil)
                    HStack(spacing: 12) {
                        if checks.running == kind {
                            Button("Stop Check", role: .destructive) { Task { await checks.stop() } }
                        } else {
                            Button("Run Check") { checks.start(kind) }
                                .buttonStyle(.borderedProminent)
                                .disabled(model.session.link != .ready || checks.running != nil)
                        }
                        if model.session.link != .ready, checks.running == nil {
                            Text("Connect a trainer first.").foregroundStyle(.secondary)
                        } else if let running = checks.running, running != kind {
                            Text("\(running.title) is running.").foregroundStyle(.secondary)
                        }
                    }
                }
                if checks.running == kind {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(checks.instruction).font(.title3.weight(.medium))
                        if let progress = checks.progress {
                            ProgressView(value: progress).accessibilityLabel("Progress")
                        } else {
                            ProgressView().controlSize(.small)
                        }
                    }
                }
                if kind == .erg, checks.running == .erg || checks.reports[.erg] != nil {
                    Panel(title: "Power") { PowerChart(session: model.session).frame(height: 190) }
                }
                if let report = checks.reports[kind] { results(report) }
            }
            .padding()
        }
    }

    @ViewBuilder private func settings(_ options: Binding<CheckOptions>) -> some View {
        switch kind {
        case .services, .control:
            EmptyView()
        case .connection:
            Picker("Duration", selection: options.connectionDuration) {
                Text("1 min").tag(60.0)
                Text("5 min").tag(300.0)
                Text("20 min").tag(1200.0)
                Text("60 min").tag(3600.0)
            }
            .fixedSize()
        case .erg:
            Grid(alignment: .leading, verticalSpacing: 8) {
                stepper("Lower Target", options.lowPower, 50...400, step: 10, unit: "W")
                stepper("Higher Target", options.highPower, 50...600, step: 10, unit: "W")
                GridRow {
                    Text("Time per Target")
                    Picker("Time per Target", selection: options.stepDuration) {
                        Text("40 s").tag(40.0)
                        Text("1 min").tag(60.0)
                        Text("2 min").tag(120.0)
                    }
                    .labelsHidden().fixedSize()
                }
            }
        case .reconnect:
            Grid(alignment: .leading, verticalSpacing: 8) {
                stepper("Rounds", options.cycles, 1...10, step: 1, unit: "")
                GridRow {
                    Text("Release From")
                    Picker("Release From", selection: options.load) {
                        ForEach(CheckOptions.Load.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }
                GridRow {
                    Text("Stay Connected Afterwards")
                    Picker("Stay Connected Afterwards", selection: options.releasePause) {
                        ForEach([3.0, 2, 1, 0], id: \.self) { Text("\(Int($0)) s").tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }
            }
            if options.wrappedValue.releasePause < DiagnosticSession.safeReleasePause {
                Label("Less than 3 s has left a Flux 2 refusing control until its power was unplugged.",
                      systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.yellow)
            }
        }
    }

    private func stepper(
        _ title: String, _ value: Binding<Int>, _ range: ClosedRange<Int>, step: Int, unit: String
    ) -> some View {
        GridRow {
            Text(title)
            Stepper(value: value, in: range, step: step) {
                Text(unit.isEmpty ? "\(value.wrappedValue)" : "\(value.wrappedValue) \(unit)")
                    .monospacedDigit().frame(width: 60, alignment: .trailing)
            }
            .accessibilityLabel(title)
        }
    }

    private func results(_ report: CheckReport) -> some View {
        Panel(title: "Results") {
            Text("Started \(report.startedAt.formatted(date: .omitted, time: .standard))"
                + (report.wasStopped ? ", stopped before it was done" : ""))
                .font(.caption).foregroundStyle(.secondary)
            ForEach(report.results) { result in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    VerdictIcon(verdict: result.verdict)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(result.title).fontWeight(.medium)
                        Text(result.detail).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}
