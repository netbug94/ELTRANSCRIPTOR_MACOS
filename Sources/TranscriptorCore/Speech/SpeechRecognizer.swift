import AVFAudio
import CoreMedia
import Foundation
import Speech

/// One recognizer update. Times are seconds since the first sample fed.
public struct ASRResult: Sendable, Equatable {
    public var text: String
    /// Final results never change again; the others are a fast guess that will be replaced.
    public var isFinal: Bool
    public var audioStart: Double
    public var audioEnd: Double
    public var words: [TimedWord]

    public init(text: String, isFinal: Bool, audioStart: Double, audioEnd: Double, words: [TimedWord] = []) {
        self.text = text
        self.isFinal = isFinal
        self.audioStart = audioStart
        self.audioEnd = audioEnd
        self.words = words
    }
}

public struct RecognizerError: Error, LocalizedError {
    let message: String
    public var errorDescription: String? { message }
}

/// Apple's on-device recognizers: SpeechTranscriber, falling back to DictationTranscriber for
/// the languages it does not cover.
public final class SpeechRecognizer: @unchecked Sendable {
    public struct Language: Sendable, Hashable {
        public let locale: Locale
        let isDictation: Bool
        public var id: String { locale.identifier(.bcp47) }
        public var displayName: String { Locale.current.localizedString(forIdentifier: locale.identifier) ?? id }
    }

    public static func languages() async -> [Language] {
        var seen = Set<String>()
        var out: [Language] = []
        for locale in await SpeechTranscriber.supportedLocales where seen.insert(locale.identifier(.bcp47)).inserted {
            out.append(Language(locale: locale, isDictation: false))
        }
        for locale in await DictationTranscriber.supportedLocales where seen.insert(locale.identifier(.bcp47)).inserted {
            out.append(Language(locale: locale, isDictation: true))
        }
        return out.sorted { $0.displayName < $1.displayName }
    }

    private let language: Language
    private var analyzer: SpeechAnalyzer?
    private var speech: SpeechTranscriber?
    private var dictation: DictationTranscriber?
    private var input: AsyncStream<AnalyzerInput>.Continuation?
    private var resultsTask: Task<Void, Never>?

    public init(language: Language) {
        self.language = language
    }

    /// Downloads the model if needed and returns the audio format to feed.
    func prepare(downloading: @escaping @Sendable (Double) -> Void) async throws -> AVAudioFormat {
        let module: any SpeechModule
        if language.isDictation {
            let t = DictationTranscriber(locale: language.locale, contentHints: [], transcriptionOptions: [.punctuation],
                                         reportingOptions: [.volatileResults, .frequentFinalization],
                                         attributeOptions: [.audioTimeRange])
            dictation = t
            module = t
        } else {
            let t = SpeechTranscriber(locale: language.locale, transcriptionOptions: [],
                                      reportingOptions: [.volatileResults, .fastResults], attributeOptions: [.audioTimeRange])
            speech = t
            module = t
        }

        let status = await AssetInventory.status(forModules: [module])
        if status == .unsupported { throw RecognizerError(message: "No speech model supports \(language.id).") }
        if status != .installed, let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
            let observation = request.progress.observe(\.fractionCompleted) { p, _ in downloading(p.fractionCompleted) }
            defer { observation.invalidate() }
            try await request.downloadAndInstall()
        }

        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]) else {
            throw RecognizerError(message: "The recognizer did not report an audio format.")
        }
        let analyzer = SpeechAnalyzer(modules: [module],
                                      options: .init(priority: .userInitiated, modelRetention: .processLifetime))
        try await analyzer.prepareToAnalyze(in: format)
        self.analyzer = analyzer
        return format
    }

    func start() async throws -> AsyncThrowingStream<ASRResult, Error> {
        guard let analyzer else { throw RecognizerError(message: "Recognizer not prepared.") }
        let (audio, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        input = continuation
        let (results, output) = AsyncThrowingStream<ASRResult, Error>.makeStream()
        if let speech {
            resultsTask = Task {
                do {
                    for try await r in speech.results { output.yield(Self.convert(r.text, r.range, r.isFinal)) }
                    output.finish()
                } catch { output.finish(throwing: error) }
            }
        } else if let dictation {
            resultsTask = Task {
                do {
                    for try await r in dictation.results { output.yield(Self.convert(r.text, r.range, r.isFinal)) }
                    output.finish()
                } catch { output.finish(throwing: error) }
            }
        }
        try await analyzer.start(inputSequence: audio)
        return results
    }

    func feed(_ buffer: AVAudioPCMBuffer) {
        input?.yield(AnalyzerInput(buffer: buffer))
    }

    func finish() async {
        input?.finish()
        input = nil
        try? await analyzer?.finalizeAndFinishThroughEndOfInput()
        await resultsTask?.value
        resultsTask = nil
    }

    private static func convert(_ text: AttributedString, _ range: CMTimeRange, _ isFinal: Bool) -> ASRResult {
        var words: [TimedWord] = []
        if isFinal {
            for run in text.runs {
                let piece = String(text[run.range].characters)
                if let time = run.audioTimeRange {
                    words.append(TimedWord(text: piece, start: time.start.seconds, end: time.end.seconds))
                } else if words.isEmpty {
                    words.append(TimedWord(text: piece, start: range.start.seconds, end: range.start.seconds))
                } else {
                    words[words.count - 1].text += piece
                }
            }
        }
        return ASRResult(text: String(text.characters), isFinal: isFinal,
                         audioStart: range.start.seconds, audioEnd: range.end.seconds, words: words)
    }
}
