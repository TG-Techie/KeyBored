// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   Apple, "Configuring open access for a custom keyboard" — the list of what a keyboard
//   may and may not do without it, quoted in SPEC.md A.53.
//   PRIVACY.md — what BoreKey declares and what it uses the permission for. A change here
//   is a change to that document.

import Foundation

/// What the container app can tell about a keyboard's Full Access.
///
/// **Only the extension can answer the question, and only the app needs the answer.**
/// `hasFullAccess` is a property of `UIInputViewController`, so it exists in one process and
/// is wanted in the other. The keyboard writes what it saw into the shared container at each
/// presentation and the app reads it back; there is no other route, because iOS offers the
/// app nothing to ask.
///
/// **That makes every answer here a report about the past, not a live reading**, and the
/// three cases below are shaped around saying so rather than around being tidy.
public enum FullAccess {
  public enum State: Equatable {
    /// The keyboard was last on screen with Full Access.
    case granted
    /// The keyboard was last on screen without it, and was still able to say so.
    case denied
    /// The keyboard has not said. It may never have been on screen since it was added, the
    /// shared container may be unreachable, and it may have been unable to write — which is
    /// itself one of the things not having Full Access does.
    ///
    /// **The ambiguity is real and is not resolvable from this process.** Apple's guide says
    /// a keyboard without open access has "read-only access to containing app's shared
    /// containers", so a keyboard that cannot write is indistinguishable here from one that
    /// has never run. Anything shown to a person for this case has to be true of both.
    case unreported

  }

  /// The rule, as a function of its one input, so it can be read and tested without a
  /// container. The same shape as `KeyPressHaptics.isEnabled(systemPreference:)` and for the
  /// same reason.
  public static func state(reported: Bool?) -> State {
    switch reported {
    case .some(true): .granted
    case .some(false): .denied
    case nil: .unreported
    }
  }

  /// The same route, written the way Apple writes one on iPhone.
  ///
  /// **A sentence with the word "then" rather than a row of arrows**, which is what Apple's
  /// own support pages use: "Go to Settings, then tap Privacy & Security, then tap
  /// Tracking" — support.apple.com/en-us/102420, read 2026-09-08.
  ///
  /// It ends with the keyboard's own name, read off its bundle, because each of the app's
  /// keyboards is its own row in that list.
  public static func settingsSentence(for keyboard: String) -> String {
    "Go to Settings, then tap General, then Keyboard, then Keyboards, then \(keyboard)."
  }
}
