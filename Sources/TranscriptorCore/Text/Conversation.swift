import Foundation

/// The two sides of a call: what the Mac played and what the microphone heard.
public enum Conversation {
    /// The one speaker on the microphone.
    public static let microphoneName = "Mic input"

    /// Both sides in the order they were spoken, a paragraph per turn.
    public static func text(audio: Transcript, microphone: Transcript) -> String {
        var turns = audio.lines.map { (who: name($0.person), text: $0.text, date: $0.date) }
        turns += microphone.lines.map { (who: microphoneName, text: $0.text, date: $0.date) }
        // Lines of one side stay in order even if their times are equal.
        var ordered = turns.enumerated().sorted { ($0.element.date, $0.offset) < ($1.element.date, $1.offset) }.map(\.element)
        for (who, live) in [(name(nil), audio.liveText), (microphoneName, microphone.liveText)] where !live.isEmpty {
            ordered.append((who, live, .distantFuture))
        }
        var out: [(who: String, text: String)] = []
        for turn in ordered {
            if let last = out.last, last.who == turn.who {
                out[out.count - 1].text = TranscriptAssembler.join([last.text, turn.text])
            } else {
                out.append((turn.who, turn.text))
            }
        }
        return out.map { "\($0.who): \($0.text)" }.joined(separator: "\n")
    }

    private static func name(_ person: Int?) -> String { person.map(Transcript.name(ofPerson:)) ?? "Others" }

    /// Without headphones the microphone also hears the others from the loudspeakers. True when most of
    /// `text` was just said by them, judged by pairs of neighboring words.
    public static func isEcho(_ text: String, of audio: Transcript) -> Bool {
        let said = pairs(text)
        // Too short to tell; people do repeat "yes, exactly".
        guard said.count >= 3 else { return false }
        let heard = Set(pairs((audio.lines.suffix(8).map(\.text) + [audio.liveText]).joined(separator: " ")))
        return Double(said.filter(heard.contains).count) / Double(said.count) >= 0.6
    }

    private static func pairs(_ text: String) -> [String] {
        let words = text.lowercased().split { !$0.isLetter && !$0.isNumber && $0 != "'" }
        return zip(words, words.dropFirst()).map { "\($0) \($1)" }
    }
}
