// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md Appendix A.40 — what stock does, what this cannot do, and the measurement of
//   the shipped curve including the speed above which nothing here has been exercised.

import CoreGraphics
import Foundation

/// The arithmetic between a finger on the space bar and a caret in somebody's text.
///
/// It holds a `CursorGain` rather than reading one, so a drag that began under one curve
/// finishes under it: a slider moved mid-drag would otherwise change the meaning of an
/// anchor that was measured against the old numbers.
///
/// It is a value rather than code inside `KeyboardView` so that the two things that are
/// easy to get wrong — the leftover fraction of a character, and how speed changes the
/// gain — can be tested without a touch, a timer or a screen.
public struct CursorTrackpad: Equatable, Sendable {
  /// The curve this drag is being measured against, fixed when the finger armed it.
  public let gain: CursorGain

  /// Where the caret last moved from, in this view's coordinates.
  ///
  /// **It advances by the characters that were emitted, never to where the finger is.**
  /// Rounding to the finger discards the fraction of a character left over on each move,
  /// and a slow drag is a long series of those, so the caret would crawl.
  private var anchor: CGFloat

  /// The last place and time a sample arrived, which is the whole of the speed estimate's
  /// input.
  private var lastPoint: CGFloat
  private var lastTime: TimeInterval

  /// The smoothed speed, in points per second. Starts at zero, which is the truth: a
  /// finger that has just armed the trackpad has not gone anywhere yet, and the first
  /// movement it makes should be the precise one.
  private var speed: CGFloat = 0

  public init(startingAt x: CGFloat, at time: TimeInterval, gain: CursorGain) {
    self.gain = gain
    self.anchor = x
    self.lastPoint = x
    self.lastTime = time
  }

  /// Takes the finger's new position and answers how many characters the caret moves,
  /// forward for a positive number. Zero most of the time: a character is several points.
  public mutating func move(to x: CGFloat, at time: TimeInterval) -> Int {
    // A sample with no time between it and the last one says nothing about speed. Two
    // touches can carry the same timestamp, and a divide here would be by zero, so the
    // running estimate is kept rather than replaced.
    let elapsed = time - lastTime
    if elapsed > 0 {
      let sample = abs(x - lastPoint) / CGFloat(elapsed)
      speed += (sample - speed) * gain.speedSmoothing
    }
    lastPoint = x
    lastTime = time

    let step = gain.pointsPerCharacter(atSpeed: speed)
    let characters = Int(((x - anchor) / step).rounded(.towardZero))
    guard characters != 0 else { return 0 }
    anchor += CGFloat(characters) * step
    return characters
  }
}
