// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md Appendix A.105 — what stock does with the space after a suggestion, measured.

import CoreGraphics
import Foundation
import Testing

@testable import KeyBored

@MainActor
private final class Field: TextDocument {
  var contents = DocumentContents()
  var text: String { contents.text }
  var textBeforeInput: String? { contents.before }
  var textAfterInput: String? { contents.after }
  var traits: DocumentTraits = .unspecified
  func insertText(_ text: String) { contents.insert(text) }
  func deleteBackward() { contents.deleteBackward() }
  func moveCursor(byCharacterOffset offset: Int) { contents.moveCursor(byCharacterOffset: offset) }
}

@MainActor
private func field(_ traits: DocumentTraits = .unspecified) -> (KeyboardController, Field) {
  let field = Field()
  field.traits = traits
  let controller = KeyboardController(
    width: 430, lexicon: EnglishLexicon.make(), document: field, autocorrection: { .standard },
    periodShortcut: { true }, smartPunctuation: { true })
  return (controller, field)
}

/// A field with `Don't ` in it and the keyboard standing where a suggestion leaves it.
@MainActor
private func suggested() -> (KeyboardController, Field) {
  let (controller, document) = field()
  type("dont", controller)
  controller.commitBubble(.primary, text: controller.bar.primary!)
  return (controller, document)
}

@MainActor
private func type(_ word: String, _ controller: KeyboardController) {
  for character in word {
    let key = controller.geometry.key(for: character)!
    controller.handle(key, at: key.center, at: 0)
  }
}

@MainActor
private func press(
  _ role: KeyRole, _ controller: KeyboardController, at time: TimeInterval = 0,
) {
  let key = controller.geometry.keys.first { $0.role == role }!
  controller.handle(key, at: key.center, at: time)
}

@MainActor
@Test func aSuggestionTypesTheSpaceAfterIt() {
  let (controller, document) = suggested()
  #expect(document.text == "Don't ")
  #expect(controller.bar == .empty)
  type("a", controller)
  #expect(document.text == "Don't a")
}

@MainActor
@Test func theHostReportingTheSuggestionChangesNothing() {
  let (controller, document) = suggested()
  controller.documentDidChange()
  press(.plane(.numbers), controller)
  press(.letter(","), controller)
  #expect(document.text == "Don't,")
}

@MainActor
@Test func aSpaceStruckAfterASuggestionIsTheOneAlreadyThere() {
  let (controller, document) = suggested()
  press(.space, controller)
  #expect(document.text == "Don't ")
  press(.space, controller, at: 60)
  #expect(document.text == "Don't  ")
}

@MainActor
@Test func twoQuickSpacesAfterASuggestionAreAPeriod() {
  let (controller, document) = suggested()
  press(.space, controller, at: 10)
  press(.space, controller, at: 10.5)
  #expect(document.text == "Don't. ")
}

/// Stock's answer for every key on its two symbol planes.
@MainActor
@Test func closingPunctuationTakesTheSpaceBackAndNothingElseDoes() {
  let closing = "-/:;)]}.,?!\u{2019}"
  for plane in [Plane.numbers, .symbols] {
    let (probe, _) = field()
    press(.plane(.numbers), probe)
    if plane == .symbols { press(.plane(.symbols), probe) }
    let keys: [Character] = probe.geometry.keys.compactMap {
      if case .letter(let character) = $0.role { return character }
      return nil
    }
    #expect(keys.count >= 20)
    for key in keys {
      let (controller, document) = suggested()
      press(.plane(.numbers), controller)
      if plane == .symbols { press(.plane(.symbols), controller) }
      press(.letter(key), controller)
      let takes = closing.contains(key)
      #expect(document.text.hasPrefix(takes ? "Don't" : "Don't "), "\(key)")
      #expect(document.text.dropFirst(5).first?.isWhitespace == !takes, "\(key)")
    }
  }
}

@MainActor
@Test func theApostropheAfterASuggestionClosesRatherThanOpens() {
  let (controller, document) = suggested()
  press(.plane(.numbers), controller)
  press(.letter(SmartPunctuation.apostrophe), controller)
  #expect(document.text == "Don't\u{2019}")
}

@MainActor
@Test func deleteAfterASuggestionTakesOnlyTheSpace() {
  let (controller, document) = suggested()
  press(.delete, controller)
  #expect(document.text == "Don't")
  press(.space, controller)
  #expect(document.text == "Don't ")
}

@MainActor
@Test func punctuationLaterOnLeavesATypedSpaceAlone() {
  let (controller, document) = suggested()
  press(.delete, controller)
  press(.space, controller)
  press(.plane(.numbers), controller)
  press(.letter(","), controller)
  #expect(document.text == "Don't ,")
}

@MainActor
@Test func aSpaceAlreadyAfterTheCaretIsMovedPastAndKept() {
  let (controller, document) = field()
  document.contents.replaceAll(with: " they")
  document.contents.moveCursor(byCharacterOffset: -5)
  controller.documentDidChange()
  type("dont", controller)
  controller.commitBubble(.primary, text: controller.bar.primary!)
  #expect(document.text == "Don't they")
  #expect(document.textBeforeInput == "Don't ")
  press(.plane(.numbers), controller)
  press(.letter(","), controller)
  #expect(document.text == "Don't ,they")
}

@MainActor
@Test func movingTheCaretMakesTheSpaceThePersons() {
  let (controller, document) = suggested()
  controller.moveCursor(byCharacterOffset: -1)
  controller.moveCursor(byCharacterOffset: 1)
  press(.plane(.numbers), controller)
  press(.letter(","), controller)
  #expect(document.text == "Don't ,")
}

@MainActor
@Test func anAddressTakesNoSpace() {
  for keyboardType in [BottomRow.url, .emailAddress] {
    let (controller, document) = field(DocumentTraits(bottomRow: keyboardType))
    type("dont", controller)
    guard let offered = controller.bar.primary else { continue }
    controller.commitBubble(.primary, text: offered)
    #expect(document.text == offered)
  }
}

// MARK: - What the suggestion replaced, offered back (SPEC.md Appendix A.109)

@MainActor
@Test func deleteAfterASuggestionOffersTheTypedWordBack() {
  let (controller, document) = suggested()
  press(.delete, controller)
  #expect(document.text == "Don't")
  #expect(controller.bar == CandidateBar(literal: "Dont", primary: nil, secondary: nil))
  controller.commitBubble(.literal, text: "Dont")
  #expect(document.text == "Dont")
  #expect(controller.bar == .empty)
}

@MainActor
@Test func theOfferBackGoesWithAnythingTyped() {
  let (controller, document) = suggested()
  press(.delete, controller)
  press(.space, controller)
  #expect(document.text == "Don't ")
  #expect(controller.bar == .empty)
}

@MainActor
@Test func aSecondDeleteTakesTheOfferAndALetter() {
  let (controller, document) = suggested()
  press(.delete, controller)
  press(.delete, controller)
  #expect(document.text == "Don'")
  #expect(controller.bar.text(for: .literal) != "Dont")
}

@MainActor
@Test func theHostReportingTheDeleteKeepsTheOffer() {
  let (controller, _) = suggested()
  press(.delete, controller)
  controller.documentDidChange()
  #expect(controller.bar.literal == "Dont")
}

@MainActor
@Test func theTypedWordTakenAsItsOwnSuggestionOffersNothingBack() {
  let (controller, document) = field()
  type("dont", controller)
  controller.commitBubble(.literal, text: controller.bar.literal)
  press(.delete, controller)
  #expect(document.text == "Dont")
  #expect(controller.bar == .empty)
}
