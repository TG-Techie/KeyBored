// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md Appendix A.103.

import CoreGraphics
import Foundation
import Testing
import UIKit

@testable import KeyBored

@MainActor
private final class Field: TextDocument {
  private var contents = DocumentContents()
  var text: String {
    get { contents.text }
    set { contents.replaceAll(with: newValue) }
  }
  var textBeforeInput: String? { contents.before }
  var traits: DocumentTraits = .unspecified
  func insertText(_ text: String) { contents.insert(text) }
  func deleteBackward() { contents.deleteBackward() }
  func moveCursor(byCharacterOffset offset: Int) { contents.moveCursor(byCharacterOffset: offset) }
}

@MainActor
private func swiping(_ traits: DocumentTraits = .unspecified) -> (KeyboardController, Field) {
  let field = Field()
  field.traits = traits
  let controller = KeyboardController(
    width: 402, lexicon: EnglishLexicon.make(), document: field, autocorrection: { .standard },
    periodShortcut: { false }, smartPunctuation: { true })
  return (controller, field)
}

/// A finger drawn straight from each letter's centre to the next.
@MainActor
private func stroke(_ word: String, on controller: KeyboardController) -> Stroke {
  let centers = word.map { controller.geometry.key(for: $0)!.center }
  var stroke = Stroke(startingAt: centers[0])
  for (from, to) in zip(centers, centers.dropFirst()) {
    for step in 1...10 {
      let t = CGFloat(step) / 10
      stroke.move(to: CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t))
    }
  }
  return stroke
}

@MainActor
@discardableResult
private func swipe(_ word: String, _ controller: KeyboardController) -> Bool {
  controller.handle(stroke(word, on: controller))
}

@MainActor
private func press(_ role: KeyRole, _ controller: KeyboardController) {
  let key = controller.geometry.keys.first { $0.role == role }!
  controller.handle(key, at: key.center, at: .greatestFiniteMagnitude)
}

// MARK: - Decoding

@MainActor
@Test func aStrokeThroughAWordsKeysIsThatWord() {
  let (controller, _) = swiping()
  let geometry = controller.geometry
  let lexicon = EnglishLexicon.make()
  let decoder = StrokeDecoder(
    geometry: geometry, lexicon: lexicon, bands: EnglishLexicon.bands(for: lexicon))!
  for word in [
    "the", "there", "hello", "good", "keyboard", "going", "thanks", "you", "are", "this", "what",
    "put", "as", "we",
  ] {
    #expect(decoder.readings(of: stroke(word, on: controller)).first?.insertion == word)
  }
}

/// The wider measurement, with a finger that misses: the same noise on every letter centre, from
/// a seeded generator, so a change to the score moves a number a test reads. SPEC.md A.103.
@MainActor
@Test func aFingerThatMissesIsStillUsuallyRead() {
  let (controller, _) = swiping()
  let lexicon = EnglishLexicon.make()
  let bands = EnglishLexicon.bands(for: lexicon)
  let decoder = StrokeDecoder(geometry: controller.geometry, lexicon: lexicon, bands: bands)!
  let pitch = controller.geometry.key(for: "w")!.center.x - controller.geometry.key(for: "q")!.center.x
  var seed: UInt64 = 7
  func unit() -> CGFloat {
    seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
    return CGFloat(seed >> 40) / CGFloat(1 << 24) - 0.5
  }
  let common = lexicon.entries.indices.filter {
    bands.band(ofEntry: $0) <= 8 && lexicon.entries[$0].source == .builtin
      && Set(lexicon.entries[$0].tapForm).count > 2
  }
  var first = 0
  var offered = 0
  var tried = 0
  var slowest = Duration.zero
  for index in stride(from: 0, to: common.count, by: max(1, common.count / 200)) {
    let word = lexicon.entries[common[index]].tapForm
    let path = stroke(word, on: controller).points
    // Every point of a leg drifts together, up to half a key any way.
    var drift = CGPoint(x: unit() * pitch, y: unit() * pitch)
    var moved = Stroke(startingAt: CGPoint(x: path[0].x + drift.x, y: path[0].y + drift.y))
    for (i, point) in path.enumerated().dropFirst() {
      if i % 10 == 0 {
        drift = CGPoint(x: unit() * pitch, y: unit() * pitch)
      }
      moved.move(to: CGPoint(x: point.x + drift.x, y: point.y + drift.y))
    }
    var readings: [String] = []
    slowest = max(slowest, ContinuousClock().measure {
      readings = decoder.readings(of: moved).map(\.tapForm)
    })
    tried += 1
    if readings.first == word { first += 1 }
    if readings.contains(word) { offered += 1 }
  }
  print("swipe: \(first) first and \(offered) offered of \(tried); slowest \(slowest)")
  #expect(tried >= 150)
  #expect(Double(first) / Double(tried) > 0.85)
  #expect(Double(offered) / Double(tried) > 0.95)
}

// MARK: - What a swiped word does

@MainActor
@Test func swipedWordsBringTheirOwnSpacesAndCapital() {
  let (controller, field) = swiping()
  swipe("hello", controller)
  swipe("there", controller)
  #expect(field.text == "Hello there")
  press(.space, controller)
  swipe("you", controller)
  #expect(field.text == "Hello there you")
}

@MainActor
@Test func aSwipeCommitsTheWordBeingTapped() {
  let (controller, field) = swiping()
  for letter in "hrllo" {
    let key = controller.geometry.key(for: letter)!
    controller.handle(key, at: key.center)
  }
  swipe("there", controller)
  #expect(field.text == "Hello there")
}

@MainActor
@Test func aLetterTappedAfterASwipeStartsANewWord() {
  let (controller, field) = swiping()
  swipe("hello", controller)
  for letter in "hrllo" {
    let key = controller.geometry.key(for: letter)!
    controller.handle(key, at: key.center)
  }
  #expect(field.text == "Hello hrllo")
  press(.space, controller)
  #expect(field.text == "Hello hello ")
}

@MainActor
@Test func deleteTakesASwipedWordWhole() {
  let (controller, field) = swiping()
  swipe("hello", controller)
  swipe("there", controller)
  press(.delete, controller)
  #expect(field.text == "Hello ")
  press(.delete, controller)
  #expect(field.text == "Hello")
}

@MainActor
@Test func aBubbleAfterASwipeIsThatWordAndASpace() {
  let (controller, field) = swiping()
  swipe("put", controller)
  #expect(field.text == "Put")
  #expect(controller.bar.literal == "Put")
  let other = controller.bar.primary!
  controller.commitBubble(.primary, text: other)
  #expect(field.text == other + " ")
  #expect(controller.bar == .empty)
  swipe("there", controller)
  #expect(field.text == other + " there")
}

@MainActor
@Test func aSpaceLeavesASwipedWordAlone() {
  let (controller, field) = swiping()
  swipe("put", controller)
  press(.space, controller)
  #expect(field.text == "Put ")
  press(.delete, controller)
  #expect(field.text == "Put")
}

@MainActor
@Test func aShiftStruckByHandCapitalizesTheNextSwipe() {
  let (controller, field) = swiping()
  swipe("hello", controller)
  press(.shift, controller)
  swipe("there", controller)
  #expect(field.text == "Hello There")
  #expect(controller.shift == .off)
}

@MainActor
@Test func aPasswordFieldAndAnotherPlaneTakeNoStrokes() {
  let (secure, field) = swiping(DocumentTraits(isSecure: true))
  #expect(!swipe("hello", secure))
  #expect(field.text.isEmpty)

  let (controller, _) = swiping()
  let drawn = stroke("hello", on: controller)
  press(.plane(.numbers), controller)
  #expect(!controller.handle(drawn))
}

@MainActor
@Test func anAddressGetsNoSpaces() {
  let (controller, field) = swiping(DocumentTraits(autocapitalization: .none, bottomRow: .url))
  swipe("hello", controller)
  swipe("there", controller)
  #expect(field.text == "hellothere")
}

@MainActor
@Test func spacesGoAfterWordsAndClosersOnly() {
  for text in ["a", "9", "a.", "a,", "a)", "a\u{2019}"] {
    #expect(KeyboardController.needsSpace(after: text))
  }
  for text in [nil, "", "a ", "(", "a\n", "a/", "@", "\u{201C}"] {
    #expect(!KeyboardController.needsSpace(after: text))
  }
}

// MARK: - The touch layer

@MainActor
private func surface() -> (KeyboardView, KeyboardController, Field) {
  let (controller, field) = swiping()
  let view = KeyboardView(
    frame: CGRect(x: 0, y: 0, width: 402, height: StockMetrics.totalHeight(forWidth: 402)))
  view.barRule = BarRule(clipboard: StubClipboard(hasText: false))
  view.isSwipeEnabled = { true }
  view.onStroke = { controller.handle($0) }
  view.apply(controller)
  return (view, controller, field)
}

@MainActor
@Test func aFingerDrawnAcrossTheKeysTypesAWord() {
  let (view, controller, field) = surface()
  #expect(view.swipeForTesting(through: stroke("hello", on: controller).points))
  #expect(field.text == "Hello")
}

@MainActor
@Test func withTheSwitchOffNothingIsAStroke() {
  let (view, controller, field) = surface()
  view.isSwipeEnabled = { false }
  #expect(!view.swipeForTesting(through: stroke("hello", on: controller).points))
  #expect(field.text.isEmpty)
}

@MainActor
@Test func aFingertipRollingOnOneKeyIsNotAStroke() {
  let (view, controller, _) = surface()
  let center = controller.geometry.key(for: "g")!.center
  #expect(
    !view.swipeForTesting(through: [center, CGPoint(x: center.x + 12, y: center.y + 6)]))
}

@Test func swipingIsOnUntilSomebodyTurnsItOff() {
  #expect(SharedSettings.swipesType(stored: nil))
  #expect(SharedSettings.swipesType(stored: true))
  #expect(!SharedSettings.swipesType(stored: false))
}
