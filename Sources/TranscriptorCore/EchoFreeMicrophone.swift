import AVFAudio
import FluidAudio
import Foundation

/// The model that subtracts what the Mac plays from what the microphone hears. Loaded once and
/// shared by every run. The only file that knows about it.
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
    private static let sampleRate = 16_000.0
    private static let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1,
                                              interleaved: false)!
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
    private var microphoneConditioner = AudioConditioner(output: format)
    private var playbackConditioner = AudioConditioner(output: format)
    private var heard = Timeline()
    private var played = Timeline()
    private var lastPlayed = -Double.infinity
    private var output: AsyncStream<(microphone: [Float], playback: [Float])>.Continuation?

    public init(microphone: AudioSource = MicrophoneSource(), playback: AudioSource = ProcessTapSource(target: .systemWide),
                remover: EchoRemover) {
        self.microphone = microphone
        self.playback = playback
        self.remover = remover
    }

    public func start(_ onBuffer: @escaping @Sendable (SourceAudio) -> Void) throws {
        let (pieces, output) = AsyncStream<(microphone: [Float], playback: [Float])>.makeStream()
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
        guard let buffer, let data = buffer.floatChannelData else { return }
        let samples = Array(UnsafeBufferPointer(start: data[0], count: Int(buffer.frameLength)))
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
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)) else { return nil }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        buffer.floatChannelData![0].update(from: samples, count: samples.count)
        return buffer
    }
}

/// Mutes the faint scraps of echo that subtraction leaves. They cannot be heard, but the recognizer turns
/// faint speech up and would still make words of it.
struct ResidueGate {
    private static let hop = 256
    /// Quieter than the original by this factor (25 dB): nearly all of it was echo.
    private static let ratio: Float = 0.056
    /// Nobody speaks into a microphone this quietly (-65 dB).
    private static let floor: Float = 0.00056
    /// Hops kept around speech, about 0.2 s, so words keep their soft beginnings and ends.
    private static let margin = 12

    private var cleaned: [Float] = []
    private var original: [Float] = []
    private var held: [[Float]] = []
    private var open = 0

    /// `new` continues the cleaned sound and `original` the sound it was made from; they may differ in
    /// length. Returns what is ready, `margin` hops late.
    mutating func filter(_ new: [Float], original newOriginal: [Float]) -> [Float] {
        cleaned += new
        original += newOriginal
        var out: [Float] = []
        var at = 0
        while at + Self.hop <= min(cleaned.count, original.count) {
            let piece = Array(cleaned[at..<(at + Self.hop)])
            let level = Self.level(piece[...])
            if level > Self.floor, level > Self.ratio * Self.level(original[at..<(at + Self.hop)]) {
                open = 2 * Self.margin + 1
            }
            held.append(piece)
            if held.count > Self.margin {
                let ready = held.removeFirst()
                out += open > 0 ? ready : [Float](repeating: 0, count: Self.hop)
            }
            open = max(0, open - 1)
            at += Self.hop
        }
        cleaned.removeFirst(at)
        original.removeFirst(at)
        return out
    }

    private static func level(_ samples: ArraySlice<Float>) -> Float {
        (samples.reduce(0) { $0 + $1 * $1 } / Float(samples.count)).squareRoot()
    }
}

/// Sound placed on the system clock, counted in samples. Gaps are silence.
struct Timeline {
    private var samples: [Float] = []
    private(set) var start = 0
    var end: Int { start + samples.count }

    /// Clock readings wobble; less than 5 ms is not a gap.
    private static let tolerance = 80
    private static let longestGap = 16_000

    mutating func append(_ new: [Float], at position: Int) {
        let gap = position - end
        if gap > Self.longestGap || gap < -Self.longestGap {
            samples = new
            start = position
        } else if gap > Self.tolerance {
            samples += [Float](repeating: 0, count: gap)
            samples += new
        } else if gap < -Self.tolerance {
            samples += new.dropFirst(-gap)
        } else {
            samples += new
        }
    }

    /// Removes and returns a stretch, with silence for what is missing; everything before it is dropped.
    mutating func take(from first: Int, to last: Int) -> [Float] {
        var out = [Float](repeating: 0, count: last - first)
        let a = max(first, start), b = min(last, end)
        if a < b { out.replaceSubrange((a - first)..<(b - first), with: samples[(a - start)..<(b - start)]) }
        if last >= end {
            samples = []
            start = last
        } else if last > start {
            samples.removeFirst(last - start)
            start = last
        }
        return out
    }
}
