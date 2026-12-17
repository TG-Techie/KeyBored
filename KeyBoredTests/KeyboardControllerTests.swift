// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md section 6.3 for the commit rule these exercise end to end.

import CoreGraphics
import Foundation
import Testing

@testable import KeyBored

/// Collects what the keyboard would have typed.
///
/// The point of `TextDocument` asking for so little is that this is the whole of
/// what a test needs to stand in for a host app. Everything below therefore tests the
/// real routing — the same `KeyboardController` the extension runs — without a keyboard
/// extension, a host app or a simulator.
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
private func typing() -> (KeyboardController, FakeDocument) {
  let document = FakeDocument()
  let controller = KeyboardController(
    width: 430, lexicon: EnglishLexicon.make(), document: document, autocorrection: { .standard },
    periodShortcut: { false }, smartPunctuation: { true })
  return (controller, document)
}

/// Strikes each letter dead centre on its key, then whatever command keys are named.
@MainActor
private func type(_ word: String, into controller: KeyboardController) {
  for character in word {
    let key = controller.geometry.key(for: character)!
    controller.handle(key, at: key.center)
  }
}

/// Strikes a command key.
///
/// The default `time` is infinity, which reads oddly and is deliberate: the keys that look
/// at the clock are shift and the space bar, and infinity means "no strike before this one
/// was close enough to matter". A test that cares about the caps-lock window or the
/// double-space period passes real numbers. `typing()` also switches the period off, so a
/// test that strikes two spaces gets two spaces whatever the simulator's Settings say.
@MainActor
private func press(
  _ role: KeyRole, _ controller: KeyboardController,
  at time: TimeInterval = .greatestFiniteMagnitude,
) {
  let key = controller.geometry.keys.first { $0.role == role }!
  controller.handle(key, at: key.center, at: time)
}

// MARK: - Ordinary typing

@MainActor
@Test func typingAWordAndASpaceLeavesTheWord() {
  let (controller, document) = typing()
  press(.shift, controller)  // clear the initial auto-shift
  type("hello", into: controller)
  press(.space, controller)
  #expect(document.text == "hello ")
}

@MainActor
@Test func theKeyboardStartsShiftedAndShiftIsOneShot() {
  let (controller, document) = typing()
  // A fresh keyboard is shifted, like stock, and it releases after one letter.
  #expect(controller.isShifted)
  type("hello", into: controller)
  #expect(document.text == "Hello")
  #expect(!controller.isShifted)
}

@MainActor
@Test func deleteWalksTheWordBack() {
  let (controller, document) = typing()
  press(.shift, controller)
  type("hello", into: controller)
  press(.delete, controller)
  press(.delete, controller)
  #expect(document.text == "hel")
  // The bar keeps describing what is actually in the field rather than what was typed.
  #expect(controller.bar.literal == "hel")
}

// MARK: - The commit policy, end to end

@MainActor
@Test func aSloppyWordIsCorrectedOnSpace() {
  let (controller, document) = typing()
  press(.shift, controller)
  // "hello" with every tap a third of a key right and a quarter low.
  for character in "hello" {
    let key = controller.geometry.key(for: character)!
    controller.handle(
      key,
      at: CGPoint(
        x: key.center.x + key.frame.width * 0.3,
        y: key.center.y + key.frame.height * 0.25))
  }
  press(.space, controller)
  #expect(document.text == "hello ")
}

@MainActor
@Test func aContractionIsCompletedOnSpace() {
  let (controller, document) = typing()
  press(.shift, controller)
  type("dont", into: controller)
  press(.space, controller)
  #expect(document.text == "don't ")
}

@MainActor
@Test func aDeliberateNonWordSurvivesSpace() {
  // The failure a daily driver cannot have: a name, an abbreviation or a password
  // silently replaced by whatever the dictionary liked best.
  let (controller, document) = typing()
  press(.shift, controller)
  type("xkqjv", into: controller)
  press(.space, controller)
  #expect(document.text == "xkqjv ")
}

@MainActor
@Test func aWordThatIsAlreadyAWordSurvivesSpace() {
  let (controller, document) = typing()
  press(.shift, controller)
  type("well", into: controller)
  press(.space, controller)
  #expect(document.text == "well ")
}

// MARK: - The bar

@MainActor
@Test func tappingABubbleReplacesTheWord() {
  let (controller, document) = typing()
  press(.shift, controller)
  type("dont", into: controller)
  #expect(controller.bar.literal == "dont")
  #expect(controller.bar.primary == "don't")
  controller.commitBubble(.primary, text: controller.bar.primary!)
  #expect(document.text == "don't ")
}

@MainActor
@Test func tappingTheLiteralBubbleKeepsWhatWasTyped() {
  let (controller, document) = typing()
  press(.shift, controller)
  type("dont", into: controller)
  controller.commitBubble(.literal, text: controller.bar.literal)
  #expect(document.text == "dont ")
}

@MainActor
@Test func theBarEmptiesAtAWordBoundary() {
  let (controller, _) = typing()
  press(.shift, controller)
  type("hello", into: controller)
  #expect(!controller.bar.literal.isEmpty)
  press(.space, controller)
  #expect(controller.bar.literal.isEmpty)
}

// MARK: - Planes

/// **The plane key is not a boundary and the digit is**, which is the shape of the fix for
/// the text replacement defect. Before 2026-09-08 the plane key ended the word, so a run
/// could never reach across the trip to the numbers plane that a shortcut like `w/` needs.
/// SPEC.md Appendix A.74.
@MainActor
@Test func switchingToDigitsKeepsTheRunAndTypesTheDigitLiterally() {
  let (controller, document) = typing()
  press(.shift, controller)
  type("hello", into: controller)
  press(.plane(.numbers), controller)
  #expect(controller.plane == .numbers)
  // The plane key inserts nothing, so the run is untouched and the bar still describes it.
  #expect(controller.bar.literal == "hello")

  let two = controller.geometry.key(for: "2")!
  controller.handle(two, at: two.center)
  // A digit is inserted as struck: the constellation is defined over letters, so a tap
  // on another plane is not one the matcher can score, and it must not be corrected. It
  // joins the run all the same, which is what a shortcut with a digit in it needs.
  #expect(document.text == "hello2")
  #expect(controller.bar.literal == "hello2")
  #expect(!controller.bar.hasPrediction)
}

// MARK: - A symbol in front of a word

/// Puts the keyboard on the symbols plane, which the letters plane has no key for: the
/// route is the numbers plane and then `#+=`, on this keyboard and on stock.
@MainActor
private func symbolsPlane(_ controller: KeyboardController) {
  press(.plane(.numbers), controller)
  press(.plane(.symbols), controller)
}

/// **The word after a symbol is still a word, and it still gets the bar.**
///
/// Symbols such as `*` should not break words for text correction. A run reaches across a symbol so
/// that a text replacement can span one, and the bar used to be read off the whole run —
/// which has no constellation the moment there is a symbol in it, so `*hrllo` offered
/// nothing at all. Measured against stock in Messages on 2026-09-08: stock predicts after
/// several of these and this keyboard predicted after none. SPEC.md Appendix A.78.
@MainActor
@Test func aSymbolInFrontOfAWordLeavesThePredictionStanding() {
  let (controller, document) = typing()
  symbolsPlane(controller)
  strike("*", controller)
  press(.plane(.letters), controller)
  type("hrllo", into: controller)

  // Lowercase, because the asterisk clears the capital armed for the start of a message,
  // which is what stock does: A.80 and the test below.
  #expect(document.text == "*hrllo")
  #expect(controller.bar.literal == "*hrllo")
  #expect(controller.bar.primary == "*hello")
}

/// The same with nothing armed, which is the plain reading of the rule: the symbol is in
/// front of the word and the word is predicted on its own.
@MainActor
@Test func aSymbolMidSentenceLeavesThePredictionStanding() {
  let (controller, document) = typing()
  type("go", into: controller)
  press(.space, controller)
  press(.plane(.numbers), controller)
  strike("-", controller)
  press(.plane(.letters), controller)
  type("hrllo", into: controller)

  #expect(document.text == "Go -hrllo")
  #expect(controller.bar.literal == "-hrllo")
  #expect(controller.bar.primary == "-hello")
}

/// **A bubble carries the characters in front of the word as well**, because tapping it
/// rewrites the run and a bubble that showed only the word would delete the symbol.
@MainActor
@Test func tappingTheBubbleAfterASymbolKeepsTheSymbol() {
  let (controller, document) = typing()
  press(.plane(.numbers), controller)
  strike("-", controller)
  press(.plane(.letters), controller)
  type("hrllo", into: controller)
  controller.commitBubble(.primary, text: controller.bar.primary!)

  #expect(document.text == "-hello ")
}

/// **The capital survives the correction**, which it did not while the whole run was cased
/// by its first character: a run beginning with a symbol is `.lower`, so correcting
/// `*Hrllo` put `*hello` in the field and took back a capital the person had typed.
@MainActor
@Test func aCorrectionAfterASymbolKeepsTheCapitalThatWasTyped() {
  let (controller, document) = typing()
  symbolsPlane(controller)
  strike("*", controller)
  press(.plane(.letters), controller)
  // Struck rather than left to the field: the symbol clears the automatic capital, so this
  // is a capital the person asked for.
  press(.shift, controller)
  type("hrllo", into: controller)
  #expect(document.text == "*Hrllo")

  press(.space, controller)
  #expect(document.text == "*Hello ")
}

// MARK: - What a symbol does to the capital

/// **A symbol clears the capital armed for the start of a message**, which is stock's
/// behaviour and was not this keyboard's: `*Teh` where stock types `*teh`. The one-shot was
/// never recomputed after a struck character, so it sat there through the symbol. SPEC.md
/// Appendix A.80.
@MainActor
@Test func aSymbolAtTheStartOfAMessageClearsTheCapital() {
  let (controller, document) = typing()
  symbolsPlane(controller)
  strike("*", controller)
  press(.plane(.letters), controller)
  type("teh", into: controller)

  #expect(document.text == "*teh")
}

/// **An opening mark is the exception, and it is a measured one.** Of the 45 keys on the two
/// symbol planes, `(` and the two quotes are the only ones stock leaves the capital
/// standing through. A bracket is not one of them.
@MainActor
@Test func anOpeningParenthesisLeavesTheCapitalStanding() {
  let (controller, document) = typing()
  press(.plane(.numbers), controller)
  strike("(", controller)
  press(.plane(.letters), controller)
  type("teh", into: controller)

  #expect(document.text == "(Teh")
}

/// **The mark does not begin a sentence, it only declines to end the one before it.** So it
/// carries a capital that a terminator had already armed, and invents none mid-sentence.
@MainActor
@Test func anOpeningParenthesisCarriesTheCapitalButDoesNotInventOne() {
  let (afterTerminator, terminated) = typing()
  type("hi", into: afterTerminator)
  press(.plane(.numbers), afterTerminator)
  strike(".", afterTerminator)
  press(.plane(.letters), afterTerminator)
  press(.space, afterTerminator)
  press(.plane(.numbers), afterTerminator)
  strike("(", afterTerminator)
  press(.plane(.letters), afterTerminator)
  type("teh", into: afterTerminator)
  #expect(terminated.text == "Hi. (Teh")

  let (midSentence, running) = typing()
  type("go", into: midSentence)
  press(.space, midSentence)
  press(.plane(.numbers), midSentence)
  strike("(", midSentence)
  press(.plane(.letters), midSentence)
  type("teh", into: midSentence)
  #expect(running.text == "Go (teh")
}

/// **A word with a character in it the matcher never scored still has no prediction**, and
/// that is unchanged: a constellation is defined over taps, and the apostrophe and the
/// digit are struck characters inside a word rather than boundaries between two.
@MainActor
@Test func aWordWithAnApostropheInItStillHasNoPrediction() {
  let (controller, _) = typing()
  type("don", into: controller)
  press(.plane(.numbers), controller)
  strike(SmartPunctuation.apostrophe, controller)
  type("t", into: controller)

  #expect(!controller.bar.hasPrediction)
}

// MARK: - The quote keys

/// Strikes a key on the plane the controller is currently showing.
@MainActor
private func strike(_ character: Character, _ controller: KeyboardController) {
  let key = controller.geometry.key(for: character)!
  controller.handle(key, at: key.center)
}

/// Every row of the table in `SmartPunctuation`, which is every row that was typed with
/// the stock keyboard and read back off the simulator's pasteboard on 2026-09-06.
@MainActor
@Test func theQuoteKeysOpenAndCloseTheWayStockDoes() {
  let cases: [(before: String, expected: String)] = [
    ("", "\u{2018}"),
    ("A ", "\u{2018}"),
    ("(", "\u{2018}"),
    ("A", "\u{2019}"),
    ("5", "\u{2019}"),
  ]
  for (before, expected) in cases {
    let (controller, document) = typing()
    document.text = before
    press(.plane(.numbers), controller)
    strike(SmartPunctuation.apostrophe, controller)
    #expect(document.text == before + expected, "after \(before.debugDescription)")
  }

  // The double quote is the same rule on the other pair, including the case that rules a
  // paired-quote state machine out: stock closes after its own opening quote.
  let (controller, document) = typing()
  press(.plane(.numbers), controller)
  strike(SmartPunctuation.quote, controller)
  strike(SmartPunctuation.quote, controller)
  #expect(document.text == "\u{201C}\u{201D}")
}

@MainActor
@Test func theQuoteCapsCarryTheCurlyGlyphsStockDraws() {
  for plane in [Plane.numbers, Plane.symbols] {
    let geometry = KeyboardGeometry(width: 402, plane: plane)
    let glyphs = geometry.keys.compactMap(\.letter)
    #expect(glyphs.contains(SmartPunctuation.apostrophe), "plane \(plane)")
    #expect(!glyphs.contains("'"), "plane \(plane)")
    #expect(!glyphs.contains("\""), "plane \(plane)")
  }
  #expect(KeyboardGeometry(width: 402, plane: .numbers).key(for: SmartPunctuation.quote) != nil)
}

// MARK: - Editing text the keyboard did not compose

/// Reproduced on a simulator 2026-09-06, in Safari's address field: `cat`, space, delete,
/// `hte` left `cathte` with the bar reading `"hte" | he | hate`, and the next space turned
/// the field into `cathe`. SPEC.md Appendix A.16.
@MainActor
@Test func tapsThatLandInsideAWordAlreadyInTheFieldAreNotAWord() {
  let (controller, document) = typing()
  document.text = "cat"
  controller.documentDidChange()

  type("hte", into: controller)
  #expect(document.text == "cathte")

  // Nothing honest fits in a bar describing three letters in the middle of a word.
  #expect(controller.bar == .empty)

  // And the boundary leaves what was typed alone, where it used to rewrite three
  // characters back from the cursor as if they were the whole word.
  press(.space, controller)
  #expect(document.text == "cathte ")
}

/// The same rule the other way round: taps that do start a word still behave.
@MainActor
@Test func aWordStartedAfterASpaceIsStillCorrected() {
  let (controller, document) = typing()
  document.text = "cat "
  controller.documentDidChange()

  type("dont", into: controller)
  #expect(controller.bar.literal == "dont")
  press(.space, controller)
  #expect(document.text == "cat don't ")
}

/// The period key a search field gets is a literal key, not a letter key, and the
/// difference is the whole reason it has its own role: it ends the word in progress and
/// the matcher never sees where it was struck. SPEC.md Appendix A.14.
@MainActor
@Test func theAddressFieldsPeriodKeyEndsTheWordAndInsertsAPeriod() {
  let (controller, document) = typing()
  document.traits = DocumentTraits(autocapitalization: .none, bottomRow: .webSearch)
  controller.attach(document)

  type("word", into: controller)
  #expect(controller.bar.literal == "word")

  let period = controller.geometry.keys.first { $0.role == .literal(".") }!
  controller.handle(period, at: period.center)
  #expect(document.text == "word.")
  #expect(controller.bar.literal.isEmpty)

  // And a field that does not ask for one has no such key to strike.
  let (plain, plainDocument) = typing()
  plainDocument.traits = .unspecified
  plain.attach(plainDocument)
  #expect(plain.geometry.keys.allSatisfy { $0.role != .literal(".") })
}

/// A field that turns smart quotes off gets the ASCII characters, which is the one place
/// this keyboard is allowed to differ from what stock draws on the cap.
@MainActor
@Test func aFieldThatRefusesSmartQuotesGetsThePlainOnes() {
  let (controller, document) = typing()
  document.traits = DocumentTraits(smartQuotes: false)
  controller.documentDidChange()
  press(.plane(.numbers), controller)
  strike(SmartPunctuation.quote, controller)
  strike(SmartPunctuation.apostrophe, controller)
  #expect(document.text == "\"'")
}

/// **Settings' Smart Punctuation is the whole of whether the quotes, dashes and ellipsis are
/// smart**, and the keyboard reads it at each strike: off, every one of them goes in as the
/// character on the key. Measured on stock 2026-12-17, SPEC.md A.114.
@MainActor
@Test func theSystemSwitchOffInsertsTheCharactersOnTheKeys() {
  let document = FakeDocument()
  let controller = KeyboardController(
    width: 430, lexicon: EnglishLexicon.make(), document: document, autocorrection: { .standard },
    periodShortcut: { false }, smartPunctuation: { false })
  press(.plane(.numbers), controller)
  strike(SmartPunctuation.quote, controller)
  strike("-", controller)
  strike("-", controller)
  strike(".", controller)
  strike(".", controller)
  strike(".", controller)
  // Last, because the apostrophe hands the keyboard back to the letters plane.
  strike(SmartPunctuation.apostrophe, controller)
  #expect(document.text == "\"--...'")
}

/// The switch is read per strike, so flipping it in Settings takes effect on the next key
/// without the keyboard being presented again.
@MainActor
@Test func theSwitchIsReadAtEachStrike() {
  final class Switch: @unchecked Sendable { var on = true }
  let smart = Switch()
  let document = FakeDocument()
  let controller = KeyboardController(
    width: 430, lexicon: EnglishLexicon.make(), document: document, autocorrection: { .standard },
    periodShortcut: { false }, smartPunctuation: { smart.on })
  press(.plane(.numbers), controller)
  strike(SmartPunctuation.quote, controller)
  smart.on = false
  strike(SmartPunctuation.quote, controller)
  #expect(document.text == "\u{201C}\"")
}

@MainActor
@Test func twoHyphensBecomeAnEmDashAndAfterADigitAnEnDash() {
  let (controller, document) = typing()
  document.text = "a"
  press(.plane(.numbers), controller)
  strike("-", controller)
  #expect(document.text == "a-")
  strike("-", controller)
  #expect(document.text == "a\u{2014}")
  // The third is a hyphen: stock gives `a—-`.
  strike("-", controller)
  #expect(document.text == "a\u{2014}-")

  let (again, range) = typing()
  range.text = "1"
  press(.plane(.numbers), again)
  strike("-", again)
  strike("-", again)
  #expect(range.text == "1\u{2013}")
}

@MainActor
@Test func threePeriodsBecomeAnEllipsisAndAFourthIsAPeriod() {
  let (controller, document) = typing()
  document.text = "a"
  press(.plane(.numbers), controller)
  strike(".", controller)
  strike(".", controller)
  #expect(document.text == "a..")
  strike(".", controller)
  #expect(document.text == "a\u{2026}")
  strike(".", controller)
  #expect(document.text == "a\u{2026}.")
}

/// **The run has to say what is in the field.** A delete after the replacement takes the
/// dash out and leaves the letter, and the next hyphen is the first of a new pair and not
/// the second of the old one.
@MainActor
@Test func aDeleteAfterADashTakesTheDashAndTheNextHyphenStartsOver() {
  let (controller, document) = typing()
  document.text = "a"
  press(.plane(.numbers), controller)
  strike("-", controller)
  strike("-", controller)
  #expect(document.text == "a\u{2014}")
  press(.delete, controller)
  #expect(document.text == "a")
  strike("-", controller)
  #expect(document.text == "a-")
}

/// A field that refuses smart dashes keeps its hyphens and periods, and still gets curly
/// quotes: the two traits are the field's two answers.
@MainActor
@Test func aFieldThatRefusesSmartDashesKeepsHyphensAndPeriods() {
  let (controller, document) = typing()
  document.traits = DocumentTraits(smartDashes: false)
  controller.documentDidChange()
  press(.plane(.numbers), controller)
  strike("-", controller)
  strike("-", controller)
  strike(".", controller)
  strike(".", controller)
  strike(".", controller)
  strike(SmartPunctuation.quote, controller)
  #expect(document.text == "--...\u{201D}")
}

/// Measured 2026-09-06: after the apostrophe stock comes back to the letters plane, and
/// after the double quote, the period and a digit it stays where it is.
@MainActor
@Test func onlyTheApostropheHandsTheKeyboardBackToTheLetters() {
  let (controller, _) = typing()
  press(.plane(.numbers), controller)
  strike(SmartPunctuation.quote, controller)
  #expect(controller.plane == .numbers)
  strike(".", controller)
  #expect(controller.plane == .numbers)
  strike("5", controller)
  #expect(controller.plane == .numbers)
  strike(SmartPunctuation.apostrophe, controller)
  #expect(controller.plane == .letters)
}

/// **A space ends the run a plane was entered for and hands the keyboard back**, and a
/// space struck before anything else on that plane does not, because there is no run to
/// end. Both halves measured on stock 2026-09-06 in Messages' compose field on the 402pt
/// simulator, by reading the top-left cap's ink out of each screenshot: `123` then space
/// stayed on numbers twice over, and `123` then `1` then space came back to letters. See
/// `PlaneVisit` for the four cases and for what was not measured.
@MainActor
@Test func aSpaceEndsTheRunTheNumbersPlaneWasEnteredFor() {
  let (controller, document) = typing()

  // Nothing struck yet, so the space ends nothing and the plane stays.
  press(.plane(.numbers), controller)
  press(.space, controller)
  #expect(controller.plane == .numbers)
  #expect(document.text == " ")

  // A digit begins the run, and the next space ends it.
  strike("5", controller)
  #expect(controller.plane == .numbers)
  press(.space, controller)
  #expect(controller.plane == .letters)
  #expect(document.text == " 5 ")

  // The symbols plane goes back to letters and not to numbers, which is the one place a
  // "return to the previous plane" reading would differ.
  press(.plane(.numbers), controller)
  press(.plane(.symbols), controller)
  strike("#", controller)
  press(.space, controller)
  #expect(controller.plane == .letters)

  // And arriving on a plane starts a fresh run: the space that just fired does not carry
  // over into the next visit.
  press(.plane(.numbers), controller)
  press(.space, controller)
  #expect(controller.plane == .numbers)
}

// MARK: - Casing across a commit

@MainActor
@Test func aCorrectionKeepsTheSentenceCapital() {
  // A fresh keyboard is shifted, so this is the first word of a sentence. Correcting it
  // rewrites what is already in the field, and the capital has to survive that rewrite.
  let (controller, document) = typing()
  type("dont", into: controller)
  press(.space, controller)
  #expect(document.text == "Don't ")
}

@MainActor
@Test func anUnshiftedWordIsNotCapitalizedByACorrection() {
  let (controller, document) = typing()
  press(.shift, controller)
  type("dont", into: controller)
  press(.space, controller)
  #expect(document.text == "don't ")
}

@MainActor
@Test func deletingBackToNothingClearsTheWordsCapital() {
  // Walking a word back to empty must forget its casing too, or the next word inherits
  // a capital nobody typed. Tested from the middle of a sentence, because at the start
  // of an empty field a capital is exactly what the stock keyboard gives you and the
  // assertion would not be about the word's own casing any more.
  let (controller, document) = typing()
  type("go", into: controller)
  press(.space, controller)
  type("dont", into: controller)
  for _ in 0..<4 { press(.delete, controller) }
  #expect(document.text == "Go ")
  type("dont", into: controller)
  press(.space, controller)
  #expect(document.text == "Go don't ")
}

@MainActor
@Test func deletingBackToAnEmptyFieldRestoresTheCapital() {
  // The other half of the rule above: emptying the field puts the cursor back at the
  // start of a sentence, and the stock keyboard capitalizes there.
  let (controller, document) = typing()
  type("dont", into: controller)
  for _ in 0..<4 { press(.delete, controller) }
  #expect(document.text.isEmpty)
  type("dont", into: controller)
  press(.space, controller)
  #expect(document.text == "Don't ")
}

@MainActor
@Test func theBarIsCasedTheWayACommitWouldBe() {
  // Each bubble shows the text tapping it inserts. On a fresh, shifted keyboard that
  // means the capital appears in the bar too, not only in the field.
  let (controller, document) = typing()
  type("dont", into: controller)
  #expect(controller.bar.literal == "Dont")
  #expect(controller.bar.primary == "Don't")
  controller.commitBubble(.primary, text: controller.bar.primary!)
  #expect(document.text == "Don't ")
}

@MainActor
@Test func anUncorrectedWordKeepsItsCapitalToo() {
  // The other branch of the commit policy, on a fresh keyboard. A non-word is left alone,
  // so nothing is re-inserted and the capital survives by doing nothing — but the two
  // branches have to agree, or the capital would depend on whether a correction fired.
  let (controller, document) = typing()
  type("xkqjv", into: controller)
  press(.space, controller)
  #expect(document.text == "Xkqjv ")
}

@MainActor
@Test func deleteThenRetypeRestoresTheCapital() {
  // Walking back into a word must not lose its casing: the first tap is still the first
  // tap, and the word is still the start of a sentence.
  let (controller, document) = typing()
  type("dont", into: controller)
  press(.delete, controller)
  let t = controller.geometry.key(for: "t")!
  controller.handle(t, at: t.center)
  press(.space, controller)
  #expect(document.text == "Don't ")
}

// MARK: - Caps lock

/// SPEC.md section 8: a double tap on shift latches, and a latch survives a word boundary.
///
/// This is the state a `Bool` could not hold. Before `ShiftState` existed the second tap
/// simply undid the first, so the only way to type two capitals in a row was a field that
/// had asked for `.allCharacters`.
@MainActor
@Test func aDoubleTapOnShiftLatchesAndSurvivesASpace() {
  let (controller, document) = typing()
  // Two strikes, on a keyboard auto-shift has already armed — which is the pair a person
  // actually makes, and the pair the first version of this rule got wrong.
  press(.shift, controller, at: 10.0)
  press(.shift, controller, at: 10.1)
  #expect(controller.shift == .locked)
  // Real words, because a space commits through the corrector: "ab" comes back "an".
  type("the", into: controller)
  press(.space, controller)
  type("cat", into: controller)
  #expect(document.text == "THE CAT")
}

/// The bar under caps lock offers what caps lock would commit.
///
/// The left slot's whole claim is "this is what you typed", and tapping any slot replaces
/// the word in the field with that slot's text. Under caps lock the field had `DEF` and the
/// bar said `Def`, so the one tap that should have been a no-op rewrote the word — seen on
/// a simulator, 2026-09-06, and the reason `WordInProgress` carries a `WordCasing` rather
/// than a flag.
@MainActor
@Test func theBarIsUpperCasedUnderCapsLock() {
  let (controller, document) = typing()
  press(.shift, controller, at: 10.0)
  press(.shift, controller, at: 10.1)
  #expect(controller.shift == .locked)
  type("cat", into: controller)
  #expect(document.text == "CAT")
  #expect(controller.bar.literal == "CAT")
  for candidate in [controller.bar.primary, controller.bar.secondary].compactMap({ $0 }) {
    #expect(candidate == candidate.uppercased())
  }
}

/// Two taps far enough apart are two taps, not a latch.
@MainActor
@Test func twoSlowTapsOnShiftAreNotACapsLock() {
  let (controller, _) = typing()
  press(.shift, controller, at: 10.0)  // clear the initial auto-shift
  press(.shift, controller, at: 20.0)  // on
  press(.shift, controller, at: 30.0)  // off again, rather than latched
  #expect(controller.shift == .off)
}

/// A strike on a latched shift releases it, and does not immediately relatch.
@MainActor
@Test func strikingALatchedShiftReleasesIt() {
  let (controller, document) = typing()
  press(.shift, controller, at: 10.0)
  press(.shift, controller, at: 10.1)
  #expect(controller.shift == .locked)
  press(.shift, controller, at: 20.0)
  #expect(controller.shift == .off)
  type("cat", into: controller)
  #expect(document.text == "cat")
}

/// Auto-shift arms a one-shot at a boundary; it does not get to cancel a latch.
@MainActor
@Test func autoShiftDoesNotClearCapsLock() {
  let (controller, _) = typing()
  press(.shift, controller, at: 10.0)
  press(.shift, controller, at: 10.1)
  type("cat", into: controller)
  press(.space, controller)
  #expect(controller.shift == .locked)
}

// MARK: - What a word boundary is

/// **Every boundary commits, and the table is the point rather than the comma.**
///
/// A comma typed after a word, then a space, missed an easy correction. The comma was the report;
/// the defect was that `endWord()`
/// discarded the word at every boundary in `handle`, so by the time the space arrived
/// there was nothing left to correct. A test of the comma alone would pass with the period
/// and the digits still dropping their corrections, which is how the defect survived a
/// full suite in the first place. SPEC.md Appendix A.27.
@MainActor
@Test func everyBoundaryCommitsTheWordItEnds() {
  // Each case types `hrllo`, then the boundary, and expects the correction to have been
  // applied to the letters before the boundary character goes in.
  let cases: [(name: String, boundary: (KeyboardController) -> Void, expected: String)] = [
    ("space", { press(.space, $0) }, "hello "),
    ("return", { press(.newline, $0) }, "hello\n"),
    (
      "comma on the numbers plane",
      {
        press(.plane(.numbers), $0)
        strike(",", $0)
      }, "hello,"
    ),
    (
      "a digit on the numbers plane",
      {
        press(.plane(.numbers), $0)
        strike("5", $0)
      }, "hello5"
    ),
    // **The plane key alone is deliberately not on this list any more.** It inserts no
    // character, so it ends no word, and the correction waits for the character that
    // arrives on the plane it switched to. That is the change of 2026-09-08 that let a
    // shortcut span the trip: SPEC.md A.74, and the case below holds it.
  ]
  for (name, boundary, expected) in cases {
    let (controller, document) = typing()
    press(.shift, controller)
    type("hrllo", into: controller)
    boundary(controller)
    #expect(document.text == expected, "\(name): got \(document.text.debugDescription)")
  }
}

/// **The plane key on its own corrects nothing, and the next character corrects everything
/// the plane key used to.**
///
/// It is the companion to the list above rather than an exception to it: what commits a
/// word is a character that ends it, and the plane key is the one key in the keyboard that
/// inserts nothing at all. Before 2026-09-08 it committed, which is why a shortcut could
/// never reach across it. SPEC.md Appendix A.74.
@MainActor
@Test func thePlaneKeyCorrectsNothingByItself() {
  let (controller, document) = typing()
  press(.shift, controller)
  type("hrllo", into: controller)
  press(.plane(.numbers), controller)
  #expect(document.text == "hrllo")

  strike(",", controller)
  #expect(document.text == "hello,")
}

/// **The apostrophe is not a boundary, and that is why it keeps its own case.**
///
/// It sits inside `don't`, so committing on it would try to correct `don` — which is a
/// real word the rule would leave alone today, but the shape is wrong and the next word
/// with a shorter prefix would not be so lucky. `continuesAWord` already says which
/// characters mean the next tap lands inside a word, and the boundary rule reads it rather
/// than keeping a second list.
@MainActor
@Test func theApostropheIsInsideAWordRatherThanAfterOne() {
  let (controller, document) = typing()
  press(.shift, controller)
  type("don", into: controller)
  press(.plane(.numbers), controller)
  #expect(document.text == "don", "the plane key committed: \(document.text.debugDescription)")
  strike(SmartPunctuation.apostrophe, controller)
  type("t", into: controller)
  press(.space, controller)
  #expect(document.text == "don\u{2019}t ")
}

// MARK: - The double-space period (SPEC.md A.96)

/// A keyboard whose "." Shortcut is stated rather than read off the simulator.
@MainActor
private func typingWithPeriodShortcut(_ on: Bool) -> (KeyboardController, FakeDocument) {
  let document = FakeDocument()
  let controller = KeyboardController(
    width: 430, lexicon: EnglishLexicon.make(), document: document, autocorrection: { .standard },
    periodShortcut: { on }, smartPunctuation: { true })
  return (controller, document)
}

/// Stock's own example: two quick spaces after a word are a period and a space, and the
/// sentence after it starts with a capital.
@MainActor
@Test func twoQuickSpacesAfterAWordAreAPeriod() {
  let (controller, document) = typingWithPeriodShortcut(true)
  type("hi", into: controller)
  press(.space, controller, at: 10)
  press(.space, controller, at: 10.3)
  #expect(document.text == "Hi. ")
  #expect(controller.isShifted)
}

/// The window is stock's, measured: 1.25 s still makes the period and 1.3 s does not.
@MainActor
@Test func aSlowSecondSpaceIsASpace() {
  let (controller, document) = typingWithPeriodShortcut(true)
  type("hi", into: controller)
  press(.space, controller, at: 10)
  press(.space, controller, at: 11.3)
  #expect(document.text == "Hi  ")
}

/// **The system switch is the whole of whether it happens.** Off, two quick spaces are two
/// spaces and nothing else is different.
@MainActor
@Test func theSystemSwitchOffLeavesTwoSpaces() {
  let (controller, document) = typingWithPeriodShortcut(false)
  type("hi", into: controller)
  press(.space, controller, at: 10)
  press(.space, controller, at: 10.3)
  #expect(document.text == "Hi  ")
}

/// A third quick space is a plain space, because `. ` is in front of it. Stock does the same.
@MainActor
@Test func aThirdQuickSpaceIsASpace() {
  let (controller, document) = typingWithPeriodShortcut(true)
  type("hi", into: controller)
  press(.space, controller, at: 10)
  press(.space, controller, at: 10.3)
  press(.space, controller, at: 10.6)
  #expect(document.text == "Hi.  ")
}

/// The correction goes in before the period, which is stock's order (A.96 measured `teh` and
/// two spaces giving `the.`): here `dont` and two spaces is `don't. `, never `dont. `.
@MainActor
@Test func theCorrectionLandsBeforeThePeriod() {
  let (controller, document) = typingWithPeriodShortcut(true)
  press(.shift, controller)
  type("dont", into: controller)
  press(.space, controller, at: 10)
  press(.space, controller, at: 10.3)
  #expect(document.text == "don't. ")
}

/// **Anything inserted between the two spaces ends the pair.** `hi`, space, `x`, space is a
/// word after a space, and the second space has a letter in front of it, not the first space.
@MainActor
@Test func aCharacterBetweenTheSpacesEndsThePair() {
  let (controller, document) = typingWithPeriodShortcut(true)
  type("hi", into: controller)
  press(.space, controller, at: 10)
  type("a", into: controller)
  press(.space, controller, at: 10.3)
  press(.space, controller, at: 10.6)
  // The pair is the last two spaces, and it is a pair: the period follows `a`.
  #expect(document.text == "Hi a. ")
}

/// A delete between them leaves no space in front of the second, so it is a plain space.
@MainActor
@Test func aDeleteBetweenTheSpacesLeavesASpace() {
  let (controller, document) = typingWithPeriodShortcut(true)
  type("hi", into: controller)
  press(.space, controller, at: 10)
  press(.delete, controller, at: 10.1)
  press(.space, controller, at: 10.3)
  #expect(document.text == "Hi ")
}

/// An empty field: two quick spaces make no period, because there is nothing to end.
@MainActor
@Test func twoSpacesInAnEmptyFieldAreSpaces() {
  let (controller, document) = typingWithPeriodShortcut(true)
  press(.space, controller, at: 10)
  press(.space, controller, at: 10.3)
  #expect(document.text == "  ")
}

