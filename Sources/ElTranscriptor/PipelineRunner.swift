import Foundation
import TranscriptorCore

/// Runs one pipeline at a time. Starting again first stops the previous one and waits for its last words.
@MainActor
final class PipelineRunner {
    private let onEvent: (TranscriptionPipeline.Event) -> Void
    private let onFailure: (Error) -> Void
    private var pipeline: TranscriptionPipeline?
    private var task: Task<Void, Never>?
    /// Counts the restarts, to recognize a run that has been replaced.
    private var generation = 0

    init(onEvent: @escaping (TranscriptionPipeline.Event) -> Void, onFailure: @escaping (Error) -> Void) {
        self.onEvent = onEvent
        self.onFailure = onFailure
    }

    /// `stopped` is called once the previous pipeline has sent everything. Then `make` provides the next one;
    /// nil just stops.
    func restart(stopped: @escaping () -> Void, make: @escaping () async throws -> TranscriptionPipeline?) {
        generation += 1
        let current = generation
        let previous = (pipeline: pipeline, task: task)
        pipeline = nil
        task = Task {
            await previous.pipeline?.stop()
            await previous.task?.value
            stopped()
            guard current == generation else { return }
            do {
                guard let next = try await make(), current == generation else { return }
                pipeline = next
                try await next.run { event in
                    DispatchQueue.main.async { self.forward(event, from: current) }
                }
            } catch {
                if current == generation { onFailure(error) }
            }
        }
    }

    private func forward(_ event: TranscriptionPipeline.Event, from run: Int) {
        switch event {
        case .partial, .final:
            // The last words of a pipeline that is stopping still count; `restart` waits for them.
            onEvent(event)
        case .downloading, .listening:
            if run == generation { onEvent(event) }
        }
    }
}
