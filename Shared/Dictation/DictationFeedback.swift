// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md A.102 — the small moments of dictating, and why each cue is where it is.

import UIKit

/// The tap a keyboard gives when words start being written, so a person who started a dictation
/// and looked away knows, without looking back, that the keyboard is now typing what they say.
///
/// **One moment, and the status decides which.** `DictationStatus.beganRecording(since:)` is the
/// rule; this only remembers the last status it saw and plays the tap when the rule says so. Each
/// keyboard's `DictationClient` holds one and feeds it every status change, so the moment feels the
/// same from either keyboard and neither controller tracks a previous status.
///
/// **It follows the system's keyboard haptic switch**, the one `KeyPressHaptics` reads, rather
/// than adding a switch of our own: it is a keyboard's haptic, and a person who turned keyboard
/// haptics off asked for none.
@MainActor
public final class DictationFeedback {
  private let play: () -> Void
  private let isEnabled: () -> Bool
  private var last: DictationStatus?

  public convenience init(view: UIView) {
    let generator = UIImpactFeedbackGenerator(style: .medium, view: view)
    self.init(play: { generator.impactOccurred() }, isEnabled: { KeyPressHaptics.isEnabled })
  }

  /// - Parameters:
  ///   - play: the tap itself; a test counts calls.
  ///   - isEnabled: asked at the moment of the tap, so there is no second copy of the answer.
  public init(play: @escaping () -> Void, isEnabled: @escaping () -> Bool) {
    self.play = play
    self.isEnabled = isEnabled
  }

  /// Feeds the status the keyboard is about to draw. The first status after `reset()` is only
  /// remembered: a keyboard that appears over a dictation already being written has not seen it
  /// start, and a tap on appearing would mark nothing.
  public func follow(_ status: DictationStatus) {
    defer { last = status }
    guard let last, status.beganRecording(since: last), isEnabled() else { return }
    play()
  }

  /// The keyboard (re)appeared; whatever it sees next is a fresh look rather than a change.
  public func reset() { last = nil }
}
