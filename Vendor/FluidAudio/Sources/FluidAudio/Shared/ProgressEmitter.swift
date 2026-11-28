import Foundation

/// How far a long transcription has got. KeyBored's change (VENDORING.md): upstream reports a
/// bare `Double` that stops at the last window, so the seam-gap repair after it, which can be a
/// third of the run, could not be followed.
public enum TranscriptionProgress: Sendable, Equatable {
    /// The fraction, 0–1, of the audio whose windows have been handed to the decoder.
    case windows(Double)
    /// Every window is decoded; `done` of the `of` seam-gap probes found so far are re-decoded.
    /// A later repair pass can find more, so `of` can grow.
    case seamRepair(done: Int, of: Int)
}

actor ProgressEmitter {
    private var continuation: AsyncThrowingStream<TranscriptionProgress, Error>.Continuation?
    private var streamStorage: AsyncThrowingStream<TranscriptionProgress, Error>?
    private var isActive = false

    init() {}

    func ensureSession() -> AsyncThrowingStream<TranscriptionProgress, Error> {
        if let stream = streamStorage {
            return stream
        }
        return startSession()
    }

    func report(progress: TranscriptionProgress) {
        guard isActive else { return }
        switch progress {
        case .windows(let fraction):
            continuation?.yield(.windows(min(max(fraction, 0.0), 1.0)))
        case .seamRepair:
            continuation?.yield(progress)
        }
    }

    /// The stream ending is the end of the run. Upstream yielded `1.0` first, which after the repair
    /// would read as the windows starting over.
    func finishSession() {
        guard isActive else { return }

        continuation?.finish()
        reset()
    }

    func failSession(_ error: Error) {
        continuation?.finish(throwing: error)
        reset()
    }

    private func startSession() -> AsyncThrowingStream<TranscriptionProgress, Error> {
        if let stream = streamStorage {
            return stream
        }

        let (stream, continuation) = AsyncThrowingStream<TranscriptionProgress, Error>.makeStream()
        self.streamStorage = stream
        self.continuation = continuation
        self.isActive = true

        continuation.yield(.windows(0.0))
        return stream
    }

    private func reset() {
        continuation = nil
        streamStorage = nil
        isActive = false
    }
}
