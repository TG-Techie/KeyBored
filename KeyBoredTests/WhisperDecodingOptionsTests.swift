// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// How every Whisper decode is configured. These read the options, not a decode: the recording that
// showed the first-token give-up dropping speech is a person's and is not in the repository, and a
// synthesized sentence never trips it (SPEC.md A.111). The pipeline gate runs the real model.
//
// References:
//   SPEC.md Appendix A.111 — the long recording, the nine empty windows, and the run without them.

import Foundation
import Testing
import WhisperKit

@testable import KeyBored

@Suite
struct WhisperDecodingOptionsTests {

  /// WhisperKit's first-token give-up returns an empty window as if it were silence, and the seek
  /// then skips it. Off, a window with speech in it always comes back with text.
  @Test func aWindowIsNeverGivenUpOnAtItsFirstToken() {
    #expect(WhisperKitEngine.decodingOptions(from: 0).firstTokenLogProbThreshold == nil)
  }

  /// The special tokens stay out of the text; this is the token leak's guard at the source.
  @Test func theSpecialTokensAreLeftOutOfTheText() {
    #expect(WhisperKitEngine.decodingOptions(from: 0).skipSpecialTokens)
  }

  /// A decode resumes where the confirmed text ends.
  @Test func aDecodeResumesAtTheConfirmedPoint() {
    #expect(WhisperKitEngine.decodingOptions(from: 12.5).clipTimestamps == [12.5])
  }
}
