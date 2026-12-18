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
    /// In the title bar because it saves every box. Has a green check while it is on.
    private let autoSaveButton = NSButton(title: "Auto-Save", target: nil, action: nil)
    private let onToggleMicrophone: () -> Void
    private let onToggleAutoSave: () -> Void
    /// About the app as a whole, or about a box that is not shown.
    let notices = Notices(frame: .zero)
    var clipboard = NSPasteboard.general
    private let conversation: () -> String

    init(onClear: @escaping () -> Void, onClearMicrophone: @escaping () -> Void,
         onToggleMicrophone: @escaping () -> Void, onToggleAutoSave: @escaping () -> Void,
         conversation: @escaping () -> String) {
        self.onToggleMicrophone = onToggleMicrophone
        self.onToggleAutoSave = onToggleAutoSave
        self.conversation = conversation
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

        addClearButtons(onClear: onClear, onClearMicrophone: onClearMicrophone)
        fillMicrophoneRow()
        addTranslateButton()
        addMicrophoneAndAutoSaveButtons()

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
    }

    private func addClearButtons(onClear: @escaping () -> Void, onClearMicrophone: @escaping () -> Void) {
        // Clear sits at the far left of the bottom row, Copy at the far right. Nothing else
        // goes down there: messages are notices above the box.
        for (pane, what, clear) in [(original, "the transcript", onClear),
                                    (microphone, "what you said", onClearMicrophone)] {
            pane.addToBottomLeft(ClearButton(onFirstClick: { [notices = pane.notices] in
                notices.show(.confirmClear, "Click Clear again to erase \(what)", for: ClearButton.window)
            }, onClear: { [notices = pane.notices] in
                notices.hide(.confirmClear)
                clear()
            }))
        }
    }

    private func fillMicrophoneRow() {
        // Loudspeaker + microphone: what the button below copies.
        let plus = NSTextField(labelWithString: "+")
        plus.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        let both = NSStackView(views: [Self.headingIcon("speaker.wave.2.fill"), plus, Self.headingIcon("mic.fill")])
        both.spacing = 6
        let conversationButton = ConversationButton { [weak self] in self?.copyBoth() }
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
            // Lined up with the box next to it, title with title and box with box, but not moved by its notices.
            conversationButton.leadingAnchor.constraint(equalTo: divider.trailingAnchor, constant: 8),
            conversationButton.trailingAnchor.constraint(equalTo: microphoneRow.trailingAnchor, constant: -8),
            conversationButton.widthAnchor.constraint(equalToConstant: 140),
            conversationButton.topAnchor.constraint(equalTo: microphoneRow.topAnchor, constant: 38),
            conversationButton.bottomAnchor.constraint(equalTo: microphone.bottomAnchor, constant: -4),
            both.leadingAnchor.constraint(equalTo: conversationButton.leadingAnchor),
            both.centerYAnchor.constraint(equalTo: conversationButton.topAnchor, constant: -18),
        ])
    }

    private func addTranslateButton() {
        translateButton.image = NSImage(systemSymbolName: "translate", accessibilityDescription: nil)
        translateButton.toolTip = "Pick a language to translate to"
        translateButton.action = #selector(openTranslateMenu)
        translateButton.target = self
        translateButton.imagePosition = .imageLeading
        original.addToTopRight(translateButton)
    }

    private func addMicrophoneAndAutoSaveButtons() {
        addMicrophoneButton.target = self
        addMicrophoneButton.action = #selector(toggleMicrophone)
        addMicrophoneButton.image = NSImage(systemSymbolName: "mic", accessibilityDescription: nil)
        addMicrophoneButton.toolTip = "Transcribe what you say too, in its own box"
        autoSaveButton.target = self
        autoSaveButton.action = #selector(toggleAutoSave)
        for button in [addMicrophoneButton, autoSaveButton] {
            button.imagePosition = .imageLeading
            button.controlSize = .small
        }
        setAutoSave(false)
        // The spacer keeps Auto-Save at the right end when Add Mic is gone.
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let bar = NSStackView(views: [spacer, addMicrophoneButton, autoSaveButton])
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

    func copyBoth() {
        clipboard.copy(conversation())
        original.showCopied()
        microphone.showCopied()
    }

    @objc private func openTranslateMenu() {
        let menu = NSMenu()
        translation.fillLanguageMenu(menu)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: translateButton.bounds.maxY + 4), in: translateButton)
    }

    @objc private func toggleMicrophone() { onToggleMicrophone() }
    @objc private func toggleAutoSave() { onToggleAutoSave() }

    func setAutoSave(_ on: Bool) {
        // A colored button would turn gray whenever another app is in front; a colored icon does not.
        autoSaveButton.image = on
            ? NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(paletteColors: [.white, .systemGreen]))
            : NSImage(systemSymbolName: "square.and.arrow.down", accessibilityDescription: nil)
        autoSaveButton.toolTip = on ? "Saving to the folder El Transcriptor on your Desktop. Click to stop."
            : "Keep a file of the conversation on your Desktop"
        autoSaveButton.setAccessibilityValue(on ? "on" : "off")
    }

    func setTwoBoxes(_ two: Bool) {
        translateButton.isHidden = two
        set(translation, in: split, shown: two, savedAs: "windowIsWide") { [self] frame, screen in
            frame.size.width = two ? min(frame.width * 2, screen.width) : max(frame.width / 2, window.minSize.width)
            frame.origin.x = max(screen.minX, min(frame.origin.x, screen.maxX - frame.width))
        } dividerPosition: { [split] in
            (split.bounds.width - split.dividerThickness) / 2
        }
    }

    func setMicrophoneBox(_ on: Bool) {
        addMicrophoneButton.isHidden = on
        window.minSize.height = on ? 400 : 240
        set(microphoneRow, in: rows, shown: on, savedAs: "windowIsTall") { [self] frame, screen in
            // The top edge stays where it is.
            let top = frame.maxY
            frame.size.height = on ? min(frame.height + Self.microphoneHeight, screen.height)
                : max(frame.height - Self.microphoneHeight, window.minSize.height)
            frame.origin.y = max(screen.minY, top - frame.height)
        } dividerPosition: { [rows] in
            rows.bounds.height - Self.microphoneHeight
        }
    }

    /// Adds or removes the second box of a split view and makes room for it. The saved window frame already has
    /// that room or not, so `key` remembers which, to resize only once.
    private func set(_ box: NSView, in split: NSSplitView, shown: Bool, savedAs key: String,
                     resize: (_ frame: inout NSRect, _ screen: NSRect) -> Void, dividerPosition: () -> CGFloat) {
        let wasShown = box.superview != nil
        if shown, !wasShown { split.addArrangedSubview(box) }
        if !shown, wasShown { box.removeFromSuperview() }
        if shown != UserDefaults.standard.bool(forKey: key) {
            UserDefaults.standard.set(shown, forKey: key)
            // A full-screen window just splits the space it has.
            if !window.styleMask.contains(.fullScreen), let screen = (window.screen ?? NSScreen.main)?.visibleFrame {
                var frame = window.frame
                resize(&frame, screen)
                window.setFrame(frame, display: true, animate: true)
            }
        }
        split.adjustSubviews()
        if shown, !wasShown {
            split.layoutSubtreeIfNeeded()
            split.setPosition(dividerPosition(), ofDividerAt: 0)
        }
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
