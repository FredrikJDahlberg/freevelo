#if os(iOS)
import SwiftUI

/// The iPad app's scene. The Xcode project only starts it, so that everything else in this module
/// is shared with the Mac app.
public struct FreeVeloPadApp: App {
    @State private var model = AppModel()
    @State private var screen = Screen()
    @Environment(\.scenePhase) private var scenePhase

    public init() {}

    public var body: some Scene {
        WindowGroup {
            ContentView(model: model, screen: screen)
                .preferredColorScheme(.dark)
                .onAppear { model.run() }
                // The screen must not lock in the middle of a ride.
                .onChange(of: model.isRiding, initial: true) { _, riding in
                    UIApplication.shared.isIdleTimerDisabled = riding
                }
                .onChange(of: scenePhase) { _, phase in
                    switch phase {
                    case .background: model.enteredBackground()
                    case .active: model.returnedToForeground()
                    default: break
                    }
                }
                .onReceive(NotificationCenter.default.publisher(
                    for: UIApplication.willTerminateNotification)
                ) { _ in model.prepareToTerminate() }
        }
    }
}
#endif
