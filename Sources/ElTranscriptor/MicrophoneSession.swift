import AVFoundation
import TranscriptorCore

/// Transcribes the microphone into its own transcript, next to and independent of the Mac's audio.
@MainActor
final class MicrophoneSession {
    enum Status {
        case downloading(Double), listening, denied, failed(String)
    }

    private struct Denied: Error {}

    private(set) var transcript = Transcript(source: Conversation.microphoneName)
    var onChange: () -> Void = {}
    var onStatus: (Status) -> Void = { _ in }
    /// Whether this text came out of the loudspeakers rather than from the user.
    var isEcho: (String) -> Bool = { _ in false }

    private let echoRemover = EchoRemover()
    private lazy var runner = PipelineRunner(onEvent: { [weak self] in self?.handle($0) }, onFailure: { [weak self] error in
        self?.onStatus(error is Denied ? .denied : .failed(error.localizedDescription))
    })

    /// Stops what is running, then listens in `language`; nil just stops.
    func restart(_ language: SpeechRecognizer.Language?) {
        runner.restart(stopped: { [self] in
            transcript.flush()
            onChange()
        }, make: { [echoRemover] in
            guard let language else { return nil }
            guard await AVCaptureDevice.requestAccess(for: .audio) else { throw Denied() }
            // Loads in the background; the microphone works meanwhile. If it fails, `isEcho` is what is left.
            Task { try? await echoRemover.prepare() }
            return TranscriptionPipeline(source: EchoFreeMicrophone(remover: echoRemover),
                                         recognizer: SpeechRecognizer(language: language))
        })
    }

    /// Closes the unfinished sentence, before the text is saved for the last time.
    func flush() { transcript.flush() }

    func clear() {
        transcript.clear()
        onChange()
    }

    private func handle(_ event: TranscriptionPipeline.Event) {
        switch event {
        case let .downloading(progress):
            onStatus(.downloading(progress))
        case .listening:
            onStatus(.listening)
        case let .partial(text):
            transcript.setLive(isEcho(text) ? "" : text)
            onChange()
        case let .final(text, _, date):
            if isEcho(text) { transcript.setLive("") } else { transcript.commit(text, at: date) }
            onChange()
        }
    }
}
