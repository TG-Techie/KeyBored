// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md section 11 — what a field asks a keyboard for, and which of it stock draws.
//   SPEC.md Appendix A.5 and A.39 — the return keys and the bottom rows, as measured.

import UIKit

extension DocumentTraits {
  /// What a text field is asking the keyboard for, read off the field itself.
  ///
  /// **There is one translation from UIKit's traits to this project's, and this is it.**
  /// It used to live beside the extension's `UITextDocumentProxy`, which was fine while
  /// the extension was the only thing that had a real field to read: the container app's
  /// try-it surface answered `.unspecified` and asked nothing. The field screen gives the
  /// app fields that do ask, and a second copy of this translation living over there is a
  /// second answer that can disagree with the first one. So the translation moved rather
  /// than being duplicated, and both callers are now readings of the same code.
  ///
  /// `UITextDocumentProxy` and `UITextView` both conform to `UITextInputTraits`, which is
  /// why one initializer serves the extension and the app without either of them knowing
  /// about the other.
  ///
  /// Every property below is an `@optional` protocol requirement, so Swift hands them over
  /// as optionals and "the field did not say" is a real answer rather than a missing one.
  /// The fallbacks are UIKit's own documented defaults.
  ///
  /// Main-actor isolated because `UITextInputTraits`' properties are: reading a live
  /// field is a UIKit read wherever it happens, and both callers are already on the main
  /// actor.
  @MainActor
  public init(field: any UITextInputTraits) {
    self.init(
      autocapitalization: Self.autocapitalization(field.autocapitalizationType),
      returnKey: Self.returnKey(field.returnKeyType),
      isSecure: field.isSecureTextEntry ?? false,
      smartQuotes: Self.smartQuotes(field.smartQuotesType),
      smartDashes: Self.smartDashes(field.smartDashesType),
      enablesReturnKeyAutomatically: field.enablesReturnKeyAutomatically ?? false,
      bottomRow: Self.bottomRow(field.keyboardType),
    )
  }

  /// Which bottom row stock gives this field.
  ///
  /// All three of the non-standard rows were measured against stock on the 402pt
  /// simulator on 2026-09-06: `.webSearch` in Safari's address bar, `.URL` and
  /// `.emailAddress` in a Contacts card's url and email fields. `BottomRow` carries what
  /// each one looks like and SPEC.md Appendix A.39 how it was read.
  ///
  /// **Every other kind gets the standard row, and that is a measurement of one field
  /// each, not of the kind.** `.numberPad`, `.decimalPad` and `.phonePad` in particular
  /// are not keyboards this project draws at all yet — iOS keeps its own for them — so
  /// nothing here has been asked what they would look like. SPEC.md Appendix A.14.
  static func bottomRow(_ type: UIKeyboardType?) -> BottomRow {
    switch type {
    case .webSearch?: return .webSearch
    case .URL?: return .url
    case .emailAddress?: return .emailAddress
    default: return .standard
    }
  }

  /// `.no` is the only refusal; `.default` leaves it to the keyboard and `.yes` asks for
  /// it, and both of those mean the same thing here. SPEC.md Appendix A.10.
  static func smartQuotes(_ type: UITextSmartQuotesType?) -> Bool {
    switch type {
    case .no?: return false
    case .yes?, .default?, nil: return true
    @unknown default: return true
    }
  }

  /// The same single refusal as `smartQuotes`, for `smartDashesType`.
  static func smartDashes(_ type: UITextSmartDashesType?) -> Bool {
    switch type {
    case .no?: return false
    case .yes?, .default?, nil: return true
    @unknown default: return true
    }
  }

  static func autocapitalization(
    _ type: UITextAutocapitalizationType?
  ) -> Autocapitalization {
    switch type {
    case .none?: return .none
    case .words?: return .words
    case .allCharacters?: return .allCharacters
    // `.sentences` is also what UIKit documents as the default, so an absent trait and an
    // explicit `.sentences` mean the same thing and share a branch honestly.
    case .sentences?, nil: return .sentences
    @unknown default: return .sentences
    }
  }

  /// What the field asked its return key to be.
  ///
  /// `.google` and `.yahoo` are search keys from before those were separate products, and
  /// stock draws all three the same, which is why they collapse into one case here rather
  /// than being carried and then thrown away at the point of drawing.
  ///
  /// That last sentence was an assumption until 2026-09-07, when the container app's field
  /// screen was used to focus all three in turn with the stock English keyboard drawing:
  /// blue key, magnifying glass, no word, pixel-identical across the three. SPEC.md
  /// section 10 item 13 has the conditions and the captures.
  static func returnKey(_ type: UIReturnKeyType?) -> ReturnKey {
    switch type {
    case .go?: return .go
    case .join?: return .join
    case .next?: return .next
    case .route?: return .route
    case .search?, .google?, .yahoo?: return .search
    case .send?: return .send
    case .done?: return .done
    case .emergencyCall?: return .emergencyCall
    case .continue?: return .continue
    case .default?, nil: return .newline
    @unknown default: return .newline
    }
  }
}
