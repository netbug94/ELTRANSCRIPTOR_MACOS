import Foundation
import TranscriptorCore

/// `ElTranscriptor --check [FILE]`: transcribe for a few seconds and report whether any sound
/// arrived. Without FILE it listens to the Mac's audio.
func runCheck(file: String?) -> Never {
    Task {
        let languages = await SpeechRecognizer.languages()
        guard let language = languages.first(where: { $0.id == "en-US" }) else { print("en-US unavailable"); exit(1) }
        let source: AudioSource
        let fileSource = file.map { FileAudioSource(url: URL(fileURLWithPath: $0)) }
        source = fileSource ?? ProcessTapSource(target: .systemWide)
        let pipeline = TranscriptionPipeline(source: source, recognizer: SpeechRecognizer(language: language))
        let peak = Peak()
        pipeline.onLevel = { peak.note($0) }
        fileSource?.onEnd = { Task { await pipeline.stop() } }
        if file == nil {
            Task {
                try? await Task.sleep(for: .seconds(12))
                await pipeline.stop()
            }
        }
        do {
            try await pipeline.run { event in
                if case let .final(text) = event { print("text: \(text)") }
                if case .listening = event { print("listening") }
                fflush(stdout)
            }
        } catch {
            print("error: \(error)")
            exit(1)
        }
        print("loudest sample: \(peak.value) (0 means only silence arrived)")
        exit(0)
    }
    dispatchMain()
}

private final class Peak: @unchecked Sendable {
    private let lock = NSLock()
    private var loudest: Float = 0
    func note(_ v: Float) { lock.withLock { loudest = max(loudest, v) } }
    var value: Float { lock.withLock { loudest } }
}
