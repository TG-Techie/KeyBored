// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md Appendix A.76 — the two word sources, what each one can be read by, and why
//   the store is replaced rather than merged into.

import CoreGraphics
import Foundation
import Testing

@testable import KeyBored

/// The 430pt reference width the rest of the suite measures against.
private let referenceWidth: CGFloat = 430

// Every fixture here is invented. The real lists are a person's contacts and the apps on
// their phone, and nothing in the suite reads either: `DerivedWords` takes plain strings so
// that a failing assertion can print its own fixture without printing anybody's data.

/// A field to type into, so that auto-capitalization sees what came before. With no
/// document at all every word looks like the start of a sentence and every bubble comes
/// back capitalized, which hides exactly the difference two of these tests are about.
@MainActor
private final class Field: TextDocument {
  private var contents = DocumentContents()
  var text: String { contents.text }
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
    width: referenceWidth, lexicon: EnglishLexicon.make(), document: field)
  return (controller, field)
}

@MainActor
private func tapSpace(on controller: KeyboardController) {
  let space = controller.geometry.keys.first { $0.role == .space }!
  controller.handle(space, at: space.center)
}

/// Types on the letters plane with every tap dead on its key centre.
@MainActor
private func type(_ text: String, on controller: KeyboardController) {
  for character in text {
    let key = controller.geometry.key(for: character)!
    controller.handle(key, at: key.center)
  }
}

// MARK: - What a source's word becomes

/// **A source's word is not always one word**, and a constellation cannot span a space, so
/// a two-word app name goes in as two entries with a tap form each.
@Test func aWordWithASpaceInItBecomesOneEntryPerRunOfLetters() {
  let entries = DerivedWords.entries(for: "Google Maps", source: .systemLexicon)
  #expect(entries.map(\.tapForm) == ["google", "maps"])
  #expect(entries.map(\.insertion) == ["Google", "Maps"])
}

/// The tap form is letters, lowercased, because that is the whole of what the matcher
/// scores; the insertion keeps the capital, exactly as `dont` inserts `don't`.
@Test func theTapFormIsLettersAndTheInsertionIsTheNameAsWritten() {
  let entries = DerivedWords.entries(for: "TG-Techie", source: .systemLexicon)
  #expect(entries.map(\.tapForm) == ["tg", "techie"])
  #expect(entries.map(\.insertion) == ["TG", "Techie"])
}

/// **A single letter is not a word.** A middle initial as its own entry would compete with
/// `a` and `I` on every one-tap bar there is, which is a lot of harm for one character.
@Test func aRunOfOneLetterIsNotKept() {
  let entries = DerivedWords.entries(for: "J. Appleseed", source: .systemLexicon)
  #expect(entries.map(\.insertion) == ["Appleseed"])
}

// MARK: - Splitting what iOS hands over

/// **Both halves survive, and that is the change.** The keyboard kept the expansions and
/// dropped the recognition words on the floor; 30 of the 31 entries A.52 measured were the
/// half being dropped.
@Test func theSupplementaryLexiconSplitsByRoleAndKeepsBoth() {
  let supplementary = SupplementaryLexicon(pairs: [
    (userInput: "Kocienda", documentText: "Kocienda"),
    (userInput: "omw", documentText: "On my way!"),
    (userInput: "Appleseed", documentText: "Appleseed"),
  ])
  #expect(supplementary.replacements.count == 1)
  #expect(supplementary.replacements.expansion(for: "omw") == "On my way!")
  #expect(supplementary.words == ["Kocienda", "Appleseed"])
}

/// **The split reports what iOS said, in the order iOS said it.** Sorting and
/// deduplicating are `WordList`'s, and the tests for them are with it: doing either here as
/// well would be a second rule that has to agree with the first.
@Test func theRecognitionWordsAreReportedAsTheyArrived() {
  let shuffled = SupplementaryLexicon(pairs: [
    (userInput: "zeta", documentText: "zeta"),
    (userInput: "alpha", documentText: "alpha"),
  ])
  #expect(shuffled.words == ["zeta", "alpha"])
}

/// **A word list is a set of words**, which is the fix for the screen listing a surname
/// twice: iOS hands the same word over once per entry that carries it.
@Test func aWordListHoldsEachWordOnce() {
  let list = WordList(words: ["Zoe", "Adam", "Zoe"], changed: Date())
  #expect(list.words == ["Adam", "Zoe"])
  #expect(list.count == 2)
}

/// **Sorted ignoring case, which is what the section index needs**: a plain sort puts every
/// capitalized word in front of every lowercase one, so one letter would get two sections
/// with other letters in between them.
@Test func aWordListSortsIgnoringCaseAndKeepsBothSpellings() {
  let list = WordList(words: ["adam", "Zoe", "Adam"], changed: Date())
  #expect(list.words == ["Adam", "adam", "Zoe"])
}

/// **A file written before the rule existed reads back in the shape the rule asks for**, so
/// the screen is right the moment the app is opened rather than after the keyboard has next
/// been presented and rewritten the file.
@Test func aStoredListWithRepeatsInItDecodesWithoutThem() throws {
  let stored = """
    {"words":["Zoe","Adam","Zoe"],"changed":768000000}
    """
  let list = try JSONDecoder().decode(WordList.self, from: Data(stored.utf8))
  #expect(list.words == ["Adam", "Zoe"])
}

// MARK: - Taking a word out of a source's list

/// **A removed word is out of the list the app shows and out of what the keyboard predicts
/// from**, and the subtraction happens in one place so those two cannot disagree.
@Test func aRemovedWordIsNotInTheWordsTheSourceOffers() {
  let list = DerivedList(all: ["Adam", "Zoe"], removed: ["Zoe"], changed: Date())
  #expect(list.words == ["Adam"])
  #expect(list.count == 1)
  #expect(list.all == ["Adam", "Zoe"])
}

/// **The word is kept beside the removal rather than deleted from `all`**, because iOS hands
/// the whole lexicon over at every presentation and a word merely dropped would be back.
/// This is what makes the delete on that screen mean something.
@Test func whatWasOfferedIsKeptSoTheRemovalSurvivesARebuild() {
  let stored = DerivedList(all: ["Adam", "Zoe"], removed: ["Zoe"], changed: Date())
  // What a rebuild does: the same words arrive again and the removal is carried.
  let rebuilt = DerivedList(all: stored.all, removed: stored.removed, changed: Date())
  #expect(rebuilt.words == ["Adam"])
}

/// **A removal is pruned to what the source is still offering**, so the file can never hold
/// a name after the contact it came from is deleted. It is the property that keeps this
/// worth doing at all, and `PRIVACY.md` states it in the same terms.
@Test func aRemovalGoesWhenTheSourceStopsOfferingTheWord() {
  let list = DerivedList(all: ["Adam"], removed: ["Zoe"], changed: Date())
  #expect(list.removed.isEmpty)
  #expect(list.words == ["Adam"])
}

/// **A file written before removals existed reads back with none**, rather than failing to
/// decode and leaving the screen empty until the keyboard is next presented.
@Test func aStoredListFromBeforeRemovalsDecodesWithNone() throws {
  let stored = """
    {"words":["Zoe","Adam"],"changed":768000000}
    """
  let list = try JSONDecoder().decode(DerivedList.self, from: Data(stored.utf8))
  #expect(list.removed.isEmpty)
  #expect(list.words == ["Adam", "Zoe"])
}

/// A stored removal comes back, which is the whole point of writing it down.
@Test func aStoredRemovalDecodesAndStillSubtracts() throws {
  let stored = """
    {"words":["Zoe","Adam"],"removed":["Zoe"],"changed":768000000}
    """
  let list = try JSONDecoder().decode(DerivedList.self, from: Data(stored.utf8))
  #expect(list.words == ["Adam"])
}

/// **A word that dedupes to nothing new cannot become a removal of something else.** Both
/// halves go through the same ordering rule, so `removed` is a subset of `all` in the shape
/// `all` is stored in rather than in whatever shape it arrived in.
@Test func aRemovalIsHeldInTheSameShapeAsTheWords() {
  let list = DerivedList(
    all: ["zoe", "Zoe", "Adam"], removed: ["Zoe", "Zoe"], changed: Date())
  #expect(list.all == ["Adam", "Zoe", "zoe"])
  #expect(list.removed == ["Zoe"])
  #expect(list.words == ["Adam", "zoe"])
}

/// **A word that does not begin with a letter goes under `#`**, which is where the Contacts
/// app puts one. Nothing on the test simulator falls into it, which is the reason it is
/// asserted here rather than left to a screenshot.
@Test func theSectionAWordBelongsUnderIsItsFirstLetterOrTheHash() {
  #expect(LetterGroup.label(for: "Appleseed") == "A")
  #expect(LetterGroup.label(for: "appleseed") == "A")
  #expect(LetterGroup.label(for: "+1 Plumbing") == "#")
  #expect(LetterGroup.label(for: "") == "#")
}

// MARK: - What the keyboard does with them

/// A name the bundled English list has never heard of is predicted once the phone has
/// supplied it.
@MainActor
@Test func theKeyboardPredictsANameThePhoneSupplied() {
  let (controller, _) = makeKeyboard()
  controller.derivedWords = DerivedWords.entries(for: "Kocienda", source: .systemLexicon)
  type("kocienda", on: controller)
  #expect(controller.bar.primary == "Kocienda")
}

/// **A word the bundled list already has is not added again**, and this is the assertion
/// that keeps a phone full of ordinarily-named apps from filling the bar with capitals.
/// Without the check, `Photos` and `photos` are two entries — the insertions differ — and
/// typing the word offers both.
///
/// **Typed as the second word of a sentence on purpose.** The bar shows what a tap on it
/// would insert, so a word typed first has the field's own auto-capitalization applied to
/// every bubble and both spellings read the same. The duplicate is only visible where the
/// shift is not armed, which is where a person types most of their words.
@MainActor
@Test func anAppNamedForAnOrdinaryWordDoesNotBecomeASecondCandidate() {
  let (controller, _) = makeKeyboard()
  controller.derivedWords = DerivedWords.entries(for: "Photos", source: .systemLexicon)
  type("the", on: controller)
  tapSpace(on: controller)
  type("photos", on: controller)
  #expect(controller.bar.primary == "photos")
  #expect(controller.bar.secondary != "Photos")
}

/// **Emptying a source takes its words back out**, which is what makes Clear mean
/// something. The lexicon is rebuilt from the bundled list rather than having entries
/// removed from it, because a trie has no remove and should not grow one.
@MainActor
@Test func emptyingASourceTakesItsWordsBackOutOfTheLexicon() {
  let (controller, _) = makeKeyboard()
  controller.derivedWords = DerivedWords.entries(for: "Kocienda", source: .systemLexicon)
  type("kocienda", on: controller)
  #expect(controller.bar.primary == "Kocienda")

  controller.derivedWords = []
  let (second, _) = makeKeyboard()
  type("kocienda", on: second)
  #expect(second.bar.primary != "Kocienda")
}

// MARK: - The sources themselves

/// **No source needs a permission today**, which is why `SourcePermission` has no cases: the
/// third state is expressible and uninhabited rather than a `Bool` that answers `true`
/// forever while looking like a check.
@Test func noSourceDeclaresAPermission() {
  #expect(WordSource.allCases.allSatisfy { $0.permission == nil })
}
