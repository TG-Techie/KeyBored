// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md A.55 — the plist the table comes from and the capture of stock that confirmed it.

import Testing

@testable import KeyBored

@Test func eightLettersOfferNothingAndAreAbsentRatherThanEmpty() {
  for character in "bfjmpqvx" {
    #expect(KeyAlternates.offer(for: character) == nil)
    #expect(KeyAlternates.offer(for: Character(character.uppercased())) == nil)
  }
  let withAlternates = "acdeghiklnorstuwyz"
  #expect(withAlternates.count == 18)
  for character in withAlternates {
    #expect(KeyAlternates.offer(for: character) != nil)
    #expect(KeyAlternates.offer(for: Character(character.uppercased())) != nil)
  }
}

/// The reason the capitals are their own table rather than `uppercased()` of the minuscules.
@Test func theCapitalsAreNotTheMinusculesUpperCased() {
  let s = KeyAlternates.offer(for: "s")!
  let S = KeyAlternates.offer(for: "S")!
  #expect(s.alternates == Array("ßşșśš"))
  #expect(S.alternates == Array("ẞŚŠŞȘ"))
  // Not merely different characters: a different order. Upper-casing s's list would put
  // Ş and Ș before Ś and Š.
  #expect(String(S.alternates) != String(s.alternates).uppercased())
  // And it would not be a list of characters at all. German's ß upper-cases to the two
  // letters "SS", so the mapping is not one character to one character and the type that
  // would hold the result is not `[Character]`. Apple's own capital list uses ẞ instead.
  #expect("ß".uppercased() == "SS")
  #expect(S.alternates.first == "ẞ")

  // The dotless i is the other one. Upper-casing it outside a Turkish locale gives "I",
  // where Apple's own capital list has the dotted "İ".
  #expect(KeyAlternates.offer(for: "i")!.alternates.contains("ı"))
  #expect(KeyAlternates.offer(for: "I")!.alternates.contains("İ"))
}

/// A.55's rule, which the layout depends on and which one direction for the alphabet breaks.
@Test func theKeysThatOpenLeadingAreTheOnesFarRightOnTheirRow() {
  let leading = "acdeghiklnorstuwyz".filter {
    KeyAlternates.offer(for: $0)!.opens == .leading
  }
  #expect(String(leading) == "iklnouy")
  for character in leading {
    #expect(KeyAlternates.offer(for: Character(character.uppercased()))!.opens == .leading)
  }
}

/// The strip stock drew for `a`, read off the capture in A.55.
@Test func aOpensTrailingInTheOrderStockDraws() {
  let offer = KeyAlternates.offer(for: "a")!
  let strip = KeyAlternates.strip(offer, cellsLeadingOfKey: 0, cellsTrailingOfKey: 11)
  #expect(String(strip.cells) == "aàáâäǎæãåāăą")
  #expect(strip.baseIndex == 0)
}

/// The strip stock drew for `y`: the mirror of `a`, with the base at the trailing end.
@Test func yOpensLeadingInTheOrderStockDraws() {
  let offer = KeyAlternates.offer(for: "y")!
  let strip = KeyAlternates.strip(offer, cellsLeadingOfKey: 6, cellsTrailingOfKey: 2)
  #expect(String(strip.cells) == "ÿŷýy")
  #expect(strip.baseIndex == 3)
  #expect(strip.cells[strip.baseIndex] == "y")
}

/// The deviation from stock is in placement and never in what is offered.
@Test func aStripThatSpillsStillOffersEveryAlternateExactlyOnce() {
  let offer = KeyAlternates.offer(for: "i")!
  let strip = KeyAlternates.strip(offer, cellsLeadingOfKey: 7, cellsTrailingOfKey: 2)
  #expect(strip.cells.count == offer.all.count)
  #expect(Set(strip.cells) == Set(offer.all))
  #expect(strip.cells[strip.baseIndex] == "i")
  // The preferred side is filled before anything spills.
  #expect(strip.baseIndex == 7)
}

/// Stock never drops an alternate, so neither does this. SPEC.md A.72 measured what it does
/// instead: `a` held at 430pt wants 1512px of cells on a 1290px screen and stock narrowed every
/// cell rather than offering fewer. This asserts the property that matters — every character,
/// exactly once, whatever the room — rather than the arrangement, which is only measured for
/// the cases the two tests above cover.
@Test func aStripOffersEveryAlternateNoMatterHowLittleRoomThereIs() {
  let offer = KeyAlternates.offer(for: "a")!
  for (leading, trailing) in [(0, 0), (3, 3), (0, 11), (5, 6), (20, 20)] {
    let strip = KeyAlternates.strip(offer, cellsLeadingOfKey: leading, cellsTrailingOfKey: trailing)
    #expect(strip.cells.count == offer.all.count)
    #expect(Set(strip.cells) == Set(offer.all))
    #expect(strip.cells[strip.baseIndex] == "a")
  }
}

/// `a` at 430pt is the one card A.72 caught stock narrowing, and it put every alternate on the
/// trailing side with the base leftmost — no spill, because there was nowhere to spill to.
@Test func aNarrowedStripKeepsItsAlternatesOnThePreferredSide() {
  let offer = KeyAlternates.offer(for: "a")!
  let strip = KeyAlternates.strip(offer, cellsLeadingOfKey: 0, cellsTrailingOfKey: 10)
  #expect(String(strip.cells) == "aàáâäǎæãåāăą")
  #expect(strip.baseIndex == 0)
}

/// Guards the table itself rather than any one entry, since it was generated and could be
/// regenerated from a different file.
@Test func everyEntryIsWellFormed() {
  for character in "acdeghiklnorstuwyzACDEGHIKLNORSTUWYZ" {
    let offer = KeyAlternates.offer(for: character)!
    #expect(offer.base == character)
    #expect(!offer.alternates.isEmpty)
    #expect(!offer.alternates.contains(character))
    #expect(Set(offer.alternates).count == offer.alternates.count)
    #expect(offer.all.first == character)
    #expect(offer.all.count == offer.alternates.count + 1)
  }
}
