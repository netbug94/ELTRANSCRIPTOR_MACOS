import AppKit

/// One titled box of text with its own Copy button, which copies all of it. Follows new text while scrolled to the
/// bottom; stays put once you scroll up.
@MainActor
final class TranscriptPane: NSView {
    private let title = NSTextField(labelWithString: "")
    private let textView: NSTextView
    private let scrollView = NSScrollView()
    private let liveButton = NSButton(title: "↓ Back to live", target: nil, action: nil)
    private let copyButton = NSButton(title: "Copy", target: nil, action: nil)
    private var footer = NSStackView()
    private var finished = ""
    private var live = ""
    var onCopy: () -> Void = {}

    override init(frame: NSRect) {
        textView = NSTextView(usingTextLayoutManager: false)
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
        let header = NSStackView(views: [title, spacer(), liveButton])
        footer = NSStackView(views: [spacer(), copyButton])
        let stack = NSStackView(views: [header, scrollView, footer])
        stack.orientation = .vertical
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            header.widthAnchor.constraint(equalTo: stack.widthAnchor),
            // Keeps the text box from jumping when "Back to live" appears.
            header.heightAnchor.constraint(equalToConstant: 24),
            footer.widthAnchor.constraint(equalTo: stack.widthAnchor),
            scrollView.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])

        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled),
                                               name: NSView.boundsDidChangeNotification, object: scrollView.contentView)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// Puts a button at the left end of the Copy row.
    func addToBottomLeft(_ view: NSView) {
        footer.insertArrangedSubview(view, at: 0)
    }

    private var isAtBottom: Bool {
        scrollView.contentView.bounds.maxY >= textView.frame.height - 12
    }

    /// `live` is drawn dimmed after the finished text.
    func show(title newTitle: String, finished: String, live: String) {
        title.stringValue = newTitle
        guard finished != self.finished || live != self.live, let storage = textView.textStorage else { return }
        self.finished = finished
        self.live = live
        let follow = isAtBottom

        let body: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 16), .foregroundColor: NSColor.labelColor]
        var dim = body
        dim[.foregroundColor] = NSColor.secondaryLabelColor
        let text = NSMutableAttributedString(string: finished, attributes: body)
        if !live.isEmpty { text.append(NSAttributedString(string: (finished.isEmpty ? "" : "\n") + live, attributes: dim)) }

        // Replace only what changed so a selection higher up survives.
        let old = storage.string as NSString
        let new = text.string as NSString
        var same = old.commonPrefix(with: text.string, options: .literal).utf16.count
        same = min(same, old.length, new.length)
        // Re-style the last lines too: dimmed text turns solid without its characters changing.
        same = new.paragraphRange(for: NSRange(location: max(0, same - 1), length: 0)).location
        let selection = textView.selectedRange()
        storage.replaceCharacters(in: NSRange(location: same, length: old.length - same),
                                  with: text.attributedSubstring(from: NSRange(location: same, length: new.length - same)))
        if NSMaxRange(selection) <= new.length { textView.setSelectedRange(selection) }

        if follow { backToLive() }
    }

    @objc private func backToLive() {
        if let container = textView.textContainer { textView.layoutManager?.ensureLayout(for: container) }
        textView.sizeToFit()
        textView.scrollToEndOfDocument(nil)
        liveButton.isHidden = true
    }

    @objc private func scrolled() {
        liveButton.isHidden = isAtBottom
    }

    @objc private func copyAll() {
        let all = [finished, live].filter { !$0.isEmpty }.joined(separator: "\n")
        guard !all.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(all, forType: .string)
        onCopy()
    }
}
