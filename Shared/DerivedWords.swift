// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md Appendix A.76 — what iOS hands a keyboard, what the container app can read
//   that the keyboard cannot, and why the answer is stored rather than asked for twice.
//   PRIVACY.md — this is the only part of the project that writes anything derived from
//   your phone to disk, so that document names these files and how to clear them.

import Foundation

/// Somewhere words come from that is not the bundled English list.
///
/// **One of them today, and it is an enum because a source is a thing a person switches on,
/// counts, rebuilds, empties and exports** — a set of properties that belongs to the kind
/// rather than to the one instance. There were two until the installed-app-names source was stripped out, because it had been
/// read on the simulator and not on a real phone. SPEC.md A.76 keeps the measurement.
public enum WordSource: String, CaseIterable, Sendable {
  /// The words iOS gives every keyboard at each presentation, which on a phone with
  /// contacts includes the names in them. `UILexicon` is the API and the keyboard is the
  /// only process that can ask.
  case systemLexicon

  /// What the row in the app is called. Named for what the words are, not for the API
  /// they came out of: nobody installing a keyboard knows what a supplementary lexicon is.
  public var displayName: String {
    switch self {
    case .systemLexicon: return "Words from iOS"
    }
  }

  /// The sentence under the toggle, stating what the source supplies.
  public var explanation: String {
    switch self {
    case .systemLexicon:
      return "Words iOS gives every keyboard, including names from your contacts."
    }
  }

  /// What has to be granted before this source can be read, and **nothing needs one
  /// today**. See `SourcePermission`, which has no cases for the same reason.
  public var permission: SourcePermission? { nil }

  /// Where an entry from this source says it came from, once it is in the lexicon.
  var entrySource: EntrySource {
    switch self {
    case .systemLexicon: return .systemLexicon
    }
  }
}

/// What a source needs granted before it can be read.
///
/// **It has no cases on purpose.** Neither source needs a permission: iOS hands the
/// lexicon to a keyboard whether it asks or not, and the installed-app list needs no
/// prompt. So "not permitted" is a state this app cannot currently be in, and an
/// uninhabited enum says exactly that — the third state is expressible, and there is no
/// `Bool` sitting in the code answering `true` forever while looking like a check.
///
/// Whoever adds a source that does need one adds the case here, and the row in the app grows
/// a prompt for it: the row's default is on when the permission is held, and a prompt to enable
/// the permission appears when it is not. An in-app haptics toggle once had this shape; it was
/// removed in 0.0.74, when key-press haptics became the OS setting alone, and the shape itself
/// is the point.
public enum SourcePermission: Sendable {}

/// The words one source last yielded, and when that list last changed.
///
/// **`changed` is the last time the words were different, not the last time they were
/// looked at.** The keyboard is handed the system lexicon at every presentation, so a
/// timestamp meaning "last read" would move several times a minute and say nothing. A
/// week-old timestamp here means the list has not changed in a week.
public struct WordList: Sendable, Equatable, Codable {
  /// The words, sorted, with no word twice.
  ///
  /// **A word list is a set of words, and the type is what says so.** iOS hands the same
  /// word over once per entry that carries it, so a person with two contacts sharing a
  /// surname was given that surname twice, and the screen listed it twice. The
  /// sorting has a second job — `DerivedWords.replace` compares one list against the last
  /// one to decide whether anything changed, and iOS is not documented to hand the entries
  /// over in any order, so a reshuffle must not read as a change.
  ///
  /// Both initializers put it in that shape, decoding included, so a file written before
  /// this reads back clean rather than waiting for the keyboard to rewrite it.
  public let words: [String]
  public let changed: Date

  public init(words: [String], changed: Date) {
    self.words = Self.set(of: words)
    self.changed = changed
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    words = Self.set(of: try container.decode([String].self, forKey: .words))
    changed = try container.decode(Date.self, forKey: .changed)
  }

  /// **Case is not folded**, because two spellings of a word are two words to the keyboard:
  /// `Photos` and `photos` insert different text, and A.76 has the entry check that keeps
  /// them apart in the lexicon. Deduplicating them would drop one of them.
  ///
  /// **The order ignores case even though the words do not**, which is what the section
  /// index in the app needs: a plain `sorted()` puts every capitalized word before every
  /// lowercase one, so `Adam`, `adam` and `Zoe` come out `Adam, Zoe, adam` and the letter
  /// A has two sections. The tie-break keeps it a total order, so two spellings of one word
  /// always land the same way round and a reshuffle can never read as a change.
  /// `caseInsensitiveCompare` rather than the localized one for that last reason: the file
  /// is written by the keyboard and read by the app, and an order that moved with the
  /// locale would rewrite the file for nothing.
  static func set(of words: [String]) -> [String] {
    Set(words).sorted { lhs, rhs in
      switch lhs.caseInsensitiveCompare(rhs) {
      case .orderedAscending: return true
      case .orderedDescending: return false
      case .orderedSame: return lhs < rhs
      }
    }
  }

  public var count: Int { words.count }
}

/// What one word source's file holds: everything it last yielded, and the words you took
/// out of them.
///
/// **Two fields rather than one shortened list, because the source is not ours to edit.**
/// iOS hands the keyboard the whole lexicon at every presentation, so a stored list with the
/// removed words simply missing would be refilled on the next appearance and the delete
/// would look like it worked and not have. Keeping what was offered beside what was refused
/// is what makes a removal survive a rebuild.
///
/// **A removal is pruned to what the source is still offering, and that is the property that
/// makes this small.** `DerivedWords.replace` drops any removal the incoming list no longer
/// contains, so `removed` is always a subset of `all` and this file can never hold a name
/// after the contact it came from is deleted. What it records is only which of the words on
/// offer right now you said no to. Without the pruning a removed word would sit here
/// forever, which would be a name outliving its contact and worse than the list it was
/// removed from. `PRIVACY.md` says this in the same terms.
///
/// **The file it decodes was a `WordList` until now and still decodes.** `removed` is read
/// with `decodeIfPresent`, so a list written by an earlier build reads back with nothing
/// removed rather than failing and showing an empty screen until the next presentation.
public struct DerivedList: Sendable, Equatable, Codable {
  /// Everything the source last yielded, including anything you have taken out. Written
  /// under the key `words`, which is what the earlier format called it.
  public let all: [String]

  /// The ones you took out. Always a subset of `all`; see the pruning above.
  public let removed: [String]

  public let changed: Date

  /// What the keyboard predicts from and the app lists: what was offered, less what you
  /// refused. **The one place the subtraction happens**, so a screen and the lexicon cannot
  /// disagree about which words are in.
  public var words: [String] { all.filter { !removed.contains($0) } }

  public var count: Int { words.count }

  public init(all: [String], removed: [String] = [], changed: Date) {
    let offered = WordList.set(of: all)
    self.all = offered
    self.removed = WordList.set(of: removed).filter(offered.contains)
    self.changed = changed
  }

  private enum CodingKeys: String, CodingKey {
    case all = "words"
    case removed
    case changed
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    self.init(
      all: try container.decode([String].self, forKey: .all),
      removed: try container.decodeIfPresent([String].self, forKey: .removed) ?? [],
      changed: try container.decode(Date.self, forKey: .changed),
    )
  }
}

/// The word lists derived from the phone, in a file each inside the shared app group.
///
/// **Derived, and replaced rather than merged.** Each rebuild throws the stored list away
/// and writes what the source says now. A union across presentations would be state
/// nothing could ever clean: a contact you delete would stay in the keyboard's words for
/// good, because no event ever arrives to take it out. The table is derived, so it is
/// never updated in place.
///
/// **A file in the container rather than a key in `SharedSettings`.** That suite carries
/// settings and says so in its own docstring, and a list of your contacts' names is not a
/// setting. Keeping the two apart is what lets `PRIVACY.md` go on saying that nothing
/// about your typing crosses the settings channel while these files are described
/// separately, with their own switch and their own Clear button.
public enum DerivedWords {
  /// Where the lists live, or `nil` when the app group is unreachable — the same real
  /// state `SharedSettings.store` has, and for the same reasons.
  static var directory: URL? {
    FileManager.default
      .containerURL(forSecurityApplicationGroupIdentifier: SharedSettings.appGroupIdentifier)?
      .appendingPathComponent("DerivedWords", isDirectory: true)
  }

  static func file(for source: WordSource) -> URL? {
    directory?.appendingPathComponent("\(source.rawValue).json", isDirectory: false)
  }

  /// What is stored for this source, or `nil` when nothing is — which is not the same as
  /// an empty list, and the app draws the two differently.
  public static func list(for source: WordSource) -> DerivedList? {
    guard let url = file(for: source),
      let data = FileManager.default.contents(atPath: url.path)
    else { return nil }
    return try? JSONDecoder().decode(DerivedList.self, from: data)
  }

  /// Replaces the stored list, and answers whether it was different from what was there.
  ///
  /// **Nothing is written when the words match**, which is what makes `changed` honest and
  /// what keeps a presentation from touching the disk several times a minute for no reason.
  ///
  /// A write that does not land answers `false` and says nothing. Apple's guide gives a
  /// keyboard without Full Access "read-only access to containing app's shared containers",
  /// so this is a state rather than an error: the keyboard still predicts with the words it
  /// was just handed, and the app shows the list it can see. There is nowhere in an
  /// extension to fail loudly to, and the app's own screen is where the absence shows.
  @discardableResult
  public static func replace(_ words: [String], for source: WordSource) -> Bool {
    let existing = list(for: source)
    // Built first, and compared in the shape it will be stored in: the argument is
    // whatever the source handed over, and the list is that sorted with the repeats gone.
    //
    // **The removals are carried over and pruned in the same step.** `DerivedList` keeps
    // only the ones the incoming list still contains, so a word iOS has stopped offering —
    // a contact you deleted — takes its removal with it rather than leaving that name in
    // the file forever.
    let updated = DerivedList(
      all: words, removed: existing?.removed ?? [], changed: Date())
    if let existing, existing.all == updated.all, existing.removed == updated.removed {
      return false
    }
    return write(updated, for: source)
  }

  /// Takes one word out of a source's list and keeps it out.
  ///
  /// **A removal is remembered rather than the word being deleted, because the source is
  /// refilled.** iOS hands the keyboard its whole lexicon at every presentation, so a word
  /// merely dropped from the stored list would be back within seconds; `DerivedList` says
  /// what is stored and what keeps it bounded.
  ///
  /// Does nothing for a word the source is not offering, so a removal cannot be invented
  /// for a word this file never held.
  public static func remove(_ word: String, from source: WordSource) {
    guard let stored = list(for: source), stored.all.contains(word),
      !stored.removed.contains(word)
    else { return }
    write(
      DerivedList(
        all: stored.all, removed: stored.removed + [word], changed: Date()), for: source)
  }

  /// Puts a list on disk, and answers whether it landed.
  ///
  /// A write that does not land answers `false` and says nothing, for the reason given on
  /// `replace(_:for:)`.
  @discardableResult
  private static func write(_ list: DerivedList, for source: WordSource) -> Bool {
    guard let file = file(for: source), let directory,
      let data = try? JSONEncoder().encode(list)
    else { return false }
    try? FileManager.default.createDirectory(
      at: directory, withIntermediateDirectories: true)
    do {
      try data.write(to: file, options: .atomic)
      return true
    } catch {
      return false
    }
  }

  /// Empties the store for one source, leaving no file behind.
  ///
  /// **Separate from rebuilding, and the reason is the disabled case.** With the source
  /// switched on the two do the same thing, so one button would look like enough; with it
  /// switched off, clearing deletes words that nothing will put back, which is exactly when
  /// somebody wants it. Clearing and refreshing are separate actions for that reason.
  public static func clear(_ source: WordSource) {
    guard let file = file(for: source) else { return }
    try? FileManager.default.removeItem(at: file)
  }

  /// Every stored word from every source that is switched on, as lexicon entries.
  ///
  /// This is what the keyboard adds to the bundled English list at load.
  public static func entries() -> [LexiconEntry] {
    WordSource.allCases.filter(SharedSettings.isEnabled).flatMap(entries(for:))
  }

  static func entries(for source: WordSource) -> [LexiconEntry] {
    guard let list = list(for: source) else { return [] }
    return list.words.flatMap { entries(for: $0, source: source.entrySource) }
  }

  /// Turns one word from a source into entries the matcher can hold.
  ///
  /// **A source's word is not always one word.** "Google Maps" is two, and a constellation
  /// cannot span a space, so it goes in as two — each with its own tap form. The tap form
  /// is the letters lowercased, because that is all the matcher ever scores, and the
  /// insertion keeps the capital so that typing `instagram` gives you `Instagram`, exactly
  /// as `dont` gives you `don't`.
  ///
  /// **Runs shorter than two letters are dropped.** A single letter as a whole entry
  /// competes with `a` and `I` for every one-tap word on the bar, which is a lot of harm
  /// for the initial of somebody's middle name.
  static func entries(for word: String, source: EntrySource) -> [LexiconEntry] {
    word.split(whereSeparator: { !$0.isLetter })
      .map(String.init)
      .filter { $0.count > 1 }
      .map { LexiconEntry(tapForm: $0.lowercased(), insertion: $0, source: source) }
  }
}
