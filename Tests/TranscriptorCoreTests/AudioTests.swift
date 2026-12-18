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

@Test func smallBlocksAreJoined() throws {
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
    var collector = BlockCollector(format: format)
    var sent: [SourceAudio] = []
    func play(_ blocks: Range<Int>, from begin: Double) {
        for block in blocks {
            let samples = (0..<512).map { Float(block * 512 + $0) }
            collector.add(samples, bytes: 2048, at: begin + Double(block * 512) / 48_000) { sent.append($0) }
        }
    }
    play(0..<20, from: 10)
    #expect(sent.count == 2)
    // After a pause, what was left comes first, at its own time.
    play(20..<40, from: 15)
    #expect(sent.flatMap(\.pcm.samples).prefix(20 * 512) == (0..<(20 * 512)).map { Float($0) }[...])
    for block in sent {
        let first = Double(block.pcm.samples[0])
        #expect(abs(block.time - ((first < 20 * 512 ? 10 : 15) + first / 48_000)) < 0.001)
    }
}

/// Playback comes in longer blocks than the microphone, so its first block after a silence arrives late.
@Test(arguments: [0.0, 0.013, 0.029, 0.041]) func noPlaybackIsMissedWhenTheMacStartsPlaying(offset: Double) {
    var pairing = EchoPairing()
    var events: [(now: Double, time: Double, count: Int, playback: Bool)] = []
    for i in 0..<100 { events.append((Double(i + 1) * 0.04 + 0.01, Double(i) * 0.04, 640, false)) }
    // Silent for two seconds, then sound.
    for i in 0..<20 { events.append((2 + offset + Double(i + 1) * 0.1 + 0.03, 2 + offset + Double(i) * 0.1, 1600, true)) }
    var compared = 0
    for event in events.sorted(by: { $0.now < $1.now }) {
        let piece = pairing.add([Float](repeating: 1, count: event.count), toPlayback: event.playback, at: 100 + event.time, now: 100 + event.now)
        compared += piece?.playback.filter { $0 == 1 }.count ?? 0
    }
    // All of it was compared but what came last.
    #expect(compared >= Int((4 - 2 - offset) * 16_000) - 100)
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
