// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md A.54 — the measurement these three were written for, and the one that cites them
//   by name so that its numbers can be reproduced rather than believed.

// Measures the ink of a glyph inside a rectangle of a screenshot.
//
//     ink <png> <x> <y> <w> <h> [luminanceCut]
//
// Coordinates and sizes are in image pixels. Prints the ink bounding box in image
// coordinates, its size, and the number of pixels below the cut inside it — the three
// numbers that separate "wrong size" from "wrong weight" from "wrong face".
import CoreGraphics
import Foundation
import ImageIO

let a = CommandLine.arguments
guard a.count >= 6,
  let x0 = Int(a[2]), let y0 = Int(a[3]), let w = Int(a[4]), let h = Int(a[5])
else {
  FileHandle.standardError.write(Data("usage: ink <png> <x> <y> <w> <h> [cut]\n".utf8))
  exit(2)
}
let cut = a.count > 6 ? (Double(a[6]) ?? 0.5) : 0.5

guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: a[1]) as CFURL, nil),
  let img = CGImageSourceCreateImageAtIndex(src, 0, nil)
else { FileHandle.standardError.write(Data("cannot read \(a[1])\n".utf8)); exit(1) }

let width = img.width, height = img.height
var buf = [UInt8](repeating: 0, count: width * height * 4)
let space = CGColorSpaceCreateDeviceRGB()
guard let ctx = CGContext(
  data: &buf, width: width, height: height, bitsPerComponent: 8,
  bytesPerRow: width * 4, space: space,
  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
else { exit(1) }
ctx.draw(img, in: CGRect(x: 0, y: 0, width: width, height: height))

// The screenshot's own background is whatever the key cap is, so the cut is on luminance
// relative to the brightest pixel in the box rather than on an absolute value: a light
// keyboard has dark ink on a light cap and a dark one has the reverse.
var lums = [Double]()
var maxL = 0.0, minL = 1.0
for y in y0..<min(y0 + h, height) {
  for x in x0..<min(x0 + w, width) {
    let i = (y * width + x) * 4
    let l = (0.2126 * Double(buf[i]) + 0.7152 * Double(buf[i + 1]) + 0.0722 * Double(buf[i + 2])) / 255
    lums.append(l); maxL = max(maxL, l); minL = min(minL, l)
  }
}
let threshold = minL + (maxL - minL) * cut

var minX = Int.max, maxX = Int.min, minY = Int.max, maxY = Int.min, count = 0
var k = 0
for y in y0..<min(y0 + h, height) {
  for x in x0..<min(x0 + w, width) {
    let l = lums[k]; k += 1
    // Ink is whichever side of the threshold is the minority; in every capture here the
    // glyph is darker than its cap, and the inverted case is left unhandled on purpose
    // rather than guessed at.
    if l < threshold {
      count += 1
      minX = min(minX, x); maxX = max(maxX, x)
      minY = min(minY, y); maxY = max(maxY, y)
    }
  }
}
if count == 0 { print("no ink"); exit(0) }
let bw = maxX - minX + 1, bh = maxY - minY + 1
let coverage = Double(count) / Double(bw * bh)
print(String(format: "box %d,%d %dx%d  ink %d  coverage %.3f  lum %.3f..%.3f cut %.3f",
  minX, minY, bw, bh, count, coverage, minL, maxL, threshold))
