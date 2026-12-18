import Foundation
import Testing
@testable import ElTranscriptor
@testable import TranscriptorCore

@MainActor @Suite struct AutoSaveTests {
    @MainActor private final class Call {
        var audio = Transcript(), microphone = Transcript(source: Conversation.microphoneName)
        let folder = FileManager.default.temporaryDirectory.appending(path: "AutoSaveTests-\(UUID().uuidString)")
        lazy var autoSave = AutoSave(folder: folder, interval: .milliseconds(50)) { [unowned self] in (audio, microphone) }

        deinit { try? FileManager.default.removeItem(at: folder) }

        /// Contents of the files, without their titles, oldest first.
        func files() throws -> [String] {
            try FileManager.default.contentsOfDirectory(atPath: folder.path).map {
                try String(contentsOf: folder.appending(path: $0), encoding: .utf8)
            }.map { $0.split(separator: "\n", omittingEmptySubsequences: false).dropFirst(2).joined(separator: "\n") }.sorted()
        }
    }

    private func at(_ seconds: Double) -> Date { Date(timeIntervalSince1970: seconds) }

    /// Waits for something that happens in the background; fails after five seconds.
    private func until(_ condition: () throws -> Bool, at location: SourceLocation = #_sourceLocation) async throws {
        for _ in 0..<250 {
            if (try? condition()) == true { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(try condition(), sourceLocation: location)
    }

    @Test func theFileFollowsTheConversation() async throws {
        let call = Call()
        call.autoSave.isOn = true
        call.audio.commit("Hello.", speaker: 0, at: at(1))
        call.audio.setLive("not finished")
        call.autoSave.changed()
        try await until { try call.files() == ["**Person 1:** Hello.\n"] }
        call.microphone.commit("Hi there.", at: at(2))
        call.audio.setTranslation("Hola.", for: call.audio.lines[0].id)
        call.autoSave.changed()
        let both = ["**Person 1:** Hello.\n\n> Hola.\n\n**Mic input:** Hi there.\n"]
        try await until { try call.files() == both }
        // Turning translation off takes nothing away from the file.
        call.audio.removeTranslations()
        call.autoSave.finish()
        #expect(try call.files() == both)
    }

    @Test func clearingStartsAnotherFile() throws {
        let call = Call()
        call.autoSave.isOn = true
        call.audio.commit("A one.", speaker: 0, at: at(1))
        call.microphone.commit("A two.", at: at(2))
        call.autoSave.startNewFile()
        call.audio.clear()
        call.audio.commit("B three.", speaker: 0, at: at(3))
        call.autoSave.finish()
        // The microphone was not cleared, but what it said is already in the first file.
        #expect(try call.files() == ["**Person 1:** A one.\n\n**Mic input:** A two.\n", "**Person 1:** B three.\n"])
    }

    @Test func clearingWhileOffKeepsTheEarlierFile() throws {
        let call = Call()
        call.autoSave.isOn = true
        call.audio.commit("First.", speaker: 0, at: at(1))
        call.autoSave.finish()
        call.autoSave.isOn = false
        call.autoSave.startNewFile()
        call.audio.clear()
        call.audio.commit("Second.", speaker: 0, at: at(1))
        call.autoSave.finish()
        #expect(try call.files().count == 1)
        call.autoSave.isOn = true
        call.autoSave.finish()
        #expect(try call.files() == ["**Person 1:** First.\n", "**Person 1:** Second.\n"])
    }

    /// Someone opened the file during the call and added notes.
    @Test func whatTheUserWroteIntoTheFileIsKept() async throws {
        let call = Call()
        call.autoSave.isOn = true
        call.audio.commit("Hello.", speaker: 0, at: at(1))
        call.autoSave.finish()
        let name = try #require(try FileManager.default.contentsOfDirectory(atPath: call.folder.path).first)
        try await Task.sleep(for: .milliseconds(20))
        try Data("# Title\n\nMy notes\n".utf8).write(to: call.folder.appending(path: name))
        call.audio.commit("Bye.", speaker: 0, at: at(2))
        call.autoSave.finish()
        call.audio.commit("Really.", speaker: 0, at: at(3))
        call.autoSave.finish()
        #expect(try call.files() == ["**Person 1:** Hello. Bye. Really.\n", "My notes\n"])
    }

    @Test func aFailureIsReportedAndTriedAgain() async throws {
        let call = Call()
        // A file where the folder should be.
        try Data().write(to: call.folder)
        var failures = 0, successes = 0
        call.autoSave.onResult = { if $0 == nil { successes += 1 } else { failures += 1 } }
        call.autoSave.isOn = true
        try await until { failures == 1 }
        call.audio.commit("Hello.", speaker: 0, at: at(1))
        call.autoSave.changed()
        try await until { failures == 2 }
        #expect(successes == 0)
        try FileManager.default.removeItem(at: call.folder)
        call.autoSave.changed()
        try await until { successes == 1 }
        #expect(try call.files() == ["**Person 1:** Hello.\n"])
    }
}
