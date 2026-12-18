import AVFAudio

/// Joins the small blocks the system delivers into blocks of about a tenth of a second. Not thread-safe.
struct BlockCollector {
    private static let seconds = 0.1

    private let format: AVAudioFormat
    private let bytesPerFrame: Int
    private var block: AVAudioPCMBuffer?
    private var start = 0.0

    init(format: AVAudioFormat) {
        self.format = format
        bytesPerFrame = Int(format.streamDescription.pointee.mBytesPerFrame)
    }

    /// Adds interleaved or one-channel sound that was played at `time`, and sends what is complete.
    mutating func add(_ data: UnsafeRawPointer, bytes: Int, at time: Double, _ send: (SourceAudio) -> Void) {
        let frames = bytes / bytesPerFrame
        if let block {
            let expected = start + Double(block.frameLength) / format.sampleRate
            // After a pause the rest of the old block goes first, with its own time.
            if abs(time - expected) > 0.02 || Int(block.frameLength) + frames > Int(block.frameCapacity) { flush(send) }
        }
        if block == nil {
            let capacity = max(frames, Int(format.sampleRate * Self.seconds))
            block = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(capacity))
            start = time
        }
        guard let block, let destination = block.mutableAudioBufferList.pointee.mBuffers.mData else { return }
        memcpy(destination + Int(block.frameLength) * bytesPerFrame, data, frames * bytesPerFrame)
        block.frameLength += AVAudioFrameCount(frames)
        if Int(block.frameLength) + frames > Int(block.frameCapacity) { flush(send) }
    }

    private mutating func flush(_ send: (SourceAudio) -> Void) {
        if let block { send(SourceAudio(pcm: block, time: start)) }
        block = nil
    }
}
