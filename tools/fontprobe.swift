// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md A.54 — the measurement these three were written for, and the one that cites them
//   by name so that its numbers can be reproduced rather than believed.

// Renders one glyph in a set of candidate system-font configurations and measures the ink,
// so a variant can be named by matching numbers rather than by reasoning about optical sizes.
//
// Offline, so it is a way to rank candidates and not a way to claim a match: SPEC.md A.32
// records an offline probe that reproduced this keyboard's own letters exactly and still
// landed a pixel off stock in the simulator.
import AppKit
import CoreGraphics
import Foundation

let scale = 3.0
func measure(_ s: String, _ font: NSFont) -> (w: Int, h: Int, ink: Int) {
  let side = 200
  guard let ctx = CGContext(
    data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
    space: CGColorSpaceCreateDeviceRGB(),
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
  else { fatalError() }
  ctx.setFillColor(.white); ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
  ctx.scaleBy(x: scale, y: scale)
  let g = NSGraphicsContext(cgContext: ctx, flipped: false)
  NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = g
  (s as NSString).draw(
    at: NSPoint(x: 10, y: 10),
    withAttributes: [.font: font, .foregroundColor: NSColor.black])
  NSGraphicsContext.restoreGraphicsState()
  guard let img = ctx.makeImage(), let data = ctx.data else { fatalError() }
  _ = img
  let buf = data.bindMemory(to: UInt8.self, capacity: side * side * 4)
  var minX = Int.max, maxX = Int.min, minY = Int.max, maxY = Int.min, count = 0
  for y in 0..<side {
    for x in 0..<side {
      let i = (y * ctx.bytesPerRow) + x * 4
      let l = (0.2126 * Double(buf[i]) + 0.7152 * Double(buf[i+1]) + 0.0722 * Double(buf[i+2])) / 255
      if l < 0.5 {
        count += 1
        minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
      }
    }
  }
  if count == 0 { return (0, 0, 0) }
  return (maxX - minX + 1, maxY - minY + 1, count)
}

let glyphs = CommandLine.arguments.count > 1 ? Array(CommandLine.arguments[1...]) : ["I", "O", "E"]
let sizes: [Double] = [21.75, 25]
let weights: [(String, NSFont.Weight)] = [
  ("regular", .regular), ("medium", .medium), ("semibold", .semibold), ("light", .light),
]
for g in glyphs {
  for size in sizes {
    for (name, w) in weights {
      let f = NSFont.systemFont(ofSize: size, weight: w)
      let m = measure(g, f)
      print(String(format: "%@  %.2fpt %-9s %@ -> %dx%d ink %d",
        g, size, (name as NSString).utf8String!, f.fontName, m.w, m.h, m.ink))
    }
  }
}
