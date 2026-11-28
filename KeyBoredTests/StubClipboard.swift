// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.

@testable import KeyBored

/// A clipboard whose answers are written down rather than asked of the machine.
///
/// Every test that renders the strip needs one. The real `SystemClipboard` answers from
/// `UIPasteboard.general`, which is shared with everything else running, so a suite that
/// used it would pass or fail by whatever the developer last copied.
struct StubClipboard: Clipboard {
  var hasText: Bool
  var changeCount: Int = 0

  /// What the text would be, if there is any.
  ///
  /// **`text` is derived rather than stored, so the stub cannot contradict itself.** A
  /// clipboard that says it has no text and hands one over is a state the real one does not
  /// have, and a stub that can reach it is a test fixture that proves nothing.
  var contents: String = "clipboard"
  var text: String? { hasText ? contents : nil }
}
