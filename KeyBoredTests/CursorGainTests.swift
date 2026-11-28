// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md Appendix A.40 — the curve, what was measured of it, and the range above which
//   nothing here has ever been exercised.

import CoreGraphics
import Testing

@testable import KeyBored

// MARK: - The curve cannot be set into a shape that misbehaves

/// The fast end is capped at the slow one, so the curve can flatten but never invert.
///
/// This is the invariant a slider makes reachable: before 0.0.22 the two numbers were
/// constants nobody could move, and a person dragging "fast points per character" past the
/// slow figure is asking for a curve that gains as the finger slows. Capping rather than
/// swapping, so a mis-set pair does not silently become a working curve of the other shape.
@Test func theFastEndNeverExceedsTheSlowEnd() {
  let inverted = CursorGain(
    slowPointsPerCharacter: 3,
    fastPointsPerCharacter: 15,
    slowSpeed: 100,
    fastSpeed: 900,
    speedSmoothing: 0.3,
  )
  #expect(inverted.fastPointsPerCharacter == 3)
  #expect(inverted.slowPointsPerCharacter == 3)

  // Flat is legal: the two ends equal means one gain at every speed, which is what the
  // keyboard did before the curve existed.
  #expect(inverted.pointsPerCharacter(atSpeed: 0) == inverted.pointsPerCharacter(atSpeed: 5000))
}

/// The two speeds are always a real interval, so the interpolation cannot divide by zero.
@Test func theFastSpeedIsAlwaysAboveTheSlowSpeed() {
  let same = CursorGain(
    slowPointsPerCharacter: 9,
    fastPointsPerCharacter: 2,
    slowSpeed: 500,
    fastSpeed: 500,
    speedSmoothing: 0.3,
  )
  #expect(same.fastSpeed > same.slowSpeed)
  #expect(same.pointsPerCharacter(atSpeed: 500).isFinite)

  let backwards = CursorGain(
    slowPointsPerCharacter: 9,
    fastPointsPerCharacter: 2,
    slowSpeed: 900,
    fastSpeed: 100,
    speedSmoothing: 0.3,
  )
  #expect(backwards.fastSpeed > backwards.slowSpeed)
}

/// Every number lands inside the range the app's sliders offer, however it arrived —
/// including from a shared container written by an older or a newer build.
@Test func everyNumberIsClampedToTheRangeTheSlidersOffer() {
  let wild = CursorGain(
    slowPointsPerCharacter: -100,
    fastPointsPerCharacter: 10_000,
    slowSpeed: -5,
    fastSpeed: 99_999,
    speedSmoothing: 12,
  )
  #expect(CursorGain.pointsPerCharacterRange.contains(wild.slowPointsPerCharacter))
  #expect(CursorGain.pointsPerCharacterRange.contains(wild.fastPointsPerCharacter))
  #expect(CursorGain.speedRange.contains(wild.slowSpeed))
  #expect(CursorGain.speedRange.contains(wild.fastSpeed))
  #expect(CursorGain.smoothingRange.contains(wild.speedSmoothing))
}

/// Changing one number re-checks all of them, which is what makes `with` the only door.
@Test func changingOneNumberRevalidatesTheRest() {
  // Dragging the slow end below the fast one has to pull the fast end down with it, or the
  // pair would be inverted by an edit that looked local.
  let pulled = CursorGain.standard.with(slowPointsPerCharacter: 1.5)
  #expect(pulled.fastPointsPerCharacter <= pulled.slowPointsPerCharacter)

  let unchanged = CursorGain.standard.with()
  #expect(unchanged == CursorGain.standard)
}

// MARK: - The shape of the curve

/// Below the slow speed and above the fast one the curve is flat, and between them it is a
/// straight line in points per character.
@Test func theCurveIsFlatOutsideItsTwoSpeedsAndStraightBetween() {
  let gain = CursorGain.standard
  #expect(gain.pointsPerCharacter(atSpeed: 0) == gain.slowPointsPerCharacter)
  #expect(gain.pointsPerCharacter(atSpeed: gain.slowSpeed) == gain.slowPointsPerCharacter)
  #expect(gain.pointsPerCharacter(atSpeed: gain.fastSpeed) == gain.fastPointsPerCharacter)
  #expect(gain.pointsPerCharacter(atSpeed: 100_000) == gain.fastPointsPerCharacter)

  let middle = (gain.slowSpeed + gain.fastSpeed) / 2
  let expected = (gain.slowPointsPerCharacter + gain.fastPointsPerCharacter) / 2
  #expect(abs(gain.pointsPerCharacter(atSpeed: middle) - expected) < 0.0001)
}

/// A drag under a curve the app could produce still moves the caret in whole characters and
/// still keeps the leftover fraction, which is the property the settable version could most
/// easily have lost.
@Test func aCustomCurveStillKeepsTheLeftoverFraction() {
  let gain = CursorGain.standard.with(slowPointsPerCharacter: 12, fastPointsPerCharacter: 12)
  var trackpad = CursorTrackpad(startingAt: 0, at: 0, gain: gain)

  // Three moves of four points each: no single one is a character, and together they are.
  #expect(trackpad.move(to: 4, at: 1) == 0)
  #expect(trackpad.move(to: 8, at: 2) == 0)
  #expect(trackpad.move(to: 12, at: 3) == 1)
}
