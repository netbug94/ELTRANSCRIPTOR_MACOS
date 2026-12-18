import AVFAudio
import Testing
@testable import TranscriptorCore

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

/// A microphone that hears nothing, or cannot be started.
private final class SilentSource: AudioSource, @unchecked Sendable {
    let broken: Bool
    private(set) var stopped = false
    init(broken: Bool = false) { self.broken = broken }
    func start(_ onBuffer: @escaping @Sendable (SourceAudio) -> Void) throws {
        if broken { throw TranscriptionError(message: "broken") }
    }
    func stop() { stopped = true }
}

private func english() async throws -> SpeechRecognizer.Language {
    try #require(await SpeechRecognizer.languages().first { $0.id == "en-US" })
}

/// These use Apple's speech model, which macOS downloads if it is not there yet.
@Test(.timeLimit(.minutes(1))) func aRunStoppedBeforeItStartsStillEnds() async throws {
    let pipeline = TranscriptionPipeline(source: SilentSource(), recognizer: SpeechRecognizer(language: try await english()))
    await pipeline.stop()
    try await pipeline.run { _ in }
}

@Test(.timeLimit(.minutes(1))) func afterAnErrorNothingKeepsRunning() async throws {
    let source = SilentSource(broken: true)
    let pipeline = TranscriptionPipeline(source: source, recognizer: SpeechRecognizer(language: try await english()))
    await #expect(throws: TranscriptionError.self) { try await pipeline.run { _ in } }
    #expect(source.stopped)
}
