import Foundation

/// What the window shows: finished sentences (each may carry a translation) and the text still
/// being spoken.
public struct Transcript: Sendable {
    public struct Line: Sendable, Equatable {
        public let id: Int
        public let text: String
        public var translation: String?
        /// 1, 2, 3… in the order people were first heard; nil when not known.
        public let person: Int?
        /// When it was said.
        public let date: Date
    }

    public private(set) var lines: [Line] = []
    private var segmenter = SentenceSegmenter()
    private var volatile = ""
    /// The `id` of the next line. Never used twice, not even after `clear`.
    public private(set) var nextID = 0
    /// The person saying the unfinished sentence.
    private var person: Int?
    /// When the unfinished sentence began.
    private var pendingSince: Date?
    /// Voices in the order they were first heard.
    private var voices: [Int] = []
    /// A long speech is broken into paragraphs of about this size.
    private static let paragraphLength = 600
    /// Everything is said by this one source ("Mic input") rather than by numbered people.
    private let source: String?

    public init(source: String? = nil) { self.source = source }

    /// The unfinished sentence.
    public var liveText: String { TranscriptAssembler.join([segmenter.pending, volatile]) }

    /// Add finalized text; returns the sentences it completed.
    @discardableResult
    public mutating func commit(_ text: String, speaker: Int? = nil, at date: Date = .now) -> [Line] {
        volatile = ""
        let now = speaker.map { number(of: $0) }
        var done: [Line] = []
        if now != person {
            // Someone else took over mid-sentence.
            if let tail = segmenter.flush() { done.append(add(tail)) }
            person = now
        }
        if segmenter.pending.isEmpty { pendingSince = date }
        for sentence in segmenter.append(text) {
            done.append(add(sentence))
            pendingSince = date
        }
        if segmenter.pending.isEmpty { pendingSince = nil }
        return done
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
        person = nil
        pendingSince = nil
        voices = []
    }

    public enum Side: Sendable { case original, translation }

    /// A stretch of finished text by one person, or one sentence when the speaker is not known.
    public struct Paragraph: Sendable, Equatable {
        public let person: Int?
        /// Who is speaking, when that is not a numbered person.
        public let source: String?
        public fileprivate(set) var text: String
        /// "Person 1: ", "Mic input: " or nothing.
        public var mark: String { (source ?? person.map(Transcript.name(ofPerson:))).map { $0 + ": " } ?? "" }
    }

    /// Finished text for reading.
    public func paragraphs(_ side: Side) -> [Paragraph] {
        var out: [Paragraph] = []
        for line in lines {
            guard let text = side == .original ? line.text : line.translation else { continue }
            if let last = out.last, last.text.count < Self.paragraphLength,
               source != nil || (last.person != nil && last.person == line.person) {
                out[out.count - 1].text = TranscriptAssembler.join([last.text, text])
            } else {
                out.append(Paragraph(person: line.person, source: source, text: text))
            }
        }
        return out
    }

    /// The same as plain text, for copying.
    public static func text(_ paragraphs: [Paragraph]) -> String {
        paragraphs.map { $0.mark + $0.text }.joined(separator: "\n")
    }

    static func name(ofPerson number: Int) -> String { "Person \(number)" }

    private mutating func number(of voice: Int) -> Int {
        if let i = voices.firstIndex(of: voice) { return i + 1 }
        voices.append(voice)
        return voices.count
    }

    private mutating func add(_ text: String) -> Line {
        let line = Line(id: nextID, text: text, person: person, date: pendingSince ?? .now)
        pendingSince = nil
        nextID += 1
        lines.append(line)
        return line
    }
}
