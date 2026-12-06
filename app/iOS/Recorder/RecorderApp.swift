import SwiftUI

@main
struct RecorderApp: App {
    @State private var model = RecorderModel()

    var body: some Scene {
        WindowGroup {
            ContentView(model: model)
        }
    }
}
