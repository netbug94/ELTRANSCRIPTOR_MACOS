import AVFAudio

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

extension AVAudioFormat {
    /// What the voice and echo models work with.
    static let mono16k = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!
}

extension AVAudioPCMBuffer {
    /// The first channel of a floating-point buffer.
    var samples: [Float] {
        guard let data = floatChannelData else { return [] }
        return Array(UnsafeBufferPointer(start: data[0], count: Int(frameLength)))
    }
}
