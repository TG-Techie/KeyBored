// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md A.56 — the measurement this was written for, and the numbers it produced.
//
// Reads a rounded corner's profile by finding, for each scanline, the sub-pixel coordinate
// at which the shape's fill begins. A flood fill cannot do this: it answers in whole pixels
// and its tolerance decides where an anti-aliased edge stops, so every reading it gives is a
// function of the tolerance you chose. Interpolating the coverage instead makes the edge a
// number the image contains rather than one the tool picked.
//
//     corner <png> down|up|right|left <edgeCoord> <alongFrom> <alongTo> [probe]
//
// The direction is the way the probe walks into the shape across its straight edge. For a
// card's top edge that is `down`, and then <edgeCoord> is the y of that edge, while
// <alongFrom> and <alongTo> are the x range to sweep: start well inside the straight part,
// finish past the corner. `probe` is how far either side of the edge the fill and the
// background are sampled, and it must fit inside the image.
import CoreGraphics
import Foundation
import ImageIO

let a = CommandLine.arguments
guard a.count >= 6, let fixed = Int(a[3]), let from = Int(a[4]), let to = Int(a[5]) else {
  FileHandle.standardError.write(Data(
    "usage: corner <png> down|up|right|left <edgeCoord> <alongFrom> <alongTo> [probe]\n".utf8))
  exit(2)
}
let probe = a.count > 6 ? (Int(a[6]) ?? 40) : 40
// `step` is the direction the probe walks; `vertical` says whether it walks in y or in x,
// and the sweep then runs along the other axis.
let (vertical, step): (Bool, Int) = switch a[2] {
  case "down": (true, 1); case "up": (true, -1)
  case "right": (false, 1); case "left": (false, -1)
  default: (true, 1)
}
guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: a[1]) as CFURL, nil),
  let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { exit(1) }
let w = img.width, h = img.height
var buf = [UInt8](repeating: 0, count: w * h * 4)
guard let ctx = CGContext(data: &buf, width: w, height: h, bitsPerComponent: 8,
  bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { exit(1) }
ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
func lum(_ x: Int, _ y: Int) -> Double {
  guard x >= 0, x < w, y >= 0, y < h else { return .nan }
  let i = (y * w + x) * 4
  return 0.299 * Double(buf[i]) + 0.587 * Double(buf[i + 1]) + 0.114 * Double(buf[i + 2])
}
// One sample on the probe's axis, `d` steps from the edge, at sweep position `s`.
func at(_ s: Int, _ d: Int) -> Double {
  vertical ? lum(s, fixed + step * d) : lum(fixed + step * d, s)
}
print("along    edge       inset from the straight edge")
var first: Double? = nil
let dir = to >= from ? 1 : -1
var s = from
while s != to + dir {
  defer { s += dir }
  // The fill and the background are both read on this scanline, so a shadow or a gradient
  // outside the shape does not have to be assumed away.
  let inside = at(s, probe), outside = at(s, -probe)
  guard inside.isFinite, outside.isFinite, abs(inside - outside) > 8 else {
    print("  \(s): flat"); continue
  }
  let mid = (inside + outside) / 2
  var edge: Double? = nil
  var d = -probe
  while d < probe {
    let here = at(s, d), next = at(s, d + 1)
    if (here - mid) * (next - mid) <= 0, here != next {
      edge = Double(d) + (mid - here) / (next - here)
      break
    }
    d += 1
  }
  guard let e = edge else { print("  \(s): no crossing"); continue }
  if first == nil { first = e }
  print(String(format: "  %5d: %+8.2f   %+7.2f", s, e, e - first!))
}
