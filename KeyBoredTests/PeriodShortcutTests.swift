// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md Appendix A.96 — stock's double-space period, measured character by character.

import Testing

@testable import KeyBored

// MARK: - Whether a second space is a period

/// Every character A.96 measured stock putting a period after, with a space and the second
/// space 0.3 s behind the first.
@Test(arguments: ["hi ", "hi1 ", "hi) ", "hi\" ", "hi' ", "hi/ ", "hi@ ", "hi” ", "hi’ "])
func stockPutsAPeriodAfter(_ before: String) {
  #expect(PeriodShortcut.applies(before: before, elapsed: 0.3))
}

/// Every character A.96 measured stock refusing: each already ends a sentence or a clause, or
/// joins two words.
@Test(arguments: ["hi. ", "hi, ", "hi! ", "hi? ", "hi: ", "hi; ", "hi- "])
func stockLeavesASpaceAfter(_ before: String) {
  #expect(!PeriodShortcut.applies(before: before, elapsed: 0.3))
}

/// The window's two measured edges.
@Test func theWindowIsStocks() {
  #expect(PeriodShortcut.applies(before: "hi ", elapsed: 1.25))
  #expect(!PeriodShortcut.applies(before: "hi ", elapsed: 1.3))
}

/// Nothing to end, or no space struck just before: a plain space.
@Test func withoutAWordAndASpaceItIsASpace() {
  #expect(!PeriodShortcut.applies(before: "hi ", elapsed: nil))
  #expect(!PeriodShortcut.applies(before: nil, elapsed: 0.3))
  #expect(!PeriodShortcut.applies(before: " ", elapsed: 0.3))
  #expect(!PeriodShortcut.applies(before: "hi  ", elapsed: 0.3))
  #expect(!PeriodShortcut.applies(before: "hi", elapsed: 0.3))
  #expect(!PeriodShortcut.applies(before: "hi\n ", elapsed: 0.3))
}

// MARK: - Whose switch it is

/// **The system switch decides, both ways**, and a person who never touched it gets stock's
/// default, which is on: A.96 measured the key absent on a device whose switch draws on.
@Test func theSystemSwitchDecidesAndAbsentIsOn() {
  #expect(PeriodShortcut.isEnabled(systemPreference: true))
  #expect(!PeriodShortcut.isEnabled(systemPreference: false))
  #expect(PeriodShortcut.isEnabled(systemPreference: nil))
}

/// A guard on a transcription: nothing in the SDK declares the key, and a typo here is a
/// switch the keyboard silently never reads. A.96 found it by reading the key before and after
/// flipping the Settings switch.
@Test func thePeriodShortcutKeyIsTheOneThatWasMeasured() {
  #expect(SystemKeyboardPreferences.periodShortcutKey == "KeyboardPeriodShortcut")
}
