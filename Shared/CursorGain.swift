// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md Appendix A.40 — what stock does, what this cannot do, and why every number
//   here except the slow end is a judgment rather than a measurement.

import CoreGraphics
import Foundation

/// How far the finger travels for one character, as a curve from slow to fast.
///
/// **This is the whole of the trackpad's feel, and four of its five numbers are guesses.**
/// A.40 has the account: stock puts the caret at the text position under the finger, and
/// `UITextDocumentProxy.adjustTextPosition(byCharacterOffset:)` counts characters and is
/// told nothing about where any of them are on screen, so there is no position to aim at
/// and no rate to copy. What is left is a feel, and a feel is settled by the person holding
/// the phone.
///
/// It is a value rather than a set of constants because it is now settable: the container
/// app writes one into the shared container and the keyboard reads it back, so that the end
/// nobody here can measure is found by somebody who can. `SharedSettings` is that container
/// and this type knows nothing about it.
///
/// **Every illegal arrangement is unrepresentable rather than merely undocumented.** A
/// curve that gains as the finger slows, or whose two speeds are the same, would divide by
/// zero or invert the feel; `init` orders and clamps instead of trusting its caller, so
/// there is no such thing as a `CursorGain` that misbehaves and no second place that has to
/// check.
public struct CursorGain: Equatable, Sendable {
  /// What shipped through 0.0.21, and what the app offers as the way back.
  ///
  /// The 9 is the one measured number: it is the digit advance of the field A.40 was
  /// measured in, so a slow drag moves the caret through the text at roughly the speed the
  /// finger moves across the glass. That is what stock does at every speed and it is the
  /// half of stock's behaviour this can have.
  public static let standard = CursorGain(
    slowPointsPerCharacter: 9,
    fastPointsPerCharacter: 2,
    slowSpeed: 100,
    fastSpeed: 900,
    speedSmoothing: 0.3,
  )

  /// The bounds the app's sliders offer, kept here so the range a person can choose and the
  /// range this type will accept are one fact rather than two that can drift apart.
  public static let pointsPerCharacterRange: ClosedRange<CGFloat> = 1...20
  public static let speedRange: ClosedRange<CGFloat> = 20...2000
  public static let smoothingRange: ClosedRange<CGFloat> = 0.05...1

  /// How far the finger travels for one character at or below `slowSpeed`.
  public let slowPointsPerCharacter: CGFloat

  /// How far it travels for one character at or above `fastSpeed`. Never more than the slow
  /// figure: a curve that gained as the finger slowed would be the opposite of the ask.
  public let fastPointsPerCharacter: CGFloat

  /// The speeds those two apply at, in points per second, with a straight line between them.
  /// `fastSpeed` is always the greater of the two by at least a point per second, so the
  /// interpolation below cannot divide by zero.
  public let slowSpeed: CGFloat
  public let fastSpeed: CGFloat

  /// How much of each new speed sample is believed, against the running one.
  ///
  /// Touch events arrive at 60 to 120 a second and the distance between two of them is a
  /// few points, so a speed computed from one pair alone swings wildly, and the gain
  /// swinging with it is felt as the caret stuttering. 1 believes each sample completely,
  /// which is the no-smoothing case rather than an illegal one.
  public let speedSmoothing: CGFloat

  public init(
    slowPointsPerCharacter: CGFloat,
    fastPointsPerCharacter: CGFloat,
    slowSpeed: CGFloat,
    fastSpeed: CGFloat,
    speedSmoothing: CGFloat,
  ) {
    let slowStep = slowPointsPerCharacter.clamped(to: Self.pointsPerCharacterRange)
    // The fast end is capped at the slow one rather than swapped with it. Swapping would
    // silently turn a mis-set pair into a working curve of the other shape, which is a
    // state nobody asked for arriving without a word.
    self.slowPointsPerCharacter = slowStep
    self.fastPointsPerCharacter = min(
      fastPointsPerCharacter.clamped(to: Self.pointsPerCharacterRange), slowStep)

    let slow = slowSpeed.clamped(to: Self.speedRange)
    self.slowSpeed = slow
    self.fastSpeed = max(fastSpeed.clamped(to: Self.speedRange), slow + 1)

    self.speedSmoothing = speedSmoothing.clamped(to: Self.smoothingRange)
  }

  /// One number changed, every invariant re-checked.
  ///
  /// **This is the only way to change a `CursorGain`, and that is deliberate.** The stored
  /// properties are `let`, so a caller cannot set the fast end above the slow one and leave
  /// a value that reads back as a curve while behaving as its opposite; every edit goes
  /// through `init` and comes out ordered and in range. A slider bound straight to a
  /// property would have been the shorter code and would have given away the guarantee.
  public func with(
    slowPointsPerCharacter: CGFloat? = nil,
    fastPointsPerCharacter: CGFloat? = nil,
    slowSpeed: CGFloat? = nil,
    fastSpeed: CGFloat? = nil,
    speedSmoothing: CGFloat? = nil,
  ) -> CursorGain {
    CursorGain(
      slowPointsPerCharacter: slowPointsPerCharacter ?? self.slowPointsPerCharacter,
      fastPointsPerCharacter: fastPointsPerCharacter ?? self.fastPointsPerCharacter,
      slowSpeed: slowSpeed ?? self.slowSpeed,
      fastSpeed: fastSpeed ?? self.fastSpeed,
      speedSmoothing: speedSmoothing ?? self.speedSmoothing,
    )
  }

  /// How far the finger travels for one character at a given speed.
  ///
  /// Exposed because it is the whole of the feel, and a test asserting the shape of the
  /// curve reads better than a test asserting three drags.
  public func pointsPerCharacter(atSpeed speed: CGFloat) -> CGFloat {
    guard speed > slowSpeed else { return slowPointsPerCharacter }
    guard speed < fastSpeed else { return fastPointsPerCharacter }
    let progress = (speed - slowSpeed) / (fastSpeed - slowSpeed)
    return slowPointsPerCharacter
      + (fastPointsPerCharacter - slowPointsPerCharacter) * progress
  }
}

extension Comparable {
  fileprivate func clamped(to range: ClosedRange<Self>) -> Self {
    min(max(self, range.lowerBound), range.upperBound)
  }
}
