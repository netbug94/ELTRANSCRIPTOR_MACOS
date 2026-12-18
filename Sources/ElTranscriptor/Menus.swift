import AppKit

/// A menu item that runs a closure.
@MainActor
private final class ActionItem: NSMenuItem {
    private let run: () -> Void

    init(_ title: String, on: Bool, run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(clicked), keyEquivalent: "")
        target = self
        state = on ? .on : .off
    }

    required init(coder: NSCoder) { fatalError("not used") }

    @objc private func clicked() { run() }
}

/// A language as the menus and titles name it.
struct LanguageChoice {
    let id: String
    let name: String

    init(id: String) {
        self.id = id
        name = Locale.current.localizedString(forIdentifier: id) ?? id
    }
}

@MainActor
extension NSMenu {
    func add(_ title: String, on: Bool = false, run: @escaping () -> Void) {
        addItem(ActionItem(title, on: on, run: run))
    }

    func addSubmenu(_ title: String) -> NSMenu {
        let item = addItem(withTitle: title, action: nil, keyEquivalent: "")
        let menu = NSMenu(title: title)
        item.submenu = menu
        return menu
    }

    /// The favorites, and everything else under "More Languages".
    func addLanguages(_ all: [LanguageChoice], favorites: [String], current: String?, pick: @escaping (String) -> Void) {
        for language in favorites.map(LanguageChoice.init) {
            add(language.name, on: language.id == current) { pick(language.id) }
        }
        addItem(.separator())
        let more = addSubmenu("More Languages")
        for language in all where !favorites.contains(language.id) {
            more.add(language.name, on: language.id == current) { pick(language.id) }
        }
    }

    /// The menu bar of the app itself, so ⌘C, ⌘A, ⌘M, ⌘W and ⌘Q work.
    static func mainMenu(showWindow: @escaping () -> Void) -> NSMenu {
        let main = NSMenu()
        let app = main.addSubmenu("El Transcriptor")
        app.addItem(withTitle: "Hide El Transcriptor", action: #selector(NSApplication.hide), keyEquivalent: "h")
        app.addItem(withTitle: "Quit El Transcriptor", action: #selector(NSApplication.terminate), keyEquivalent: "q")
        let edit = main.addSubmenu("Edit")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let window = main.addSubmenu("Window")
        window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize), keyEquivalent: "m")
        window.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom), keyEquivalent: "")
        window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose), keyEquivalent: "w")
        window.add("Show Window", run: showWindow)
        return main
    }
}
