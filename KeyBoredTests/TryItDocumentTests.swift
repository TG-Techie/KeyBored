// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md Appendix A.35 for the report these assertions come from.

import Testing
import UIKit

@testable import KeyBored

/// **The container app types where the caret is.**
///
/// Symptoms seen on the try-it screen: no cursor is drawn, a different part of the text cannot
/// be selected by tapping, and the space bar cannot move the caret. Two of those three were
/// the try-it screen, whose text view was not editable and whose document appended to
/// `textView.text` — so text arrived at the end whatever the selection said, and there was
/// no selection anyway.
///
/// The text view is a real first responder now and the document asks it to insert and
/// delete rather than editing its string. These assert the difference, because "it is
/// editable now" is a property of a line of setup and this is a property of the behaviour.
@MainActor
@Test func theContainerAppTypesWhereTheCaretIs() {
  let textView = UITextView()
  let document = TextViewDocument(textView)
  textView.text = "hello world"

  // Put the caret between "hello" and " world", the way a tap on the text would.
  let caret = textView.position(from: textView.beginningOfDocument, offset: 5)!
  textView.selectedTextRange = textView.textRange(from: caret, to: caret)

  #expect(document.textBeforeInput == "hello", "the matcher would read the whole string")

  document.insertText("X")
  #expect(textView.text == "helloX world", "the character landed at the end, not the caret")

  document.deleteBackward()
  document.deleteBackward()
  #expect(textView.text == "hell world", "delete did not work back from the caret")
}

/// A selection is replaced by what is typed, and the word in progress is read from the
/// selection's leading edge rather than from the end of the document.
@MainActor
@Test func typingOverASelectionReplacesIt() {
  let textView = UITextView()
  let document = TextViewDocument(textView)
  textView.text = "hello world"

  let start = textView.position(from: textView.beginningOfDocument, offset: 6)!
  let end = textView.position(from: textView.beginningOfDocument, offset: 11)!
  textView.selectedTextRange = textView.textRange(from: start, to: end)

  #expect(document.textBeforeInput == "hello ")

  document.insertText("there")
  #expect(textView.text == "hello there")
}

/// The build's own identity comes off the bundle, never out of a constant in Swift.
///
/// The commit is stamped into the app's `Info.plist` by a build phase and the test bundle
/// has no such phase, so `commit` is `nil` here. That is the case worth asserting: it must
/// answer `nil` rather than the word `unknown`, or the settings screen would show a
/// placeholder in the shape of a hash.
@Test func aBuildWithNoStampReportsNoCommitRatherThanAPlaceholder() {
  #expect(BuildInfo.commit == nil)
  #expect(BuildInfo.isFromADirtyTree == false)
}
