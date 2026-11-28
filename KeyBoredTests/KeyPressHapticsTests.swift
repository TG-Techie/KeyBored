// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md Appendix A.51 — stock's haptics are off by default, the preference key, and
//   what was and was not measured about reading it.

import Testing

@testable import KeyBored

// MARK: - Whether a key press buzzes

/// **The system switch decides, both ways, and nothing else does.** A person who turned
/// keyboard haptics on for every other keyboard on the phone gets them here without being
/// asked again, and a person who turned them off is not overruled. This is the whole of the
/// rule since 0.0.74: the OS setting is the only source.
@Test func theSystemSwitchIsTheWholeAnswer() {
  #expect(KeyPressHaptics.isEnabled(systemPreference: true) == true)
  #expect(KeyPressHaptics.isEnabled(systemPreference: false) == false)
}

/// **Nothing known, nothing buzzes**, and this is the case a device is most likely to be in
/// if the cross-domain read that A.51 measured on a simulator does not work on a phone.
///
/// A person who has never touched the switch has an absent preference, which A.51 measured is
/// stock's own off-by-default; and a phone where the read fails altogether is also silent
/// here. Both are `nil`, and the honest answer to `nil` is no buzz.
@Test func nothingKnownMeansNoBuzz() {
  #expect(KeyPressHaptics.isEnabled(systemPreference: nil) == false)
}

/// The preference this keyboard reads is named once, and the name is the whole of what
/// makes the feature work — a typo here is a feature that silently defers to nothing.
///
/// A.51 found `KeyboardVisceral` in `com.apple.keyboard.preferences` by diffing the
/// simulator's preference files around a flip of the Settings switch. Nothing in the SDK
/// declares either string, so this test is a guard on a transcription rather than on a
/// behaviour.
@Test func theSystemPreferenceIsTheOneThatWasMeasured() {
  #expect(SystemKeyboardPreferences.domain == "com.apple.keyboard.preferences")
  #expect(SystemKeyboardPreferences.hapticsKey == "KeyboardVisceral")
}
