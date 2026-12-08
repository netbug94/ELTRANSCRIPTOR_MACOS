import AVFAudio
import Foundation

/// Audio source → resampler → recognizer → text events.
public final class TranscriptionPipeline: @unchecked Sendable {
    public enum Event: Sendable {
        case downloading(Double)
        case listening
        /// The not-yet-final tail changed.
        case partial(String)
        /// A stretch of speech was finalized.
        case final(String)
    }

    private let source: AudioSource
    private let recognizer: SpeechRecognizer
    private let queue = DispatchQueue(label: "ElTranscriptor.pipeline", qos: .userInitiated)
    private var conditioner: AudioConditioner?
    private var stopped = false
    /// Called with the loudest sample of every block of audio. Set before `run`.
    public var onLevel: (@Sendable (Float) -> Void)?

    public init(source: AudioSource, recognizer: SpeechRecognizer) {
        self.source = source
        self.recognizer = recognizer
    }

    /// Runs until `stop()` is called. Events arrive in order.
    public func run(onEvent: @escaping @Sendable (Event) -> Void) async throws {
        let format = try await recognizer.prepare { onEvent(.downloading($0)) }
        let results = try await recognizer.start()
        do {
            try startSource(format)
        } catch {
            await recognizer.finish()
            throw error
        }
        onEvent(.listening)

        var assembler = TranscriptAssembler()
        for try await result in results {
            switch assembler.apply(result) {
            case .none:
                continue
            case .volatileUpdated:
                onEvent(.partial(assembler.volatileText))
            case let .finalized(segment):
                onEvent(.final(segment.text))
                onEvent(.partial(assembler.volatileText))
                assembler.trim(keepingLast: 120)
            }
        }
    }

    private func startSource(_ format: AVAudioFormat) throws {
        try queue.sync {
            guard !stopped else { return }
            conditioner = AudioConditioner(output: format)
            try source.start { [self] audio in
                queue.async { self.ingest(audio) }
            }
        }
    }

    private func ingest(_ audio: SourceAudio) {
        guard !stopped, let buffer = conditioner?.convert(audio.pcm) else { return }
        recognizer.feed(buffer)
        onLevel?(AudioConditioner.peak(buffer))
    }

    public func stop() async {
        queue.sync {
            stopped = true
            source.stop()
        }
        await recognizer.finish()
    }
}
