// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md Appendix A.110 — transcribing an audio file; a long transcript was one
//   paragraph.
//   SegmentConfirmation.swift — the segments this lays out, and `WhisperTranscript`'s filter for
//   the ones that are not speech.

import Foundation

/// Lays a recording's segments out as paragraphs, so a long transcript can be read.
///
/// **A paragraph ends where the speaker stopped at the end of a sentence.** A pause is the one
/// thing both engines can see that a reader would also call a break: Whisper's segments and
/// Parakeet's sentences each carry where they start and end, and the silence between one sentence
/// and the next is the speaker's own paragraphing. A pause inside a sentence is someone thinking,
/// not a new paragraph, so a break is only ever taken after a sentence ends.
///
/// **A paragraph that runs on is ended at the next sentence anyway.** Someone talking steadily for a
/// minute leaves no pause long enough, and a minute of speech is a page of text with no break.
/// Past `longParagraph` words the next sentence end is taken whatever its pause.
///
/// **A paragraph that has barely started is not ended by a pause.** A short reply between pauses,
/// "Yes." or "Right, okay.", is not a paragraph of its own: below `shortParagraph` words the pause
/// is passed over and the next sentence joins it. On a 31-minute conversation, 2026-11-27, Whisper
/// Base laid out 79 paragraphs without this, about twenty of them five words or fewer.
///
/// Only a file is laid out like this (`DictationInput.file`). A dictation goes into a text field
/// someone is writing in, where a blank line they did not ask for is a defect.
enum Paragraphs {
  /// The silence after a sentence, in seconds, that reads as the speaker starting something new.
  static let pause: TimeInterval = 1.5
  /// The length, in words, past which a paragraph ends at the next sentence whatever the pause.
  static let longParagraph = 120
  /// The length, in words, below which a pause does not end a paragraph.
  static let shortParagraph = 20

  /// The text of `segments` in order, a blank line between paragraphs and a space within one.
  /// Segments that are not speech (`WhisperTranscript.isNonSpeechAnnotation`) are left out, and the
  /// pause across one is measured from the speech before it to the speech after it.
  static func text(of segments: [DecodedSegment]) -> String {
    let speech = segments.compactMap { segment -> DecodedSegment? in
      let text = WhisperTranscript.speech(fromSegments: [segment.text])
      return text.isEmpty ? nil : DecodedSegment(text: text, start: segment.start, end: segment.end)
    }
    var paragraphs: [[String]] = []
    var words = 0
    var previous: DecodedSegment?
    for segment in speech {
      if let previous, breaks(after: previous, before: segment, words: words) {
        paragraphs.append([])
        words = 0
      }
      if paragraphs.isEmpty { paragraphs.append([]) }
      paragraphs[paragraphs.count - 1].append(segment.text)
      words += segment.text.split(whereSeparator: \.isWhitespace).count
      previous = segment
    }
    return paragraphs.map { $0.joined(separator: " ") }.joined(separator: "\n\n")
  }

  /// Whether a paragraph ends between `previous` and `next`, with `words` already in it.
  static func breaks(after previous: DecodedSegment, before next: DecodedSegment, words: Int) -> Bool {
    guard endsSentence(previous.text) else { return false }
    if words >= longParagraph { return true }
    return words >= shortParagraph && next.start - previous.end >= pause
  }

  /// Whether `text` ends a sentence: its last character, past any closing quote or bracket, is a
  /// full stop, a question mark, an exclamation mark or an ellipsis.
  static func endsSentence(_ text: String) -> Bool {
    let closers: Set<Character> = ["\"", "'", "\u{201D}", "\u{2019}", ")", "]"]
    guard let last = text.reversed().first(where: { !closers.contains($0) && !$0.isWhitespace })
    else { return false }
    return [".", "?", "!", "\u{2026}"].contains(last)
  }
}
