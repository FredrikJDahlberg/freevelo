import AppKit
import DiagnosticsCore
import Observation
import UniformTypeIdentifiers
import VeloCore

/// A page of the window.
enum Page: Hashable {
    case trainer, live
    case check(CheckKind)
}

@MainActor @Observable
final class DiagnosticsModel {
    let session: DiagnosticSession
    let checks: CheckRunner
    let bluetooth = BluetoothCenter()
    let log: TrainerLog

    /// Every message goes here, apart from FreeVelo's own log.
    static let standardLog = TrainerLog(
        file: URL.libraryDirectory.appending(path: "Logs/FreeVelo Diagnostics/diagnostics.log"))

    var page: Page? = .trainer
    private(set) var isFreeVeloOpen = false
    var saveProblem: String?

    @ObservationIgnored private var isRunning = false

    init(log: TrainerLog = DiagnosticsModel.standardLog) {
        self.log = log
        log.rotate()
        session = DiagnosticSession(log: log)
        checks = CheckRunner(session: session)
    }

    /// Keeps the session going. Runs until the app quits.
    func run() async {
        guard !isRunning else { return }
        isRunning = true
        if CommandLine.arguments.contains("--simulated") { connectSimulated() }
        var count = 0
        while true {
            session.tick()
            if count % 20 == 0 { lookForFreeVelo() }
            count += 1
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    private func lookForFreeVelo() {
        let isOpen = !NSRunningApplication
            .runningApplications(withBundleIdentifier: "app.freevelo.workouts").isEmpty
        if isOpen != isFreeVeloOpen { isFreeVeloOpen = isOpen }
    }

    func connect(_ found: BluetoothCenter.Found) {
        bluetooth.stopSearching()
        connect(bluetooth.trainer(found))
    }

    func connectSimulated() {
        bluetooth.stopSearching()
        connect(SimulatedTrainer())
    }

    private func connect(_ transport: TrainerTransport) {
        // The results on show belong to the trainer connected last.
        checks.clear()
        session.connect(to: transport)
    }

    func disconnect() {
        Task { await finish() }
    }

    /// Stops what is going on and lets go of the trainer.
    func finish() async {
        await checks.stop()
        await session.disconnect()
    }

    func saveReport() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.nameFieldStringValue = "Trainer Report.md"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try DiagnosticReport.text(session: session, checks: checks)
                .write(to: url, atomically: true, encoding: .utf8)
        } catch {
            saveProblem = error.localizedDescription
        }
    }

    func showLog() {
        NSWorkspace.shared.activateFileViewerSelecting([log.file])
    }
}
