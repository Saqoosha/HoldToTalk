import AVFoundation
import AppKit
import CoreAudio
import Observation
import ServiceManagement
import os

@MainActor @Observable
final class AppModel {
    private var isKeyDown = false
    private var isVoiceMatching = false
    private var isLooking = false
    private(set) var isRegistering = false
    private(set) var registrationResult: String?
    private(set) var hasVoice = false
    var isOpen: Bool {
        isAllowed && (isVoiceMatching || !usesVoice)
    }
    /// Key and gaze both permit talking. The voice check comes on top.
    private var isAllowed: Bool {
        (isKeyDown || !isPushToTalk) && (isLooking || !isLookToTalk)
    }
    /// Look to Talk always checks the voice too.
    var usesVoice: Bool { isMyVoiceOnly || isLookToTalk }
    private(set) var problem: String?
    private(set) var microphones: [AudioDevice] = []

    /// With both this and `isMyVoiceOnly` off, the microphone always passes through.
    var isPushToTalk: Bool {
        didSet {
            defaults.set(isPushToTalk, forKey: "pushToTalk")
            updateGate()
        }
    }
    var isMyVoiceOnly: Bool {
        didSet {
            defaults.set(isMyVoiceOnly, forKey: "myVoiceOnly")
            updateGate()
        }
    }
    /// Passes the voice only while the user faces the screen.
    var isLookToTalk: Bool {
        didSet {
            defaults.set(isLookToTalk, forKey: "lookToTalk")
            if isLookToTalk != oldValue { Task { await updateGaze() } }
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
    /// Removes the Mac's own sound from the microphone, for use without headphones.
    var cancelsEcho: Bool {
        didSet {
            defaults.set(cancelsEcho, forKey: "cancelsEcho")
            if cancelsEcho != oldValue { restartAudio() }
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
    @ObservationIgnored private var filter: VoiceFilter!
    @ObservationIgnored private var gate: MicGate!
    @ObservationIgnored private let log = Logger(subsystem: "sh.saqoo.HoldToTalk", category: "app")
    @ObservationIgnored private var wasAllowed: Bool?
    @ObservationIgnored private var monitor: KeyMonitor?
    @ObservationIgnored private var gaze: GazeMonitor?
    @ObservationIgnored private var runningUIDs: [String] = []
    @ObservationIgnored private var audioProblem: String?

    init() {
        isPushToTalk = defaults.object(forKey: "pushToTalk") as? Bool ?? true
        isMyVoiceOnly = defaults.bool(forKey: "myVoiceOnly")
        isLookToTalk = defaults.bool(forKey: "lookToTalk")
        key = TalkKey(rawValue: defaults.string(forKey: "key") ?? "") ?? .rightShift
        cancelsEcho = defaults.bool(forKey: "cancelsEcho")
        takesOverDefaultInput = defaults.bool(forKey: "takesOverDefaultInput")
        let microphones = AudioDevices.microphones()
        let current = microphones.first { $0.id == AudioDevices.defaultInput }
        microphoneUID =
            defaults.string(forKey: "microphone") ?? (current ?? microphones.first)?.uid ?? ""
        self.microphones = microphones

        filter = VoiceFilter(modelPath: Bundle.main.path(forResource: "speaker", ofType: "onnx") ?? "") {
            [weak self] matching in
            Task { @MainActor in self?.isVoiceMatching = matching }
        }
        gate = MicGate(filter: filter)
        if let voice = defaults.array(forKey: "voice") as? [Float] {
            filter.setVoice(voice)
            hasVoice = true
        }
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
        await updateGaze()

        if !monitor.start() {
            CGRequestListenEventAccess()
            problem = "Allow Input Monitoring in System Settings › Privacy & Security"
            while !monitor.start() { try? await Task.sleep(for: .seconds(1)) }
        }
        problem = audioProblem
        log.info("watching \(self.key.rawValue, privacy: .public)")
    }

    private func updateGate() {
        let state: MicGate.State = usesVoice ? .voice : isAllowed ? .open : .closed
        if isAllowed != wasAllowed {
            isAllowed ? filter.allow() : filter.disallow()
            wasAllowed = isAllowed
        }
        filter.setActive(usesVoice)
        gate.setState(state)
        log.info("gate \(String(describing: state), privacy: .public), allowed \(self.isAllowed, privacy: .public)")
    }

    /// Takes the next two seconds of the user's face as looking at the screen.
    func recalibrateGaze() {
        gaze?.calibrate()
    }

    private func updateGaze() async {
        if isLookToTalk, gaze == nil {
            let center = (defaults.data(forKey: "gazeCenter")).flatMap {
                try? JSONDecoder().decode(GazeMonitor.Pose.self, from: $0)
            }
            let gaze = GazeMonitor(center: center) { [weak self] looking in
                Task { @MainActor in
                    self?.isLooking = looking
                    self?.updateGate()
                }
            } onCalibrated: { [weak self] center in
                Task { @MainActor in
                    self?.defaults.set(try? JSONEncoder().encode(center), forKey: "gazeCenter")
                }
            }
            self.gaze = gaze
            if await !gaze.start() {
                self.gaze = nil
                problem = "Allow Camera in System Settings › Privacy & Security"
                return
            }
        } else if !isLookToTalk, let gaze {
            gaze.stop()
            self.gaze = nil
            isLooking = false
        }
        updateGate()
    }

    func registerVoice() {
        isRegistering = true
        registrationResult = nil
        filter.register { [weak self] result in
            Task { @MainActor in self?.finishRegistration(result) }
        }
    }

    func cancelRegistration() {
        isRegistering = false
        filter.cancelRegistration()
    }

    func deleteVoice() {
        defaults.removeObject(forKey: "voice")
        filter.setVoice(nil)
        hasVoice = false
        registrationResult = nil
    }

    private func finishRegistration(_ result: Result<[Float], VoiceFilter.RegistrationError>) {
        guard isRegistering else { return }
        isRegistering = false
        switch result {
        case .success(let voice):
            defaults.set(voice, forKey: "voice")
            filter.setVoice(voice)
            hasVoice = true
            registrationResult = "Your voice is registered."
        case .failure(let error):
            registrationResult = error.localizedDescription
        }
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
            try gate.start(microphone: microphone, virtualMic: virtualMic, cancelsEcho: cancelsEcho)
            audioProblem = nil
            log.info("running: \(microphone.name, privacy: .public)\(self.cancelsEcho ? ", echo cancelled" : "", privacy: .public)")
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
