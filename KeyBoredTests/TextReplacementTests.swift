// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md Appendix A.52 — what `UILexicon` actually contains, what stock does with a
//   shortcut, and which parts of that were measured rather than decided.

import CoreGraphics
import Testing

@testable import KeyBored

/// The 430pt reference width the rest of the suite measures against.
private let referenceWidth: CGFloat = 430

private func makeMatcher() -> ConstellationMatcher {
  ConstellationMatcher(
    geometry: KeyboardGeometry(width: referenceWidth), lexicon: EnglishLexicon.make())
}

/// A word typed with every tap dead on its key centre.
private func typed(_ word: String, on matcher: ConstellationMatcher) -> WordInProgress {
  let geometry = KeyboardGeometry(width: referenceWidth)
  var inProgress = WordInProgress()
  for character in word {
    inProgress.append(matcher.neighborhood(for: geometry.key(for: character)!.center)!)
  }
  return inProgress
}

// MARK: - A stub lexicon
//
// Every fixture here is invented. The real one is a person's own shortcuts and their
// contacts' names, and nothing reads it in a test: `TextReplacements` takes plain pairs
// precisely so that the thing under test never has to touch `UILexicon`, and so that a
// failing assertion here can print its own fixture without printing anybody's data.

/// The 30-of-31 case, in miniature: two words iOS wants recognised, one real shortcut.
private let stubLexicon: [(shortcut: String, expansion: String)] = [
  ("Kocienda", "Kocienda"),
  ("TG-Techie", "TG-Techie"),
  ("omw", "On my way!"),
]

// MARK: - What counts as a replacement

/// **An entry whose two sides are the same is not a shortcut**, and this is the whole
/// reason the table filters rather than storing what it is handed.
///
/// A.52 measured 31 entries on a device with exactly one text replacement set up: 30 of
/// them had `userInput` equal to `documentText`. Those are words for a keyboard to
/// recognise. A table that kept them would expand `Kocienda` into `Kocienda` — which is a
/// defect that looks precisely like working software, because the field ends up correct
/// while the matcher's own reading of the taps has been thrown away.
@Test func wordsToRecogniseAreNotShortcuts() {
  let replacements = TextReplacements(pairs: stubLexicon)
  #expect(replacements.count == 1)
  #expect(replacements.expansion(for: "kocienda") == nil)
  #expect(replacements.expansion(for: "omw") == "On my way!")
}

/// Empty on either side is dropped. Nothing was measured that says iOS can return one; the
/// table refuses it because an empty shortcut would match the empty literal, and an empty
/// expansion would silently delete the word it replaced.
@Test func emptyPairsAreDropped() {
  let replacements = TextReplacements(
    pairs: [("", "something"), ("something", ""), ("brb", "be right back")])
  #expect(replacements.count == 1)
  #expect(replacements.expansion(for: "brb") == "be right back")
}

// MARK: - Matching

/// **The shortcut matches regardless of how it was capitalized, and that is a measurement
/// rather than a kindness.**
///
/// A.52: in the Settings search field, whose auto-capitalization arms shift on the first
/// letter, `Omw` was what went into the field and stock still offered `On my way!`. A
/// case-sensitive table would fail at the start of every sentence, which is where a
/// shortcut is most likely to be typed.
@Test func theShortcutMatchesHoweverItWasCapitalized() {
  let replacements = TextReplacements(pairs: stubLexicon)
  #expect(replacements.expansion(for: "omw") == "On my way!")
  #expect(replacements.expansion(for: "Omw") == "On my way!")
  #expect(replacements.expansion(for: "OMW") == "On my way!")
}

/// **Exact, never a prefix and never fuzzy.** A shortcut is something somebody typed on
/// purpose; the one thing this lookup must not do is guess, because guessing is what the
/// matcher beside it is for and it has a cost function to justify itself with.
@Test func onlyTheWholeShortcutExpands() {
  let replacements = TextReplacements(pairs: stubLexicon)
  #expect(replacements.expansion(for: "om") == nil)
  #expect(replacements.expansion(for: "omwe") == nil)
  #expect(replacements.expansion(for: "o mw") == nil)
}

/// Nobody's shortcuts expand to nothing, which is the state the container app is in
/// permanently and the keyboard is in until iOS answers.
@Test func anEmptyTableNeverExpands() {
  #expect(TextReplacements.none.expansion(for: "omw") == nil)
  #expect(TextReplacements.none.count == 0)
}

// MARK: - What a boundary does with one

/// A shortcut wins the commit outright, ahead of every rule the matcher would have applied.
///
/// The taps here spell a word the matcher has an opinion about; the point is that the
/// opinion is never consulted. Settings is where the person already said what they meant.
@Test func aShortcutIsWhatTheBoundaryCommits() {
  let matcher = makeMatcher()
  let predictor = Predictor(
    matcher: matcher, replacements: TextReplacements(pairs: stubLexicon))
  let word = typed("omw", on: matcher)
  #expect(predictor.commit(for: word) == .correction("On my way!"))
}

/// With no shortcut for these taps, the matcher decides exactly as it did before. The
/// replacement table is beside it, not in front of it.
@Test func aWordWithNoShortcutIsUnaffected() {
  let matcher = makeMatcher()
  let bare = Predictor(matcher: matcher)
  let withTable = Predictor(
    matcher: matcher, replacements: TextReplacements(pairs: stubLexicon))
  let word = typed("hello", on: matcher)
  #expect(withTable.commit(for: word) == bare.commit(for: word))
  #expect(withTable.bar(for: word) == bare.bar(for: word))
}

/// **Two bubbles, not three**, and the expansion sits in the middle one.
///
/// A.52, measured: typing the shortcut gave the literal in quotes on the left and
/// `On my way!` highlighted beside it, with nothing in the third slot. The right-hand
/// bubble is the matcher's runner-up, and there is no runner-up to an exact match.
@Test func aShortcutTakesTheMiddleBubbleAndEmptiesTheRight() {
  let matcher = makeMatcher()
  let predictor = Predictor(
    matcher: matcher, replacements: TextReplacements(pairs: stubLexicon))
  let bar = predictor.bar(for: typed("omw", on: matcher))
  #expect(bar.literal == "omw")
  #expect(bar.primary == "On my way!")
  #expect(bar.secondary == nil)
}

// MARK: - A shortcut that is not all letters
//
// Text replacements did not work for shortcuts that involve non-alphanumeric characters.
// SPEC.md Appendix A.74.
//
// These drive the controller rather than the `Predictor` directly, because the defect was
// never in the table or in the lookup: it was that a run of characters containing a digit or
// a symbol could not be assembled at all, so `expansion(for:)` was never called with one. A
// test at the `Predictor` level passes on the broken keyboard.

/// Shortcuts of the three shapes a person actually sets up, none of which are all letters.
private let punctuatedLexicon: [(shortcut: String, expansion: String)] = [
  ("w/", "with"),
  ("@@", "someone@example.com"),
  ("brb2", "be right back in two"),
]

@MainActor
private final class Field: TextDocument {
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
private func makeKeyboard() -> (KeyboardController, Field) {
  let field = Field()
  let controller = KeyboardController(
    width: referenceWidth, lexicon: EnglishLexicon.make(), document: field, autocorrection: { .standard })
  controller.textReplacements = TextReplacements(pairs: punctuatedLexicon)
  return (controller, field)
}

/// Types `text`, hopping planes whenever the character it wants is not on the one showing.
///
/// The hop is the point: reaching `/` means tapping `123`, and until 2026-09-08 that tap
/// ended the word. Every character goes in at its key's centre, so nothing here depends on
/// the matcher's tolerance.
@MainActor
private func typeOnTheKeyboard(_ text: String, on controller: KeyboardController) {
  for character in text {
    var hops = 0
    while controller.geometry.key(for: character) == nil, hops < 3 {
      let target: Plane =
        switch controller.plane {
        case .letters: .numbers
        case .numbers: .symbols
        case .symbols: .letters
        }
      let key = controller.geometry.keys.first { $0.role == .plane(target) }!
      controller.handle(key, at: key.center)
      hops += 1
    }
    let key = controller.geometry.key(for: character)!
    controller.handle(key, at: key.center)
  }
}

@MainActor
private func tapSpace(on controller: KeyboardController) {
  let space = controller.geometry.keys.first { $0.role == .space }!
  controller.handle(space, at: space.center)
}

/// **A shortcut ending in a symbol expands**, which it could not before: the `/` arrives on
/// another plane, and reaching that plane used to commit the `w` and throw the run away.
@MainActor
@Test func aShortcutWithASymbolInItExpands() {
  let (controller, field) = makeKeyboard()
  // The field is empty and `.sentences` arms shift, so `W` is what goes in and the run's
  // casing is applied to the expansion — exactly as A.52 measured stock doing with `Omw`.
  typeOnTheKeyboard("w/", on: controller)
  #expect(controller.bar.literal == "W/")
  #expect(controller.bar.primary == "With")

  tapSpace(on: controller)
  #expect(field.text == "With ")
}

/// **A shortcut with no letters in it at all expands**, which is the case with no tap in the
/// run for the old code to have hung the lookup on.
@MainActor
@Test func aShortcutOfNothingButSymbolsExpands() {
  let (controller, field) = makeKeyboard()
  typeOnTheKeyboard("@@", on: controller)
  #expect(controller.bar.primary == "someone@example.com")

  tapSpace(on: controller)
  #expect(field.text == "someone@example.com ")
}

/// **And one ending in a digit.** Same mechanism, and worth its own case because a digit is
/// the character a person is most likely to put in a shortcut without thinking of it as
/// punctuation.
@MainActor
@Test func aShortcutEndingInADigitExpands() {
  let (controller, field) = makeKeyboard()
  typeOnTheKeyboard("brb2", on: controller)
  #expect(controller.bar.primary == "Be right back in two")

  tapSpace(on: controller)
  #expect(field.text == "Be right back in two ")
}

/// **A run with a symbol in it still corrects the words around the symbol**, which is the
/// property the fix had to keep rather than the one it added.
///
/// The reverse of this was reported on 2026-09-06: a comma typed at the end of a word, then a
/// space, skipped an easy correction. `hrllo` then a comma then a
/// space gave `hrllo,` and had to give `hello,`. A run is corrected in pieces for exactly
/// this: the comma goes through as struck and the taps in front of it are scored on their
/// own. SPEC.md Appendix A.27.
@MainActor
@Test func aSymbolInTheRunDoesNotCostTheCorrectionInFrontOfIt() {
  let (controller, field) = makeKeyboard()
  typeOnTheKeyboard("hrllo,", on: controller)
  // The correction lands on the comma, where a person sees it, and not at the space.
  #expect(field.text == "Hello,")
  tapSpace(on: controller)
  #expect(field.text == "Hello, ")
}

/// **An apostrophe inside a word still stops the fragment in front of it being corrected.**
///
/// `don` is not a word somebody typed; it is the first three letters of `don't`. The old
/// code got this by throwing the whole record away at the apostrophe, which is also what
/// made the run unassemblable. The run keeps it now and refuses to score a stretch of taps
/// the run continues inside, which is the same rule stated where it belongs.
@MainActor
@Test func anApostropheStillProtectsTheFragmentInFrontOfIt() {
  let (controller, field) = makeKeyboard()
  // The cap carries the curly glyph, which is what stock draws and what this keyboard
  // identifies the key by; `SmartPunctuation` then resolves which of the two forms goes in.
  typeOnTheKeyboard("don\u{2019}t", on: controller)
  tapSpace(on: controller)
  #expect(field.text == "Don\u{2019}t ")
}

/// **A run with a symbol in it has a literal and no prediction.** Nothing is scored around
/// the symbol and nothing is dropped: the left bubble says what was typed and the other two
/// slots are honestly empty.
@MainActor
@Test func aRunWithASymbolInItOffersNoPrediction() {
  let (controller, _) = makeKeyboard()
  typeOnTheKeyboard("cat,", on: controller)
  #expect(controller.bar.literal == "Cat,")
  #expect(!controller.bar.hasPrediction)
}
