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

    init(pcm: AVAudioPCMBuffer, time: Double = SourceAudio.now) {
        self.pcm = pcm
        self.time = time
    }

    /// `hostTime` is nil when the system did not say; then it counts as heard now.
    init(pcm: AVAudioPCMBuffer, hostTime: UInt64?) {
        self.init(pcm: pcm, time: hostTime.map(AVAudioTime.seconds(forHostTime:)) ?? Self.now)
    }

    static var now: Double { AVAudioTime.seconds(forHostTime: mach_absolute_time()) }
}
