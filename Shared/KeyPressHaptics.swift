// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md Appendix A.51 — stock's keyboard haptics are off by default, the preference
//   key that carries a person's answer, and what was and was not measured about reading it.
//   `SystemKeyboardPreferences` is where that key is read.

import UIKit

/// Whether a key press buzzes, which is the system's keyboard haptic setting and nothing else.
///
/// **The system preference is the only source.** Settings ▸ General ▸ Keyboard ▸ Haptic Feedback
/// is what a person has already said about every keyboard on the phone, so honouring it and only it
/// is the whole of matching stock — this keyboard buzzes exactly when the others do, and there is no
/// second answer of ours to disagree with it. The Human Interface Guidelines say so, verbatim:
/// "Respect people's systemwide settings and avoid including redundant versions of them in your
/// custom settings area." Apple follows it to the letter — the Haptic Feedback switch carries no
/// explanatory footer at all, read out of `KeyboardSettings.bundle/en.lproj/Keyboard~iphone.strings`
/// in the iOS 26.5 simulator runtime on 2026-09-07 — and this keyboard now does too.
///
/// **Off when nothing is known, and the reason is stock's rather than ours.** A.51 measured that
/// stock's haptics are off by default: the preference key does not exist until the switch is first
/// used. A keyboard that buzzes on first launch, on a phone whose owner turned that switch off, is
/// worse than a keyboard with no haptics at all, so an unreadable or absent preference reads as off.
///
/// BoreKey carried an in-app duplicate of this switch until 0.0.74, and that duplicate and its
/// code paths were removed so that the operating system's setting is the only one. A.51 had already
/// measured that the system value is readable from the extension with `hasFullAccess` false, which
/// is what makes reading it directly the whole implementation.
public enum KeyPressHaptics {
  /// The rule, as a pure function of the one input, so it can be read and tested without a device,
  /// a defaults suite or a view: on exactly when the system switch is on, off when it is off or
  /// could not be read.
  ///
  /// - Parameter systemPreference: `SystemKeyboardPreferences.keyboardHapticsEnabled`.
  public static func isEnabled(systemPreference: Bool?) -> Bool {
    systemPreference ?? false
  }

  /// The live answer, for the keyboard to ask at the moment a finger lands.
  public static var isEnabled: Bool {
    isEnabled(systemPreference: SystemKeyboardPreferences.keyboardHapticsEnabled)
  }
}

/// The buzz itself, and the only thing in this project that owns a feedback generator.
///
/// **The style is a choice and not a measurement, and this is the sentence that says so.**
/// No simulator produces a haptic, so what stock's key press actually feels like on a phone
/// was not measured and is not knowable from this machine. `.light` is chosen because a key
/// press is small and very frequent: at typing speed a heavier impact is the one a person
/// would ask us to turn off. Whoever holds a phone beside a stock keyboard may overrule
/// this, and should record what they felt rather than replacing one guess with another.
///
/// **It asks whether it is enabled rather than being switched off from outside**, so there
/// is no second copy of the answer to disagree with the first one.
@MainActor
public final class KeyPressFeedback {
  private let generator: UIImpactFeedbackGenerator
  private let isEnabled: () -> Bool

  public init(view: UIView, isEnabled: @escaping () -> Bool = { KeyPressHaptics.isEnabled }) {
    self.generator = UIImpactFeedbackGenerator(style: .light, view: view)
    self.isEnabled = isEnabled
  }

  /// A finger has landed on a key.
  ///
  /// `prepare()` afterwards rather than before, because the interesting latency is the
  /// *next* key's: at typing speed the taps come in a run, and warming the engine once a
  /// run has started is what keeps the rest of it prompt.
  public func keyWentDown() {
    guard isEnabled() else { return }
    generator.impactOccurred()
    generator.prepare()
  }
}
