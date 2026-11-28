// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md A.72 — the measurement this was written for, and the trap the `card` and
//   `outline` commands exist to make visible.
//
// Reads pixels out of a screenshot so a card's edges can be found rather than eyeballed.
//
//     probe <png> at   <x> <y>
//     probe <png> row  <y> <x0> <x1>     run-length of colours along a row
//     probe <png> col  <x> <y0> <y1>     run-length of colours down a column
//     probe <png> box  <x0> <y0> <x1> <y1> <r> <g> <b> [tol]   bbox of pixels matching
//     probe <png> card <x> <y>           the rect around a seed point, and its corner profile
//     probe <png> outline <x> <y0> <y1>  that rect's left and right edge, row by row
//
// All coordinates are image pixels.
//
// `card` and `outline` stop where the pixel becomes the plate colour, which they sample at the
// far left of the seed's own row. That is exactly right for a shape sitting on the keyboard
// plate and exactly wrong where the shape touches another one of its own colour: an alternates
// card overlaps the key caps of the row above it and is the same white, so a `card` reading of
// one is the union of the card and however many caps it touches. `outline` is the check —
// a shape that measures wider near its middle than at its top is two shapes. SPEC.md A.72.
import CoreGraphics
import Foundation
import ImageIO

let a = CommandLine.arguments
guard a.count >= 3,
  let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: a[1]) as CFURL, nil),
  let img = CGImageSourceCreateImageAtIndex(src, 0, nil)
else { FileHandle.standardError.write(Data("cannot read\n".utf8)); exit(1) }

let W = img.width, H = img.height
var buf = [UInt8](repeating: 0, count: W * H * 4)
guard let ctx = CGContext(
  data: &buf, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4,
  space: CGColorSpaceCreateDeviceRGB(),
  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
else { exit(1) }
ctx.draw(img, in: CGRect(x: 0, y: 0, width: W, height: H))

@inline(__always) func rgb(_ x: Int, _ y: Int) -> (Int, Int, Int) {
  let i = (y * W + x) * 4
  return (Int(buf[i]), Int(buf[i + 1]), Int(buf[i + 2]))
}
func hex(_ c: (Int, Int, Int)) -> String {
  String(format: "#%02X%02X%02X", c.0, c.1, c.2)
}

let cmd = a[2]
switch cmd {
case "size":
  print("\(W) \(H)")
case "at":
  let x = Int(a[3])!, y = Int(a[4])!
  print("\(x) \(y) \(hex(rgb(x, y)))")
case "row", "col":
  let fixed = Int(a[3])!, s = Int(a[4])!, e = Int(a[5])!
  var last: (Int, Int, Int)? = nil
  var start = s
  for i in s...e {
    let c = cmd == "row" ? rgb(i, fixed) : rgb(fixed, i)
    if let l = last, l == c { continue }
    if let l = last { print("\(start)..\(i - 1) \(i - start) \(hex(l))") }
    last = c
    start = i
  }
  if let l = last { print("\(start)..\(e) \(e - start + 1) \(hex(l))") }
case "box":
  let x0 = Int(a[3])!, y0 = Int(a[4])!, x1 = Int(a[5])!, y1 = Int(a[6])!
  let r = Int(a[7])!, g = Int(a[8])!, b = Int(a[9])!
  let tol = a.count > 10 ? Int(a[10])! : 0
  var minX = W, minY = H, maxX = -1, maxY = -1, n = 0
  for y in y0...y1 {
    for x in x0...x1 {
      let c = rgb(x, y)
      if abs(c.0 - r) <= tol && abs(c.1 - g) <= tol && abs(c.2 - b) <= tol {
        minX = min(minX, x); maxX = max(maxX, x)
        minY = min(minY, y); maxY = max(maxY, y); n += 1
      }
    }
  }
  if maxX < 0 { print("none") } else {
    print("x \(minX)..\(maxX) w \(maxX - minX + 1)  y \(minY)..\(maxY) h \(maxY - minY + 1)  n \(n)")
  }
case "card":
  // Walks out from a seed point inside the card, stopping where the pixel becomes the
  // keyboard plate the card is sitting on. The plate is sampled from the seed's own row far
  // to the left, where no card ever reaches.
  let sx = Int(a[3])!, sy = Int(a[4])!
  let plate = rgb(2, sy)
  func isPlate(_ c: (Int, Int, Int)) -> Bool {
    abs(c.0 - plate.0) <= 3 && abs(c.1 - plate.1) <= 3 && abs(c.2 - plate.2) <= 3
  }
  var l = sx; while l > 0 && !isPlate(rgb(l - 1, sy)) { l -= 1 }
  var r = sx; while r < W - 1 && !isPlate(rgb(r + 1, sy)) { r += 1 }
  let mid = (l + r) / 2
  var t = sy; while t > 0 && !isPlate(rgb(mid, t - 1)) { t -= 1 }
  var b = sy; while b < H - 1 && !isPlate(rgb(mid, b + 1)) { b += 1 }
  print("card x \(l)..\(r) w \(r - l + 1)  y \(t)..\(b) h \(b - t + 1)  plate \(hex(plate))")
  // The corner: for each row from the top, the first non-plate pixel from the left edge.
  var prof = [Int]()
  for y in t...min(t + 24, b) {
    var x = l + 30
    while x > 0 && !isPlate(rgb(x - 1, y)) { x -= 1 }
    prof.append(x - l)
  }
  print("left-edge inset by row from top: " + prof.map(String.init).joined(separator: " "))
case "outline":
  // The left and right edge of a card, row by row, so a two-tier shape is measured rather
  // than guessed at. Plate colour is sampled at the far left of the seed row.
  let sx = Int(a[3])!, y0 = Int(a[4])!, y1 = Int(a[5])!
  let plate = rgb(2, (y0 + y1) / 2)
  func isPlate2(_ c: (Int, Int, Int)) -> Bool {
    abs(c.0 - plate.0) <= 3 && abs(c.1 - plate.1) <= 3 && abs(c.2 - plate.2) <= 3
  }
  for y in y0...y1 {
    if isPlate2(rgb(sx, y)) { print("\(y) -"); continue }
    var l = sx; while l > 0 && !isPlate2(rgb(l - 1, y)) { l -= 1 }
    var r = sx; while r < W - 1 && !isPlate2(rgb(r + 1, y)) { r += 1 }
    print("\(y) \(l) \(r) \(r - l + 1)")
  }
default:
  FileHandle.standardError.write(Data("unknown \(cmd)\n".utf8)); exit(2)
}
