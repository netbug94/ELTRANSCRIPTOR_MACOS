import AppKit
import CoreAudio
import Foundation

struct AudioProcess {
    let objectID: AudioObjectID
    let pid: pid_t
    let bundleID: String?
}

/// A user-facing app that has opened audio.
public struct AudioApp: Sendable, Hashable {
    public let name: String
    public let bundleID: String
}

public enum AudioProcessCatalog {
    static func allProcesses() throws -> [AudioProcess] {
        let ids = try AudioObject.getArray(AudioObjectID(kAudioObjectSystemObject),
                                           kAudioHardwarePropertyProcessObjectList,
                                           of: AudioObjectID.self, zero: 0)
        return ids.compactMap { id in
            guard let pid = try? AudioObject.get(id, kAudioProcessPropertyPID, initial: pid_t(0)) else { return nil }
            let bundle = (try? AudioObject.getString(id, kAudioProcessPropertyBundleID)) ?? nil
            return AudioProcess(objectID: id, pid: pid, bundleID: bundle)
        }
    }

    /// Browsers play audio from helper processes (Safari uses WebKit's).
    static func belongs(_ processBundleID: String?, to app: String) -> Bool {
        guard let processBundleID else { return false }
        if processBundleID == app || processBundleID.hasPrefix(app + ".") { return true }
        return app == "com.apple.Safari" && processBundleID.hasPrefix("com.apple.WebKit.")
    }

    /// Regular apps that currently have an audio client, by name.
    @MainActor
    public static func apps() -> [AudioApp] {
        let processes = (try? allProcesses()) ?? []
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.processIdentifier != getpid() }
            .compactMap { app -> AudioApp? in
                guard let bundle = app.bundleIdentifier,
                      processes.contains(where: { $0.pid == app.processIdentifier || belongs($0.bundleID, to: bundle) })
                else { return nil }
                return AudioApp(name: app.localizedName ?? bundle, bundleID: bundle)
            }
            .sorted { $0.name < $1.name }
    }
}
