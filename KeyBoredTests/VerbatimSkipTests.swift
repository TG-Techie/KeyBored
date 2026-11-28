// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md Appendix A.81 — what a skip is and what is deliberately not recorded.

import Foundation
import Testing

@testable import KeyBored

/// Remembers what it was asked to write, so a test can assert the decision without an app
/// group. The real store's own rules — the switch, the capacity, the protection class — are
/// its to keep and are not re-implemented here.
private final class StubSkipStore: VerbatimSkipStore, @unchecked Sendable {
  private(set) var recorded: [String] = []

  /// Whether `entries()` hands its words to the matcher. The real store gates both record and
  /// entries on one switch; this models the feature being on (the default here) or off
  /// without an app group to hold the setting.
  var feeds = true

  func list() -> WordList? {
    recorded.isEmpty ? nil : WordList(words: recorded, changed: Date())
  }

  func entries() -> [LexiconEntry] {
    guard feeds else { return [] }
    return recorded.flatMap { DerivedWords.entries(for: $0, source: .userAdded) }
  }

  @discardableResult
  func record(_ word: String) -> Bool {
    guard !recorded.contains(word) else { return false }
    recorded.append(word)
    return true
  }

  func remove(_ word: String) { recorded.removeAll { $0 == word } }

  func clear() { recorded = [] }
}

@MainActor
private final class FakeDocument: TextDocument {
  private var contents = DocumentContents()

  var text: String {
    get { contents.text }
    set { contents.replaceAll(with: newValue) }
  }

  var textBeforeInput: String? { contents.before }
  var traits: DocumentTraits = .unspecified

  func insertText(_ text: String) { contents.insert(text) }
  func deleteBackward() { contents.deleteBackward() }
  func moveCursor(byCharacterOffset offset: Int) {
    contents.moveCursor(byCharacterOffset: offset)
  }
}

@MainActor
private func typing() -> (KeyboardController, StubSkipStore) {
  let store = StubSkipStore()
  let controller = KeyboardController(
    width: 430, lexicon: EnglishLexicon.make(), document: FakeDocument(), skips: store)
  return (controller, store)
}

/// Strikes a command key. The default `time` reads oddly for the same reason it does in
/// `KeyboardControllerTests`: shift is the only key that looks at the clock.
@MainActor
private func press(
  _ role: KeyRole, _ controller: KeyboardController,
  at time: TimeInterval = .greatestFiniteMagnitude,
) {
  let key = controller.geometry.keys.first { $0.role == role }!
  controller.handle(key, at: key.center, at: time)
}

@MainActor
private func type(_ word: String, into controller: KeyboardController) {
  for character in word {
    let key = controller.geometry.key(for: character)!
    controller.handle(key, at: key.center)
  }
}

/// Strikes a key on the plane the controller is currently showing.
@MainActor
private func strike(_ character: Character, _ controller: KeyboardController) {
  let key = controller.geometry.key(for: character)!
  controller.handle(key, at: key.center)
}

// MARK: - What counts as a skip

/// The case that is recorded: the keyboard offered a correction and the person kept their own
/// spelling.
@MainActor
@Test func keepingYourOwnSpellingOverACorrectionIsRecorded() {
  let (controller, store) = typing()
  press(.shift, controller)  // clear the initial auto-shift
  type("dont", into: controller)
  #expect(controller.bar.primary == "don't")
  controller.commitBubble(.literal, text: controller.bar.literal)
  #expect(store.recorded == ["dont"])
}

/// **What is recorded is the bubble, not the taps.** The left bubble is the run exactly as
/// typed, casing and all, which is what "verbatim" means for this list and what a person
/// looking at the list would expect to see.
@MainActor
@Test func whatIsRecordedIsTheWordExactlyAsItWasShown() {
  let (controller, store) = typing()
  // No shift press, so the automatic capital at the start of a message stands.
  type("dont", into: controller)
  #expect(controller.bar.literal == "Dont")
  controller.commitBubble(.literal, text: controller.bar.literal)
  #expect(store.recorded == ["Dont"])
}

/// Taking the correction is not a skip, which is the whole point of the list.
@MainActor
@Test func takingTheCorrectionRecordsNothing() {
  let (controller, store) = typing()
  press(.shift, controller)
  type("dont", into: controller)
  controller.commitBubble(.primary, text: controller.bar.primary!)
  #expect(store.recorded.isEmpty)
}

/// Neither is the runner-up, and it is worth its own test because the bubble that is not the
/// left one is two bubbles rather than one.
@MainActor
@Test func takingTheRunnerUpRecordsNothing() {
  let (controller, store) = typing()
  press(.shift, controller)
  type("hrllo", into: controller)
  guard let secondary = controller.bar.secondary else { return }
  controller.commitBubble(.secondary, text: secondary)
  #expect(store.recorded.isEmpty)
}

/// **A skip needs a suggestion to skip.** With nothing on the middle bubble the left one is
/// the only thing offered, so tapping it says nothing about the keyboard having been wrong.
/// This is the condition that is a reading rather than a stated rule, and it is one
/// line in `commitBubble` to change if the wider list is wanted.
@MainActor
@Test func tappingTheLeftBubbleWithNoPredictionRecordsNothing() {
  let (controller, store) = typing()
  press(.shift, controller)
  // A run with an apostrophe in it gets a left bubble and no prediction, which is the
  // shape this needs. `aWordWithAnApostropheInItStillHasNoPrediction` is the same case
  // asserted on its own.
  type("don", into: controller)
  press(.plane(.numbers), controller)
  strike(SmartPunctuation.apostrophe, controller)
  type("t", into: controller)
  #expect(!controller.bar.hasPrediction)
  controller.commitBubble(.literal, text: controller.bar.literal)
  #expect(store.recorded.isEmpty)
}

/// Committing on the space bar takes the correction, so it is not a skip either — the list
/// is of taps on a bubble.
@MainActor
@Test func aWordBoundaryRecordsNothingHoweverItIsSpelled() {
  let (controller, store) = typing()
  press(.shift, controller)
  type("dont", into: controller)
  press(.space, controller)
  #expect(store.recorded.isEmpty)
}

// MARK: - A kept word wins when typed again

/// The bug this fixes, found 2026-09-12: a word kept over a correction was corrected
/// again next time. `dont` is offered as `don't`; keep `dont`, and typing it again wins,
/// because a kept word is now a candidate and its exact tap form is the lowest-cost reading
/// and the plain one, so it takes the tie from the contraction.
@MainActor
@Test func aKeptWordWinsWhenTypedAgain() {
  let (controller, _) = typing()
  press(.shift, controller)
  type("dont", into: controller)
  #expect(controller.bar.primary == "don't")  // corrected before it is kept
  controller.commitBubble(.literal, text: controller.bar.literal)

  // A space anchors the next run; typing the kept word again now wins.
  press(.space, controller)
  type("dont", into: controller)
  #expect(controller.bar.primary == "dont")
}

/// **Off is off for prediction too.** With `entries()` empty — the feature switched off —
/// the kept word reaches nothing the matcher reads, so the correction stands exactly as it
/// did before the word was ever kept. The word can still be recorded; what the switch gates
/// is whether it is predicted from.
@MainActor
@Test func withTheFeatureOffAKeptWordIsStillCorrected() {
  let (controller, store) = typing()
  store.feeds = false
  press(.shift, controller)
  type("dont", into: controller)
  controller.commitBubble(.literal, text: controller.bar.literal)

  press(.space, controller)
  type("dont", into: controller)
  #expect(controller.bar.primary == "don't")
}

// MARK: - Taking one back out

/// **Removing a word is not the same as it never having been saved, and nothing pretends
/// otherwise.** Nothing regenerates this list, so there is no rebuild for a removal to have
/// to survive; skip the word again and it is saved again.
@MainActor
@Test func aRemovedWordIsSavedAgainIfYouKeepItAgain() {
  let (controller, store) = typing()
  press(.shift, controller)
  type("dont", into: controller)
  controller.commitBubble(.literal, text: controller.bar.literal)
  #expect(store.recorded == ["dont"])

  store.remove("dont")
  #expect(store.recorded.isEmpty)

  // A space first, because the run that follows a commit continues the word already in the
  // field otherwise, and an unanchored run gets no bar to tap.
  press(.space, controller)
  type("dont", into: controller)
  controller.commitBubble(.literal, text: controller.bar.literal)
  #expect(store.recorded == ["dont"])
}

// MARK: - What the store holds

/// The stored shape is `WordList`, so the same rules hold as for the word sources: sorted,
/// each word once, and no record of when or how often anything was typed.
@Test func theStoredListHoldsEachKeptWordOnce() {
  let list = WordList(words: ["dont", "Dont", "dont"], changed: Date())
  #expect(list.words == ["Dont", "dont"])
}
