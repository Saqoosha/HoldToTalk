import AVFoundation
import AppKit
import CoreAudio
import Observation
import ServiceManagement
import os

@MainActor @Observable
final class AppModel {
    private var isKeyDown = false
    var isOpen: Bool { isKeyDown || !isPushToTalk }
    private(set) var problem: String?
    private(set) var microphones: [AudioDevice] = []

    /// Off means the microphone always passes through, like a normal one.
    var isPushToTalk: Bool {
        didSet {
            defaults.set(isPushToTalk, forKey: "pushToTalk")
            updateGate()
        }
    }
    var key: TalkKey {
        didSet {
            defaults.set(key.rawValue, forKey: "key")
            monitor?.key = key
        }
    }
    var microphoneUID: String {
        didSet {
            defaults.set(microphoneUID, forKey: "microphone")
            if microphoneUID != oldValue { restartAudio() }
        }
    }
    /// Makes the virtual mic the system default input while the app runs, for
    /// apps that offer no microphone choice of their own.
    var takesOverDefaultInput: Bool {
        didSet {
            defaults.set(takesOverDefaultInput, forKey: "takesOverDefaultInput")
            applyDefaultInput()
        }
    }

    private(set) var launchesAtLogin = SMAppService.mainApp.status == .enabled

    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private let gate = MicGate()
    @ObservationIgnored private let log = Logger(subsystem: "sh.saqoo.HoldToTalk", category: "app")
    @ObservationIgnored private var monitor: KeyMonitor?
    @ObservationIgnored private var runningUIDs: [String] = []
    @ObservationIgnored private var audioProblem: String?

    init() {
        isPushToTalk = defaults.object(forKey: "pushToTalk") as? Bool ?? true
        key = TalkKey(rawValue: defaults.string(forKey: "key") ?? "") ?? .rightShift
        takesOverDefaultInput = defaults.bool(forKey: "takesOverDefaultInput")
        let microphones = AudioDevices.microphones()
        let current = microphones.first { $0.id == AudioDevices.defaultInput }
        microphoneUID =
            defaults.string(forKey: "microphone") ?? (current ?? microphones.first)?.uid ?? ""
        self.microphones = microphones
    }

    func start() async {
        let monitor = KeyMonitor(key: key) { [weak self] down in
            self?.isKeyDown = down
            self?.updateGate()
        }
        self.monitor = monitor
        updateGate()

        guard await AVCaptureDevice.requestAccess(for: .audio) else {
            problem = "Allow Microphone in System Settings › Privacy & Security, then reopen"
            return
        }
        observeDevices()
        restartAudio()

        if !monitor.start() {
            CGRequestListenEventAccess()
            problem = "Allow Input Monitoring in System Settings › Privacy & Security"
            while !monitor.start() { try? await Task.sleep(for: .seconds(1)) }
        }
        problem = audioProblem
        log.info("watching \(self.key.rawValue, privacy: .public)")
    }

    private func updateGate() {
        gate.setPressed(isOpen)
        log.info("gate \(self.isOpen ? "open" : "closed", privacy: .public)")
    }

    func stop() {
        gate.stop()
        restoreDefaultInput()
    }

    func setLaunchesAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            problem = error.localizedDescription
        }
        launchesAtLogin = SMAppService.mainApp.status == .enabled
    }

    private func observeDevices() {
        var address = AudioDevices.address(kAudioHardwarePropertyDevices)
        AudioObjectAddPropertyListenerBlock(AudioDevices.system, &address, .main) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.devicesChanged() }
        }
    }

    private func devicesChanged() {
        microphones = AudioDevices.microphones()
        // Our own aggregate device also triggers this, so compare what matters.
        if availableUIDs() != runningUIDs { restartAudio() }
    }

    private func availableUIDs() -> [String] {
        AudioDevices.all().map(\.uid).filter { $0 == microphoneUID || $0 == AudioDevices.virtualMicUID }.sorted()
    }

    private func restartAudio() {
        gate.stop()
        runningUIDs = availableUIDs()
        let devices = AudioDevices.all()
        do {
            guard let virtualMic = devices.first(where: { $0.uid == AudioDevices.virtualMicUID }) else {
                throw Problem("BlackHole 2ch is not installed")
            }
            guard let microphone = devices.first(where: { $0.uid == microphoneUID }) else {
                throw Problem("The selected microphone is not connected")
            }
            try gate.start(microphone: microphone, virtualMic: virtualMic)
            audioProblem = nil
            log.info("running: \(microphone.name, privacy: .public)")
        } catch {
            audioProblem = error.localizedDescription
            log.error("\(error.localizedDescription, privacy: .public)")
        }
        problem = audioProblem
        applyDefaultInput()
    }

    private func applyDefaultInput() {
        guard takesOverDefaultInput, audioProblem == nil else { return restoreDefaultInput() }
        guard let virtualMic = AudioDevices.all().first(where: { $0.uid == AudioDevices.virtualMicUID })
        else { return }
        do {
            try AudioDevices.setDefaultInput(virtualMic.id)
            defaults.set(true, forKey: "ownsDefaultInput")
        } catch {
            problem = error.localizedDescription
        }
    }

    /// `ownsDefaultInput` is persisted so a crash is undone on the next launch.
    private func restoreDefaultInput() {
        guard defaults.bool(forKey: "ownsDefaultInput") else { return }
        let devices = AudioDevices.all()
        let microphones = AudioDevices.microphones()
        if devices.first(where: { $0.id == AudioDevices.defaultInput })?.uid == AudioDevices.virtualMicUID {
            guard let target = microphones.first(where: { $0.uid == microphoneUID }) ?? microphones.first
            else { return }
            do { try AudioDevices.setDefaultInput(target.id) } catch {
                log.error("\(error.localizedDescription, privacy: .public)")
                return
            }
        }
        defaults.set(false, forKey: "ownsDefaultInput")
    }
}

private struct Problem: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}
