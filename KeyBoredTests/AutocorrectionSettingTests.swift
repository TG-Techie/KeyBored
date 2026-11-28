// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md section 6.3 — the commit policy this setting parameterizes.
//   SPEC.md Appendix A.98 — the levels and what each was measured to do.
//   SPEC.md invariant I12 — the bar and the boundary are one decision, which is why the
//   suggestion is still in the bar when the boundary is told not to take it.

import CoreGraphics
import Testing

@testable import KeyBored

// MARK: - What these are
//
// The Auto-Correction setting chooses what a word boundary commits: at any level but off, a
// space, a return or a punctuation mark replaces the typing with a close enough reading of
// it, and the level says how close; off, the boundary commits exactly what was typed. Either
// way the reading is still offered in the bar for a tap, because the setting governs the
// automatic swap, not the suggestion. The switch and the levels are both set by `SharedSettings.autocorrection`.
//
// The behaviour is tested against a `Predictor` handed the level directly, so nothing here
// touches the shared container: the level is a function the predictor calls, and a test
// hands it one the way it hands one a clock.

private let referenceWidth: CGFloat = 430

private func makeMatcher() -> ConstellationMatcher {
  ConstellationMatcher(
    geometry: KeyboardGeometry(width: referenceWidth), lexicon: EnglishLexicon.make())
}

/// A word built from taps dead on each key centre, the way a misspelling is typed.
private func word(_ typed: String, on matcher: ConstellationMatcher) -> WordInProgress {
  var word = WordInProgress()
  for character in typed {
    let center = matcher.geometry.key(for: character)!.center
    word.append(matcher.neighborhood(for: center)!)
  }
  return word
}

// MARK: - The commit policy the switch governs

/// **On, a slip corrects; off, the very same taps commit the literal.** One pair of
/// predictors over one word, so the only thing that differs between the two lines is the
/// switch. `hrllo` is one of the sixteen one-key slips `theDefaultBuysNoEditInAShortWord` pins as
/// corrections, so its correction is not in question here — only whether the switch stops it.
@Test func theSwitchDecidesWhetherABoundaryCorrects() {
  let matcher = makeMatcher()
  let slip = word("hrllo", on: matcher)

  let on = Predictor(matcher: matcher, autocorrection: { .standard })
  #expect(on.commit(for: slip) == .correction("hello"))

  let off = Predictor(matcher: matcher, autocorrection: { .off })
  #expect(off.commit(for: slip) == .literal("hrllo"))
}

/// **Off, the correction is still in the bar and the bar still says the boundary will not
/// take it.** The suggestion the space no longer applies is exactly the one a tap still
/// applies, so a person who has turned the swap off has not lost the word — I12 keeps the
/// bar and the boundary one decision, and here they agree that the literal stands.
@Test func offTheSuggestionStaysInTheBarAndTheBoundaryLeavesItAlone() {
  let matcher = makeMatcher()
  let off = Predictor(matcher: matcher, autocorrection: { .off })
  let resolution = off.resolve(word("hrllo", on: matcher))

  #expect(resolution.commit == .literal("hrllo"))
  #expect(resolution.bar.takes == .literal)
  #expect(resolution.bar.primary == "hello")
}

/// **The default is standard, and standard corrects.** A `Predictor` built with no opinion
/// on the level corrects a one-key slip, which is what it did before there were levels.
@Test func theDefaultPredictorCorrects() {
  let matcher = makeMatcher()
  #expect(Predictor(matcher: matcher).commit(for: word("hrllo", on: matcher)) == .correction("hello"))
}

/// **A word the matcher would never rewrite is committed as typed whichever way the switch
/// is set.** Off does not make a deliberate non-word any more literal than on already left
/// it; the switch only ever removes a correction, so where there was none the two agree.
@Test func aWordThatStandsStandsUnderEitherSetting() {
  let matcher = makeMatcher()
  let name = word("jonah", on: matcher)
  #expect(Predictor(matcher: matcher, autocorrection: { .standard }).commit(for: name) == .literal("jonah"))
  #expect(Predictor(matcher: matcher, autocorrection: { .off }).commit(for: name) == .literal("jonah"))
}

// MARK: - The levels

/// A slip typed with every tap dead on its key centre, with one letter dropped.
private let longOmission = ("environmnt", "environment")

/// **Standard fixes a dropped letter in a long word and light does not.** That is the case
/// that was reported, and the one A.29's ban left uncorrected at every length: the reading was first
/// in the bar and the boundary would not take it.
@Test func standardFixesADroppedLetterInALongWord() {
  let matcher = makeMatcher()
  let slip = word(longOmission.0, on: matcher)
  #expect(Predictor(matcher: matcher, autocorrection: { .standard }).commit(for: slip)
    == .correction(longOmission.1))
  #expect(Predictor(matcher: matcher, autocorrection: { .light }).commit(for: slip)
    == .literal(longOmission.0))
}

/// **The probe sets A.98 chose the default from, pinned at the default.** Slipped long words
/// that `.standard` fixes at dead centre, and words missing from the list that it leaves
/// alone. Light fixed two of the twenty-nine and today's rule about as many.
@Test func standardFixesLongSlipsAndLeavesUnlistedWordsAlone() {
  let matcher = makeMatcher()
  let standard = Predictor(matcher: matcher, autocorrection: { .standard })
  let fixes = [
    ("environmnt", "environment"), ("unfortunatly", "unfortunately"), ("accomodate", "accommodate"),
    ("immediatly", "immediately"), ("intresting", "interesting"),
    ("restuarant", "restaurant"), ("goverment", "government"),
    ("informaiton", "information"), ("somethign", "something"), ("communcation", "communication"),
    ("responsibilty", "responsibility"), ("understnading", "understanding"),
    ("relationshp", "relationship"), ("absolutly", "absolutely"), ("professinal", "professional"),
    ("temperture", "temperature"),
  ]
  // `apparantly` and `experiance` are not here: a letter outside its block is the dearest
  // edit, and those two fix at 402pt and not at this file's 430pt, on the margin.
  for (typed, wanted) in fixes {
    #expect(standard.commit(for: word(typed, on: matcher)) == .correction(wanted), "\(typed)")
  }
  // `screenshot`, `screenshots`, `macbook`, `superclass` and `frontend` are not here: a tap on
  // `n`, `b` or `v` can be read as the space bar it borders, so each splits with no edit at
  // every level, today's included. `keybored` is not here either; A.29 has it. A.98.
  let stand = [
    "smartphone", "workflow", "bluetooth", "cryptocurrency", "livestream", "autocorrect",
    "instagram", "facetime", "spotify", "youtube", "airpods", "kocienda", "borekey", "tgtechie",
    "kubernetes", "javascript", "github", "postgres", "iphone", "iphones", "wifi",
    "jonah", "codebase", "dataset", "datasets", "backend", "washington",
  ]
  for typed in stand {
    #expect(standard.commit(for: word(typed, on: matcher)) == .literal(typed), "\(typed)")
  }
}

/// **Below its length, a level does not buy an edit at dead centre, and from it, it does.**
/// `CorrectionPolicy.price(edits:)` is defined to put that point at `shortestEditedWord`
/// taps, with the comparison strict; this asserts the definition rather than trusting the
/// arithmetic in its comment.
@Test func anEditBecomesAffordableAtTheLevelsShortestWord() {
  for level in Autocorrection.allCases {
    guard let policy = level.policy, let shortest = policy.shortestEditedWord else { continue }
    let cost = { (taps: Int) in Tuning.omissionPenalty + policy.price(edits: 1) }
    let slack = { (taps: Int) in policy.slack(literalCost: 0, taps: taps) }
    #expect(
      Tuning.comparableCost(cost(shortest)) < Tuning.comparableCost(slack(shortest)),
      "\(level) should afford an edit at \(shortest) taps")
    #expect(
      Tuning.comparableCost(cost(shortest - 1)) >= Tuning.comparableCost(slack(shortest - 1)),
      "\(level) should not afford an edit at \(shortest - 1) taps")
  }
}

/// **A long word missing from the list is not split into two, at any level.** Two words run
/// together is how most such words are made, and a split is weak evidence of a slip for
/// that reason. `CorrectionPolicy.weight(of:)`.
@Test func aCompoundMissingFromTheListIsNotSplitAtAnyLevel() {
  let matcher = makeMatcher()
  for typed in ["smartphone", "washington", "livestream", "javascript", "thankyou"] {
    #expect(matcher.lexicon.entries(forTapForm: typed).isEmpty, "\(typed) is in the list now")
    for level in Autocorrection.allCases {
      let commit = Predictor(matcher: matcher, autocorrection: { level }).commit(for: word(typed, on: matcher))
      #expect(commit == .literal(typed), "\(typed) at \(level) went in as \(commit.text)")
    }
  }
}

/// **The levels are ordered: each reaches at least as far as the one before.** A stronger
/// level with less slack or a longer shortest word would be stronger in name only.
@Test func eachLevelReachesAtLeastAsFarAsTheOneBefore() {
  let policies = Autocorrection.allCases.compactMap(\.policy)
  for (weaker, stronger) in zip(policies, policies.dropFirst()) {
    #expect(weaker.slackPerTap <= stronger.slackPerTap)
    #expect((weaker.shortestEditedWord ?? .max) >= (stronger.shortestEditedWord ?? .max))
  }
}

// MARK: - The stored setting

/// **Standard when never set, a plain round trip once it is, and the old switch's off is
/// still off.** The keys are saved and put back so this test leaves the container as it
/// found it, the way `AGENTS.md` asks a test that reads device state to.
@MainActor
@Test func autocorrectionDefaultsStandardAndPersistsWhenSet() {
  let keys = ["typing.autocorrection", "typing.autocorrect"]
  let store = SharedSettings.store
  let saved = keys.map { store?.object(forKey: $0) }
  defer {
    for (key, value) in zip(keys, saved) {
      if let value { store?.set(value, forKey: key) } else { store?.removeObject(forKey: key) }
    }
  }

  for key in keys { store?.removeObject(forKey: key) }
  #expect(SharedSettings.autocorrection == .standard)

  store?.set(false, forKey: "typing.autocorrect")
  #expect(SharedSettings.autocorrection == .off)

  for level in Autocorrection.allCases {
    SharedSettings.setAutocorrection(level)
    #expect(SharedSettings.autocorrection == level)
  }
  #expect(store?.object(forKey: "typing.autocorrect") == nil)
}
