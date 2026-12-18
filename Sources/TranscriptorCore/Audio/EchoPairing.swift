/// Finds what the Mac played at the time the microphone heard something. Pure value type.
struct EchoPairing {
    /// Microphone sound and what the Mac played at the same time, equally long.
    typealias Piece = (microphone: [Float], playback: [Float])

    private static let sampleRate = 16_000.0
    /// What the Mac plays is compared slightly early: the echo can only come after it.
    private static let lead = 0.03
    /// How much microphone sound to hold back for the Mac's sound belonging to it: plenty while that is
    /// arriving, little while the Mac is silent and may send nothing at all.
    private static let waitWhilePlaying = 1.0
    /// Longer than one block of `BlockCollector`, or the first moment of playback would come too late.
    private static let waitWhileSilent = 0.25

    private var heard = Timeline()
    private var played = Timeline()
    private var lastPlayed = -Double.infinity

    /// Adds sound that began at `time`. Returns the microphone sound whose counterpart has arrived, or will not
    /// arrive anymore.
    mutating func add(_ samples: [Float], toPlayback: Bool, at time: Double, now: Double) -> Piece? {
        if toPlayback {
            lastPlayed = now
            played.append(samples, at: Int((time - Self.lead) * Self.sampleRate))
        } else {
            heard.append(samples, at: Int(time * Self.sampleRate))
        }
        let wait = now - lastPlayed < 0.5 ? Self.waitWhilePlaying : Self.waitWhileSilent
        let end = min(heard.end, max(played.end, heard.end - Int(wait * Self.sampleRate)))
        guard end > heard.start else { return nil }
        let start = heard.start
        return (heard.take(from: start, to: end), played.take(from: start, to: end))
    }
}
