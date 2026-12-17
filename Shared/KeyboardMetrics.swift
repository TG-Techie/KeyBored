// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md, Appendix A.95 — the landscape measurements every number in `StockMetrics
//   .Landscape` comes from, and why the portrait ones could not stand in for them.

import CoreGraphics
import Foundation

/// Which way up the phone is, as far as the keyboard's shape is concerned.
///
/// **Stock draws a different keyboard in landscape, not the portrait one wider.** Its rows are
/// a third shorter, its side margins and column gaps are fixed points rather than fractions of
/// the width, its bottom row sits on the letter columns, and every letter on it is set smaller.
/// This keyboard drew its portrait layout sideways until 0.0.83, 50pt taller than stock, which
/// is enough to push a host's text field under its own toolbar. SPEC.md A.95.
///
/// **It is the system's size class that decides, not the width.** A phone in landscape reports
/// a compact vertical size class and an iPad never does, so asking the trait keeps an iPad on
/// the layout it has always drawn — a width threshold would have flipped every iPad to this.
public enum Posture: Sendable, Equatable {
  case portrait
  case landscape
}

/// Which stock keyboard a measurement was taken against, where the two differ.
///
/// **Only landscape's rows differ, and nothing else does.** Stock's landscape caps are 82px
/// tall on the iOS 26.5 simulator and 96px on a 430pt phone on iOS 27, with the bar, the letter
/// sizes and the horizontal layout the same on both. Portrait's rows are the same on both to
/// within the 6px A.38 records. So this is an input to landscape's vertical metrics and to
/// nothing else, and a phone on a release neither was measured on gets the nearer one.
public enum StockRelease: Sendable, Equatable {
  case iOS26
  case iOS27

  /// The release this process is running on.
  public static var running: StockRelease {
    ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27 ? .iOS27 : .iOS26
  }
}

/// Every size the keyboard draws with, resolved for one width, one posture and one release.
///
/// **This is the one place a size is chosen.** `StockMetrics` holds what was measured;
/// this decides which of those measurements apply to the keyboard in front of the person, and
/// the geometry, the view and both hosts read it rather than asking `StockMetrics` a question
/// with the width in it. Before it, every consumer asked for a height by width alone, which is
/// how a landscape keyboard came to be drawn with portrait's rows: the width was the only
/// thing any of them could be told.
public struct KeyboardMetrics: Equatable, Sendable {
  public let width: CGFloat
  public let posture: Posture

  /// What the strip above the first row is for, which decides how tall it is.
  public enum Strip: Sendable, Equatable {
    /// The three bubbles, the paste offer and a dictation.
    case bar
    /// An emoji search's field over its results, as tall as the bar and the emoji panel's height
    /// over the keys together, so that the field is where the panel's pill was and the keys are
    /// where stock's are while it searches. SPEC.md A.107.
    case emojiSearch
  }

  public let strip: Strip

  /// The bar at the top of the input view where the three bubbles and the paste offer sit.
  public let barHeight: CGFloat

  /// What the strip has over the bar: nothing, or the emoji panel's height over the keys.
  public let stripOverTheBar: CGFloat

  /// Everything above the first row: the bar, or a search's taller strip.
  public var stripHeight: CGFloat { barHeight + stripOverTheBar }
  public let rowHeight: CGFloat
  public let rowGap: CGFloat

  /// Plate below the last row, inside the input view. Portrait's includes the six pixels
  /// that the wider phones get (`StockMetrics.requestedBottomPadding(forWidth:)`).
  public let bottomPadding: CGFloat

  /// What iOS keeps of the height a keyboard asks for. See
  /// `StockMetrics.systemBottomInset(forWidth:)`; nothing is kept in landscape.
  public let systemBottomInset: CGFloat

  /// Plate outside the first and last cap of the top row, and between two caps.
  public let sideMargin: CGFloat
  public let columnGap: CGFloat

  /// A letter cap's width: what ten caps and nine gaps leave of the width between the
  /// margins. Deriving it from the remainder is what lands the row on both margins exactly.
  public let keyWidth: CGFloat
  public let shiftWidth: CGFloat
  public let deleteWidth: CGFloat

  /// The band iOS draws under a keyboard extension's input view. The extension never asks
  /// for it and cannot draw in it; only the container app, which has no extension around
  /// its keyboard, needs it. `systemSideColumnWidth(_:)` is the same kind of thing.
  public let systemBottomStripHeight: CGFloat

  /// Where a cap's letter sits: its baseline, this far below the cap's centre.
  public let capBaselineBelowCenter: CGFloat

  /// The point size of the SF Symbols on shift, delete, return and the globe.
  public let symbolPointSize: CGFloat

  /// How much smaller stock sets a cap's one character, and its titles, than portrait does.
  private let letterScale: CGFloat
  private let titleScale: CGFloat

  public init(
    width: CGFloat, posture: Posture = .portrait, release: StockRelease = .running,
    strip: Strip = .bar,
  ) {
    self.width = width
    self.posture = posture
    self.strip = strip
    switch posture {
    case .portrait:
      barHeight = StockMetrics.suggestionBarHeight
      rowHeight = StockMetrics.rowHeight(forWidth: width)
      rowGap = StockMetrics.rowGap
      bottomPadding =
        StockMetrics.bottomPadding + StockMetrics.requestedBottomPadding(forWidth: width)
      systemBottomInset = StockMetrics.systemBottomInset(forWidth: width)
      sideMargin = width * StockMetrics.sideMarginFraction
      columnGap = width * StockMetrics.columnGapFraction
      systemBottomStripHeight = StockMetrics.systemBottomStripHeight
      capBaselineBelowCenter = StockMetrics.capBaselineBelowCenter
      symbolPointSize = StockMetrics.symbolPointSize
      letterScale = 1
      titleScale = 1

    case .landscape:
      typealias L = StockMetrics.Landscape
      barHeight = L.barHeight
      rowHeight = L.rowHeight(for: release)
      rowGap = L.rowGap(for: release)
      bottomPadding = L.bottomPadding(for: release)
      systemBottomInset = 0
      sideMargin = L.sideMargin
      columnGap = L.columnGap
      systemBottomStripHeight = L.systemBottomStripHeight(for: release)
      capBaselineBelowCenter = L.capBaselineBelowCenter
      symbolPointSize = L.symbolPointSize
      letterScale = L.letterScale
      titleScale = L.titleScale
    }

    switch strip {
    case .bar: stripOverTheBar = 0
    case .emojiSearch: stripOverTheBar = EmojiPanelMetrics.heightOverTheKeys(posture)
    }
    keyWidth = (width - 2 * sideMargin - 9 * columnGap) / 10
    switch posture {
    case .portrait:
      shiftWidth = width * StockMetrics.shiftWidthFraction
      deleteWidth = width * StockMetrics.deleteWidthFraction
    case .landscape:
      shiftWidth = keyWidth * StockMetrics.Landscape.shiftWidthInCaps
      deleteWidth = keyWidth * StockMetrics.Landscape.shiftWidthInCaps
    }
  }

  public var rowPitch: CGFloat { rowHeight + rowGap }

  /// The column iOS draws at each side of a keyboard extension's input view, which is the
  /// screen less this at both edges. Only the container app needs it, to put its keyboard
  /// where an extension's would be; it is asked before the width is known, hence static.
  public static func systemSideColumnWidth(_ posture: Posture) -> CGFloat {
    switch posture {
    case .portrait: return 0
    case .landscape: return StockMetrics.Landscape.systemSideColumnWidth
    }
  }

  /// The whole plate, from the top of the strip to the bottom of the padding under the last row.
  public var totalHeight: CGFloat { stripHeight + 4 * rowHeight + 3 * rowGap + bottomPadding }

  /// The height to ask iOS for: the plate, less whatever of it iOS keeps for itself.
  public var declaredHeight: CGFloat { totalHeight - systemBottomInset }

  /// How wide a run of `columns` letter columns is, gaps included and the outer two not.
  /// Landscape's bottom row is laid out on these.
  public func span(columns: CGFloat) -> CGFloat { columns * (keyWidth + columnGap) - columnGap }

  /// The size a cap sets `text` at: one character at a letter's size, anything longer at a
  /// title's. See `StockMetrics.capTextPointSize(for:)` for portrait's four measured sizes.
  public func capTextPointSize(for text: String) -> CGFloat {
    let portrait = StockMetrics.capTextPointSize(for: text)
    return portrait * (text.count == 1 ? letterScale : titleScale)
  }

  /// The size of the letter in the preview above a pressed key.
  public func previewLetterPointSize(for text: String) -> CGFloat {
    let portrait = StockMetrics.previewLetterPointSize(for: text)
    switch posture {
    case .portrait: return portrait
    case .landscape: return portrait * StockMetrics.Landscape.previewLetterScale
    }
  }

  /// The key preview's outline for a cap of `cap`'s size.
  public func previewShape(over cap: CGSize) -> PreviewShape {
    switch posture {
    case .portrait:
      return PreviewShape(
        bulbWidth: cap.width * StockMetrics.previewBulbWidthInCaps,
        rise: cap.height * StockMetrics.previewRiseInCaps,
        taperTop: cap.height * StockMetrics.previewTaperTopInCaps,
        taperBottom: cap.height * StockMetrics.previewTaperBottomInCaps,
        pull: cap.height * StockMetrics.previewTaperPullInCaps,
        letterBox: cap.height * StockMetrics.previewLetterBoxInCaps)
    case .landscape:
      typealias L = StockMetrics.Landscape
      return PreviewShape(
        bulbWidth: cap.width + L.previewBulbWidthOverCap,
        rise: L.previewRise,
        taperTop: L.previewTaperTop,
        taperBottom: L.previewTaperBottom,
        pull: L.previewTaperPull,
        letterBox: L.previewLetterBox)
    }
  }
}

/// The key preview's outline, in points, for one cap.
///
/// Portrait's is stock's measured at one cap height and scaled with the cap; landscape's was
/// measured at its own and is not a scaling of portrait's — stock's landscape bulb is the cap
/// plus a constant, where portrait's is a multiple of it. SPEC.md A.19 and A.95.
public struct PreviewShape: Equatable, Sendable {
  public let bulbWidth: CGFloat
  /// How far the bulb's top stands above the cap's top.
  public let rise: CGFloat
  /// Where the sides leave the bulb, above the cap's top, and arrive at the cap, below it.
  public let taperTop: CGFloat
  public let taperBottom: CGFloat
  /// How far the taper's control points sit along its end tangents.
  public let pull: CGFloat
  /// The box the preview's letter is centred in, measured down from the bulb's top.
  public let letterBox: CGFloat
}

extension StockMetrics {
  /// The point size of the SF Symbols on the command caps, in portrait. See
  /// `KeyboardView.symbolConfiguration` for how it was matched to stock's ink.
  public static let symbolPointSize: CGFloat = 20

  /// Stock's landscape keyboard, measured. SPEC.md A.95 has every capture and the tables.
  ///
  /// Two references, both at 3x: the iOS 26.5 simulator's iPhone 17 Pro Max (956pt landscape,
  /// Messages compose, light, 2026-09-29), and a 430pt phone on iOS 27 (932pt
  /// landscape, a GitHub comment field, two screenshots taken the same day). Where they
  /// agree there is one number; where they do not, `StockRelease` picks.
  ///
  /// **The input view is not the screen.** In landscape iOS gives a keyboard extension the
  /// middle of the screen and draws the globe and the microphone in a column at each side:
  /// the extension logged its own bounds as 722 by 254.67 on the 956pt screen. So every
  /// horizontal number below is inside that 722, and stock's keys, which start 363px from the
  /// screen's edge, start 12px inside it.
  public enum Landscape {
    /// The column iOS keeps at each side of the input view: (956 - 722) / 2.
    public static let systemSideColumnWidth: CGFloat = 117

    /// 12px at both edges of the 722pt view on 26.5, and 13 by inference on the iOS 27 phone's 698.
    public static let sideMargin: CGFloat = 12 / 3

    /// 18px between caps, the same as portrait's at 1290 but fixed rather than a fraction:
    /// stock's letter pitch is 216px on the 956pt screen (caps 198) and 208.8 on the phone's 932
    /// (caps 190.8), and ten caps plus nine 18px gaps plus these margins is both rows exactly.
    public static let columnGap: CGFloat = 18 / 3

    /// Shift and delete, as multiples of a letter cap: 264px against 198 on 26.5, 253
    /// against 190.8 on the phone. Portrait's shift is the same 4/3 to within a pixel (146 against
    /// 108.8) but is left as its own measured fraction.
    public static let shiftWidthInCaps: CGFloat = 4 / 3

    /// From the top of the input view to the top of the first row: 150px on both releases,
    /// read from where the plate's top edge sits over the host to the first cap. Portrait's
    /// is 104 because iOS draws 48px of stock's 156 above a portrait input view; in landscape
    /// it draws nothing there, and the plate's top is the view's.
    public static let barHeight: CGFloat = 150 / 3

    /// The rows are the one thing the two releases disagree on. Row tops, 3x:
    ///
    ///     26.5 simulator, 956pt    846  952  1057.3  1163    caps 82    pitch 105.67
    ///     27, phone, 932pt         768  888  1008    1128    caps 96    pitch 120
    public static func rowHeight(for release: StockRelease) -> CGFloat {
      switch release {
      case .iOS26: return 82 / 3
      case .iOS27: return 96 / 3
      }
    }

    /// 26.5's pitch is 317px over three rows, so its gap is a ninth of a point off a whole
    /// pixel; it is written as what was measured rather than rounded.
    public static func rowGap(for release: StockRelease) -> CGFloat {
      switch release {
      case .iOS26: return 317 / 9 - 82 / 3
      case .iOS27: return 24 / 3
      }
    }

    /// The band iOS leaves under the input view: 63px on 26.5 (the view's bottom logged at
    /// 1257 of 1320) and 60px on the iOS 27 phone (our 0.0.82 plate's top edge at 465 plus its
    /// 764px height, of 1290).
    public static func systemBottomStripHeight(for release: StockRelease) -> CGFloat {
      switch release {
      case .iOS26: return 63 / 3
      case .iOS27: return 60 / 3
      }
    }

    /// Plate under the last row inside the view: stock's last row ends 75px above the
    /// screen's bottom on 26.5 and 66px on the iOS 27 phone, less the band above.
    public static func bottomPadding(for release: StockRelease) -> CGFloat {
      switch release {
      case .iOS26: return (75 - 63) / 3
      case .iOS27: return (66 - 60) / 3
      }
    }

    /// Stock's landscape letters against ours drawn at portrait's sizes, ink heights at 3x,
    /// the same on both releases: `q` 45 against 52, `l` 46 against 53, `L` 40 against 46.
    public static let letterScale: CGFloat = 0.867

    /// `123`, 69 by 34px against our 82 by 40.
    public static let titleScale: CGFloat = 0.845

    /// Shift, delete and return, about 60 by 52px against our 63 by 54 at 20pt.
    public static let symbolPointSize: CGFloat = 19

    /// The baseline under the cap's centre: stock's `l` ends 16px below its cap's centre.
    public static let capBaselineBelowCenter: CGFloat = 16 / 3

    /// The address field's period and return, which are the one landscape row whose caps do
    /// not sit on whole columns: 155px and 284px on the 26.5 simulator's 216px pitch. As
    /// columns, 0.8 and 1.4, which reproduce both to half a pixel. **Measured at one width**
    /// and on one release; the return is also exactly the width of the numbers plane's five
    /// punctuation caps, which may be the rule stock is following and has not been checked.
    public static let webSearchPeriodColumns: CGFloat = 0.8
    public static let webSearchReturnColumns: CGFloat = 1.4

    // The key preview, measured off stock's `g` held in the second row on 26.5. The bulb is
    // 270px across over a 198px cap and stands 190px above the cap's top; the sides leave it
    // about 47px above the cap's top and meet the cap 14px below it. The letter was fitted
    // against the same `g`: 48 by 79px of ink with its top 78px below the bulb's, which
    // 0.96 of portrait's size in a 192px box reproduces to 48 by 77 at the same top. It is
    // larger than the caps' 0.867, so stock does not scale the two together. SPEC.md A.95.
    public static let previewBulbWidthOverCap: CGFloat = 72 / 3
    public static let previewRise: CGFloat = 190 / 3
    public static let previewTaperTop: CGFloat = 47 / 3
    public static let previewTaperBottom: CGFloat = 14 / 3
    public static let previewTaperPull: CGFloat = 15 / 3
    public static let previewLetterBox: CGFloat = 192 / 3
    public static let previewLetterScale: CGFloat = 0.96
  }
}
