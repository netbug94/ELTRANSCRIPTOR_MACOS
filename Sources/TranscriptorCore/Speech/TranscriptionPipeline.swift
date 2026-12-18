import AVFAudio
import Foundation

/// Audio source → resampler → recognizer → text events.
public final class TranscriptionPipeline: @unchecked Sendable {
    public enum Event: Sendable {
        case downloading(Double)
        case listening
        /// The not-yet-final tail changed.
        case partial(String)
        /// A stretch of speech was finalized; the speaker is nil when not known.
        case final(String, speaker: Int?, at: Date)
    }

    private let source: AudioSource
    private let recognizer: SpeechRecognizer
    private let speakers: SpeakerTracker?
    /// Finished text is held back (still shown as live) this long at most to learn who said it.
    private static let longestWait: Duration = .seconds(4)
    private let queue = DispatchQueue(label: "ElTranscriptor.pipeline", qos: .userInitiated)
    private var conditioner: AudioConditioner?
    private var stopped = false
    /// Seconds of audio given to the recognizer.
    private var heard = 0.0
    /// Called once, when the first sound that is not silence arrives. Set before `run`.
    public var onSound: (@Sendable () -> Void)?

    public init(source: AudioSource, recognizer: SpeechRecognizer, speakers: SpeakerTracker? = nil) {
        self.source = source
        self.recognizer = recognizer
        self.speakers = speakers
    }

    /// Runs until `stop()` is called. Events arrive in order. After an error nothing is left running.
    public func run(onEvent: @escaping @Sendable (Event) -> Void) async throws {
        do {
            try await transcribe(onEvent)
        } catch {
            await stop()
            throw error
        }
    }

    private func transcribe(_ onEvent: @escaping @Sendable (Event) -> Void) async throws {
        let format = try await recognizer.prepare { onEvent(.downloading($0)) }
        let results = try await recognizer.start()
        speakers?.beginRun()
        // Nothing else would end the results of a run that was stopped before it got here.
        guard try startSource(format) else { return await recognizer.finish() }
        onEvent(.listening)

        var assembler = TranscriptAssembler()
        var waiting: [(segment: TranscriptAssembler.Segment, since: ContinuousClock.Instant, zero: Date)] = []

        func sendPartial() {
            onEvent(.partial(TranscriptAssembler.join(waiting.map(\.segment.text) + [assembler.volatileText])))
        }
        /// Sends the finished text whose speaker is known by now, in order.
        func release(all: Bool = false) {
            var sent = false
            while let next = waiting.first {
                let segment = next.segment
                func date(_ time: Double) -> Date { next.zero.addingTimeInterval(time) }
                if let speakers, !segment.words.isEmpty {
                    let force = all || ContinuousClock.now - next.since > Self.longestWait
                    guard let pieces = speakers.pieces(of: segment.words, force: force) else { break }
                    for piece in pieces { onEvent(.final(piece.text, speaker: piece.speaker, at: date(piece.start))) }
                } else {
                    onEvent(.final(segment.text, speaker: nil, at: date(segment.start)))
                }
                waiting.removeFirst()
                sent = true
            }
            if sent { sendPartial() }
        }

        for try await step in Self.steps(results, ticking: speakers != nil) {
            guard let result = step else { release(); continue }
            switch assembler.apply(result) {
            case .none:
                continue
            case .volatileUpdated:
                sendPartial()
            case let .finalized(segment):
                // Audio arrives in real time, so the newest of it was heard just now. Counting back from
                // there stays right even if the audio had gaps.
                waiting.append((segment, .now, Date().addingTimeInterval(-queue.sync { heard })))
                sendPartial()
                release()
                assembler.trim(keepingLast: 120)
            }
        }
        await speakers?.endRun()
        release(all: true)
    }

    /// The results, with a nil every quarter second in between to check on waiting text.
    private static func steps(_ results: AsyncThrowingStream<ASRResult, Error>,
                              ticking: Bool) -> AsyncThrowingStream<ASRResult?, Error> {
        let (stream, output) = AsyncThrowingStream<ASRResult?, Error>.makeStream()
        let ticker = ticking ? Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                output.yield(nil)
            }
        } : nil
        Task {
            do {
                for try await result in results { output.yield(result) }
                output.finish()
            } catch { output.finish(throwing: error) }
            ticker?.cancel()
        }
        return stream
    }

    /// False if `stop()` came first.
    private func startSource(_ format: AVAudioFormat) throws -> Bool {
        try queue.sync {
            guard !stopped else { return false }
            conditioner = AudioConditioner(output: format)
            try source.start { [self] audio in
                queue.async { self.ingest(audio) }
            }
            return true
        }
    }

    private func ingest(_ audio: SourceAudio) {
        guard !stopped, let buffer = conditioner?.convert(audio.pcm) else { return }
        recognizer.feed(buffer)
        heard += Double(buffer.frameLength) / buffer.format.sampleRate
        speakers?.append(audio)
        if let onSound, AudioConditioner.peak(buffer) > 0 {
            self.onSound = nil
            onSound()
        }
    }

    public func stop() async {
        queue.sync {
            stopped = true
            source.stop()
        }
        await recognizer.finish()
    }
}
