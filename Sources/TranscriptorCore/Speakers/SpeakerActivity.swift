/// How active each voice was, in 10 ms frames. Pure value type.
struct SpeakerActivity: Sendable {
    static let voices = 8
    static let framesPerSecond = 100.0
    private static let keptFrames = 120 * 100

    private var frames: [Float] = []
    private var firstFrame = 0

    /// Frames received so far, including the dropped ones.
    var endFrame: Int { firstFrame + frames.count / Self.voices }

    mutating func append(_ probabilities: [Float]) {
        frames += probabilities
        let extra = frames.count / Self.voices - Self.keptFrames
        // Drop in big steps; removing from the front copies everything.
        if extra > Self.keptFrames {
            frames.removeFirst(extra * Self.voices)
            firstFrame += extra
        }
    }

    /// Adds frames in which nobody speaks, up to `frame`.
    mutating func skip(to frame: Int) {
        if frame > endFrame { append([Float](repeating: 0, count: (frame - endFrame) * Self.voices)) }
    }

    /// Average activity of every voice between two times; nil when that stretch is not known.
    func scores(from start: Double, to end: Double) -> [Float]? {
        let first = max(firstFrame, Int(start * Self.framesPerSecond))
        let last = min(endFrame, max(first + 1, Int(end * Self.framesPerSecond)))
        guard first < last else { return nil }
        var sums = [Float](repeating: 0, count: Self.voices)
        for frame in first..<last {
            for voice in 0..<Self.voices { sums[voice] += frames[(frame - firstFrame) * Self.voices + voice] }
        }
        return sums.map { $0 / Float(last - first) }
    }
}
