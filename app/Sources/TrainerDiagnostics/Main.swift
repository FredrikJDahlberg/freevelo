import SwiftUI

@main
struct TrainerDiagnosticsApp: App {
    @State private var model = DiagnosticsModel()
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window("Trainer Diagnostics", id: "main") {
            ContentView(model: model)
                .frame(minWidth: 900, minHeight: 620)
                .preferredColorScheme(.dark)
                .onAppear { delegate.model = model }
                .task { await model.run() }
        }
        .defaultSize(width: 1180, height: 820)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(replacing: .saveItem) {
                Button("Save Report…") { model.saveReport() }
                    .keyboardShortcut("s")
                    .disabled(model.session.profile == nil)
                Button("Show Log in Finder") { model.showLog() }
            }
            CommandMenu("Trainer") {
                Button("Search for Trainers") {
                    model.page = .trainer
                    model.bluetooth.search()
                }
                .keyboardShortcut("f")
                .disabled(model.session.link != .disconnected)
                Button("Disconnect") { model.disconnect() }
                    .keyboardShortcut("d")
                    .disabled([.disconnected, .releasing].contains(model.session.link))
                Divider()
                Button("Set Flat Road") { Task { await model.session.send(.flatRoad) } }
                    .keyboardShortcut("0")
                    .disabled(!model.session.canSend || model.checks.running != nil)
                Button("Stop Check") { Task { await model.checks.stop() } }
                    .keyboardShortcut(".")
                    .disabled(model.checks.running == nil)
            }
        }
    }
}
