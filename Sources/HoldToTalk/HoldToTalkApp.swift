import SwiftUI

@main
struct HoldToTalkApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        MenuBarExtra {
            MenuContent(model: delegate.model)
        } label: {
            Image(systemName: icon)
        }
    }

    private var icon: String {
        if delegate.model.problem != nil { return "exclamationmark.triangle" }
        return delegate.model.isOpen ? "mic.fill" : "mic.slash"
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { await model.start() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.stop()
    }
}

private struct MenuContent: View {
    @Bindable var model: AppModel

    private var status: String {
        model.isPushToTalk ? "Hold \(model.key.label) to talk" : "Microphone always on"
    }

    var body: some View {
        Text(model.problem ?? status)
        Divider()
        Toggle("Push to Talk", isOn: $model.isPushToTalk)
        Picker("Key", selection: $model.key) {
            ForEach(TalkKey.allCases) { Text($0.label).tag($0) }
        }
        Picker("Microphone", selection: $model.microphoneUID) {
            ForEach(model.microphones) { Text($0.name).tag($0.uid) }
        }
        Toggle("Use as System Input", isOn: $model.takesOverDefaultInput)
        Toggle(
            "Launch at Login",
            isOn: Binding { model.launchesAtLogin } set: { model.setLaunchesAtLogin($0) })
        Divider()
        Button("Quit HoldToTalk") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}
