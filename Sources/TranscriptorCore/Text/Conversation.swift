import Foundation

/// The two sides of a call: what the Mac played and what the microphone heard.
public enum Conversation {
    /// The one speaker on the microphone.
    public static let microphoneName = "Mic input"

    private struct Turn {
        let who: String
        var text: String
        var translation = ""
    }

    /// Both sides in the order they were spoken, a paragraph per turn.
    public static func text(audio: Transcript, microphone: Transcript) -> String {
        var turns = turns(audio: audio.lines, microphone: microphone.lines)
        add(Turn(who: name(nil), text: audio.liveText), to: &turns)
        add(Turn(who: microphoneName, text: microphone.liveText), to: &turns)
        return turns.map { "\($0.who): \($0.text)" }.joined(separator: "\n")
    }

    /// The same as a Markdown document, with every turn's translation, if any, quoted below it.
    public static func markdown(audio: [Transcript.Line], microphone: [Transcript.Line], started: Date) -> String {
        let title = "# Conversation, \(started.formatted(date: .long, time: .shortened))"
        let turns = turns(audio: audio, microphone: microphone, longest: 600).map {
            "**\($0.who):** \($0.text)" + ($0.translation.isEmpty ? "" : "\n\n> \($0.translation)")
        }
        return ([title] + turns).joined(separator: "\n\n") + "\n"
    }

    /// A turn longer than `longest` characters is broken up.
    private static func turns(audio: [Transcript.Line], microphone: [Transcript.Line], longest: Int = .max) -> [Turn] {
        let lines = audio.map { (name($0.person), $0) } + microphone.map { (microphoneName, $0) }
        // Lines of one side stay in order even if their times are equal.
        let ordered = lines.enumerated().sorted { ($0.element.1.date, $0.offset) < ($1.element.1.date, $1.offset) }.map(\.element)
        var turns: [Turn] = []
        for (who, line) in ordered {
            add(Turn(who: who, text: line.text, translation: line.translation ?? ""), to: &turns, longest: longest)
        }
        return turns
    }

    private static func add(_ new: Turn, to turns: inout [Turn], longest: Int = .max) {
        guard !new.text.isEmpty else { return }
        if let last = turns.last, last.who == new.who, last.text.count < longest {
            turns[turns.count - 1].text = TranscriptAssembler.join([last.text, new.text])
            turns[turns.count - 1].translation = TranscriptAssembler.join([last.translation, new.translation])
        } else {
            turns.append(new)
        }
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
