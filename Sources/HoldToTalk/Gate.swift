/// Per-sample gain: fades in on press, stays open for `tail` seconds after
/// release so word endings survive, then fades out.
struct Gate {
    private let attackStep: Float
    private let releaseStep: Float
    private let tailSamples: Int
    private var remainingTail = 0
    private var gain: Float = 0

    init(sampleRate: Double, attack: Double = 0.005, release: Double = 0.02, tail: Double = 0.2) {
        attackStep = Float(1 / (attack * sampleRate))
        releaseStep = Float(1 / (release * sampleRate))
        tailSamples = Int(tail * sampleRate)
    }

    mutating func next(pressed: Bool) -> Float {
        if pressed {
            remainingTail = tailSamples
        } else if remainingTail > 0 {
            remainingTail -= 1
        }
        if pressed || remainingTail > 0 {
            gain = min(1, gain + attackStep)
        } else {
            gain = max(0, gain - releaseStep)
        }
        return gain
    }
}
