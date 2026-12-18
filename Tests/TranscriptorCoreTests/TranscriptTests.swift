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
    #expect(a.finalizedText == "Hello.")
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
    var audio = Transcript(), me = Transcript()
    audio.commit("Did you finish?", speaker: 0, at: at(1))
    audio.commit("Great. Thanks.", speaker: 1, at: at(5))
    me = Transcript(source: Conversation.microphoneName)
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

@Test func soundIsPlacedByItsClockTime() {
    var t = Timeline()
    t.append([1, 2, 3], at: 100_000)
    #expect(t.take(from: 99_999, to: 100_002) == [0, 1, 2])
    t.append([4], at: 100_203)
    #expect(t.end == 100_204)
    #expect(t.take(from: 100_002, to: 100_300).filter { $0 != 0 } == [3, 4])
    #expect(t.start == 100_300)
}

@Test func onlyEchoScrapsAreMuted() {
    var gate = ResidueGate()
    let loud = [Float](repeating: 0.1, count: 256 * 40), scrap = [Float](repeating: 0.001, count: 256 * 40)
    #expect(gate.filter(scrap, original: loud).allSatisfy { $0 == 0 })
    let voice = gate.filter(loud, original: loud)
    #expect(voice.filter { $0 == 0.1 }.count == 256 * 28)
}
