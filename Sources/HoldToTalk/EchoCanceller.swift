import CoreAudio
import Foundation

/// Subtracts what the Mac is playing from the microphone.
///
/// macOS has this built in (voice processing), but that also lowers the sound
/// of other apps and the microphone level they get. This one only listens: the
/// played sound comes from a `SystemAudioTap`, and nothing else is affected.
/// `process` runs on the audio thread.
final class EchoCanceller: @unchecked Sendable {
    private static let block = 256
    private static let capacity = 1 << 14
    private let echo: OpaquePointer
    private var microphone = [Int16](repeating: 0, count: block)
    private var played = [Int16](repeating: 0, count: block)
    private var result = [Int16](repeating: 0, count: block)
    private var filled = 0
    /// Holds the microphone back 10 ms. The played sound has to arrive before
    /// its echo: 5 ms late leaves 9 dB more echo, up to 100 ms early is fine.
    private var held: [Float]
    private var heldIndex = 0
    private let output = UnsafeMutablePointer<Float>.allocate(capacity: capacity)
    private var written = block  // one block of delay, so a sample is always ready
    private var readIndex = 0

    init(sampleRate: Double) {
        held = [Float](repeating: 0, count: Int(sampleRate / 100))
        // Covers about 0.17 s of delay and room echo.
        let tail = Int32(sampleRate * 0.17) / Int32(Self.block) * Int32(Self.block)
        echo = speex_echo_state_init(Int32(Self.block), tail)
        var rate = Int32(sampleRate)
        speex_echo_ctl(echo, SPEEX_ECHO_SET_SAMPLING_RATE, &rate)
        output.initialize(repeating: 0, count: Self.capacity)
    }

    deinit {
        speex_echo_state_destroy(echo)
        output.deallocate()
    }

    func process(_ sample: Float, played reference: Float) -> Float {
        microphone[filled] = Self.int16(held[heldIndex])
        held[heldIndex] = sample
        heldIndex = (heldIndex + 1) % held.count
        played[filled] = Self.int16(reference)
        filled += 1
        if filled == Self.block {
            filled = 0
            speex_echo_cancellation(echo, microphone, played, &result)
            for i in 0..<Self.block {
                output[(written + i) & (Self.capacity - 1)] = Float(result[i]) / 32768
            }
            written += Self.block
        }
        defer { readIndex += 1 }
        return output[readIndex & (Self.capacity - 1)]
    }

    private static func int16(_ value: Float) -> Int16 {
        Int16(max(-1, min(1, value)) * 32767)
    }
}

/// What every other app is playing. macOS asks for permission on first use and
/// gives silence until it is granted.
final class SystemAudioTap {
    let uid: String
    private let id: AudioObjectID

    init() throws {
        var pid = getpid()
        var process = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioDevices.address(kAudioHardwarePropertyTranslatePIDToProcessObject)
        try check(
            AudioObjectGetPropertyData(
                AudioDevices.system, &address, UInt32(MemoryLayout<pid_t>.size), &pid, &size, &process),
            "Finding this app's audio")
        let description = CATapDescription(
            monoGlobalTapButExcludeProcesses: process == kAudioObjectUnknown ? [] : [process])
        description.name = "HoldToTalk"
        description.isPrivate = true
        description.muteBehavior = .unmuted
        var tap = AudioObjectID(kAudioObjectUnknown)
        try check(AudioHardwareCreateProcessTap(description, &tap), "Listening to the Mac's sound")
        id = tap
        uid = description.uuid.uuidString
    }

    deinit { AudioHardwareDestroyProcessTap(id) }
}
