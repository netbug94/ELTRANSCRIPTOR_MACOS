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
