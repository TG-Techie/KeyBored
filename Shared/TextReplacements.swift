// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md Appendix A.52 — what iOS hands a keyboard, what stock does with it, and which
//   parts of that were measured rather than assumed.

/// Everything iOS hands a keyboard in its supplementary lexicon, sorted into the two kinds
/// of thing that are in it.
///
/// **The split is by role, not by content, and nothing is dropped.** A pair whose
/// `userInput` and `documentText` differ is an expansion — a Text Replacement shortcut —
/// and belongs in the lookup table. Every other pair is a word for a keyboard to recognise,
/// which on a phone with contacts is mostly the names in them, and belongs in the lexicon
/// the matcher predicts against. 30 of the 31 entries on the test simulator were the second
/// kind and this keyboard used to throw all 30 away.
///
/// It is here rather than in the extension's callback so that the rule can be read and
/// tested without a keyboard, a host and a phone with somebody's contacts on it.
public struct SupplementaryLexicon: Sendable {
  /// The expansions, as the table the bar consults.
  public let replacements: TextReplacements

  /// The recognition words, exactly as iOS handed them over.
  ///
  /// **Neither sorted nor deduplicated here, on purpose.** Both are `WordList`'s to do, and
  /// doing them in two places is two rules that have to agree. This one says what the
  /// system said; `WordList` says what a word list is.
  public let words: [String]

  public init(pairs: [(userInput: String, documentText: String)]) {
    var expansions: [(shortcut: String, expansion: String)] = []
    var recognized: [String] = []
    for pair in pairs {
      if pair.userInput != pair.documentText {
        expansions.append((shortcut: pair.userInput, expansion: pair.documentText))
      } else {
        recognized.append(pair.documentText)
      }
    }
    replacements = TextReplacements(pairs: expansions)
    words = recognized
  }
}

/// The shortcuts a person set up in Settings ▸ General ▸ Keyboard ▸ Text Replacement.
///
/// **This is a lookup table and nothing else.** It does not score, it does not rank, and it
/// never reaches the matcher: a shortcut either is exactly what was typed or it is not.
/// SPEC.md section 10 open question 1 is whether the lexicon's *words* should join the
/// matcher's dictionary, and that question is deliberately still open — nothing here is a
/// start on it.
///
/// The keyboard builds one of these from `UILexicon` at each presentation and holds no other
/// copy. `PRIVACY.md` says so, and says that the entries are never written down or logged.
/// **That claim is about the expansions and only about them**: the recognition half of the
/// same answer *is* written down, in the shared container, behind a switch, and that
/// document describes it separately. `SupplementaryLexicon` above is where the two part.
public struct TextReplacements: Sendable, Equatable {
  /// Nobody's shortcuts: what the container app has, and what the keyboard has until iOS
  /// answers.
  public static let none = TextReplacements(pairs: [])

  /// Shortcut to expansion, with the shortcut folded to lowercase.
  ///
  /// **Folded because stock matches that way**, measured on an iPhone 17 Pro simulator
  /// running iOS 26.5 on 2026-09-07: with the search field's auto-capitalization arming
  /// shift, `Omw` went into the field and stock still offered `On my way!`, whose stored
  /// shortcut is `omw`. A case-sensitive table would fail on the first word of every
  /// sentence, which is where a shortcut is most likely to be typed.
  private let byShortcut: [String: String]

  /// Builds the table, dropping every pair that is not an expansion.
  ///
  /// **Most of what iOS hands over is not a text replacement**, and treating it as one
  /// would be the defect that looks like it works. Of the 31 entries returned on that
  /// simulator, 30 had `userInput` and `documentText` equal — words for a keyboard to
  /// recognise rather than shortcuts to expand. Expanding those would replace ordinary
  /// words with themselves.
  ///
  /// Later pairs win over earlier ones with the same shortcut. iOS is not documented to
  /// return duplicates and none were observed; this is the arbitrary half of a rule that
  /// has to say something, and it is arbitrary rather than measured.
  public init(pairs: [(shortcut: String, expansion: String)]) {
    var table: [String: String] = [:]
    for pair in pairs {
      let shortcut = pair.shortcut.lowercased()
      guard !shortcut.isEmpty, !pair.expansion.isEmpty, pair.shortcut != pair.expansion
      else { continue }
      table[shortcut] = pair.expansion
    }
    byShortcut = table
  }

  /// How many shortcuts survived. The keyboard has no use for this; the tests do.
  public var count: Int { byShortcut.count }

  /// The expansion for exactly this text, or nothing.
  ///
  /// Exact, not prefix and not fuzzy. A shortcut is something a person typed on purpose,
  /// so the one thing this must never do is guess: `omw` expands and `omwe` does not.
  public func expansion(for typed: String) -> String? {
    byShortcut[typed.lowercased()]
  }
}
