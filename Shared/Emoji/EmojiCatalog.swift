// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.

// References:
//   Shared/Resources/README.md — where emoji.txt comes from, its format, and its licence.
//   SPEC.md Appendix A.107, and the terms the search matches.

import CoreText
import Foundation
import UIKit

/// One emoji as the panel offers it: without a skin tone, and with the ones it can take.
public struct Emoji: Sendable, Equatable {
  /// What is inserted, untoned.
  public let text: String
  /// Unicode's own short name for it, which is what VoiceOver says.
  public let name: String
  /// The same emoji in each skin tone, or pair of them, in Unicode's order. Empty for most.
  public let variants: [String]

  /// The words people look for it by, and the heading Unicode files it under.
  fileprivate let keywords: String
  fileprivate let subgroup: String

  public static func == (a: Emoji, b: Emoji) -> Bool { a.text == b.text }
}

/// Stock's eight, in stock's order.
public enum EmojiCategory: String, CaseIterable, Sendable {
  case smileys = "Smileys & People"
  case animals = "Animals & Nature"
  case food = "Food & Drink"
  case activity = "Activity"
  case travel = "Travel & Places"
  case objects = "Objects"
  case symbols = "Symbols"
  case flags = "Flags"
}

/// Every emoji this keyboard offers, read once from the bundled list.
public struct EmojiCatalog: Sendable {
  public static let shared = EmojiCatalog(list: EnglishLexicon.text(ofResource: "emoji"))

  /// The newest Unicode emoji every iOS this app runs on can draw; 16.0 arrived in iOS 18.4 and the
  /// app needs 18.7. Anything newer is asked about before it is offered.
  static let alwaysDrawn = 16.0

  private let byCategory: [EmojiCategory: [Emoji]]
  private let byText: [String: Emoji]

  public func emoji(in category: EmojiCategory) -> [Emoji] { byCategory[category] ?? [] }

  /// The emoji a string is, whichever skin tone it is in.
  public func emoji(for text: String) -> Emoji? { byText[text] }

  /// `canDraw` is injected so a test can say what the phone draws rather than inherit it.
  init(list: String, canDraw: (String) -> Bool = EmojiGlyph.isOne) {
    var byCategory: [EmojiCategory: [Emoji]] = [:]
    var byText: [String: Emoji] = [:]
    var category: EmojiCategory?
    var subgroup = ""
    for line in list.split(separator: "\n") {
      switch line.first {
      case "#" where line.hasPrefix("# "): continue
      case "@":
        category = EmojiCategory(rawValue: String(line.dropFirst()))
        precondition(category != nil, "emoji.txt names a category the panel does not have")
      case "+": subgroup = String(line.dropFirst())
      default:
        let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
        guard let category, fields.count == 5, let version = Double(fields[4]) else {
          preconditionFailure("emoji.txt has a line this cannot read: \(line)")
        }
        let text = String(fields[0])
        guard version <= Self.alwaysDrawn || canDraw(text) else { continue }
        let emoji = Emoji(
          text: text, name: String(fields[1]),
          variants: fields[3].split(separator: " ").map(String.init),
          keywords: String(fields[2]), subgroup: subgroup)
        byCategory[category, default: []].append(emoji)
        byText[text] = emoji
        for variant in emoji.variants { byText[variant] = emoji }
      }
    }
    self.byCategory = byCategory
    self.byText = byText
  }

  fileprivate var all: [Emoji] { EmojiCategory.allCases.flatMap { byCategory[$0] ?? [] } }
}

/// What an emoji is found by. Made for one search and dropped with it, because it is most of what the
/// emoji cost to hold.
public struct EmojiIndex: Sendable {
  private let entries: [Indexed]

  public init(_ catalog: EmojiCatalog) {
    entries = catalog.all.map(Indexed.init)
  }

  /// An emoji with the words it answers to, split by how much a match on each one says.
  private struct Indexed: Sendable {
    let emoji: Emoji
    let name: [String]
    let keywords: [String]
    /// What the Unicode standard calls the characters in it, and the heading it is filed under.
    let official: [String]

    init(_ emoji: Emoji) {
      self.emoji = emoji
      name = EmojiIndex.words(of: emoji.name)
      keywords = EmojiIndex.words(of: emoji.keywords)
      let standard = emoji.text.unicodeScalars
        .filter { !Self.isGlue($0) }
        .compactMap(\.properties.name)
        .joined(separator: " ")
      official = EmojiIndex.words(of: standard) + EmojiIndex.words(of: emoji.subgroup)
    }

    /// Joiners, selectors, tones and flag letters, whose names say nothing about the picture: every
    /// flag would answer to "letter".
    private static func isGlue(_ scalar: Unicode.Scalar) -> Bool {
      switch scalar.value {
      case 0x200D, 0xFE0F, 0x20E3, 0x1F3FB...0x1F3FF, 0x1F1E6...0x1F1FF, 0xE0000...0xE007F: return true
      default: return false
      }
    }

    /// How well one word of a query matches, smaller being better, or `nil` when it does not.
    func rank(of word: String) -> Int? {
      // A whole word of a short name beats the same word in a long one: "heart" means the red heart
      // before it means a smiling face with hearts.
      if name.contains(word) { return min(name.count, 20) }
      if keywords.contains(word) { return 21 }
      if name.contains(where: { $0.hasPrefix(word) }) { return 22 }
      if keywords.contains(where: { $0.hasPrefix(word) }) { return 23 }
      if official.contains(where: { $0.hasPrefix(word) }) { return 24 }
      guard word.count > 2 else { return nil }
      let all = [name, keywords, official].joined()
      return all.contains { $0.contains(word) } ? 25 : nil
    }
  }

  /// Every emoji all of the query's words describe, best first and in the panel's order among
  /// equals. The worst-matched word decides, so "red heart" is not won by every red thing.
  public func matches(for query: String) -> [Emoji] {
    let words = Self.words(of: query)
    guard !words.isEmpty else { return [] }
    return entries.enumerated()
      .compactMap { offset, entry -> (rank: Int, offset: Int, emoji: Emoji)? in
        var worst = 0
        for word in words {
          guard let rank = entry.rank(of: word) else { return nil }
          worst = max(worst, rank)
        }
        return (worst, offset, entry.emoji)
      }
      .sorted { ($0.rank, $0.offset) < ($1.rank, $1.offset) }
      .map(\.emoji)
  }

  /// Lowercased, without accents, split at anything that is not a letter or a digit.
  static func words(of text: String) -> [String] {
    text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
      .split { !$0.isLetter && !$0.isNumber }
      .map(String.init)
  }
}

/// Whether this phone has a picture for an emoji.
public enum EmojiGlyph {
  private static let font = UIFont.systemFont(ofSize: 32)
  private static let oneWidth = width(of: "\u{1F600}") ?? 0

  /// One picture as wide as any other. An emoji this iOS is too old for falls back to its parts side
  /// by side, or to a box in some other face. Its glyph count says nothing: some pairs in two skin
  /// tones are drawn from several glyphs over each other.
  public static func isOne(_ text: String) -> Bool {
    guard let width = width(of: text) else { return false }
    return width < oneWidth * 1.5
  }

  /// `nil` when any of it is drawn in a face other than the emoji one.
  private static func width(of text: String) -> Double? {
    let line = CTLineCreateWithAttributedString(
      NSAttributedString(string: text, attributes: [.font: font]))
    for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
      let attributes = CTRunGetAttributes(run) as NSDictionary
      guard let face = attributes[kCTFontAttributeName] as? UIFont,
        face.fontName.contains("AppleColorEmoji")
      else { return nil }
    }
    return CTLineGetTypographicBounds(line, nil, nil, nil)
  }
}
