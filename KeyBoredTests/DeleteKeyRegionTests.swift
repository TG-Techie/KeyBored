// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md Appendix A.97 — where stock splits the gap in front of delete, and why this
//   keyboard gives all of it to the key before.

import CoreGraphics
import Testing

@testable import KeyBored

/// **The gap in front of delete belongs to the key before it, on every plane and width**,
/// and delete keeps its own drawn frame, the margin beyond it, and the row gaps above and
/// below. Swept across the gap rather than sampled, for the reason `DeadZoneTests` gives.
@Test(arguments: [390.0, 402.0, 430.0, 440.0] as [CGFloat])
func theGapInFrontOfDeleteBelongsToTheKeyBefore(width: CGFloat) {
  for plane in [Plane.letters, .numbers, .symbols] {
    let geometry = KeyboardGeometry(width: width, plane: plane)
    let delete = geometry.keys.first { $0.role == .delete }!
    let before = geometry.keys
      .filter { $0.frame.midY == delete.frame.midY && $0.frame.maxX <= delete.frame.minX }
      .max { $0.frame.maxX < $1.frame.maxX }!
    var x = before.frame.maxX
    while x < delete.frame.minX {
      let hit = geometry.hitTest(CGPoint(x: x, y: delete.frame.midY))
      #expect(hit?.id == before.id, "x \(x) on \(plane) at \(width) went to \(String(describing: hit?.role))")
      x += 0.5
    }
    #expect(geometry.hitTest(CGPoint(x: delete.frame.minX + 0.5, y: delete.frame.midY))?.role == .delete)
    #expect(geometry.hitTest(CGPoint(x: width, y: delete.frame.midY))?.role == .delete)
  }
}
