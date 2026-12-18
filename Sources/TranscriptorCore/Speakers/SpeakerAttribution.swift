import Foundation

/// A recognized word with its place in the audio. `text` keeps its leading space.
public struct TimedWord: Sendable, Equatable {
    public var text: String
    public var start: Double
    public var end: Double

    public init(text: String, start: Double, end: Double) {
        self.text = text
        self.start = start
        self.end = end
    }
}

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

/// Decides who said each stretch of text.
enum SpeakerAttribution {
    struct Piece: Equatable {
        var text: String
        /// nil: not known.
        var speaker: Int?
        var start = 0.0
    }

    /// Below this average activity nobody is considered to be speaking.
    private static let minimumScore: Float = 0.25
    /// A voice holding this much of a sentence gets all of it: word times are a little off where
    /// one person takes over from another.
    private static let dominantShare = 0.75
    /// A change of voice shorter than this inside a sentence is treated as a glitch.
    private static let shortestTurn = 0.5

    static func pieces(of words: [TimedWord], previous: Int?, scores: (Double, Double) -> [Float]?) -> [Piece] {
        var out: [Piece] = []
        var last = previous
        for sentence in sentences(words) {
            for piece in split(sentence, previous: last, scores: scores) {
                if let speaker = piece.speaker { last = speaker }
                if let end = out.indices.last, out[end].speaker == piece.speaker {
                    out[end].text += piece.text
                } else {
                    out.append(piece)
                }
            }
        }
        return out
    }

    private static func sentences(_ words: [TimedWord]) -> [[TimedWord]] {
        var out: [[TimedWord]] = [[]]
        for word in words {
            out[out.count - 1].append(word)
            if let c = word.text.last(where: { !$0.isWhitespace && !SentenceSegmenter.closers.contains($0) }),
               SentenceSegmenter.terminators.contains(c) { out.append([]) }
        }
        return out.filter { !$0.isEmpty }
    }

    private static func split(_ words: [TimedWord], previous: Int?, scores: (Double, Double) -> [Float]?) -> [Piece] {
        let all = words.map(\.text).joined()
        var known = false
        var time: [Int: Double] = [:]
        var speakers: [Int?] = words.map { word in
            guard let s = scores(word.start, word.end) else { return nil }
            known = true
            guard let best = s.indices.max(by: { s[$0] < s[$1] }), s[best] >= minimumScore else { return nil }
            time[best, default: 0] += max(word.end - word.start, 0.01)
            return best
        }
        // Audible words but no clear voice: most likely the same person, too quiet.
        guard let (main, mainTime) = time.max(by: { $0.value < $1.value }) else {
            return [Piece(text: all, speaker: known ? previous : nil, start: words[0].start)]
        }
        if mainTime / time.values.reduce(0, +) >= dominantShare { return [Piece(text: all, speaker: main, start: words[0].start)] }

        // Words without a voice go with the word before them.
        var current = speakers.compactMap { $0 }.first
        for i in speakers.indices {
            if let s = speakers[i] { current = s } else { speakers[i] = current }
        }
        var runs: [(speaker: Int?, words: [TimedWord])] = []
        func add(_ speaker: Int?, _ words: [TimedWord]) {
            if let end = runs.indices.last, runs[end].speaker == speaker { runs[end].words += words } else { runs.append((speaker, words)) }
        }
        for (word, speaker) in zip(words, speakers) { add(speaker, [word]) }
        let raw = runs
        runs = []
        for run in raw {
            let length = run.words.last!.end - run.words.first!.start
            add(length < shortestTurn ? runs.last?.speaker ?? run.speaker : run.speaker, run.words)
        }
        return runs.map { Piece(text: $0.words.map(\.text).joined(), speaker: $0.speaker, start: $0.words[0].start) }
    }
}
