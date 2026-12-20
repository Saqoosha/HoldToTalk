import Foundation
import Synchronization

/// Lets only the registered voice through.
///
/// The audio thread writes every sample into a ring. A queue compares the last
/// second with the registered voice ten times a second. On a match the audio
/// thread starts reading where that speech began, a few tenths of a second
/// back, so the first word isn't cut. It then skips whole pitch periods, which
/// sounds like slightly faster speech, until it has caught up with the
/// microphone.
final class VoiceFilter: @unchecked Sendable {
    /// Measured on one voice against 12 others in one-second stretches: own
    /// speech scored 0.41 or more at a desk, others 0.18 or less.
    static let threshold: Float = 0.30
    static let registrationSeconds = 30.0

    // Shared with the audio thread.
    private static let capacity = 1 << 19
    private let ring = UnsafeMutablePointer<Float>.allocate(capacity: capacity)
    private let written = Atomic<Int>(0)
    /// End of the newest matching second, and where the speech in it began.
    private let matchEnd = Atomic<Int>(0)
    private let speechStart = Atomic<Int>(0)
    /// The stretch of input the talk key allows. Without a key, everything.
    private let allowedStart = Atomic<Int>(0)
    private let allowedEnd = Atomic<Int>(Int.max)

    // Used only on the audio thread while audio runs.
    private(set) var playhead = 0
    private var isPlaying = false
    private var untilSkip = 0
    private var fadeOffset = 0
    private var fadePosition = 0
    private var milliseconds = 48

    // Used only on `queue`.
    private let queue = DispatchQueue(label: "sh.saqoo.HoldToTalk.voice", qos: .userInitiated)
    private let modelPath: String
    private var model: SpeakerModel?
    private var timer: DispatchSourceTimer?
    private var sampleRate = 48000.0
    private var voice: [Float]?
    private var isActive = false
    private var isMatching = false
    private var nextEnd = 0
    private var noiseFloor: Float = 0
    private var capture: Capture?
    private let onMatch: @Sendable (Bool) -> Void

    private struct Capture {
        var samples: [Float] = []
        var position: Int
        let completion: @Sendable (Result<[Float], RegistrationError>) -> Void
    }

    enum RegistrationError: LocalizedError {
        case modelMissing, tooQuiet, unclear, interrupted

        var errorDescription: String? {
            switch self {
            case .modelMissing: "The voice model could not be loaded"
            case .tooQuiet: "Not enough speech was heard. Speak through the whole recording"
            case .unclear: "The voice was not consistent. Try again with no one else talking"
            case .interrupted: "The microphone changed during the recording"
            }
        }
    }

    init(modelPath: String, onMatch: @escaping @Sendable (Bool) -> Void) {
        self.modelPath = modelPath
        self.onMatch = onMatch
        ring.initialize(repeating: 0, count: Self.capacity)
    }

    // MARK: Audio thread

    var writeIndex: Int { written.load(ordering: .relaxed) }

    func write(_ sample: Float, at index: Int) {
        ring[index & (Self.capacity - 1)] = sample
    }

    func publish(upTo index: Int) {
        written.store(index, ordering: .releasing)
    }

    /// The next output sample and whether it belongs to the registered voice.
    /// `live` is the end of what has been written.
    func next(live: Int) -> (sample: Float, isOpen: Bool) {
        // Covers the wait for the following verdict; the gate's tail adds to it.
        let matchedEnd = matchEnd.load(ordering: .acquiring) + 150 * milliseconds
        let openEnd = min(matchedEnd, allowedEnd.load(ordering: .relaxed))
        let start = allowedStart.load(ordering: .relaxed)
        if !isPlaying {
            guard matchedEnd > 150 * milliseconds, live < matchedEnd else { return (0, false) }
            // The key may already be up: speech from before its release still plays.
            let first = max(playhead, start, speechStart.load(ordering: .relaxed))
            guard first < openEnd else { return (0, false) }
            isPlaying = true
            playhead = first
            untilSkip = 30 * milliseconds
            fadeOffset = 0
        }
        playhead = max(playhead, start)
        guard playhead < live, playhead < openEnd + 250 * milliseconds else {
            isPlaying = false
            return (0, false)
        }
        var sample = at(playhead)
        if fadeOffset > 0 {
            let length = 5 * milliseconds
            let mix = Float(fadePosition) / Float(length)
            sample = sample * (1 - mix) + at(playhead + fadeOffset) * mix
            fadePosition += 1
            if fadePosition == length {
                playhead += fadeOffset
                fadeOffset = 0
                untilSkip = 45 * milliseconds
            }
        } else if untilSkip > 0 {
            untilSkip -= 1
        } else if live - playhead > 45 * milliseconds {
            fadeOffset = bestSkip()
            fadePosition = 0
        }
        let isOpen = playhead < openEnd
        playhead += 1
        return (sample, isOpen)
    }

    private func at(_ index: Int) -> Float { ring[index & (Self.capacity - 1)] }

    /// The skip of 8 to 20 ms after which the waveform looks most like it does now.
    private func bestSkip() -> Int {
        var best = 8 * milliseconds
        var bestScore = -Float.infinity
        for offset in stride(from: 8 * milliseconds, through: 20 * milliseconds, by: 4) {
            var product: Float = 0
            var energy: Float = 1e-9
            for i in stride(from: 0, to: 12 * milliseconds, by: 4) {
                let ahead = at(playhead + offset + i)
                product += at(playhead + i) * ahead
                energy += ahead * ahead
            }
            let score = product / energy.squareRoot()
            if score > bestScore { (best, bestScore) = (offset, score) }
        }
        return best
    }

    // MARK: Control

    /// Call only while audio is stopped.
    func reset(sampleRate: Double) {
        queue.sync {
            self.sampleRate = sampleRate
            milliseconds = Int(sampleRate / 1000)
            written.store(0, ordering: .relaxed)
            matchEnd.store(0, ordering: .relaxed)
            allowedStart.store(0, ordering: .relaxed)
            if allowedEnd.load(ordering: .relaxed) != Int.max { allowedEnd.store(0, ordering: .relaxed) }
            playhead = 0
            isPlaying = false
            nextEnd = 0
            capture?.completion(.failure(.interrupted))
            capture = nil
            setMatching(false)
            updateTimer()
        }
    }

    /// Everything from now on may pass, if the voice matches.
    func allow() {
        allowedStart.store(written.load(ordering: .relaxed), ordering: .relaxed)
        allowedEnd.store(Int.max, ordering: .relaxed)
    }

    /// Nothing from now on may pass. What came before still plays to its end.
    func disallow() {
        allowedEnd.store(written.load(ordering: .relaxed), ordering: .relaxed)
    }

    func setVoice(_ voice: [Float]?) {
        queue.async { self.voice = voice }
    }

    func setActive(_ active: Bool) {
        queue.async {
            self.isActive = active
            if !active { self.setMatching(false) }
            self.updateTimer()
        }
    }

    func register(completion: @escaping @Sendable (Result<[Float], RegistrationError>) -> Void) {
        queue.async {
            self.capture = Capture(position: self.written.load(ordering: .acquiring), completion: completion)
            self.updateTimer()
        }
    }

    func cancelRegistration() {
        queue.async {
            self.capture = nil
            self.updateTimer()
        }
    }

    // MARK: Queue

    private func updateTimer() {
        let needed = isActive || capture != nil
        if needed, timer == nil {
            nextEnd = 0
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now(), repeating: .milliseconds(25), leeway: .milliseconds(5))
            timer.setEventHandler { [weak self] in self?.poll() }
            timer.resume()
            self.timer = timer
        } else if !needed {
            timer?.cancel()
            timer = nil
        }
    }

    private func poll() {
        let end = written.load(ordering: .acquiring)
        if capture != nil { continueCapture(end) }
        guard isActive, let voice, let model = loadedModel() else { return }
        let window = Int(sampleRate)
        let hop = window / 10
        let allowedEnd = allowedEnd.load(ordering: .relaxed)
        guard allowedEnd == Int.max || end < allowedEnd + window / 2 else { return setMatching(false) }
        // After a pause or a stall, continue with the newest second.
        if end - nextEnd > hop * 3 { nextEnd = end }
        while nextEnd <= end {
            if nextEnd >= window {
                let samples = read(nextEnd - window, count: window)
                let levels = levels(samples)
                let sorted = levels.sorted()
                noiseFloor = min(noiseFloor + 0.02, sorted[sorted.count / 10])
                // Comparing costs far more than measuring, so skip silence.
                let matches =
                    sorted[sorted.count - 1] > noiseFloor + 6
                    && (model.embed(samples, sampleRate: sampleRate).map { dot($0, voice) } ?? 0) > Self.threshold
                if matches {
                    let start = nextEnd - window + Self.speechStart(levels) * window / levels.count
                    speechStart.store(start, ordering: .relaxed)
                    matchEnd.store(nextEnd, ordering: .releasing)
                }
                setMatching(matches)
            }
            nextEnd += hop
        }
    }

    /// Index of the 20 ms frame where the latest run of speech began, less a
    /// little for soft first sounds. Gaps up to 0.2 s belong to the run.
    private static func speechStart(_ levels: [Float]) -> Int {
        let sorted = levels.sorted()
        let low = sorted[sorted.count / 20]
        let limit = low + 0.4 * (sorted[sorted.count * 95 / 100] - low)
        guard var start = levels.lastIndex(where: { $0 > limit }) else { return 0 }
        while let earlier = levels[..<start].lastIndex(where: { $0 > limit }), start - earlier <= 10 {
            start = earlier
        }
        return max(0, start - 4)
    }

    private func setMatching(_ matching: Bool) {
        guard matching != isMatching else { return }
        isMatching = matching
        onMatch(matching)
    }

    private func read(_ start: Int, count: Int) -> [Float] {
        (start..<start + count).map { ring[$0 & (Self.capacity - 1)] }
    }

    private func loadedModel() -> SpeakerModel? {
        if model == nil { model = SpeakerModel(path: modelPath) }
        return model
    }

    private func continueCapture(_ end: Int) {
        guard var current = capture else { return }
        capture = nil  // avoids copying the growing array
        current.samples += read(current.position, count: end - current.position)
        current.position = end
        if Double(current.samples.count) < Self.registrationSeconds * sampleRate {
            capture = current
        } else {
            current.completion(makeVoice(current.samples))
            updateTimer()
        }
    }

    /// Averages 1.5 s stretches, dropping those unlike the rest (pauses, noises).
    private func makeVoice(_ samples: [Float]) -> Result<[Float], RegistrationError> {
        guard let model = loadedModel() else { return .failure(.modelMissing) }
        guard speechToNoise(samples) > 10 else { return .failure(.tooQuiet) }
        let window = Int(sampleRate * 1.5)
        let all = stride(from: 0, through: samples.count - window, by: window / 2).compactMap {
            model.embed(Array(samples[$0..<$0 + window]), sampleRate: sampleRate)
        }
        var kept = all
        var voice: [Float] = []
        for _ in 0..<3 {
            guard let first = kept.first else { return .failure(.unclear) }
            voice = normalized(kept.dropFirst().reduce(first) { zip($0, $1).map(+) })
            kept = all.filter { dot($0, voice) > 0.5 }
        }
        return Double(kept.count) >= Double(all.count) * 0.6 ? .success(voice) : .failure(.unclear)
    }

    /// Level difference in dB between loud and quiet moments. Steady noise has almost none.
    private func speechToNoise(_ samples: [Float]) -> Float {
        let sorted = levels(samples).sorted()
        guard !sorted.isEmpty else { return 0 }
        return sorted[sorted.count * 95 / 100] - sorted[sorted.count / 20]
    }

    /// Level of each 20 ms in dB.
    private func levels(_ samples: [Float]) -> [Float] {
        let frame = Int(sampleRate / 50)
        return stride(from: 0, through: samples.count - frame, by: frame).map { start in
            10 * log10(samples[start..<start + frame].reduce(0) { $0 + $1 * $1 } / Float(frame) + 1e-12)
        }
    }
}
