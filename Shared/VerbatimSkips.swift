// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md Appendix A.81 — what a skip is, what is stored, what is deliberately not,
//   and the protection class this file is written with.
//   https://developer.apple.com/documentation/foundation/nsdata/writingoptions/completefileprotection
//   PRIVACY.md — this is the only thing in the project that writes down a word you typed,
//   so that document has a section naming this file, its switch and its Clear button.

import Foundation

/// The words you correct: kept over the keyboard's own suggestion, remembered, and — when
/// you have turned this on — predicted from so the keyboard stops correcting them.
///
/// **What a correction is.** The left bubble is the run exactly as typed. When there is a
/// prediction on the bar and you tap the left bubble instead, you have looked at what the
/// keyboard offered and said your own spelling stands. The list of those is kept for later features.
///
/// **A correction needs a suggestion to override, and that is why the prediction is part of
/// the condition rather than only the bubble.** With no prediction on the bar the left bubble
/// is the only thing offered, so tapping it says nothing about the keyboard being wrong —
/// there was nothing to be wrong. A tap with nothing to correct is not one. That reading is
/// ours, not a stated rule; `KeyboardController.commitBubble` is where it is applied and it
/// is one condition to change if the wider list is wanted.
///
/// **Why these words reach the prediction now.** A word kept by tapping it was still corrected
/// to the wrong thing when typed again. That was by design until 2026-09-12, when the list was
/// changed to optionally remember the words you correct. So a word you kept is added to the lexicon as an
/// `EntrySource.userAdded` entry, and because the matcher ranks purely by how close your taps
/// landed, typing that word's exact letters is now a zero-distance candidate that wins —
/// the same way a contact's name or a text-replacement expansion wins. `entries()` is the
/// path, `KeyboardController.rebuildLexicon` folds it in, and `EnglishLexicon`/`Predictor`
/// need no change because a word winning is a word being a candidate.
///
/// **This is the only thing in the project that writes down something you typed**, and now
/// the only thing it learns from. Every other file in the app group holds either a setting
/// you chose or something iOS handed the keyboard. `AGENTS.md` says that a change making any
/// line of `PRIVACY.md` untrue is the change to think hardest about, and this was that
/// change: it reaches *The keyboard does not learn*, which `PRIVACY.md` now states with this
/// one exception you turn on yourself. Three things hold, and all three are in the code
/// rather than in a promise:
///
/// 1. **It is off until you turn it on.** `SharedSettings.recordsVerbatimSkips` is `false`
///    when nobody has said, so an update to a build carrying this records nothing and
///    predicts nothing extra for anybody who does not go and ask for it. The one switch gates
///    both: `record(_:)` asks it before it writes, and `entries()` asks it before it hands a
///    word to the matcher, so off means nothing is written and nothing is learned.
/// 2. **What it learns is only the words you corrected, and nothing about how you type.** It
///    adds those exact words as candidates; it keeps no count of how often you type a word
///    and no model of your writing, so the keyboard still does not rank by your history.
///    *The keyboard does not learn*, in `PRIVACY.md`, is now "does not learn, except the
///    words you correct, when you ask it to".
/// 3. **It is a set of words and carries no times and no counts.** A per-correction
///    timestamp would be a record of when you typed and a count a record of how often; the
///    list of distinct words is what is kept, and neither of those does any more work.
///    `WordList` is the shape, and it is the shape the word sources already use.
///
/// **A protocol for the same reason `PasteCacheStore` is one**: the controller decides what
/// a bubble tap means and knows nothing about files, and the test bundle has no app group to
/// write into.
public protocol VerbatimSkipStore: Sendable {
  /// What is stored, or `nil` when nothing is — which is not the same as an empty list, and
  /// the app draws the two differently.
  func list() -> WordList?

  /// The kept words as lexicon entries the matcher can hold, or empty when the feature is
  /// off. This is the one path by which a corrected word reaches the prediction; the type
  /// docstring's point 1 is why it asks the switch here as well as in `record(_:)`.
  func entries() -> [LexiconEntry]

  /// Adds one word, and answers whether the stored list changed.
  @discardableResult
  func record(_ word: String) -> Bool

  /// Takes one word back out.
  ///
  /// **Not the same as it never having been saved**, and nothing pretends otherwise: skip
  /// the word again and it is saved again. There is nothing to remember and nowhere to
  /// remember it, because nothing regenerates this list — a word is here because somebody
  /// pressed it, so removing it leaves no gap for a rebuild to fill. Entries can be removed as well as viewed.
  func remove(_ word: String)

  /// Empties the store, leaving no file behind.
  func clear()
}

/// The real one: a file in the app group, readable only while the device is unlocked.
public struct SharedVerbatimSkipStore: VerbatimSkipStore {
  public init() {}

  /// How many distinct words are kept.
  ///
  /// **Reaching it stops the recording rather than dropping the oldest word**, because
  /// dropping the oldest needs an order, and an order is the recency information point 3
  /// above says this file does not keep. A full list is a state the app's screen shows and a
  /// Clear empties; a list quietly forgetting its oldest entries is a state nobody can see.
  public static let capacity = 1_000

  /// Where the list lives, or `nil` when the app group is unreachable — the same real state
  /// `SharedSettings.store` and `DerivedWords.directory` have, and for the same reasons.
  static var file: URL? {
    FileManager.default
      .containerURL(forSecurityApplicationGroupIdentifier: SharedSettings.appGroupIdentifier)?
      .appendingPathComponent("VerbatimSkips.json", isDirectory: false)
  }

  /// A read can fail because the device is locked as well as because there is no file; see
  /// `record(_:)`, which is the one caller that has to tell those apart.
  public func list() -> WordList? {
    guard let file = Self.file, let data = FileManager.default.contents(atPath: file.path)
    else { return nil }
    return try? JSONDecoder().decode(WordList.self, from: data)
  }

  /// **Gated by the same switch as `record(_:)`, so off is off for both halves.** With the
  /// feature off this is empty and the keyboard predicts exactly as it did before the word
  /// was ever kept. `DerivedWords.entries(for:source:)` is reused rather than duplicated: it
  /// is the one place a word becomes entries, so a kept "Google Maps" splits into two, a
  /// single letter is dropped, and the tap form is the letters lowercased while the insertion
  /// keeps your spelling — the same rules every other source obeys. The source is
  /// `.userAdded`, which is the tag the lexicon already carried for a word a person supplied.
  public func entries() -> [LexiconEntry] {
    guard SharedSettings.recordsVerbatimSkips, let words = list()?.words else { return [] }
    return words.flatMap { DerivedWords.entries(for: $0, source: .userAdded) }
  }

  /// **A word already in the list is not a change**, so a word you keep on skipping costs
  /// one write rather than one per skip, and `changed` goes on meaning what it means for the
  /// word sources: the last time the words were different.
  ///
  /// **A read that failed must never become a write.** The file is written with
  /// `.completeFileProtection`, so a read while the device is locked answers `nil` — the
  /// same answer as no file at all, and treating the two alike would replace the whole list
  /// with the one word just typed. So the file's existence is asked separately from its
  /// contents: a file that is there and did not decode leaves this call doing nothing.
  /// `FileManager.fileExists` reads the directory entry rather than the file, so it answers
  /// when the contents will not.
  ///
  /// **The strictest protection class, and the failure it can cause is the harmless one.**
  /// `.completeFileProtection` is Apple's "the file is accessible only while the device is
  /// unlocked". `PasteCache` uses the weaker `.completeFileProtectionUnlessOpen` because a
  /// copy can happen while the phone is locked and its note has to be writable then; nothing
  /// here is written except in response to a tap on this keyboard. **Whether a custom
  /// keyboard can be presented while the device is locked has not been measured here**, so
  /// this does not claim the case cannot arise. It claims that if it does, the write fails
  /// and a skip goes unrecorded, which is the direction that loses a word off a list and
  /// nothing else.
  @discardableResult
  public func record(_ word: String) -> Bool {
    guard SharedSettings.recordsVerbatimSkips else { return false }
    guard !word.isEmpty, let file = Self.file else { return false }
    let stored = list()
    if stored == nil, FileManager.default.fileExists(atPath: file.path) { return false }
    var words = stored?.words ?? []
    guard !words.contains(word), words.count < Self.capacity else { return false }
    words.append(word)
    guard let data = try? JSONEncoder().encode(WordList(words: words, changed: Date()))
    else { return false }
    do {
      try data.write(to: file, options: [.atomic, .completeFileProtection])
      return true
    } catch {
      return false
    }
  }

  /// **The last word out deletes the file rather than leaving an empty list**, so that
  /// removing them one at a time and pressing Clear leave the store in the same state. An
  /// empty list and no list are drawn differently by the app, and there is no reason for
  /// which route you took to be one of them.
  public func remove(_ word: String) {
    guard let stored = list(), stored.words.contains(word), let file = Self.file else {
      return
    }
    let kept = stored.words.filter { $0 != word }
    guard !kept.isEmpty else {
      clear()
      return
    }
    guard let data = try? JSONEncoder().encode(WordList(words: kept, changed: Date()))
    else { return }
    try? data.write(to: file, options: [.atomic, .completeFileProtection])
  }

  /// **Separate from the switch, for the reason `DerivedWords.clear` is separate from one**:
  /// switching the recording off stops the list growing and leaves what is in it, and
  /// somebody who switches it off is usually the person who then wants it gone.
  public func clear() {
    guard let file = Self.file else { return }
    try? FileManager.default.removeItem(at: file)
  }
}
