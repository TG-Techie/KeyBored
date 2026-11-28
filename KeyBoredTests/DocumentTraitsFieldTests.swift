// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md section 11 — what a field asks a keyboard for.
//   SPEC.md Appendix A.39 — the three bottom rows measured against stock.

import Testing
import UIKit

@testable import KeyBored

// A real `UITextField` rather than a stand-in, because the whole point of
// `DocumentTraits(field:)` is that it reads `UITextInputTraits` off a live field by the
// same path a host app's field is read by. A fake conforming type would test the switch
// statements and not the reading.
@MainActor private func traits(_ configure: (UITextField) -> Void) -> DocumentTraits {
  let field = UITextField()
  configure(field)
  return DocumentTraits(field: field)
}

@MainActor
@Test func aFieldThatAsksForNothingGetsEveryDefault() {
  #expect(traits { _ in } == .unspecified)
}

@MainActor
@Test func threeKeyboardKindsChangeTheBottomRowAndTheRestDoNot() {
  #expect(traits { $0.keyboardType = .URL }.bottomRow == .url)
  #expect(traits { $0.keyboardType = .emailAddress }.bottomRow == .emailAddress)
  #expect(traits { $0.keyboardType = .webSearch }.bottomRow == .webSearch)

  // Every other kind gets the standard row. These four are the ones iOS draws its own
  // keyboard for, so what this keyboard would do with them has never been seen beside
  // stock — which is what the container app's field test screen exists to make possible.
  for kind: UIKeyboardType in [.numberPad, .decimalPad, .phonePad, .asciiCapableNumberPad] {
    #expect(traits { $0.keyboardType = kind }.bottomRow == .standard)
  }
}

@MainActor
@Test func theThreeSearchReturnKeysCollapseIntoOne() {
  // `.google` and `.yahoo` are search keys from before those were separate products.
  // Measured rather than assumed: stock draws all three as the same blue magnifying-glass
  // key, read off the field test screen on 2026-09-07. SPEC.md section 10 item 13.
  #expect(traits { $0.returnKeyType = .search }.returnKey == .search)
  #expect(traits { $0.returnKeyType = .google }.returnKey == .search)
  #expect(traits { $0.returnKeyType = .yahoo }.returnKey == .search)
}

@MainActor
@Test func everyOtherReturnKeyKeepsItsOwnCaseAndAllButOneAreActions() {
  let expected: [(UIReturnKeyType, DocumentTraits.ReturnKey)] = [
    (.default, .newline), (.go, .go), (.join, .join), (.next, .next), (.route, .route),
    (.send, .send), (.done, .done), (.emergencyCall, .emergencyCall),
    (.continue, .continue),
  ]
  for (asked, wanted) in expected {
    #expect(traits { $0.returnKeyType = asked }.returnKey == wanted)
  }
  // Stock fills every return key but the plain one in blue.
  #expect(traits { $0.returnKeyType = .default }.returnKey.isAction == false)
  #expect(traits { $0.returnKeyType = .go }.returnKey.isAction)
}

@MainActor
@Test func smartQuotesAreOnUnlessTheFieldRefusesThem() {
  #expect(traits { $0.smartQuotesType = .no }.smartQuotes == false)
  #expect(traits { $0.smartQuotesType = .yes }.smartQuotes)
  #expect(traits { $0.smartQuotesType = .default }.smartQuotes)
}

@MainActor
@Test func theRemainingThreeTraitsArriveAsAskedFor() {
  #expect(traits { $0.isSecureTextEntry = true }.isSecure)
  #expect(traits { $0.enablesReturnKeyAutomatically = true }.enablesReturnKeyAutomatically)
  #expect(traits { $0.autocapitalizationType = .allCharacters }.autocapitalization
    == .allCharacters)
  #expect(traits { $0.autocapitalizationType = .none }.autocapitalization == .none)
  #expect(traits { $0.autocapitalizationType = .words }.autocapitalization == .words)
}
