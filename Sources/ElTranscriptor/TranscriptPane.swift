import AppKit
import TranscriptorCore

/// One box of text with its own Copy button, which copies all of it. Its title is the language; clicking it
/// offers the others. Follows new text while scrolled to the bottom; stays put once you scroll up.
@MainActor
final class TranscriptPane: NSView {
    private let title = NSButton(title: "", target: nil, action: nil)
    private let textView = NSTextView(usingTextLayoutManager: false)
    private let scrollView = NSScrollView()
    private let liveButton = NSButton(title: "↓ Back to live", target: nil, action: nil)
    private let copyButton = NSButton(title: "Copy", target: nil, action: nil)
    private var header = NSStackView()
    private var footer = NSStackView()
    private var finished: [Transcript.Paragraph] = []
    private var live = ""
    /// Where every finished paragraph ends in the box.
    private var ends: [Int] = []
    /// One per person, in order; the voice model knows at most eight.
    private static let personColors: [NSColor] = [
        .systemBlue, .systemOrange, .systemGreen, .systemPink, .systemPurple, .systemTeal, .systemBrown, .systemRed,
    ]
    /// Whether new text is followed. Only the user's own scrolling changes it, not the box changing size.
    private var following = true
    /// The app itself is moving or changing the text.
    private var pinning = false
    private var checkScheduled = false
    /// About this box only.
    let notices = Notices(frame: .zero)
    var clipboard = NSPasteboard.general
    /// Fills the menu that opens from the title.
    var fillLanguageMenu: (NSMenu) -> Void = { _ in }

    override init(frame: NSRect) {
        super.init(frame: frame)

        textView.isEditable = false
        textView.isRichText = false
        textView.textContainerInset = NSSize(width: 8, height: 8)
        textView.autoresizingMask = [.width]
        textView.isVerticallyResizable = true
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        scrollView.documentView = textView
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .bezelBorder

        title.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        title.isBordered = false
        title.image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 9, weight: .bold))
        title.imagePosition = .imageTrailing
        title.imageHugsTitle = true
        title.toolTip = "Change language"
        title.target = self
        title.action = #selector(openLanguageMenu)
        title.lineBreakMode = .byTruncatingTail
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        copyButton.target = self
        copyButton.action = #selector(copyAll)
        liveButton.target = self
        liveButton.action = #selector(backToLive)
        liveButton.isHidden = true

        func spacer() -> NSView {
            let view = NSView()
            view.setContentHuggingPriority(.init(1), for: .horizontal)
            return view
        }
        header = NSStackView(views: [title, spacer(), liveButton])
        footer = NSStackView(views: [spacer(), copyButton])
        let stack = NSStackView(views: [notices, header, scrollView, footer])
        stack.orientation = .vertical
        stack.distribution = .fill
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            notices.widthAnchor.constraint(equalTo: stack.widthAnchor),
            header.widthAnchor.constraint(equalTo: stack.widthAnchor),
            // Keeps the text box from jumping when "Back to live" appears.
            header.heightAnchor.constraint(equalToConstant: 24),
            footer.widthAnchor.constraint(equalTo: stack.widthAnchor),
            scrollView.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])

        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled),
                                               name: NSView.boundsDidChangeNotification, object: scrollView.contentView)
        for view in [scrollView.contentView, textView] {
            view.postsFrameChangedNotifications = true
            NotificationCenter.default.addObserver(self, selector: #selector(resized),
                                                   name: NSView.frameDidChangeNotification, object: view)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(userScrolled),
                                               name: NSScrollView.didLiveScrollNotification, object: scrollView)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// Puts a button at the left end of the Copy row.
    func addToBottomLeft(_ view: NSView) {
        footer.insertArrangedSubview(view, at: 0)
    }

    /// Puts a button at the right end of the title row.
    func addToTopRight(_ view: NSView) {
        view.setContentCompressionResistancePriority(.required, for: .horizontal)
        header.addArrangedSubview(view)
    }

    /// The text box itself, for lining things up with it.
    var textBox: NSView { scrollView }

    private var isAtBottom: Bool {
        scrollView.contentView.bounds.maxY >= textView.frame.height - 12
    }

    /// `live` is drawn dimmed after the finished text.
    func show(title newTitle: String, finished: [Transcript.Paragraph], live: String) {
        if title.title != newTitle { title.title = newTitle }
        guard finished != self.finished || live != self.live, let storage = textView.textStorage else { return }
        // Replace only what changed: a selection higher up survives, and a long meeting costs no more than a short one.
        let same = zip(finished, self.finished).prefix { $0 == $1 }.count
        ends.removeSubrange(same...)
        let start = ends.last ?? 0
        let text = NSMutableAttributedString()
        for paragraph in finished[same...] {
            text.append(Self.styled(paragraph, first: start + text.length == 0))
            ends.append(start + text.length)
        }
        if !live.isEmpty { text.append(Self.styled(live: live, first: finished.isEmpty)) }
        self.finished = finished
        self.live = live

        let selection = textView.selectedRange()
        pinning = true  // our own edit is not the user scrolling
        storage.replaceCharacters(in: NSRange(location: start, length: storage.length - start), with: text)
        if NSMaxRange(selection) <= storage.length { textView.setSelectedRange(selection) }
        pinning = false

        if following { backToLive() }
    }

    /// A finished paragraph; all but the first begin on a new line.
    private static func styled(_ paragraph: Transcript.Paragraph, first: Bool) -> NSAttributedString {
        let body: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 16), .foregroundColor: NSColor.labelColor]
        let text = NSMutableAttributedString(string: first ? "" : "\n", attributes: body)
        if !paragraph.mark.isEmpty {
            text.append(NSAttributedString(string: paragraph.mark, attributes: [
                .font: NSFont.boldSystemFont(ofSize: 16),
                .foregroundColor: paragraph.person.map { personColors[($0 - 1) % personColors.count] } ?? NSColor.labelColor,
            ]))
        }
        text.append(NSAttributedString(string: paragraph.text, attributes: body))
        return text
    }

    private static func styled(live: String, first: Bool) -> NSAttributedString {
        NSAttributedString(string: (first ? "" : "\n") + live, attributes: [
            .font: NSFont.systemFont(ofSize: 16), .foregroundColor: NSColor.secondaryLabelColor,
        ])
    }

    @objc private func openLanguageMenu() {
        let menu = NSMenu()
        fillLanguageMenu(menu)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: title.isFlipped ? title.bounds.maxY + 4 : -4), in: title)
    }

    @objc private func backToLive() {
        following = true
        pinning = true
        defer { pinning = false }
        if let container = textView.textContainer { textView.layoutManager?.ensureLayout(for: container) }
        textView.sizeToFit()
        textView.scrollToEndOfDocument(nil)
        liveButton.isHidden = true
    }

    /// The wheel, the trackpad or the scroller.
    @objc private func userScrolled() {
        following = isAtBottom
        liveButton.isHidden = following
    }

    /// The text moved: the user scrolled (then `userScrolled` follows right away) or the layout changed.
    @objc private func scrolled() {
        guard !pinning else { return }
        if let event = NSApp.currentEvent, ProcessInfo.processInfo.systemUptime - event.timestamp < 0.1,
           window?.firstResponder === textView,
           (event.type == .keyDown && event.specialKey != nil)
            || (event.type == .leftMouseDragged && textView.selectedRange().length > 0) {
            // Page Up and the like, or selecting past the edge of the box.
            return userScrolled()
        }
        checkSoon()
    }

    /// The box or its text changed size, which is never the user scrolling.
    @objc private func resized() {
        guard !pinning, following else { return }
        backToLive()
        // AppKit can move the text once more when it finishes the layout.
        checkSoon()
    }

    private func checkSoon() {
        guard following, !checkScheduled else { return }
        checkScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            checkScheduled = false
            if following, !isAtBottom { backToLive() }
        }
    }

    /// Says above the box that its text was copied, or that there is none.
    func showCopied() {
        let (shown, other, title): (Notices.Kind, Notices.Kind, String) = isEmpty
            ? (.nothingToCopy, .copied, "Nothing to copy yet") : (.copied, .nothingToCopy, "Copied")
        notices.hide(other)
        notices.show(shown, title, for: 1.5)
    }

    private var isEmpty: Bool { finished.isEmpty && live.isEmpty }

    @objc func copyAll() {
        let all = [Transcript.text(finished), live].filter { !$0.isEmpty }.joined(separator: "\n")
        clipboard.copy(all)
        showCopied()
    }
}

extension NSPasteboard {
    /// Replaces what is on the clipboard, unless there is nothing to replace it with.
    func copy(_ text: String) {
        guard !text.isEmpty else { return }
        clearContents()
        setString(text, forType: .string)
    }
}
