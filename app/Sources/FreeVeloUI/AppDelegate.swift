#if os(macOS)
import AppKit

/// Makes quitting safe: asks about a ride in progress, never silently drops an unsaved one,
/// and releases the trainer.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    enum Choice {
        case save, discard, cancel
    }

    enum UnsavedChoice {
        case retry, quitAnyway, cancel
    }

    var model: AppModel?
    /// The longest the app waits for the trainer to be released before it exits.
    private static let releaseLimit: TimeInterval = 7

    var askAboutRide: () -> Choice = {
        let alert = NSAlert()
        alert.messageText = "A workout is in progress"
        alert.informativeText = "Quitting ends it. Do you want to keep the ride?"
        alert.addButton(withTitle: "Save Ride and Quit")
        alert.addButton(withTitle: "Discard Ride and Quit").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        return switch alert.runModal() {
        case .alertFirstButtonReturn: .save
        case .alertSecondButtonReturn: .discard
        default: .cancel
        }
    }

    var askAboutUnsaved: (_ reason: String?) -> UnsavedChoice = { reason in
        let alert = NSAlert()
        alert.messageText = "A ride could not be saved"
        alert.informativeText = (reason.map { "\($0)\n\n" } ?? "")
            + "If you quit now, whatever has not been saved is lost."
        alert.addButton(withTitle: "Try Again")
        alert.addButton(withTitle: "Quit Anyway").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        return switch alert.runModal() {
        case .alertFirstButtonReturn: .retry
        case .alertSecondButtonReturn: .quitAnyway
        default: .cancel
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // SwiftUI brings menu items up to date only when their menu opens, so a shortcut would
        // be judged by how its item was then: often disabled. This updates them first.
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated { Self.updateMenus() }
            return event
        }
    }

    private static func updateMenus() {
        for menu in NSApp.mainMenu?.items.compactMap(\.submenu) ?? [] {
            menu.delegate?.menuNeedsUpdate?(menu)
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model else { return .terminateNow }
        // Set when the rider has chosen to quit without a ride that cannot be saved.
        var givenUp = false

        if model.engine.isActive {
            // Nothing should move on while the question is open.
            model.holdRide()
            switch askAboutRide() {
            case .cancel:
                model.releaseRide()
                return .terminateCancel
            case .save:
                guard let saved = insist(model, { model.end(saving: true) }) else {
                    // The ride could not be saved, so it waits for the rider.
                    model.pause()
                    return .terminateCancel
                }
                givenUp = !saved
            case .discard:
                model.end(saving: false)
            }
        }

        // A ride that finished earlier may still be waiting to be saved.
        if !givenUp && insist(model, { model.saveFinishedRides() }) == nil {
            return .terminateCancel
        }

        guard model.trainer.isConnected else { return .terminateNow }
        // Disconnecting first sets the trainer to a flat road.
        model.trainer.disconnect()
        Task {
            await model.trainer.finishReleasing(within: Self.releaseLimit)
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    /// Repeats a save for as long as the rider wants. Returns true once it succeeds, false to
    /// quit without it, and `nil` to stay in the app.
    private func insist(_ model: AppModel, _ save: () -> Bool) -> Bool? {
        while !save() {
            // This question replaces the in-window report of the same failure.
            model.fileProblem = nil
            switch askAboutUnsaved(model.saveError) {
            case .retry: continue
            case .quitAnyway: return false
            case .cancel: return nil
            }
        }
        return true
    }
}
#endif
