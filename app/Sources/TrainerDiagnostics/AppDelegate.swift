import AppKit

/// Lets go of the trainer before the app quits; see `DiagnosticSession.disconnect`.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var model: DiagnosticsModel?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model, model.session.link != .disconnected else { return .terminateNow }
        Task {
            await model.finish()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
