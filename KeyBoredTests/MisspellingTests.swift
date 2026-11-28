// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md sections 5.2 and 5.5 — the neighbourhood, and the edit model these measure.

import CoreGraphics
import Testing

@testable import KeyBored

// MARK: - What these are
//
// **These record what the matcher does with a misspelling today. They are not a wish.**
//
// A misspelling is not a mistype: the finger went exactly where it was aimed and the aim was
// wrong. Every tap below is dead on its key centre for that reason, so nothing here is
// measuring sloppiness — it is measuring whether the search can reach the right word from the
// wrong letters. The answer turns out to depend entirely on which kind of wrong.
//
// Nothing in `Shared/` changed to make these pass. Where the matcher fails to reach a word,
// the test says so and stays, because the useful thing to know later is which of these
// flipped.

private let referenceWidth: CGFloat = 430

private func makeMatcher() -> ConstellationMatcher {
  ConstellationMatcher(
    geometry: KeyboardGeometry(width: referenceWidth), lexicon: EnglishLexicon.make())
}

/// A word typed with every tap dead on its key centre.
private func taps(_ word: String, on matcher: ConstellationMatcher) -> [TapNeighborhood] {
  let geometry = KeyboardGeometry(width: referenceWidth)
  return word.map { matcher.neighborhood(for: geometry.key(for: $0)!.center)! }
}

/// Where `wanted` sits among the readings of `typed`, or nothing when it is not among them.
private func rank(
  of wanted: String, typing typed: String, on matcher: ConstellationMatcher
) -> Int? {
  matcher.readings(for: taps(typed, on: matcher), limit: 8)
    .firstIndex { $0.text == wanted }
}

// MARK: - The kinds it already handles

/// **A letter left out is corrected, first, because omission is one of the two edits the
/// search has.** Measured 2026-09-07 at 430pt against the bundled 2of12inf list.
@Test func aDroppedLetterIsAlreadyCorrected() {
  let matcher = makeMatcher()
  #expect(rank(of: "government", typing: "goverment", on: matcher) == 0)
  #expect(rank(of: "occurrence", typing: "occurence", on: matcher) == 0)
  #expect(rank(of: "accommodate", typing: "accomodate", on: matcher) == 0)
}

/// A letter too many is corrected for the same reason, from the other edit.
@Test func anExtraLetterIsAlreadyCorrected() {
  #expect(rank(of: "the", typing: "thge", on: makeMatcher()) == 0)
}

/// **A wrong letter is reached without spending an edit at all, when the letter actually
/// wanted is in the 3x3 block around the one that was struck.**
///
/// `seperate` for `separate` is the classic of the genre and it costs nothing: the fourth tap
/// is on `e`, whose neighbourhood is `e w r d s a`, so `a` is already one of the letters that
/// tap is allowed to have meant. The reading has zero edits, which is what the second
/// assertion pins — this is the neighbourhood doing it, not the edit budget.
///
/// **It ranks first as of 2026-09-08 and ranked second before**, behind `desperate`, and the
/// reason is worth the extra assertion. The two cost the same in the model and the model was
/// never asked: `desperate` came out of the search at 2.4999999999999996 and `separate` at
/// 2.5, four parts in 1e16 apart from adding the same numbers in a different order, so they
/// never tied and no tie-break ever ran. `Tuning.costResolution` puts costs on a grid before
/// they are compared, and the first tie-break is now the number of edits — a reading that
/// explains every tap goes before one that has to suppose a letter was dropped. SPEC.md A.63.
@Test func aWrongLetterInsideTheNeighbourhoodCostsNoEditAndIsOfferedFirst() {
  let matcher = makeMatcher()
  #expect(rank(of: "separate", typing: "seperate", on: matcher) == 0)

  let readings = matcher.readings(for: taps("seperate", on: matcher), limit: 8)
  #expect(readings.first { $0.text == "separate" }?.edits == 0)
  // The one it used to lose to, still reachable and still the same cost in the model.
  #expect(readings.contains { $0.text == "desperate" })
}

// MARK: - The kinds it cannot reach

/// **Two slips in one word is one more than the budget**, and the budget is the reason rather
/// than the cost. `Tuning.maxEdits` is 1.
///
/// The same words with one letter restored are corrected at rank 0 in the tests above, so
/// these two rows are the boundary measured from both sides.
///
/// **Still true after the substitution transition of 2026-09-08**, which is worth asserting
/// rather than assuming: that transition spends the same single edit, so it moves the wall
/// rather than removing it. `goverent` and `acomodate` need two.
@Test func twoDroppedLettersAreBeyondTheEditBudget() {
  let matcher = makeMatcher()
  #expect(rank(of: "government", typing: "goverent", on: matcher) == nil)
  #expect(rank(of: "accommodate", typing: "acomodate", on: matcher) == nil)
}

/// **A wrong letter outside the neighbourhood costs one edit and is reached**, which it was
/// not until 2026-09-08.
///
/// The neighbourhood is a model of where a finger landed, so it cannot help here: `i`'s
/// neighbourhood is `i o u j k h` and `a` is nowhere in it. Somebody typing `definately` hit
/// exactly the key they meant to. That is a misspelling rather than a mistype, and
/// `Tuning.substitutionPenalty` is the only transition in the search that models one.
///
/// The first assertion is kept from when this test asserted unreachability, because it is
/// still the reason the case is hard and it is what makes the second assertion mean
/// something.
@Test func aWrongLetterOutsideTheNeighbourhoodCostsOneEdit() {
  let matcher = makeMatcher()
  let geometry = KeyboardGeometry(width: referenceWidth)
  let iHood = matcher.neighborhood(for: geometry.key(for: "i")!.center)!
  #expect(!iHood.letters.contains("a"))
  #expect(rank(of: "definitely", typing: "definately", on: matcher) == 0)

  let readings = matcher.readings(for: taps("definately", on: matcher), limit: 8)
  #expect(readings.first { $0.text == "definitely" }?.edits == 1)
}

/// **Every transposition is reached, and four of the six are the first word offered.**
///
/// This test asserted the opposite until 2026-09-08 and the change is the point of it. A
/// swap used to be an insertion plus an omission, which is two edits, and `Tuning.maxEdits`
/// is 1 — so the matcher reached no transposition at all, and what it offered instead was
/// `revive` for `recieve`, `frond` for `freind` and `eh` for `teh`. `Tuning.transpositionPenalty`
/// makes a swap one transition of its own at one edit, rather than raising the budget to two
/// and admitting every two-edit candidate in the lexicon.
///
/// **The ranks, measured on 2026-09-08 at the reference width.** `recieve`, `beleive`,
/// `freind` and `wierd` all reach their word at rank 0. `teh` and `hte` reach `the` at rank
/// 2, behind shorter words that match without an edit at all, which is the edit model
/// working rather than failing: three taps is short enough that plain readings win.
///
/// Nearly every typo recorded that night was a transposition.
@Test func everyTranspositionIsReached() {
  let matcher = makeMatcher()
  let swaps = [
    (typed: "recieve", wanted: "receive", rank: 0),
    (typed: "beleive", wanted: "believe", rank: 0),
    (typed: "freind", wanted: "friend", rank: 0),
    (typed: "wierd", wanted: "weird", rank: 0),
    (typed: "teh", wanted: "the", rank: 2),
    (typed: "hte", wanted: "the", rank: 2),
  ]
  for swap in swaps {
    #expect(
      rank(of: swap.wanted, typing: swap.typed, on: matcher) == swap.rank,
      "\(swap.typed) no longer offers \(swap.wanted) at rank \(swap.rank)")
  }
}
