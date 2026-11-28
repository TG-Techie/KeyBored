// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md Appendix A.86 — stock draws a selected word's replacement alone, and a space
//   does not take it.
//   SPEC.md Appendix A.87 — a host reports a selection as textDidChange with selectedText.

import CoreGraphics
import Foundation
import Testing
import UIKit

@testable import KeyBored

private let referenceWidth: CGFloat = 430

/// A field in which text can be selected, the way a host reports it: `selectedText` set
/// while the selection stands, and an insertion replacing it.
@MainActor
private final class SelectableField: TextDocument {
  private var contents = DocumentContents()
  var selectedText: String?
  var text: String { contents.text }
  var textBeforeInput: String? { contents.before }
  var traits: DocumentTraits = .unspecified
  func insertText(_ text: String) {
    if let selected = selectedText {
      for _ in selected { contents.deleteBackward() }
      selectedText = nil
    }
    contents.insert(text)
  }
  func deleteBackward() { contents.deleteBackward() }
  func moveCursor(byCharacterOffset offset: Int) {
    contents.moveCursor(byCharacterOffset: offset)
  }
}

@MainActor
private func makeKeyboard() -> (KeyboardController, SelectableField) {
  let field = SelectableField()
  let controller = KeyboardController(
    width: referenceWidth, lexicon: EnglishLexicon.make(), document: field, autocorrection: { .standard })
  return (controller, field)
}

@MainActor
private func type(_ text: String, on controller: KeyboardController) {
  for character in text {
    let key = controller.geometry.key(for: character)!
    controller.handle(key, at: key.center)
  }
}

// MARK: - The offer

/// A selected misspelling is scored as its own constellation and offered its reading, in
/// the selection's casing; stock's `Provife` gave `Provide` (A.86).
@Test func aSelectedMisspellingIsOfferedItsReading() {
  let matcher = ConstellationMatcher(
    geometry: KeyboardGeometry(width: referenceWidth), lexicon: EnglishLexicon.make())
  let predictor = Predictor(matcher: matcher)
  #expect(predictor.replacement(forSelection: "provife") == "provide")
  #expect(predictor.replacement(forSelection: "Provife") == "Provide")
  #expect(predictor.replacement(forSelection: "PROVIFE") == "PROVIDE")
}

/// **What is not offered**: a word the lexicon knows, by A.16's rule; and anything one
/// constellation cannot describe, which is a selection with a space, a digit or a mark in
/// it. Each returns nothing rather than a guess.
@Test func aKnownWordOrAnythingButLettersGetsNoOffer() {
  let matcher = ConstellationMatcher(
    geometry: KeyboardGeometry(width: referenceWidth), lexicon: EnglishLexicon.make())
  let predictor = Predictor(matcher: matcher)
  #expect(predictor.replacement(forSelection: "provide") == nil)
  #expect(predictor.replacement(forSelection: "provife abc") == nil)
  #expect(predictor.replacement(forSelection: "provife2") == nil)
  #expect(predictor.replacement(forSelection: "don't") == nil)
  #expect(predictor.replacement(forSelection: "") == nil)
}

// MARK: - The input

/// **A selection is the input while it stands, and the run is over.** The host reports it
/// through the document change; the strip becomes the one offer; the three slots are empty.
@MainActor
@Test func aSelectionReportedByTheHostBecomesTheInput() {
  let (controller, field) = makeKeyboard()
  type("hrllo", on: controller)
  #expect(controller.bar.takes == .primary)

  field.selectedText = "provife"
  controller.documentDidChange()
  #expect(controller.replacement == "provide")
  #expect(controller.bar == .empty)
  #expect(controller.typingState.replacement == "provide")
}

/// Tapping the offer replaces the selection and nothing else; the field's own insertion
/// does the replacing, as both hosts' do.
@MainActor
@Test func takingTheOfferReplacesTheSelection() {
  let (controller, field) = makeKeyboard()
  type("provife", on: controller)
  let space = controller.geometry.keys.first { $0.role == .space }!
  controller.handle(space, at: space.center)
  let before = field.text
  #expect(before.hasSuffix(" "))

  // The person goes back and selects the misspelling. In the double the caret does not
  // move; what matters is what the host reports and what the insertion replaces.
  field.selectedText = "provife"
  controller.documentDidChange()
  #expect(controller.replacement == "provide")

  controller.commitReplacement("provide")
  #expect(field.selectedText == nil)
  #expect(controller.replacement == nil)
  #expect(field.text.hasSuffix("provide"))
}

/// **A space with a selection live does not take the offer.** The run is empty, so the
/// boundary has nothing to correct, and the space goes in as a space; the host replaces
/// the selection with it. Stock, A.86: field ` abc`, no correction.
@MainActor
@Test func aSpaceDoesNotTakeTheOffer() {
  let (controller, field) = makeKeyboard()
  type("provife", on: controller)
  field.selectedText = "provife"
  controller.documentDidChange()
  #expect(controller.replacement == "provide")

  let space = controller.geometry.keys.first { $0.role == .space }!
  controller.handle(space, at: space.center)
  #expect(field.selectedText == nil)
  #expect(field.text == " ")
  #expect(controller.replacement == nil)
}

/// An empty selection is no selection: Safari's address field reports one on the way to
/// selecting its contents (A.87), and it must not empty the bar.
@MainActor
@Test func anEmptySelectionIsNotASelection() {
  let (controller, field) = makeKeyboard()
  type("hrllo", on: controller)
  field.selectedText = ""
  controller.documentDidChange()
  #expect(controller.replacement == nil)
  #expect(controller.bar.takes == .primary)
}

// MARK: - The strip

/// The strip draws the offer alone, across the whole strip, with no slots and no pill,
/// and a tap anywhere in it takes the offer. Stock's third shape (A.86).
@MainActor
@Test func theStripDrawsAReplacementAloneAndTakesItAnywhere() {
  let (controller, field) = makeKeyboard()
  let view = KeyboardView(
    frame: CGRect(
      x: 0, y: 0, width: referenceWidth, height: StockMetrics.totalHeight(forWidth: referenceWidth)))
  view.barRule = BarRule(clipboard: StubClipboard(hasText: false))
  view.apply(controller)

  type("provife", on: controller)
  field.selectedText = "provife"
  controller.documentDidChange()
  view.apply(controller)

  #expect(view.replacementTitleForTesting == "provide")
  #expect(view.bubbleTitlesForTesting == ["", "", ""])
  #expect(!view.isEmphasisingPrimaryForTesting)
  #expect(!view.areDividersDrawnForTesting)
  #expect(view.bubbleSlotForTesting(at: CGPoint(x: 20, y: 10)) == nil)

  var taken: String?
  view.onReplacement = { taken = $0 }
  view.tapStripForTesting(at: CGPoint(x: 20, y: 10))
  #expect(taken == "provide")
}
