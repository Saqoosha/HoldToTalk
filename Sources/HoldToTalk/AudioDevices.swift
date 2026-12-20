import CoreAudio
import Foundation

struct AudioError: LocalizedError {
    let operation: String
    let status: OSStatus
    var errorDescription: String? { "\(operation) failed (\(status))" }
}

func check(_ status: OSStatus, _ operation: String) throws {
    guard status == noErr else { throw AudioError(operation: operation, status: status) }
}

struct AudioDevice: Identifiable, Hashable {
    let id: AudioObjectID
    let uid: String
    let name: String
}

enum AudioDevices {
    static let virtualMicUID = "BlackHole2ch_UID"
    static let system = AudioObjectID(kAudioObjectSystemObject)

    static func address(
        _ selector: AudioObjectPropertySelector,
        _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    static func all() -> [AudioDevice] {
        var addr = address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &addr, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &addr, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            guard let uid = string(id, kAudioDevicePropertyDeviceUID) else { return nil }
            return AudioDevice(id: id, uid: uid, name: string(id, kAudioObjectPropertyName) ?? uid)
        }
    }

    /// Real microphones: has input streams and isn't a virtual or aggregate device.
    static func microphones() -> [AudioDevice] {
        all().filter { device in
            let transport = uint32(device.id, kAudioDevicePropertyTransportType)
            return hasInput(device.id)
                && transport != kAudioDeviceTransportTypeVirtual
                && transport != kAudioDeviceTransportTypeAggregate
        }
    }

    static var defaultInput: AudioObjectID {
        uint32(system, kAudioHardwarePropertyDefaultInputDevice)
    }

    static func setDefaultInput(_ id: AudioObjectID) throws {
        var addr = address(kAudioHardwarePropertyDefaultInputDevice)
        var value = id
        try check(
            AudioObjectSetPropertyData(system, &addr, 0, nil, UInt32(MemoryLayout<AudioObjectID>.size), &value),
            "Setting the default input")
    }

    static func sampleRate(_ id: AudioObjectID) throws -> Double {
        var addr = address(kAudioDevicePropertyNominalSampleRate)
        var rate = 0.0
        var size = UInt32(MemoryLayout<Double>.size)
        try check(AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &rate), "Reading the sample rate")
        return rate
    }

    static func setSampleRate(_ id: AudioObjectID, _ rate: Double) throws {
        var addr = address(kAudioDevicePropertyNominalSampleRate)
        var value = rate
        try check(
            AudioObjectSetPropertyData(id, &addr, 0, nil, UInt32(MemoryLayout<Double>.size), &value),
            "Setting the sample rate")
    }

    private static func hasInput(_ id: AudioObjectID) -> Bool {
        var addr = address(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeInput)
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size) == noErr && size > 0
    }

    private static func uint32(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32 {
        var addr = address(selector)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value) == noErr ? value : 0
    }

    private static func string(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var addr = address(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }
}
