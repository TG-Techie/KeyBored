// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md Appendix A.107 — what the system's glyph cache cost, and what this costs.

import CoreText
import UIKit

/// Draws emoji without keeping them.
///
/// CoreGraphics keeps every glyph it has rasterized, up to 112 KB for each emoji, for as long
/// as its font lives, and the system's emoji font lives as long as the process: scrolling through the
/// panel in labels took the extension from 51 to 275 MB on the simulator, and a keyboard is killed for
/// using too much. So the emoji font is opened again from its own file and dropped every so many
/// pictures, and what it rasterized goes with it. The 3,944 pictures drawn both ways are the same
/// bytes.
@MainActor
final class EmojiArtist {
  static let shared = EmojiArtist()

  /// Enough to fill the panel without opening the font again.
  static let picturesPerFont = 64

  /// The strike drawn from when the font's file cannot be opened, which keeps every picture at 19 KB
  /// each rather than 112. Softer, and within what a keyboard may use.
  private static let smallStrike: CGFloat = 64

  private let open: (CGFloat) -> CTFont?
  private var font: CTFont?
  private var drawn = 0

  init(open: @escaping (CGFloat) -> CTFont? = EmojiArtist.openFontFile) {
    self.open = open
  }

  nonisolated static func openFontFile(size: CGFloat) -> CTFont? {
    let system = CTFontCreateWithName("AppleColorEmoji" as CFString, size, nil)
    guard let url = CTFontCopyAttribute(system, kCTFontURLAttribute) as? URL,
      let file = CGDataProvider(url: url as CFURL), let face = CGFont(file)
    else { return nil }
    return CTFontCreateWithGraphicsFont(face, size, nil, nil)
  }

  /// One emoji in the middle of a picture of `size` points.
  func picture(of text: String, pointSize: CGFloat, size: CGSize, scale: CGFloat) -> CGImage? {
    let wanted = pointSize * scale
    let (font, pixelSize) = fontForNext(wanted)
    let enlargement = wanted / pixelSize
    guard
      let context = CGContext(
        data: nil, width: Int((size.width * scale).rounded()),
        height: Int((size.height * scale).rounded()), bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
          | CGBitmapInfo.byteOrder32Little.rawValue)
    else { return nil }
    let line = CTLineCreateWithAttributedString(
      NSAttributedString(
        string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]))
    let box = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
    let bounds = box.isEmpty ? CTLineGetBoundsWithOptions(line, []) : box
    context.scaleBy(x: enlargement, y: enlargement)
    context.textPosition = CGPoint(
      x: CGFloat(context.width) / enlargement / 2 - bounds.midX,
      y: CGFloat(context.height) / enlargement / 2 - bounds.midY)
    CTLineDraw(line, context)
    return context.makeImage()
  }

  private func fontForNext(_ wanted: CGFloat) -> (CTFont, CGFloat) {
    if drawn >= Self.picturesPerFont {
      font = nil
      drawn = 0
    }
    drawn += 1
    if let font, CTFontGetSize(font) == wanted { return (font, wanted) }
    if let opened = open(wanted) {
      font = opened
      return (opened, wanted)
    }
    let size = min(wanted, Self.smallStrike)
    return (CTFontCreateWithName("AppleColorEmoji" as CFString, size, nil), size)
  }
}

/// One emoji on screen. It holds its picture and nothing else does.
final class EmojiPicture: UIView {
  private var shown: (text: String, pointSize: CGFloat, size: CGSize, scale: CGFloat)?
  private var text = ""
  private var pointSize: CGFloat = 0

  override init(frame: CGRect) {
    super.init(frame: frame)
    isUserInteractionEnabled = false
    layer.contentsGravity = .center
  }

  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func show(_ text: String, pointSize: CGFloat) {
    self.text = text
    self.pointSize = pointSize
    setNeedsLayout()
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    let scale = traitCollection.displayScale
    guard scale > 0, bounds.width > 0, bounds.height > 0, !text.isEmpty else { return }
    let wanted = (text: text, pointSize: pointSize, size: bounds.size, scale: scale)
    if let shown, shown == wanted { return }
    shown = wanted
    layer.contentsScale = scale
    layer.contents = EmojiArtist.shared.picture(
      of: text, pointSize: pointSize, size: bounds.size, scale: scale)
  }
}
