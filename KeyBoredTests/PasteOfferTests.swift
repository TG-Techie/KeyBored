// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md Appendix A.48 — what iOS does about a paste from a keyboard extension, and why
//   the button is a UIPasteControl.
//   SPEC.md Appendix A.49 — why the rule cannot be about how recently anything was copied.

import CoreGraphics
import Testing
import UIKit

@testable import KeyBored

/// A cache store that keeps nothing between tests and counts what it was asked.
///
/// **Every `BarRule` in this file is given one, and that is not a style choice.** The real
/// store is a file in the app group, and the test bundle runs inside the container app, so
/// it reaches the same file the app and the keyboard use: without this, one test's clipboard
/// read would be answered from a file another test wrote, and from a file left behind by the
/// last time somebody used the app on this simulator. `AGENTS.md` has the general form —
/// every piece of device state a test depends on is stated in the test.
private final class StubPasteCacheStore: PasteCacheStore, @unchecked Sendable {
  private var cache: PasteCache?

  init(_ cache: PasteCache? = nil) { self.cache = cache }

  func load() -> PasteCache? { cache }

  func save(_ cache: PasteCache) { self.cache = cache }
  func clear() { cache = nil }
}

@MainActor
private final class Sink: TextDocument {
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
private func makeKeyboard(
  clipboardHasText: Bool, secure: Bool = false,
) -> (KeyboardController, KeyboardView, Sink) {
  makeKeyboard(clipboard: StubClipboard(hasText: clipboardHasText), secure: secure)
}

/// The same, for a test that needs to change what is on the clipboard or which offer is set.
@MainActor
private func makeKeyboard(
  clipboard: any Clipboard, offer: PasteOffer = .conventional, secure: Bool = false,
) -> (KeyboardController, KeyboardView, Sink) {
  let document = Sink()
  if secure { document.traits = DocumentTraits(isSecure: true) }
  let controller = KeyboardController(
    width: 402, lexicon: EnglishLexicon.make(), document: document, autocorrection: { .standard })
  let view = KeyboardView(
    frame: CGRect(x: 0, y: 0, width: 402, height: StockMetrics.totalHeight(forWidth: 402)))
  view.barRule = BarRule(clipboard: clipboard, offer: { offer }, store: StubPasteCacheStore())
  view.apply(controller)
  return (controller, view, document)
}

@MainActor
private func type(_ characters: String, on controller: KeyboardController) {
  for character in characters {
    let key = controller.geometry.key(for: character)!
    controller.handle(key, at: key.center)
  }
}

// MARK: - The two conditions for the offer

/// Both halves have to hold, so each one alone is tested for keeping the offer away.
///
/// The paste button only shows when there is something to paste and the user is not typing.
@MainActor
@Test func theOfferNeedsSomethingOnTheClipboard() {
  let (_, empty, _) = makeKeyboard(clipboardHasText: false)
  #expect(empty.barContent == .candidates(.empty))

  let (_, full, _) = makeKeyboard(clipboardHasText: true)
  #expect(full.barContent.isOfferingPaste)
}

/// **The offer yields the strip while a word is being typed and takes it back afterwards.**
///
/// **The first keystroke ends the offer for the rest of the presentation, and deleting back
/// to an empty field does not bring it back.**
///
/// **These two tests asserted the opposite until 2026-09-08 and both wordings are kept**,
/// because neither was describing a defect. They were describing a decision, and the
/// decision reversed.
///
/// Through 0.0.24 the offer latched away on the first keystroke. Showing it whenever present was
/// judged broken, and the offer stepped aside only for a word in progress. So 0.0.25 through
/// 0.0.31 gave the strip back after every word, and the test below asserted that in as many
/// words: "the strip is never gone for the rest of a presentation, it is only ever borrowed by
/// a word."
///
/// On 2026-09-08 the latch came back. Typing brought the offer back at every word boundary,
/// which was judged unwelcome, and every return of the offer is a fresh look at the clipboard.
/// With the app's Paste from Other Apps at Allow, iOS announces each one with a banner.
///
/// **A prediction takes the strip and the offer comes back when the bar empties**, which is
/// `BarRule` ruling 6.
///
/// Rule 5, which this replaced after one commit, was that nothing about the typing hides the
/// offer at all. Measured on a 430pt device the same morning, that meant the prediction
/// bubbles never appeared while the clipboard had text, because `BarContent` carries one arm
/// at a time. The cost was shown, and the rule was replaced.
///
/// A keystroke, a whole word, a word boundary and a delete back to nothing are the four
/// states the earlier rules turned on, so all four are asserted here rather than one. Under
/// ruling 6 the first two are the candidates' and the last two are the offer's.
@MainActor
@Test func aPredictionTakesTheStripAndGivesItBackWhenTheBarEmpties() {
  let (controller, view, document) = makeKeyboard(clipboardHasText: true)
  #expect(view.barContent.isOfferingPaste)

  type("c", on: controller)
  view.apply(controller)
  #expect(controller.bar.hasPrediction)
  #expect(view.barContent == .candidates(controller.bar))

  type("at", on: controller)
  view.apply(controller)
  #expect(controller.bar.hasPrediction)
  #expect(view.barContent == .candidates(controller.bar))

  // The space commits the word and leaves nothing in progress, so the bar empties and the
  // offer is what is left.
  let space = controller.geometry.keys.first { $0.role == .space }!
  controller.handle(space, at: space.center)
  view.apply(controller)
  #expect(view.barContent.isOfferingPaste)

  for _ in 0..<4 {
    let delete = controller.geometry.keys.first { $0.role == .delete }!
    controller.handle(delete, at: delete.center)
  }
  view.apply(controller)
  #expect(document.text.isEmpty)
  #expect(view.barContent.isOfferingPaste)
}

/// **What was judged unwelcome was the reading, not the button**, so the property rule 4 was
/// really protecting is the one asserted here: an offer that never goes away never comes
/// back, and a word boundary costs no fresh look at the clipboard.
///
/// **Under ruling 6 the offer does leave the strip and come back once a word**, which is the
/// exact cycle that was complained about, in its visible half. The read count is the whole
/// of what protects against the half that cost something. `BarRule.previewText()`
/// counts reads per distinct clipboard rather than per appearance of the button, and this is
/// the test that says so.
@MainActor
@Test func aWordBoundaryCostsNoFreshLookAtTheClipboard() {
  let clipboard = CountingClipboard(text: "hello")
  let (controller, view, _) = makeKeyboard(clipboard: clipboard, offer: .preview)
  #expect(view.barContent.isOfferingPaste)
  let readsAfterFirstOffer = clipboard.textAsks

  for _ in 0..<3 {
    type("cat", on: controller)
    let space = controller.geometry.keys.first { $0.role == .space }!
    controller.handle(space, at: space.center)
    view.apply(controller)
  }
  #expect(view.barContent.isOfferingPaste)
  #expect(clipboard.textAsks == readsAfterFirstOffer)
}

/// **A run that continues a word already in the field keeps the offer**, and this is the
/// test that separates ruling 6 from rule 3, which was rejected.
///
/// Rule 3 withheld the offer because a word was in progress. Ruling 6 withholds it only when
/// there is a prediction to draw. Here a word is in progress and there is no bar at all — an
/// unanchored run gets none, because the left bubble's job is to say "this is what you
/// typed" and these taps are a fragment of a word already in the field. So the two rules
/// disagree on this case and on no other, which is what makes it worth its own test rather
/// than a variant of the one above.
@MainActor
@Test func anUnanchoredRunKeepsTheOfferAndShowsNoCandidates() {
  let (controller, view, document) = makeKeyboard(clipboardHasText: true)
  document.text = "cat"
  controller.documentDidChange()
  type("s", on: controller)
  view.apply(controller)

  #expect(controller.bar == .empty)
  #expect(view.barContent.isOfferingPaste)
}

/// **A password field never gets the offer**, whatever is on the clipboard.
///
/// This is a lean rather than an absolute. A secure field also
/// gets no bar, so without this clause the offer would stand there permanently — the same
/// divergence the unanchored run above turns on, arrived at from the other direction.
@MainActor
@Test func aPasswordFieldNeverGetsTheOffer() {
  let (controller, view, _) = makeKeyboard(clipboardHasText: true, secure: true)
  #expect(!view.barContent.isOfferingPaste)

  type("a", on: controller)
  view.apply(controller)
  #expect(!view.barContent.isOfferingPaste)
}

// MARK: - What the offer costs the strip

/// While the offer is up the strip is the button's, and a touch in it resolves to nothing
/// this view acts on.
///
/// **This is the invariant the sum type exists for.** A bar slot and a paste offer cannot
/// both be what a point in the strip means, and the way that is guaranteed is that
/// `BarContent` has one arm at a time rather than a flag beside the words.
///
/// Asserted through `target(at:)` rather than through `hitTest`, because a
/// `UIPasteControl` reports no size until the system has drawn it — detached or in a key
/// window, `sizeThatFits(_:)` and `systemLayoutSizeFitting(_:)` both answer zero, measured
/// 2026-09-07 — so a synchronous test of where the button *is* would pass on an empty
/// frame. What can be asserted here is what a point in the strip *means*, which is the
/// part this project owns.
@MainActor
@Test func theStripBelongsToThePasteButtonWhileItIsOffered() {
  let (_, view, _) = makeKeyboard(clipboardHasText: true)
  #expect(view.isOfferingPasteForTesting)

  var x: CGFloat = 0
  while x < view.bounds.width {
    var y: CGFloat = 0
    while y < StockMetrics.suggestionBarHeight {
      #expect(view.bubbleSlotForTesting(at: CGPoint(x: x, y: y)) == nil)
      y += 5
    }
    x += 1
  }
}

/// And once the offer is gone the strip is three word slots again, all the way across.
///
/// **Two things end it and the clipboard emptying is the one tested here**, because it is
/// the one that leaves the bar with nothing in it — three empty slots, drawn all the way
/// across, which is what an empty stock bar does too. A prediction ends the offer as well,
/// by ruling 6, and `aPredictionTakesTheStripAndGivesItBackWhenTheBarEmpties` is that case.
/// Either way `BarContent` has one arm, so no point in the strip is ever both.
@MainActor
@Test func theStripGoesBackToTheKeyboardWhenTheOfferDoes() {
  let clipboard = CountingClipboard(text: "hello")
  let (controller, view, _) = makeKeyboard(clipboard: clipboard, offer: .conventional)
  #expect(view.isOfferingPasteForTesting)

  clipboard.empty()
  view.clipboardMayHaveChanged()
  view.apply(controller)
  #expect(!view.isOfferingPasteForTesting)

  var seen: Set<BubbleSlot> = []
  var x: CGFloat = 0
  while x < view.bounds.width {
    let slot = view.bubbleSlotForTesting(at: CGPoint(x: x, y: StockMetrics.suggestionBarHeight / 2))
    #expect(slot != nil)
    slot.map { seen.insert($0) }
    x += 1
  }
  #expect(seen == Set(BubbleSlot.allCases))
}

// MARK: - What arrives from the clipboard

/// Pasted text is a word boundary, so a word in progress is committed before it lands.
///
/// The button cannot be reached in this state today — it is gone by the first keystroke —
/// and the rule is asserted anyway, because it is about what pasting *is*. A later
/// heuristic that offers the button mid sentence has to inherit this rather than remember
/// to add it.
@MainActor
@Test func pastedTextCommitsTheWordInFrontOfIt() {
  let (controller, _, document) = makeKeyboard(clipboardHasText: true)
  type("hrllo", on: controller)
  controller.insertPastedText("PASTED")

  // Auto-shift is standing when the keyboard comes up, so the corrected word is
  // capitalized. That is the commit doing its ordinary job, and the point of the test is
  // that it happened at all before the pasted run landed.
  #expect(document.text == "HelloPASTED")
}

/// Nothing about the pasted text reaches the bar, which is what `PRIVACY.md` promises for
/// every character this keyboard did not tap out itself.
@MainActor
@Test func pastedTextIsNotScoredIntoTheBar() {
  let (controller, view, _) = makeKeyboard(clipboardHasText: true)
  controller.insertPastedText("something long from elsewhere")
  view.apply(controller)

  #expect(controller.bar == .empty)
  #expect(view.bubbleTitlesForTesting == ["", "", ""])
}

/// **The offer stands once it has been taken.** Pasting is not typing, so the latch that
/// ends the offer does not fire on it, and a second paste needs no dismissal to get back to.
///
/// **This assertion has been both ways three times, and all three belong in the record.**
/// Away under the original latch through 0.0.24; present from 0.0.25, when the offer was meant
/// to stay until the keyboard went away; away again on 2026-09-08 when the typing latch came
/// back and a paste was folded into it; and present again that morning, when the fold was
/// rejected as an assumption about users and their use cases.
///
/// **What was wrong was the reasoning, not only the answer.** The fold was justified here as
/// following one flag rather than forking it, and that argument was doing work a measurement
/// should have done: nobody had asked what somebody who pastes once wants next. The flag was
/// one flag because it had been written as one, and it now records the origin instead, so
/// the return key keeps the latch A.13 measured on stock and the offer keeps its own.
@MainActor
@Test func theOfferStandsAfterItHasBeenTaken() {
  let (controller, view, _) = makeKeyboard(clipboardHasText: true)
  #expect(view.barContent.isOfferingPaste)

  controller.insertPastedText("PASTED")
  view.apply(controller)
  #expect(view.barContent.isOfferingPaste)
}

/// **A paste still dims nothing**: the return key's rule is "nothing has been typed yet",
/// measured against stock in SPEC.md Appendix A.13, and giving the field text by any route
/// answers it. This is the half of the split flag that keeps the broad meaning, and it is
/// asserted here so that the next narrowing of the offer's latch cannot take it with it.
@MainActor
@Test func aPasteUndimsTheReturnKey() {
  let (controller, _, document) = makeKeyboard(clipboardHasText: true)
  document.traits = DocumentTraits(returnKey: .search, enablesReturnKeyAutomatically: true)
  controller.attach(document)  // The traits are read where the field is attached.
  #expect(controller.returnKeyIsDimmed)

  controller.insertPastedText("PASTED")
  #expect(!controller.returnKeyIsDimmed)
}

// MARK: - The clipboard moving while the keyboard is already on screen
//
// SPEC.md Appendix A.49, corrected 2026-09-07. The paste prompt was not reliable when the
// keyboard was used outside the app itself.

/// A clipboard whose answers can change between questions, which the struct stub cannot do.
///
/// `BarRule` takes `any Clipboard` and a struct is copied into it, so a test that needs the
/// clipboard to move underneath a live rule needs a reference. `@unchecked Sendable` because
/// every use of it is on the main actor inside one test.
private final class MovingClipboard: Clipboard, @unchecked Sendable {
  var hasText: Bool
  var changeCount: Int
  var text: String? { hasText ? "clipboard" : nil }

  init(hasText: Bool, changeCount: Int = 0) {
    self.hasText = hasText
    self.changeCount = changeCount
  }
}

/// **The defect, in one test: text arriving on the clipboard with the keyboard already up.**
///
/// Nothing about the typing changes, so nothing calls `apply(_:)`, so before the poll the
/// strip went on showing the answer it reached at the last keystroke. Measured on a device
/// simulator in two hosts and in the container app's own try-it field before this was
/// written; this is the same sequence with the clipboard held in a test.
@MainActor @Test func aCopyWhileTheKeyboardIsUpReachesTheStrip() {
  let clipboard = MovingClipboard(hasText: false, changeCount: 7)
  let document = Sink()
  let controller = KeyboardController(
    width: 402, lexicon: EnglishLexicon.make(), document: document)
  let view = KeyboardView(
    frame: CGRect(x: 0, y: 0, width: 402, height: StockMetrics.totalHeight(forWidth: 402)))
  view.barRule = BarRule(clipboard: clipboard, store: StubPasteCacheStore())
  view.apply(controller)
  #expect(!view.barContent.isOfferingPaste)

  clipboard.hasText = true
  clipboard.changeCount = 8
  view.clipboardMayHaveChanged()
  #expect(view.barContent.isOfferingPaste)
}

/// **A count that has not moved asks nothing**, which is what keeps the poll cheap: the
/// rule is only re-run when the one number iOS will answer for free has changed.
@MainActor @Test func aStillClipboardIsNotAskedAgain() {
  let clipboard = MovingClipboard(hasText: false, changeCount: 7)
  let document = Sink()
  let controller = KeyboardController(
    width: 402, lexicon: EnglishLexicon.make(), document: document)
  let view = KeyboardView(
    frame: CGRect(x: 0, y: 0, width: 402, height: StockMetrics.totalHeight(forWidth: 402)))
  view.barRule = BarRule(clipboard: clipboard, store: StubPasteCacheStore())
  view.apply(controller)

  // The clipboard is lying: its contents changed and its counter did not. The strip is
  // entitled to go on believing what it was told, and this pins that it does.
  clipboard.hasText = true
  view.clipboardMayHaveChanged()
  #expect(!view.barContent.isOfferingPaste)
}

/// **A tick cannot invent a state**, which is the invariant that makes the poll safe to
/// leave in place: it re-runs the rule on the state the view was last given and never
/// reaches for a controller.
///
/// This used to be asserted with a word in progress, because a word in progress kept the
/// offer away. Since `BarRule` rule 5 nothing about the typing does, so the case is put
/// through the one gate that is left — a secure field, where a copy must still not raise the
/// offer. The invariant is the same one; only the state that shows it has moved.
@MainActor @Test func aTickDoesNotForgetWhichFieldItIsIn() {
  let clipboard = MovingClipboard(hasText: false, changeCount: 1)
  let document = Sink()
  document.traits = DocumentTraits(isSecure: true)
  let controller = KeyboardController(
    width: 402, lexicon: EnglishLexicon.make(), document: document)
  let view = KeyboardView(
    frame: CGRect(x: 0, y: 0, width: 402, height: StockMetrics.totalHeight(forWidth: 402)))
  view.barRule = BarRule(clipboard: clipboard, store: StubPasteCacheStore())
  type("hel", on: controller)
  view.apply(controller)

  clipboard.hasText = true
  clipboard.changeCount = 2
  view.clipboardMayHaveChanged()
  #expect(!view.barContent.isOfferingPaste)
}

/// The clipboard emptying while the keyboard is up takes the offer away again, which is the
/// same rule read backwards and is the case a one-way check would have missed.
@MainActor @Test func aClipboardEmptyingTakesTheOfferAway() {
  let clipboard = MovingClipboard(hasText: true, changeCount: 3)
  let document = Sink()
  let controller = KeyboardController(
    width: 402, lexicon: EnglishLexicon.make(), document: document)
  let view = KeyboardView(
    frame: CGRect(x: 0, y: 0, width: 402, height: StockMetrics.totalHeight(forWidth: 402)))
  view.barRule = BarRule(clipboard: clipboard, store: StubPasteCacheStore())
  view.apply(controller)
  #expect(view.barContent.isOfferingPaste)

  clipboard.hasText = false
  clipboard.changeCount = 4
  view.clipboardMayHaveChanged()
  #expect(!view.barContent.isOfferingPaste)
}

// MARK: - The control that turns the offer off

/// A clipboard that records being asked, so a test can assert that nothing touched it
/// rather than only that nothing was drawn from it. A class because the counter has to
/// survive the value being copied into `BarRule`.
private final class CountingClipboard: Clipboard, @unchecked Sendable {
  private(set) var hasTextAsks = 0
  private(set) var changeCountAsks = 0
  private(set) var textAsks = 0

  /// What is on it, and the number that says which clipboard this is. Both are settable so
  /// that a test can do the one thing that now ends the offer — empty the clipboard — and
  /// `changeCount` has to move with the contents or `BarRule`'s cache answers from the old
  /// one, which is a real clipboard's behaviour and not a convenience.
  private var contents: String?
  private var count: Int

  init(text: String? = "clipboard", changeCount: Int = 0) {
    self.contents = text
    self.count = changeCount
  }

  func empty() {
    contents = nil
    count += 1
  }

  var hasText: Bool {
    hasTextAsks += 1
    return contents != nil
  }

  var changeCount: Int {
    changeCountAsks += 1
    return count
  }

  /// Counted separately from `hasText`, because the whole point of the three states is
  /// that only one of them reaches this one. A test that counted them together could not
  /// tell the conventional offer from the preview.
  var text: String? {
    textAsks += 1
    return contents
  }
}

/// The offer is something a person can switch off. Off means the strip carries candidates,
/// which is what it carries while a word is in progress, so there is no gap where a button
/// was.
@MainActor
@Test func theStripCarriesCandidatesWhenTheOfferIsSwitchedOff() {
  let document = Sink()
  let controller = KeyboardController(
    width: 402, lexicon: EnglishLexicon.make(), document: document)
  let view = KeyboardView(
    frame: CGRect(x: 0, y: 0, width: 402, height: StockMetrics.totalHeight(forWidth: 402)))
  view.barRule = BarRule(clipboard: StubClipboard(hasText: true), offer: { .off })
  view.apply(controller)
  #expect(!view.isOfferingPasteForTesting)
}

/// **Switched off means the pasteboard is not touched, not merely that no button is
/// drawn.** The keyboard polls `changeCount` twice a second for the whole time it is on
/// screen, so a rule that answered "no offer" while the poll kept reading would leave the
/// control doing nothing a person could observe. Asserted against a clipboard that counts
/// its own reads rather than against the drawing.
@MainActor
@Test func nothingTouchesTheClipboardWhileTheOfferIsSwitchedOff() {
  let clipboard = CountingClipboard()
  let document = Sink()
  let controller = KeyboardController(
    width: 402, lexicon: EnglishLexicon.make(), document: document)
  let view = KeyboardView(
    frame: CGRect(x: 0, y: 0, width: 402, height: StockMetrics.totalHeight(forWidth: 402)))
  view.barRule = BarRule(clipboard: clipboard, offer: { .off }, store: StubPasteCacheStore())
  view.apply(controller)
  type("hi", on: controller)
  view.apply(controller)
  for _ in 0..<10 { view.clipboardMayHaveChanged() }
  #expect(clipboard.hasTextAsks == 0)
  #expect(clipboard.changeCountAsks == 0)
}

/// The same keyboard with the offer on does ask, so the test above is measuring the switch
/// and not a stub that was never wired up.
@MainActor
@Test func theClipboardIsAskedWhileTheOfferIsOn() {
  let clipboard = CountingClipboard()
  let document = Sink()
  let controller = KeyboardController(
    width: 402, lexicon: EnglishLexicon.make(), document: document)
  let view = KeyboardView(
    frame: CGRect(x: 0, y: 0, width: 402, height: StockMetrics.totalHeight(forWidth: 402)))
  view.barRule = BarRule(clipboard: clipboard, offer: { .conventional }, store: StubPasteCacheStore())
  view.apply(controller)
  #expect(clipboard.changeCountAsks > 0)
  #expect(clipboard.hasTextAsks > 0)
}

/// **The preview reads the clipboard's contents once, however many times the strip is
/// decided.** This was a defect seen on a phone, and it is asserted by counting
/// rather than by looking at what is drawn.
///
/// With the preview switched on and Paste from Other Apps at Allow, iOS announced every
/// read with a banner sliding down from the top of the screen. The
/// strip is decided on presentation, on every keystroke, on every document change and on
/// every tick of the half-second poll, and before this each of those was another read.
///
/// Ten polls and a keystroke here. One read is the whole budget: the clipboard's identity is
/// its `changeCount` and the stub's never moves.
@MainActor
@Test func thePreviewReadsTheClipboardOncePerClipboard() {
  let clipboard = CountingClipboard()
  let document = Sink()
  let controller = KeyboardController(
    width: 402, lexicon: EnglishLexicon.make(), document: document)
  let view = KeyboardView(
    frame: CGRect(x: 0, y: 0, width: 402, height: StockMetrics.totalHeight(forWidth: 402)))
  view.barRule = BarRule(clipboard: clipboard, offer: { .preview }, store: StubPasteCacheStore())
  view.apply(controller)
  #expect(view.barContent.isOfferingPaste)
  for _ in 0..<10 { view.clipboardMayHaveChanged() }
  #expect(clipboard.textAsks == 1)
}

/// **The unwelcome part was the reading**, and this is the half of it that survives rule 5:
/// reading the clipboard on and after every word.
///
/// **Under ruling 6 a prediction silences the poll as well as taking the strip, and that is
/// the same argument the secure field already made.** While the candidates hold the strip no
/// clipboard can change what is drawn, so asking `changeCount` twice a second would be
/// reading `UIPasteboard` for an answer nothing would act on. The bar emptying is a
/// controller change, and a controller change runs the rule again, so nothing is missed by
/// going quiet.
///
/// **The read count is asserted separately from the poll count and that separation is the
/// point.** `changeCount` is silent, measured in A.49; reading the contents is what raises
/// iOS's alert or its banner. So the two counts answer two different questions and a test
/// that watched only one of them would pass on a keyboard that read once a word.
@MainActor
@Test func aPredictionSilencesThePollAndTheTextIsStillReadOnlyOnce() {
  let clipboard = CountingClipboard()
  let document = Sink()
  let controller = KeyboardController(
    width: 402, lexicon: EnglishLexicon.make(), document: document)
  let view = KeyboardView(
    frame: CGRect(x: 0, y: 0, width: 402, height: StockMetrics.totalHeight(forWidth: 402)))
  view.barRule = BarRule(clipboard: clipboard, offer: { .preview }, store: StubPasteCacheStore())
  view.apply(controller)
  #expect(clipboard.textAsks == 1)

  type("a", on: controller)
  view.apply(controller)
  #expect(controller.bar.hasPrediction)
  let countsWithAPrediction = clipboard.changeCountAsks
  for _ in 0..<10 { view.clipboardMayHaveChanged() }
  #expect(clipboard.changeCountAsks == countsWithAPrediction)

  // The word ends, the bar empties, the offer comes back and the poll with it — and the
  // text is not read again, because it is the same clipboard.
  let space = controller.geometry.keys.first { $0.role == .space }!
  controller.handle(space, at: space.center)
  view.apply(controller)
  #expect(view.barContent.isOfferingPaste)
  let countsWithTheOffer = clipboard.changeCountAsks
  for _ in 0..<10 { view.clipboardMayHaveChanged() }
  #expect(clipboard.changeCountAsks > countsWithTheOffer)
  #expect(clipboard.textAsks == 1)
}

/// An ordinary field with an empty bar, which under ruling 6 is the state the offer is
/// allowed in: no prediction, and not secure.
private let nothingTyped = TypingState(candidates: .empty, isSecure: false)

/// A clipboard that has text on it and will not say what it is, which is what iOS's own
/// alert makes the real one do until the person allows the read.
private final class WithheldClipboard: Clipboard, @unchecked Sendable {
  private(set) var textAsks = 0
  var allowed = false
  var hasText: Bool { true }
  var changeCount: Int { 7 }

  var text: String? {
    textAsks += 1
    return allowed ? "clipboard" : nil
  }
}

/// A clipboard that answers nothing until the read is allowed, which is what the real one
/// does before iOS's alert has been agreed to: `hasStrings` is false as well.
private final class OpaqueClipboard: Clipboard, @unchecked Sendable {
  private(set) var textAsks = 0
  var hasText: Bool { false }
  var changeCount: Int { 3 }

  var text: String? {
    textAsks += 1
    return nil
  }
}

/// **The read happens even when `hasText` says no, because the read is what raises iOS's
/// alert.** Measured in Messages on 2026-09-08: before a person has allowed a read,
/// `hasStrings` answers false too, so a preview rule that asked it first would never read,
/// never ask, and never be allowed. The offer could not appear at all.
@MainActor
@Test func thePreviewAsksTheClipboardEvenWhenItSaysItHasNothing() {
  let clipboard = OpaqueClipboard()
  var rule = BarRule(clipboard: clipboard, offer: { .preview }, store: StubPasteCacheStore())
  let content = rule.content(for: nothingTyped)

  #expect(clipboard.textAsks == 1)
  #expect(!content.isOfferingPaste)
}

/// **A read that is withheld draws no offer, and this test asserted the opposite until
/// 2026-09-09.**
///
/// It used to stand the button up on `hasText`, on the reasoning that a withheld read means
/// iOS's alert is on screen and about to be answered. That case was ruled out: the setting is
/// always either Allow or Deny once answered. With Paste from Other Apps at Allow a read answers and this is never reached; at Deny it is
/// permanent, and a button that is always present and can never insert anything is worse
/// than no button, because nothing a person does resolves it.
///
/// **The read still happens**, which is what raises the alert for anyone on Ask anyway —
/// `thePreviewAsksTheClipboardEvenWhenItSaysItHasNothing` holds that. The offer appears on
/// the recompute after they answer rather than standing empty during it, which is also what
/// closes the one-behind preview measured five times out of five on 2026-09-09.
@MainActor
@Test func aWithheldPreviewOffersNothing() {
  var rule = BarRule(
    clipboard: WithheldClipboard(), offer: { .preview }, store: StubPasteCacheStore(),
  )
  #expect(!rule.content(for: nothingTyped).isOfferingPaste)
}

/// **A read that saw nothing is asked again**, because `nil` from the pasteboard means the
/// person has not answered the alert yet and not that the clipboard is empty. Caching it
/// made a refusal permanent for that clipboard: allow the alert, bring the keyboard back,
/// and the preview never arrived.
@MainActor
@Test func aWithheldPreviewIsAskedAgainAndArrivesWhenItIsAllowed() {
  let clipboard = WithheldClipboard()
  var rule = BarRule(clipboard: clipboard, offer: { .preview }, store: StubPasteCacheStore())
  _ = rule.content(for: nothingTyped)
  _ = rule.content(for: nothingTyped)
  #expect(clipboard.textAsks == 2)

  clipboard.allowed = true
  if case .paste(let preview) = rule.content(for: nothingTyped) {
    #expect(preview == "clipboard")
  } else {
    Issue.record("the offer went away once the read was allowed")
  }
}

// MARK: - The cache that outlives the extension's process
//
// SPEC.md Appendix A.77. The defect these were written from was a build that still pasted
// every time the app switched. Switching
// apps builds a new extension process, and everything the old one had read went with it.

/// **A rule built fresh, with the store already warm, answers without touching the
/// clipboard.** This is the whole of the fix: the process is new, the in-memory cache is
/// empty, and the answer still arrives, so iOS has nothing to tell the person about.
@MainActor
@Test func aStoredReadAnswersAKeyboardThatHasJustBeenBuilt() {
  let clipboard = CountingClipboard(changeCount: 4)
  let store = StubPasteCacheStore(PasteCache(changeCount: 4, text: "kept"))
  var rule = BarRule(clipboard: clipboard, offer: { .preview }, store: store)

  if case .paste(let preview) = rule.content(for: nothingTyped) {
    #expect(preview == "kept")
  } else {
    Issue.record("the stored clipboard did not reach the strip")
  }
  #expect(clipboard.textAsks == 0)
}

/// **A stored answer for a different clipboard is not used**, because `changeCount` is the
/// clipboard's identity and a stored text is good exactly while that number has not moved.
/// Somebody who copies something new sees the new thing.
@MainActor
@Test func aStoredReadOfAnotherClipboardIsNotUsed() {
  let clipboard = CountingClipboard(changeCount: 9)
  let store = StubPasteCacheStore(PasteCache(changeCount: 4, text: "stale"))
  var rule = BarRule(clipboard: clipboard, offer: { .preview }, store: store)

  if case .paste(let preview) = rule.content(for: nothingTyped) {
    #expect(preview == "clipboard")
  } else {
    Issue.record("the offer went away when the clipboard moved past the stored one")
  }
  #expect(clipboard.textAsks == 1)
  #expect(store.load() == PasteCache(changeCount: 9, text: "clipboard"))
}

/// **A read the person has not allowed yet is not written down.** In memory a cached refusal
/// lasted one presentation; on disk it would last until the clipboard changed, so the rule
/// that a miss is asked again next time matters more here than it did before.
@MainActor
@Test func aWithheldReadIsNotStored() {
  let store = StubPasteCacheStore()
  var rule = BarRule(clipboard: WithheldClipboard(), offer: { .preview }, store: store)

  #expect(!rule.content(for: nothingTyped).isOfferingPaste)
  #expect(store.load() == nil)
}

/// **Clearing the store makes the next keyboard read again**, which is what the container app
/// does when the Paste button leaves the preview state: the text of what you copied does not
/// stay on disk after you have said you do not want it shown.
@MainActor
@Test func clearingTheStoreMakesTheNextKeyboardReadAgain() {
  let store = StubPasteCacheStore(PasteCache(changeCount: 4, text: "kept"))
  store.clear()

  let clipboard = CountingClipboard(changeCount: 4)
  var rule = BarRule(clipboard: clipboard, offer: { .preview }, store: store)
  _ = rule.content(for: nothingTyped)
  #expect(clipboard.textAsks == 1)
}

// MARK: - What the preview says

/// **The preview is the word and then the text in quotes**, not a trailing colon.
@MainActor
@Test func thePreviewQuotesTheClipboard() {
  #expect(
    KeyboardView.previewLabel(for: "ZEBRA", within: 200) == "Paste \u{201C}ZEBRA\u{201D}")
}

/// **The cut is by width, so the same character count fits or does not depending on which
/// characters they are.** This is the case a count of characters could not get right and
/// the reason the rule changed on 2026-09-08: eight `M`s and eight `i`s are the same eight
/// characters and nowhere near the same distance.
@MainActor
@Test func aWideStringIsCutSoonerThanANarrowOneOfTheSameLength() {
  let room: CGFloat = 90
  let wide = KeyboardView.previewLabel(for: String(repeating: "M", count: 40), within: room)
  let narrow = KeyboardView.previewLabel(for: String(repeating: "i", count: 40), within: room)
  #expect(wide.count < narrow.count)
}

/// A width that is not known yet does not cut anything, and the layout asks again once it
/// is. A real keyboard is never a few points wide, so nothing else lands here.
@MainActor
@Test func aPreviewIsNotCutBeforeThereIsAWidthToCutItTo() {
  let long = String(repeating: "a", count: 200)
  #expect(KeyboardView.previewLabel(for: long, within: 0).contains(long))
}

/// The offer is held to a little over half the strip.
@MainActor
@Test func theOfferTakesAboutHalfTheStrip() {
  #expect(KeyboardView.pasteOfferWidthFraction >= 0.5)
  #expect(KeyboardView.pasteOfferWidthFraction <= 0.6)
}

/// **A long clipboard is cut with the closing quote still on it**, which is the whole reason
/// the cut is ours rather than the label's: `.byTruncatingTail` would take the quote off the
/// end and leave an unbalanced one.
@MainActor
@Test func aLongPreviewKeepsItsClosingQuote() {
  let long = String(repeating: "a", count: 200)
  let label = KeyboardView.previewLabel(for: long, within: 120)
  #expect(label.hasPrefix("Paste \u{201C}"))
  #expect(label.hasSuffix("\u{2026}\u{201D}"))
  #expect(label.count < 50)
}

/// A clipboard with newlines in it is one line, because a newline in an attributed string
/// draws as a box in a single-line label.
@MainActor
@Test func aPreviewWithLinesInItIsFoldedToOne() {
  #expect(
    KeyboardView.previewLabel(for: "one\ntwo", within: 200)
      == "Paste \u{201C}one two\u{201D}")
}

/// A pasteboard that holds an empty string: `hasStrings` says yes, and reading it says
/// there is nothing there.
private struct EmptyStringClipboard: Clipboard {
  var hasText: Bool { true }
  var changeCount: Int { 11 }
  var text: String? { "" }
}

/// **An empty clipboard draws no offer, and it used to draw a bare `Paste`.**
///
/// A read that comes back empty and a read that was withheld both used to arrive at the rule
/// as `nil`, so both fell through to `hasStrings` — which answers true for a pasteboard
/// holding an empty string. Reproduced in Messages on 0.0.42 on 2026-09-09: pasteboard set to
/// an empty string, BoreKey presented, and the offer stood with nothing behind it. The preview
/// was being shown with the pasteboard empty.
///
/// The cache exists only to prevent multiple reads; the pasteboard itself is the source of
/// truth. When the pasteboard has answered, its answer is the one that counts, and
/// `hasStrings` is only
/// consulted where it has not answered at all.
@MainActor @Test func anEmptyClipboardDrawsNoOffer() {
  let clipboard = EmptyStringClipboard()
  // The premise, so this cannot pass for the wrong reason: the free question says yes and
  // only the read says no.
  #expect(clipboard.hasText)
  #expect(clipboard.text == "")

  let (_, view, _) = makeKeyboard(clipboard: clipboard, offer: .preview)
  #expect(!view.isOfferingPasteForTesting)
  #expect(view.bubbleTitlesForTesting.allSatisfy { $0.isEmpty })
}

/// The same clipboard with the conventional offer, which never reads and so cannot know.
///
/// **It still shows the button, and that is correct rather than an oversight.** The
/// conventional state is the one a person chose specifically so that this keyboard never
/// reads the clipboard, and `hasStrings` is the only thing it is allowed to ask. Telling an
/// empty string from a full one there would cost exactly the read that state exists to avoid.
@MainActor @Test func theSilentOfferStillStandsOnAnEmptyClipboard() {
  let (_, view, _) = makeKeyboard(clipboard: EmptyStringClipboard(), offer: .conventional)
  #expect(view.isOfferingPasteForTesting)
}

// MARK: - Laying out the offer

/// **A layout pass with nothing new to draw leaves the offer's label alone.**
///
/// The label is the one view in the keyboard placed by constraints, so new text invalidates its
/// intrinsic size, and in the extension UIKit marks the input view as needing layout again.
/// `layOutBar` runs on every pass. Until 2026-11-26 it redrew the label every time, so every pass
/// scheduled the next. The extension spun at 100% CPU whenever the clipboard had text, never
/// finished connecting to its host, and iOS put the stock keyboard back. Seen on two simulators
/// with 0.0.99 and 0.0.100. `KeyboardView.PasteLabelSource` has the account.
///
/// This asserts the cause, a redraw with nothing changed, not the loop. A plain view hierarchy in
/// a test does not pass a label's size change up to the root the way an input view does, so it
/// stays quiet with or without the defect (tried 2026-11-26, with a window and a fitting-size
/// pass). The loop itself is checked by typing with the extension in a host app.
@MainActor @Test func layingOutTheOfferAgainDoesNotRedrawIt() {
  for offer in [PasteOffer.conventional, .preview] {
    let (_, view, _) = makeKeyboard(clipboard: StubClipboard(hasText: true), offer: offer)
    #expect(view.isOfferingPasteForTesting)
    view.layoutIfNeeded()
    let drawn = view.pasteLabelDrawsForTesting
    // The premise, so this cannot pass because the label was never drawn at all.
    #expect(drawn > 0, "offer \(offer)")

    for _ in 0..<3 {
      view.setNeedsLayout()
      view.layoutIfNeeded()
    }
    #expect(view.pasteLabelDrawsForTesting == drawn, "offer \(offer)")
  }
}

/// The other half: a change it is drawn from does redraw it, so the test above cannot pass by
/// the label never updating.
@MainActor @Test func aNewWidthRedrawsTheOffer() {
  let (controller, view, _) = makeKeyboard(clipboard: StubClipboard(hasText: true), offer: .preview)
  view.layoutIfNeeded()
  let drawn = view.pasteLabelDrawsForTesting
  controller.resize(width: 375, posture: .portrait)
  view.apply(controller)
  view.frame.size.width = 375
  view.layoutIfNeeded()
  #expect(view.pasteLabelDrawsForTesting > drawn)
}
