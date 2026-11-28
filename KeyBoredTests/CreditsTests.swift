// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md A.106 — the credits screen.

import Foundation
import Testing

@testable import KeyBored

/// The licence files are read out of the app bundle the tests are hosted by, which is the product, so
/// a file the build did not carry fails here.
@Test func everyLicenseTextShips() {
  for text in LicenseText.allCases {
    #expect(text.contents.count > 100, "\(text.rawValue) is short")
    #expect(!text.paragraphs.isEmpty)
  }
}

@Test func everyLicenseTextIsShownByACredit() {
  let shown = CreditGroup.all.flatMap(\.credits).flatMap { credit -> [LicenseText] in
    if case .text(let texts) = credit.terms { return texts }
    return []
  }
  #expect(Set(shown) == Set(LicenseText.allCases))
}

/// The copies in the app are the vendored originals, so updating the vendored tree without them fails.
@MainActor
@Test func theVendoredNoticesAreTheOnesShown() throws {
  let vendor = FooterLengthTests.repositoryRoot().appendingPathComponent("Vendor/FluidAudio")
  for (text, path) in [
    (LicenseText.apache, "LICENSE"),
    (.fastcluster, "ThirdPartyLicenses/fastcluster-LICENSE.md"),
  ] {
    let original = try String(contentsOf: vendor.appendingPathComponent(path), encoding: .utf8)
    #expect(text.contents == original)
  }
}

/// The word lists' notices are quoted in the resources' README; the app shows the same words.
@MainActor
@Test func theWordListNoticesAreTheOnesRecorded() throws {
  let readme = try String(
    contentsOf: FooterLengthTests.repositoryRoot()
      .appendingPathComponent("Shared/Resources/README.md"), encoding: .utf8)
  let recorded = words(
    readme.split(separator: "\n").filter { $0.hasPrefix(">") }
      .map { $0.dropFirst() }.joined(separator: " "))
    .replacingOccurrences(of: "MERCHANT- ABILITY", with: "MERCHANTABILITY")
  let shown = words(LicenseText.wordLists.contents)
  // Three quoted blocks, each shown whole; the headings between them are the app's.
  for block in recorded.components(separatedBy: "Copyright 2000").flatMap({
    $0.components(separatedBy: "WordNet 1.6")
  }) {
    #expect(shown.contains(block.trimmingCharacters(in: .whitespaces)))
  }
}

private func words(_ text: String) -> String {
  text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
}

@Test func aLicenseWrapsToTheScreenAndKeepsItsBullets() {
  #expect(
    LicenseText.paragraphs(of: "  One\n  two\n\nThree:\n  * four\n  * five\n")
      == ["One two", "Three:", "* four", "* five"])
}
