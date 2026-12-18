import AppKit
import TranscriptorCore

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
    private var pipeline: TranscriptionPipeline?
    private var runTask: Task<Void, Never>?
    private var generation = 0
    private var paused = false
    private var outputMonitor: AudioOutputMonitor?
    private var restartDebounce: Task<Void, Never>?

    /// Kept between restarts so people keep their numbers.
    private var speakers: SpeakerTracker?

    private let microphone = MicrophoneSession()

    private var translator: AppleTranslator?
    private var liveTranslation = ""
    private var translatingLive = false
    /// A language was just picked: say so if that leaves nothing to translate.
    private var languageJustPicked = false

    /// When capture started, and whether anything but silence has arrived since.
    private var listeningSince = Date()
    private var heardSound = false
    private var listening = false
    private var activity: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        window = TranscriptWindow(onClear: { [weak self] in self?.clear() },
                                  onClearMicrophone: { [microphone] in microphone.clear() },
                                  onToggleMicrophone: { [weak self] in self?.toggleMicrophone() },
                                  onCopyConversation: { [weak self] in self?.copyConversation() })
        microphone.onChange = { [weak self] in self?.renderMicrophone() }
        microphone.onStatus = { [weak self] in self?.show($0) }
        microphone.isEcho = { [weak self] text in self.map { Conversation.isEcho(text, of: $0.transcript) } ?? false }
        window.microphone.fillLanguageMenu = { [weak self] in
            self?.addSpokenLanguages(to: $0, current: Settings.microphoneLanguage, action: #selector(AppController.pickMicrophoneLanguage))
        }
        window.original.fillLanguageMenu = { [weak self] in
            self?.addSpokenLanguages(to: $0, current: Settings.language, action: #selector(AppController.pickLanguage))
        }
        window.translation.fillLanguageMenu = { [weak self] in self?.addTargets(to: $0) }
        NSApp.mainMenu = makeMainMenu()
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
        generation += 1
        let current = generation
        let oldPipeline = pipeline
        let oldTask = runTask
        pipeline = nil
        listening = false
        for kind in [Notices.Kind.problem, .silence, .state] { window.notices.hide(kind) }
        runTask = Task {
            await oldPipeline?.stop()
            await oldTask?.value
            if let line = transcript.flush() { translate(line) }
            liveTranslation = ""
            render()
            guard current == generation else { return }
            if paused {
                window.notices.show(.state, "Paused", detail: "Resume from the menu-bar icon.")
            } else {
                await run(current)
            }
        }
    }

    private func run(_ current: Int) async {
        guard let language = languages.first(where: { $0.id == Settings.language }) else {
            window.notices.show(.problem, "Language not available",
                                detail: "\(Settings.language) can't be used. Pick another one from the menu-bar icon.")
            return
        }
        await prepareTranslator(for: language)
        guard current == generation else { return }

        let target: ProcessTapSource.Target = Settings.sourceApp.map { .app(bundleID: $0) } ?? .systemWide
        let pipeline = TranscriptionPipeline(source: ProcessTapSource(target: target),
                                             recognizer: SpeechRecognizer(language: language),
                                             speakers: speakerTracker())
        pipeline.onLevel = { [weak self] peak in
            guard peak > 0 else { return }
            DispatchQueue.main.async { self?.heardSound = true }
        }
        self.pipeline = pipeline
        do {
            try await pipeline.run { [weak self] event in
                DispatchQueue.main.async { self?.handle(event, generation: current) }
            }
        } catch {
            if current == generation {
                listening = false
                window.notices.show(.problem, "Could not start", detail: error.localizedDescription)
            }
        }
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
                    DispatchQueue.main.async { [weak self] in
                        guard self?.speakers === tracker, progress < 1 else { return }
                        self?.window.notices.show(.voices, "Downloading the voice model… \(Int(progress * 100))%",
                                                  detail: "Needed once, to tell people apart.")
                    }
                }
                if speakers === tracker { window.notices.hide(.voices) }
            } catch {
                guard speakers === tracker else { return }
                // Try again at the next start.
                speakers = nil
                window.notices.show(.voices, "Can't tell people apart right now", detail: error.localizedDescription, for: 10)
            }
        }
        return tracker
    }

    private func handle(_ event: TranscriptionPipeline.Event, generation current: Int) {
        // The last words of a pipeline that is stopping still count; `restart` waits for them.
        switch event {
        case .partial, .final: break
        default: guard current == generation else { return }
        }
        switch event {
        case let .downloading(progress):
            window.notices.show(.state, "Downloading the speech model… \(Int(progress * 100))%")
        case .listening:
            listening = true
            listeningSince = Date()
            heardSound = false
            window.notices.hide(.state)
        case let .partial(text):
            transcript.setLive(text)
            translateLive()
            render()
        case let .final(text, speaker, date):
            for line in transcript.commit(text, speaker: speaker, at: date) { translate(line) }
            liveTranslation = ""
            render()
        }
    }

    private func checkForSilence() {
        guard listening else { return }
        // Silence between sentences is normal; only never having heard anything is a problem.
        if !heardSound, Date().timeIntervalSince(listeningSince) > 8 {
            window.notices.show(.silence, "Only silence so far",
                                detail: "If something is playing, allow El Transcriptor under Screen & System Audio Recording.",
                                settings: .systemAudio)
        } else {
            window.notices.hide(.silence)
        }
    }

    // MARK: Translation

    private func prepareTranslator(for language: SpeechRecognizer.Language) async {
        let source = TranslationLanguage(speechLocale: language.id)
        var wanted: AppleTranslator?
        let explain = languageJustPicked
        languageJustPicked = false
        window.notices.hide(.translation)
        // Same language on both sides means plain transcription: one box.
        if let id = Settings.target {
            let target = TranslationLanguage(id: id)
            if source.isSameLanguage(as: target) {
                if explain {
                    window.notices.show(.translation, "Nothing to translate",
                                        detail: "Spoken Language and Translate To are both \(target.displayName). Set Spoken Language to what people are speaking.",
                                        for: 15)
                }
            } else if await TranslationModelInstaller.ensureInstalled(source: source, target: target) {
                wanted = AppleTranslator(source: source, target: target)
            } else if explain {
                window.notices.show(.translation, "Translation is not on",
                                    detail: "\(source.displayName) to \(target.displayName) is not available or not downloaded yet.",
                                    for: 15)
            }
        }
        if wanted?.name != translator?.name {
            transcript.removeTranslations()
            translator = wanted
            transcript.lines.forEach { translate($0) }
        }
        window.setTwoBoxes(translator != nil)
        render()
    }

    private func translate(_ line: Transcript.Line) {
        guard let translator else { return }
        Task {
            guard let result = try? await translator.translate(line.text), translator === self.translator else { return }
            transcript.setTranslation(result, for: line.id)
            render()
        }
    }

    /// Translate the unfinished sentence: one request at a time, latest text wins.
    private func translateLive() {
        let text = transcript.liveText
        guard let translator, !translatingLive, !text.isEmpty else { return }
        translatingLive = true
        Task {
            let result = try? await translator.translate(text)
            translatingLive = false
            guard translator === self.translator, !transcript.liveText.isEmpty else { return }
            if let result { liveTranslation = result }
            render()
            if transcript.liveText != text { translateLive() }
        }
    }

    // MARK: Microphone

    private func restartMicrophone() {
        window.setMicrophoneBox(Settings.microphone)
        window.notices.hide(.microphone)
        renderMicrophone()
        let on = Settings.microphone && !paused
        let language = languages.first { $0.id == Settings.microphoneLanguage }
        microphone.restart(on ? language : nil)
        if on, language == nil { show(.failed("\(Settings.microphoneLanguage) can't be used. Pick another language.")) }
    }

    private func show(_ status: MicrophoneSession.Status) {
        switch status {
        case let .downloading(progress):
            window.notices.show(.microphone, "Downloading the speech model… \(Int(progress * 100))%")
        case .listening:
            window.notices.hide(.microphone)
        case .denied:
            Settings.microphone = false
            restartMicrophone()
            window.notices.show(.microphone, "The microphone is not allowed",
                                detail: "Turn on El Transcriptor under Microphone, then click Add Mic again.", settings: .microphone)
        case let .failed(reason):
            window.notices.show(.microphone, "Could not use the microphone", detail: reason)
        }
    }

    private func renderMicrophone() {
        window.microphone.show(title: "\(Conversation.microphoneName): \(name(of: Settings.microphoneLanguage))",
                               finished: microphone.transcript.paragraphs(.original), live: microphone.transcript.liveText)
    }

    @objc private func toggleMicrophone() {
        Settings.microphone.toggle()
        restartMicrophone()
    }

    @objc private func pickMicrophoneLanguage(_ item: NSMenuItem) {
        guard let id = item.representedObject as? String else { return }
        Settings.microphoneLanguage = id
        restartMicrophone()
    }

    private func copyConversation() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(Conversation.text(audio: transcript, microphone: microphone.transcript), forType: .string)
    }

    // MARK: Display

    private func render() {
        let live = transcript.liveText
        window.original.show(title: "Audio: \(name(of: Settings.language))",
                             finished: transcript.paragraphs(.original), live: live)
        if translator != nil, let target = Settings.target {
            window.translation.show(title: name(of: target),
                                    finished: transcript.paragraphs(.translation),
                                    live: live.isEmpty ? "" : liveTranslation)
        }
    }

    private func name(of identifier: String) -> String {
        Locale.current.localizedString(forIdentifier: identifier) ?? identifier
    }

    // MARK: Menus

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        add(to: menu, "Show Window", #selector(showWindow))
        add(to: menu, paused ? "Resume" : "Pause", #selector(togglePause))
        menu.addItem(.separator())

        addSpokenLanguages(to: submenu(of: menu, "Spoken Language"), current: Settings.language, action: #selector(pickLanguage))
        addTargets(to: submenu(of: menu, "Translate To"))

        let listen = submenu(of: menu, "Listen To")
        add(to: listen, "All Mac Audio", #selector(pickApp), nil, on: Settings.sourceApp == nil)
        listen.addItem(.separator())
        for app in AudioProcessCatalog.apps() {
            add(to: listen, app.name, #selector(pickApp), app.bundleID, on: app.bundleID == Settings.sourceApp)
        }

        add(to: menu, "Microphone", #selector(toggleMicrophone), on: Settings.microphone)
        add(to: menu, "Identify Speakers", #selector(toggleSpeakers), on: Settings.speakers)

        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit El Transcriptor", action: #selector(NSApplication.terminate), keyEquivalent: "q")
    }

    private func addSpokenLanguages(to spoken: NSMenu, current: String, action: Selector) {
        for id in favoriteLanguages { add(to: spoken, name(of: id), action, id, on: id == current) }
        spoken.addItem(.separator())
        let moreSpoken = submenu(of: spoken, "More Languages")
        for l in languages where !favoriteLanguages.contains(l.id) {
            add(to: moreSpoken, l.displayName, action, l.id, on: l.id == current)
        }
    }

    private func addTargets(to translate: NSMenu) {
        add(to: translate, "Off", #selector(pickTarget), nil, on: Settings.target == nil)
        for id in favoriteTargets { add(to: translate, name(of: id), #selector(pickTarget), id, on: id == Settings.target) }
        translate.addItem(.separator())
        let moreTargets = submenu(of: translate, "More Languages")
        for t in targets where !favoriteTargets.contains(t.id) {
            add(to: moreTargets, t.displayName, #selector(pickTarget), t.id, on: t.id == Settings.target)
        }
    }

    private func submenu(of menu: NSMenu, _ title: String) -> NSMenu {
        let item = menu.addItem(withTitle: title, action: nil, keyEquivalent: "")
        let sub = NSMenu(title: title)
        item.submenu = sub
        return sub
    }

    private func add(to menu: NSMenu, _ title: String, _ action: Selector, _ value: String? = nil, on: Bool = false) {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
        item.target = self
        item.representedObject = value
        item.state = on ? .on : .off
    }

    /// The menu bar of the app itself, so ⌘C, ⌘A, ⌘M, ⌘W and ⌘Q work.
    private func makeMainMenu() -> NSMenu {
        let main = NSMenu()
        let app = submenu(of: main, "El Transcriptor")
        app.addItem(withTitle: "Hide El Transcriptor", action: #selector(NSApplication.hide), keyEquivalent: "h")
        app.addItem(withTitle: "Quit El Transcriptor", action: #selector(NSApplication.terminate), keyEquivalent: "q")
        let edit = submenu(of: main, "Edit")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let windows = submenu(of: main, "Window")
        windows.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize), keyEquivalent: "m")
        windows.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom), keyEquivalent: "")
        windows.addItem(withTitle: "Close", action: #selector(NSWindow.performClose), keyEquivalent: "w")
        add(to: windows, "Show Window", #selector(showWindow))
        return main
    }

    // MARK: Actions

    @objc private func showWindow() { window.show() }

    @objc private func togglePause() {
        paused.toggle()
        restart()
        restartMicrophone()
    }

    private func clear() {
        transcript.clear()
        speakers?.reset()
        liveTranslation = ""
        render()
    }

    @objc private func pickLanguage(_ item: NSMenuItem) {
        guard let id = item.representedObject as? String else { return }
        Settings.language = id
        languageJustPicked = true
        restart()
        // It follows this language until it gets its own.
        if Settings.microphone { restartMicrophone() }
    }

    @objc private func toggleSpeakers() {
        Settings.speakers.toggle()
        if !Settings.speakers {
            speakers = nil
            window.notices.hide(.voices)
        }
        restart()
    }

    @objc private func pickTarget(_ item: NSMenuItem) {
        Settings.target = item.representedObject as? String
        languageJustPicked = true
        restart()
    }

    @objc private func pickApp(_ item: NSMenuItem) {
        Settings.sourceApp = item.representedObject as? String
        restart()
    }
}
