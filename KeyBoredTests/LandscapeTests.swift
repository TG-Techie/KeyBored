// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md Appendix A.95 for every number here: stock's landscape keyboard on the
//   iPhone 17 Pro Max simulator (956pt, iOS 26.5) and on a 430pt phone (iOS 27),
//   measured 2026-09-29.

import CoreGraphics
import Testing
import UIKit

@testable import KeyBored

/// The width iOS hands the extension on the 956pt simulator: the screen less 117pt a side.
private let simulatorWidth: CGFloat = 956 - 2 * StockMetrics.Landscape.systemSideColumnWidth

private func landscape(
  _ bottomRow: BottomRow = .standard,
  release: StockRelease = .iOS26,
) -> KeyboardGeometry {
  KeyboardGeometry(
    width: simulatorWidth, plane: .letters, bottomRow: bottomRow,
    posture: .landscape, release: release)
}

private func row(_ index: Int, of geometry: KeyboardGeometry) -> [Key] {
  geometry.keys.filter { $0.id.row == index }.sorted { $0.frame.minX < $1.frame.minX }
}

/// **The phone on its side was drawing its portrait keyboard**, rows 45px a cap too tall,
/// which covered the field being typed in. The rows are asserted in stock's own pixels, measured with stock and this
/// keyboard in the same Messages field: a 150px bar, then 82px caps on a 105.67px pitch.
@Test func landscapeRowsLandOnStocks() {
  let geometry = landscape()
  let stockRowTops: [CGFloat] = [150, 150 + 317.0 / 3, 150 + 634.0 / 3, 150 + 317]
  for (index, top) in stockRowTops.enumerated() {
    for key in row(index, of: geometry) {
      #expect(abs(key.frame.minY * 3 - top) < 0.5, "row \(index) starts at \(key.frame.minY * 3)px")
      #expect(abs(key.frame.height * 3 - 82) < 0.5)
    }
  }
}

/// iOS 27 draws its landscape rows taller than 26.5 does and leaves less under them: 96px
/// caps on a 120px pitch, read off the 430pt phone. The bar is the same 150px on both.
@Test func iOS27sLandscapeRowsAreTallerThan26s() {
  let geometry = landscape(release: .iOS27)
  #expect(abs(geometry.metrics.barHeight * 3 - 150) < 0.01)
  #expect(abs(geometry.metrics.rowHeight * 3 - 96) < 0.01)
  #expect(abs(geometry.metrics.rowPitch * 3 - 120) < 0.01)
}

/// Stock's landscape caps sit 12px in from each edge with 18px between them, so a 722pt
/// view gets 198px letters — measured 196-198 on its `z` row. Portrait's margins are a
/// fraction of the width and would have given something else entirely.
@Test func landscapeColumnsAreStocks() {
  let geometry = landscape()
  let top = row(0, of: geometry)
  #expect(top.count == 10)
  #expect(abs(top.first!.frame.minX * 3 - 12) < 0.5)
  #expect(abs(top.last!.frame.maxX * 3 - (simulatorWidth * 3 - 12)) < 0.5)
  #expect(abs(geometry.metrics.keyWidth * 3 - 198) < 0.5)
}

/// **Landscape's bottom row sits on the letter columns**: `123` spans q and w, return
/// spans o and p, and the space bar takes everything between. Stock measured 412, 1276
/// and 412px at the row's middle, where the rounded corners take a pixel or two.
@Test func landscapesBottomRowIsOnTheLetterColumns() {
  let bottom = row(3, of: landscape())
  #expect(bottom.map(\.role) == [.plane(.numbers), .space, .newline])
  #expect(abs(bottom[0].frame.width * 3 - 414) < 0.5)
  #expect(abs(bottom[1].frame.width * 3 - 1278) < 0.5)
  #expect(abs(bottom[2].frame.width * 3 - 414) < 0.5)
}

/// A field's own bottom row keeps to the columns too. Stock on the 956pt simulator, read at
/// the row's top where each rounded corner takes 10px: an email field's `@` and `.` are a
/// letter each (178 there, 198 whole); a URL field's `.`, `/` and `.com` are two letters
/// each (394 there, 414 whole); an address field's `.` and return are 155 and 284, which
/// are the one row not on whole columns.
@Test func aFieldsBottomRowKeepsToTheColumnsInLandscape() {
  let email = row(3, of: landscape(.emailAddress))
  #expect(email.map(\.role) == [.plane(.numbers), .space, .literal("@"), .literal("."), .newline])
  #expect(abs(email[2].frame.width * 3 - 198) < 0.5)
  #expect(abs(email[3].frame.width * 3 - 198) < 0.5)
  #expect(abs(email[4].frame.width * 3 - 414) < 0.5)

  let url = row(3, of: landscape(.url))
  #expect(url.map(\.role) == [
    .plane(.numbers), .literal("."), .literal("/"), .literal(".com"), .newline,
  ])
  for key in url { #expect(abs(key.frame.width * 3 - 414) < 0.5) }

  let address = row(3, of: landscape(.webSearch))
  #expect(address.map(\.role) == [.plane(.numbers), .space, .literal("."), .newline])
  #expect(abs(address[2].frame.width * 3 - 155) < 1)
  #expect(abs(address[3].frame.width * 3 - 284) < 1)
  #expect(abs(address[3].frame.maxX * 3 - (simulatorWidth * 3 - 12)) < 0.5)
}

/// Landscape asks iOS for its whole height: there is no strip under it that the system
/// keeps back the way portrait's is, so nothing is given up.
@Test func landscapeDeclaresItsWholeHeight() {
  let metrics = landscape().metrics
  #expect(metrics.declaredHeight == metrics.totalHeight)
}

/// Adding a posture must not move a single portrait key: the portrait keyboard is the one
/// every earlier measurement in SPEC.md was taken against.
@Test func portraitIsWhatItWasBeforeThereWasALandscape() {
  for width in [390.0, 402.0, 430.0, 440.0] as [CGFloat] {
    let geometry = KeyboardGeometry(width: width, plane: .letters)
    #expect(geometry.metrics.posture == .portrait)
    #expect(abs(geometry.height - StockMetrics.totalHeight(forWidth: width)) < 0.001)
    #expect(
      abs(geometry.metrics.declaredHeight - StockMetrics.declaredHeight(forWidth: width))
        < 0.001)
  }
}

/// A phone on its side reports a compact vertical size class and an iPad never does, so
/// an iPad keeps its portrait keyboard in either orientation.
@Test func thePostureComesFromTheVerticalSizeClass() {
  #expect(Posture(UITraitCollection(verticalSizeClass: .compact)) == .landscape)
  #expect(Posture(UITraitCollection(verticalSizeClass: .regular)) == .portrait)
}
