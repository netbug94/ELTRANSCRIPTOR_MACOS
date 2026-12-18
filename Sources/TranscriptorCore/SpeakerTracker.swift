import AVFAudio
import CoreML
import FluidAudio
import Foundation

/// Tells voices apart on this Mac. It outlives the pipelines, so a voice keeps its number through
/// a pause or a change of headphones. The only file that knows about the voice model.
public final class SpeakerTracker: @unchecked Sendable {
    private static let config = Nemotron3Config.low
    private static let sampleRate = 16_000.0
    private static let samplesPerFrame = 160
    /// Audio kept while the model is still loading.
    private static let maxBacklog = 60 * 16_000

    private let queue = DispatchQueue(label: "ElTranscriptor.speakers", qos: .userInitiated)
    private var diarizer: Nemotron3Diarizer?
    private var activity = SpeakerActivity()
    private var conditioner: AudioConditioner?
    private var backlog: [Float] = []
    /// All samples ever received, and how many the current run started after.
    private var received = 0
    private var runStart = 0
    private var lastSpeaker: Int?

    public init() {}

    /// Loads the voice model, downloading it the first time (about 200 MB).
    public func prepare(downloading: @escaping @Sendable (Double) -> Void) async throws {
        let models = try await Nemotron3Models.loadFromHuggingFace(
            config: Self.config, computeUnits: .cpuAndNeuralEngine) { downloading($0.fractionCompleted) }
        nonisolated(unsafe) let diarizer = Nemotron3Diarizer(config: Self.config, models: models)
        queue.async { [self] in
            self.diarizer = diarizer
            // The model starts counting at the first sample it gets.
            activity.skip(to: (received - backlog.count) / Self.samplesPerFrame)
            let waiting = backlog
            backlog = []
            feed(waiting)
        }
    }

    /// Forget every voice.
    public func reset() {
        queue.async { [self] in
            diarizer?.reset()
            backlog = []
            lastSpeaker = nil
            activity.skip(to: received / Self.samplesPerFrame)
        }
    }

    /// A pipeline starts: its time 0 is now.
    func beginRun() {
        queue.sync {
            conditioner = AudioFormatCache.mono16k.map { AudioConditioner(output: $0) }
            runStart = received
        }
    }

    func append(_ audio: SourceAudio) {
        queue.async { [self] in
            guard let buffer = conditioner?.convert(audio.pcm), let data = buffer.floatChannelData else { return }
            let samples = Array(UnsafeBufferPointer(start: data[0], count: Int(buffer.frameLength)))
            received += samples.count
            feed(samples)
        }
    }

    /// The pipeline has ended: silence pushes its last words through the model.
    func endRun() async {
        await withCheckedContinuation { done in
            queue.async { [self] in
                if diarizer != nil {
                    let silence = [Float](repeating: 0, count: Int((Self.config.latencySeconds + Self.config.chunkSeconds) * Self.sampleRate))
                    received += silence.count
                    feed(silence)
                }
                done.resume()
            }
        }
    }

    /// Who said these words. nil while the model has not heard that far yet, unless `force`.
    func pieces(of words: [TimedWord], force: Bool) -> [SpeakerAttribution.Piece]? {
        queue.sync {
            let offset = Double(runStart) / Self.sampleRate
            let end = (words.last?.end ?? 0) + offset
            guard force || Double(activity.endFrame) / SpeakerActivity.framesPerSecond >= end else { return nil }
            let pieces = SpeakerAttribution.pieces(of: words, previous: lastSpeaker) {
                activity.scores(from: $0 + offset, to: $1 + offset)
            }
            if let speaker = pieces.last?.speaker { lastSpeaker = speaker }
            return pieces
        }
    }

    private func feed(_ samples: [Float]) {
        guard let diarizer else {
            backlog += samples
            if backlog.count > 2 * Self.maxBacklog { backlog.removeFirst(backlog.count - Self.maxBacklog) }
            return
        }
        diarizer.appendAudio(samples)
        do {
            for chunk in try diarizer.processBufferedAudio() { activity.append(chunk.probabilities) }
        } catch {
            // Start over from here; the words in between stay without a speaker.
            diarizer.reset()
            activity.skip(to: received / Self.samplesPerFrame)
        }
    }
}

private enum AudioFormatCache {
    static var mono16k: AVAudioFormat? {
        AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)
    }
}
