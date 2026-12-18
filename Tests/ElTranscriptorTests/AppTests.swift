import AppKit
import Testing
@testable import ElTranscriptor
@testable import TranscriptorCore

@MainActor
private final class Screen {
    let window: TranscriptWindow
    private var sentences = 60

    init() {
        _ = NSApplication.shared
        for key in ["windowIsWide", "windowIsTall", "NSWindow Frame main"] { UserDefaults.standard.removeObject(forKey: key) }
        window = TranscriptWindow(onClear: {}, onClearMicrophone: {}, onToggleMicrophone: {}, onToggleAutoSave: {}, conversation: { "" })
        window.setTwoBoxes(false)
        window.setMicrophoneBox(false)
    }

    func say() async throws {
        sentences += 1
        let text = (1...sentences).map {
            Transcript.Paragraph(person: $0 % 3 + 1, source: nil, text: "Sentence number \($0), long enough to wrap in a narrow window.")
        }
        for pane in [window.original, window.translation] { pane.show(title: "x", finished: text, live: "still talking") }
        try await settle()
    }

    func settle() async throws { try await Task.sleep(for: .milliseconds(300)) }

    func scrollView(_ pane: TranscriptPane) -> NSScrollView { pane.textBox as! NSScrollView }

    func isAtBottom(_ pane: TranscriptPane) -> Bool {
        let view = scrollView(pane)
        return view.documentView!.frame.height - view.contentView.bounds.maxY < 13
    }

    /// What AppKit does when the user scrolls. (Real wheel events need a window on screen.)
    func userScrolls(_ pane: TranscriptPane, toBottom: Bool) async throws {
        let view = scrollView(pane)
        let bottom = view.documentView!.frame.height - view.contentView.bounds.height
        view.contentView.scroll(to: NSPoint(x: 0, y: toBottom ? bottom : bottom - 300))
        view.reflectScrolledClipView(view.contentView)
        NotificationCenter.default.post(name: NSScrollView.didLiveScrollNotification, object: view)
        try await settle()
    }
}

@MainActor @Suite(.serialized) struct AppTests {
    @Test func resizingNeverStopsFollowing() async throws {
        let screen = Screen()
        let window = screen.window
        try await screen.say()
        #expect(screen.isAtBottom(window.original))
        window.setMicrophoneBox(true)
        try await screen.settle()
        #expect(screen.isAtBottom(window.original))
        window.setTwoBoxes(true)
        try await screen.say()
        #expect(screen.isAtBottom(window.original) && screen.isAtBottom(window.translation))
        window.window.setFrame(NSRect(x: 0, y: 0, width: 500, height: 420), display: true)
        try await screen.settle()
        #expect(screen.isAtBottom(window.original) && screen.isAtBottom(window.translation))
    }

    @Test func scrollingUpStaysPutUntilScrolledBack() async throws {
        let screen = Screen()
        let pane = screen.window.original
        try await screen.say()
        try await screen.userScrolls(pane, toBottom: false)
        #expect(!screen.isAtBottom(pane))
        try await screen.say()
        screen.window.setMicrophoneBox(true)
        try await screen.settle()
        #expect(!screen.isAtBottom(pane))
        try await screen.userScrolls(pane, toBottom: true)
        try await screen.say()
        #expect(screen.isAtBottom(pane))
    }

    @Test func theWindowGrowsAndShrinksBack() {
        let window = Screen().window
        let before = window.window.frame.size
        window.setMicrophoneBox(true)
        window.setTwoBoxes(true)
        #expect(window.window.frame.width > before.width && window.window.frame.height > before.height)
        window.setTwoBoxes(false)
        window.setMicrophoneBox(false)
        #expect(window.window.frame.size == before)
    }

    @Test func copyingNothingKeepsTheClipboard() {
        let board = NSPasteboard(name: .init("ElTranscriptorTests"))
        board.copy("something")
        board.copy("")
        #expect(board.string(forType: .string) == "something")
    }

    @Test func messagesShowAboveTheirOwnBox() {
        let window = Screen().window
        let board = NSPasteboard(name: .init("ElTranscriptorTests"))
        let panes = [window.original, window.translation, window.microphone]
        window.clipboard = board
        panes.forEach { $0.clipboard = board }
        func showing(_ kind: Notices.Kind) -> [Bool] { (panes.map(\.notices) + [window.notices]).map { $0.isShowing(kind) } }

        window.microphone.copyAll()
        #expect(showing(.nothingToCopy) == [false, false, true, false])
        for pane in panes { pane.show(title: "x", finished: [], live: "hello") }
        window.microphone.copyAll()
        #expect(showing(.copied) == [false, false, true, false])
        #expect(showing(.nothingToCopy) == [false, false, false, false])
        window.copyBoth()
        #expect(showing(.copied) == [true, false, true, false])
    }

    /// The box is updated in place, so after any change it has to hold the same as when written in one go.
    @Test func theBoxShowsExactlyTheTranscript() throws {
        let pane = Screen().window.original
        let box = try #require((pane.textBox as? NSScrollView)?.documentView as? NSTextView)
        var transcript = Transcript()
        func check() {
            let finished = transcript.paragraphs(.original)
            pane.show(title: "x", finished: finished, live: transcript.liveText)
            let expected = finished.map { $0.mark + $0.text } + (transcript.liveText.isEmpty ? [] : [transcript.liveText])
            #expect(box.string == expected.joined(separator: "\n"))
            let solid = (Transcript.text(finished) as NSString).length
            box.textStorage?.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: solid)) { color, _, _ in
                #expect(color as? NSColor != .secondaryLabelColor)
            }
        }
        for round in 1...2 {
            for (text, speaker) in [(" Hello there everyone.", 0), (" ¿Qué tal? 👋🏽 Muy bien.", 0), (" I agree with that.", 1), (" And", 1), (" also this.", 0)] {
                transcript.setLive(text)
                check()
                transcript.commit(text, speaker: round == 1 ? speaker : nil)
                check()
            }
            transcript.flush()
            check()
            transcript.clear()
            check()
        }
    }

    /// Every place a message can appear in, in every layout, with the window small and large.
    @Test(arguments: [(false, false), (false, true), (true, false), (true, true)])
    func messagesAreOnlyAsTallAsTheirText(translation: Bool, microphone: Bool) async throws {
        let window = Screen().window
        window.setTwoBoxes(translation)
        window.setMicrophoneBox(microphone)
        var places = [("top", window.notices), ("audio", window.original.notices)]
        if translation { places.append(("translation", window.translation.notices)) }
        if microphone { places.append(("microphone", window.microphone.notices)) }
        for height in [420.0, 800] {
            window.window.setFrame(NSRect(x: 0, y: 0, width: 600, height: height), display: true)
            for (place, notices) in places {
                notices.show(.autoSave, "Auto-Save is on", detail: "One line of detail.")
                try await Task.sleep(for: .milliseconds(50))
                window.window.layoutIfNeeded()
                #expect((30...70).contains(notices.frame.height), "\(place) at \(height): \(notices.frame.height)")
                #expect(window.original.textBox.frame.height > 60, "audio text with a message at \(place), \(height)")
                notices.hide(.autoSave)
            }
        }
    }

    /// Clicking a button or a language several times in a row must not leave the app stuck.
    @Test(.timeLimit(.minutes(1))) func quickRestartsEndUpListening() async throws {
        let language = try #require(await SpeechRecognizer.languages().first { $0.id == "en-US" })
        var listening = 0
        let runner = PipelineRunner(onEvent: { if case .listening = $0 { listening += 1 } }, onFailure: { Issue.record($0) })
        for delay in [0, 5, 20, 40, 0] {
            runner.restart(stopped: {}, make: {
                TranscriptionPipeline(source: NoSound(), recognizer: SpeechRecognizer(language: language))
            })
            try await Task.sleep(for: .milliseconds(delay))
        }
        while listening == 0 { try await Task.sleep(for: .milliseconds(50)) }
        await withCheckedContinuation { done in runner.restart(stopped: { done.resume() }, make: { nil }) }
    }
}

private final class NoSound: AudioSource {
    func start(_ onBuffer: @escaping @Sendable (SourceAudio) -> Void) throws {}
    func stop() {}
}
