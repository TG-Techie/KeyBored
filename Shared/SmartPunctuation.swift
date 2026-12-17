// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md Appendix A.10 for the quote measurements of 2026-09-06, and Appendix A.114 for
//   the quote table, dashes, ellipsis and the system switch, measured 2026-12-17.

/// What the keys that stock's Smart Punctuation touches actually put in the field: the two
/// quote keys, the hyphen, and the period.
///
/// **One function decides it, from what is in front of the cursor and the two switches.**
/// `strike(_:after:quotes:dashes:)` is the only code that turns one of these characters into
/// the text that goes in, so a quote that is curly while Settings says straight, or a `--`
/// that stays two hyphens while Settings says smart, is not a defect that can be patched in
/// one place and left in another. Whether the switches are on is decided by the caller:
/// Settings' Smart Punctuation (`SystemKeyboardPreferences.smartPunctuationEnabled`) and the
/// field's own refusal (`DocumentTraits`).
///
/// The quote keys are drawn with the curly glyphs, because stock draws them that way — the
/// cap says `’` and `”`, not `'` and `"`. But the glyph on the cap is not the character that
/// goes in: stock picks the opening or the closing form from what is already in front of
/// the cursor, so one key produces two characters and the cap can only show one of them.
///
/// Every case here was read off a simulator by typing with the stock keyboard and then
/// copying the field, so the codepoint comes from the pasteboard rather than from a
/// screenshot of a glyph — `‘` and `’` are a few pixels apart at 3x and telling them apart
/// by eye is exactly the mistake SPEC.md Appendix A.9 is about.
///
/// **A quote opens after nothing, after whitespace, and after the characters in `openers`;
/// it closes after everything else.** The table is stock's and not a principle: `<`, `=`
/// and `@` open and `>`, `+` and `#` close, and nothing about either set says why, so it is
/// a list rather than a character class. The one rule with a shape is the nesting pair,
/// which is why this is not a paired-quote state machine: stock closes after its *own*
/// opening quote — `“` then `"` is `“”` — and opens after the other kind's, so `“` then `'`
/// is `“‘` and `‘` then `"` is `‘“`.
///
/// **Dashes and the ellipsis follow the same switch as the quotes**, and are decided at the
/// character that completes them, not later: the second hyphen of `--` becomes an em dash
/// there and then, or an en dash when a digit sits directly in front (`1--` is `1–`, and
/// `1 --` is `1 —`), and the third period of `...` becomes `…`. A third hyphen after the dash
/// is a hyphen, and a fourth period after the ellipsis is a period.
public enum SmartPunctuation {
  /// The apostrophe key's cap glyph, and the character it produces mid-word.
  public static let apostrophe: Character = "\u{2019}"
  /// The double-quote key's cap glyph, and the character it produces mid-sentence.
  public static let quote: Character = "\u{201D}"

  /// The opening forms, which the two keys above produce at the start of a quotation.
  ///
  /// Named because two rules need them by name rather than by codepoint: the resolution
  /// above, and which marks a sentence can open with in `KeyboardController`.
  public static let openingSingleQuote: Character = "\u{2018}"
  public static let openingDoubleQuote: Character = "\u{201C}"

  public static let enDash: Character = "\u{2013}"
  public static let emDash: Character = "\u{2014}"
  public static let ellipsis: Character = "\u{2026}"

  /// The two quote keys, which share one rule and differ only in what opening after the
  /// other's opening quote means.
  public enum Quote: Sendable {
    case single, double
  }

  /// What one strike puts in the field: the text, and how many characters in front of the
  /// cursor it takes out first.
  ///
  /// **A dash and an ellipsis replace what is already there**, which a quote never does, so
  /// the replacement is part of the answer rather than something the caller works out again
  /// from the text.
  public struct Strike: Equatable, Sendable {
    public var erases: Int
    public var text: String

    public init(erases: Int = 0, text: String) {
      self.erases = erases
      self.text = text
    }
  }

  /// The rule for Settings' switch, as a pure function of the one input.
  ///
  /// - Parameter systemPreference: `SystemKeyboardPreferences.smartPunctuationEnabled`.
  ///
  /// On when nothing is known, and the reason is stock's: the key is absent on a device whose
  /// switch was never touched, and stock converts there. The same arrangement as
  /// `PeriodShortcut.isEnabled(systemPreference:)`, for the same reason.
  public static func isEnabled(systemPreference: Bool?) -> Bool {
    systemPreference ?? true
  }

  /// The live answer, asked at each quote, hyphen and period struck.
  public static var isEnabled: Bool {
    isEnabled(systemPreference: SystemKeyboardPreferences.smartPunctuationEnabled)
  }

  /// What a strike on `character` inserts, given the text in front of the cursor.
  ///
  /// Anything that is not one of the four keys above is inserted exactly as struck, which is
  /// the whole of the numbers and symbols planes apart from them.
  ///
  /// - Parameters:
  ///   - before: the text in front of the cursor, `nil` when the host does not say, which
  ///     reads as the start of the field.
  ///   - quotes: whether the quote keys may produce curly characters.
  ///   - dashes: whether `--` and `...` may be replaced. Also false when the caller cannot
  ///     take characters back out, because a live selection would be deleted in their place.
  public static func strike(
    _ character: Character, after before: String?, quotes: Bool, dashes: Bool,
  ) -> Strike {
    switch character {
    case apostrophe:
      guard quotes else { return Strike(text: "'") }
      return Strike(text: String(curly(.single, after: before?.last)))
    case quote:
      guard quotes else { return Strike(text: "\"") }
      return Strike(text: String(curly(.double, after: before?.last)))
    case "-" where dashes && before?.last == "-":
      // A digit directly in front of the pair makes it a range: `1--2` is `1–2`.
      let digitBefore = before?.dropLast().last?.isNumber == true
      return Strike(erases: 1, text: String(digitBefore ? enDash : emDash))
    case "." where dashes && before?.hasSuffix("..") == true:
      return Strike(erases: 2, text: String(ellipsis))
    default:
      return Strike(text: String(character))
    }
  }

  /// The curly character a quote key gives after `previous`.
  static func curly(_ quote: Quote, after previous: Character?) -> Character {
    switch (quote, opens(quote, after: previous)) {
    case (.single, true): return openingSingleQuote
    case (.single, false): return apostrophe
    case (.double, true): return openingDoubleQuote
    case (.double, false): return self.quote
    }
  }

  /// Whether the apostrophe key returns the keyboard to the letters plane.
  ///
  /// It does, and the double quote does not, and neither does the period, the comma or a
  /// digit — all four measured the same afternoon by tapping the key and screenshotting
  /// which plane came back. It is a sensible asymmetry rather than an oversight: an
  /// apostrophe is nearly always typed inside a word, so the next tap after it is a
  /// letter, and every other key on that plane is not.
  public static func returnsToLetters(after character: Character) -> Bool {
    character == apostrophe
  }

  /// The characters a quote opens after, besides whitespace and the start of the field.
  ///
  /// Measured against stock in Messages on an iPhone 17 Pro Max simulator running iOS 26.5,
  /// 2026-12-17, by typing `x`, the character, then each quote key and a letter, and reading
  /// the field back off the pasteboard: both quotes opened after each of these and closed
  /// after every other ASCII punctuation character tried (`) ] } > + * & # $ % ^ _ \ | ~ `` ` ``
  /// `, . ! ? : ;`), after `’`, `”`, `…`, `«`, `»` and `•`, and after a letter or a digit.
  /// SPEC.md Appendix A.114.
  static let openers: Set<Character> = [
    "(", "[", "{", "<", "=", "@", "-", "/", enDash, emDash,
  ]

  /// Whether `quote` opens after `previous`.
  ///
  /// Also read by `DictationTranscript.separator`, to tell a straight quote that opened from
  /// one that closed.
  static func opens(_ quote: Quote, after previous: Character?) -> Bool {
    guard let previous else { return true }
    if previous.isWhitespace || openers.contains(previous) { return true }
    // The nesting pair: stock closes after its own opening quote and opens after the other's.
    switch (quote, previous) {
    case (.single, openingDoubleQuote), (.double, openingSingleQuote): return true
    default: return false
    }
  }
}
