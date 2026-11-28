import Foundation

/// A field's contents and where its caret sits, which is the whole of what a
/// `TextDocument` double has to model.
///
/// **Two strings rather than a string and an index.** Every member of `TextDocument` is
/// about one side of the caret or the other — `textBeforeInput` is the left side,
/// `deleteBackward` takes from it, `insertText` adds to it, and `moveCursor` is the only
/// thing that moves characters across — so a pair of strings says exactly that, and an
/// index that has drifted out of the string it indexes is not a state this can be in.
///
/// It is shared by every double in this target because they were all the same four lines
/// before the caret existed, and five private copies of a caret is five places for one of
/// them to be subtly wrong while its suite still passes.
struct DocumentContents {
  private(set) var before = ""
  private(set) var after = ""

  var text: String { before + after }

  /// Replaces the whole field, caret at the end, which is what a host handing the
  /// keyboard a field somebody else has already typed into looks like.
  mutating func replaceAll(with text: String) {
    before = text
    after = ""
  }

  mutating func insert(_ text: String) {
    before.append(text)
  }

  mutating func deleteBackward() {
    if !before.isEmpty { before.removeLast() }
  }

  /// Moves the caret by whole characters, forward for a positive offset, and stops at
  /// either end — a real host clamps the same way rather than reporting a failure.
  mutating func moveCursor(byCharacterOffset offset: Int) {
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
