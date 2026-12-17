// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md, Appendix A — the measured stock proportions every number here comes from,
//   and the tests in KeyBoredTests that check this file against them.

import CoreGraphics
// For `TimeInterval` only: this file is otherwise pure geometry, and one of stock's
// measured constants is a duration rather than a length.
import Foundation

/// Which set of characters the keys are currently producing. Shift is deliberately
/// *not* a plane: shifted and unshifted letters occupy identical geometry and must
/// share their constellations, so shift is a modifier and the plane is unchanged.
public enum Plane: Sendable, Equatable {
  case letters
  case numbers
  case symbols
}

/// A key's identity, independent of what it currently produces. Row 0 is the top
/// letter row; `index` counts from the left within that row.
public struct KeyID: Hashable, Sendable {
  public let row: Int
  public let index: Int

  public init(row: Int, index: Int) {
    self.row = row
    self.index = index
  }
}

/// What a key does when it is struck. Only `.letter` keys take part in matching;
/// everything else is a command, resolved before the matcher is ever consulted.
public enum KeyRole: Equatable, Sendable {
  case letter(Character)

  /// A key that inserts exactly what it says and takes no part in matching.
  ///
  /// The distinction is the matcher's, not the drawing's: one of these looks exactly like
  /// a letter cap and is struck the same way, but its position is not a point in any
  /// word's constellation, so putting one on the letters plane must not change what the
  /// matcher scores against.
  ///
  /// **It carries a `String` and not a `Character` because one of stock's is `.com`.**
  /// Every cap a field adds to the bottom row is one of these: `.` in a search field,
  /// `.` `/` `.com` in a URL field, `@` and `.` in an email field. `BottomRow` is where
  /// they are listed; SPEC.md Appendix A.14 and A.39 are where they were measured.
  case literal(String)
  case shift
  case delete
  case space
  case newline
  case plane(Plane)
  /// Opens this keyboard's own emoji.
  case emoji
  /// Leaves this keyboard, which only the host can do.
  case nextKeyboard
}

/// What the cap beside `123` is, in the one slot stock keeps for leaving the letters.
///
/// **The slot is one key and it is never two.** Stock's bottom row is
/// `123`, this cap, the space bar and return; the two of them plus a gap are exactly the
/// undivided `123`'s width, so the row is the same row whichever of these is drawn and
/// whether either is. `nil` — no cap at all — is the third state and it is the one this
/// keyboard shipped for its first nineteen versions, with a hole where stock has a key.
///
/// Which of the two it is comes from the system and not from a preference:
///
///   - `.globe` when `UIInputViewController.needsInputModeSwitchKey` is true. iOS is
///     saying this keyboard has to carry the switch key itself.
///   - `.emoji` otherwise. iOS is carrying the globe in its own strip below the input view,
///     and stock fills the slot with its emoji key — measured on an iPhone 17 Pro simulator, iOS 26.5, 2026-09-06:
///     `needsInputModeSwitchKey` was false, stock's row read `123` / smiley / space /
///     return with the globe and the microphone in the strip underneath, and ours drew
///     the undivided `123`. SPEC.md Appendix A.45.
///
/// The emoji key opens this keyboard's own panel (SPEC.md Appendix A.107), so it is there whether
/// or not the phone has Apple's emoji keyboard. No public API names the input mode to go to, so a
/// key that left for an emoji keyboard could only go to whichever keyboard was next.
public enum InputModeKey: Equatable, Sendable {
  case globe
  case emoji

  /// What striking it is.
  public var role: KeyRole {
    switch self {
    case .globe: return .nextKeyboard
    case .emoji: return .emoji
    }
  }
}

extension InputModeKey {
  /// Which cap the slot beside `123` holds, from what the system is offering.
  public static func forHost(needsSwitchKey: Bool) -> InputModeKey {
    needsSwitchKey ? .globe : .emoji
  }
}

/// The moment a key's action happens: as the finger lands, or as it lifts.
///
/// It is a property of the role rather than a decision the touch layer makes, so that
/// every key states its own moment once and a key cannot be made to act at both.
public enum KeyResolution: Sendable {
  case touchDown
  case liftOff
}

extension KeyRole {
  /// When this key acts.
  ///
  /// **Lift-off is the default, and the reason is the letters.** While a finger is down
  /// on a letter its selection is still open: the preview shows the current winner and
  /// sliding can still change it, so nothing may be committed until the finger comes up.
  /// SPEC.md A.20 records that as a property we deliberately have.
  ///
  /// **A plane key has no winner to revise.** There is nothing to slide to, nothing in
  /// the constellation depends on it, and it produces no character — so waiting for the
  /// lift buys nothing and costs the whole delay. Stock resolves it as the finger lands:
  /// a capture 280ms into a press on stock's `123` already reads `ABC`, measured on an
  /// iPhone 17 Pro at 402pt, 2026-09-06. SPEC.md A.26.
  ///
  /// The switch is exhaustive on purpose. Shift, delete, the globe and the return key
  /// each have their own argument and none of them has been measured, so a role added
  /// later has to say which moment it wants rather than inheriting one.
  public var resolution: KeyResolution {
    switch self {
    case .plane, .emoji:
      return .touchDown
    case .letter, .literal, .shift, .delete, .space, .newline, .nextKeyboard:
      return .liftOff
    }
  }
}

/// What the field asks stock to put in the bottom row, between the plane key and the
/// return key.
///
/// **The field kind decides the whole row, not one key in it**, and that is why this is a
/// kind rather than a set of flags. Stock does not add a period to an otherwise ordinary
/// row: it lays out a different row, and in one of them there is no space bar at all.
/// Measured on the 402pt simulator at 1206px, iOS 26.5, stock, light, on 2026-09-06, with
/// the white cap runs read off the row at its own band top — the leading `123` and emoji
/// occupy x 20-297 in every one of them and the row after them divides like this:
///
///     field            middle span 316-889          trailing
///     .default         space 316-889                return 908-1186
///     .webSearch       space 316-860, `.` 879-978    return 998-1186
///     .URL             `.` `/` `.com`, 179 each      return 908-1186
///     .emailAddress    space 316-593, `@` 612-741,   return 908-1186
///                      `.` 760-889
///
/// **Every one of these is the letters plane only.** Switching to `123` in any of the
/// three restores the plain row — `ABC`, emoji, a full space bar and a full return —
/// which was measured in the same sitting for all three rather than carried over from
/// the one field it was first seen in. SPEC.md Appendix A.39.
public enum BottomRow: Sendable, Equatable, CaseIterable {
  /// Space and return, which is what a field that asks for nothing gets.
  case standard
  /// A search field: a period key between the space bar and a narrowed return.
  case webSearch
  /// A URL field: `.`, `/` and `.com` divide the space bar's span, and there is no space
  /// bar. Typing a space is what the suggestion bar and the return key are for.
  case url
  /// An email field: `@` and `.` at the plane key's width, taken off the space bar.
  case emailAddress
}

/// One key, with the role it plays and the frame it occupies in keyboard coordinates.
public struct Key: Equatable, Sendable {
  public let id: KeyID
  public let role: KeyRole
  public let frame: CGRect

  public var center: CGPoint { CGPoint(x: frame.midX, y: frame.midY) }

  /// The character this key produces, or `nil` for command keys. Reads better at
  /// call sites than unwrapping `role` every time.
  public var letter: Character? {
    if case .letter(let c) = role { return c }
    return nil
  }

  /// The character this key contributes to a word's constellation, or `nil` for a key the
  /// matcher does not score.
  ///
  /// **The space bar is one of these and was not.** Tapping near the space bar should also count
  /// as potentially tapping space, since the whole canvas is tap zones; only keys that enter a
  /// character are in constellation matching. So the partition is between keys that enter a
  /// character and keys that do not, and it is stated here once rather than being implied by
  /// `letter != nil` at each call site.
  ///
  /// `.literal` stays out and that is a deliberate exception rather than an oversight:
  /// the caps a field adds to the bottom row are not points in any word's constellation,
  /// and no entry in the lexicon contains a `.`, a `/`, an `@` or a `.com`. SPEC.md A.14,
  /// A.20 and A.39.
  public var scoredCharacter: Character? {
    switch role {
    case .letter(let c): return c
    case .space: return " "
    default: return nil
    }
  }

  /// Where this key may answer a touch that landed on no cap: the gaps it has a share of.
  ///
  /// A touch inside a cap is that cap's. A touch in a gap goes to the nearest centre among
  /// the keys whose reach contains it, so a key's reach is how it states its claim on the
  /// gaps around it, and `KeyboardGeometry.hitTest` reads nothing else about the key.
  ///
  /// **Every key reaches everywhere except delete, which claims no gap in front of its
  /// drawn leading edge.** The rule is that a doubtful point goes to the key whose miss
  /// costs less. A tap meant for a character that deletes one instead costs two corrections,
  /// and a tap meant for delete that types a character costs one, so the gap before delete
  /// belongs to `m` on the letters plane and to `’` on the other two. Delete keeps the
  /// margin beyond it and the row gaps above and below. This departs from stock, which
  /// splits that gap at about its midpoint. The delete key's logical box is kept slightly
  /// smaller, so that reaching for an apostrophe does not land on it. SPEC.md A.97.
  public var reach: CGRect {
    switch role {
    case .delete:
      let everywhere = CGRect.infinite
      return CGRect(x: frame.minX, y: everywhere.minY,
                    width: everywhere.maxX - frame.minX, height: everywhere.height)
    default:
      return .infinite
    }
  }
}

/// The measured stock proportions, kept in one place and named, so that the numbers
/// in SPEC.md Appendix A and the numbers the keyboard draws with cannot drift apart.
///
/// Horizontal values are fractions of the keyboard's width, because the stock keyboard's
/// columns scale with the screen. Vertical values are in points, because its rows do not
/// scale continuously — but they are not one number either: the cap height takes one of
/// two values depending on the phone, which is why `rowHeight` is a function. See it for
/// the four devices that were measured.
///
/// The horizontal fractions came off a screenshot of a 430pt phone and were checked
/// against stock on 390pt, 402pt and 440pt simulators on 2026-09-05: every one lands
/// within about a pixel and a half, which is the width of the antialiased cap edge the
/// threshold does not count.
public enum StockMetrics {
  /// 1290px reference width, so every fraction below is `measuredPixels / 1290`.
  public static let referenceWidthPx: CGFloat = 1290

  public static let sideMarginFraction: CGFloat = 20 / referenceWidthPx
  public static let columnGapFraction: CGFloat = 18 / referenceWidthPx

  /// Widths of the keys that are not plain letters, as fractions of the width.
  ///
  /// Shift and delete were 144 and 145 until 2026-09-06, when a full differential against
  /// stock found them to be the only thing on the keyboard that did not match. Stock's are
  /// 146 and 147 at this reference width, measured at 1290 itself so no scaling is in the
  /// way: shift runs x 20-165 and delete 1124-1270 in a Contacts search field, dark, on a
  /// 430pt simulator. Confirmed independently at 402pt, where stock reads 136 and 137 and
  /// the new fractions predict 136.5 and 137.4 while the old ones predicted 134.6 and
  /// 135.6 — and 134 and 135 is what ours measured there. SPEC.md Appendix A.18.
  public static let shiftWidthFraction: CGFloat = 146 / referenceWidthPx
  public static let deleteWidthFraction: CGFloat = 147 / referenceWidthPx
  public static let planeKeyWidthFraction: CGFloat = 299 / referenceWidthPx

  /// **The one width on this keyboard that is deliberately not stock's.** The return key is made
  /// slightly narrower than stock's. Everything else here is a measurement and this is a
  /// decision, so the two are written as two things: `stockReturnWidthFraction` stays what
  /// stock measures, and the deviation is applied to it by name.
  ///
  /// **A session that finds ours narrower than stock has found this, not drift**, which is
  /// the whole reason it is a named constant with its reason attached rather than a rounder
  /// number in place of 300. SPEC.md section 10 item 17.5.
  ///
  /// **The amount is a choice and not a measurement.** The request named no number, so 6% is a
  /// judgment: enough to read as intended next to a stock keyboard, small
  /// enough that the row still looks like the row. A multiplier rather than a subtraction
  /// so that it means the same thing on the search field's already-narrower return as on
  /// the full-width one — a fixed subtraction would take 6% off one and 9% off the other.
  ///
  /// **It is derived rather than chosen.** A second narrowing was asked for as a rule rather than
  /// a number: the gap between the space bar and the return key moves so that it is centred under
  /// the m cap. The departure from stock was confirmed knowing that, and it is recorded here as
  /// part of the spec. **The rule is
  /// the thing to keep; 0.785 is only what the rule comes to at this row's geometry, and it
  /// moves if the row does.** So it is computed from the same numbers the rows are laid out
  /// from rather than written down.
  ///
  /// The arithmetic, at the 1290 reference and in the same units: the bottom row is margin,
  /// the 123 group, a gap, the space bar, a gap, the return key, margin. The boundary a
  /// person sees is the middle of that second gap, which sits at `1 - margin - gap/2 -
  /// returnWidth` from the left. Setting it on the `m` cap's centre — the seventh cap of the
  /// second row, which is 1025.4 of 1290 — gives a return key of 235.6, and 235.6/300 is
  /// 0.785. Checked against the product rather than only on paper: the same arithmetic puts
  /// `m` at 319.5pt on a 402pt phone and `tools/keys.sh` taps it at 319.
  ///
  /// **This is now a deliberate departure from stock's row rather than a smaller version of
  /// it, and it was chosen knowing that.** Stock's own boundary sits about 20pt to the left of
  /// `m`'s centre at 402pt, so centring it there moves away from stock; the previous value,
  /// 0.94, was 6% and this is 21%. The sequence was arrived at by eye on a real phone and
  /// then by a rule, and it is written as a sequence because that is what happened.
  ///
  /// **What the rule does not reach, said here rather than left to be discovered.** Only the
  /// standard bottom row puts the return key next to the space bar; the search field's row
  /// has a period between them, the email row has `@` and `.`, and the URL row has no space
  /// bar at all. The multiplier still applies to all four, which is the earlier decision
  /// carried forward — one door to the deviation — and not something this rule establishes.
  public static let returnNarrowing: CGFloat = {
    // As fractions of the keyboard's width, so the result is the same on every phone.
    let margin = sideMarginFraction
    let gap = columnGapFraction
    let cap = (1 - 2 * margin - 9 * gap) / 10
    // Row 2's seven letter caps sit on the same pitch as the row above and are centred as
    // a group: `KeyboardGeometry.init` lays them out from these same three numbers.
    let row2Span = 7 * cap + 6 * gap
    let mCentre = (1 - row2Span) / 2 + 6 * (cap + gap) + cap / 2
    let required = 1 - margin - gap / 2 - mCentre
    return required / stockReturnWidthFraction
  }()
  public static let stockReturnWidthFraction: CGFloat = 300 / referenceWidthPx
  public static let returnWidthFraction: CGFloat = stockReturnWidthFraction * returnNarrowing

  /// The bottom row of an address field's keyboard, which stock divides differently.
  ///
  /// Measured 2026-09-06 on stock in Safari's address field, 1206px wide at 3x, against
  /// this keyboard in the same field minutes apart: stock puts a 100px period key between
  /// a 545px space bar and a 190px return key, where this keyboard had a 575px space bar
  /// and a 280px return. The two fractions below are those two widths carried to the
  /// 1290px reference; the space bar takes what is left, the same way it does without the
  /// period key. SPEC.md Appendix A.14.
  public static let periodKeyWidthFraction: CGFloat = 107 / referenceWidthPx
  public static let stockReturnWidthWithPeriodFraction: CGFloat = 203 / referenceWidthPx
  public static let returnWidthWithPeriodFraction: CGFloat =
    stockReturnWidthWithPeriodFraction * returnNarrowing

  /// The width of `@` and `.` in an email field's bottom row.
  ///
  /// Measured 2026-09-06 in a Contacts email field on the 402pt simulator at 1206px:
  /// `@` runs x 612-741 and `.` runs 760-889, 130px each, which is 139 at the 1290px
  /// reference. **It is numerically the same as `splitPlaneKeyWidthFraction` and it is a
  /// separate measurement of a different key**, so it is written separately rather than
  /// shared — if one of them moves in a later iOS the other is not evidence about it.
  /// The email row's return key is the full `returnWidthFraction`, unlike the search
  /// field's, and the space bar takes what these leave. SPEC.md Appendix A.39.
  public static let addressKeyWidthFraction: CGFloat = 140 / referenceWidthPx

  /// Vertical metrics, in points: measured pixels divided by the reference @3x scale.
  ///
  /// The gap and the strip are the same on every phone measured. The cap height is not,
  /// and that is the one place where "vertical values are in points because stock's rows
  /// do not scale" turned out to be only half true.
  public static let rowGap: CGFloat = 33 / 3

  /// **Three numbers, not one, and conflating two of them shipped a defect.**
  ///
  /// The band above the first key row is measured from the top of the *plate* — the
  /// rounded container a person sees — and a custom keyboard does not own all of it. iOS
  /// draws a band of its own above the input view the extension is given, so the strip
  /// this keyboard lays out inside its own view is the stock band minus that. Writing the
  /// plate-relative figure and the view-relative figure as one constant counts the
  /// system's band twice, and that is exactly what 0.0.5 shipped: on a 430pt phone its
  /// first key row sat 51px below stock's, measured off a stock-and-BoreKey screenshot
  /// pair in the same field, anchored on the globe strip iOS draws
  /// below both. Everything else on that pair was identical — caps 109px wide on 18px
  /// gaps at 20px margins, cap height 135, row gap 33, row pitch 168, space 615 against
  /// stock's 616, return 300 against 300.
  ///
  /// Recorded because the wrong answer is re-derivable from the right measurement: an
  /// earlier note here read the 51px as a defect that a previous commit had *fixed*,
  /// when that commit is what introduced it by changing this constant from 104 to 156 for
  /// both uses at once. SPEC.md Appendix A.17.

  /// What stock reserves above its first key row, from the top of the plate: 156px at 3x.
  ///
  /// Measured 2026-09-05 in a Contacts search field on three simulators — 390pt, 402pt
  /// and 440pt wide — where it came out at exactly 156 on all three. **This is a
  /// description of stock, not a layout value**: nothing positions a key against it,
  /// because this keyboard's own view does not begin at the top of the plate.
  public static let stockPlateToFirstRow: CGFloat = 156 / 3

  /// The band iOS draws above a custom keyboard's input view, which the extension neither
  /// draws in nor is given: 52px at 3x.
  ///
  /// Measured on the 0.0.5 pair above. That build laid its first row out 156px below the
  /// top of its own view and the row landed 206px below the top of the plate, so the band
  /// between the two is 50px, and 52 is where the arithmetic below puts it. The two agree
  /// to within the pixel or so that thresholding a rounded corner costs.
  public static let systemBandAboveInputView: CGFloat = stockPlateToFirstRow - suggestionBarHeight

  /// The strip this keyboard draws above its own first key row, inside its own input
  /// view, and the offset row 0 is laid out at: 104px at 3x.
  ///
  /// This is the one of the three that positions anything.
  public static let suggestionBarHeight: CGFloat = 104 / 3

  /// The key preview's shape, as multiples of the cap it rises from.
  ///
  /// Stock draws a teardrop: a rounded bulb above the key, joined to it by a narrower
  /// stem, so that the two read as one object. Measured 2026-09-06 on a 430pt simulator
  /// against a stock keyboard in a Contacts search field, dark, from a 250ms press —
  /// a longer one opens the accent picker instead, which is a different thing entirely
  /// and was mistaken for this one twice:
  ///
  ///     cap            109 x 135 px
  ///     bulb           183 wide, 182 tall, top 207px above the cap's top
  ///     stem           149 wide, running from the bulb down into the cap
  ///
  /// **Ours cannot rise as far as stock's and that is a platform limit, not a choice.**
  /// A keyboard extension's drawing is cut at its input view's edge by the compositor —
  /// no view in the chain clips, and it is still cut — so a top-row preview has only the
  /// suggestion bar's 104px to live in against stock's 207. Reserving the room by asking
  /// for a taller input view does keep the rows in place, but iOS extends the visible
  /// plate with it and the keyboard then stands 34pt taller than stock, which is a worse
  /// defect than the one it fixes. Measured, tried, reverted. So the preview is stock's
  /// shape at stock's size wherever it fits, and pushed down into view on the top row.
  /// SPEC.md Appendix A.19.
  public static let previewBulbWidthInCaps: CGFloat = 183 / 109
  /// Where the bulb's straight sides give out and the teardrop starts drawing in toward
  /// the cap, and where it arrives: 50px above the cap's top edge and 25px below it.
  ///
  /// **There is no stem.** An earlier reading measured the shape at one row, found it
  /// 149px wide, and drew a parallel-sided stem of that width. Stock's silhouette narrows
  /// the whole way down — 155px at y 2065, 145 at 2070, 135 at 2075, 127 at 2080, 119 at
  /// 2086, 115 at 2090, 111 at 2100, and the cap's own 109 from about 2115 — so a single
  /// row could have been read as any width at all.
  ///
  /// **The curve is fitted, not solved.** The left silhouette was read column by column
  /// and the pairs are in SPEC.md A.19. Two circular arcs fit it, one leaving the bulb
  /// and one arriving at the cap, but the two fits do not meet the tangency their own
  /// radii require — off by 5% — so they are not trustworthy enough to draw from. What is
  /// drawn is a cubic with vertical tangents at both ends, and it sits within about 7px
  /// of every measured point where the old parallel stem was out by 14. Recorded as an
  /// approximation so the next pass improves it rather than re-deriving it.
  public static let previewTaperTopInCaps: CGFloat = 50 / 135
  public static let previewTaperBottomInCaps: CGFloat = 25 / 135

  /// How far the cubic's control points sit along the tangent at each end. It is what
  /// sets how sharply the shape turns; 25px is the value that put the fit inside 7px.
  public static let previewTaperPullInCaps: CGFloat = 25 / 135

  public static let previewRiseInCaps: CGFloat = 207 / 135

  /// The bulb's corners are softer than a key cap's: 36px against the cap's 21px.
  ///
  /// Measured rather than guessed, because the eye reads a corner as a width error. Each
  /// row of the bulb's top 32px was scanned for its run of bulb colour and the resulting
  /// widths fitted to a rounded rectangle, on stock and on this keyboard side by side in
  /// the same field. Stock fits 34px and this keyboard, drawing 42px, fits 40px: the
  /// estimator reads 2px light on a known radius, so stock draws 36. Absolute points
  /// rather than a fraction of a cap, the same as `capCornerRadius`, because that is how
  /// it behaves across the two phone widths.
  public static let previewBulbCornerRadius: CGFloat = 36 / 3


  /// **A cap's point size is a property of what is drawn on it, not of the key it sits on.**
  /// One character is set at a character's size; a title of several is set smaller, at
  /// `keyTitlePointSize`. Within the single-character case stock sets a minuscule larger
  /// than everything else on a cap, and it is not a small difference: 25pt against 21.75pt
  /// in the system font, 25pt against 23pt in SF Compact. **In the preview it sets them the
  /// same**, which is a property of the face rather than of the preview: A.32 fitted 38.25pt
  /// and 35.75pt for the system font and A.70 fitted 38pt for both in SF Compact.
  ///
  /// **The larger size is for glyphs drawn at x-height, and only a lowercase letter is
  /// one.** A capital, a digit, `$`, `(`, `@`, `?` and `!` are all cap-height glyphs and
  /// all share 21.75pt, which is why this asks `isLowercase` rather than asking whether the
  /// character is a letter. A letter from a script with no case is not drawn at x-height
  /// either, so it takes 21.75 too; that case is reasoned from the glyph shapes and has not
  /// been measured against stock.
  ///
  /// **The numbers were found by matching ink, not by dividing out a ratio.** A point size
  /// is not visible in a screenshot, and a cap-height ratio applied to one is a derivation
  /// with a renderer's rounding inside it. So stock was captured in the Contacts search
  /// field on a 402pt simulator, light, @3x, this keyboard was captured in the same field
  /// on the same simulator, and the size was stepped until the ink measured the same. Every
  /// number below is that comparison and not an estimate:
  ///
  ///     drawn            stock ink        ours       at
  ///     E on a cap        46 px           46 px      21.75 pt   (also W, A, O, M)
  ///     e on a cap        40 px           40 px      25 pt      (also w, a)
  ///     E in a preview    76 px           76 px      35.75 pt
  ///     e in a preview    61 px           61 px      38.25 pt
  ///
  /// The two preview rows are the system font's fit and are kept because the fallback still
  /// uses them. A.70 re-took the preview measurement against SF Compact on eight other
  /// letters and its table is there.
  ///     123 on a cap      82 x 40 px      82 x 40    18 pt
  ///
  /// **The same match was made across the numbers plane on 2026-09-06**, in the same field
  /// on the same simulator, and it is what put every non-letter on the capital's size.
  /// Ink heights at 3x, stock against this keyboard when it still drew them all at 18pt:
  ///
  ///     glyph      stock    ours at 18pt    ours / stock
  ///     1           46         38              0.826
  ///     2           47         39              0.830
  ///     5           47         39              0.830
  ///     0           48         40              0.833
  ///     $           56         46              0.821
  ///     (           59         49              0.831
  ///     @           53         44              0.830
  ///     ?           48         39              0.813
  ///     !           47         39              0.830
  ///     ABC         40         40              1.000
  ///
  /// **0.83 is 18 / 21.75**, and the digits confirm the size independently rather than by
  /// that arithmetic alone: SF's figures are cap height, stock's `1` measures 46px, and
  /// stock's `E` on a letter cap measures the same 46px. `ABC` matching at 1.000 is the
  /// control — the titles were already right, so this was never a global scale error.
  ///
  /// **It is one rule and not three.** Stock's email-row `@` on the *letters* plane measures
  /// the same 53px as its numbers-plane `@`, so the caps a field adds to the bottom row
  /// (SPEC.md A.39) are covered by the same sentence as the numbers plane and the symbols
  /// plane. SPEC.md A.42.
  ///
  /// **One size for both cases is the defect this replaces.** The keyboard drew 25pt on
  /// every letter cap, which is exactly stock's minuscule and 15% over its capital — so the
  /// unshifted keyboard was right and the shifted one was visibly oversized, and no
  /// side-by-side taken in one shift state can find that. It took a shifted pair to show it.
  /// Deriving the size from the string being drawn is what
  /// stops one shift state from being right while the other is wrong.
  ///
  /// **Stock is not one font at one size with the case doing the rest.** SF's cap height is
  /// 0.714em and its x-height 0.545em, so a single size would put `E` and `e` in a fixed
  /// 1.31 ratio. Stock's caps are 46 and 40 — a ratio of 1.15 — and its previews 76 and 61,
  /// a ratio of 1.25. Two independent sizes in each place, and the preview's pair is not
  /// the cap's pair scaled.
  ///
  /// **The sizes are constants and not fractions of a cap**, because stock's ink measures
  /// the same 46px and 40px on a 402pt phone and on a 430pt one, whose caps are 129px
  /// and 135px tall.
  ///
  /// **`#+=` is the one cap this does not describe, and it is recorded rather than fitted.**
  /// Stock's `#+=` is 71px wide against this keyboard's 94px at 18pt, which by advance width
  /// — the one measure that scales exactly with point size and does not depend on a
  /// luminance cut — is 13.6pt. But stock's `#` measures 21px where its `+` measures 23px,
  /// and `#` is the taller glyph in SF at every size, so no single smaller size explains
  /// both. Something other than the point size differs there. `#+=` keeps the title size
  /// until that is resolved; SPEC.md A.42 has the open question and the next step.
  /// **The size travels with the face, which is why this asks `KeyTypeface` rather than
  /// answering from a constant.** 25 and 21.75 were fitted to the system font by A.32 and
  /// 24.35 and 22.55 to SF Compact by A.54; a keyboard drawing one face at the other's size
  /// would be wrong in a way neither measurement predicts. Both come from one place so that a
  /// face and a size that disagree is not a state this can be in — the same rule the cap's
  /// own `text` setter is written to.
  public static func capTextPointSize(for text: String) -> CGFloat {
    guard let only = text.first, text.count == 1 else { return keyTitlePointSize }
    return KeyTypeface.letterPointSize(.cap, minuscule: only.isLowercase)
  }

  /// The size of the letter shown in the preview above a pressed key. See
  /// `capTextPointSize(for:)` for how all four were measured and why they are four numbers.
  ///
  /// **It asks the same question of the character that the cap does**, and it used to ask the
  /// opposite one — `isUppercase`, which answers false for a letter from a script with no case
  /// and so gave such a letter the minuscule's size on a preview and the capital's size on the
  /// cap it rose from. Neither has been measured against stock (A.42 records that gap); one
  /// rule for both places is what stops the two disagreeing about the same character.
  public static func previewLetterPointSize(for text: String) -> CGFloat {
    KeyTypeface.letterPointSize(.preview, minuscule: text.first?.isLowercase == true)
  }

  /// **Where the letter's baseline sits in a cap: half the minuscule's x-height below the
  /// cap's centre.** 20px at 3x, which is 6.67pt.
  ///
  /// Stock centres the *minuscule's x-height* in the cap and hangs the capital from the
  /// same baseline, which is one rule and not two. Measured on the 402pt simulator across
  /// all three letter rows in both shift states, and again on a 430pt phone capture:
  ///
  ///     device   cap    cap centre    stock's baseline    centre + 20px
  ///     402 pt   129    1837          1857                1857
  ///     402 pt   129    2161          2181                2181
  ///     430 pt   135    223           243                 243
  ///
  /// **This is why it is neither a fraction of the cap nor an inset from its edge.** The
  /// cap is 129px on one phone and 135px on the other while the letter's point size is the
  /// same on both, so the only thing that stays constant is the offset from the centre —
  /// a fraction fits one width and misses the other by a pixel and a half.
  ///
  /// A label centres its line box rather than its ink, and a line box is taller than the
  /// glyph and not symmetric about it (section 8.2), so a label left to fill the cap puts
  /// the baseline wherever the font's ascent happens to land. That moves with the point
  /// size: after A.32 gave capitals and minuscules their own sizes, ours sat 4px low
  /// shifted and 7px low unshifted, on every row. SPEC.md A.33.
  public static let capBaselineBelowCenter: CGFloat = 20 / 3

  /// What stock sets a cap's *title* in — the several characters that name what a key does
  /// rather than the one character it types: `123`, `ABC`, `#+=` and the word on the return
  /// key. Confirmed rather than assumed — stock's `123` glyph measures 82px by 40px on both
  /// phone widths and this keyboard's measures the same 82 by 40, and stock's `ABC` and
  /// ours measure the same 40px tall.
  ///
  /// It is not "everything that is not a letter", which is what this keyboard drew at until
  /// 2026-09-06: that put the digits and the punctuation of the numbers plane 17% under
  /// stock. See `capTextPointSize(for:)` for the measurement that separated the two cases.
  public static let keyTitlePointSize: CGFloat = 18

  /// The box the letter is centred in, measured down from the top of the preview.
  ///
  /// Not the bulb, and not any part of the shape: a `UILabel` centres its *line box*, and
  /// a line box is taller than the glyph and not symmetric about it, so the two cannot be
  /// derived from one another. Read off instead. Stock's `a` occupies y 1965-2024 with
  /// the preview's top at 1879; centring in a 201px box put ours at 1960-2018, and 211
  /// puts it on stock's.
  public static let previewLetterBoxInCaps: CGFloat = 211 / 135

  /// **The cap height depends on the phone, and there are two of them.**
  ///
  /// Measured 2026-09-05, stock keyboard, Contacts search field, dark, @3x:
  ///
  ///     iPhone 17e       390 pt wide    cap 129 px    row pitch 162 px
  ///     iPhone 17 Pro    402 pt wide    cap 129 px    row pitch 162 px
  ///     iPhone 17 Pro Max 440 pt wide   cap 135 px    row pitch 168 px
  ///     Other phone      430 pt wide    cap 135 px    row pitch 168 px
  ///
  /// The last row is from the screenshot pair in the repository's own notes rather than
  /// from a simulator, and it is the reason this matters: the 135 that used to be the
  /// only value here was measured on a 430pt phone and is right there. It is 6px too tall
  /// on everything smaller, which is every device this project can put side by side with
  /// stock.
  ///
  /// **The boundary is a guess and the two values are not.** Nothing was measured between
  /// 402 and 430. 414 is where it sits because that is the width of the older Plus and
  /// Max phones, which is the same class boundary Apple has drawn before — but a device
  /// between 402 and 414, or between 414 and 430, would settle it and none was tried.
  public static let largePhoneWidth: CGFloat = 414

  public static func rowHeight(forWidth width: CGFloat) -> CGFloat {
    width >= largePhoneWidth ? 135 / 3 : 129 / 3
  }

  /// The height to ask for, which is stock's plate **less thirteen pixels iOS will not
  /// give a custom keyboard.**
  ///
  /// Measured on a 402pt simulator, 2026-09-05, with both keyboards in the same Contacts
  /// search field: stock's plate runs y 1617-2410 and the bottom of a custom keyboard's
  /// input view is pinned at 2397 whatever height it asks for — 765 put its top at 1632,
  /// 793 put its top at 1604, and both ended at 2397. iOS gives its own globe and
  /// dictation strip those last 13px; stock's plate simply extends over them.
  ///
  /// So a keyboard as tall as stock's plate sits 13px high, every row 13px above stock's
  /// in a side-by-side, which is what a whole afternoon of otherwise-identical
  /// measurements kept showing. Asking for 13px less puts the four key rows exactly on
  /// stock's and gives up the bottom 13px of plate instead, which is the right trade:
  /// the rows are where the fingers go, and the band underneath is dark either way.
  ///
  /// **It is not the same on a phone of another size**, which the note here used to say
  /// had not been checked. It has been now, and it is two values rather than one:
  ///
  ///     iPhone 17 Pro      402 pt wide    13 px
  ///     iPhone 17 Pro Max  440 pt wide     7 px
  ///
  /// Measured 2026-09-06 the only way this quantity can be, which is by looking at where
  /// the rows land: both keyboards in the same Contacts search field, dark, our four cap
  /// bands against stock's four. At 402pt they were already on top of each other, tops at
  /// 1773, 1935, 2097 and 2259 in both. At 440pt every one of ours sat exactly 6px below
  /// stock's — 1995 against 1989, 2163 against 2157, 2331 against 2325, 2499 against
  /// 2493 — with identical cap heights of 135, an identical pitch of 168, an identical
  /// plate top and iOS's globe glyph in an identical place. A uniform shift with
  /// everything else equal is a height.
  ///
  /// **The sign is the part to get right, and it is the opposite of the intuition.** The
  /// input view's bottom is pinned wherever it lands and the rows are laid out from its
  /// top, so asking for *less* height moves every row *down*. Ours were already 6px low,
  /// so the inset had to shrink rather than grow. Asking for 6px less first — the reading
  /// that felt right — put them 12px low, which is how this is known rather than assumed.
  /// With 7px the four bands read 1989, 2157, 2325 and 2493: stock's, exactly.
  ///
  /// Reported before it was found, on 0.0.7, as "still ever so shorter (i think its
  /// missing some padding along the bottom)" — which is what it looks like from the
  /// front, because height we do not give up is padding the last row eats.
  /// SPEC.md Appendix A.18.
  ///
  /// **The boundary is `largePhoneWidth` and it is inherited, not measured.** It is the
  /// same 414 that `StockMetrics.rowHeight(forWidth:)` uses and carries the same caveat:
  /// nothing has been measured between 402 and 430, and the 430pt phone is assumed
  /// to behave as the 440 simulator does because both are above the line. The 6px is a
  /// measurement; where it starts applying is a guess.
  public static func systemBottomInset(forWidth width: CGFloat) -> CGFloat {
    width >= largePhoneWidth ? 7 / 3 : 13 / 3
  }

  public static func declaredHeight(forWidth width: CGFloat) -> CGFloat {
    totalHeight(forWidth: width) - systemBottomInset(forWidth: width)
  }

  /// The bottom row's `123` and the slot beside it, which on stock is the emoji key.
  ///
  /// Their sum plus one gap is `planeKeyWidthFraction`: 140 + 18 + 141 = 299. So the
  /// bottom row is the same row whichever cap is in the slot, and neither the globe nor
  /// the emoji key takes a row of its own. `InputModeKey` is which one is drawn.
  public static let splitPlaneKeyWidthFraction: CGFloat = 140 / referenceWidthPx
  public static let inputModeKeyWidthFraction: CGFloat = 141 / referenceWidthPx

  /// What stock leaves below the last row: 22px at 3x, and nothing else.
  ///
  /// This was `bottomRowHeight = 47`, a whole row reserved for the globe key. There is
  /// no such row. iOS draws its own globe and dictation strip *below* a custom
  /// keyboard's input view, and stock's emoji key sits inside the bottom row. When
  /// `needsInputModeSwitchKey` is false the reserved row was simply empty, and the
  /// keyboard stood 40 points taller than stock with a band of bare plate under it —
  /// photographed on a phone 2026-09-05 and measured at 142px against stock's 22px.
  /// SPEC.md section 11.4.
  public static let bottomPadding: CGFloat = 22 / 3

  /// The plate requested under the bottom row, on the wider phones and nowhere else.
  ///
  /// **This is a requested change and `bottomPadding` above is a measurement, which is why they
  /// are two constants and not one number.** The keyboard was asked to be a few pixels taller,
  /// padding the bottom edge. Stock's 22px stays readable as stock's; this is what is added on
  /// top of it.
  ///
  /// **Six pixels, because six is what was asked for.** A.38's bottom-anchored table has
  /// stock on a phone — 430pt, iOS 27.0 public beta `24A5424a` — with its four row tops
  /// 885, 717, 549 and 381 from the screen's bottom edge, and ours at 879, 711, 543 and 375.
  /// Uniformly 6px lower. Adding 6px of plate under the last row raises all four by 6px,
  /// because the input view's bottom is pinned and the rows are laid out from its top; the
  /// paragraph on `systemBottomInset` records the day that sign was read backwards.
  ///
  /// **It is conditional on width and that is the whole of the care in it.** At 402pt ours
  /// is already exactly on stock on the 26.5 simulator — 849, 687, 525, 363 measured on both
  /// — and applied there this would leave a verified exact match to sit 6px high, and widen
  /// the gap to the other beta phone from 21px to 27px. `largePhoneWidth` is the same inherited 414
  /// boundary `systemBottomInset(forWidth:)` uses, with the same caveat: nothing has been
  /// measured between 402 and 430.
  ///
  /// **What it costs, stated because A.38 says not to do this.** That appendix says in as
  /// many words not to fit a plate height to either beta phone, since both are beta
  /// seeds and matching one moves a keyboard that is correct on the only non-beta reference
  /// there is. This is that, as requested: at 430pt on a 26.5 simulator ours now reads
  /// 6px high where it read exactly on stock. **The 430pt half of A.38's disagreement is closed
  /// and the other beta phone's is not.** SPEC.md A.38.
  public static func requestedBottomPadding(forWidth width: CGFloat) -> CGFloat {
    width >= largePhoneWidth ? 6 / 3 : 0
  }

  /// What iOS draws *below* a keyboard extension's input view: its own globe and dictation
  /// strip, over the home indicator.
  ///
  /// **The extension never asks for this and cannot draw in it**, which is why it is not
  /// part of `totalHeight`. It matters in exactly one place: the container app, where
  /// there is no extension and therefore no strip, so a keyboard presented as a text
  /// view's `inputView` runs all the way to the bottom of the screen and every row lands
  /// 213px lower than the same keyboard in a host app. The try-it screen adds this below
  /// the keyboard so that what is seen there is where the keys will actually be.
  ///
  /// Measured on an iPhone 17 Pro simulator at 402pt, 2026-09-06: the extension's last key
  /// row ends at 2387 in a 2622px capture and its plate ends 22px later at 2409, leaving
  /// 213px. Independently, captures from an iPhone 17 put the container app's rows
  /// 89px below stock's while its plate ran to the screen edge, which is the same defect
  /// seen from the other side.
  ///
  /// **Measured at one width only.** Nothing says whether it changes with the phone, and
  /// it is a system band rather than one of stock's own metrics, so it does not follow
  /// `rowHeight(forWidth:)`'s rule. If the try-it keyboard is a few points off on a
  /// different phone, this is the constant to measure again.
  public static let systemBottomStripHeight: CGFloat = 213 / 3

  /// The two rules in the candidate bar, measured off a stock keyboard in a Contacts
  /// search field on a simulator 2026-09-05: 3px wide and 72px tall at 3x, `#323234`,
  /// at exactly a third and two thirds of the width, and drawn whether or not the bar
  /// has anything in it.
  ///
  /// **Their vertical position cannot be matched exactly and this is the closest we can
  /// get.** Stock's rules run from 117px to 46px above the top of the first key row. A
  /// custom keyboard's input view starts 104px above that row and iOS draws its own
  /// backdrop in the 48px above it, so the top 13px of stock's rule is in a band this
  /// keyboard does not own. Centring in the strip we do own puts them 7px low.
  public static let barDividerWidth: CGFloat = 3 / 3
  public static let barDividerHeight: CGFloat = 72 / 3

  /// The corner radius of a key cap: 24px at 3x, 8pt, on both phone widths measured.
  ///
  /// Measured 2026-09-10 by the missing coverage in a cap's corner — the plate showing
  /// through, summed over a box at the corner and corrected for the straight edges' own
  /// margins, which makes it independent of where the edge sits within a pixel —
  /// calibrated against the same box over rounded rectangles rendered through `CALayer`
  /// (`tools/cornercurve.swift`) at candidate radii. Stock's `q`, `w` and `e` on a 430pt
  /// capture read 125.8, 126.4 and 126.4 against 119.4 rendered for 23px circular and
  /// 128.9 for 24px; a 402pt capture read the same to within the box's spread. The
  /// 21px this used to hold was read by walking the top edge until it reached full
  /// width, and the same area measure gives 100.1 for the cap that drew it against 100.9
  /// rendered, so the instrument reads a known radius back. A profile fit was tried
  /// first and could not settle it: the radius and the edge's sub-pixel position trade
  /// off, and 20px to 23px all fitted within 0.03px depending on the offset assumed.
  /// By eye the difference was put at a point or two; it is one. SPEC.md Appendix A.90.
  public static let capCornerRadius: CGFloat = 24 / 3

  // MARK: - The long-press alternates card
  //
  // Every number here is SPEC.md A.72, measured off stock at 402pt and 430pt in both
  // appearances and stated there in pixels at 3x; divided by three to points the way the cap
  // corner above is. The card is the row of cells with `alternatesCardPadding` on all four
  // sides, so its height is one cell plus two paddings and its width is a function of the
  // count. Only the cell's width changes with the phone, and it is the cap's width plus a
  // constant rather than a fraction of it — the same shape of result as the letter sizes.

  /// A card cell's height, the same on every phone. 143px at 3x.
  public static let alternatesCellHeight: CGFloat = 143 / 3

  /// The padding inside each edge of the card, around the cells. 30px at 3x (10pt), which with
  /// the cell height is what makes the card 203px tall on both phones.
  public static let alternatesCardPadding: CGFloat = 30 / 3

  /// The card's corner, and the highlighted cell's corner, which A.72 measured as the same
  /// radius. 30px at 3x (10pt). Larger than a key cap's own `capCornerRadius`.
  public static let alternatesCardCornerRadius: CGFloat = 30 / 3

  /// How much wider a card cell is than the key cap under it. 13px at 3x. A cell is therefore
  /// `capWidth + alternatesCellWidthOverCap`, which reproduces 113px at 402pt and 121px at
  /// 430pt exactly; A.72 shows the three candidate rules are one rule across every iPhone
  /// width this runtime ships, and this is the most direct statement of what was measured.
  public static let alternatesCellWidthOverCap: CGFloat = 13 / 3

  /// The gap between the bottom of the card and the top of the cap that was pressed. 15px at
  /// 3x (5pt), so a row-2 key's card sits over row 1 and a row-3 key's over row 2.
  public static let alternatesCardGapAboveCap: CGFloat = 15 / 3

  /// The point size of a character in a card cell. About 22pt, and it does not change with the
  /// phone. **This is an offline fit (A.72 fitted 21.55-21.90pt against SF Compact and the same
  /// tool reads the cap's live-verified size about 0.3pt low), so it has not been confirmed on a
  /// device** — `AGENTS.md` says an offline fit is where a live step starts and never ends.
  public static let alternatesLetterPointSize: CGFloat = 22

  /// The faint mark stock leaves in the corner of its space bar, measured off a 430pt
  /// phone at 3x in dark appearance.
  ///
  /// Stock draws a single letter there. Its uppercase `A` measures 28px tall, which is
  /// 13pt at SF's cap-height ratio; its bounding box ends 18px from the cap's right edge
  /// and 18px from its bottom; and its strongest pixel is `#787878` on a `#3D3D3D` cap,
  /// which is white at 0.30 to within a value — the same white the caps draw their
  /// letters in, at that alpha, lands on `#777777`.
  ///
  /// This keyboard puts its own name and version there instead of a letter, the way iOS shows the
  /// language name on its space key. The corner rather than the middle
  /// because stock's space bar is blank in the middle and a permanent label there would
  /// be the first thing that does not look like stock.
  public static let spaceMarkPointSize: CGFloat = 13
  public static let spaceMarkInset: CGFloat = 18 / 3
  public static let spaceMarkAlpha: CGFloat = 0.30

  /// How long the space bar is held before it stops being a space bar and becomes a
  /// trackpad for the insertion point.
  ///
  /// Measured on stock, iPhone 17 Pro simulator at 402pt, Messages compose, 2026-09-06, by
  /// pressing the space bar and screenshotting at a series of delays: at 0.25s and 0.40s
  /// the caps still carry their letters, at 0.55s they are part way through the fade, and
  /// at 0.75s it is complete. **The screenshot's own latency is additive and was not
  /// measured**, so this brackets the threshold rather than pinning it. 0.5 is also
  /// UIKit's default `UILongPressGestureRecognizer.minimumPressDuration`, which is what
  /// makes it the value to take rather than 0.45 or 0.55. SPEC.md Appendix A.40.
  public static let cursorHoldDelay: TimeInterval = 0.5

  /// How far the finger may drift before a space-bar hold stops being a hold.
  ///
  /// **A guess and not a measurement.** 10 points is UIKit's own default allowable
  /// movement for a long press; stock's has not been measured.
  public static let cursorHoldSlop: CGFloat = 10


  /// How much of a key cap is left while the space bar is a trackpad.
  ///
  /// **One number covers both appearances, which is what says stock fades the caps rather
  /// than recolouring them.** Same simulator and session: a cap goes `#FFFFFF` to
  /// `#F1F3F6` over an `#E2E4E8` plate in light, and `#3D3D3D` to `#2E2E2E` over `#171717`
  /// in dark. Compositing the cap over the plate at 0.6 predicts `#F1F2F5` and `#2E2E2E`,
  /// which is within two values of 255 on every channel of both. The caps keep their
  /// shapes and lose their contents; the plate showing through is the whole effect.
  /// SPEC.md Appendix A.40.
  public static let cursorTrackingCapAlpha: CGFloat = 0.6

  /// Total height the extension asks for, excluding the home-indicator safe area.
  ///
  /// This is the height of the input view, so it counts `suggestionBarHeight` and not
  /// `stockPlateToFirstRow`: the band iOS draws above the view is not the extension's to
  /// ask for. Stock's whole plate on a 402pt phone is 156 + 4×129 + 3×33 + 22 = 793px and
  /// really does run from 1617 to 2410 in a 2622px capture, which is that same sum with
  /// the system's band included — the plate, not the view.
  public static func totalHeight(forWidth width: CGFloat) -> CGFloat {
    suggestionBarHeight + 4 * rowHeight(forWidth: width) + 3 * rowGap + bottomPadding
      + requestedBottomPadding(forWidth: width)
  }
}

/// Every key's frame for one width and one plane. This is the single source of truth
/// for both hit-testing and ideal key positions: computing them separately is how a
/// keyboard ends up predicting against a layout it is no longer drawing.
/// **Equatable over every stored property, and that is load-bearing rather than
/// convenience.** `KeyboardView` redraws when the layout it is showing is not the layout
/// the controller now has, and it used to decide that by listing the properties it thought
/// mattered — width, plane, the globe. A field-dependent bottom row was not on that list,
/// so a keyboard that learned what kind of field it was in *after* it was built went on
/// drawing the row it had started with. Comparing the whole thing means a property added
/// later cannot be forgotten in a second place. SPEC.md Appendix A.39.
public struct KeyboardGeometry: Equatable, Sendable {
  public let width: CGFloat
  public let plane: Plane

  /// Every size this layout was drawn with. The view reads its bar, its caps' type and its
  /// preview's shape from here, so a geometry and the drawing on top of it cannot be sized
  /// for two different keyboards. `KeyboardMetrics` says how one is chosen.
  public let metrics: KeyboardMetrics

  /// What the cap beside `123` is, or `nil` when the row leaves that slot to the
  /// undivided `123`.
  ///
  /// Part of the geometry rather than of the drawing, because it changes where the space
  /// bar starts — and it is one value rather than a flag beside a glyph so that the cell
  /// existing and the cap drawn in it cannot disagree. `InputModeKey` says where each of
  /// its two answers comes from.
  public let inputModeKey: InputModeKey?

  /// Which bottom row this layout actually drew.
  ///
  /// Like `inputModeKey`, this belongs to the geometry rather than to the drawing, because
  /// it decides how many keys the row has and where each one starts. It is the row that
  /// was drawn and not the one that was asked for: the number and symbol planes draw
  /// `.standard` whatever the field wanted, so a caller reading this back gets the truth
  /// about the layout in front of it. SPEC.md Appendix A.14 and A.39.
  public let bottomRow: BottomRow
  public let keys: [Key]

  /// What separates two caps in a row, and what separates two rows. Distances are
  /// normalized by these so that a score computed on one device means the same as a
  /// threshold tuned on another. The horizontal unit is not stored as a pitch because
  /// there is no single one: see `normalizedManhattan(from:to:)`.
  public let columnGap: CGFloat
  public let rowPitch: CGFloat

  /// The letter rows, in order, as the letters they produce unshifted.
  public static let letterRows: [[Character]] = [
    Array("qwertyuiop"),
    Array("asdfghjkl"),
    Array("zxcvbnm"),
  ]

  public init(
    width: CGFloat,
    plane: Plane = .letters,
    inputModeKey: InputModeKey? = nil,
    bottomRow: BottomRow = .standard,
    posture: Posture = .portrait,
    release: StockRelease = .running,
    strip: KeyboardMetrics.Strip = .bar,
  ) {
    let metrics = KeyboardMetrics(width: width, posture: posture, release: release, strip: strip)
    self.metrics = metrics
    self.inputModeKey = inputModeKey
    // Asking for a field's row on a plane that does not draw one is not an error; the
    // plane decides, so the two facts stay independent at the call site.
    let drawnBottomRow = plane == .letters ? bottomRow : .standard
    self.bottomRow = drawnBottomRow
    self.width = width
    self.plane = plane

    let margin = metrics.sideMargin
    let gap = metrics.columnGap
    let keyWidth = metrics.keyWidth

    self.columnGap = gap
    self.rowPitch = metrics.rowPitch

    var keys: [Key] = []
    let rowHeight = metrics.rowHeight
    let firstRowTop = metrics.stripHeight

    func rowTop(_ row: Int) -> CGFloat {
      firstRowTop + CGFloat(row) * metrics.rowPitch
    }

    let glyphRows = Self.glyphRows(for: plane)

    // Rows 0 and 1: plain keys, centred. Row 1 lands half a column pitch in from row 0,
    // which is what the reference measures (first key at x = 84px against row 0's 20px,
    // and half the 126px pitch is 63).
    for row in 0..<2 {
      let glyphs = glyphRows[row]
      let span = CGFloat(glyphs.count) * keyWidth + CGFloat(glyphs.count - 1) * gap
      var x = (width - span) / 2
      for (i, glyph) in glyphs.enumerated() {
        keys.append(
          Key(
            id: KeyID(row: row, index: i),
            role: .letter(glyph),
            frame: CGRect(x: x, y: rowTop(row), width: keyWidth, height: rowHeight),
          ))
        x += keyWidth + gap
      }
    }

    // Row 2: shift, the row's glyphs centred, delete. The glyphs are centred on their
    // own rather than packed against shift, which is what puts them on the same column
    // pitch as the rows above.
    //
    // The group always occupies the same span — seven letter keys and the six gaps
    // between them — whatever the plane puts inside it. On the letters plane that is
    // `z`…`m` at the column pitch; on the number and symbol planes the identical span is
    // divided into five wider punctuation caps instead. Measured off stock captures on a
    // 1206px simulator, 2026-09-05: the group runs x 197-1008 on all three planes, with
    // 101px caps on letters against 148px on the other two. SPEC.md Appendix A.
    let row2Glyphs = glyphRows[2]
    let shiftWidth = metrics.shiftWidth
    let deleteWidth = metrics.deleteWidth
    keys.append(
      Key(
        id: KeyID(row: 2, index: 0),
        role: plane == .letters ? .shift : .plane(plane == .numbers ? .symbols : .numbers),
        frame: CGRect(x: margin, y: rowTop(2), width: shiftWidth, height: rowHeight),
      ))
    let row2Span = 7 * keyWidth + 6 * gap
    let row2KeyWidth =
      (row2Span - CGFloat(row2Glyphs.count - 1) * gap) / CGFloat(row2Glyphs.count)
    var x2 = (width - row2Span) / 2
    for (i, glyph) in row2Glyphs.enumerated() {
      keys.append(
        Key(
          id: KeyID(row: 2, index: i + 1),
          role: .letter(glyph),
          frame: CGRect(x: x2, y: rowTop(2), width: row2KeyWidth, height: rowHeight),
        ))
      x2 += row2KeyWidth + gap
    }
    keys.append(
      Key(
        id: KeyID(row: 2, index: row2Glyphs.count + 1),
        role: .delete,
        frame: CGRect(
          x: width - margin - deleteWidth, y: rowTop(2), width: deleteWidth, height: rowHeight),
      ))

    // Row 3 is a list of cells rather than a fixed set of keys with widths spliced in
    // around a flag for each one that might not be there. Four fields ask for four
    // different rows, one of them with no space bar at all, and the earlier shape could
    // only say "and also a period" — so the whole row is named in one place, in
    // `bottomRowCells`, and the layout below is the same arithmetic for every one of
    // them. A row that draws a key nobody measured a width for is not a state this can
    // reach.
    let cells = Self.bottomRowCells(
      plane: plane, inputModeKey: inputModeKey, bottomRow: drawnBottomRow,
      posture: metrics.posture)
    func measuredWidth(_ cellWidth: BottomRowCell.Width) -> CGFloat? {
      switch cellWidth {
      case .fraction(let fraction): return width * fraction
      case .columns(let columns): return metrics.span(columns: columns)
      case .flexible: return nil
      }
    }
    let fixedWidth = cells.reduce(CGFloat.zero) { $0 + (measuredWidth($1.width) ?? 0) }
    let flexibleCount = cells.filter { $0.width == .flexible }.count
    // The flexible cells share what the measured ones and the gaps leave, equally. With
    // one of them that is the space bar taking the remainder, which is how the row has
    // always landed on both margins; with three it is the URL row's `.`, `/` and `.com`,
    // measured at 179px each where an equal division of the space bar's own span
    // predicts 180.
    let flexibleWidth =
      flexibleCount == 0
      ? 0
      : (width - 2 * margin - fixedWidth - CGFloat(cells.count - 1) * gap)
        / CGFloat(flexibleCount)
    var bottomX = margin
    for (index, cell) in cells.enumerated() {
      let cellWidth = measuredWidth(cell.width) ?? flexibleWidth
      keys.append(
        Key(
          id: KeyID(row: 3, index: index),
          role: cell.role,
          frame: CGRect(x: bottomX, y: rowTop(3), width: cellWidth, height: rowHeight),
        ))
      bottomX += cellWidth + gap
    }

    self.keys = keys
  }

  /// One cap in the bottom row, and how wide it is.
  private struct BottomRowCell {
    enum Width: Equatable {
      /// A fraction of the keyboard's width, measured off stock. Portrait's row.
      case fraction(CGFloat)
      /// A run of letter columns, gaps included: `KeyboardMetrics.span(columns:)`.
      /// Landscape's row, which stock lays out on the columns of the rows above it.
      case columns(CGFloat)
      /// Shares what the measured cells and the gaps leave, equally with every other
      /// flexible cell in the row.
      case flexible
    }

    let role: KeyRole
    let width: Width
  }

  /// The bottom row, left to right, for one plane, one field and one posture.
  ///
  /// The leading pair is the same in all of them: stock's `123` and the slot beside it,
  /// which carries the emoji key on stock and the globe here when the system asks for
  /// one. Their two widths plus a gap are exactly the undivided `123`'s, so the row is
  /// the same row either way. Everything after them is the field's, and `BottomRow`
  /// carries the measurements.
  ///
  /// **The cells are the same in both postures and only their widths differ**, so each is
  /// written once with both: portrait's as a measured fraction of the width, landscape's as
  /// the letter columns stock puts it on. In landscape `123` is the first two columns (or the
  /// first, with the emoji key or globe in the second), return is the last two, and every
  /// field's caps sit on whole columns between them — measured on 26.5 in Messages, and in
  /// Safari on an email, a URL and a search field, and on a phone's standard row. The one
  /// row that does not is the address field's, where stock puts a 155px period and a 284px
  /// return; see `StockMetrics.Landscape.webSearchPeriodColumns`. SPEC.md A.95.
  ///
  /// **Landscape's return is stock's and is not narrowed.** The rule for the return key
  /// is that the break between it and the space bar sits under `m`'s centre (see
  /// `StockMetrics.returnNarrowing`), and stock's landscape row already puts it there: the
  /// return is the `o` and `p` columns, and the gap before it is centred on `m`, which sits
  /// half a column right of the row above. So the rule holds without the multiplier, and
  /// applying it would move the break off `m`.
  private static func bottomRowCells(
    plane: Plane, inputModeKey: InputModeKey?, bottomRow: BottomRow, posture: Posture,
  ) -> [BottomRowCell] {
    func cell(_ role: KeyRole, portrait: CGFloat, columns: CGFloat) -> BottomRowCell {
      BottomRowCell(
        role: role, width: posture == .portrait ? .fraction(portrait) : .columns(columns))
    }
    typealias L = StockMetrics.Landscape
    let planeKey = KeyRole.plane(plane == .letters ? .numbers : .letters)
    var cells: [BottomRowCell] =
      inputModeKey == nil
      ? [cell(planeKey, portrait: StockMetrics.planeKeyWidthFraction, columns: 2)]
      : [
        cell(planeKey, portrait: StockMetrics.splitPlaneKeyWidthFraction, columns: 1),
        cell(inputModeKey!.role, portrait: StockMetrics.inputModeKeyWidthFraction, columns: 1),
      ]
    let space = BottomRowCell(role: .space, width: .flexible)
    let newline = cell(.newline, portrait: StockMetrics.returnWidthFraction, columns: 2)

    switch bottomRow {
    case .standard:
      cells += [space, newline]

    case .webSearch:
      // The only row of the four that narrows the return key: stock takes it from
      // 300/1290 to 203/1290 and puts a 107/1290 period in the gap that opens up.
      cells += [
        space,
        cell(
          .literal("."), portrait: StockMetrics.periodKeyWidthFraction,
          columns: L.webSearchPeriodColumns),
        cell(
          .newline, portrait: StockMetrics.returnWidthWithPeriodFraction,
          columns: L.webSearchReturnColumns),
      ]

    case .url:
      // No space bar. Stock spends the whole of its span on the three keys a URL is made
      // of, which is why this cannot be expressed as the standard row plus extra caps. In
      // landscape the three share six columns, two each, and flexible cells land there.
      cells += [
        BottomRowCell(role: .literal("."), width: .flexible),
        BottomRowCell(role: .literal("/"), width: .flexible),
        BottomRowCell(role: .literal(".com"), width: .flexible),
        newline,
      ]

    case .emailAddress:
      cells += [
        space,
        cell(.literal("@"), portrait: StockMetrics.addressKeyWidthFraction, columns: 1),
        cell(.literal("."), portrait: StockMetrics.addressKeyWidthFraction, columns: 1),
        newline,
      ]
    }

    return cells
  }

  /// The glyph on each cap, plane by plane.
  ///
  /// The two quote caps carry the curly characters, `”` and `’`, because that is what
  /// stock draws — its cap is a pair of slanted wedges where a straight `"` is two
  /// vertical bars, and the difference is plain in a screenshot at 3x. The character on
  /// the cap is also the character the key is identified by, but it is **not** always the
  /// character inserted: `SmartPunctuation` picks the opening or the closing form from
  /// what is in front of the cursor, the way stock does.
  static func glyphRows(for plane: Plane) -> [[Character]] {
    switch plane {
    case .letters:
      return letterRows
    case .numbers:
      return [Array("1234567890"), Array("-/:;()$&@”"), Array(".,?!’")]
    // The bullet closing the symbol plane's second row is easy to miss and stock has it;
    // without it the row is nine keys and lands half a column pitch in from the row above,
    // which is the letters plane's arrangement in the wrong place. Both second rows were
    // read off stock captures on 2026-09-05 and both are ten keys wide.
    case .symbols:
      return [Array("[]{}#%^*+="), Array("_\\|~<>€£¥•"), Array(".,?!’")]
    }
  }

  public var height: CGFloat { metrics.totalHeight }

  public func key(_ id: KeyID) -> Key? { keys.first { $0.id == id } }

  /// The key a touch lands on, or `nil` if it landed outside every key. Hit-testing
  /// is by frame first so that the gaps behave the way the stock keyboard's do, and
  /// only falls back to nearest-centre inside the keyboard's own bounds, among the keys
  /// whose `Key.reach` contains the point. Which key claims which gap is each key's to
  /// state, there, and this function holds no rule about any one key.
  public func hitTest(_ point: CGPoint) -> Key? {
    if let direct = keys.first(where: { $0.frame.contains(point) }) { return direct }
    guard point.y >= metrics.stripHeight, point.y <= height else { return nil }
    return keys.filter { $0.reach.contains(point) }.min {
      Self.squaredDistance($0.center, point) < Self.squaredDistance($1.center, point)
    }
  }

  static func squaredDistance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
    let dx = a.x - b.x, dy = a.y - b.y
    return dx * dx + dy * dy
  }

  /// Manhattan distance in normalized key units: the metric the whole matcher runs on.
  ///
  /// **The horizontal unit belongs to the key being measured to, not to the grid.** It
  /// used to be one `columnPitch` for every key, which is right while every key is the
  /// same width and silently wrong the moment one is not. The space bar is 615px against
  /// a letter's 109 at 430pt, so its centre sits far from taps that are inside it: a tap
  /// 13px in from the space bar's own left edge scored 2.32 to space and 1.32 to `x`, one
  /// row up. **Space lost inside itself**, which is why simply adding it to the candidate
  /// set would have looked as though it did nothing.
  ///
  /// Dividing by `key.frame.width + columnGap` is identity for a key of the standard
  /// letter width, because that sum is exactly the old `columnPitch`. So every
  /// letter-to-letter score is unchanged to the bit, every tuning constant in SPEC
  /// section 5 keeps the meaning it was fitted with, and only keys that are not
  /// letter-width behave differently. `MatcherTests` asserts that identity rather than
  /// leaving it as an argument. SPEC.md A.20.
  public func normalizedManhattan(from point: CGPoint, to key: Key) -> Double {
    let dx = abs(point.x - key.center.x) / (key.frame.width + columnGap)
    let dy = abs(point.y - key.center.y) / rowPitch
    return Double(dx + dy)
  }

  /// Every letter key on this geometry, in row-major order.
  public var letterKeys: [Key] { keys.filter { $0.letter != nil } }

  /// Every key whose position is a point in a word's constellation: the letters and the
  /// space bar. See `Key.scoredCharacter`.
  public var scoredKeys: [Key] { keys.filter { $0.scoredCharacter != nil } }

  public func key(for character: Character) -> Key? {
    keys.first { $0.letter == character }
  }
}
