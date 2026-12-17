// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.

// References:
//   SPEC.md Appendix A.107.

import CoreGraphics
import Foundation

/// What is on screen where the keys are: the keys, the emoji panel, or the keys typing a search.
///
/// One value, so that a panel and a search both up is not a state the keyboard can be in.
public enum KeyboardFace {
  case keys
  case emoji(EmojiBoard)
  case emojiSearch(EmojiSearch)
}

/// What the panel shows, decided when it opens and not changed while it is up: a section that
/// reordered itself as it was used would move under the finger using it.
@MainActor
public final class EmojiBoard {
  public struct Section {
    public let title: String
    /// Which symbol along the bottom this section is behind.
    public let tab: Tab
    public let items: [Item]
  }

  public enum Tab: Equatable, Sendable {
    case recent
    case category(EmojiCategory)
  }

  public struct Item {
    public let emoji: Emoji
    /// The emoji in the tone it is offered in.
    public var text: String
  }

  public private(set) var sections: [Section]

  /// Stock's own list before it has learned anything, its first two columns read off iOS 26.5, so that
  /// Frequently Used is there to be used on the first day.
  static let unlearned = [
    "\u{1F602}", "\u{2764}\u{FE0F}", "\u{1F60D}", "\u{1F612}", "\u{1F44C}",
    "\u{263A}\u{FE0F}", "\u{1F60A}", "\u{1F618}", "\u{1F62D}", "\u{1F629}",
  ]

  /// What is used most, filled out from `unlearned` until there are as many: the panel's
  /// Frequently Used, and what a search offers before anything is typed, so the two are one list.
  static func frequentlyUsed(_ learned: [String]) -> [String] {
    let unused = unlearned.filter { !learned.contains($0) }
    return learned + unused.prefix(max(0, unlearned.count - learned.count))
  }

  init(catalog: EmojiCatalog, memory: EmojiMemory) {
    let tones = memory.tones()
    func items(_ texts: [String]) -> [Item] {
      texts.compactMap { text in catalog.emoji(for: text).map { Item(emoji: $0, text: text) } }
    }
    var sections: [Section] = []
    if let history = memory.history() {
      sections = [
        Section(title: "Today", tab: .recent, items: items(history.today)),
        Section(
          title: "Frequently Used", tab: .recent,
          items: items(Self.frequentlyUsed(history.frequent))),
      ]
    }
    sections += EmojiCategory.allCases.map { category in
      Section(
        title: category.rawValue, tab: .category(category),
        items: catalog.emoji(in: category).map { Item(emoji: $0, text: tones[$0.text] ?? $0.text) })
    }
    self.sections = sections.filter { !$0.items.isEmpty }
  }

  public var tabs: [Tab] {
    sections.map(\.tab).reduce(into: []) { tabs, tab in if tabs.last != tab { tabs.append(tab) } }
  }

  /// The tones to choose from, the untoned one first, or none.
  public func choices(for emoji: Emoji) -> [String] {
    let drawn = emoji.variants.filter(EmojiGlyph.isOne)
    return drawn.isEmpty ? [] : [emoji.text] + drawn
  }

  /// Offers the emoji in a tone from here on. A history row says what was typed and keeps it.
  func offer(_ text: String, for emoji: Emoji) {
    sections = sections.map { section in
      guard section.tab != .recent else { return section }
      return Section(
        title: section.title, tab: section.tab,
        items: section.items.map { $0.emoji == emoji ? Item(emoji: emoji, text: text) : $0 })
    }
  }
}

/// A search for an emoji: the keys, typing into a query of their own, and what the query finds.
@MainActor
public final class EmojiSearch {
  /// The keyboard that types the query. It is a whole one, so shift, the symbol planes, the
  /// trackpad and the delete are what they always are; its word list is empty, so it corrects and
  /// suggests nothing, and a query is searched for as it was typed.
  let keys: KeyboardController
  private let document = QueryDocument()
  private let catalog: EmojiCatalog
  private let index: EmojiIndex
  private let tones: [String: String]
  private let frequent: [String]

  public private(set) var results: [EmojiBoard.Item] = []

  public var query: String { document.before + document.after }
  /// Where the caret stands in the query.
  public var caret: Int { document.before.count }

  init(catalog: EmojiCatalog, memory: EmojiMemory, like keyboard: KeyboardController) {
    self.catalog = catalog
    index = EmojiIndex(catalog)
    tones = memory.tones()
    // With the history off nothing has been learned, and the list is the one stock starts from.
    frequent = EmojiBoard.frequentlyUsed(memory.history()?.frequent ?? [])
    keys = KeyboardController(
      width: keyboard.geometry.width, lexicon: Lexicon(entries: []), document: document,
      strip: .emojiSearch, skips: NoVerbatimSkips(), autocorrection: { .off }, periodShortcut: { false })
    keys.inputModeKey = keyboard.inputModeKey
    keys.resize(width: keyboard.geometry.width, posture: keyboard.geometry.metrics.posture)
    find()
  }

  /// Before a letter is typed there is nothing to find, so what is used most is offered instead.
  func find() {
    let texts = query.allSatisfy(\.isWhitespace) ? frequent : nil
    results =
      texts?.compactMap { text in
        catalog.emoji(for: text).map { EmojiBoard.Item(emoji: $0, text: text) }
      }
      ?? index.matches(for: query).map {
        EmojiBoard.Item(emoji: $0, text: tones[$0.text] ?? $0.text)
      }
  }

  /// The query, as the field the keys type into.
  private final class QueryDocument: TextDocument {
    private(set) var before = ""
    private(set) var after = ""

    var textBeforeInput: String? { before }
    var textAfterInput: String? { after }
    let traits = DocumentTraits(
      autocapitalization: .none, returnKey: .search, smartQuotes: false)

    func insertText(_ text: String) { before += text }
    func deleteBackward() { _ = before.popLast() }

    func moveCursor(byCharacterOffset offset: Int) {
      for _ in 0..<abs(offset) {
        if offset < 0 {
          guard let character = before.popLast() else { return }
          after.insert(character, at: after.startIndex)
        } else {
          guard !after.isEmpty else { return }
          before.append(after.removeFirst())
        }
      }
    }
  }
}

/// No kept words, and nowhere to keep one.
struct NoVerbatimSkips: VerbatimSkipStore {
  func list() -> WordList? { nil }
  func entries() -> [LexiconEntry] { [] }
  func record(_ word: String) -> Bool { false }
  func remove(_ word: String) {}
  func clear() {}
}
