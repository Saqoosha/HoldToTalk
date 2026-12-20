import CoreAudio
import Foundation
import Synchronization

/// Runs the microphone into the virtual microphone through a `Gate`.
///
/// Both devices sit in one private aggregate device, so a single IO callback
/// sees input and output on the same clock and Core Audio corrects the drift.
/// The callback always writes: silence while closed, so the listening app sees
/// a pause rather than a stalled stream.
final class MicGate: @unchecked Sendable {
    private let pressed = Atomic<Bool>(false)
    private var aggregate = AudioObjectID(kAudioObjectUnknown)
    private var ioProc: AudioDeviceIOProcID?

    func setPressed(_ value: Bool) {
        pressed.store(value, ordering: .relaxed)
    }

    func start(microphone: AudioDevice, virtualMic: AudioDevice) throws {
        stop()
        do {
            let description: [String: Any] = [
                kAudioAggregateDeviceNameKey: "HoldToTalk",
                kAudioAggregateDeviceUIDKey: "sh.saqoo.HoldToTalk.\(UUID().uuidString)",
                kAudioAggregateDeviceIsPrivateKey: 1,
                kAudioAggregateDeviceMainSubDeviceKey: microphone.uid,
                // Order matters: the IO buffers follow it. Microphone first, virtual mic last.
                kAudioAggregateDeviceSubDeviceListKey: [
                    [kAudioSubDeviceUIDKey: microphone.uid],
                    [kAudioSubDeviceUIDKey: virtualMic.uid, kAudioSubDeviceDriftCompensationKey: 1],
                ],
            ]
            try check(
                AudioHardwareCreateAggregateDevice(description as CFDictionary, &aggregate),
                "Creating the aggregate device")
            let rate = try AudioDevices.sampleRate(microphone.id)
            try AudioDevices.setSampleRate(aggregate, rate)
            try check(
                AudioDeviceCreateIOProcIDWithBlock(&ioProc, aggregate, nil, makeIOBlock(sampleRate: rate)),
                "Creating the audio callback")
            try check(AudioDeviceStart(aggregate, ioProc), "Starting audio")
        } catch {
            stop()
            throw error
        }
    }

    func stop() {
        guard aggregate != kAudioObjectUnknown else { return }
        if let ioProc {
            AudioDeviceStop(aggregate, ioProc)
            AudioDeviceDestroyIOProcID(aggregate, ioProc)
        }
        AudioHardwareDestroyAggregateDevice(aggregate)
        ioProc = nil
        aggregate = AudioObjectID(kAudioObjectUnknown)
    }

    private func makeIOBlock(sampleRate: Double) -> AudioDeviceIOBlock {
        var gate = Gate(sampleRate: sampleRate)
        return { [self] _, input, _, output, _ in
            let inputs = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
            let outputs = UnsafeMutableAudioBufferListPointer(output)
            for buffer in outputs {
                if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) }
            }
            // The last input buffer is the virtual mic's own loopback, so one
            // buffer alone means the microphone isn't there.
            guard inputs.count >= 2, let mic = inputs.first, let out = outputs.last,
                let source = mic.mData?.assumingMemoryBound(to: Float.self),
                let destination = out.mData?.assumingMemoryBound(to: Float.self)
            else { return }
            let micChannels = Int(mic.mNumberChannels)
            let outChannels = Int(out.mNumberChannels)
            let frames = min(
                Int(mic.mDataByteSize) / (4 * micChannels), Int(out.mDataByteSize) / (4 * outChannels))
            let isPressed = pressed.load(ordering: .relaxed)
            for frame in 0..<frames {
                let sample = source[frame * micChannels] * gate.next(pressed: isPressed)
                for channel in 0..<outChannels {
                    destination[frame * outChannels + channel] = sample
                }
            }
        }
    }
}
