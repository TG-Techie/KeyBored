// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md Appendix A.41 — what a keyboard without full access can read, and what it costs.
//   SPEC.md Appendix A.49 — what the pasteboard will tell an extension, measured.

import UIKit

/// What this keyboard is allowed to know about the clipboard, and nothing else.
///
/// **The whole surface, and it is small because the surface is small.** A.49 read
/// `UIPasteboard.h` in the iOS 26.5 SDK: there is no timestamp, no age, no "set at". A
/// keyboard gets a yes-or-no about whether there is text, and a counter that moves when
/// something touches the pasteboard. Those two are what is here because those two are what
/// exist.
///
/// **Two of the three are free and the third is not, and the protocol says which.**
/// A.41 measured `hasStrings` answering silently where `UIPasteboard.general.string`
/// raises iOS's modal alert, and A.48 measured that a `UIPasteControl` pastes with no
/// alert at all — so an ordinary paste goes from the system to the document without this
/// process seeing the text. `text` is the one member that does see it, it is here only
/// because the preview state of the paste setting cannot exist without it, and every
/// caller of it is a person who chose that state.
///
/// **It is a protocol so that the rule above it never touches `UIPasteboard`.**
/// The logic can change later without changing the wiring between the key and clipboard
/// modules. The thing that decides does not know where the answer came from, and the
/// thing that talks to the system decides nothing.
public protocol Clipboard: Sendable {
  /// Whether there is text on the clipboard. Free and silent: SPEC.md A.41.
  var hasText: Bool { get }

  /// A number that changes when something writes to the pasteboard.
  ///
  /// **Not a clock and not a record of a person copying.** A.49 measured it moving from 284
  /// to 285 across a device restart with the contents unchanged, so it answers "something
  /// touched the pasteboard" and not "somebody copied something". It is here because it is
  /// the other thing the pasteboard will tell an extension, and a rule that wants it should
  /// not have to reach past this protocol to get it.
  var changeCount: Int { get }

  /// What is on the clipboard, which reading costs a modal alert.
  ///
  /// **This is the expensive member and the only one that sees the text.** A.41 measured
  /// `UIPasteboard.general.string` raising iOS's "allow paste" alert, once per extension
  /// launch rather than once per read, with a per-app setting that can silence it. So a
  /// keyboard that touches this is asking its owner a question, and the only state that
  /// touches it is the one that owner selected: `PasteOffer.preview`.
  ///
  /// `nil` when there is no text, and also when the alert was declined — A.41 did not
  /// measure which of those a refusal returns, so a caller may not read `nil` as "the
  /// clipboard is empty".
  var text: String? { get }
}

/// The real one.
public struct SystemClipboard: Clipboard {
  public init() {}
  public var hasText: Bool { UIPasteboard.general.hasStrings }
  public var changeCount: Int { UIPasteboard.general.changeCount }
  public var text: String? { UIPasteboard.general.string }
}
