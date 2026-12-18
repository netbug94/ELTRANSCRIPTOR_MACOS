import AVFAudio
import Foundation

/// Anything that can produce live PCM.
public protocol AudioSource: AnyObject, Sendable {
    func start(_ onBuffer: @escaping @Sendable (SourceAudio) -> Void) throws
    func stop()
}

/// A block of audio in the source's native format.
public struct SourceAudio: @unchecked Sendable {
    public let pcm: AVAudioPCMBuffer
    /// When its first sample was played or heard, in seconds on the system clock.
    public let time: Double

    public init(pcm: AVAudioPCMBuffer, time: Double = SourceAudio.now) {
        self.pcm = pcm
        self.time = time
    }

    public static var now: Double { AVAudioTime.seconds(forHostTime: mach_absolute_time()) }
}

/// Plays an audio file into the pipeline at real-time pace, silently (used by `--check FILE`).
public final class FileAudioSource: AudioSource, @unchecked Sendable {
    private let url: URL
    private let queue = DispatchQueue(label: "ElTranscriptor.file")
    private var stopped = false
    public var onEnd: (@Sendable () -> Void)?

    public init(url: URL) { self.url = url }

    public func start(_ onBuffer: @escaping @Sendable (SourceAudio) -> Void) throws {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        let frames = AVAudioFrameCount(format.sampleRate / 10)
        let audio = file
        let begin = SourceAudio.now
        queue.async { [self] in
            while !stopped, audio.framePosition < audio.length {
                let time = begin + Double(audio.framePosition) / format.sampleRate
                guard let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames),
                      (try? audio.read(into: pcm, frameCount: frames)) != nil, pcm.frameLength > 0 else { break }
                Thread.sleep(forTimeInterval: max(0, begin + Double(audio.framePosition) / format.sampleRate - SourceAudio.now))
                onBuffer(SourceAudio(pcm: pcm, time: time))
            }
            if !stopped { onEnd?() }
        }
    }

    public func stop() { stopped = true }
}

/// Downmixes and resamples audio to what the recognizer wants, and measures its level.
/// Not thread-safe; call from one serial queue.
struct AudioConditioner {
    let output: AVAudioFormat
    private var converter: AVAudioConverter?

    init(output: AVAudioFormat) { self.output = output }

    mutating func convert(_ input: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        if converter?.inputFormat != input.format {
            converter = AVAudioConverter(from: input.format, to: output)
            converter?.downmix = true
        }
        let capacity = AVAudioFrameCount(Double(input.frameLength) * output.sampleRate / input.format.sampleRate) + 64
        guard let converter, let out = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: capacity) else { return nil }
        nonisolated(unsafe) var fed = false
        nonisolated(unsafe) let input = input
        var error: NSError?
        let status = converter.convert(to: out, error: &error) { _, outStatus in
            if fed { outStatus.pointee = .noDataNow; return nil }
            fed = true
            outStatus.pointee = .haveData
            return input
        }
        return status != .error && out.frameLength > 0 ? out : nil
    }

    /// Loudest sample, 0...1. Exactly 0 means the system is handing us digital silence.
    static func peak(_ buffer: AVAudioPCMBuffer) -> Float {
        let n = Int(buffer.frameLength)
        if let data = buffer.floatChannelData {
            return (0..<n).reduce(0) { max($0, abs(data[0][$1])) }
        }
        if let data = buffer.int16ChannelData {
            return (0..<n).reduce(0) { max($0, abs(Float(data[0][$1]) / 32768)) }
        }
        return 0
    }
}
