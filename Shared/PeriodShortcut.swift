// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md Appendix A.96 — stock's double-space period, measured: the window, the characters
//   it follows and refuses, the third space, and the system switch that turns it off.

import Foundation

/// When a second space becomes a period: stock's "." Shortcut, the one Settings describes as
/// "Double tapping the space bar will insert a period followed by a space."
///
/// **Whether it happens at all is iOS's switch and nothing else.** Settings, General, Keyboard,
/// "." Shortcut is what a person has already said about every keyboard on the phone, so this
/// keyboard reads it and carries no switch of its own — the same arrangement as
/// `KeyPressHaptics`, for the same reason. System settings is the source of truth
/// for whether this is enabled or disabled.
///
/// **On when nothing is known, and the reason is stock's.** A.96 measured the key absent on a
/// fresh device whose switch draws on: absent is the person who never touched it, and stock
/// gives that person the period. That is the opposite default to haptics, and both are what the
/// stock keyboard does with the same absence.
public enum PeriodShortcut {
  /// How long after a space a second one still makes the period. Measured, A.96: a second space
  /// 1.25 s after the first made the period in two runs, and 1.3 s and longer made a plain space
  /// in every run.
  static let window: TimeInterval = 1.25

  /// The characters a period does not follow: stock, measured against each of them in A.96,
  /// leaves the second space a plain space. They already end a sentence or a clause, or join
  /// two words, and a period after one is not what anyone double-tapped for. Every other
  /// character measured — letters, digits, `)`, both quotes, `/` and `@` — takes the period.
  static let refusedAfter: Set<Character> = [".", ",", "!", "?", ":", ";", "-"]

  /// Whether this space should go in as ". " in place of the space before it.
  ///
  /// - Parameters:
  ///   - before: the text in front of the cursor, before this space goes in.
  ///   - elapsed: how long since the previous insertion, if that insertion was a space;
  ///     `nil` when anything else went in after it, or nothing has.
  ///
  /// **What is in front of the cursor decides the rest**, so nothing here remembers what the
  /// first space followed. The third space of a run finds `. ` in front of it and is a plain
  /// space, which is what A.96 measured stock doing; a delete between the two leaves no space
  /// in front of the second; a field emptied under the keyboard has nothing in front of it.
  static func applies(before: String?, elapsed: TimeInterval?) -> Bool {
    guard let elapsed, elapsed <= window, let before, before.last == " " else { return false }
    guard let prior = before.dropLast().last else { return false }
    return !prior.isWhitespace && !refusedAfter.contains(prior)
  }

  /// The rule for the switch, as a pure function of the one input.
  ///
  /// - Parameter systemPreference: `SystemKeyboardPreferences.periodShortcutEnabled`.
  public static func isEnabled(systemPreference: Bool?) -> Bool {
    systemPreference ?? true
  }

  /// The live answer, asked at the second space.
  public static var isEnabled: Bool {
    isEnabled(systemPreference: SystemKeyboardPreferences.periodShortcutEnabled)
  }
}
