import Foundation

/// What the window shows: finished sentences (each may carry a translation) and the text still
/// being spoken.
public struct Transcript: Sendable {
    public struct Line: Sendable, Equatable {
        public let id: Int
        public let text: String
        public var translation: String?
    }

    public private(set) var lines: [Line] = []
    private var segmenter = SentenceSegmenter()
    private var volatile = ""
    private var nextID = 0

    public init() {}

    /// The unfinished sentence.
    public var liveText: String { TranscriptAssembler.join([segmenter.pending, volatile]) }

    /// Add finalized text; returns the sentences it completed.
    @discardableResult
    public mutating func commit(_ text: String) -> [Line] {
        volatile = ""
        return segmenter.append(text).map { add($0) }
    }

    public mutating func setLive(_ text: String) { volatile = text }

    /// Close the unfinished sentence (capture is stopping or restarting).
    @discardableResult
    public mutating func flush() -> Line? {
        let tail = TranscriptAssembler.join([segmenter.flush() ?? "", volatile])
        volatile = ""
        return tail.isEmpty ? nil : add(tail)
    }

    public mutating func setTranslation(_ text: String, for id: Int) {
        if let i = lines.firstIndex(where: { $0.id == id }) { lines[i].translation = text }
    }

    public mutating func removeTranslations() {
        for i in lines.indices { lines[i].translation = nil }
    }

    public mutating func clear() {
        lines = []
        volatile = ""
        _ = segmenter.flush()
    }

    private mutating func add(_ text: String) -> Line {
        let line = Line(id: nextID, text: text)
        nextID += 1
        lines.append(line)
        return line
    }
}
