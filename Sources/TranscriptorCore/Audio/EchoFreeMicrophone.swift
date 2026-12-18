import AVFAudio
import FluidAudio
import Foundation

/// The model that subtracts what the Mac plays from what the microphone hears. Loaded once and
/// shared by every run. Only this file knows about it.
public final class EchoRemover: @unchecked Sendable {
    private let lock = NSLock()
    private var manager: LocalVqeManager?

    public init() {}

    /// Loads the model, downloading it the first time (about 20 MB).
    public func prepare() async throws {
        guard lock.withLock({ manager == nil }) else { return }
        let loaded = try await LocalVqeManager(config: LocalVqeConfig(variant: .v13, chunk: .batch256ms))
        lock.withLock { manager = loaded }
    }

    fileprivate func makeStream() async -> LocalVqeStream? {
        guard let manager = lock.withLock({ manager }) else { return nil }
        return try? await manager.makeStream()
    }
}

/// A microphone that does not hear the Mac's own loudspeakers. Until the model is loaded, or if
/// something fails, it passes the microphone through unchanged.
public final class EchoFreeMicrophone: AudioSource, @unchecked Sendable {
    /// Microphone sound and what the Mac played at the same time, equally long.
    private typealias Piece = (microphone: [Float], playback: [Float])

    private static let sampleRate = AVAudioFormat.mono16k.sampleRate
    /// What the Mac plays is compared slightly early: the echo can only come after it.
    private static let lead = 0.03
    /// How much microphone sound to hold back for the Mac's sound belonging to it: plenty while that is
    /// arriving, little while the Mac is silent and may send nothing at all.
    private static let waitWhilePlaying = 1.0
    private static let waitWhileSilent = 0.1

    private let microphone: AudioSource
    private let playback: AudioSource
    private let remover: EchoRemover
    private let queue = DispatchQueue(label: "ElTranscriptor.echo", qos: .userInitiated)
    private var microphoneConditioner = AudioConditioner(output: .mono16k)
    private var playbackConditioner = AudioConditioner(output: .mono16k)
    private var heard = Timeline()
    private var played = Timeline()
    private var lastPlayed = -Double.infinity
    private var output: AsyncStream<Piece>.Continuation?

    public init(microphone: AudioSource = MicrophoneSource(), playback: AudioSource = ProcessTapSource(target: .systemWide),
                remover: EchoRemover) {
        self.microphone = microphone
        self.playback = playback
        self.remover = remover
    }

    public func start(_ onBuffer: @escaping @Sendable (SourceAudio) -> Void) throws {
        let (pieces, output) = AsyncStream<Piece>.makeStream()
        queue.sync { self.output = output }
        Task { [remover] in
            var stream: LocalVqeStream?
            var gate = ResidueGate()
            for await piece in pieces {
                if stream == nil { stream = await remover.makeStream() }
                var clean = piece.microphone
                if let stream, let result = try? await stream.enhance(mic: piece.microphone, reference: piece.playback) {
                    clean = gate.filter(result, original: piece.microphone)
                }
                if let buffer = Self.buffer(clean) { onBuffer(SourceAudio(pcm: buffer)) }
            }
        }
        // Without it there is nothing to subtract, but the microphone still works.
        try? playback.start { [weak self, queue] audio in
            queue.async { [weak self] in self?.add(audio, toPlayback: true) }
        }
        do {
            try microphone.start { [weak self, queue] audio in
                queue.async { [weak self] in self?.add(audio, toPlayback: false) }
            }
        } catch {
            stop()
            throw error
        }
    }

    public func stop() {
        microphone.stop()
        playback.stop()
        queue.sync {
            output?.finish()
            output = nil
        }
    }

    private func add(_ audio: SourceAudio, toPlayback: Bool) {
        let buffer = toPlayback ? playbackConditioner.convert(audio.pcm) : microphoneConditioner.convert(audio.pcm)
        guard let samples = buffer?.samples else { return }
        if toPlayback {
            lastPlayed = SourceAudio.now
            played.append(samples, at: Int((audio.time - Self.lead) * Self.sampleRate))
        } else {
            heard.append(samples, at: Int(audio.time * Self.sampleRate))
        }
        pair()
    }

    /// Sends on the microphone sound whose counterpart has arrived, or will not arrive anymore.
    private func pair() {
        let wait = SourceAudio.now - lastPlayed < 0.5 ? Self.waitWhilePlaying : Self.waitWhileSilent
        let end = min(heard.end, max(played.end, heard.end - Int(wait * Self.sampleRate)))
        guard end > heard.start else { return }
        let start = heard.start
        output?.yield((heard.take(from: start, to: end), played.take(from: start, to: end)))
    }

    private static func buffer(_ samples: [Float]) -> AVAudioPCMBuffer? {
        guard !samples.isEmpty,
              let buffer = AVAudioPCMBuffer(pcmFormat: .mono16k, frameCapacity: AVAudioFrameCount(samples.count))
        else { return nil }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        buffer.floatChannelData![0].update(from: samples, count: samples.count)
        return buffer
    }
}
