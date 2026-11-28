// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md Appendix A.19 for where the preview's proportions came from, and for why the
//   top row's preview cannot have the size stock gives it.

import Testing
import UIKit

@testable import KeyBored

/// **A preview belongs to a key, and it ends on that key.**
///
/// This is the invariant 0.0.7 broke. The top row has nowhere near stock's 207px of room
/// above it — a keyboard extension's own surface starts 104px above the first row — and
/// the frame was being pushed down bodily until it fitted, which kept the shape's
/// proportions and moved its foot a third of a cap below the letter it was announcing,
/// into the row beneath. Nothing failed; it just looked wrong, which is the kind of defect
/// a screenshot catches once and a test catches every time.
@MainActor
@Test(arguments: [390.0, 402.0, 430.0, 440.0] as [CGFloat])
func aPreviewEndsOnTheKeyItBelongsTo(width: CGFloat) {
  let view = KeyboardView(frame: CGRect(x: 0, y: 0, width: width, height: 300))
  let geometry = KeyboardGeometry(width: width, plane: .letters, inputModeKey: .globe)
  view.configure(geometry: geometry, shift: .off)

  for key in geometry.keys where key.letter != nil {
    let frame = view.previewFrame(above: key)
    #expect(
      abs(frame.maxY - key.frame.maxY) < 0.01,
      "the preview over \(key.id) ends at \(frame.maxY) and its cap ends at \(key.frame.maxY)")
    #expect(
      frame.minY >= 0,
      "the preview over \(key.id) starts at \(frame.minY), above the keyboard's own top edge")
    #expect(
      frame.width > key.frame.width,
      "the preview over \(key.id) is no wider than its cap")

    // **Centred on its key, unless being centred would put it outside the keyboard.**
    // The bulb is two thirds wider than a cap, so over the outermost column a centred one
    // reaches past the keys' own margin and the input view slices it flat — the same
    // defect as the top row's, lying down. Stock leans its bulb inward instead, and so
    // does this: the frame stays inside the margins and the taper, which is drawn to the
    // key rather than to the frame, follows the key. SPEC.md A.23.
    let margin = width * StockMetrics.sideMarginFraction
    #expect(
      frame.minX >= margin - 0.01 && frame.maxX <= width - margin + 0.01,
      "the preview over \(key.id) spans \(frame.minX)...\(frame.maxX), outside the margins \(margin) and \(width - margin)")
    let centred = abs(frame.midX - key.frame.midX) < 0.01
    let onTheLeftMargin = abs(frame.minX - margin) < 0.01
    let onTheRightMargin = abs(frame.maxX - (width - margin)) < 0.01
    #expect(
      centred || onTheLeftMargin || onTheRightMargin,
      "the preview over \(key.id) is neither centred on its cap nor resting on a margin")
  }
}

/// **Exactly two letters lean, and they are `q` and `p`.**
///
/// Asserted separately from the invariant above because "centred, or resting on a margin"
/// is also satisfied by a keyboard that shoved every preview onto a margin, and the whole
/// point of a clamp is that it touches as little as it can. Only the top row reaches the
/// keyboard's own margins: `a` and `z` start half a key and a key and a half in from the
/// edge respectively, so their bulbs fit centred and are left alone.
///
/// Measured on an iPhone 17 Pro simulator at 402pt, 2026-09-06 — the clamp moves `q` and
/// `p` by 11.5px each and nothing else by anything.
@MainActor
@Test(arguments: [390.0, 402.0, 430.0, 440.0] as [CGFloat])
func onlyTheOutermostColumnLeans(width: CGFloat) {
  let view = KeyboardView(frame: CGRect(x: 0, y: 0, width: width, height: 300))
  let geometry = KeyboardGeometry(width: width, plane: .letters, inputModeKey: .globe)
  view.configure(geometry: geometry, shift: .off)

  let leaning = geometry.keys
    .filter { $0.letter != nil }
    .filter { abs(view.previewFrame(above: $0).midX - $0.frame.midX) >= 0.01 }
    .sorted { $0.frame.minX < $1.frame.minX }
  #expect(
    leaning.compactMap(\.letter) == ["q", "p"],
    "the previews that lean are \(leaning.compactMap(\.letter)) and should be q and p")
}

/// The top row is the only row that has to give anything up, and it gives up height rather
/// than position. Every other row gets stock's full rise.
@MainActor
@Test func onlyTheTopRowsPreviewIsShortOfStocksRise() {
  let width: CGFloat = 430
  let view = KeyboardView(frame: CGRect(x: 0, y: 0, width: width, height: 300))
  let geometry = KeyboardGeometry(width: width, plane: .letters, inputModeKey: .globe)
  view.configure(geometry: geometry, shift: .off)

  for key in geometry.keys where key.letter != nil {
    let frame = view.previewFrame(above: key)
    let wanted = key.frame.height * StockMetrics.previewRiseInCaps
    let got = key.frame.minY - frame.minY
    if key.frame.minY - wanted >= 0 {
      #expect(abs(got - wanted) < 0.01, "\(key.id) had room for the full rise and did not take it")
    } else {
      #expect(frame.minY == 0, "\(key.id) had to be clamped and was not clamped to the top edge")
    }
  }
}

/// **The letter sits the same distance above its cap on every row, including the one whose
/// bulb is clipped.**
///
/// Reported 2026-09-06: on the top row the letter is "still obscured by the
/// finger". The bulb there cannot rise its full height — there is nothing above the
/// keyboard to rise into — so `previewFrame` clamps it, and a letter box measured down from
/// the bulb's top followed the top down and put the letter lower over the cap. The box is
/// anchored to the cap now.
///
/// **This measures ink and not the label's frame**, which is the distinction SPEC.md
/// section 8.2 exists for and the reason that section did not already cover this case: the
/// frame was placed correctly by its own description both before and after, and only the
/// glyph moved. The preview is rendered and the darkest pixels are found.
@MainActor
@Test func theLetterKeepsItsHeightAboveTheCapOnAClippedBulb() {
  let width: CGFloat = 402
  let view = KeyboardView(frame: CGRect(x: 0, y: 0, width: width, height: 300))
  let geometry = KeyboardGeometry(width: width, plane: .letters, inputModeKey: .globe)
  view.configure(geometry: geometry, shift: .off)

  /// The top of the glyph's ink, in the preview's own coordinates, or nil if nothing drew.
  ///
  /// **The letter is found by contrast with the bulb's own fill, sampled from the image,
  /// and not by being dark.** It used to look for dark opaque pixels, which is only the
  /// letter while the fill is the light cap colour — the preview renders in whatever
  /// appearance the simulator happens to be set to, so a device left in dark mode by an
  /// unrelated screenshot session made the fill itself match, put the ink at the very top
  /// of every bulb, and failed five expectations with numbers that read exactly like a
  /// geometry regression. Observed 2026-09-06; SPEC.md section 8.1c.
  ///
  /// Pinning the appearance was tried first and does not work: neither
  /// `overrideUserInterfaceStyle` on a view with no window nor
  /// `UITraitCollection.performAsCurrent` around the render changed what came out, measured
  /// by running the suite in both appearances. Sampling the fill needs no appearance at
  /// all, which is the better property anyway.
  func inkTop(over key: Key) -> CGFloat? {
    let frame = view.previewFrame(above: key)
    let preview = KeyPreview(frame: frame)
    preview.show(String(key.letter!), in: frame, over: key.frame, metrics: geometry.metrics)
    let scale: CGFloat = 3
    let format = UIGraphicsImageRendererFormat()
    format.scale = scale
    format.opaque = false
    let image = UIGraphicsImageRenderer(bounds: preview.bounds, format: format).image { _ in
      preview.layer.render(in: UIGraphicsGetCurrentContext()!)
    }
    guard let cg = image.cgImage else { return nil }
    let w = cg.width, h = cg.height
    var pixels = [UInt8](repeating: 0, count: w * h * 4)
    let context = CGContext(
      data: &pixels, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
      space: CGColorSpaceCreateDeviceRGB(),
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))

    /// The fill, read from a point that is inside the bulb and above the letter: the top
    /// of the shape at its horizontal centre. The letter never reaches there — its box
    /// starts 20pt down on the unclipped row and this samples 4pt down — and the clipped
    /// row's bulb is squared off at the top, so it is inside on both.
    let sample = (Int(4 * scale) * w + w / 2) * 4
    guard pixels[sample + 3] == 255 else { return nil }
    let fill = (pixels[sample], pixels[sample + 1], pixels[sample + 2])

    for y in 0..<h {
      for x in 0..<w {
        let i = (y * w + x) * 4
        // **Fully opaque, not merely mostly.** The pixels are premultiplied, so the
        // bulb's own antialiased top edge stores a fill colour scaled down by its alpha —
        // at alpha 201 that is 79% of the fill, which clears any threshold low enough to
        // find a letter. Only interior pixels are compared, and the letter's own edges
        // sit over opaque fill.
        guard pixels[i + 3] == 255 else { continue }
        let distance =
          abs(Int(pixels[i]) - Int(fill.0)) + abs(Int(pixels[i + 1]) - Int(fill.1))
          + abs(Int(pixels[i + 2]) - Int(fill.2))
        if distance > 150 {
          return CGFloat(y) / scale
        }
      }
    }
    return nil
  }

  // Row 0's bulb is clipped by the top of the input view and row 1's is not, which is the
  // premise: assert it rather than assume it, or this passes vacuously the day the
  // keyboard gains room above the top row.
  let e = geometry.keys.first { $0.letter == "e" }!
  let d = geometry.keys.first { $0.letter == "d" }!
  #expect(
    view.previewFrame(above: e).minY == 0,
    "the top row's preview is no longer clipped, so this no longer tests anything")
  #expect(view.previewFrame(above: d).minY > 0)

  guard let eInk = inkTop(over: e), let dInk = inkTop(over: d) else {
    Issue.record("no ink was found in one of the previews")
    return
  }
  // How far the ink sits above each cap's own top edge, which is the distance the finger
  // is competing with.
  let eAbove = e.frame.minY - (view.previewFrame(above: e).minY + eInk)
  let dAbove = d.frame.minY - (view.previewFrame(above: d).minY + dInk)

  // The row that has its room is untouched: its ink sits 21.0pt below the bulb's top and
  // 44.9pt above its cap, which is where the measured box puts it.
  //
  // **Both numbers move when the preview's face or point size does**, because the box is
  // fixed and the ink is centred in it — the offset is worked out from the font's line
  // height, ascent and cap height, so a different face moves it even at the same size. They
  // were 21.0 and 44.9 at 37.5pt in the system font, 20.3 and 45.6 once A.32's two sizes
  // were split out, and are back to 21.0 and 44.9 now that A.70 has put the preview in SF
  // Compact at 38pt. What the test is for is the relationship below, not these.
  #expect(abs(dInk - 21.0) < 0.5, "row 1's letter moved: \(dInk) below the bulb's top")
  #expect(abs(dAbove - 44.9) < 0.5, "row 1's letter moved: \(dAbove) above its cap")

  // The clipped row's letter rises inside its shorter bulb rather than staying put in it.
  // Before A.30 it sat at the unclipped row's 21.0 below the bulb's top, which left it
  // 15.3 above the cap and under the finger.
  #expect(eInk < dInk - 5, "the top row's letter did not rise: \(eInk) below the bulb's top")
  #expect(eAbove > 20, "the top row's letter is \(eAbove) above its cap, which is too low")
  // And it is still inside the shape rather than clamped off the top of it.
  #expect(eInk > 0, "the top row's letter starts above the bulb at \(eInk)")

  // **The ink that is drawn is the ink that is centred**, which is not the same as centring
  // a capital's box and drawing whatever the key says. `capHeight` is right for `E` and
  // wrong for `e`, and the difference is 7.5pt of the very clearance this clamp exists to
  // win — it put the top row's minuscule back under the finger while its capital was fine.
  let font = KeyTypeface.font(ofSize: StockMetrics.previewLetterPointSize(for: "e"))
  let inkHeight = KeyPreview.inkBox(of: "e", in: font).height
  let roomAboveCap = e.frame.minY - view.previewFrame(above: e).minY
  let below = roomAboveCap - eInk - inkHeight
  #expect(
    abs(eInk - below) < 1,
    "the clipped row's letter is not centred in its room: \(eInk) above, \(below) below")
}

/// **The preview is set in the same face as the cap it rose from.**
///
/// The typeface change of 2026-09-08 put SF Compact on the caps and left this drawing the
/// system font, at a size that had been fitted for the system font. A person sees both at
/// once and the preview is the larger of the two, so it is where the mismatch shows most.
/// Nothing failed: the sizes were still the sizes the code asked for, and the code asked
/// for them in two places. SPEC.md A.70.
@MainActor
@Test func thePreviewIsSetInTheSameFaceAsTheCapItRoseFrom() {
  let width: CGFloat = 402
  let view = KeyboardView(frame: CGRect(x: 0, y: 0, width: width, height: 300))
  let geometry = KeyboardGeometry(width: width, plane: .letters, inputModeKey: .globe)
  view.configure(geometry: geometry, shift: .off)

  guard let key = geometry.keys.first(where: { $0.letter == "e" }) else {
    Issue.record("no e key on the letters plane")
    return
  }
  let frame = view.previewFrame(above: key)
  let preview = KeyPreview(frame: frame)
  preview.show("e", in: frame, over: key.frame, metrics: geometry.metrics)
  // The font is chosen during layout rather than when the text is set, because the box the
  // ink is centred in is worked out from the font's own metrics.
  preview.layoutIfNeeded()

  let capFont = KeyTypeface.font(for: "e", ofSize: StockMetrics.capTextPointSize(for: "e"))
  #expect(preview.letterFontForTesting?.familyName == capFont.familyName)
  #expect(
    preview.letterFontForTesting?.pointSize == StockMetrics.previewLetterPointSize(for: "e"))
}

/// **A letter from a script with no case is sized the same way on a cap and in a preview.**
///
/// It was not. `capTextPointSize(for:)` asks `isLowercase` and `previewLetterPointSize(for:)`
/// asked `isUppercase`, which answers false for such a letter — so the cap gave it the
/// cap-height size and the preview above it gave it the x-height one. Two functions asking
/// opposite questions of the same character, in two types, which is the same shape of defect
/// as the face and the size living apart.
///
/// **Neither size has been measured against stock for a caseless letter** and A.42 records
/// that gap; this is about the two places agreeing, not about either being right. It is also
/// weaker than it looks while SF Compact is available, because A.70 fitted the preview's two
/// cases to the same 38pt — it binds fully only on the system-font fallback, where they are
/// 35.75 and 38.25.
@Test func aCaselessLetterIsSizedTheSameWayOnACapAndInAPreview() {
  // Hangul `kiyeok`: a letter, and neither uppercase nor lowercase.
  let caseless = "ㄱ"
  #expect(!Character(caseless).isLowercase && !Character(caseless).isUppercase)

  #expect(StockMetrics.capTextPointSize(for: caseless) == StockMetrics.capTextPointSize(for: "E"))
  #expect(
    StockMetrics.previewLetterPointSize(for: caseless)
      == StockMetrics.previewLetterPointSize(for: "E"))
  #expect(
    StockMetrics.previewLetterPointSize(for: caseless)
      == KeyTypeface.letterPointSize(.preview, minuscule: false))
}
