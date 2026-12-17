// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.

import Testing
import UIKit

@testable import KeyBored

/// Every Copy button confirms: after a copy the button says "Copied" with a check, and goes back.
@MainActor
struct CopyConfirmationTests {
  @Test func aCopyPutsTheTextOnTheClipboardAndSaysSo() {
    let copy = CopyConfirmation(idleTitle: "Copy Diagnostics")
    #expect(copy.title == "Copy Diagnostics")
    #expect(copy.symbol == "doc.on.doc")
    copy.copy("the report")
    #expect(UIPasteboard.general.string == "the report")
    #expect(copy.justCopied)
    #expect(copy.title == "Copied")
    #expect(copy.symbol == "checkmark")
  }

  @Test func theConfirmationGoesBackToTheIdleButton() async throws {
    let copy = CopyConfirmation()
    copy.copy("x")
    try await Task.sleep(for: CopyConfirmation.confirmationDuration + .milliseconds(500))
    #expect(!copy.justCopied)
    #expect(copy.title == "Copy")
  }

  @Test func aSecondCopyRestartsTheConfirmationRatherThanEndingEarly() async throws {
    let copy = CopyConfirmation()
    copy.copy("a")
    try await Task.sleep(for: .milliseconds(1500))
    copy.copy("b")
    try await Task.sleep(for: .milliseconds(1000))
    #expect(copy.justCopied)  // the first copy's timer would have cleared it at 2 s
  }
}
