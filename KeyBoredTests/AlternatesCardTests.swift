// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// The long-press alternates interaction: the hold that shows the card, the finger that moves
// the highlight, and the lift that commits a character. The card's data and its `strip` layout
// are tested in `KeyAlternatesTests`; these test the gesture and the geometry the view draws it
// with. SPEC.md A.72.

import CoreGraphics
import Testing
import UIKit

@testable import KeyBored

/// A document that just holds text, so the controller path can be exercised without a host.
@MainActor
private final class AlternatesSink: TextDocument {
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
private func alternatesView(shift: ShiftState = .off) -> (KeyboardView, KeyboardGeometry) {
  let geometry = KeyboardGeometry(width: 402, plane: .letters)
  let view = KeyboardView(
    frame: CGRect(x: 0, y: 0, width: 402, height: StockMetrics.totalHeight(forWidth: 402)))
  view.configure(geometry: geometry, shift: shift)
  view.cursorHoldDelay = 0.01
  return (view, geometry)
}

@MainActor
private func key(_ letter: Character, in geometry: KeyboardGeometry) -> Key {
  geometry.keys.first { $0.letter == letter }!
}

/// Waits for the card to come up, or gives up rather than hanging.
@MainActor
private func waitForCard(_ view: KeyboardView) async throws {
  let deadline = Date().addingTimeInterval(5)
  while !view.isShowingAlternatesCardForTesting, Date() < deadline {
    try await Task.sleep(for: .milliseconds(5))
  }
}

/// Holding a letter that has alternates puts the card up, with the base cell lit and the whole
/// offer laid out.
@MainActor
@Test func holdingALetterWithAlternatesShowsTheCard() async throws {
  let (view, _) = alternatesView()

  view.beginAlternatesHoldForTesting(on: "d")
  #expect(!view.isShowingAlternatesCardForTesting, "the card appeared before the hold elapsed")

  try await waitForCard(view)
  // `d` opens trailing with two alternates, both of which fit to its right, so the base leads.
  #expect(view.alternatesCardCellsForTesting == Array("dďð"))
  #expect(view.alternatesHighlightedForTesting == "d")

  _ = view.endAlternatesHoldForTesting()
  #expect(!view.isShowingAlternatesCardForTesting, "the card outlived the lift")
}

/// One of the eight bare letters has no hold at all: no card, and the lift is an ordinary press.
@MainActor
@Test func aLetterWithoutAlternatesHasNoCard() async throws {
  let (view, _) = alternatesView()

  view.beginAlternatesHoldForTesting(on: "b")
  // Long enough that a hold which was going to arm would have.
  try await Task.sleep(for: .milliseconds(100))
  #expect(!view.isShowingAlternatesCardForTesting)
  #expect(view.endAlternatesHoldForTesting() == nil, "a bare letter committed an alternate")
}

/// A hold released without moving types the base letter — the cell the finger started on.
@MainActor
@Test func releasingWithoutMovingTypesTheBaseLetter() async throws {
  let (view, _) = alternatesView()

  view.beginAlternatesHoldForTesting(on: "d")
  try await waitForCard(view)
  #expect(view.endAlternatesHoldForTesting() == "d")
}

/// Sliding onto a cell and lifting commits that cell's character.
@MainActor
@Test func slidingToACellCommitsThatAlternate() async throws {
  let (view, _) = alternatesView()

  view.beginAlternatesHoldForTesting(on: "d")
  try await waitForCard(view)

  // Cell 2 is `ð`; slide the finger to its centre and lift.
  let cell = try #require(view.alternatesCellFrameForTesting(2))
  view.moveAlternatesTouchForTesting(toX: cell.midX)
  #expect(view.alternatesHighlightedForTesting == "ð")
  #expect(view.endAlternatesHoldForTesting() == "ð")
}

/// The base cell is centred on the key it rose from, and the card sits the measured gap above
/// the cap. SPEC.md A.72.
@MainActor
@Test func theCardSitsOverTheKeyItRoseFrom() async throws {
  let (view, geometry) = alternatesView()
  let d = key("d", in: geometry)

  view.beginAlternatesHoldForTesting(on: "d")
  try await waitForCard(view)

  // `d`'s base cell is index 0 and its card is not squeezed, so the base is centred on the cap.
  let base = try #require(view.alternatesCellFrameForTesting(0))
  #expect(abs(base.midX - d.frame.midX) < 0.5)
  let card = try #require(view.alternatesCardFrameForTesting)
  #expect(abs(card.maxY - (d.frame.minY - StockMetrics.alternatesCardGapAboveCap)) < 0.5)
}

/// **A top-row key's card stays inside the keyboard.** The card rises a fixed gap above the cap, and
/// on the top row that gap put its top above the keyboard's own top edge, where a host clips a
/// keyboard extension — so the `o` accents came back cut in half on a device. The
/// top is clamped to 0, the same "no room above" the key preview already handles: the whole card is
/// within the view, sitting as high as it can rather than off the top. A row with room is unchanged.
@MainActor
@Test func aTopRowCardStaysInsideTheKeyboard() async throws {
  let (view, _) = alternatesView()

  view.beginAlternatesHoldForTesting(on: "o")
  try await waitForCard(view)
  let card = try #require(view.alternatesCardFrameForTesting)
  #expect(card.minY >= 0, "the top-row card rose above the keyboard and a host would clip it: \(card)")
  #expect(card.maxY <= view.bounds.height, "the card ran off the bottom: \(card)")
  _ = view.endAlternatesHoldForTesting()

  // A home-row key has room above, so the clamp leaves it exactly where it was: the measured gap
  // above the cap (the invariant `theCardSitsOverTheKeyItRoseFrom` checks for `d`).
  view.beginAlternatesHoldForTesting(on: "d")
  try await waitForCard(view)
  let home = try #require(view.alternatesCardFrameForTesting)
  #expect(home.minY > 0, "the home-row card should not be clamped")
  _ = view.endAlternatesHoldForTesting()
}

/// Shift reaches the card: a held `d` under shift offers `D`'s alternates, which are their own
/// entries and not `d`'s upper-cased.
@MainActor
@Test func theCardFollowsTheShift() async throws {
  let (view, _) = alternatesView(shift: .oneShot)

  view.beginAlternatesHoldForTesting(on: "d")
  try await waitForCard(view)
  #expect(view.alternatesCardCellsForTesting == Array("DĎÐ"))
  #expect(view.endAlternatesHoldForTesting() == "D")
}

/// A finger that drifts before the card appears does not cancel it — the same fix as the
/// return-key dictation hold, and for the same reason: the pre-arm drift gate belongs to the
/// space bar's trackpad alone, and a finger reaching toward where an accent will be must still
/// bring the card up.
@MainActor
@Test func theCardSurvivesAPreArmDrift() async throws {
  let (view, geometry) = alternatesView()
  let d = key("d", in: geometry)

  view.beginAlternatesHoldForTesting(on: "d")
  view.moveHeldTouchForTesting(
    to: CGPoint(x: d.center.x + view.cursorHoldSlop + 20, y: d.center.y))

  try await waitForCard(view)
  #expect(view.isShowingAlternatesCardForTesting, "a pre-arm drift cancelled the card")
}

/// The lift is wired to the controller, and committing an alternate inserts exactly that
/// character and joins the word in progress.
@MainActor
@Test func theControllerInsertsTheAlternateItIsHanded() {
  let sink = AlternatesSink()
  let controller = KeyboardController(
    width: 402, lexicon: Lexicon(entries: []), document: sink)

  controller.insertAlternate("é")
  #expect(sink.text == "é")

  // Two in a row land adjacent, which is what "joins the word in progress" comes to at the
  // document: an accent does not start a fresh boundary.
  controller.insertAlternate("ñ")
  #expect(sink.text == "éñ")
}
