// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md A.54 — the measurement these three were written for, and the one that cites them
//   by name so that its numbers can be reproduced rather than believed.

// Crops the same rectangle out of several screenshots and lays them side by side, scaled up,
// so two renderings of one glyph can be compared by eye rather than by a threshold.
//
//     sxs <out.png> <scale> <x> <y> <w> <h> <in1.png> <in2.png> ...
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let a = CommandLine.arguments
guard a.count >= 8, let scale = Int(a[2]), let x = Int(a[3]), let y = Int(a[4]),
  let w = Int(a[5]), let h = Int(a[6])
else { FileHandle.standardError.write(Data("usage: sxs out scale x y w h in...\n".utf8)); exit(2) }
let inputs = Array(a[7...])

var crops = [CGImage]()
for path in inputs {
  guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
    let img = CGImageSourceCreateImageAtIndex(src, 0, nil),
    let c = img.cropping(to: CGRect(x: x, y: y, width: w, height: h))
  else { FileHandle.standardError.write(Data("cannot crop \(path)\n".utf8)); exit(1) }
  crops.append(c)
}

let gap = 8
let outW = (w * scale) * crops.count + gap * (crops.count - 1)
let outH = h * scale
guard let ctx = CGContext(
  data: nil, width: outW, height: outH, bitsPerComponent: 8, bytesPerRow: 0,
  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
else { exit(1) }
ctx.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
ctx.fill(CGRect(x: 0, y: 0, width: outW, height: outH))
// Nearest neighbour, so a stroke that is three pixels wide reads as three pixels wide.
ctx.interpolationQuality = .none
for (i, c) in crops.enumerated() {
  ctx.draw(c, in: CGRect(x: i * (w * scale + gap), y: 0, width: w * scale, height: h * scale))
}
guard let out = ctx.makeImage(),
  let dest = CGImageDestinationCreateWithURL(
    URL(fileURLWithPath: a[1]) as CFURL, UTType.png.identifier as CFString, 1, nil)
else { exit(1) }
CGImageDestinationAddImage(dest, out, nil)
CGImageDestinationFinalize(dest)
