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

    private var translator: AppleTranslator?
    private var liveTranslation = ""
    private var translatingLive = false

    /// When capture started, and whether anything but silence has arrived since.
    private var listeningSince = Date()
    private var heardSound = false
    private var listening = false
    private var activity: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        window = TranscriptWindow { [weak self] in self?.clear() }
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
            if !Task.isCancelled { restart() }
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
                                             recognizer: SpeechRecognizer(language: language))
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

    private func handle(_ event: TranscriptionPipeline.Event, generation current: Int) {
        guard current == generation else { return }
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
        case let .final(text):
            for line in transcript.commit(text) { translate(line) }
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
                                offerSettings: true)
        } else {
            window.notices.hide(.silence)
        }
    }

    // MARK: Translation

    private func prepareTranslator(for language: SpeechRecognizer.Language) async {
        let source = TranslationLanguage(speechLocale: language.id)
        var wanted: AppleTranslator?
        // Same language on both sides means plain transcription: one box.
        if let id = Settings.target, !source.isSameLanguage(as: TranslationLanguage(id: id)) {
            let target = TranslationLanguage(id: id)
            if await TranslationModelInstaller.ensureInstalled(source: source, target: target) {
                wanted = AppleTranslator(source: source, target: target)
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

    // MARK: Display

    private func render() {
        let lines = transcript.lines
        let live = transcript.liveText
        window.original.show(title: name(of: Settings.language),
                             finished: lines.map(\.text).joined(separator: "\n"), live: live)
        if translator != nil, let target = Settings.target {
            window.translation.show(title: name(of: target),
                                    finished: lines.compactMap(\.translation).joined(separator: "\n"),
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

        let spoken = submenu(of: menu, "Spoken Language")
        for id in favoriteLanguages { add(to: spoken, name(of: id), #selector(pickLanguage), id, on: id == Settings.language) }
        spoken.addItem(.separator())
        let moreSpoken = submenu(of: spoken, "More Languages")
        for l in languages where !favoriteLanguages.contains(l.id) {
            add(to: moreSpoken, l.displayName, #selector(pickLanguage), l.id, on: l.id == Settings.language)
        }

        let translate = submenu(of: menu, "Translate To")
        add(to: translate, "Off", #selector(pickTarget), nil, on: Settings.target == nil)
        for id in favoriteTargets { add(to: translate, name(of: id), #selector(pickTarget), id, on: id == Settings.target) }
        translate.addItem(.separator())
        let moreTargets = submenu(of: translate, "More Languages")
        for t in targets where !favoriteTargets.contains(t.id) {
            add(to: moreTargets, t.displayName, #selector(pickTarget), t.id, on: t.id == Settings.target)
        }

        let listen = submenu(of: menu, "Listen To")
        add(to: listen, "All Mac Audio", #selector(pickApp), nil, on: Settings.sourceApp == nil)
        listen.addItem(.separator())
        for app in AudioProcessCatalog.apps() {
            add(to: listen, app.name, #selector(pickApp), app.bundleID, on: app.bundleID == Settings.sourceApp)
        }

        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit El Transcriptor", action: #selector(NSApplication.terminate), keyEquivalent: "q")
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
    }

    private func clear() {
        transcript.clear()
        liveTranslation = ""
        render()
    }

    @objc private func pickLanguage(_ item: NSMenuItem) {
        guard let id = item.representedObject as? String else { return }
        Settings.language = id
        restart()
    }

    @objc private func pickTarget(_ item: NSMenuItem) {
        Settings.target = item.representedObject as? String
        restart()
    }

    @objc private func pickApp(_ item: NSMenuItem) {
        Settings.sourceApp = item.representedObject as? String
        restart()
    }
}
