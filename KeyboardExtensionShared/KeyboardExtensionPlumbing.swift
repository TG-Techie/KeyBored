// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md A.91 (opening the app from a keyboard), A.99 (two keyboards, one plumbing).

import UIKit

// Compiled into both keyboard extensions and nothing else: the typing keyboard and the voice
// keyboard reach the host field and the container app the same way, so the way is written once.

/// Adapts the host app's text field to `TextDocument`.
///
/// `UITextDocumentProxy` already has all three members; this exists so that `Shared/`
/// never has to import the extension-only half of UIKit, and so the container app can
/// supply a different destination for the same routing code.
final class ProxyDocument: TextDocument {
  private let proxy: UITextDocumentProxy

  init(proxy: UITextDocumentProxy) {
    self.proxy = proxy
  }

  var textBeforeInput: String? { proxy.documentContextBeforeInput }
  var textAfterInput: String? { proxy.documentContextAfterInput }

  /// Set inside the host's `textDidChange`, and never reported any other way (A.87).
  var selectedText: String? { proxy.selectedText }

  /// The field's own `UITextInputTraits`, translated into what the routing uses.
  ///
  /// **The translation itself is in `Shared/DocumentTraits+Field.swift`**, where it is one
  /// answer read by both this and the container app's field test screen. It lived here while
  /// this was the only caller with a real field to read; a second caller would have made
  /// it two answers that can disagree, which is the thing that gets fixed by moving code
  /// rather than by copying it. SPEC.md section 11.
  var traits: DocumentTraits { DocumentTraits(field: proxy) }

  /// The field's identity, which a dictation binds to so its text never lands in another field
  /// (SPEC.md A.91, target binding). `UITextDocumentProxy.documentIdentifier` is Apple's per-document
  /// UUID; it changes when the focused field does, which is how a running keyboard detects a field or
  /// app switch under it.
  var documentIdentifier: UUID? { proxy.documentIdentifier }

  func insertText(_ text: String) { proxy.insertText(text) }
  func deleteBackward() { proxy.deleteBackward() }

  /// The only cursor API a keyboard extension has. It is documented to do nothing if the
  /// offset would leave the document, so the clamping is the host's and not ours.
  func moveCursor(byCharacterOffset offset: Int) {
    proxy.adjustTextPosition(byCharacterOffset: offset)
  }
}

/// Opens a URL from inside a keyboard extension.
///
/// **A keyboard extension has no `UIApplication.shared`; the one it is hosted by is on
/// the responder chain.** Apple DTS, developer forums thread 812091, January 2026: walk
/// `next` until a `UIApplication` answers and call `open(_:)` on it, and App Review
/// allows a keyboard to launch its own container app under guideline 4.4.1 ("other
/// apps" does not include it). The same reply: on iOS 26 this fails without Full Access,
/// which `DictationClient` checks before getting here.
@MainActor
func openThroughResponderChain(_ url: URL, from start: UIResponder) {
  var responder: UIResponder? = start
  while let current = responder {
    if let application = current as? UIApplication {
      application.open(url, options: [:], completionHandler: nil)
      return
    }
    responder = current.next
  }
}
