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
