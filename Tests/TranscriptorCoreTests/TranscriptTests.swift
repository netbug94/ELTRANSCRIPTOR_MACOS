import Foundation
import Testing
@testable import TranscriptorCore

@Test func sentencesSplitAndTailStaysLive() {
    var t = Transcript()
    let done = t.commit("Hello there. How are")
    #expect(done.map(\.text) == ["Hello there."])
    t.setLive("you")
    #expect(t.liveText == "How are you")
    #expect(t.flush()?.text == "How are you")
    #expect(t.liveText.isEmpty)
}

@Test func translationsAttachAndClear() {
    var t = Transcript()
    let line = t.commit("Good morning.")[0]
    t.setTranslation("Buenos días.", for: line.id)
    #expect(t.lines[0].translation == "Buenos días.")
    t.removeTranslations()
    #expect(t.lines[0].translation == nil)
    t.clear()
    #expect(t.lines.isEmpty)
}

@Test func finalResultReplacesGuess() {
    var a = TranscriptAssembler()
    #expect(a.apply(ASRResult(text: "hel", isFinal: false, audioStart: 0, audioEnd: 1)) == .volatileUpdated)
    _ = a.apply(ASRResult(text: "Hello.", isFinal: true, audioStart: 0, audioEnd: 1))
    #expect(a.volatileText.isEmpty)
    #expect(a.finalized.map(\.text) == ["Hello."])
}

@Test func turnsAreMarkedAndNumberedInOrder() {
    var t = Transcript()
    t.commit("Hello there. How are you?", speaker: 5)
    t.commit("Fine, and", speaker: 2)
    t.commit("Good.", speaker: 5)
    #expect(Transcript.text(t.paragraphs(.original)) == "Person 1: Hello there. How are you?\nPerson 2: Fine, and\nPerson 1: Good.")
    t.setTranslation("Bien, y", for: t.lines[2].id)
    #expect(Transcript.text(t.paragraphs(.translation)) == "Person 2: Bien, y")
    t.clear()
    t.commit("Hi.", speaker: 2)
    #expect(Transcript.text(t.paragraphs(.original)) == "Person 1: Hi.")
}

@Test func withoutSpeakersEverySentenceHasItsLine() {
    var t = Transcript()
    t.commit("One. Two.")
    #expect(Transcript.text(t.paragraphs(.original)) == "One.\nTwo.")
}

private func words(_ text: String) -> [TimedWord] {
    text.split(separator: " ").enumerated().map {
        TimedWord(text: ($0 == 0 ? "" : " ") + $1, start: Double($0), end: Double($0) + 1)
    }
}

/// One-second words; `voices[i]` speaks during word i, nil is silence.
private func pieces(_ text: String, _ voices: [Int?], previous: Int? = nil) -> [SpeakerAttribution.Piece] {
    var activity = SpeakerActivity()
    for voice in voices {
        var frame = [Float](repeating: 0.05, count: 8)
        if let voice { frame[voice] = 0.9 }
        for _ in 0..<100 { activity.append(frame) }
    }
    return SpeakerAttribution.pieces(of: words(text), previous: previous) { activity.scores(from: $0, to: $1) }
        .map { .init(text: $0.text, speaker: $0.speaker) }
}

@Test func wordsGoToWhoeverSpeaks() {
    #expect(pieces("Are you sure? Yes I am.", [0, 0, 0, 1, 1, 1])
        == [.init(text: "Are you sure?", speaker: 0), .init(text: " Yes I am.", speaker: 1)])
    // Changing over inside a sentence.
    #expect(pieces("so I think no wait", [0, 0, 0, 1, 1])
        == [.init(text: "so I think", speaker: 0), .init(text: " no wait", speaker: 1)])
    // One stray word does not split a sentence.
    #expect(pieces("one two three four five.", [0, 0, 1, 0, 0]) == [.init(text: "one two three four five.", speaker: 0)])
    // Too quiet: the same person. Not heard by the model at all: unknown.
    #expect(pieces("hm yes", [nil, nil], previous: 3) == [.init(text: "hm yes", speaker: 3)])
    #expect(pieces("hm yes", [], previous: 3) == [.init(text: "hm yes", speaker: nil)])
}

@Test func conversationIsInSpokenOrder() {
    func at(_ s: Double) -> Date { Date(timeIntervalSince1970: s) }
    var audio = Transcript(), me = Transcript(source: Conversation.microphoneName)
    audio.commit("Did you finish?", speaker: 0, at: at(1))
    audio.commit("Great. Thanks.", speaker: 1, at: at(5))
    me.commit("Yes, I", at: at(3))
    me.commit("sent it.", at: at(6))
    #expect(Conversation.text(audio: audio, microphone: me)
        == "Person 1: Did you finish?\nMic input: Yes, I sent it.\nPerson 2: Great. Thanks.")
    #expect(Transcript.text(me.paragraphs(.original)) == "Mic input: Yes, I sent it.")
}

@Test func loudspeakerEchoIsRecognized() {
    var audio = Transcript()
    audio.commit("The travel costs look too high for this quarter.", speaker: 0)
    #expect(Conversation.isEcho("travel costs look too high this quarter", of: audio))
    #expect(!Conversation.isEcho("I think the travel budget is fine for now", of: audio))
    #expect(!Conversation.isEcho("too high", of: audio))
}

@Test func sentencesEndWhereTheyShould() {
    func split(_ text: String) -> [String] {
        let (sentences, rest) = SentenceSegmenter.split(text)
        return sentences + ["|" + rest]
    }
    #expect(split("Dr. Smith paid 3.5 dollars. \"Really?\" he") == ["Dr. Smith paid 3.5 dollars.", "\"Really?\"", "|he"])
    #expect(split("J. K. Rowling wrote it") == ["|J. K. Rowling wrote it"])
    #expect(split("今日は。元気ですか？はい") == ["今日は。", "元気ですか？", "|はい"])
    var endless = SentenceSegmenter()
    let parts = endless.append(String(repeating: "la ", count: 100))
    #expect(parts.count == 1 && parts[0].count <= 160 && !endless.pending.isEmpty)
}

@Test func speechLanguagesMapToTranslationLanguages() {
    let expected = ["en-US": "en", "es-MX": "es", "zh-CN": "zh-Hans", "zh-TW": "zh-Hant", "zh-HK": "zh-Hant", "yue-CN": "zh-Hant"]
    for (speech, translation) in expected { #expect(TranslationLanguage(speechLocale: speech).id == translation) }
}
