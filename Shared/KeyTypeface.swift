// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md Appendix A.54 — the sweep that named SF Compact, and the fitted point sizes.
//   SPEC.md Appendix A.69 — how the face is reached, and what happens when it cannot be.
//   SPEC.md Appendix A.70 — the preview's own fit, and the five glyphs A.42 left open.

import UIKit

/// The face a key's letter is drawn in.
///
/// **Stock's keyboard is set in SF Compact and not in the system font**, which A.54 found by
/// sweeping all 332 faces the iOS 26.5 runtime ships and then fitting ten glyphs at once. The
/// margin is not close: SF Compact lands two pixels of total error over ten capitals where the
/// best face in the system font's own file manages eleven, and where the font this keyboard
/// used was six pixels out on `O` by itself.
///
/// **iOS offers an app no documented route to it.** `UIFont.systemFont` never returns SF
/// Compact, and `UIFontDescriptor.SystemDesign` has `.default`, `.rounded`, `.serif` and
/// `.monospaced` with no compact among them. What does work, measured 2026-09-08 on iOS 26.5,
/// is asking for the family by name and letting the weight be a trait — `UIFont(descriptor:)`
/// with family `.AppleSystemUIFontCompact` and weight `.regular` returns `.SFCompact-Regular`.
///
/// **Asking for a face by its own name does not work and fails in the worst way.**
/// `UIFont(name: ".SFCompact-Regular", size:)` returns Times New Roman, with no error and no
/// log line — the same substitution `AGENTS.md` records for `CTFontCreateWithName`. A keyboard
/// built that way looks catastrophically wrong and nothing in the build says why, so this type
/// checks what came back rather than trusting what it asked for.
///
/// **It is a private name, and that is the decision rather than the mechanism.** The choice was left open,
/// so the name was taken, because the cost of the name being wrong on some future iOS is one fallback
/// away and the benefit is the defect that was reported. Nothing here is a private *API*: it is a
/// string handed to a documented initialiser, which either resolves or does not.
public enum KeyTypeface {

  /// The private family name that resolves to SF Compact.
  private static let compactFamily = ".AppleSystemUIFontCompact"

  /// What a face has to be called for this to believe it is SF Compact.
  ///
  /// **The guard, and the reason it is a prefix rather than an exact name.** The family
  /// answers with `.SFCompact-Regular` today and the grades in the same family
  /// (`-RegularG1`, `-RegularG2`) are all within a pixel or two of each other per A.54, so
  /// any of them is a good answer. Times New Roman is not, and neither is the system font,
  /// and both are what a failure here looks like.
  private static let compactPrefix = ".SFCompact"

  /// The face for a cap's label: SF Compact for the single character a key types, and the
  /// system font for the several characters that name what a key does.
  ///
  /// **The titles are deliberately left where they were, and it is a measurement rather than
  /// caution.** `123`, `ABC`, `#+=` and the word on the return key were checked against stock
  /// glyph by glyph when their size was set — stock's `123` measures 82px by 40px on both
  /// phone widths and this keyboard's measured the same 82 by 40 in the system font at 18pt.
  /// Changing the face under a match that was verified would break it, and nothing has
  /// measured what SF Compact's title size would have to be. `KeyboardGeometry
  /// .capTextPointSize(for:)` already separates the two cases; this separates them the same
  /// way, from the same question, so a title cannot end up with one face at the other's size.
  public static func font(for text: String, ofSize size: CGFloat) -> UIFont {
    text.count == 1 ? font(ofSize: size) : .systemFont(ofSize: size)
  }

  /// The face for a key's letter, or the system font when SF Compact cannot be reached.
  ///
  /// **The fallback is silent by design and it is the one case where that is right.** A
  /// keyboard that refused to draw its letters because a private name stopped resolving would
  /// be useless; one that draws them in the system font is what this shipped as through
  /// 0.0.32 and is merely slightly wrong. `isAvailable` is what a test asserts on, so the
  /// fallback being taken is visible somewhere other than in a person's typing.
  public static func font(ofSize size: CGFloat) -> UIFont {
    compactFont(ofSize: size) ?? .systemFont(ofSize: size)
  }

  /// Whether the compact face resolved on this system. Tests read it; nothing else should
  /// branch on it, because the two fonts are drawn the same way.
  public static var isAvailable: Bool { compactFont(ofSize: 20) != nil }

  /// The two places a keyboard draws a letter, which is one of the three things its point
  /// size depends on.
  ///
  /// Stock sets the preview's letter about half again the size of the cap's, and the two
  /// pairs are not one pair scaled — SPEC.md A.32 measured stock's caps at 46px and 40px, a
  /// ratio of 1.15, against its previews at 76px and 61px, a ratio of 1.25. So a preview's
  /// size cannot be derived from a cap's, in either face, and both are fitted.
  public enum LetterPlace: Sendable {
    /// The letter printed on a key.
    case cap
    /// The letter shown in the bubble that rises above a pressed key.
    case preview
  }

  /// The point size a letter is drawn at, for the place it is drawn in and the face that is
  /// going to draw it.
  ///
  /// **Eight numbers and four of them are used, because a size is a property of a face rather
  /// than of a keyboard.** A.32 fitted the system font's four by matching ink against stock in
  /// the simulator, and they are correct for the face it assumed. A.69 re-fitted the caps for
  /// SF Compact against stock on the device, and A.70 the previews the same way.
  ///
  /// **The whole table is here rather than split between this type and `StockMetrics`**, so
  /// that a face changing under a size, or a size under a face, is not a state this keyboard
  /// can be in. The typeface change of 2026-09-08 put SF Compact on the caps and left the
  /// preview drawing the system font at a size fitted for the system font, which a person sees
  /// side by side with the cap it rose from; two functions in two types is what let that
  /// happen.
  public static func letterPointSize(_ place: LetterPlace, minuscule: Bool) -> CGFloat {
    switch (place, isAvailable) {
    // SF Compact, fitted live against stock on the device. A.69 for the caps, A.70 for the
    // previews.
    //
    // **The preview's two are the same number and that is a measurement, not a shortcut.**
    // 38pt was fitted separately for each case against stock's own previews and won both:
    // the capitals by six exact glyphs of eight with no height error at all, the minuscules
    // by four exact of eight, and 37.90 and 38.25 were both measured and both scored worse.
    // Writing it as one constant would say the two cases cannot differ, and in the system
    // font they do — hence two branches that presently agree.
    case (.cap, true): return minuscule ? 25.0 : 23.0
    case (.preview, true): return minuscule ? 38.0 : 38.0
    // The system font, at the sizes A.32 fitted for it. This is what shipped through 0.0.32
    // and it is merely slightly wrong rather than useless, which is why the fallback is silent.
    case (.cap, false): return minuscule ? 25 : 21.75
    case (.preview, false): return minuscule ? 38.25 : 35.75
    }
  }

  private static func compactFont(ofSize size: CGFloat) -> UIFont? {
    let descriptor = UIFontDescriptor(
      fontAttributes: [
        .family: compactFamily,
        .traits: [UIFontDescriptor.TraitKey.weight: UIFont.Weight.regular],
      ])
    let font = UIFont(descriptor: descriptor, size: size)
    // What came back is checked rather than assumed: an unresolvable family is answered with
    // a substitution rather than with an error, and the substitution is Times New Roman.
    return font.fontName.hasPrefix(compactPrefix) ? font : nil
  }
}
