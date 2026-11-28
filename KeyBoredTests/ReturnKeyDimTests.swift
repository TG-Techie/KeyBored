// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md Appendix A.13 — the dimmed return key is a latch, measured on stock.
//   SPEC.md Appendix A.109 — and it is never dimmed over a field that already holds text.

import Foundation
import Testing

@testable import KeyBored

@MainActor
private final class Field: TextDocument {
  var contents = DocumentContents()
  var textBeforeInput: String? { contents.before }
  var textAfterInput: String? { contents.after }
  var traits = DocumentTraits(returnKey: .search, enablesReturnKeyAutomatically: true)
  func insertText(_ text: String) { contents.insert(text) }
  func deleteBackward() { contents.deleteBackward() }
  func moveCursor(byCharacterOffset offset: Int) { contents.moveCursor(byCharacterOffset: offset) }
}

@MainActor
private func presented(over text: String, caretFromEnd: Int = 0) -> KeyboardController {
  let field = Field()
  field.contents.replaceAll(with: text)
  field.contents.moveCursor(byCharacterOffset: -caretFromEnd)
  let controller = KeyboardController(width: 430, lexicon: EnglishLexicon.make(), document: field)
  controller.didPresent()
  return controller
}

@MainActor
@Test func anEmptyFieldDimsTheSearchKeyOnPresentation() {
  #expect(presented(over: "").returnKeyIsDimmed)
}

@MainActor
@Test func aFieldThatAlreadyHoldsTextDoesNot() {
  #expect(!presented(over: "Yhe").returnKeyIsDimmed)
  #expect(!presented(over: "Yhe", caretFromEnd: 3).returnKeyIsDimmed)
}
