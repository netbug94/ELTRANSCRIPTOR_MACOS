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
