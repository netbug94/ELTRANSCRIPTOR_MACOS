import AppKit

/// Clears only on a second click made within a few seconds, so a stray click loses nothing.
/// The button never changes; the "click again" warning is a notice.
@MainActor
final class ClearButton: NSButton {
    /// How long the second click is accepted.
    static let window: Double = 3

    private var onFirstClick: () -> Void = {}
    private var onClear: () -> Void = {}
    private var armedAt: Date?

    convenience init(onFirstClick: @escaping () -> Void, onClear: @escaping () -> Void) {
        self.init(frame: .zero)
        self.onFirstClick = onFirstClick
        self.onClear = onClear
        bezelStyle = .push
        title = "Clear"
        bezelColor = .systemRed
        hasDestructiveAction = true
        target = self
        action = #selector(clicked)
    }

    @objc private func clicked() {
        let age = armedAt.map { Date().timeIntervalSince($0) }
        if let age, age < Self.window {
            // A quick double-click is as likely an accident as a single one.
            guard age > 0.4 else { return }
            armedAt = nil
            onClear()
        } else {
            armedAt = Date()
            onFirstClick()
        }
    }
}
