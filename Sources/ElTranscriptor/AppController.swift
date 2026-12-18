import AppKit
import TranscriptorCore

/// Connects the window and the menus to the two transcripts: the Mac's audio, which can be translated, and
/// the microphone.
@MainActor
final class AppController: NSObject, NSApplicationDelegate, NSMenuDelegate {
    /// Offered at the top of the menus; every other language is under "More Languages".
    private let favoriteLanguages = ["en-US", "es-MX"]
    private let favoriteTargets = ["en", "es"]

    private var window: TranscriptWindow!
    private var statusItem: NSStatusItem!
    private var languages: [SpeechRecognizer.Language] = []
    private var targets: [TranslationLanguage] = []

    private var transcript = Transcript()
    private lazy var runner = PipelineRunner(onEvent: { [weak self] in self?.handle($0) }, onFailure: { [weak self] error in
        guard let self else { return }
        window.original.notices.show(.problem, listening ? "Transcription stopped" : "Could not start", detail: error.localizedDescription)
        listening = false
    })
    private var paused = false
    private var outputMonitor: AudioOutputMonitor?
    private var restartDebounce: Task<Void, Never>?

    /// Kept between restarts so people keep their numbers.
    private var speakers: SpeakerTracker?

    private let microphone = MicrophoneSession()
    private lazy var autoSave = AutoSave(conversation: { [unowned self] in (transcript, microphone.transcript) })

    private lazy var translation = LiveTranslation(currentLiveText: { [weak self] in self?.transcript.liveText ?? "" },
                                                   onLine: { [weak self] in
        self?.transcript.setTranslation($0, for: $1)
        self?.render()
    }, onLive: { [weak self] in self?.render() })
    /// A language was just picked: say so if that leaves nothing to translate.
    private var languageJustPicked = false

    /// When capture started, and whether anything but silence has arrived since.
    private var listeningSince = Date()
    private var heardSound = false
    private var listening = false
    private var activity: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        window = TranscriptWindow(onClear: { [weak self] in self?.clear() },
                                  onClearMicrophone: { [weak self] in self?.clearMicrophone() },
                                  onToggleMicrophone: { [weak self] in self?.toggleMicrophone() },
                                  onToggleAutoSave: { [weak self] in self?.toggleAutoSave() },
                                  conversation: { [weak self] in self?.conversation ?? "" })
        microphone.onChange = { [weak self] in self?.renderMicrophone() }
        microphone.onStatus = { [weak self] in self?.show($0) }
        microphone.isEcho = { [weak self] text in self.map { Conversation.isEcho(text, of: $0.transcript) } ?? false }
        autoSave.onResult = { [weak self] in self?.showSaved($0) }
        autoSave.isOn = Settings.autoSave
        window.setAutoSave(Settings.autoSave)
        window.microphone.fillLanguageMenu = { [weak self] in self?.addMicrophoneLanguages(to: $0) }
        window.original.fillLanguageMenu = { [weak self] in self?.addSpokenLanguages(to: $0) }
        window.translation.fillLanguageMenu = { [weak self] in self?.addTargets(to: $0) }
        NSApp.mainMenu = .mainMenu(showWindow: { [weak self] in self?.window.show() })
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "captions.bubble", accessibilityDescription: "El Transcriptor")
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        // Keep App Nap from stalling the transcript while another app is in front.
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                                         reason: "Live transcription")
        outputMonitor = AudioOutputMonitor { [weak self] in
            Task { @MainActor in self?.restartSoon() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            // Capture may not survive sleep.
            MainActor.assumeIsolated { self?.restartSoon() }
        }
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkForSilence() }
        }
        window.show()
        render()
        Task {
            languages = await SpeechRecognizer.languages()
            targets = await AppleTranslator.targetLanguages()
            restart()
            restartMicrophone()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        transcript.flush()
        microphone.flush()
        autoSave.finish()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        window.show()
        return true
    }

    // MARK: Capture

    private func restartSoon() {
        restartDebounce?.cancel()
        restartDebounce = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            restart()
            // It listens to the Mac's sound too, to leave it out.
            if Settings.microphone { restartMicrophone() }
        }
    }

    /// Stop whatever is running and, unless paused, start again with the current settings.
    private func restart() {
        listening = false
        window.notices.hide(.state)
        for kind in [Notices.Kind.problem, .silence, .state] { window.original.notices.hide(kind) }
        runner.restart(stopped: { [self] in
            if let line = transcript.flush() { translation.translate(line) }
            translation.clearLive()
            render()
        }, make: { [self] in await makePipeline() })
    }

    private func makePipeline() async -> TranscriptionPipeline? {
        guard !paused else {
            window.notices.show(.state, "Paused", detail: "Resume from the menu-bar icon.")
            return nil
        }
        guard let language = languages.first(where: { $0.id == Settings.language }) else {
            window.original.notices.show(.problem, "Language not available",
                                         detail: "\(Settings.language) can't be used. Pick another one from the menu-bar icon.")
            return nil
        }
        await prepareTranslation(from: TranslationLanguage(speechLocale: language.id))

        let target: ProcessTapSource.Target = Settings.sourceApp.map { .app(bundleID: $0) } ?? .systemWide
        let pipeline = TranscriptionPipeline(source: ProcessTapSource(target: target),
                                             recognizer: SpeechRecognizer(language: language),
                                             speakers: speakerTracker())
        pipeline.onSound = { [weak self] in DispatchQueue.main.async { self?.heardSound = true } }
        return pipeline
    }

    /// The speaker tracker, if wanted. Its model loads in the background: text waits for nothing.
    private func speakerTracker() -> SpeakerTracker? {
        guard Settings.speakers else { return nil }
        if let speakers { return speakers }
        let tracker = SpeakerTracker()
        speakers = tracker
        Task {
            do {
                try await tracker.prepare { progress in
                    DispatchQueue.main.async { [self] in
                        guard speakers === tracker, progress < 1 else { return }
                        window.original.notices.show(.voices, "Downloading the voice model… \(Int(progress * 100))%",
                                                     detail: "Needed once, to tell people apart.")
                    }
                }
                if speakers === tracker { window.original.notices.hide(.voices) }
            } catch {
                guard speakers === tracker else { return }
                // Try again at the next start.
                speakers = nil
                window.original.notices.show(.voices, "Can't tell people apart right now", detail: error.localizedDescription, for: 10)
            }
        }
        return tracker
    }

    private func handle(_ event: TranscriptionPipeline.Event) {
        switch event {
        case let .downloading(progress):
            window.original.notices.show(.state, "Downloading the speech model… \(Int(progress * 100))%")
        case .listening:
            listening = true
            listeningSince = Date()
            heardSound = false
            window.original.notices.hide(.state)
        case let .partial(text):
            transcript.setLive(text)
            translation.translateLive()
            render()
        case let .final(text, speaker, date):
            for line in transcript.commit(text, speaker: speaker, at: date) { translation.translate(line) }
            translation.clearLive()
            render()
        }
    }

    private func checkForSilence() {
        guard listening else { return }
        // Silence between sentences is normal; only never having heard anything is a problem.
        if !heardSound, Date().timeIntervalSince(listeningSince) > 8 {
            window.original.notices.show(.silence, "Only silence so far",
                                         detail: "If something is playing, allow El Transcriptor under Screen & System Audio Recording.",
                                         settings: .systemAudio)
        } else {
            window.original.notices.hide(.silence)
        }
    }

    // MARK: Translation

    private func prepareTranslation(from source: TranslationLanguage) async {
        let explain = languageJustPicked
        languageJustPicked = false
        window.notices.hide(.translation)
        var pair: (source: TranslationLanguage, target: TranslationLanguage)?
        if let target = Settings.target.map(TranslationLanguage.init(id:)) {
            // Same language on both sides means plain transcription: one box.
            if source == target {
                if explain {
                    window.notices.show(.translation, "Nothing to translate",
                                        detail: "Spoken Language and Translate To are both \(target.displayName). Set Spoken Language to what people are speaking.",
                                        for: 15)
                }
            } else if await TranslationModelInstaller.ensureInstalled(source: source, target: target) {
                pair = (source, target)
            } else if explain {
                window.notices.show(.translation, "Translation is not on",
                                    detail: "\(source.displayName) to \(target.displayName) is not available or not downloaded yet.",
                                    for: 15)
            }
        }
        if translation.use(pair) {
            transcript.removeTranslations()
            transcript.lines.forEach(translation.translate)
        }
        window.setTwoBoxes(translation.isOn)
        render()
    }

    // MARK: Microphone

    private func restartMicrophone() {
        window.setMicrophoneBox(Settings.microphone)
        window.notices.hide(.microphone)
        for kind in [Notices.Kind.problem, .state] { window.microphone.notices.hide(kind) }
        renderMicrophone()
        let on = Settings.microphone && !paused
        let language = languages.first { $0.id == Settings.microphoneLanguage }
        microphone.restart(on ? language : nil)
        if on, language == nil { show(.failed("\(Settings.microphoneLanguage) can't be used. Pick another language.")) }
    }

    private func show(_ status: MicrophoneSession.Status) {
        switch status {
        case let .downloading(progress):
            window.microphone.notices.show(.state, "Downloading the speech model… \(Int(progress * 100))%")
        case .listening:
            window.microphone.notices.hide(.state)
        case .denied:
            Settings.microphone = false
            restartMicrophone()
            // Its box is gone, so this goes to the top.
            window.notices.show(.microphone, "The microphone is not allowed",
                                detail: "Turn on El Transcriptor under Microphone, then click Add Mic again.", settings: .microphone)
        case let .failed(reason):
            window.microphone.notices.show(.problem, "Could not use the microphone", detail: reason)
        }
    }

    private func renderMicrophone() {
        autoSave.changed()
        window.microphone.show(title: "\(Conversation.microphoneName): \(languageName(Settings.microphoneLanguage))",
                               finished: microphone.transcript.paragraphs(.original), live: microphone.transcript.liveText)
    }

    private func toggleMicrophone() {
        Settings.microphone.toggle()
        restartMicrophone()
    }

    /// What everyone said, as text.
    private var conversation: String { Conversation.text(audio: transcript, microphone: microphone.transcript) }

    // MARK: Display

    private func render() {
        autoSave.changed()
        let live = transcript.liveText
        window.original.show(title: "Audio: \(languageName(Settings.language))",
                             finished: transcript.paragraphs(.original), live: live)
        if translation.isOn, let target = Settings.target {
            window.translation.show(title: languageName(target),
                                    finished: transcript.paragraphs(.translation),
                                    live: live.isEmpty ? "" : translation.liveText)
        }
    }

    private func languageName(_ id: String) -> String { LanguageChoice(id: id).name }

    // MARK: Menus

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.add("Show Window") { [self] in window.show() }
        menu.add(paused ? "Resume" : "Pause") { [self] in togglePause() }
        menu.addItem(.separator())

        addSpokenLanguages(to: menu.addSubmenu("Spoken Language"))
        addTargets(to: menu.addSubmenu("Translate To"))
        let listen = menu.addSubmenu("Listen To")
        listen.add("All Mac Audio", on: Settings.sourceApp == nil) { [self] in pickApp(nil) }
        listen.addItem(.separator())
        for app in AudioProcessCatalog.apps() {
            listen.add(app.name, on: app.bundleID == Settings.sourceApp) { [self] in pickApp(app.bundleID) }
        }
        menu.add("Microphone", on: Settings.microphone) { [self] in toggleMicrophone() }
        menu.add("Identify Speakers", on: Settings.speakers) { [self] in toggleSpeakers() }
        menu.add("Auto-Save", on: Settings.autoSave) { [self] in toggleAutoSave() }

        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit El Transcriptor", action: #selector(NSApplication.terminate), keyEquivalent: "q")
    }

    private func addSpokenLanguages(to menu: NSMenu) {
        menu.addLanguages(languages.map { LanguageChoice(id: $0.id) }, favorites: favoriteLanguages, current: Settings.language) { [self] id in
            Settings.language = id
            languageJustPicked = true
            restart()
            // It follows this language until it gets its own.
            if Settings.microphone { restartMicrophone() }
        }
    }

    private func addMicrophoneLanguages(to menu: NSMenu) {
        menu.addLanguages(languages.map { LanguageChoice(id: $0.id) }, favorites: favoriteLanguages, current: Settings.microphoneLanguage) { [self] id in
            Settings.microphoneLanguage = id
            restartMicrophone()
        }
    }

    private func addTargets(to menu: NSMenu) {
        menu.add("Off", on: Settings.target == nil) { [self] in pickTarget(nil) }
        menu.addLanguages(targets.map { LanguageChoice(id: $0.id) }, favorites: favoriteTargets, current: Settings.target) { [self] in
            pickTarget($0)
        }
    }

    // MARK: Actions

    private func togglePause() {
        paused.toggle()
        restart()
        restartMicrophone()
    }

    private func clear() {
        transcript.flush()
        autoSave.startNewFile()
        transcript.clear()
        speakers?.reset()
        translation.clearLive()
        render()
    }

    private func clearMicrophone() {
        microphone.flush()
        autoSave.startNewFile()
        microphone.clear()
    }

    private func toggleAutoSave() {
        Settings.autoSave.toggle()
        autoSave.isOn = Settings.autoSave
        window.setAutoSave(Settings.autoSave)
        window.notices.hide(.notSaved)
        if Settings.autoSave {
            window.notices.show(.autoSave, "Auto-Save is on", detail: "Conversations are saved in the folder El Transcriptor on your Desktop.", for: 5)
        } else {
            window.notices.show(.autoSave, "Auto-Save is off", for: 2)
        }
    }

    private func showSaved(_ error: Error?) {
        if let error {
            window.notices.hide(.autoSave)
            window.notices.show(.notSaved, "Can't save the conversation", detail: error.localizedDescription, settings: .files)
        } else {
            window.notices.hide(.notSaved)
        }
    }

    private func toggleSpeakers() {
        Settings.speakers.toggle()
        if !Settings.speakers {
            speakers = nil
            window.original.notices.hide(.voices)
        }
        restart()
    }

    private func pickTarget(_ id: String?) {
        Settings.target = id
        languageJustPicked = true
        restart()
    }

    private func pickApp(_ bundleID: String?) {
        Settings.sourceApp = bundleID
        restart()
    }
}
