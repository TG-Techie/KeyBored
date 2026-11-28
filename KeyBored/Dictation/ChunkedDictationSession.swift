// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md Appendix A.91 — the transcription pipeline and why the re-decode is windowed.
//   DictationEngine.swift — the DictationSession protocol this satisfies.
//   SegmentConfirmation.swift — the pure rule that turns overlapping decodes into a growing
//   transcript and a resume point.

import AVFoundation
import Foundation

/// A live session for an engine that transcribes a buffer rather than a stream.
///
/// **Apple's `SpeechTranscriber` is a true stream; WhisperKit and Parakeet are not.** They take a
/// block of audio and return its text, so to fill the field while the person is still talking this
/// accumulates the captured samples and re-transcribes on an interval, emitting what it has each
/// time. The keyboard's `TranscriptFollower` diffs against what it already inserted, so re-sending
/// the full text each interval only edits the tail that changed rather than rewriting the field.
///
/// **The re-decode is windowed, not over the whole run.** Re-decoding the entire recording every
/// interval made both the cost and Whisper's own repetition compound with the length of a
/// dictation. Instead each decode resumes at `SegmentConfirmation.resumeAt` — the end of the last
/// confirmed segment — passed to the engine (WhisperKit's `clipTimestamps`), so only the new,
/// unconfirmed audio is processed. The confirmation rule is a pure value in `SegmentConfirmation`;
/// this session only drives it and emits the text it assembles.
///
/// **Everything it produces is `volatile` until `finish()`**, because an unconfirmed word can still
/// change; the final decode is emitted as `settled`. That is the honest split for these engines: the
/// grey text on the Dictation screen may still change, and it does. The windowing is invisible from
/// outside — the transcript contract is unchanged — which is what keeps it off the follower.
///
/// **A file gets no preview at all, and its text is laid out in paragraphs.** Its audio is appended
/// as fast as it can be read and `finish()` follows at once, so an interval decode in between would
/// only decode part of the recording and then make the final decode wait for it; the only decode is
/// the final one. Its transcript is read on a screen of its own, so the final text breaks where the
/// speaker paused at the end of a sentence (`Paragraphs`). Both follow from `DictationInput`.
/// SPEC.md A.110.
final class ChunkedDictationSession: DictationSession, @unchecked Sendable {
  let updates: AsyncStream<DictationUpdate>
  private let continuation: AsyncStream<DictationUpdate>.Continuation
  let progress: AsyncStream<DecodeProgress>
  private let progressContinuation: AsyncStream<DecodeProgress>.Continuation

  /// Transcribes the captured mono samples from `resumeAt` seconds onward and returns the decoded
  /// segments, with times absolute to the start of the recording. The engine supplies this; the
  /// session knows nothing of which model or framework runs it. An engine that cannot resume part
  /// way ignores `resumeAt` and returns from the start, which the confirmation degrades to a
  /// whole-run decode — correct, just not windowed.
  ///
  /// `progress` is told how far the decode has got, as often as the engine can say. Only the final
  /// decode's reports reach the session's `progress`: nobody waits on a preview.
  typealias Transcribe = @Sendable (
    _ samples: [Float],
    _ resumeAt: TimeInterval,
    _ progress: @escaping @Sendable (DecodeProgress) -> Void,
  ) async throws -> [DecodedSegment]
  private let transcribe: Transcribe

  private let lock = NSLock()
  private var samples: [Float] = []
  private var finished = false
  private var confirmation = SegmentConfirmation()
  private var loop: Task<Void, Never>?
  private let input: DictationInput

  let decodedCountsTheWholeRun: Bool

  /// `decodedCountsTheWholeRun` is false for an engine whose `.reached` readings stop short of work
  /// it still has to do; see `DictationSession`.
  init(
    input: DictationInput,
    decodedCountsTheWholeRun: Bool = true,
    transcribe: @escaping Transcribe,
  ) {
    self.transcribe = transcribe
    self.input = input
    self.decodedCountsTheWholeRun = decodedCountsTheWholeRun
    (updates, continuation) = AsyncStream<DictationUpdate>.makeStream()
    // Only the latest reading matters to a progress bar.
    (progress, progressContinuation) = AsyncStream<DecodeProgress>.makeStream(
      bufferingPolicy: .bufferingNewest(1))
    if let interval = input.previewInterval {
      loop = Task { [weak self] in await self?.run(every: interval) }
    }
  }

  /// Called on the audio thread: copy the buffer's first channel and append it. Cheap, no
  /// transcription here.
  func append(_ buffer: AVAudioPCMBuffer) {
    guard let channel = buffer.floatChannelData else { return }
    let frames = Int(buffer.frameLength)
    guard frames > 0 else { return }
    let chunk = Array(UnsafeBufferPointer(start: channel[0], count: frames))
    lock.withLock { samples.append(contentsOf: chunk) }
  }

  private func snapshot() -> (samples: [Float], resumeAt: TimeInterval, done: Bool) {
    lock.withLock { (samples, confirmation.resumeAt, finished) }
  }

  private func run(every interval: Duration) async {
    while !Task.isCancelled {
      try? await Task.sleep(for: interval)
      let (current, resumeAt, done) = snapshot()
      if done { return }
      guard !current.isEmpty else { continue }
      // The decode runs outside the lock — it is the slow part — then the result is folded back in
      // under the lock, so `confirmation` is only ever touched while holding it.
      if let segments = try? await transcribe(current, resumeAt, { _ in }), !Task.isCancelled {
        let text = lock.withLock { () -> String in
          confirmation.ingest(segments)
          return confirmation.text
        }
        continuation.yield(DictationUpdate(settled: "", volatile: text))
      }
    }
  }

  func finish() async throws -> String {
    let resumeAt = lock.withLock { () -> TimeInterval in
      finished = true
      return confirmation.resumeAt
    }
    loop?.cancel()
    // Wait for the running decode to finish before the final one, so the two never fold into
    // `confirmation` at once. `run` returns as soon as it sees `finished` after its current pass.
    await loop?.value
    let current = lock.withLock { samples }
    let reporting = progressContinuation
    var failure: Error?
    var segments: [DecodedSegment] = []
    if !current.isEmpty {
      do {
        segments = try await transcribe(current, resumeAt, { reporting.yield($0) })
      } catch {
        failure = error
      }
    }
    let breaksIntoParagraphs = input.breaksIntoParagraphs
    let text = lock.withLock { () -> String in
      confirmation.finalize(segments)
      return breaksIntoParagraphs ? Paragraphs.text(of: confirmation.segments) : confirmation.text
    }
    progressContinuation.finish()
    // **A failed final decode loses only what it would have added.** A dictation keeps the words
    // its previews confirmed, which are already in the field. A file has no previews, so it has
    // nothing to keep and the failure is the answer: returning empty text would tell the person the
    // recording has no speech in it.
    if let failure, text.isEmpty || failure is CancellationError {
      continuation.finish()
      throw failure is CancellationError ? failure : DictationEngineError.decodeFailed(failure)
    }
    continuation.yield(DictationUpdate(settled: text, volatile: ""))
    continuation.finish()
    return text
  }

  func cancel() async {
    lock.withLock { finished = true }
    loop?.cancel()
    progressContinuation.finish()
    continuation.finish()
  }
}
