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
    private static let sampleRate = AVAudioFormat.mono16k.sampleRate
    /// The model is the most expensive part of the app. It rests once the Mac has been silent this long,
    /// when no echo can be left in the room.
    private static let restAfter = 2.0
    /// Playback quieter than this (-70 dB) leaves no echo.
    private static let silence: Float = 0.0003

    private let microphone: AudioSource
    private let playback: AudioSource
    private let remover: EchoRemover
    private let queue = DispatchQueue(label: "ElTranscriptor.echo", qos: .userInitiated)
    private var microphoneConditioner = AudioConditioner(output: .mono16k)
    private var playbackConditioner = AudioConditioner(output: .mono16k)
    private var pairing = EchoPairing()
    private var output: AsyncStream<EchoPairing.Piece>.Continuation?

    public init(microphone: AudioSource = MicrophoneSource(), playback: AudioSource = ProcessTapSource(target: .systemWide),
                remover: EchoRemover) {
        self.microphone = microphone
        self.playback = playback
        self.remover = remover
    }

    public func start(_ onBuffer: @escaping @Sendable (SourceAudio) -> Void) throws {
        let (pieces, output) = AsyncStream<EchoPairing.Piece>.makeStream()
        queue.sync { self.output = output }
        Task { [remover] in
            var stream: LocalVqeStream?
            var gate = ResidueGate()
            var silentFor = Double.infinity
            for await piece in pieces {
                let silent = !piece.playback.contains { abs($0) > Self.silence }
                silentFor = silent ? silentFor + Double(piece.playback.count) / Self.sampleRate : 0
                var clean = piece.microphone
                do {
                    if silentFor < Self.restAfter {
                        if stream == nil { stream = await remover.makeStream() }
                        if let stream { clean = try await stream.enhance(mic: piece.microphone, reference: piece.playback) }
                    } else if let resting = stream {
                        // It still holds the last moments.
                        stream = nil
                        clean = try await resting.flush() + piece.microphone
                    }
                } catch {
                    // Whatever the model held is lost, so the gate has to start over too.
                    stream = nil
                    gate = ResidueGate()
                }
                if let buffer = Self.buffer(gate.filter(clean, original: piece.microphone)) { onBuffer(SourceAudio(pcm: buffer)) }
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
        if let piece = pairing.add(samples, toPlayback: toPlayback, at: audio.time, now: SourceAudio.now) { output?.yield(piece) }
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
