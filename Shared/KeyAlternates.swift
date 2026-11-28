// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md A.55 — where every character below came from, and the capture that confirmed
//   the running keyboard draws them.
//   System/Library/TextInput/TextInput_en.bundle/Keyboard-en.plist in the iOS 26.5 runtime,
//   read with `plutil -p`. The table in this file was generated from it rather than typed.

import Foundation

/// What a letter key offers when it is held down.
///
/// **The table is Apple's, read out of the file iOS is configured from rather than off a
/// screenshot.** `SPEC.md` A.55 has the command and the confirming capture. That matters here
/// because the file states two things a screenshot pass would have had to infer, and one of
/// them it would have got wrong.
public enum KeyAlternates {
  /// Which way the strip grows from the key it belongs to.
  ///
  /// **This is per key and it is not decoration.** The keys that open leading-ward are exactly
  /// the ones far enough right on their row that a trailing-ward strip would run off the
  /// screen: `i`, `o` and `u` on the top row, `k` and `l` on the home row, and `n` and `y`.
  /// A keyboard that picks one direction for the whole alphabet is wrong on seven of the
  /// eighteen keys that have alternates.
  public enum Opening: Equatable, Sendable {
    /// Toward the left of the keyboard, in a left-to-right layout.
    case leading
    /// Toward the right.
    case trailing
  }

  /// One key's offer: the character itself, what holding it reaches, and which way it grows.
  public struct Offer: Equatable, Sendable {
    public let base: Character
    public let alternates: [Character]
    public let opens: Opening

    /// The base first, then the alternates in the order Apple lists them. This is the order
    /// the strip draws outward from the key, confirmed against stock for `a` and `y` in A.55.
    public var all: [Character] { [base] + alternates }
  }

  /// What this key offers, or `nil` for the eight letters that offer nothing.
  ///
  /// The eight are `b f j m p q v x`. They are absent from the table rather than present with
  /// an empty list, so that "has alternates" is one question with one answer and a key cannot
  /// be in the state of offering an empty strip.
  public static func offer(for character: Character) -> Offer? { table[character] }

  /// Where each character of the strip sits, given how many cells fit on each side of the key.
  ///
  /// Returns the strip in screen order along with the index the base occupies, so that a
  /// caller draws a row and highlights one cell without doing this arithmetic again.
  ///
  /// **The base keeps the key's own position.** Holding a key and letting go without moving
  /// types that key, so the cell under the finger has to be the one it started on.
  ///
  /// **When the preferred side runs out, the rest continue on the other side, and this is a
  /// measured deviation from stock rather than a guess.** A.55 caught stock spilling `i`'s
  /// third and fifth alternates to the right and `o`'s third, keeping the rest on the left.
  /// Two observations did not yield a rule, so this takes the one that can be stated: fill the
  /// preferred side in order, then continue outward on the other. It differs from stock only
  /// for a key with more alternates than room, which on the measured layout is `i`, `o` and
  /// `u`, and it differs in which glyph sits where rather than in what is offered.
  ///
  /// **Every character is always laid out, because stock never drops one.** This used to
  /// return `nil` when the cells would not fit, on the reasoning that a caller with too little
  /// room has a layout problem. A.72 measured what stock does instead: held at 430pt, `a`'s
  /// twelve cells want 1512px on a 1290px screen, and stock kept all twelve, narrowed every
  /// cell from 121px to 100.8px and let the card span the screen. **So "not enough room" is
  /// not a state of the strip at all — it is a cell width the card has yet to choose**, and a
  /// refusal here would have been the one deviation from stock this type was written never to
  /// have: a difference in what is offered rather than in where it sits.
  ///
  /// The room given is therefore only what decides where the base sits. When both sides are
  /// exhausted the remainder goes back on the preferred side, which is where stock put `a`'s:
  /// with no room to its leading side it spilled nothing and narrowed instead. **The order
  /// within that remainder is this project's choice and not a measurement** — the case only
  /// arises when the card is about to narrow, and a caller working from the narrowed geometry
  /// does not reach it.
  public static func strip(
    _ offer: Offer,
    cellsLeadingOfKey leading: Int,
    cellsTrailingOfKey trailing: Int,
  ) -> (cells: [Character], baseIndex: Int) {
    // A negative count is a caller's arithmetic gone wrong rather than a keyboard that has run
    // out of screen, and clamping it would hide that. The two are different failures and only
    // one of them is a state this keyboard is ever in.
    precondition(
      leading >= 0 && trailing >= 0,
      "a strip cannot have a negative number of cells beside its key",
    )

    var before: [Character] = []  // nearest-first, on the leading side of the base
    var after: [Character] = []  // nearest-first, on the trailing side
    let prefersLeading = offer.opens == .leading
    let preferredRoom = prefersLeading ? leading : trailing
    let otherRoom = prefersLeading ? trailing : leading
    for (index, character) in offer.alternates.enumerated() {
      let goesPreferred = index < preferredRoom || index >= preferredRoom + otherRoom
      let towardLeading = prefersLeading == goesPreferred
      if towardLeading { before.append(character) } else { after.append(character) }
    }

    return (before.reversed() + [offer.base] + after, before.count)
  }

  /// Apple's table, generated from `Keyboard-en.plist` rather than transcribed.
  ///
  /// **The capitals are their own entries and are not the minuscules upper-cased**, which is
  /// the second thing the file states that a screenshot pass would have had to infer. Two
  /// letters prove it: `s` offers `ß ş ș ś š` where `S` offers `ẞ Ś Š Ş Ș`, a different order
  /// as well as different characters, and `i`'s dotless `ı` becomes `İ` on `I`, which
  /// upper-casing `ı` does not produce outside a Turkish locale.
  private static let table: [Character: Offer] = [
    "A": Offer(base: "A", alternates: Array("ÀÁÂÄǍÆÃÅĀĂĄ"), opens: .trailing),
    "a": Offer(base: "a", alternates: Array("àáâäǎæãåāăą"), opens: .trailing),
    "C": Offer(base: "C", alternates: Array("ÇĆČĊ"), opens: .trailing),
    "c": Offer(base: "c", alternates: Array("çćčċ"), opens: .trailing),
    "D": Offer(base: "D", alternates: Array("ĎÐ"), opens: .trailing),
    "d": Offer(base: "d", alternates: Array("ďð"), opens: .trailing),
    "E": Offer(base: "E", alternates: Array("ÈÉÊËĚẼĒĖĘ"), opens: .trailing),
    "e": Offer(base: "e", alternates: Array("èéêëěẽēėę"), opens: .trailing),
    "G": Offer(base: "G", alternates: Array("ĞĠ"), opens: .trailing),
    "g": Offer(base: "g", alternates: Array("ğġ"), opens: .trailing),
    "H": Offer(base: "H", alternates: Array("Ħ"), opens: .trailing),
    "h": Offer(base: "h", alternates: Array("ħ"), opens: .trailing),
    "I": Offer(base: "I", alternates: Array("ÌÍÎÏǏĨĪİĮ"), opens: .leading),
    "i": Offer(base: "i", alternates: Array("ìíîïǐĩīıį"), opens: .leading),
    "K": Offer(base: "K", alternates: Array("Ķ"), opens: .leading),
    "k": Offer(base: "k", alternates: Array("ķ"), opens: .leading),
    "L": Offer(base: "L", alternates: Array("ŁĻĽ"), opens: .leading),
    "l": Offer(base: "l", alternates: Array("łļľ"), opens: .leading),
    "N": Offer(base: "N", alternates: Array("ÑŃŅŇ"), opens: .leading),
    "n": Offer(base: "n", alternates: Array("ñńņň"), opens: .leading),
    "O": Offer(base: "O", alternates: Array("ÒÓÔÖǑŒØÕŌŐ"), opens: .leading),
    "o": Offer(base: "o", alternates: Array("òóôöǒœøõōő"), opens: .leading),
    "R": Offer(base: "R", alternates: Array("Ř"), opens: .trailing),
    "r": Offer(base: "r", alternates: Array("ř"), opens: .trailing),
    "S": Offer(base: "S", alternates: Array("ẞŚŠŞȘ"), opens: .trailing),
    "s": Offer(base: "s", alternates: Array("ßşșśš"), opens: .trailing),
    "T": Offer(base: "T", alternates: Array("ȚŤÞ"), opens: .trailing),
    "t": Offer(base: "t", alternates: Array("țťþ"), opens: .trailing),
    "U": Offer(base: "U", alternates: Array("ÙÚÛÜǓŨŪŰŮŲ"), opens: .leading),
    "u": Offer(base: "u", alternates: Array("ùúûüǔũūűůų"), opens: .leading),
    "W": Offer(base: "W", alternates: Array("Ŵ"), opens: .trailing),
    "w": Offer(base: "w", alternates: Array("ŵ"), opens: .trailing),
    "Y": Offer(base: "Y", alternates: Array("ÝŶŸ"), opens: .leading),
    "y": Offer(base: "y", alternates: Array("ýŷÿ"), opens: .leading),
    "Z": Offer(base: "Z", alternates: Array("ŹŽŻ"), opens: .trailing),
    "z": Offer(base: "z", alternates: Array("źžż"), opens: .trailing),
  ]
}
