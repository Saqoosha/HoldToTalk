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
        Window("Register Voice", id: "voice") {
            VoiceView(model: delegate.model)
        }
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(.suppressed)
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
    @Environment(\.openWindow) private var openWindow

    private var status: String {
        if model.usesVoice, !model.hasVoice { return "Register your voice first" }
        var conditions: [String] = []
        if model.isPushToTalk { conditions.append("hold \(model.key.label)") }
        if model.isLookToTalk { conditions.append("face the screen") }
        if model.usesVoice { conditions.append("only your voice") }
        guard !conditions.isEmpty else { return "Microphone always on" }
        let text = conditions.joined(separator: ", ")
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    var body: some View {
        Text(model.problem ?? status)
        Divider()
        Toggle("Push to Talk", isOn: $model.isPushToTalk)
        Toggle("Look to Talk", isOn: $model.isLookToTalk)
        Toggle("My Voice Only", isOn: Binding { model.usesVoice } set: { model.isMyVoiceOnly = $0 })
            .disabled(model.isLookToTalk)
        if model.isLookToTalk {
            Button("Recalibrate Gaze") { model.recalibrateGaze() }
        }
        Button("Register Voice…") {
            openWindow(id: "voice")
            NSApp.activate()
        }
        Picker("Key", selection: $model.key) {
            ForEach(TalkKey.allCases) { Text($0.label).tag($0) }
        }
        Picker("Microphone", selection: $model.microphoneUID) {
            ForEach(model.microphones) { Text($0.name).tag($0.uid) }
        }
        Toggle("Cancel Echo", isOn: $model.cancelsEcho)
        Toggle("Use as System Input", isOn: $model.takesOverDefaultInput)
        Toggle(
            "Launch at Login",
            isOn: Binding { model.launchesAtLogin } set: { model.setLaunchesAtLogin($0) })
        Divider()
        Button("Quit HoldToTalk") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}
