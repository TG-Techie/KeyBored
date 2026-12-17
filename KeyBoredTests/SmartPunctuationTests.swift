// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md Appendix A.114 for the readings every row below came from.

import Foundation
import Testing

@testable import KeyBored

/// Every row is a case typed with the stock keyboard in Messages on an iPhone 17 Pro Max
/// simulator, iOS 26.5, on 2026-12-17, and read back off the simulator's pasteboard: `x`, the
/// character in front, the quote key, a letter. The expected codepoints come from the
/// pasteboard and not from a screenshot, so `‘` and `’` are not being told apart by eye.
@Suite("Smart punctuation, as stock does it")
struct SmartPunctuationTests {
  private let open1 = "\u{2018}"
  private let close1 = "\u{2019}"
  private let open2 = "\u{201C}"
  private let close2 = "\u{201D}"

  private func quote(_ key: Character, after before: String?) -> String {
    SmartPunctuation.strike(key, after: before, quotes: true, dashes: true).text
  }

  @Test func bothQuotesOpenAfterTheStartWhitespaceAndTheOpeners() {
    let openers = ["", "x ", "x\n", "x(", "x[", "x{", "x<", "x=", "x@", "x-", "x/", "x\u{2013}", "x\u{2014}"]
    for before in openers {
      let text = before.isEmpty ? nil : before
      #expect(quote(SmartPunctuation.apostrophe, after: text) == open1, "single after \(before.debugDescription)")
      #expect(quote(SmartPunctuation.quote, after: text) == open2, "double after \(before.debugDescription)")
    }
  }

  @Test func bothQuotesCloseAfterEverythingElseMeasured() {
    let closers = [
      "x)", "x]", "x}", "x>", "x+", "x*", "x&", "x#", "x$", "x%", "x^", "x_", "x\\", "x|", "x~",
      "x`", "x,", "x.", "x!", "x?", "x:", "x;", "x\u{2019}", "x\u{201D}", "x\u{2026}", "x\u{AB}",
      "x\u{BB}", "x\u{2022}", "xa", "x1",
    ]
    for before in closers {
      #expect(quote(SmartPunctuation.apostrophe, after: before) == close1, "single after \(before.debugDescription)")
      #expect(quote(SmartPunctuation.quote, after: before) == close2, "double after \(before.debugDescription)")
    }
  }

  /// Stock closes after its own opening quote and opens after the other kind's, which is why
  /// this is not a paired-quote state machine.
  @Test func aQuoteClosesAfterItsOwnOpeningAndOpensAfterTheOthers() {
    #expect(quote(SmartPunctuation.quote, after: "x\u{201C}") == close2)
    #expect(quote(SmartPunctuation.apostrophe, after: "x\u{201C}") == open1)
    #expect(quote(SmartPunctuation.apostrophe, after: "x\u{2018}") == close1)
    #expect(quote(SmartPunctuation.quote, after: "x\u{2018}") == open2)
  }

  @Test func theSecondHyphenBecomesAnEmDashAndAfterADigitAnEnDash() {
    func dash(after before: String) -> SmartPunctuation.Strike {
      SmartPunctuation.strike("-", after: before, quotes: true, dashes: true)
    }
    #expect(dash(after: "xa-") == .init(erases: 1, text: "\u{2014}"))
    #expect(dash(after: "x1a-") == .init(erases: 1, text: "\u{2014}"))
    #expect(dash(after: "x1-") == .init(erases: 1, text: "\u{2013}"))
    // A space between the digit and the pair makes it prose, not a range: `1 -- 2` is `1 — 2`.
    #expect(dash(after: "x1 -") == .init(erases: 1, text: "\u{2014}"))
    // A lone hyphen, and the third of three, are hyphens: `a---` is `a—-`.
    #expect(dash(after: "xa") == .init(text: "-"))
    #expect(dash(after: "xa\u{2014}") == .init(text: "-"))
  }

  @Test func theThirdPeriodBecomesAnEllipsisAndTheFourthIsAPeriod() {
    func period(after before: String) -> SmartPunctuation.Strike {
      SmartPunctuation.strike(".", after: before, quotes: true, dashes: true)
    }
    #expect(period(after: "xa..") == .init(erases: 2, text: "\u{2026}"))
    #expect(period(after: "xa.") == .init(text: "."))
    #expect(period(after: "xa\u{2026}") == .init(text: "."))
    // Three periods have to be in a row: `. ..` and `.. .` stay as typed.
    #expect(period(after: "xa. .") == .init(text: "."))
    #expect(period(after: "xa.. ") == .init(text: "."))
    #expect(period(after: "x1.") == .init(text: "."))
  }

  @Test func withTheSwitchesOffEveryKeyIsTheCharacterOnTheKey() {
    func off(_ key: Character, _ before: String?) -> String {
      SmartPunctuation.strike(key, after: before, quotes: false, dashes: false).text
    }
    #expect(off(SmartPunctuation.apostrophe, "x ") == "'")
    #expect(off(SmartPunctuation.quote, "x ") == "\"")
    #expect(SmartPunctuation.strike("-", after: "xa-", quotes: false, dashes: false) == .init(text: "-"))
    #expect(SmartPunctuation.strike(".", after: "xa..", quotes: false, dashes: false) == .init(text: "."))
  }

  /// The quotes and the dashes are separate answers: a field can refuse one and not the other.
  @Test func theQuoteSwitchAndTheDashSwitchAreIndependent() {
    #expect(SmartPunctuation.strike("-", after: "xa-", quotes: false, dashes: true).text == "\u{2014}")
    #expect(SmartPunctuation.strike(SmartPunctuation.quote, after: "x ", quotes: true, dashes: false).text == open2)
  }

  @Test func settingsSwitchIsOnWhenTheKeyIsAbsent() {
    // Measured 2026-12-17: the key is absent on a device whose switch was never touched, and
    // stock converts there.
    #expect(SmartPunctuation.isEnabled(systemPreference: nil))
    #expect(SmartPunctuation.isEnabled(systemPreference: true))
    #expect(SmartPunctuation.isEnabled(systemPreference: false) == false)
  }
}
