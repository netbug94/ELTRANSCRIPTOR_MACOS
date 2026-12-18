import Foundation
import TranscriptorCore

/// `ElTranscriptor --check [FILE] [--seconds N] [--no-text]`: transcribe for a few seconds and
/// report who spoke and whether any sound arrived. Without FILE it listens to the Mac's audio.
/// `--no-text` prints the number of words instead of the words.
func runCheck(_ arguments: [String]) -> Never {
    var file: String?
    var seconds = 12.0
    var showText = true
    var rest = arguments[...]
    while let argument = rest.popFirst() {
        switch argument {
        case "--seconds": seconds = rest.popFirst().flatMap(Double.init) ?? seconds
        case "--no-text": showText = false
        default: file = argument
        }
    }
    Task { [file, seconds, showText] in
        let languages = await SpeechRecognizer.languages()
        guard let language = languages.first(where: { $0.id == "en-US" }) else { print("en-US unavailable"); exit(1) }
        let fileSource = file.map { FileAudioSource(url: URL(fileURLWithPath: $0)) }
        let source: AudioSource = fileSource ?? ProcessTapSource(target: .systemWide)
        let speakers = SpeakerTracker()
        do {
            try await speakers.prepare { _ in }
            print("voice model ready")
        } catch { print("no voice model: \(error)") }
        let pipeline = TranscriptionPipeline(source: source, recognizer: SpeechRecognizer(language: language),
                                             speakers: speakers)
        pipeline.onSound = { print("sound arrived") }
        fileSource?.onEnd = { Task { await pipeline.stop() } }
        if file == nil {
            Task {
                try? await Task.sleep(for: .seconds(seconds))
                await pipeline.stop()
            }
        }
        do {
            try await pipeline.run { event in
                if case let .final(text, speaker, _) = event {
                    let voice = speaker.map { "voice \($0 + 1)" } ?? "unknown"
                    print("\(voice): \(showText ? text : "\(text.split(separator: " ").count) words")")
                }
                if case .listening = event { print("listening") }
                fflush(stdout)
            }
        } catch {
            print("error: \(error)")
            exit(1)
        }
        exit(0)
    }
    dispatchMain()
}
