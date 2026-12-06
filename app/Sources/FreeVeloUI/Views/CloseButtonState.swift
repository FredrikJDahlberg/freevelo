#if os(macOS)
import SwiftUI

/// Enables or disables the close button of the window it is in. A disabled button also stops ⌘W.
struct CloseButtonState: NSViewRepresentable {
    let enabled: Bool

    final class Marker: NSView {
        var enabled = true { didSet { apply() } }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            apply()
        }

        private func apply() {
            window?.standardWindowButton(.closeButton)?.isEnabled = enabled
        }
    }

    func makeNSView(context: Context) -> Marker {
        Marker()
    }

    func updateNSView(_ view: Marker, context: Context) {
        view.enabled = enabled
    }
}
#endif
