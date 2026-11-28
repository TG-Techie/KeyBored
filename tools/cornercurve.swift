// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md A.56 — the measurement this was written for, and the numbers it produced.
//
// Renders a rounded rectangle through CALayer, which is the only public route to Apple's
// own continuous corner curvature: a superellipse exponent describes the measured profile
// but is not a thing a reimplementation can set, and `cornerCurve` is.
//
//     cornercurve <out.png> <radius> circular|continuous
import AppKit
import Foundation
import QuartzCore

let a = CommandLine.arguments
guard a.count >= 4, let r = Double(a[2]) else { exit(2) }
let w = 400, h = 200
let layer = CALayer()
layer.contentsScale = 1
layer.bounds = CGRect(x: 0, y: 0, width: 300, height: 100)
layer.position = CGPoint(x: 200, y: 100)
layer.backgroundColor = CGColor(red: 1, green: 1, blue: 1, alpha: 1)
layer.cornerRadius = r
layer.cornerCurve = a[3] == "circular" ? .circular : .continuous
layer.masksToBounds = true
guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
  bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { exit(1) }
ctx.setFillColor(CGColor(red: 0xE2 / 255.0, green: 0xE4 / 255.0, blue: 0xE8 / 255.0, alpha: 1))
ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
ctx.translateBy(x: 50, y: 50)
CATransaction.begin(); CATransaction.setDisableActions(true)
layer.layoutIfNeeded(); layer.display()
layer.render(in: ctx)
CATransaction.commit()
guard let img = ctx.makeImage() else { exit(1) }
try! NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])!
  .write(to: URL(fileURLWithPath: a[1]))
