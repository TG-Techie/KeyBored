// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   tools/tap.swift, which this is with a path: the same posted mouse events, for a swipe.

// Drags the mouse through points on the Mac's screen, so that a script can swipe a word on a
// simulator's keyboard.
//
//     swiftc -O -o drag tools/drag.swift
//     ./drag 700 900 760 900 740 940

import CoreGraphics
import Foundation

let numbers = CommandLine.arguments.dropFirst().compactMap(Double.init)
guard numbers.count >= 4, numbers.count.isMultiple(of: 2) else {
  FileHandle.standardError.write(Data("usage: drag <x> <y> <x> <y> [<x> <y> ...]\n".utf8))
  exit(2)
}
let points = stride(from: 0, to: numbers.count, by: 2).map {
  CGPoint(x: numbers[$0], y: numbers[$0 + 1])
}
let source = CGEventSource(stateID: .hidSystemState)

func post(_ type: CGEventType, _ point: CGPoint) {
  CGEvent(
    mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: .left,
  )?.post(tap: .cghidEventTap)
}

post(.mouseMoved, points[0])
usleep(30_000)
post(.leftMouseDown, points[0])
usleep(30_000)
for (from, to) in zip(points, points.dropFirst()) {
  for step in 1...12 {
    let t = Double(step) / 12
    post(
      .leftMouseDragged,
      CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t))
    usleep(12_000)
  }
}
post(.leftMouseUp, points.last!)
