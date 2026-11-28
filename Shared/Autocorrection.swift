// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md section 6.3 — the commit rule these levels parameterize.
//   SPEC.md Appendix A.98 — what each level was measured to do, and why the default is where
//   it is.

import Foundation

/// How readily a word boundary replaces what was typed with the keyboard's reading of it.
///
/// **One value, and off is one of its states.** It replaced a switch, and a switch beside a
/// strength would have let somebody choose a strength for a correction that is turned off,
/// which is a state with no meaning.
///
/// Every level keeps the reading in the bar whether or not a boundary takes it: what changes
/// is only when a space, a return or a punctuation mark puts it in the field.
public enum Autocorrection: String, CaseIterable, Sendable {
  /// A boundary commits exactly what was typed.
  case off
  /// Less reach than standard, and never a dropped, doubled or swapped letter.
  case light
  /// The default.
  case standard
  /// More reach, and a dropped, doubled or swapped letter fixed in shorter words.
  case strong

  /// The level's name in the app's picker. An option label is a name, so title-style and
  /// with no article (AGENTS.md, "The documents that decide a string").
  public var title: String {
    switch self {
    case .off: return "Off"
    case .light: return "Light"
    case .standard: return "Standard"
    case .strong: return "Strong"
    }
  }

  /// What a boundary is allowed to do at this level, or `nil` when it may do nothing.
  public var policy: CorrectionPolicy? {
    switch self {
    case .off: return nil
    case .light: return CorrectionPolicy(slackPerTap: 0.35, shortestEditedWord: nil)
    case .standard: return CorrectionPolicy(slackPerTap: 0.5, shortestEditedWord: 9)
    case .strong: return CorrectionPolicy(slackPerTap: 0.65, shortestEditedWord: 6)
    }
  }
}

/// The two numbers a level of `Autocorrection` comes down to. SPEC.md section 6.3 has the
/// rule they sit in:
///
///     commit the reading R when  cost(R) + price(edits(R))  <  literalCost + slackPerTap × taps
///
/// **`slackPerTap` is how far past the typing's own sloppiness a reading may sit**, per tap:
/// 0.5 is half a key of extra reach per letter. It was the one constant here until 0.0.86,
/// and `standard` keeps it.
///
/// **`shortestEditedWord` is how long a run of taps has to be before the boundary will accept
/// a reading that supposes a tap was dropped, doubled or swapped**, and `nil` is never. An edit
/// is one event, so it is priced once and not per tap (A.29), but what it competes against is
/// the chance that the typing was meant exactly as it stands, and that chance falls with every
/// tap: a string of eleven taps one slip from a word is almost never somebody's own spelling,
/// and a string of four often is. So the price is set where an edit becomes affordable, at
/// dead centre, on a run of exactly this many taps. A.98 has the measurement by length.
public struct CorrectionPolicy: Sendable, Equatable {
  public let slackPerTap: Double
  public let shortestEditedWord: Int?

  public init(slackPerTap: Double, shortestEditedWord: Int?) {
    self.slackPerTap = slackPerTap
    self.shortestEditedWord = shortestEditedWord
  }

  /// What a boundary adds to a reading's cost for the edits in it, on top of the matcher's
  /// own penalty for each. Infinite when edits are never accepted.
  ///
  /// At dead centre a single dropped tap costs `omissionPenalty` and the literal costs
  /// nothing, so it commits when `omissionPenalty + price < slackPerTap × taps`. Pricing at
  /// `slackPerTap × (shortestEditedWord − 1) − omissionPenalty` makes that true from
  /// `shortestEditedWord` taps up and false below, with the comparison strict.
  public func price(edits: Int) -> Double {
    guard edits > 0 else { return 0 }
    guard let shortest = shortestEditedWord else { return .infinity }
    let perEdit = slackPerTap * Double(shortest - 1) - Tuning.omissionPenalty
    return perEdit * Double(edits)
  }

  /// What a boundary weighs a reading at: its cost, plus the price of its edits. Infinite
  /// for a reading the boundary never takes.
  ///
  /// **A space nobody struck is never bought, at any level.** Every edit in a split is one:
  /// `ConstellationMatcher.splits(for:)` builds a split only from pieces that match their taps
  /// exactly, and the one supposition it makes is the space between them. And two words run
  /// together is the commonest shape a real word missing from the list takes — `smartphone`,
  /// `livestream`, `washington`, `javascript` all split into two words of it — so a run that
  /// splits is weak evidence of a slip at any length, where a run one letter from a word is
  /// strong evidence once it is long. Measured: priced like a letter, `standard` turned six
  /// of thirty-nine such words into two at dead centre (A.98). The split stays in the bar.
  public func weight(of candidate: Candidate) -> Double {
    if candidate.reading.wordCount > 1, candidate.edits > 0 { return .infinity }
    return candidate.cost + price(edits: candidate.edits)
  }

  /// How costly a reading may be and still replace the typing.
  public func slack(literalCost: Double, taps: Int) -> Double {
    literalCost + slackPerTap * Double(taps)
  }
}
