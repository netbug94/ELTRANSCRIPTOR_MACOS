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
        func whole(_ speaker: Int?) -> [Piece] { [piece(words, by: speaker)] }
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
            return whole(known ? previous : nil)
        }
        if mainTime / time.values.reduce(0, +) >= dominantShare { return whole(main) }

        // Words without a voice go with the word before them.
        var current = speakers.compactMap { $0 }.first
        for i in speakers.indices {
            if let s = speakers[i] { current = s } else { speakers[i] = current }
        }
        var runs: [(speaker: Int?, words: [TimedWord])] = []
        func add(_ speaker: Int?, _ words: [TimedWord]) {
            if let end = runs.indices.last, runs[end].speaker == speaker {
                runs[end].words += words
            } else {
                runs.append((speaker, words))
            }
        }
        for (word, speaker) in zip(words, speakers) { add(speaker, [word]) }
        let raw = runs
        runs = []
        for run in raw {
            let length = run.words.last!.end - run.words.first!.start
            add(length < shortestTurn ? runs.last?.speaker ?? run.speaker : run.speaker, run.words)
        }
        return runs.map { piece($0.words, by: $0.speaker) }
    }

    private static func piece(_ words: [TimedWord], by speaker: Int?) -> Piece {
        Piece(text: words.map(\.text).joined(), speaker: speaker, start: words[0].start)
    }
}
