// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md sections 11.4 and 11.5 for the measurements each number here comes from,
//   taken off a stock keyboard photographed beside this one on 2026-09-05.

import CoreGraphics
import Testing
import UIKit

@testable import KeyBored

/// A stand-in for a field that declares what it wants.
@MainActor
private final class DeclaringDocument: TextDocument {
  var traits: DocumentTraits

  init(_ traits: DocumentTraits) { self.traits = traits }

  private var contents = DocumentContents()

  var text: String {
    get { contents.text }
    set { contents.replaceAll(with: newValue) }
  }

  var textBeforeInput: String? { contents.before }

  func insertText(_ text: String) { contents.insert(text) }
  func deleteBackward() { contents.deleteBackward() }
  func moveCursor(byCharacterOffset offset: Int) {
    contents.moveCursor(byCharacterOffset: offset)
  }
}

@MainActor
private func typing(_ traits: DocumentTraits) -> (KeyboardController, DeclaringDocument) {
  let document = DeclaringDocument(traits)
  let controller = KeyboardController(
    width: 430, lexicon: EnglishLexicon.make(), document: document)
  return (controller, document)
}

@MainActor
private func type(_ characters: String, on controller: KeyboardController) {
  for character in characters {
    if character == " " {
      // At the space bar's own centre, not at the origin. The point used to be ignored
      // for a space and is now what decides the tap means one, so a helper that struck it
      // at (0, 0) would be asserting the behaviour of a tap in the top-left corner.
      let space = controller.geometry.keys.first { $0.role == .space }!
      controller.handle(space, at: space.center)
    } else {
      let key = controller.geometry.key(for: character)!
      controller.handle(key, at: key.center)
    }
  }
}

// MARK: - Height and the bottom row

/// The keyboard stood 40 points taller than stock, all of it empty plate below the last
/// row, because a whole row was reserved for a globe key that belongs in row 3. It then
/// stood 6px per row too short on every phone narrower than 414pt, because the cap height
/// had been measured once on a 430pt phone and written down as if it were universal.
@Test func theKeyboardIsAsTallAsStock() {
  #expect(abs(StockMetrics.bottomPadding - 22.0 / 3) < 0.01)

  // The three vertical bands above row 0, and the arithmetic that has to hold between
  // them. 0.0.5 shipped with the plate-relative 156 used as the view-relative offset, so
  // its first row sat 51px below stock's on a real phone. The relation is asserted rather
  // than the value, because either number alone reads as correct.
  #expect(abs(StockMetrics.stockPlateToFirstRow * 3 - 156) < 0.01)
  #expect(abs(StockMetrics.suggestionBarHeight * 3 - 104) < 0.01)
  #expect(abs(StockMetrics.systemBandAboveInputView * 3 - 52) < 0.01)
  #expect(
    abs(StockMetrics.suggestionBarHeight + StockMetrics.systemBandAboveInputView
      - StockMetrics.stockPlateToFirstRow) < 0.01)

  // Row 0 is laid out against the band this keyboard owns, never against stock's plate.
  #expect(KeyboardGeometry(width: 430).keys[0].frame.minY == StockMetrics.suggestionBarHeight)

  // Stock on a 402pt phone, measured plate-top to plate-bottom in a 1206×2622 capture
  // of a Contacts search field, 2026-09-05: 1617 to 2410, so 793px. That is the plate,
  // so it carries the system's band; the view this keyboard asks for is 52px less.
  //   156 strip + 4×129 caps + 3×33 gaps + 22 padding = 793
  #expect(abs(StockMetrics.totalHeight(forWidth: 402) * 3 - (793 - 52)) < 1)
  #expect(abs(StockMetrics.rowHeight(forWidth: 402) * 3 - 129) < 0.01)
  #expect(abs(StockMetrics.rowHeight(forWidth: 390) * 3 - 129) < 0.01)

  // And on the two large phones, where the caps are 6px taller:
  //   156 + 4×135 + 3×33 + 22 = 817 of plate, less the system's 52
  #expect(abs(StockMetrics.rowHeight(forWidth: 430) * 3 - 135) < 0.01)
  #expect(abs(StockMetrics.rowHeight(forWidth: 440) * 3 - 135) < 0.01)
  // Plus the 6px the wider phones get and the 402pt one does not.
  #expect(abs(StockMetrics.totalHeight(forWidth: 440) * 3 - (817 - 52 + 6)) < 1)

  // The row pitch follows from the two: 162px on a small phone, 168 on a large one, and
  // the gap between rows is the same 33 on both.
  let small = KeyboardGeometry(width: 402)
  let large = KeyboardGeometry(width: 440)
  #expect(abs(small.rowPitch * 3 - 162) < 0.01)
  #expect(abs(large.rowPitch * 3 - 168) < 0.01)

  // The cap's corner is 24px on both, by the corner-area measure of 2026-09-10, A.90.
  #expect(abs(StockMetrics.capCornerRadius * 3 - 24) < 0.01)
}

/// Every cap draws the metric, and on the circular curve it was measured against. A view
/// test because the radius reaches the layer in one place, when a cap is made, and that is
/// the place a second value could creep back in.
@MainActor
@Test func everyCapDrawsTheMeasuredCorner() {
  let view = KeyboardView(frame: CGRect(x: 0, y: 0, width: 430, height: 300))
  view.configure(geometry: KeyboardGeometry(width: 430, plane: .letters, inputModeKey: .globe), shift: .off)
  let caps = view.subviews.compactMap { $0 as? KeyCap }
  #expect(!caps.isEmpty)
  #expect(caps.allSatisfy { $0.layer.cornerRadius == StockMetrics.capCornerRadius })
  #expect(caps.allSatisfy { $0.layer.cornerCurve == .circular })
}

/// Stock's address-field bottom row, measured 2026-09-06 in Safari's address field on a
/// 402pt simulator at 3x, with this keyboard captured in the same field minutes apart and
/// the identity of each confirmed from the globe long-press list:
///
///     key      stock px      ours before
///     123      20-297        19-297
///     space    316-860       315-889
///     .        879-978       absent
///     return   997-1186      907-1186
///
/// The assertions below are in reference pixels, so the geometry is built at 430pt —
/// 1290/3 — where a point is exactly three reference pixels. SPEC.md Appendix A.14.
@MainActor
@Test func aSearchFieldGetsStocksPeriodKeyAndTheNarrowerReturn() {
  let width: CGFloat = 1290 / 3
  let plain = KeyboardGeometry(width: width, plane: .letters)
  let address = KeyboardGeometry(width: width, plane: .letters, bottomRow: .webSearch)

  func row3(_ geometry: KeyboardGeometry) -> [Key] {
    geometry.keys.filter { $0.id.row == 3 }.sorted { $0.frame.minX < $1.frame.minX }
  }

  #expect(plain.bottomRow == .standard)
  #expect(address.bottomRow == .webSearch)
  #expect(row3(plain).count == 3)
  #expect(row3(address).count == 4)

  let period = row3(address)[2]
  let returnKey = row3(address)[3]
  #expect(period.role == .literal("."))
  #expect(returnKey.role == .newline)
  #expect(abs(period.frame.width * 3 - 107) < 1)
  // Stock's return here is 203 reference pixels. Ours is deliberately narrower, by the one
  // deviation on this keyboard, `StockMetrics.returnNarrowing`,
  // so the assertion is stock's measurement with that applied rather than a new number.
  #expect(abs(returnKey.frame.width * 3 - 203 * StockMetrics.returnNarrowing) < 1)

  // The `123` key is untouched.
  #expect(abs(row3(plain)[0].frame.minX - row3(address)[0].frame.minX) < 0.5)
  #expect(abs(row3(plain)[0].frame.width - row3(address)[0].frame.width) < 0.5)

  // The space bar is the remainder, as it is without the period key. Stock's 545px at
  // 402pt is 583 reference pixels and ours came out at 587, because the row has three gaps
  // rather than two and the gap fraction is a shade under the 18px stock draws; four
  // reference pixels is 1.2pt on the phone this was measured on, and closing it would mean
  // moving the gap, which every other row depends on. The narrowed return hands its width
  // to the space bar, so stock's number is written with that added rather than replaced.
  #expect(
    abs(row3(address)[1].frame.width * 3 - (583 + 203 * (1 - StockMetrics.returnNarrowing)))
      < 5)

  // Both trailing keys end on the same margin the plain return does.
  #expect(abs(row3(plain)[2].frame.maxX - returnKey.frame.maxX) < 0.5)

  // The period key is not a letter key, so it is not a point in anybody's constellation.
  #expect(address.letterKeys.count == plain.letterKeys.count)
  #expect(address.key(for: ".") == nil)
}

/// **Every one of the field rows is the letters plane's, and all three were measured
/// rather than two of them inferred from the third.** Stock's number and symbol planes in
/// the same Safari address field had no period key and the full-width return
/// (`stknum.png`, `stksym.png`, 2026-09-06); the `123` plane of a Contacts email field and
/// of a Contacts url field each drew `ABC`, the emoji key, a full space bar and a full
/// return, captured the same afternoon as `mail-num.png` and `url-num.png`. The url field
/// is the one that mattered: its letters plane has no space bar at all, so "the plane
/// keeps its own row" is what puts the space bar back. SPEC.md Appendix A.14 and A.39.
@MainActor
@Test func theOtherPlanesKeepTheStandardBottomRowWhateverTheFieldAskedFor() {
  for plane in [Plane.numbers, Plane.symbols] {
    for asked in BottomRow.allCases {
      let geometry = KeyboardGeometry(width: 1290 / 3, plane: plane, bottomRow: asked)
      #expect(geometry.bottomRow == .standard)
      let row3 = geometry.keys.filter { $0.id.row == 3 }.sorted { $0.frame.minX < $1.frame.minX }
      #expect(row3.count == 3)
      #expect(row3[1].role == .space)
      // Stock's 300, narrowed by the one deviation this keyboard makes on purpose.
      #expect(abs(row3[2].frame.width * 3 - 300 * StockMetrics.returnNarrowing) < 1)
    }
  }
}

/// **The return key is the one width here that is deliberately not stock's**, and this is
/// what keeps it deliberate. The return key is narrower than stock by design. Without a test
/// the next differential against stock finds a key that does not match, and the obvious fix
/// is the wrong one. SPEC.md section 10 item 17.5.
///
/// The amount is a decision rather than a measurement, so this asserts the direction and the
/// constant rather than a pixel count: change `returnNarrowing` and this still passes,
/// remove it and this fails.
@MainActor
@Test func theReturnKeyIsNarrowerThanStocksOnPurpose() {
  #expect(StockMetrics.returnNarrowing < 1)
  #expect(StockMetrics.returnWidthFraction < StockMetrics.stockReturnWidthFraction)
  #expect(StockMetrics.returnWidthWithPeriodFraction < StockMetrics.stockReturnWidthWithPeriodFraction)

  // Every row that draws a return draws the narrowed one, so a field cannot reintroduce
  // stock's width by taking a different branch.
  let width: CGFloat = 1290 / 3
  for asked in BottomRow.allCases {
    let geometry = KeyboardGeometry(width: width, plane: .letters, bottomRow: asked)
    guard let returnKey = geometry.keys.first(where: { $0.role == .newline }) else {
      Issue.record("\(asked) has no return key")
      continue
    }
    let stock =
      asked == .webSearch
      ? StockMetrics.stockReturnWidthWithPeriodFraction : StockMetrics.stockReturnWidthFraction
    #expect(returnKey.frame.width < stock * width)
  }
}

/// The plate is on the wider phones only, and the narrow one has not moved.
///
/// **The second half is the point of the test.** At 402pt this keyboard is exactly on stock
/// on the only non-beta reference the project has, and the instruction that produced the pad
/// came from looking at a 430pt phone. A pad applied at every width would spend that match.
/// SPEC.md A.38.
@Test func theRequestedPadIsOnTheWidePhonesOnly() {
  #expect(StockMetrics.requestedBottomPadding(forWidth: 402) == 0)
  #expect(StockMetrics.requestedBottomPadding(forWidth: 390) == 0)
  #expect(abs(StockMetrics.requestedBottomPadding(forWidth: 430) * 3 - 6) < 0.01)
  #expect(abs(StockMetrics.requestedBottomPadding(forWidth: 440) * 3 - 6) < 0.01)

  // It is the same boundary the system inset uses, so the two cannot drift apart.
  #expect(StockMetrics.requestedBottomPadding(forWidth: StockMetrics.largePhoneWidth) > 0)
  #expect(StockMetrics.requestedBottomPadding(forWidth: StockMetrics.largePhoneWidth - 1) == 0)
}

/// Every key row on a wide phone sits 6px higher than it did, and every row on a narrow one
/// sits where it did.
///
/// The rows are laid out from the top of a view whose bottom is pinned, so height added at
/// the bottom moves them up. Asserted against the composition without the pad rather than
/// against remembered numbers.
@MainActor
@Test func theRequestedPadRaisesEveryRowOnAWidePhone() {
  for width in [402.0, 430.0] as [CGFloat] {
    let geometry = KeyboardGeometry(width: width)
    let unpadded =
      StockMetrics.suggestionBarHeight + 4 * StockMetrics.rowHeight(forWidth: width)
      + 3 * StockMetrics.rowGap + StockMetrics.bottomPadding
    let rise = StockMetrics.totalHeight(forWidth: width) - unpadded
    #expect(abs(rise * 3 - (width >= StockMetrics.largePhoneWidth ? 6 : 0)) < 0.01)

    // The rows themselves are measured from the top and so are unmoved within the view;
    // what moved is where the view's top is, by exactly the height that was added.
    #expect(geometry.keys[0].frame.minY == StockMetrics.suggestionBarHeight)
  }
}

/// The rule the return key's width comes from, asserted where it can be seen rather than
/// left in the constant that satisfies it.
///
/// The gap between the space and the return key is centred under the m cap, and the departure
/// from stock is recorded in the spec.
///
/// **`returnNarrowing` is a consequence and this is the cause**, which is why the assertion
/// is on the boundary rather than on the multiplier. A later session that changes a margin,
/// a column gap or the cap width and leaves 0.785 behind has moved the boundary off the cap,
/// and this is what says so.
@MainActor
@Test func theSpaceAndReturnBoundarySitsUnderTheMCap() {
  for width in [402.0, 430.0, 1290.0 / 3] as [CGFloat] {
    let geometry = KeyboardGeometry(width: width, plane: .letters, bottomRow: .standard)
    guard
      let space = geometry.keys.first(where: { $0.role == .space }),
      let returnKey = geometry.keys.first(where: { $0.role == .newline }),
      let m = geometry.keys.first(where: { $0.role == .letter("m") })
    else {
      Issue.record("the standard row at \(width) is missing a key this rule is about")
      continue
    }
    let boundary = (space.frame.maxX + returnKey.frame.minX) / 2
    #expect(
      abs(boundary - m.frame.midX) < 0.01,
      "the space/return boundary is at \(boundary) and m's centre is at \(m.frame.midX)")
  }
}

/// Stock's url and email bottom rows, measured 2026-09-06 in a Contacts card's url and
/// email fields on the 402pt simulator at 1206px, light, beside the same field's
/// `.default` and `.webSearch` rows in the same sitting. The white cap runs, read off the
/// row at its own band top:
///
///     field            leading         middle                       trailing
///     .default         123, emoji      space 316-889                return 908-1186
///     .URL             123, emoji. 316-494  / 513-692         return 908-1186
///                                      .com 711-889
///     .emailAddress    123, emoji      space 316-593  @ 612-741     return 908-1186
///                                      . 760-889
///
/// **The url row has no space bar.** That is why the bottom row is a list of cells and not
/// the standard row with keys added to it: there is no arrangement of "and also a period"
/// that produces this. The assertions are in reference pixels, so the geometry is built at
/// 430pt where a point is exactly three of them. SPEC.md Appendix A.39.
@MainActor
@Test func aUrlFieldSpendsTheSpaceBarOnDotSlashAndDotCom() {
  let width: CGFloat = 1290 / 3
  let url = KeyboardGeometry(width: width, plane: .letters, bottomRow: .url)
  let row3 = url.keys.filter { $0.id.row == 3 }.sorted { $0.frame.minX < $1.frame.minX }

  #expect(row3.count == 5)
  #expect(row3.map(\.role) == [
    .plane(.numbers), .literal("."), .literal("/"), .literal(".com"), .newline,
  ])
  #expect(row3.allSatisfy { $0.role != .space })

  // The three of them divide the span the space bar had, equally: 179px each at 1206
  // against the 180 an equal division predicts, which is 192 reference pixels.
  #expect(abs(row3[1].frame.width - row3[2].frame.width) < 0.01)
  #expect(abs(row3[2].frame.width - row3[3].frame.width) < 0.01)
  // Stock's 192, plus the 6% the narrowed return hands back, split three ways.
  #expect(
    abs(row3[1].frame.width * 3 - (192 + 300 * (1 - StockMetrics.returnNarrowing) / 3)) < 3)

  // The return key is the full one, unlike the search field's — stock's 300 with
  // `returnNarrowing` applied, which is the same key in both.
  #expect(abs(row3[4].frame.width * 3 - 300 * StockMetrics.returnNarrowing) < 1)

  // And the row still runs margin to margin.
  let plain = KeyboardGeometry(width: width, plane: .letters)
  let plainRow3 = plain.keys.filter { $0.id.row == 3 }.sorted { $0.frame.minX < $1.frame.minX }
  #expect(abs(row3[0].frame.minX - plainRow3[0].frame.minX) < 0.01)
  #expect(abs(row3[4].frame.maxX - plainRow3[2].frame.maxX) < 0.01)
}

/// See `aUrlFieldSpendsTheSpaceBarOnDotSlashAndDotCom` for the measurements.
@MainActor
@Test func anEmailFieldTakesAtAndDotOffTheSpaceBarAndKeepsTheFullReturn() {
  let width: CGFloat = 1290 / 3
  let email = KeyboardGeometry(width: width, plane: .letters, bottomRow: .emailAddress)
  let row3 = email.keys.filter { $0.id.row == 3 }.sorted { $0.frame.minX < $1.frame.minX }

  #expect(row3.count == 5)
  #expect(row3.map(\.role) == [
    .plane(.numbers), .space, .literal("@"), .literal("."), .newline,
  ])

  // 130px each at 1206, which is 139 reference pixels against the 140 the fraction is.
  #expect(abs(row3[2].frame.width * 3 - 140) < 2)
  #expect(abs(row3[3].frame.width * 3 - 140) < 2)
  #expect(abs(row3[4].frame.width * 3 - 300 * StockMetrics.returnNarrowing) < 1)

  // Stock's space bar there is 278px at 1206, which is 297 reference pixels, plus what the
  // narrowed return hands back — the space bar is the only flexible cell in this row.
  #expect(abs(row3[1].frame.width * 3 - (297 + 300 * (1 - StockMetrics.returnNarrowing))) < 5)

  // Neither cap is a point in anybody's constellation, and neither is reachable as a
  // letter: `@` is not in the lexicon and a `.` is not part of a word.
  let plain = KeyboardGeometry(width: width, plane: .letters)
  #expect(email.letterKeys.count == plain.letterKeys.count)
  #expect(email.key(for: "@") == nil)
}

@MainActor
@Test func theBottomRowSplitsExactlyWhereStockPutsItsEmojiKey() {
  let width: CGFloat = 1290 / 3  // so a point is a pixel divided by the reference scale
  let plain = KeyboardGeometry(width: width, plane: .letters, inputModeKey: nil)
  let split = KeyboardGeometry(width: width, plane: .letters, inputModeKey: .emoji)

  func row3(_ geometry: KeyboardGeometry) -> [Key] {
    geometry.keys.filter { $0.id.row == 3 }.sorted { $0.frame.minX < $1.frame.minX }
  }

  #expect(row3(plain).count == 3)
  #expect(row3(split).count == 4)

  // 140 + 18 + 141 = 299, which is the undivided key. So the row is the same row.
  let plainPlane = row3(plain)[0]
  let splitPlane = row3(split)[0]
  let inputMode = row3(split)[1]
  #expect(abs(plainPlane.frame.width * 3 - 299) < 1)
  #expect(abs(splitPlane.frame.width * 3 - 140) < 1)
  #expect(abs(inputMode.frame.width * 3 - 141) < 1)
  #expect(inputMode.role == .emoji)

  // The globe takes the same cell as the emoji key, to the pixel. Stock's row has one
  // slot there and this keyboard cannot grow a second one by drawing a different glyph.
  let withGlobe = KeyboardGeometry(width: width, plane: .letters, inputModeKey: .globe)
  #expect(row3(withGlobe).map(\.frame) == row3(split).map(\.frame))

  // And the space bar is unmoved and unchanged, which is what makes it the same row
  // rather than a different one that happens to fit.
  let plainSpace = row3(plain)[1]
  let splitSpace = row3(split)[2]
  #expect(abs(plainSpace.frame.minX - splitSpace.frame.minX) < 0.5)
  #expect(abs(plainSpace.frame.width - splitSpace.frame.width) < 0.5)
  // Stock's space bar is 615 reference pixels wide, plus the width the deliberately
  // narrowed return key hands back — the space bar is this row's only flexible cell.
  #expect(
    abs(plainSpace.frame.width * 3 - (615 + 300 * (1 - StockMetrics.returnNarrowing))) < 2)

  // Nothing below row 3 at all. The empty fifth row is the defect this replaces.
  #expect(split.keys.allSatisfy { $0.id.row <= 3 })
}

/// Which cap the slot beside `123` holds, and it is the system that decides.
///
/// iOS 26 on a phone carries the globe itself: `needsInputModeSwitchKey` was false on an iPhone 17 Pro
/// simulator with three keyboards installed, and stock's own row had its emoji key in the slot.
/// SPEC.md Appendix A.45. The emoji are this keyboard's own, so whether the phone has Apple's emoji
/// keyboard does not come into it.
@Test func theSystemDecidesWhichCapSitsBesideTheNumbersKey() {
  #expect(InputModeKey.forHost(needsSwitchKey: true) == .globe)
  #expect(InputModeKey.forHost(needsSwitchKey: false) == .emoji)
}

// MARK: - What the field asked for

@MainActor
@Test func aFieldThatWantsNoCapitalsGetsNone() {
  let (controller, document) = typing(DocumentTraits(autocapitalization: .none))
  #expect(controller.isShifted == false)
  type("hi", on: controller)
  #expect(document.text == "hi")
}

@MainActor
@Test func aFieldThatWantsEveryWordCapitalizedGetsThemAll() {
  let (controller, document) = typing(DocumentTraits(autocapitalization: .words))
  type("hi there", on: controller)
  #expect(document.text == "Hi There")
}

@MainActor
@Test func aFieldThatWantsEveryCharacterCapitalizedKeepsShiftDown() {
  let (controller, document) = typing(DocumentTraits(autocapitalization: .allCharacters))
  // The one-shot release would give "Hi"; a field asking for all characters wants "HI".
  type("hi there", on: controller)
  #expect(document.text == "HI THERE")
}

@MainActor
@Test func aSecureFieldGetsNoCandidateBar() {
  let (controller, document) = typing(DocumentTraits(isSecure: true))
  type("dont", on: controller)
  // The keystrokes still land; it is only the display that is suppressed.
  #expect(document.text == "Dont")
  #expect(controller.bar == .empty)

  // And the same taps in an ordinary field do fill the bar, so the assertion above is
  // about the trait rather than about the word.
  let (ordinary, _) = typing(.unspecified)
  type("dont", on: ordinary)
  #expect(ordinary.bar.literal == "Dont")
}

@MainActor
@Test func theReturnKeyIsWhatTheFieldAskedForAndIsBlueWhenItIsAnAction() {
  func view(_ traits: DocumentTraits) -> KeyboardView {
    let (controller, _) = typing(traits)
    let view = KeyboardView(
      frame: CGRect(x: 0, y: 0, width: 430, height: StockMetrics.totalHeight(forWidth: 430)))
    view.apply(controller)
    return view
  }

  // A field asking for Search gets stock's magnifier, not the word — iOS 26 draws glyphs
  // for the two action keys that have been measured. Blue, as stock draws them.
  let search = view(DocumentTraits(returnKey: .search))
  #expect(search.returnKeyTitleForTesting == "")
  #expect(search.returnKeyHasGlyphForTesting)
  #expect(search.returnKeyFillForTesting == .color(KeyboardView.actionKeyColor))

  // A case with no measured glyph draws its word, still on the blue cap.
  let send = view(DocumentTraits(returnKey: .send))
  #expect(send.returnKeyTitleForTesting == "Send")
  #expect(send.returnKeyFillForTesting == .color(KeyboardView.actionKeyColor))

  // Unasked, it draws stock's ↵ on an ordinary cap.
  let plain = view(.unspecified)
  #expect(plain.returnKeyTitleForTesting == "")
  #expect(plain.returnKeyHasGlyphForTesting)
  #expect(plain.returnKeyFillForTesting == .resting)
}

@MainActor
@Test func theSpaceBarIsBlankTheWayStocksIs() {
  let (controller, _) = typing(.unspecified)
  let view = KeyboardView(
    frame: CGRect(x: 0, y: 0, width: 430, height: StockMetrics.totalHeight(forWidth: 430)))
  view.apply(controller)
  #expect(view.spaceBarTitleForTesting == "")
}

// MARK: - The other two planes

/// Stock's number and symbol planes, measured on a 1206px simulator capture 2026-09-05.
///
/// Both were wrong in the shipped 0.0.3, and wrong in the same two ways: the second row
/// carried nine glyphs where stock carries ten, so it sat half a column pitch in like the
/// letters plane's `asdf` row; and the third row's punctuation was drawn at letter width
/// on the letter grid, where stock draws five caps half again as wide.
///
/// The captures are `stk-numbers.png` and `stk-symbols.png`. Rows, in pixels:
///
///     row 0   10 caps  x 20-119 … 1086-1186        (identical to the letters plane)
///     row 1   10 caps  x 20-119 … 1086-1186        (identical to row 0)
///     row 2    7 caps  136, five of 148, 137
///                      the five run x 197-1008, exactly where the letters plane's
///                      `z`…`m` run in the same capture
///     row 3    3 caps  278 / 574 / 279
@MainActor
@Test func theNumberAndSymbolPlanesAreLaidOutTheWayStockLaysThemOut() {
  // 402 points is the 1206px capture at the reference scale, so a point here is a third
  // of a measured pixel and the numbers below can be compared with the capture directly.
  let width: CGFloat = 402
  let letters = KeyboardGeometry(width: width, plane: .letters)

  func glyphs(_ geometry: KeyboardGeometry, row: Int) -> [Key] {
    geometry.keys
      .filter { $0.id.row == row && $0.letter != nil }
      .sorted { $0.frame.minX < $1.frame.minX }
  }

  let lettersRow2 = glyphs(letters, row: 2)
  #expect(lettersRow2.count == 7)

  for plane in [Plane.numbers, Plane.symbols] {
    let geometry = KeyboardGeometry(width: width, plane: plane)

    // Rows 0 and 1 are ten keys on the same grid as the letters plane's top row: the
    // whole width, both margins, no half-pitch inset. The tenth key of row 1 is the one
    // that was missing — `"` on the numbers plane, `•` on the symbols plane.
    for row in 0..<2 {
      let keys = glyphs(geometry, row: row)
      #expect(keys.count == 10, "plane \(plane) row \(row)")
      #expect(abs(keys[0].frame.minX - glyphs(letters, row: 0)[0].frame.minX) < 0.01)
      #expect(abs(keys[9].frame.maxX - glyphs(letters, row: 0)[9].frame.maxX) < 0.01)
      #expect(abs(keys[0].frame.width * 3 - 101.7) < 0.5)
    }
    #expect(String(glyphs(geometry, row: 1).compactMap(\.letter)).count == 10)

    // Row 2's five punctuation caps occupy the letters plane's `z`…`m` span exactly, and
    // divide it five ways rather than seven.
    let row2 = glyphs(geometry, row: 2)
    #expect(row2.count == 5)
    #expect(abs(row2[0].frame.minX - lettersRow2[0].frame.minX) < 0.01)
    #expect(abs(row2[4].frame.maxX - lettersRow2[6].frame.maxX) < 0.01)
    #expect(abs(row2[0].frame.width * 3 - 149.1) < 0.5)

    // Centred, which is what the equal margins either side of it come from.
    let groupMid = (row2[0].frame.minX + row2[4].frame.maxX) / 2
    #expect(abs(groupMid - width / 2) < 0.01)
  }
}

/// Every command key answers to a touch inside its own cap.
///
/// Written after an afternoon spent believing the shift key was dead, because clicks
/// driven at it through the simulator kept doing nothing. They were being dropped by the
/// automation, not by the keyboard — but nothing in the suite said so, because every other
/// test reaches a key through `geometry.keys.first { $0.role == ... }` and then hands
/// `hitTest` that key's own centre. This one hands it points a finger would produce.
@MainActor
@Test func aTouchAnywhereOnACommandCapHitsThatKey() {
  let geometry = KeyboardGeometry(width: 402, plane: .letters, inputModeKey: .globe)
  for role in [KeyRole.shift, .delete, .space, .newline, .nextKeyboard] {
    let key = geometry.keys.first { $0.role == role }!
    let frame = key.frame
    let corners = [
      CGPoint(x: frame.minX + 1, y: frame.minY + 1),
      CGPoint(x: frame.maxX - 1, y: frame.minY + 1),
      CGPoint(x: frame.minX + 1, y: frame.maxY - 1),
      CGPoint(x: frame.maxX - 1, y: frame.maxY - 1),
      CGPoint(x: frame.midX, y: frame.midY),
    ]
    for point in corners {
      #expect(geometry.hitTest(point)?.role == role, "\(point) in \(frame) missed \(role)")
    }
  }
}

/// **The height asked for is not stock's plate, and how much less is not one number.**
///
/// iOS keeps a strip at the bottom of what it gives a custom keyboard, and a keyboard as
/// tall as stock's plate therefore sits high by exactly that strip. The amount was
/// measured at 13px on a 402pt phone and shipped as a constant; on a 440pt phone it is 7,
/// and the six-pixel difference is what "still ever so shorter, missing some padding along
/// the bottom" was, reported against 0.0.7 on 2026-09-06.
///
/// The sign is the trap and so it is asserted here: the input view's bottom is pinned and
/// the rows are laid out from its top, so a **smaller** inset means a **taller** request
/// and rows that sit **higher**. Reading it the other way put them twice as far out.
@Test func theHeightAskedForGivesUpTheStripIOSKeeps() {
  for width in [390.0, 402.0] as [CGFloat] {
    #expect(
      abs(StockMetrics.declaredHeight(forWidth: width)
        - (StockMetrics.totalHeight(forWidth: width) - 13 / 3)) < 0.001,
      "a small phone gives up 13px")
  }
  for width in [430.0, 440.0] as [CGFloat] {
    #expect(
      abs(StockMetrics.declaredHeight(forWidth: width)
        - (StockMetrics.totalHeight(forWidth: width) - 7 / 3)) < 0.001,
      "a large phone gives up 7px")
  }
  #expect(
    StockMetrics.declaredHeight(forWidth: 440) - StockMetrics.totalHeight(forWidth: 440)
      > StockMetrics.declaredHeight(forWidth: 402) - StockMetrics.totalHeight(forWidth: 402),
    "the large phone gives up less, so it asks for relatively more")
}

/// **The keyboard has to redraw when it learns what kind of field it is in, and it did
/// not.**
///
/// A host does not always tell the extension what the field is before the keyboard is
/// built. In a Contacts card's url field on the 402pt simulator, 2026-09-06, the proxy
/// reported `keyboardType` 0 while the keyboard was loading and 3 — `.URL` — a few
/// milliseconds later; the controller rebuilt its geometry for the URL row and the view
/// went on drawing the plain one, so the keyboard on screen had a space bar where stock
/// had `.`, `/` and `.com`. `KeyboardView.apply` was comparing width, plane and the globe
/// key, which is a list of the geometry's properties kept in a second place, and the
/// bottom row was not on it. It compares the whole geometry now. SPEC.md Appendix A.39.
@MainActor
@Test func theViewRedrawsWhenTheFieldTurnsOutToWantADifferentBottomRow() {
  let (controller, document) = typing(.unspecified)
  let view = KeyboardView(
    frame: CGRect(x: 0, y: 0, width: 430, height: StockMetrics.totalHeight(forWidth: 430)))
  view.apply(controller)
  #expect(view.bottomRowTitlesForTesting == ["123", "", ""])

  // Everything the old test looked at is unchanged: same width, same plane, same globe.
  document.traits = DocumentTraits(bottomRow: .url)
  controller.documentDidChange()
  view.apply(controller)
  #expect(view.bottomRowTitlesForTesting == ["123", ".", "/", ".com", ""])

  // And back again, because a host can change fields under a keyboard already on screen.
  document.traits = .unspecified
  controller.documentDidChange()
  view.apply(controller)
  #expect(view.bottomRowTitlesForTesting == ["123", "", ""])
}
