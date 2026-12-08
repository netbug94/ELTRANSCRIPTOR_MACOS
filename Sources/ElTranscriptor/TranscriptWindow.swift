import AppKit

/// The main window: one box, or two side by side (original left, translation right). The window
/// doubles its width for the second box and goes back when translation is turned off.
@MainActor
final class TranscriptWindow {
    let window: NSWindow
    let original = TranscriptPane(frame: .zero)
    let translation = TranscriptPane(frame: .zero)
    private let split = NSSplitView()
    let notices = Notices(frame: .zero)

    init(onClear: @escaping () -> Void) {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 550),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        window.title = "El Transcriptor"
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 320, height: 240)
        window.collectionBehavior = [.fullScreenPrimary]

        split.isVertical = true
        split.dividerStyle = .thin
        split.addArrangedSubview(original)

        // Clear sits at the far left of the bottom row, Copy at the far right. Nothing else
        // goes down there: messages are notices at the top.
        let clearButton = ClearButton(onFirstClick: { [notices] in
            notices.show(.confirmClear, "Click Clear again to erase the transcript", for: ClearButton.window)
        }, onClear: { [notices] in
            notices.hide(.confirmClear)
            onClear()
        })
        original.addToBottomLeft(clearButton)
        for pane in [original, translation] {
            pane.onCopy = { [notices] in notices.show(.copied, "Copied", for: 1.5) }
        }

        // A stack view, so hidden notices take no room.
        let content = NSStackView(views: [notices, split])
        content.orientation = .vertical
        content.spacing = 0
        content.edgeInsets = NSEdgeInsets(top: 6, left: 0, bottom: 6, right: 0)
        split.setContentHuggingPriority(.init(1), for: .vertical)
        NSLayoutConstraint.activate([
            notices.widthAnchor.constraint(equalTo: content.widthAnchor, constant: -16),
            split.widthAnchor.constraint(equalTo: content.widthAnchor),
        ])
        window.contentView = content
        window.setContentSize(NSSize(width: 460, height: 550))
        window.center()
        window.setFrameAutosaveName("main")
    }

    func setTwoBoxes(_ two: Bool) {
        let shown = translation.superview != nil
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
}
