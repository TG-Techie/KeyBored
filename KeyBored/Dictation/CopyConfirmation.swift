// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   Apple, Human Interface Guidelines, "Feedback": show people the result of an action they took.

import Observation
import UIKit

/// A copy button's state: the text goes to the clipboard, and for a moment the button says so.
///
/// **One mechanism for every Copy in the app**, so no copy button can put text on the clipboard and
/// stay silent about it (Copy Diagnostics had no confirmation that it copied). A view hands it the text
/// and reads `title` and `symbol`; it decides nothing itself (AGENTS.md, "Business logic is separated from presentation").
@MainActor
@Observable
final class CopyConfirmation {
  /// How long the button keeps saying it copied.
  nonisolated static let confirmationDuration: Duration = .seconds(2)

  private(set) var justCopied = false
  private var reset: Task<Void, Never>?
  private let idleTitle: String

  init(idleTitle: String = "Copy") {
    self.idleTitle = idleTitle
  }

  var title: String { justCopied ? "Copied" : idleTitle }
  var symbol: String { justCopied ? "checkmark" : "doc.on.doc" }

  /// Puts `text` on the clipboard and shows the confirmation, restarting its time if it is already
  /// showing.
  func copy(_ text: String) {
    UIPasteboard.general.string = text
    justCopied = true
    reset?.cancel()
    reset = Task { [weak self] in
      try? await Task.sleep(for: Self.confirmationDuration)
      guard !Task.isCancelled else { return }
      self?.justCopied = false
    }
  }
}
