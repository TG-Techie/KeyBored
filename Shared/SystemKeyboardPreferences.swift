// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md Appendix A.51 — the haptics key, and that this extension can read the domain
//   from another process with `hasFullAccess` false.
//   SPEC.md Appendix A.96 — the "." Shortcut key, and that it is absent until first flipped.

import Foundation

/// What iOS knows about how a person wants a keyboard to behave, that this keyboard is
/// allowed to read, and the only code in this project that opens iOS's keyboard preferences.
///
/// **Three keys, and they are preferences rather than interfaces.** Settings, General, Keyboard
/// writes each switch into `com.apple.keyboard.preferences`, and A.51 measured that this
/// extension can read that domain in another process with `hasFullAccess` false. Nothing in
/// the SDK declares any of them, so each can stop being there — the answers are optional, and
/// "could not tell" is a value callers have to handle rather than a silent `false`.
///
/// **The read is taken fresh every time and never cached.** A.51 held one presentation open
/// and watched the value change from outside the process within one two-second tick, so a
/// read at the moment of a key press is current and nothing here has to observe a
/// notification.
public enum SystemKeyboardPreferences {
  static let domain = "com.apple.keyboard.preferences"
  static let hapticsKey = "KeyboardVisceral"
  static let periodShortcutKey = "KeyboardPeriodShortcut"
  static let smartPunctuationKey = "SmartQuotesEnabled"

  /// Whether the system's own keyboard haptics are switched on, or `nil` when the
  /// preference is absent or could not be read at all.
  ///
  /// `object(forKey:)` rather than `bool(forKey:)`, because the latter answers `false` for
  /// a key that is not there and `false` is also a real answer. The difference is the whole
  /// point of this type: absent means the person has never touched the switch, and A.51
  /// measured that the key is written on first use.
  public static var keyboardHapticsEnabled: Bool? { flag(hapticsKey) }

  /// Whether Settings' "." Shortcut switch is on, or `nil` when the preference is absent or
  /// could not be read. A.96 measured it absent on a fresh device whose switch draws on, and
  /// written as 0 or 1 from the first flip.
  public static var periodShortcutEnabled: Bool? { flag(periodShortcutKey) }

  /// Whether Settings' Smart Punctuation switch is on, or `nil` when the preference is absent
  /// or could not be read.
  ///
  /// **Settings writes two keys for the one switch, and stock reads one.** Flipping Smart
  /// Punctuation off wrote `SmartQuotesEnabled = 0` and `SmartDashesEnabled = 0`, and back on
  /// wrote 1 and 1 (simulator, iOS 26.5, 2026-12-17). Stock's keyboard followed
  /// `SmartQuotesEnabled` alone: with it 0 and the other 1, quotes, `--` and `...` all went in
  /// as typed; with it 1 and `SmartDashesEnabled` 0, all three were still converted. So this
  /// is the key for the whole switch, and the other is not read. The key is absent on a device
  /// whose switch was never touched, and stock converts there, so absent means on.
  public static var smartPunctuationEnabled: Bool? { flag(smartPunctuationKey) }

  private static func flag(_ key: String) -> Bool? {
    guard let defaults = UserDefaults(suiteName: domain) else { return nil }
    return (defaults.object(forKey: key) as? NSNumber)?.boolValue
  }
}
