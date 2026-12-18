import AVFoundation
import TranscriptorCore

/// Transcribes the microphone into its own transcript, next to and independent of the Mac's audio.
@MainActor
final class MicrophoneSession {
    enum Status {
        case downloading(Double), listening, denied, failed(String)
    }

    private(set) var transcript = Transcript(source: Conversation.microphoneName)
    var onChange: () -> Void = {}
    var onStatus: (Status) -> Void = { _ in }
    /// Whether this text came out of the loudspeakers rather than from the user.
    var isEcho: (String) -> Bool = { _ in false }

    private let echoRemover = EchoRemover()
    private var pipeline: TranscriptionPipeline?
    private var runTask: Task<Void, Never>?
    private var generation = 0

    /// Stops what is running, then listens in `language`; nil just stops.
    func restart(_ language: SpeechRecognizer.Language?) {
        generation += 1
        let current = generation
        let oldPipeline = pipeline
        let oldTask = runTask
        pipeline = nil
        runTask = Task {
            await oldPipeline?.stop()
            await oldTask?.value
            transcript.flush()
            onChange()
            guard let language, current == generation else { return }
            guard await AVCaptureDevice.requestAccess(for: .audio) else {
                if current == generation { onStatus(.denied) }
                return
            }
            guard current == generation else { return }
            // Loads in the background; the microphone works meanwhile. If it fails, `isEcho` is what is left.
            Task { [echoRemover] in try? await echoRemover.prepare() }
            let pipeline = TranscriptionPipeline(source: EchoFreeMicrophone(remover: echoRemover), recognizer: SpeechRecognizer(language: language))
            self.pipeline = pipeline
            do {
                try await pipeline.run { [weak self] event in
                    DispatchQueue.main.async { self?.handle(event, generation: current) }
                }
            } catch {
                if current == generation { onStatus(.failed(error.localizedDescription)) }
            }
        }
    }

    func clear() {
        transcript.clear()
        onChange()
    }

    private func handle(_ event: TranscriptionPipeline.Event, generation current: Int) {
        switch event {
        case let .downloading(progress):
            if current == generation { onStatus(.downloading(progress)) }
        case .listening:
            if current == generation { onStatus(.listening) }
        case let .partial(text):
            transcript.setLive(isEcho(text) ? "" : text)
            onChange()
        case let .final(text, _, date):
            if isEcho(text) { transcript.setLive("") } else { transcript.commit(text, at: date) }
            onChange()
        }
    }
}
