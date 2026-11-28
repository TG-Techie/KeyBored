// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md Appendix A.91 — the dictation trial and what WhisperKit does and does not filter.
//   WhisperKit 1.1.0 (argmaxinc/WhisperKit, MIT), read from the resolved checkout, not copied:
//     - `DecodingOptions.skipSpecialTokens` and `Constants.specialTokenCharacters` cover only the
//       `<|…|>` tokens (Models.swift: `CharacterSet(charactersIn: "<|>")`); a bracketed annotation
//       such as `[ Silence ]` is not one of those and passes straight through.
//     - `DecodingOptions.suppressTokens` defaults to `[]`, with `nonSpeechTokens()` left as a TODO
//       (Configurations.swift line 240: `?? [] // nonSpeechTokens() // TODO: implement these`), so
//       the framework ships no suppression of non-speech content of its own.
//   So the strip below is ours to make. Read 2026-09-13.

import Foundation

/// Turns Whisper's raw, segmented output into recognized speech, and only that.
///
/// **Whisper writes non-speech into the transcript as words.** Trained on captioned audio, the
/// model narrates silence and sound as `[BLANK_AUDIO]`, `[ Silence ]`, `(music)`, `♪ … ♪` and the
/// like, each as its own segment, and WhisperKit passes them through unchanged (see the header:
/// its special-token handling is only for `<|…|>`, and its non-speech suppression is an
/// unimplemented default). Device output on 2026-09-13 carried `[BLANK_AUDIO]` and
/// `[ Silence ]` into the field for exactly this reason.
///
/// **The rule is structural, not a list of strings.** Whisper emits a non-speech annotation as a
/// whole standalone segment wrapped in brackets, parentheses or musical notes, so a segment whose
/// entire text is such a wrapper is non-speech and is dropped; a speech segment that merely
/// contains a bracket survives, because it is not wholly enclosed. This catches the whole family
/// (`[MUSIC]`, `[APPLAUSE]`, `(upbeat music)`) rather than the two that were reported, and it does
/// not reach inside real speech. The one thing it will not catch is an annotation Whisper appends
/// to a speech segment rather than emitting on its own, which it does not do in practice; the
/// streaming rework that decodes only voiced audio removes the source rather than the symptom.
enum WhisperTranscript {
  /// The `<|…|>` special-token characters WhisperKit trims, mirrored here so this file does not
  /// import WhisperKit (which cannot load in the test bundle or on the simulator). Same set as
  /// `Constants.specialTokenCharacters` in the resolved checkout.
  private static let specialTokenCharacters = CharacterSet(charactersIn: "<|>")

  /// The speech text of a decode, given its segment texts in order. Drops the non-speech
  /// annotations, joins the rest with single spaces, and trims. All-silence returns "".
  static func speech(fromSegments segments: [String]) -> String {
    segments
      .map {
        $0.trimmingCharacters(in: specialTokenCharacters)
          .trimmingCharacters(in: .whitespacesAndNewlines)
      }
      .filter { !$0.isEmpty && !isNonSpeechAnnotation($0) }
      .joined(separator: " ")
      .trimmingCharacters(in: .whitespacesAndNewlines)
  }

  /// Whether a single, already-trimmed segment is a non-speech annotation: its whole text is
  /// enclosed in `[…]`, `(…)`, or `♪…♪`. The enclosure has to span the segment — an opener at the
  /// front and its partner at the very back — so "hello (there)" is speech and "[ Silence ]" is not.
  static func isNonSpeechAnnotation(_ segment: String) -> Bool {
    guard segment.count >= 2, let first = segment.first, let last = segment.last else {
      return false
    }
    switch (first, last) {
    case ("[", "]"), ("(", ")"), ("♪", "♪"): return true
    default: return false
    }
  }
}
