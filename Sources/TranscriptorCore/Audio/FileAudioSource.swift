import AVFAudio
import Foundation
import Synchronization

/// Plays an audio file into the pipeline at real-time pace, silently (used by `--check FILE`).
public final class FileAudioSource: AudioSource, @unchecked Sendable {
    private let url: URL
    private let queue = DispatchQueue(label: "ElTranscriptor.file")
    private let stopped = Mutex(false)
    public var onEnd: (@Sendable () -> Void)?

    public init(url: URL) { self.url = url }

    public func start(_ onBuffer: @escaping @Sendable (SourceAudio) -> Void) throws {
        let audio = try AVAudioFile(forReading: url)
        let format = audio.processingFormat
        let frames = AVAudioFrameCount(format.sampleRate / 10)
        let begin = SourceAudio.now
        queue.async { [self] in
            while !isStopped, audio.framePosition < audio.length {
                let time = begin + Double(audio.framePosition) / format.sampleRate
                guard let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames),
                      (try? audio.read(into: pcm, frameCount: frames)) != nil, pcm.frameLength > 0 else { break }
                Thread.sleep(forTimeInterval: max(0, begin + Double(audio.framePosition) / format.sampleRate - SourceAudio.now))
                onBuffer(SourceAudio(pcm: pcm, time: time))
            }
            if !isStopped { onEnd?() }
        }
    }

    public func stop() { stopped.withLock { $0 = true } }

    private var isStopped: Bool { stopped.withLock { $0 } }
}
