import Observation
import SwiftUI
import VeloCore

/// The workout being edited, with its undo history. The editor and the Edit menu share it.
@MainActor @Observable
final class DraftEditor {
    private var history: DraftHistory

    init(_ draft: WorkoutDraft) {
        history = DraftHistory(draft)
    }

    /// Setting it records a change that can be undone.
    var draft: WorkoutDraft {
        get { history.draft }
        set { history.record(newValue, at: Date()) }
    }

    var undoName: String? { history.undoName }
    var redoName: String? { history.redoName }

    func undo() {
        endTyping { $0.history.undo() }
    }

    func redo() {
        endTyping { $0.history.redo() }
    }

    /// A field being typed in could put its old text back, so typing is ended first.
    private func endTyping(then change: @escaping (DraftEditor) -> Void) {
        resignTyping()
        // The field applies its entry in the next update.
        DispatchQueue.main.async { change(self) }
    }
}

/// Takes the keyboard away from the field being typed in, so that it applies its entry.
@MainActor
func resignTyping() {
#if os(macOS)
    NSApp.keyWindow?.makeFirstResponder(nil)
#else
    UIApplication.shared.sendAction(
        #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
#endif
}
