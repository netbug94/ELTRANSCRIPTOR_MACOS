import AVFAudio
import Foundation

/// Captures the default microphone. Needs the Microphone permission. Follows along when another
/// microphone becomes the default.
public final class MicrophoneSource: AudioSource, @unchecked Sendable {
    private let queue = DispatchQueue(label: "ElTranscriptor.microphone", qos: .userInteractive)
    private var engine: AVAudioEngine?
    private var observer: NSObjectProtocol?
    private var stopped = false

    public init() {}

    deinit { engine?.stop() }

    public func start(_ onBuffer: @escaping @Sendable (SourceAudio) -> Void) throws {
        try queue.sync { try begin(onBuffer) }
    }

    public func stop() {
        queue.sync {
            stopped = true
            end()
        }
    }

    private func begin(_ onBuffer: @escaping @Sendable (SourceAudio) -> Void) throws {
        guard !stopped else { return }
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        // Installing a tap without a working microphone would crash.
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw RecognizerError(message: "No microphone was found.")
        }
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { @Sendable pcm, time in
            onBuffer(SourceAudio(pcm: pcm, time: time.isHostTimeValid
                ? AVAudioTime.seconds(forHostTime: time.hostTime) : SourceAudio.now))
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw error
        }
        self.engine = engine
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange,
                                                          object: engine, queue: nil) { [weak self, queue] _ in
            // The engine must not be torn down from inside its own notification.
            queue.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.restart(onBuffer, attemptsLeft: 10) }
        }
    }

    private func restart(_ onBuffer: @escaping @Sendable (SourceAudio) -> Void, attemptsLeft: Int) {
        guard !stopped else { return }
        end()
        do {
            try begin(onBuffer)
        } catch {
            // A headset can take a few seconds to become usable.
            guard attemptsLeft > 0 else { return }
            queue.asyncAfter(deadline: .now() + 1) { [weak self] in
                self?.restart(onBuffer, attemptsLeft: attemptsLeft - 1)
            }
        }
    }

    private func end() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
    }
}
