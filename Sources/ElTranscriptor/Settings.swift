import Foundation

/// The choices, remembered between launches.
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

    /// Transcribe the microphone too, in its own box.
    static var microphone: Bool {
        get { defaults.bool(forKey: "microphone") }
        set { defaults.set(newValue, forKey: "microphone") }
    }

    /// What the user speaks; the spoken language of the audio unless picked.
    static var microphoneLanguage: String {
        get { defaults.string(forKey: "microphoneLanguage") ?? language }
        set { defaults.set(newValue, forKey: "microphoneLanguage") }
    }

    /// Mark who says what (Person 1, Person 2…).
    static var speakers: Bool {
        get { defaults.object(forKey: "speakers") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "speakers") }
    }

    /// Keep a file of every conversation on the Desktop.
    static var autoSave: Bool {
        get { defaults.bool(forKey: "autoSave") }
        set { defaults.set(newValue, forKey: "autoSave") }
    }

    /// Bundle ID of the one app to listen to; nil means all audio.
    static var sourceApp: String? {
        get { defaults.string(forKey: "sourceApp") }
        set { defaults.set(newValue, forKey: "sourceApp") }
    }
}
