import Foundation
import TranscriptorCore

/// Keeps a Markdown file of the conversation up to date while it goes on. Clearing starts another file, so
/// what was saved stays.
@MainActor
final class AutoSave {
    static let desktopFolder = URL.desktopDirectory.appending(path: "El Transcriptor")

    /// nil: saved.
    var onResult: (Error?) -> Void = { _ in }
    var isOn = false {
        didSet { if isOn { save(askingForFolder: true) } }
    }

    private let folder: URL
    private let interval: Duration
    private let conversation: () -> (audio: Transcript, microphone: Transcript)
    /// Writing can take long: macOS may first ask the user to allow it.
    private let queue = DispatchQueue(label: "ElTranscriptor.autosave", qos: .utility)
    private var pending: Task<Void, Never>?

    private var file: ConversationFile
    private var started: Date?
    private var lastSaved = ""
    /// Lines before these are in an earlier file.
    private var firstLine = (audio: 0, microphone: 0)
    /// Kept here because the transcript drops them when translation is turned off.
    private var translations: [Int: String] = [:]

    init(folder: URL = desktopFolder, interval: Duration = .seconds(2),
         conversation: @escaping () -> (audio: Transcript, microphone: Transcript)) {
        self.folder = folder
        self.interval = interval
        self.conversation = conversation
        file = ConversationFile(folder: folder)
    }

    /// The conversation may have changed: save it soon.
    func changed() {
        guard isOn, pending == nil else { return }
        pending = Task {
            try? await Task.sleep(for: interval)
            pending = nil
            save()
        }
    }

    /// Call before text is cleared.
    func startNewFile() {
        if isOn {
            save()
            let (audio, microphone) = conversation()
            firstLine = (audio.nextID, microphone.nextID)
        }
        file = ConversationFile(folder: folder)
        started = nil
        lastSaved = ""
        translations = [:]
    }

    /// The app is about to quit.
    func finish() {
        save()
        // Not forever: macOS may still be asking for permission.
        let written = DispatchSemaphore(value: 0)
        queue.async { written.signal() }
        _ = written.wait(timeout: .now() + 2)
    }

    private func save(askingForFolder: Bool = false) {
        guard isOn else { return }
        var (audio, microphone) = { ($0.audio.lines, $0.microphone.lines) }(conversation())
        audio.removeAll { $0.id < firstLine.audio }
        microphone.removeAll { $0.id < firstLine.microphone }
        for i in audio.indices {
            if let translation = audio[i].translation { translations[audio[i].id] = translation }
            audio[i].translation = translations[audio[i].id]
        }
        let date = started ?? (audio + microphone).map(\.date).min()
        started = date
        let text = date.map { Conversation.markdown(audio: audio, microphone: microphone, started: $0) } ?? ""
        guard text != lastSaved || askingForFolder else { return }
        lastSaved = text
        queue.async { [file] in
            let result = Result { try file.write(text, started: date) }
            DispatchQueue.main.async { self.written(result, to: file) }
        }
    }

    private func written(_ result: Result<Void, Error>, to written: ConversationFile) {
        switch result {
        case .success:
            onResult(nil)
        case let .failure(error):
            // Try again at the next change.
            if written === file { lastSaved = "" }
            if isOn { onResult(error) }
        }
    }
}

/// The file of one conversation. Used only on the queue of `AutoSave`.
private final class ConversationFile: @unchecked Sendable {
    private let folder: URL
    private var url: URL?
    /// When this app last wrote it.
    private var saved: Date?

    init(folder: URL) { self.folder = folder }

    /// Without text this only makes sure that the folder is there and may be used.
    func write(_ text: String, started: Date?) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard !text.isEmpty, let started else { return }
        // Changed by someone else, who may have added notes: leave that file alone and go on in another.
        if let url, let changed = Self.changeDate(of: url), changed != saved { self.url = nil }
        let url = url ?? unusedURL(for: started)
        try Data(text.utf8).write(to: url, options: .atomic)
        self.url = url
        saved = Self.changeDate(of: url)
    }

    /// nil when there is no such file.
    private static func changeDate(of url: URL) -> Date? {
        try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date
    }

    private func unusedURL(for date: Date) -> URL {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd HH.mm"
        let name = format.string(from: date)
        var url = folder.appending(path: "\(name).md")
        var number = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appending(path: "\(name) (\(number)).md")
            number += 1
        }
        return url
    }
}
