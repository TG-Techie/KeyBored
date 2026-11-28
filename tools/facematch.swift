// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md A.54 — the measurement this named the face for, and the numbers it produced.
//
// Names the face a screenshot was set in.
//
//     swiftc -O -o facematch tools/facematch.swift
//     ./facematch 8 upper "<runtime>/System/Library/Fonts/Core/SFCompact.ttf"
//
// The glyph widths and heights it fits against are stock's, measured off a simulator capture
// with tools/ink.swift and written into the two tables below. Change those and you are fitting
// against a different keyboard.
//
// It loads faces through CTFontManagerCreateFontDescriptorsFromURL rather than by name on
// purpose. CTFontCreateWithName refuses a dot-prefixed system font name, hands back Times New
// Roman, and mentions it only in a log line; every candidate then scores identically and the
// sweep looks like it ran.

// For each face in a file, finds the point size that minimises total width error across a
// whole set of glyphs measured off a stock screenshot, and prints the best few. Fitting on
// one glyph is what lets a wrong face look right; this fits on all of them at once.
import AppKit
import CoreGraphics
import CoreText
import Foundation
func ink(_ s: String, _ f: CTFont) -> (w: Int, h: Int) {
  let side = 300
  guard let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
    bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return (0,0) }
  ctx.setFillColor(.white); ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
  ctx.scaleBy(x: 3, y: 3)
  ctx.textPosition = CGPoint(x: 12, y: 20)
  CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(
    string: s, attributes: [.font: f, .foregroundColor: NSColor.black])), ctx)
  guard let d = ctx.data else { return (0,0) }
  let b = d.bindMemory(to: UInt8.self, capacity: side*side*4)
  var mnX = Int.max, mxX = Int.min, mnY = Int.max, mxY = Int.min
  for y in 0..<side { for x in 0..<side {
    let i = y*ctx.bytesPerRow + x*4
    let l = (0.2126*Double(b[i]) + 0.7152*Double(b[i+1]) + 0.0722*Double(b[i+2]))/255
    if l < 0.5 { mnX = min(mnX,x); mxX = max(mxX,x); mnY = min(mnY,y); mxY = max(mxY,y) }
  }}
  if mnX == Int.max { return (0,0) }
  return (mxX-mnX+1, mxY-mnY+1)
}
let upper: [(String,Int,Int)] = [("A",39,46),("E",28,46),("I",7,46),("L",28,46),("M",42,46),
  ("N",35,46),("O",37,48),("S",34,48),("T",34,46),("W",55,46)]
let lower: [(String,Int,Int)] = [("a",30,40),("b",32,54),("c",30,40),("e",32,40),("l",6,53),
  ("m",53,39),("n",32,39),("o",33,40),("s",30,40),("w",51,38)]
let want = CommandLine.arguments[2] == "upper" ? upper : lower
var rows = [(Int, String)]()
for path in CommandLine.arguments.dropFirst(3) {
  guard let descs = CTFontManagerCreateFontDescriptorsFromURL(
    URL(fileURLWithPath: path) as CFURL) as? [CTFontDescriptor] else { continue }
  for d in descs {
    let name = (CTFontDescriptorCopyAttribute(d, kCTFontNameAttribute) as? String) ?? "?"
    var bestErr = Int.max, bestSize = 0.0, bestExact = 0
    for step in 0...240 {
      let size = 16.0 + Double(step) * 0.05
      let f = CTFontCreateWithFontDescriptor(d, size, nil)
      var err = 0, exact = 0
      for (g, w, h) in want {
        let m = ink(g, f)
        if m.w == 0 { err += 999; continue }
        err += abs(m.w - w) + abs(m.h - h)
        if m.w == w && m.h == h { exact += 1 }
      }
      if err < bestErr { bestErr = err; bestSize = size; bestExact = exact }
    }
    rows.append((bestErr, String(format: "%-36s %.2fpt  total px error %-4d exact %d/%d",
      (name as NSString).utf8String!, bestSize, bestErr, bestExact, want.count)))
  }
}
for (_, l) in rows.sorted(by: { $0.0 < $1.0 }).prefix(Int(CommandLine.arguments[1]) ?? 6) { print(l) }
