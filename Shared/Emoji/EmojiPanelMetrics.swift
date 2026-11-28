// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.

// References:
//   SPEC.md Appendix A.107 — stock's emoji keyboard, measured.

import CoreGraphics

/// Where everything on the emoji panel goes.
///
/// The portrait numbers are stock's, read off iOS 26.5 at 440 points wide on 2026-11-25. At another
/// width the columns keep their share of it and the rows share what the keyboard's height leaves,
/// which was not measured. Nothing about stock's landscape panel was.
public struct EmojiPanelMetrics: Equatable, Sendable {
  public let heightOverTheKeys: CGFloat
  public let height: CGFloat
  public let searchFrame: CGRect
  public let titleCenterY: CGFloat
  public let rows: Int
  public let rowPitch: CGFloat
  public let firstRowCenterY: CGFloat
  public let columnPitch: CGFloat
  /// From the left edge to the first column's center.
  public let leadingInset: CGFloat
  /// Between the last column of one section and the first of the next, past a column's pitch.
  public let sectionGap: CGFloat
  public let pointSize: CGFloat
  public let tabRowCenterY: CGFloat
  public let tabPitch: CGFloat
  public let firstTabCenterX: CGFloat
  public let tabDiameter: CGFloat
  public let abcCenterX: CGFloat
  public let deleteCenterX: CGFloat

  public init(_ keys: KeyboardMetrics) {
    let bottomRowCenter = keys.barHeight + 3 * keys.rowPitch + keys.rowHeight / 2
    let width = keys.width
    let scale = width / 440
    switch keys.posture {
    case .portrait:
      heightOverTheKeys = 52
      // Stock's pill is 40 points tall from 9 below the top of iOS's backdrop. The band iOS keeps
      // above an extension's view is more than that 9, so the pill starts where the view does, and
      // everything under it is where stock's is.
      let band = StockMetrics.systemBandAboveInputView
      searchFrame = CGRect(x: 9, y: 0, width: width - 18, height: 37)
      titleCenterY = 65.3 - band
      firstRowCenterY = 94.6 - band
      tabRowCenterY = heightOverTheKeys + bottomRowCenter + 4.8
      rows = 5
      rowPitch = (tabRowCenterY - 44.7 - firstRowCenterY) / 4
    case .landscape:
      heightOverTheKeys = 0
      searchFrame = CGRect(x: 9, y: 7, width: width - 18, height: keys.barHeight - 14)
      titleCenterY = keys.barHeight + 7
      tabRowCenterY = bottomRowCenter
      let top = keys.barHeight + 15
      let room = tabRowCenterY - 18 - top
      rows = max(1, Int(room / 38))
      rowPitch = room / CGFloat(rows)
      firstRowCenterY = top + rowPitch / 2
    }
    height = keys.totalHeight + heightOverTheKeys
    columnPitch = keys.posture == .portrait ? 41.9 * scale : 41.9
    leadingInset = keys.posture == .portrait ? 28 * scale : 28
    sectionGap = 21.4
    pointSize = min(columnPitch, rowPitch) * 0.785
    tabPitch = keys.posture == .portrait ? 35.4 * scale : 48
    firstTabCenterX = keys.posture == .portrait ? 78.2 * scale : 100
    tabDiameter = min(30, tabPitch - 4)
    abcCenterX = 30.8 * scale
    deleteCenterX = width - 28.7 * scale
  }
}
