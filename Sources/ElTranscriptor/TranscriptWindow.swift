import AppKit

/// The main window: one box, or two side by side (original left, translation right), and below them one
/// for the microphone. The window grows for the extra boxes and goes back when they are turned off.
@MainActor
final class TranscriptWindow: NSObject {
    let window: NSWindow
    let original = TranscriptPane(frame: .zero)
    let translation = TranscriptPane(frame: .zero)
    let microphone = TranscriptPane(frame: .zero)
    /// The microphone's box and, to its right, the panel that copies both sides.
    private let microphoneRow = NSView()
    private let split = NSSplitView()
    /// The boxes for the Mac's audio above, the microphone below.
    private let rows = NSSplitView()
    private static let microphoneHeight: CGFloat = 200
    /// Shown while there is no translation; afterwards the translation's title does the same.
    private let translateButton = NSButton(title: "Translate", target: nil, action: nil)
    /// In the title bar, so it does not look like the name of a box. Gone while the microphone has its box,
    /// which has its own button to turn it off.
    private let addMicrophoneButton = NSButton(title: "Add Mic", target: nil, action: nil)
    private let onToggleMicrophone: () -> Void
    let notices = Notices(frame: .zero)

    init(onClear: @escaping () -> Void, onClearMicrophone: @escaping () -> Void,
         onToggleMicrophone: @escaping () -> Void, onCopyConversation: @escaping () -> Void) {
        self.onToggleMicrophone = onToggleMicrophone
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 550),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        super.init()
        window.title = "El Transcriptor"
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 320, height: 240)
        window.collectionBehavior = [.fullScreenPrimary]

        split.isVertical = true
        split.dividerStyle = .thin
        split.addArrangedSubview(original)
        rows.isVertical = false
        rows.dividerStyle = .thin
        rows.addArrangedSubview(split)

        // Clear sits at the far left of the bottom row, Copy at the far right. Nothing else
        // goes down there: messages are notices at the top.
        for (pane, what, clear) in [(original, "the transcript", onClear), (microphone, "what you said", onClearMicrophone)] {
            pane.addToBottomLeft(ClearButton(onFirstClick: { [notices] in
                notices.show(.confirmClear, "Click Clear again to erase \(what)", for: ClearButton.window)
            }, onClear: { [notices] in
                notices.hide(.confirmClear)
                clear()
            }))
        }
        // Loudspeaker + microphone: what the button below copies.
        let plus = NSTextField(labelWithString: "+")
        plus.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        let both = NSStackView(views: [Self.headingIcon("speaker.wave.2.fill"), plus, Self.headingIcon("mic.fill")])
        both.spacing = 6
        let conversationButton = ConversationButton { [notices] in
            onCopyConversation()
            notices.show(.copied, "Copied the whole conversation", for: 1.5)
        }
        let divider = NSBox()
        divider.boxType = .separator
        for view in [microphone, divider, both, conversationButton] {
            view.translatesAutoresizingMaskIntoConstraints = false
            microphoneRow.addSubview(view)
        }
        NSLayoutConstraint.activate([
            microphone.topAnchor.constraint(equalTo: microphoneRow.topAnchor),
            microphone.bottomAnchor.constraint(equalTo: microphoneRow.bottomAnchor),
            microphone.leadingAnchor.constraint(equalTo: microphoneRow.leadingAnchor),
            divider.leadingAnchor.constraint(equalTo: microphone.trailingAnchor),
            divider.widthAnchor.constraint(equalToConstant: 1),
            divider.topAnchor.constraint(equalTo: microphoneRow.topAnchor),
            divider.bottomAnchor.constraint(equalTo: microphoneRow.bottomAnchor, constant: 6),
            // Lined up with the box next to it: title with title, box with box.
            conversationButton.leadingAnchor.constraint(equalTo: divider.trailingAnchor, constant: 8),
            conversationButton.trailingAnchor.constraint(equalTo: microphoneRow.trailingAnchor, constant: -8),
            conversationButton.widthAnchor.constraint(equalToConstant: 140),
            conversationButton.topAnchor.constraint(equalTo: microphone.textBox.topAnchor),
            conversationButton.bottomAnchor.constraint(equalTo: microphone.bottomAnchor, constant: -4),
            both.leadingAnchor.constraint(equalTo: conversationButton.leadingAnchor),
            both.centerYAnchor.constraint(equalTo: conversationButton.topAnchor, constant: -18),
        ])
        for pane in [original, translation, microphone] {
            pane.onCopy = { [notices] in notices.show(.copied, "Copied", for: 1.5) }
        }

        // A stack view, so hidden notices take no room.
        let content = NSStackView(views: [notices, rows])
        content.orientation = .vertical
        content.distribution = .fill
        content.spacing = 0
        content.edgeInsets = NSEdgeInsets(top: 6, left: 0, bottom: 6, right: 0)
        rows.setContentHuggingPriority(.init(1), for: .vertical)
        NSLayoutConstraint.activate([
            notices.widthAnchor.constraint(equalTo: content.widthAnchor, constant: -16),
            rows.widthAnchor.constraint(equalTo: content.widthAnchor),
        ])
        window.contentView = content
        window.setContentSize(NSSize(width: 460, height: 550))
        window.center()
        window.setFrameAutosaveName("main")

        translateButton.image = NSImage(systemSymbolName: "translate", accessibilityDescription: nil)
        translateButton.toolTip = "Pick a language to translate to"
        translateButton.action = #selector(openTranslateMenu)
        translateButton.target = self
        translateButton.imagePosition = .imageLeading
        original.addToTopRight(translateButton)

        addMicrophoneButton.target = self
        addMicrophoneButton.action = #selector(toggleMicrophone)
        addMicrophoneButton.image = NSImage(systemSymbolName: "mic", accessibilityDescription: nil)
        addMicrophoneButton.imagePosition = .imageLeading
        addMicrophoneButton.controlSize = .small
        addMicrophoneButton.toolTip = "Transcribe what you say too, in its own box"
        let bar = NSStackView(views: [addMicrophoneButton])
        bar.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 8)
        bar.frame.size = bar.fittingSize
        let accessory = NSTitlebarAccessoryViewController()
        accessory.view = bar
        accessory.layoutAttribute = .trailing
        window.addTitlebarAccessoryViewController(accessory)

        let offButton = NSButton(title: "Turn Off", target: self, action: #selector(toggleMicrophone))
        offButton.toolTip = "Stop listening to the microphone"
        microphone.addToTopRight(offButton)
    }

    @objc private func openTranslateMenu() {
        let menu = NSMenu()
        translation.fillLanguageMenu(menu)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: translateButton.bounds.maxY + 4), in: translateButton)
    }

    @objc private func toggleMicrophone() { onToggleMicrophone() }

    func setMicrophoneBox(_ on: Bool) {
        addMicrophoneButton.isHidden = on
        let shown = microphoneRow.superview != nil
        if on != shown {
            if on { rows.addArrangedSubview(microphoneRow) } else { microphoneRow.removeFromSuperview() }
        }
        window.minSize.height = on ? 400 : 240
        grow(tall: on)
        rows.adjustSubviews()
        if on, !shown {
            rows.layoutSubtreeIfNeeded()
            rows.setPosition(rows.bounds.height - Self.microphoneHeight, ofDividerAt: 0)
        }
    }

    /// Like `resize(wide:)`, for the height. The top edge stays where it is.
    private func grow(tall: Bool) {
        let key = "windowIsTall"
        guard tall != UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(tall, forKey: key)
        guard !window.styleMask.contains(.fullScreen), let screen = (window.screen ?? NSScreen.main)?.visibleFrame else { return }
        var frame = window.frame
        let height = tall ? min(frame.height + Self.microphoneHeight, screen.height)
            : max(frame.height - Self.microphoneHeight, window.minSize.height)
        frame.origin.y = max(screen.minY, frame.maxY - height)
        frame.size.height = height
        window.setFrame(frame, display: true, animate: true)
    }

    func setTwoBoxes(_ two: Bool) {
        let shown = translation.superview != nil
        translateButton.isHidden = two
        if two != shown {
            if two { split.addArrangedSubview(translation) } else { translation.removeFromSuperview() }
        }
        resize(wide: two)
        split.adjustSubviews()
        if two, !shown {
            split.layoutSubtreeIfNeeded()
            split.setPosition((split.bounds.width - split.dividerThickness) / 2, ofDividerAt: 0)
        }
    }

    /// The saved window frame is already wide or narrow, so remember which, to resize only once.
    private func resize(wide: Bool) {
        let key = "windowIsWide"
        guard wide != UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(wide, forKey: key)
        // A full-screen window just splits the space it has.
        guard !window.styleMask.contains(.fullScreen), let screen = (window.screen ?? NSScreen.main)?.visibleFrame else { return }
        var frame = window.frame
        frame.size.width = wide ? min(frame.width * 2, screen.width) : max(frame.width / 2, window.minSize.width)
        frame.origin.x = max(screen.minX, min(frame.origin.x, screen.maxX - frame.width))
        window.setFrame(frame, display: true, animate: true)
    }

    func show() {
        window.deminiaturize(nil)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    private static func headingIcon(_ symbol: String) -> NSImageView {
        let view = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage())
        view.symbolConfiguration = .init(pointSize: 15, weight: .semibold)
        view.contentTintColor = .labelColor
        return view
    }
}

/// Copies both sides: a big push button.
@MainActor
private final class ConversationButton: NSButton {
    private let run: () -> Void

    init(run: @escaping () -> Void) {
        self.run = run
        super.init(frame: .zero)
        title = "Copy Both"
        font = .systemFont(ofSize: 14, weight: .medium)
        bezelStyle = .flexiblePush
        target = self
        action = #selector(clicked)
        toolTip = "Copy what everyone said, you included, in the order it was said"
        setAccessibilityLabel("Copy Both, audio and mic input")
        // Its place decides its size, not the other way around.
        for direction in [NSLayoutConstraint.Orientation.vertical, .horizontal] {
            setContentCompressionResistancePriority(.defaultLow, for: direction)
            setContentHuggingPriority(.init(1), for: direction)
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    @objc private func clicked() { run() }
}
