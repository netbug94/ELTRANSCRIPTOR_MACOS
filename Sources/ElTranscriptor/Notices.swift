import AppKit

/// How the app tells the user anything: stacked cards, at most one per kind. Every box has its own above it,
/// for what concerns only that box; those at the top of the window are for everything else.
@MainActor
final class Notices: NSStackView {
    /// In the order they are stacked.
    enum Kind: Int, CaseIterable {
        case problem, notSaved, silence, state, voices, translation, microphone, autoSave, confirmClear, copied, nothingToCopy
    }

    private var cards: [Kind: NoticeCard] = [:]
    private var timers: [Kind: Task<Void, Never>] = [:]

    override init(frame: NSRect) {
        super.init(frame: frame)
        orientation = .vertical
        spacing = 6
        // Only as tall as the cards; the text boxes get the rest.
        setHuggingPriority(.required, for: .vertical)
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// Shows or updates a notice. With `seconds`, it goes away by itself.
    func show(_ kind: Kind, _ title: String, detail: String? = nil, settings: PrivacyPane? = nil,
              for seconds: Double? = nil) {
        timers[kind]?.cancel()
        let card = cards[kind] ?? add(kind)
        card.set(title: title, detail: detail, settings: settings, color: color(of: kind))
        isHidden = false
        if let seconds {
            timers[kind] = Task {
                try? await Task.sleep(for: .seconds(seconds))
                if !Task.isCancelled { hide(kind) }
            }
        }
    }

    func isShowing(_ kind: Kind) -> Bool { cards[kind] != nil }

    func hide(_ kind: Kind) {
        timers[kind]?.cancel()
        cards.removeValue(forKey: kind)?.removeFromSuperview()
        isHidden = cards.isEmpty
    }

    private func add(_ kind: Kind) -> NoticeCard {
        let card = NoticeCard(frame: .zero)
        let position = cards.keys.filter { $0.rawValue < kind.rawValue }.count
        insertArrangedSubview(card, at: position)
        card.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
        cards[kind] = card
        return card
    }

    private func color(of kind: Kind) -> NSColor {
        switch kind {
        case .problem, .notSaved, .confirmClear: .systemRed
        case .silence, .translation, .microphone: .systemOrange
        case .state, .voices, .autoSave, .nothingToCopy: .systemBlue
        case .copied: .systemGreen
        }
    }
}

/// Where in Privacy & Security a permission is given.
enum PrivacyPane: String {
    case systemAudio = "Privacy_ScreenCapture"
    case microphone = "Privacy_Microphone"
    case files = "Privacy_FilesAndFolders"
}

/// A tinted card: a title, and optionally an explanation and a button to System Settings.
@MainActor
private final class NoticeCard: NSBox {
    private let heading = NSTextField(wrappingLabelWithString: "")
    private let detailLabel = NSTextField(wrappingLabelWithString: "")
    private var pane: PrivacyPane?
    private let settingsButton = NSButton(title: "Open Settings", target: nil, action: nil)

    override init(frame: NSRect) {
        super.init(frame: frame)
        boxType = .custom
        titlePosition = .noTitle
        cornerRadius = 8
        borderWidth = 1
        contentViewMargins = .zero
        heading.font = .boldSystemFont(ofSize: 13)
        detailLabel.textColor = .secondaryLabelColor
        for label in [heading, detailLabel] { label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal) }
        settingsButton.target = self
        settingsButton.action = #selector(openSettings)

        let stack = NSStackView(views: [heading, detailLabel, settingsButton])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.setHuggingPriority(.required, for: .vertical)
        stack.translatesAutoresizingMaskIntoConstraints = false
        guard let content = contentView else { return }
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 10),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -10),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func set(title: String, detail: String?, settings: PrivacyPane?, color: NSColor) {
        heading.stringValue = title
        detailLabel.stringValue = detail ?? ""
        detailLabel.isHidden = detail == nil
        settingsButton.isHidden = settings == nil
        pane = settings
        borderColor = color.withAlphaComponent(0.6)
        fillColor = color.withAlphaComponent(0.12)
    }

    @objc private func openSettings() {
        if let pane, let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane.rawValue)") {
            NSWorkspace.shared.open(url)
        }
    }
}
