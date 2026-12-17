// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md Appendix A.107.

import CoreText
import Foundation
import Testing
import UIKit

@testable import KeyBored

// MARK: - The list

private let list = EnglishLexicon.text(ofResource: "emoji")

@Test func everyUnicodeEmojiIsInTheList() {
  let everything = EmojiCatalog(list: list, canDraw: { _ in true })
  let all = EmojiCategory.allCases.flatMap(everything.emoji(in:))
  // Unicode 17.0's fully-qualified count, which emoji-test.txt states.
  #expect(all.count + all.map(\.variants.count).reduce(0, +) == 3944)
  #expect(EmojiCategory.allCases.allSatisfy { !everything.emoji(in: $0).isEmpty })
  #expect(everything.emoji(for: "\u{1F44D}\u{1F3FD}")?.text == "\u{1F44D}")
  // A pair whose tones differ is spelled with a joiner its untoned form does not have.
  #expect(everything.emoji(for: "\u{1FAF1}\u{1F3FB}\u{200D}\u{1FAF2}\u{1F3FF}")?.name == "handshake")
}

@Test func anEmojiThisPhoneCannotDrawIsNotOffered() {
  let old = EmojiCatalog(list: list, canDraw: { _ in false })
  #expect(old.emoji(for: "\u{1F600}") != nil)
  let new = EmojiCatalog(list: list, canDraw: { _ in true })
  let offered = { (catalog: EmojiCatalog) in
    EmojiCategory.allCases.map { catalog.emoji(in: $0).count }.reduce(0, +)
  }
  #expect(offered(old) < offered(new))
}

@Test func onePictureIsToldFromTwo() {
  #expect(EmojiGlyph.isOne("\u{1F600}"))
  #expect(EmojiGlyph.isOne("\u{1F469}\u{1F3FD}\u{200D}\u{1F680}"))
  #expect(!EmojiGlyph.isOne("\u{1F600}\u{1F600}"))
  #expect(!EmojiGlyph.isOne("a"))
  // Not assigned to anything.
  #expect(!EmojiGlyph.isOne("\u{1FC00}"))
}

// MARK: - Search

@Suite struct EmojiSearchWords {
  let index = EmojiIndex(EmojiCatalog(list: list, canDraw: { _ in true }))
  func first(_ query: String) -> String? { index.matches(for: query).first?.text }
  func finds(_ query: String, _ emoji: String) -> Bool {
    index.matches(for: query).contains { $0.text == emoji }
  }

  @Test func theWordsPeopleUseFindIt() {
    #expect(finds("lol", "\u{1F602}"))
    #expect(first("pizza") == "\u{1F355}")
    #expect(first("red heart") == "\u{2764}\u{FE0F}")
    #expect(finds("piz", "\u{1F355}"))
    #expect(finds("PIZZA", "\u{1F355}"))
    #expect(finds("curacao", "\u{1F1E8}\u{1F1FC}"))
  }

  /// The official terms the Unicode standard uses are included as search terms.
  @Test func theStandardsOwnNamesFindIt() {
    // The character's name is PERSON WITH FOLDED HANDS and the short name is not.
    #expect(finds("person with folded", "\u{1F64F}"))
    // HAPPY PERSON RAISING ONE HAND.
    #expect(finds("raising one hand", "\u{1F64B}"))
  }

  @Test func everyWordOfAQueryCounts() {
    #expect(!finds("red heart", "\u{1F534}"))
    #expect(index.matches(for: "zzzz").isEmpty)
    #expect(index.matches(for: "  ").isEmpty)
  }

  @Test func aFlagIsNotFoundByTheLettersItIsSpelledWith() {
    #expect(!finds("regional", "\u{1F1EB}\u{1F1F7}"))
    #expect(finds("france", "\u{1F1EB}\u{1F1F7}"))
  }
}

// MARK: - What is remembered

private let noon = Date(timeIntervalSince1970: 1_795_000_000)
private func later(days: Int) -> Date {
  Calendar.current.date(byAdding: .day, value: days, to: noon)!
}

@Suite struct EmojiUseTests {
  @Test func todayIsTodayAndFrequentIsSixtyDays() {
    var use = EmojiUse()
    for _ in 0..<3 { use.add("A", on: noon) }
    use.add("B", on: later(days: 1))
    #expect(use.today(asOf: later(days: 1)) == ["B"])
    #expect(use.frequent(asOf: later(days: 1)) == ["A", "B"])
    #expect(use.today(asOf: later(days: 2)).isEmpty)
    #expect(use.frequent(asOf: later(days: 59)) == ["A", "B"])
    #expect(use.frequent(asOf: later(days: 60)) == ["B"])
  }

  @Test func whatIsOldIsForgottenAndNotOnlyHidden() {
    var use = EmojiUse()
    use.add("A", on: noon)
    use.add("B", on: later(days: 60))
    #expect(use.days.flatMap(\.counts).map(\.emoji) == ["B"])
  }

  @Test func theMoreRecentComesFirstAmongEquals() {
    var use = EmojiUse()
    for emoji in ["A", "B", "A", "B", "C"] { use.add(emoji, on: noon) }
    #expect(use.today(asOf: noon) == ["B", "A", "C"])
  }

  @Test func aClearIsObeyedOnceAndLeavesTheTones() {
    var use = EmojiUse()
    use.tones = ["A": "A1"]
    use.add("A", on: noon)
    use.obey(clear: noon)
    #expect(use.days.isEmpty)
    #expect(use.tones == ["A": "A1"])
    use.add("B", on: noon)
    use.obey(clear: noon)
    #expect(use.today(asOf: noon) == ["B"])
  }

  @Test func aFileThatCannotBeReadIsNotWrittenOver() throws {
    let file = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString).appendingPathComponent("use.json")
    let storage = FileEmojiUseStorage(file: file)
    guard case .use(let empty) = storage.load() else {
      Issue.record("a file that is not there is an empty history")
      return
    }
    #expect(empty == EmojiUse())
    var use = EmojiUse()
    use.add("A", on: noon)
    storage.save(use)
    guard case .use(let read) = storage.load() else {
      Issue.record("what was saved was not read")
      return
    }
    #expect(read == use)
    try Data("not json".utf8).write(to: file)
    guard case .unreadable = storage.load() else {
      Issue.record("an unreadable file was read as a history")
      return
    }
  }
}

@MainActor
private func memory(
  _ storage: MemoryEmojiUseStorage = MemoryEmojiUseStorage(), keeps: Bool = true,
  cleared: Date? = nil,
) -> EmojiMemory {
  EmojiMemory(
    storage: storage, keepsHistory: { keeps }, clearedAt: { cleared }, now: { noon })
}

@Test func theHistoryIsOnUntilSomebodyTurnsItOff() {
  #expect(SharedSettings.keepsEmojiHistory(stored: nil))
  #expect(!SharedSettings.keepsEmojiHistory(stored: false))
}

@MainActor @Test func switchedOffNothingIsCountedOrShown() {
  let storage = MemoryEmojiUseStorage()
  let off = memory(storage, keeps: false)
  off.used("\u{1F600}")
  #expect(storage.use.days.isEmpty)
  let board = EmojiBoard(catalog: .shared, memory: off)
  #expect(board.sections.map(\.title) == EmojiCategory.allCases.map(\.rawValue))
}

@MainActor @Test func theBoardOpensOnTodayThenFrequentlyUsed() {
  let memory = memory()
  memory.used("\u{1F980}")
  let board = EmojiBoard(catalog: .shared, memory: memory)
  #expect(board.sections.prefix(2).map(\.title) == ["Today", "Frequently Used"])
  #expect(board.sections[0].items.map(\.text) == ["\u{1F980}"])
  #expect(board.sections[1].items.first?.text == "\u{1F980}")
  #expect(board.sections[1].items.count == EmojiBoard.unlearned.count)
  // The two are behind one symbol.
  #expect(board.tabs.count == 1 + EmojiCategory.allCases.count)
}

@MainActor @Test func theBoardDoesNotMoveWhileItIsUp() {
  let memory = memory()
  let board = EmojiBoard(catalog: .shared, memory: memory)
  let before = board.sections.map { $0.items.map(\.text) }
  memory.used("\u{1F980}")
  #expect(board.sections.map { $0.items.map(\.text) } == before)
}

@MainActor @Test func everyUnlearnedEmojiIsInTheCatalog() {
  for text in EmojiBoard.unlearned { #expect(EmojiCatalog.shared.emoji(for: text) != nil) }
}

// MARK: - The keyboard

private final class Field: TextDocument {
  var contents = DocumentContents()
  var traits: DocumentTraits = .unspecified
  var textBeforeInput: String? { contents.before }
  func insertText(_ text: String) { contents.insert(text) }
  func deleteBackward() { contents.deleteBackward() }
  func moveCursor(byCharacterOffset offset: Int) {
    contents.moveCursor(byCharacterOffset: offset)
  }
}

@MainActor
private struct Keyboard {
  let field = Field()
  let storage = MemoryEmojiUseStorage()
  let controller: KeyboardController

  init(lexicon: [String] = ["hello"], traits: DocumentTraits = .unspecified) {
    field.traits = traits
    controller = KeyboardController(
      width: 402, lexicon: Lexicon(entries: lexicon.map { LexiconEntry(tapForm: $0) }),
      document: field, skips: NoVerbatimSkips(), emojiMemory: memory(storage),
      autocorrection: { .standard }, periodShortcut: { false })
    controller.inputModeKey = .emoji
  }

  func strike(_ role: KeyRole) {
    let key = controller.keysOnScreen.geometry.keys.first { $0.role == role }!
    controller.handle(key, at: key.center)
  }

  func type(_ text: String) { for letter in text { strike(.letter(letter)) } }

  var search: EmojiSearch? {
    if case .emojiSearch(let search) = controller.face { return search }
    return nil
  }
}

@MainActor @Test func theSmileyOpensThePanelAndLettersCloseIt() {
  let keyboard = Keyboard()
  keyboard.strike(.emoji)
  guard case .emoji = keyboard.controller.face else {
    Issue.record("the smiley did not open the panel")
    return
  }
  #expect(keyboard.controller.heightOverTheKeys > 0)
  keyboard.controller.closeEmoji()
  guard case .keys = keyboard.controller.face else {
    Issue.record("the letters did not come back")
    return
  }
  #expect(keyboard.controller.heightOverTheKeys == 0)
  #expect(keyboard.controller.plane == .letters)
}

@MainActor @Test func aFreshPresentationIsTheKeys() {
  let keyboard = Keyboard()
  keyboard.strike(.emoji)
  keyboard.controller.didPresent()
  guard case .keys = keyboard.controller.face else {
    Issue.record("the panel outlived the presentation it was opened in")
    return
  }
}

/// An emoji is a boundary, so the word in front of it gets the correction a space would have given it.
@MainActor @Test func anEmojiEndsTheWordInFrontOfIt() {
  let keyboard = Keyboard()
  keyboard.type("hrllo")
  keyboard.strike(.emoji)
  keyboard.controller.insertEmoji("\u{1F600}")
  #expect(keyboard.field.contents.before == "Hello\u{1F600}")
  #expect(keyboard.storage.use.today(asOf: noon) == ["\u{1F600}"])
  keyboard.controller.deleteBackward()
  #expect(keyboard.field.contents.before == "Hello")
}

@MainActor @Test func nothingIsCountedInASecureField() {
  let keyboard = Keyboard(traits: DocumentTraits(isSecure: true))
  keyboard.controller.insertEmoji("\u{1F600}")
  #expect(keyboard.field.contents.before == "\u{1F600}")
  #expect(keyboard.storage.use.days.isEmpty)
}

@MainActor @Test func aSearchTypesIntoItselfAndReturnTakesTheBest() {
  let keyboard = Keyboard()
  keyboard.strike(.emoji)
  keyboard.controller.searchEmoji()
  keyboard.type("pizza")
  #expect(keyboard.search?.query == "pizza")
  #expect(keyboard.search?.results.first?.text == "\u{1F355}")
  #expect(keyboard.field.contents.before.isEmpty)
  #expect(!keyboard.controller.readsStrokes)

  keyboard.strike(.delete)
  #expect(keyboard.search?.query == "pizz")
  keyboard.strike(.newline)
  #expect(keyboard.field.contents.before == "\u{1F355}")
  guard case .keys = keyboard.controller.face else {
    Issue.record("the search did not give the letters back")
    return
  }
}

@MainActor @Test func aSearchIsTypedAsItIsStruck() {
  let keyboard = Keyboard()
  keyboard.controller.searchEmoji()
  keyboard.type("hrllo")
  keyboard.strike(.space)
  #expect(keyboard.search?.query == "hrllo ")
}

@MainActor @Test func theSmileyLeavesASearchForThePanel() {
  let keyboard = Keyboard()
  keyboard.controller.searchEmoji()
  keyboard.strike(.emoji)
  guard case .emoji = keyboard.controller.face else {
    Issue.record("the search did not go back to the panel")
    return
  }
}

@MainActor @Test func aToneIsInsertedAndOfferedFromThenOn() {
  let keyboard = Keyboard()
  let thumb = EmojiCatalog.shared.emoji(for: "\u{1F44D}")!
  keyboard.strike(.emoji)
  guard case .emoji(let board) = keyboard.controller.face else { return }
  #expect(board.choices(for: thumb).count == 6)
  keyboard.controller.insertEmoji("\u{1F44D}\u{1F3FD}", choosingToneFor: thumb)
  #expect(keyboard.field.contents.before == "\u{1F44D}\u{1F3FD}")
  let offered = { (board: EmojiBoard) in
    board.sections.last { $0.tab == .category(.smileys) }?.items
      .first { $0.emoji == thumb }?.text
  }
  #expect(offered(board) == "\u{1F44D}\u{1F3FD}")
  #expect(
    offered(EmojiBoard(catalog: .shared, memory: memory(keyboard.storage)))
      == "\u{1F44D}\u{1F3FD}")
}

// MARK: - The view

@MainActor private func view(for keyboard: Keyboard) -> KeyboardView {
  let metrics = keyboard.controller.geometry.metrics
  let view = KeyboardView(
    frame: CGRect(
      x: 0, y: 0, width: 402,
      height: metrics.totalHeight + keyboard.controller.heightOverTheKeys))
  view.barRule = BarRule(clipboard: StubClipboard(hasText: false))
  view.wireEmoji(to: keyboard.controller)
  view.apply(keyboard.controller)
  view.layoutIfNeeded()
  return view
}

@MainActor @Test func thePanelTakesEveryTouchOnTheKeyboard() {
  let keyboard = Keyboard()
  keyboard.strike(.emoji)
  let view = view(for: keyboard)
  let panel = view.emojiPanelForTesting
  #expect(panel != nil)
  for x in stride(from: CGFloat(2), to: 402, by: 20) {
    for y in stride(from: CGFloat(2), to: view.bounds.height, by: 10) {
      let hit = view.hitTest(CGPoint(x: x, y: y), with: nil)
      #expect(hit != nil && panel.map { hit!.isDescendant(of: $0) } == true)
    }
  }
  keyboard.controller.closeEmoji()
  view.apply(keyboard.controller)
  #expect(view.emojiPanelForTesting == nil)
  #expect(view.hitTest(CGPoint(x: 100, y: 100), with: nil) === view)
}

/// A dictation has the strip wherever the strip is, so its controls are there over the emoji too.
@MainActor @Test func aDictationKeepsTheStripOverThePanel() {
  let keyboard = Keyboard()
  keyboard.strike(.emoji)
  let view = view(for: keyboard)
  view.dictation = DictationStatus(microphone: .on, dictation: .live(model: nil))
  view.setNeedsLayout()
  view.layoutIfNeeded()
  #expect(view.hitTest(CGPoint(x: 100, y: 10), with: nil) === view)
  #expect(view.dictationBarTextForTesting != nil)
}

/// Before a letter is typed the search offers the panel's Frequently Used, which is never empty:
/// on 0.0.107 a phone that had learned nothing showed an empty row there.
@MainActor @Test func anEmptySearchOffersThePanelsFrequentlyUsed() throws {
  let fresh = Keyboard()
  fresh.strike(.emoji)
  guard case .emoji(let board) = fresh.controller.face else {
    Issue.record("the smiley did not open the panel")
    return
  }
  let frequentlyUsed = try #require(board.sections.first { $0.title == "Frequently Used" })
  fresh.controller.searchEmoji()
  #expect(fresh.search?.results.map(\.text) == frequentlyUsed.items.map(\.text))
  #expect(fresh.search?.results.map(\.text) == EmojiBoard.unlearned)

  let used = Keyboard()
  used.controller.insertEmoji("\u{1F980}")
  used.controller.searchEmoji()
  #expect(used.search?.results.first?.text == "\u{1F980}")
  #expect(used.search?.results.count == EmojiBoard.unlearned.count)

  let off = EmojiSearch(
    catalog: .shared, memory: memory(keeps: false), like: fresh.controller)
  #expect(off.results.map(\.text) == EmojiBoard.unlearned)
}

@MainActor @Test func theSearchStripShowsWhatIsFound() {
  let keyboard = Keyboard()
  keyboard.controller.searchEmoji()
  keyboard.type("pizza")
  let view = view(for: keyboard)
  #expect(view.emojiStripForTesting?.itemsForTesting.first == "\u{1F355}")
  #expect(view.emojiPanelForTesting == nil)
}

/// Stock's search keeps the emoji keyboard's height: the field where the panel's pill was, its
/// results under it, and the keys below those. SPEC.md A.107.
@MainActor @Test func aSearchIsAsTallAsThePanelWithTheFieldWhereThePillWas() throws {
  let keyboard = Keyboard()
  keyboard.strike(.emoji)
  let panelHeight = keyboard.controller.heightOverTheKeys
  keyboard.controller.searchEmoji()
  #expect(keyboard.controller.heightOverTheKeys == panelHeight)
  #expect(panelHeight > 0)

  let view = view(for: keyboard)
  let strip = try #require(view.emojiStripForTesting)
  let panel = EmojiPanelMetrics(keyboard.controller.geometry.metrics)
  #expect(strip.fieldFrameForTesting == panel.searchFrame)
  let results = strip.resultsForTesting.frame
  let firstRowTop = keyboard.controller.keysOnScreen.geometry.keys.map(\.frame.minY).min()!
  #expect(results.minY >= strip.fieldFrameForTesting.maxY)
  #expect(results.maxY <= firstRowTop)
  #expect(results.height >= 40)
  #expect(firstRowTop == keyboard.controller.geometry.metrics.barHeight + panelHeight)
  #expect(strip.frame.maxY == firstRowTop)
}

/// iOS 26 blurs what sits under a scroll view's edge, which on a phone smeared the section titles
/// along the top of the grid.
@available(iOS 26, *)
@MainActor @Test func theEmojiDoNotBlurAtTheirEdges() throws {
  let keyboard = Keyboard()
  keyboard.strike(.emoji)
  let grid = try #require(view(for: keyboard).emojiPanelForTesting?.gridForTesting)
  keyboard.controller.searchEmoji()
  let results = try #require(view(for: keyboard).emojiStripForTesting?.resultsForTesting)
  for scroll in [grid, results] as [UIScrollView] {
    for effect in [
      scroll.topEdgeEffect, scroll.leftEdgeEffect, scroll.bottomEdgeEffect, scroll.rightEdgeEffect,
    ] {
      #expect(effect.isHidden)
    }
  }
}

// MARK: - Drawing

@MainActor @Test func anEmojiIsDrawnTheSameFromItsOwnFileAsFromTheSystem() throws {
  let own = EmojiArtist()
  let system = EmojiArtist(open: { CTFontCreateWithName("AppleColorEmoji" as CFString, $0, nil) })
  let size = CGSize(width: 42, height: 40)
  #expect(EmojiArtist.openFontFile(size: 96) != nil)
  for text in ["\u{1F600}", "\u{1F44D}\u{1F3FD}", "\u{1F469}\u{200D}\u{1F680}", "\u{1F1EB}\u{1F1F7}"] {
    let a = try #require(own.picture(of: text, pointSize: 31, size: size, scale: 3))
    let b = try #require(system.picture(of: text, pointSize: 31, size: size, scale: 3))
    #expect(a.dataProvider?.data == b.dataProvider?.data)
    let bytes = try #require(a.dataProvider?.data as Data?)
    #expect(bytes.contains { $0 != 0 })
  }
}

@MainActor @Test func anEmojiIsStillDrawnWhenTheFontFileCannotBeOpened() throws {
  let artist = EmojiArtist(open: { _ in nil })
  let picture = try #require(
    artist.picture(of: "\u{1F600}", pointSize: 31, size: CGSize(width: 42, height: 40), scale: 3))
  let bytes = try #require(picture.dataProvider?.data as Data?)
  #expect(bytes.contains { $0 != 0 })
}

/// The whole list, drawn through one artist, without the process keeping it.
@MainActor @Test func drawingEveryEmojiDoesNotKeepThem() throws {
  let artist = EmojiArtist()
  let before = try #require(MemoryBudget.footprint)
  for emoji in EmojiCategory.allCases.flatMap(EmojiCatalog.shared.emoji(in:)) {
    autoreleasepool {
      _ = artist.picture(
        of: emoji.text, pointSize: 34, size: CGSize(width: 42, height: 40), scale: 3)
    }
  }
  let grown = Int64(try #require(MemoryBudget.footprint)) - Int64(before)
  // 220 MB when the system's font draws them.
  #expect(grown < 60 * 1_048_576, "grew by \(grown / 1_048_576) MB")
}
