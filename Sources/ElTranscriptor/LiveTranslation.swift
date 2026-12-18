import TranscriptorCore

/// Translates the finished sentences, and the unfinished one again and again while it grows.
@MainActor
final class LiveTranslation {
    /// The translation of the unfinished sentence.
    private(set) var liveText = ""
    private var translator: AppleTranslator?
    private var busy = false

    private let currentLiveText: () -> String
    private let onLine: (_ translation: String, _ id: Int) -> Void
    private let onLive: () -> Void

    /// `currentLiveText` gives the unfinished sentence; the other two are told about new translations.
    init(currentLiveText: @escaping () -> String, onLine: @escaping (_ translation: String, _ id: Int) -> Void,
         onLive: @escaping () -> Void) {
        self.currentLiveText = currentLiveText
        self.onLine = onLine
        self.onLive = onLive
    }

    var isOn: Bool { translator != nil }

    /// Switches languages; nil turns translation off. False if nothing changed.
    func use(_ languages: (source: TranslationLanguage, target: TranslationLanguage)?) -> Bool {
        guard languages?.source != translator?.source || languages?.target != translator?.target else { return false }
        translator = languages.map { AppleTranslator(source: $0.source, target: $0.target) }
        return true
    }

    func translate(_ line: Transcript.Line) {
        guard let translator else { return }
        Task {
            guard let result = try? await translator.translate(line.text), translator === self.translator else { return }
            onLine(result, line.id)
        }
    }

    /// One request at a time, latest text wins.
    func translateLive() {
        let text = currentLiveText()
        guard let translator, !busy, !text.isEmpty else { return }
        busy = true
        Task {
            let result = try? await translator.translate(text)
            busy = false
            guard translator === self.translator, !currentLiveText().isEmpty else { return }
            if let result { liveText = result }
            onLive()
            if currentLiveText() != text { translateLive() }
        }
    }

    func clearLive() { liveText = "" }
}
