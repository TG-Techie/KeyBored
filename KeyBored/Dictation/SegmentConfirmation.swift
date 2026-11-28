// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md Appendix A.91 — the transcription pipeline and why the re-decode is windowed.
//   WhisperKit 1.1.0, AudioStreamTranscriber.swift (argmaxinc/WhisperKit, MIT), read from the
//   resolved checkout 2026-09-13, not copied: its live loop clips each decode to
//   `clipTimestamps: [lastConfirmedSegmentEndSeconds]`, confirms all but the last
//   `requiredSegmentsForConfirmation` (default 2) segments, advances the confirmed end, and keeps
//   the rest tentative. This is that rule as a pure value, over engine-agnostic segments.

import Foundation

/// One decoded stretch of audio, in the terms this project needs from any block engine: the text
/// and where it sits in the recording. WhisperKit's `TranscriptionSegment` is mapped to this so the
/// confirmation logic never imports WhisperKit and can be tested with plain values.
struct DecodedSegment: Equatable, Sendable {
  let text: String
  /// Seconds from the start of the whole recording. Absolute, so a decode clipped to resume part
  /// way through still reports where each segment lands.
  let start: TimeInterval
  let end: TimeInterval
}

/// Turns the repeated, overlapping decodes of a growing recording into a transcript that only grows.
///
/// **The defect this removes is re-decoding the whole recording every interval.** A block engine
/// like Whisper is not a stream, so the live session used to re-transcribe the entire run each time,
/// and both the cost and Whisper's own repetition (a word or phrase emitted twice)
/// compounded with the length of a dictation. Instead, once a segment has enough later segments
/// behind it to be stable, it is *confirmed*, and the next decode resumes from the end of the last
/// confirmed segment (`resumeAt`, passed to the engine as WhisperKit's `clipTimestamps`). So each
/// decode only processes the new, unconfirmed audio.
///
/// **It is a value, and it holds only what the rule needs**: the confirmed segments (which only
/// ever grows), the current tentative tail, and the resume point. `text` is every recognized word
/// so far, confirmed then tentative, with the non-speech annotations dropped by `WhisperTranscript`.
/// The live session keeps emitting all of it as volatile until `finish`, exactly as before — the
/// windowing is invisible from outside, which is what keeps this change off the transcript contract.
struct SegmentConfirmation: Equatable {
  /// How many segments must sit behind one before it is treated as stable. WhisperKit's live loop
  /// uses 2; a shorter dictation simply confirms nothing until `finalize`, which is the same
  /// "everything is tentative until the end" the block engines have always had.
  var requiredForConfirmation: Int = 2

  private(set) var confirmed: [DecodedSegment] = []
  private(set) var tentative: [DecodedSegment] = []
  /// Seconds into the recording that the next decode should resume from: the end of the last
  /// confirmed segment. Zero until anything is confirmed, so early decodes cover the whole run.
  private(set) var resumeAt: TimeInterval = 0

  /// Every segment so far, confirmed then tentative.
  var segments: [DecodedSegment] { confirmed + tentative }

  /// Every recognized word so far, confirmed then tentative, non-speech annotations removed.
  var text: String {
    WhisperTranscript.speech(fromSegments: (confirmed + tentative).map(\.text))
  }

  /// Takes the segments of a decode that resumed at `resumeAt` (so their times are after it) and
  /// advances the confirmation. The prefix that has `requiredForConfirmation` segments behind it is
  /// confirmed and the resume point moves to its end; the rest stays tentative. Too few segments to
  /// confirm any means the whole decode is tentative and the resume point does not move.
  mutating func ingest(_ segments: [DecodedSegment]) {
    guard segments.count > requiredForConfirmation else {
      tentative = segments
      return
    }
    let confirmCount = segments.count - requiredForConfirmation
    let newlyConfirmed = Array(segments.prefix(confirmCount))
    // Only advance on real forward progress. A decode that resumed correctly always reports an end
    // past `resumeAt`; the guard keeps a stray earlier reading from double-counting, and if it does
    // not advance the whole decode is left tentative for the next pass to settle.
    if let lastEnd = newlyConfirmed.last?.end, lastEnd > resumeAt {
      resumeAt = lastEnd
      confirmed.append(contentsOf: newlyConfirmed)
      tentative = Array(segments.suffix(requiredForConfirmation))
    } else {
      tentative = segments
    }
  }

  /// No more audio is coming: every remaining segment is confirmed and nothing stays tentative.
  /// Called with the segments of the final decode, which resumed at `resumeAt`.
  mutating func finalize(_ segments: [DecodedSegment]) {
    confirmed.append(contentsOf: segments)
    tentative = []
    if let lastEnd = segments.last?.end { resumeAt = max(resumeAt, lastEnd) }
  }
}
