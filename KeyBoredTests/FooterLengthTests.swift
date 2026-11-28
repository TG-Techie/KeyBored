// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.

import Foundation
import Testing
import UIKit

@testable import KeyBored

/// **A settings footer may not wrap past two lines, and this is what enforces it.**
///
/// Footers were running two and three times the height of the rows they explained. A mechanical check was added, and footers are written for a
/// human audience. The rewrite made
/// them short; this keeps them short, because the next long paragraph will fail the build
/// rather than reach a device.
///
/// **The budget is measured, not counted in characters.** Each footer is rendered at the
/// footnote text style iOS draws a grouped footer in, across the width a grouped footer has
/// on the phone this project measures on, and the wrapped height is turned into a line count.
/// A character cap would pass a wide word and fail a narrow one; this asks the question a
/// reader's eye asks.
///
/// The width and font were read on 2026-09-16, iPhone 17 Pro, iOS 26.5: the footnote style is
/// 13pt with a 15.5pt line height, and an inset-grouped section on a 402pt screen leaves its
/// footer text about 362pt. The measuring width is held a little under that, so a footer that
/// passes here has margin rather than sitting exactly on the edge.
@MainActor
struct FooterLengthTests {
  /// The inset-grouped footer text width on a 402pt screen, held under the measured ~362pt so
  /// a passing footer is not one wide glyph away from wrapping. See the type comment.
  static let footerWidth: CGFloat = 355
  static let lineBudget = 2

  /// The rendered line count of a footer at the footnote style and the footer width.
  static func lineCount(_ text: String) -> Int {
    let font = UIFont.preferredFont(forTextStyle: .footnote)
    let height = (text as NSString).boundingRect(
      with: CGSize(width: footerWidth, height: .greatestFiniteMagnitude),
      options: [.usesLineFragmentOrigin, .usesFontLeading],
      attributes: [.font: font], context: nil
    ).height
    return Int((height / font.lineHeight).rounded())
  }

  /// Every footer string in the app, labelled: the `SettingsFooter` roster, plus the two
  /// footers that live on their own state types — a dictation status line for every
  /// `DictationState`, and each word source's `explanation`.
  static var allFooters: [(label: String, text: String)] {
    var footers = SettingsFooter.allForTesting

    let model = DictationModel(id: "probe", displayName: "Probe", detail: "for the test")
    let states: [DictationRecorder.DictationState] = [
      .blocked(.fullAccessOff),
      .blocked(.microphoneNotAsked),
      .blocked(.microphoneDenied),
      .blocked(.modelNotDownloaded(model)),
      .blocked(.modelDownloading(model, 0.5)),
      .blocked(.unavailable("No engine")),
      .ready,
      .preparing,
      .listening,
      .finishing,
      .failed("Capture failed"),
    ]
    for state in states {
      footers.append(("guidance:\(state.diagnosticLabel)", state.guidance))
    }

    for source in WordSource.allCases {
      footers.append(("explanation:\(source)", source.explanation))
    }
    for credit in CreditGroup.all.flatMap(\.credits) {
      footers.append(("purpose:\(credit.name)", credit.purpose))
    }
    return footers
  }

  @Test func noFooterWrapsPastTwoLines() {
    for footer in Self.allFooters {
      let lines = Self.lineCount(footer.text)
      #expect(
        lines <= Self.lineBudget,
        """
        Footer "\(footer.label)" wraps to \(lines) lines at \(Int(Self.footerWidth))pt \
        (budget \(Self.lineBudget)). Shorten it in SettingsFooter or on its state type:
        \(footer.text)
        """)
    }
  }

  /// **A footer must come from a named value, never a string literal in a view.** If it could
  /// be inlined, `noFooterWrapsPastTwoLines` could not see it, and the budget would hold only
  /// for the footers somebody remembered to route through `SettingsFooter`. So this reads the
  /// view sources and fails on a string literal inside any `footer:` closure. Comments are
  /// stripped first, because a footer's own comment may quote a word.
  @Test func everyFooterComesFromANamedValue() throws {
    let root = Self.repositoryRoot()
    let files = [
      "KeyBored/ContentView.swift",
      "KeyBored/Dictation/DictationScreen.swift",
      "KeyBored/Dictation/DictationLiveScreen.swift",
      "KeyBored/Dictation/DictationEngineSection.swift",
      "KeyBored/Credits/CreditsScreen.swift",
    ]
    for relative in files {
      let source = try String(contentsOf: root.appendingPathComponent(relative), encoding: .utf8)
      for body in Self.footerClosureBodies(in: source) {
        let code = Self.strippingLineComments(body)
        #expect(
          !code.contains("\""),
          """
          A footer closure in \(relative) contains a string literal. Move the text into \
          SettingsFooter (or the state type it describes) and render Text(that value), so \
          FooterLengthTests measures it:
          \(body.trimmingCharacters(in: .whitespacesAndNewlines))
          """)
      }
    }
  }

  // MARK: - Source scanning

  /// The bodies of every `footer: {` closure in a source string, found by matching braces
  /// from each `footer: {` to its close. The footer closures in this project carry no braces
  /// in their comments, so brace counting on the raw text is safe here.
  static func footerClosureBodies(in source: String) -> [String] {
    let chars = Array(source)
    let marker = Array("footer: {")
    var bodies: [String] = []
    var i = 0
    while i <= chars.count - marker.count {
      if Array(chars[i..<(i + marker.count)]) == marker {
        var depth = 1
        var j = i + marker.count
        let start = j
        while j < chars.count, depth > 0 {
          if chars[j] == "{" { depth += 1 }
          if chars[j] == "}" { depth -= 1 }
          j += 1
        }
        bodies.append(String(chars[start..<max(start, j - 1)]))
        i = j
      } else {
        i += 1
      }
    }
    return bodies
  }

  /// The text with `//` line comments removed, so a comment quoting a word is not mistaken for
  /// a string literal. Naive on purpose: a footer closure has no `//` inside a string.
  static func strippingLineComments(_ text: String) -> String {
    text
      .split(separator: "\n", omittingEmptySubsequences: false)
      .map { line -> String in
        if let range = line.range(of: "//") { return String(line[line.startIndex..<range.lowerBound]) }
        return String(line)
      }
      .joined(separator: "\n")
  }

  /// The repository root, from this test file's path: `.../KeyBored/KeyBoredTests/<this>` has
  /// the repo two levels up.
  static func repositoryRoot(file: StaticString = #filePath) -> URL {
    URL(fileURLWithPath: "\(file)")
      .deletingLastPathComponent()
      .deletingLastPathComponent()
  }
}
