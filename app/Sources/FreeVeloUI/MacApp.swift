#if os(macOS)
import SwiftUI

/// The Mac app's scenes. The executable target only starts it, so that another app (the iPad's)
/// can share everything else in this module.
public struct FreeVeloMacApp: App {
    @State private var model = AppModel()
    @State private var screen = Screen()
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    public init() {}

    public var body: some Scene {
        Window("FreeVelo", id: "main") {
            ContentView(model: model, screen: screen)
                .frame(minWidth: 1000, minHeight: 640)
                .preferredColorScheme(.dark)
                // A ride in progress, or one not yet saved, is only left by quitting.
                .background(CloseButtonState(
                    enabled: !model.isRiding && !model.hasUnsavedRide))
                .onAppear {
                    delegate.model = model
                    model.run()
                }
        }
        .defaultSize(width: 1280, height: 800)
        .commands { AppCommands(model: model, screen: screen) }

        Settings {
            SettingsView(model: model)
                .preferredColorScheme(.dark)
        }
    }
}
#endif
