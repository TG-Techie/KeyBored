// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md Appendix A.103.

import CoreGraphics

/// The path one finger has drawn across the letters, from where it landed to where it is now.
///
/// It lives as long as the finger is down and no longer: the view makes one when a finger leaves
/// the letter it landed on, hands it to the decoder at the lift, and drops it.
public struct Stroke: Sendable, Equatable {
  public private(set) var points: [CGPoint]

  public init(startingAt point: CGPoint) { points = [point] }

  public mutating func move(to point: CGPoint) {
    if points.last != point { points.append(point) }
  }

  /// How far the finger has to be from where it landed, in letter pitches, before a press is a
  /// stroke. Neighbouring letters are one pitch apart, so `as` still swipes; a fingertip rolling
  /// on one key does not travel this far.
  static let minimumTravel: CGFloat = 0.75
}
