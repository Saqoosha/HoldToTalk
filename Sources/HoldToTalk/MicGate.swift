import CoreAudio
import Foundation
import Synchronization

/// Runs the microphone into the virtual microphone through a `Gate`.
///
/// Both devices sit in one private aggregate device, so a single IO callback
/// sees input and output on the same clock and Core Audio corrects the drift.
/// For echo cancellation the Mac's own sound joins them as one more input.
///
/// The output always runs: silence while closed, so the listening app sees a
/// pause rather than a stalled stream. With `.voice`, `VoiceFilter` decides
/// what passes.
final class MicGate: @unchecked Sendable {
    enum State: Int { case closed, open, voice }

    private let state = Atomic<Int>(State.closed.rawValue)
    private let filter: VoiceFilter
    private var gate = Gate(sampleRate: 48000)
    private var aggregate = AudioObjectID(kAudioObjectUnknown)
    private var ioProc: AudioDeviceIOProcID?
    private var tap: SystemAudioTap?
    private static let maxFrames = 8192
    private let cleaned = UnsafeMutablePointer<Float>.allocate(capacity: maxFrames)
    private var canceller: EchoCanceller?

    init(filter: VoiceFilter) {
        self.filter = filter
    }

    func setState(_ value: State) {
        state.store(value.rawValue, ordering: .relaxed)
    }

    func start(microphone: AudioDevice, virtualMic: AudioDevice, cancelsEcho: Bool) throws {
        stop()
        do {
            try startAudio(microphone, virtualMic, cancelsEcho)
        } catch {
            stop()
            throw error
        }
    }

    func stop() {
        if let ioProc {
            AudioDeviceStop(aggregate, ioProc)
            AudioDeviceDestroyIOProcID(aggregate, ioProc)
        }
        ioProc = nil
        if aggregate != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(aggregate) }
        aggregate = AudioObjectID(kAudioObjectUnknown)
        tap = nil
        canceller = nil
    }

    private func startAudio(_ microphone: AudioDevice, _ virtualMic: AudioDevice, _ cancelsEcho: Bool) throws {
        var description: [String: Any] = [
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
        if cancelsEcho {
            let tap = try SystemAudioTap()
            self.tap = tap
            // Its buffer comes after those of the devices.
            description[kAudioAggregateDeviceTapListKey] = [
                [kAudioSubTapUIDKey: tap.uid, kAudioSubTapDriftCompensationKey: 1]
            ]
        }
        try check(
            AudioHardwareCreateAggregateDevice(description as CFDictionary, &aggregate),
            "Creating the aggregate device")
        let rate = try AudioDevices.sampleRate(microphone.id)
        try AudioDevices.setSampleRate(aggregate, rate)
        prepare(sampleRate: rate)
        let canceller = cancelsEcho ? EchoCanceller(sampleRate: rate) : nil
        self.canceller = canceller
        // Besides the microphone there is always the virtual mic's own loopback.
        let expectedInputs = cancelsEcho ? 3 : 2
        try run { [self] input, output in
            let inputs = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
            guard inputs.count >= expectedInputs, let mic = inputs.first,
                let source = mic.mData?.assumingMemoryBound(to: Float.self)
            else { return }
            let channels = Int(mic.mNumberChannels)
            let frames = min(Int(mic.mDataByteSize) / (4 * channels), output.frames)
            if let canceller, let last = inputs.last,
                let played = last.mData?.assumingMemoryBound(to: Float.self)
            {
                let playedChannels = Int(last.mNumberChannels)
                let playedFrames = Int(last.mDataByteSize) / (4 * playedChannels)
                let count = min(frames, Self.maxFrames)
                for i in 0..<count {
                    cleaned[i] = canceller.process(
                        source[i * channels], played: i < playedFrames ? played[i * playedChannels] : 0)
                }
                return process(count, from: { cleaned[$0] }, to: output.write)
            }
            process(frames, from: { source[$0 * channels] }, to: output.write)
        }
    }

    private func prepare(sampleRate: Double) {
        gate = Gate(sampleRate: sampleRate)
        filter.reset(sampleRate: sampleRate)
    }

    /// Gates one block. Runs on the audio thread.
    private func process(_ frames: Int, from source: (Int) -> Float, to destination: (Int, Float) -> Void) {
        let state = state.load(ordering: .relaxed)
        let start = filter.writeIndex
        for frame in 0..<frames {
            filter.write(source(frame), at: start + frame)
        }
        for frame in 0..<frames {
            var sample = source(frame)
            var isOpen = state == State.open.rawValue
            if state == State.voice.rawValue {
                (sample, isOpen) = filter.next(live: start + frames)
            }
            destination(frame, sample * gate.next(pressed: isOpen))
        }
        filter.publish(upTo: start + frames)
    }

    /// The virtual microphone's buffer; every channel gets the same sample.
    private struct Output {
        let data: UnsafeMutablePointer<Float>
        let channels: Int
        let frames: Int

        func write(_ frame: Int, _ sample: Float) {
            for channel in 0..<channels { data[frame * channels + channel] = sample }
        }
    }

    private func run(_ body: @escaping (UnsafePointer<AudioBufferList>, Output) -> Void) throws {
        let block: AudioDeviceIOBlock = { _, input, _, output, _ in
            let outputs = UnsafeMutableAudioBufferListPointer(output)
            for buffer in outputs {
                if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) }
            }
            guard let out = outputs.last, let data = out.mData?.assumingMemoryBound(to: Float.self) else { return }
            let channels = Int(out.mNumberChannels)
            body(input, Output(data: data, channels: channels, frames: Int(out.mDataByteSize) / (4 * channels)))
        }
        try check(
            AudioDeviceCreateIOProcIDWithBlock(&ioProc, aggregate, nil, block), "Creating the audio callback")
        try check(AudioDeviceStart(aggregate, ioProc), "Starting audio")
    }
}
