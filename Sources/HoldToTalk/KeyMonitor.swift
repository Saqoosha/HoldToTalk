import CoreGraphics
import Foundation

enum TalkKey: String, CaseIterable, Identifiable {
    case rightShift, rightOption, rightCommand, anyShift

    var id: Self { self }

    var label: String {
        switch self {
        case .rightShift: "Right Shift"
        case .rightOption: "Right Option"
        case .rightCommand: "Right Command"
        case .anyShift: "Either Shift"
        }
    }

    /// Left/right bits are the NX_DEVICE*KEYMASK values from IOLLEvent.h.
    func isDown(in flags: CGEventFlags) -> Bool {
        switch self {
        case .rightShift: flags.rawValue & 0x04 != 0
        case .rightOption: flags.rawValue & 0x40 != 0
        case .rightCommand: flags.rawValue & 0x10 != 0
        case .anyShift: flags.contains(.maskShift)
        }
    }

    var genericFlag: CGEventFlags {
        switch self {
        case .rightShift, .anyShift: .maskShift
        case .rightOption: .maskAlternate
        case .rightCommand: .maskCommand
        }
    }
}

/// Watches the talk key in every app through a listen-only event tap.
@MainActor
final class KeyMonitor {
    var key: TalkKey { didSet { update(false) } }
    private let onChange: (Bool) -> Void
    private var tap: CFMachPort?
    private var isDown = false
    private var releaseCheck: Timer?

    init(key: TalkKey, onChange: @escaping (Bool) -> Void) {
        self.key = key
        self.onChange = onChange
    }

    /// Returns false while Input Monitoring hasn't been granted.
    func start() -> Bool {
        if tap != nil { return true }
        guard CGPreflightListenEventAccess() else { return false }
        let callback: CGEventTapCallBack = { _, type, event, info in
            let flags = event.flags
            // The tap's source is on the main run loop.
            MainActor.assumeIsolated {
                Unmanaged<KeyMonitor>.fromOpaque(info!).takeUnretainedValue().handle(type, flags)
            }
            return Unmanaged.passUnretained(event)
        }
        guard
            let tap = CGEvent.tapCreate(
                tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
                eventsOfInterest: CGEventMask(1 << CGEventType.flagsChanged.rawValue),
                callback: callback, userInfo: Unmanaged.passUnretained(self).toOpaque())
        else { return false }
        self.tap = tap
        CFRunLoopAddSource(
            CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
        return true
    }

    private func handle(_ type: CGEventType, _ flags: CGEventFlags) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            update(false)
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
        } else {
            update(key.isDown(in: flags))
        }
    }

    private func update(_ down: Bool) {
        guard down != isDown else { return }
        isDown = down
        onChange(down)
        releaseCheck?.invalidate()
        releaseCheck = nil
        guard down else { return }
        // Password fields hide key events from taps. Without this check, a
        // release missed there would leave the microphone open.
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if !CGEventSource.flagsState(.combinedSessionState).contains(self.key.genericFlag) {
                    self.update(false)
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        releaseCheck = timer
    }
}
