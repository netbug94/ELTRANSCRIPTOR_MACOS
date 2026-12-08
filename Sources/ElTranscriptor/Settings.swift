import Foundation

/// The three choices, remembered between launches.
@MainActor
enum Settings {
    private static let defaults = UserDefaults.standard

    static var language: String {
        get { defaults.string(forKey: "language") ?? "en-US" }
        set { defaults.set(newValue, forKey: "language") }
    }

    /// Translation target ("es", "en", …); nil means no translation.
    static var target: String? {
        get { defaults.string(forKey: "target") }
        set { defaults.set(newValue, forKey: "target") }
    }

    /// Bundle ID of the one app to listen to; nil means all audio.
    static var sourceApp: String? {
        get { defaults.string(forKey: "sourceApp") }
        set { defaults.set(newValue, forKey: "sourceApp") }
    }
}
