// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md section 6 for the bubble assignment and the commit rule.

import CoreGraphics

/// The three bubbles above the keyboard.
///
/// Left is exactly what was typed, middle is the prediction, right is the runner-up.
/// SPEC.md section 6.1.
///
/// `literal` is always present because it is derivable from the taps alone. The other
/// two are optional, because a short or unusual tap sequence honestly leaves fewer
/// than two words to offer, and an empty slot is better than a filled one that means
/// nothing.
/// Which of the three bubbles a person meant, by what it says rather than by where it sits.
///
/// **The slot is a meaning and not an index, because one of the three now has a consequence
/// the other two do not.** Tapping the left bubble is a person saying the keyboard was wrong
/// and their own spelling stands, which is the only thing in this project that is written
/// down — `VerbatimSkips` is where, and `PRIVACY.md` says so. An `Int` travelling from the
/// view to the controller would let that consequence be attached to the wrong bubble by a
/// slip that compiles; a case cannot be off by one.
///
/// The names are `CandidateBar`'s own field names, so there is one vocabulary for the three
/// slots rather than a second one that has to be kept in step with it.
public enum BubbleSlot: Int, CaseIterable, Sendable {
  /// Exactly what the taps spell, which is what the keyboard would type if it predicted
  /// nothing at all.
  case literal = 0
  /// The prediction.
  case primary = 1
  /// The runner-up.
  case secondary = 2
}

/// Which slot a word boundary applies. Two of the three and not `BubbleSlot`, because the
/// runner-up is offered and never taken: a value that could name it would let the boundary
/// commit a word the bar shows as second best, and nothing here means that.
public enum TakenSlot: Sendable, Equatable {
  /// The boundary keeps what was typed. Nothing on the bar is lit.
  case literal
  /// The boundary replaces the word with the middle slot, which is lit.
  case primary

  public var slot: BubbleSlot {
    switch self {
    case .literal: return .literal
    case .primary: return .primary
    }
  }
}

/// The three slots and which of them a boundary takes.
///
/// **The fourth field is the reason this type exists in this form, and it is invariant
/// I12.** Until 2026-09-10 the bar and the commit rule were two functions with two
/// rankings under them: the bar showed the best reading of the taps, edits and all, and the
/// boundary committed the best edit-free reading under the slack rule, so `URLs` showed
/// `Burls | Curls` while a space committed `Irks`, a word on no bubble.
/// The bar and the boundary must never disagree, so they share one place in the code.
/// Now one `Predictor.resolve` fills the slots and names the one a boundary
/// takes, in the same value, from the same ranking; the commit is read off `takes`, and the
/// view lights it. "The bar and the space disagree" is not a state this type can hold.
/// SPEC.md section 8, I12, and Appendix A.86 for how stock draws the same fact.
public struct CandidateBar: Sendable, Equatable {
  public let literal: String
  public let primary: String?
  public let secondary: String?
  public let takes: TakenSlot

  public init(literal: String, primary: String?, secondary: String?, takes: TakenSlot = .literal) {
    self.literal = literal
    self.primary = primary
    self.secondary = secondary
    self.takes = takes
  }

  public static let empty = CandidateBar(literal: "", primary: nil, secondary: nil)

  /// What a boundary inserts for the word the bar is about: the taken slot's text, which
  /// is on screen by construction. `nil` only for an empty bar.
  public var taken: String? { text(for: takes.slot) }

  /// Whether the boundary will replace the word, which is what the view lights.
  public var isCorrecting: Bool { takes == .primary }

  /// What one slot is offering, or nothing when that slot is empty.
  ///
  /// **The mapping from a slot to a field lives here and nowhere else**, so that the view
  /// which draws the bubbles and the controller which acts on one cannot disagree about
  /// which is which.
  public func text(for slot: BubbleSlot) -> String? {
    switch slot {
    case .literal: return literal.isEmpty ? nil : literal
    case .primary: return primary
    case .secondary: return secondary
    }
  }

  /// Whether there is a prediction on the bar, which is what the paste offer stands aside
  /// for. `BarRule` ruling 6.
  ///
  /// **One slot answers it, and that is a property of how `bar(for:)` fills them rather
  /// than an assumption made here.** The middle slot is the prediction; the left is the
  /// literal, which is what the taps spell and not something the keyboard worked out; and
  /// the right is drawn from what is left after the middle, so it cannot be filled while
  /// the middle is empty. So "is there a prediction" is `primary != nil` and nothing else.
  public var hasPrediction: Bool { primary != nil }

  /// The same three slots with `transform` applied to each. Used to put a word's own
  /// casing on the bar, so that what the bubbles show is what tapping them would type.
  public func map(_ transform: (String) -> String) -> CandidateBar {
    CandidateBar(
      literal: transform(literal),
      primary: primary.map(transform),
      secondary: secondary.map(transform),
      takes: takes,
    )
  }
}

/// What the strip shows and what a boundary inserts, decided once.
///
/// The two are one value so that they cannot be computed from different rankings or under
/// different rules: `commit` is `bar.taken` with the rest of the run around it, and
/// `Predictor.resolve` is the only place either is filled in. A caller that wants the bar
/// reads `.bar`; a caller at a boundary reads `.commit`; neither derives anything.
public struct Resolution: Sendable, Equatable {
  public let bar: CandidateBar
  public let commit: Commit

  public static let empty = Resolution(bar: .empty, commit: .literal(""))
}

/// What a word boundary should insert.
public enum Commit: Sendable, Equatable {
  case literal(String)
  case correction(String)

  public var text: String {
    switch self {
    case .literal(let text), .correction(let text): return text
    }
  }
}

/// The run of characters typed since the last word boundary, and everything derived from it.
///
/// **A run is not the same thing as a constellation, and conflating them was a defect that
/// was reported.** The matcher scores taps on the letters plane; a run is whatever was
/// typed, which on any other plane includes digits, symbols and the quote keys. Until
/// 2026-09-08 this type held only the taps, so a text replacement whose shortcut contained a
/// digit or a symbol could never be assembled and never matched. Text replacements with shortcuts that involve non-alphanumeric characters did
/// not work.
/// SPEC.md Appendix A.74.
///
/// A value type on purpose: the keyboard holds one, replaces it at each boundary, and
/// there is no long-lived mutable state for a prediction to depend on. That is a large
/// part of what makes "the same taps give the same answer" true by construction rather
/// than by discipline.
public struct WordInProgress: Sendable {

  /// One character of the run, and how it got there.
  ///
  /// **Two cases and not a character plus a flag**, because a tap carries a neighbourhood
  /// the matcher can score and a struck character carries nothing of the sort. A pair would
  /// let somebody express "a struck character with a neighbourhood", which is a tap the
  /// matcher was told to ignore, and nothing in this keyboard means that.
  public enum Element: Sendable {
    /// A tap on the letters plane, resolved to the constellation around where it landed,
    /// and whether the shift key was standing when it did.
    ///
    /// **The shift travels with the tap, because the field got the shifted letter.** Until
    /// 2026-09-10 a run recorded one casing, taken from its first character, and rebuilt
    /// the literal from lowercase letters under it — so `U`, `R`, `L` each typed under a
    /// one-shot shift, then `s`, went into the field as `URLs` and came back out of the
    /// model as `Urls`: in the left bubble, and in what a space committed. The matcher still scores the lowercase letter; the case is a fact about
    /// what was inserted, and the literal is the inserted characters and nothing derived.
    /// SPEC.md Appendix A.85.
    case tap(TapNeighborhood, shifted: Bool)

    /// A character struck on another plane, which went into the field exactly as struck.
    /// It is the character *inserted*, so the quote keys are recorded as the curly form
    /// they resolved to rather than as the glyph on the cap.
    case struck(Character)

    /// The character this element put in the field.
    public var literal: Character {
      switch self {
      case .tap(let neighborhood, let shifted):
        return shifted ? Character(String(neighborhood.literal).uppercased()) : neighborhood.literal
      case .struck(let character):
        return character
      }
    }
  }

  /// A stretch of the run that is corrected as one, or a character that is never corrected.
  ///
  /// **The run is corrected in pieces because a constellation cannot span a symbol.** A
  /// comma between two words is not a tap the matcher can read, so `hrllo, wprld` is two
  /// constellations with a comma and a space between them rather than one long one.
  public enum Segment: Sendable {
    /// Taps that form one word, the characters they put in the field, and whether the run
    /// ends the word after them. It does not when the next character is one that sits
    /// *inside* a word: `don` followed by an apostrophe is not a word to correct, which is
    /// the case `continuesAWord` names.
    ///
    /// `typed` is carried beside the taps so that a stretch the boundary leaves alone goes
    /// back into the field as it was typed, case and all, rather than as the matcher's
    /// lowercase reading re-cased from one flag.
    case taps([TapNeighborhood], typed: String, endsTheWord: Bool)

    /// A character that goes through untouched.
    case struck(Character)
  }

  /// The run, in the order it was typed.
  public private(set) var elements: [Element] = []

  /// How the shift key was standing for the run's first character.
  ///
  /// The matcher works in lowercase — "Don't" and "don't" are the same constellation, and
  /// making them different entries would double the lexicon to say nothing. But committing
  /// a correction or an expansion rewrites what is already in the field with different
  /// letters, so a casing has to be carried somewhere or the first word of every sentence
  /// quietly loses its capital. Here is that somewhere: taken from the first character and
  /// applied to whatever *replaces* the run. What was typed needs no such reconstruction —
  /// each element records the character the field got.
  public private(set) var casing: WordCasing = .lower

  /// How the shift key was standing for the first character of the word the run **ends**
  /// in, which is the one the bar is about.
  ///
  /// It is the same thing as `casing` for a run with no symbol in it, and those are most
  /// runs. They part company at the first struck character that ends a word: SPEC.md
  /// Appendix A.78.
  public private(set) var wordCasing: WordCasing = .lower

  /// Whether the run began where a word begins, rather than inside one that was
  /// already in the field.
  ///
  /// Everything this type is for assumes the run and the word are the same thing: the
  /// bar describes the run as "what you typed", and a commit rewrites exactly
  /// `characterCount` characters. Put the caret in the middle of an existing word and both
  /// stop being true — the run is a fragment, and rewriting it replaces text the
  /// user typed with a correction to a word they never wrote.
  ///
  /// Measured on a simulator 2026-09-06: `cat`, space, delete, `hte` left `cathte` in
  /// Safari's address field with the bar reading `"hte" | he | hate`, and the next space
  /// turned the field into `cathe`. SPEC.md Appendix A.16.
  ///
  /// An empty run is anchored, because a run that has not started cannot have started
  /// in the wrong place.
  public private(set) var isAnchored = true

  public init() {}

  public var isEmpty: Bool { elements.isEmpty }

  /// How many characters of the field this run occupies, which is how far back a commit
  /// deletes.
  public var characterCount: Int { elements.count }

  /// Exactly what was typed, in the field's own characters, case included. This is what
  /// the left bubble shows and what tapping it inserts, and it is read off the elements
  /// rather than reconstructed, so it cannot differ from the field.
  public var literal: String { String(elements.map(\.literal)) }

  /// The whole run as one constellation, when every character in it was a scored tap.
  ///
  /// **Nil is the answer for a run with a symbol in it, and that is the point.** A
  /// constellation is defined over the letters and the space bar, so there is no such thing
  /// as a partial one; code that wants to predict or split has to say what it does when
  /// there is nothing to predict from rather than quietly scoring the letters and dropping
  /// the rest.
  public var constellation: [TapNeighborhood]? {
    var taps: [TapNeighborhood] = []
    for element in elements {
      guard case .tap(let neighborhood, _) = element else { return nil }
      taps.append(neighborhood)
    }
    return taps
  }

  /// The word the run ends in, and the characters of the run in front of it.
  ///
  /// **This is what the bar is about, and it is not the whole run.** A run carries on
  /// across a symbol so that a text replacement can span one (A.74), and a constellation
  /// cannot span anything: `*hrllo` is a struck asterisk and five taps. Reading the bar off
  /// the whole run therefore gave a run with any symbol in it no prediction at all, which
  /// is what was reported on 2026-09-08: symbols that should not
  /// break words for text correction, such as `*`. The taps at the end are a word like any
  /// other; the characters in front of them ride along so that a bubble still says exactly
  /// what tapping it puts in the field. SPEC.md Appendix A.78.
  ///
  /// `nil` when the run does not end in a word — it ends in a symbol — or when the word it
  /// ends in has a character in it the matcher never scored, which is the apostrophe in
  /// `don't` and a digit in `hello2`. Both of those had no prediction before this existed
  /// and still have none.
  public struct Tail: Sendable {
    /// The characters of the run before the word, exactly as the field holds them.
    public let prefix: String
    /// The taps that spell the word.
    public let taps: [TapNeighborhood]
  }

  public var tail: Tail? {
    var start = elements.endIndex
    while start > elements.startIndex, Self.continuesAWord(elements[start - 1].literal) {
      start -= 1
    }
    let word = elements[start...]
    guard !word.isEmpty else { return nil }
    var taps: [TapNeighborhood] = []
    for element in word {
      guard case .tap(let neighborhood, _) = element else { return nil }
      taps.append(neighborhood)
    }
    return Tail(prefix: String(elements[..<start].map(\.literal)), taps: taps)
  }

  /// The run cut into the pieces a commit treats separately.
  public var segments: [Segment] {
    var segments: [Segment] = []
    var taps: [TapNeighborhood] = []
    var typed = ""

    func closeTaps(before next: Character?) {
      guard !taps.isEmpty else { return }
      segments.append(.taps(taps, typed: typed, endsTheWord: !Self.continuesAWord(next)))
      taps.removeAll()
      typed.removeAll()
    }

    for element in elements {
      switch element {
      case .tap(let neighborhood, _):
        taps.append(neighborhood)
        typed.append(element.literal)
      case .struck(let character):
        closeTaps(before: character)
        segments.append(.struck(character))
      }
    }
    closeTaps(before: nil)
    return segments
  }

  /// A tap, under the casing the shift key stood at when it landed. `.lower` is a letter
  /// as drawn on the key; `.capitalized` and `.upper` both put that one letter in upper
  /// case, and differ only in what a correction replacing the word is cased as, which is
  /// the first tap's to decide.
  public mutating func append(
    _ neighborhood: TapNeighborhood, casing: WordCasing = .lower, anchored: Bool = true,
  ) {
    append(.tap(neighborhood, shifted: casing != .lower), casing: casing, anchored: anchored)
  }

  /// **A struck character never sets the run's casing**, because shift does not reach it:
  /// what goes in is the character on the cap, and a run that begins with one begins
  /// lowercase however the shift key was standing. A run beginning `@@` whose casing said
  /// capitalized would expand a shortcut into `Someone@example.com`.
  public mutating func append(struck character: Character, anchored: Bool = true) {
    append(.struck(character), casing: .lower, anchored: anchored)
  }

  private mutating func append(_ element: Element, casing: WordCasing, anchored: Bool) {
    if elements.isEmpty {
      self.casing = casing
      isAnchored = anchored
    }
    // A run reaches across a symbol so that a shortcut can span one, so the run's casing is
    // not the casing of the word being typed at the end of it: `*The` is a run whose first
    // character is a struck asterisk, which takes no case, and a word whose shift was
    // armed. Whichever character starts a word records the casing that word will be
    // committed under.
    if !Self.continuesAWord(elements.last?.literal) { wordCasing = casing }
    elements.append(element)
  }

  /// Replaces the whole run with the characters the field now holds for it, none of which
  /// can be scored again.
  ///
  /// **A correction lands the moment the word it corrects is over, and the run carries on
  /// past it.** Typing a comma ends the word in front of it and corrects it there, which is
  /// where a person sees it happen; the comma is still part of the same run, because a text
  /// replacement may span it. What the correction put in the field is not a tap any more —
  /// it is text — so it is recorded the way every other unscored character is, and a second
  /// boundary later cannot correct it twice.
  public mutating func settle(as text: String) {
    let wasAnchored = isAnchored
    let wasCased = casing
    let wasWordCased = wordCasing
    elements = text.map { Element.struck($0) }
    isAnchored = wasAnchored
    casing = wasCased
    wordCasing = wasWordCased
  }

  public mutating func removeLast() {
    if !elements.isEmpty { elements.removeLast() }
    if elements.isEmpty { reset() }
  }

  public mutating func reset() {
    elements.removeAll()
    casing = .lower
    wordCasing = .lower
    isAnchored = true
  }

  /// Whether a character means the next one lands inside a word rather than starting a new
  /// one.
  ///
  /// **It lives here because it is a fact about runs**, and three different places need it:
  /// whether a run that is starting is anchored to a word boundary, whether a stretch of
  /// taps inside a run is finished and may be corrected, and what the controller does with
  /// the character in front of the cursor.
  ///
  /// The apostrophe is in here because the lexicon has words with one in the middle, so
  /// `don'` followed by `t` is a continuation and not a new word.
  public static func continuesAWord(_ character: Character?) -> Bool {
    guard let character else { return false }
    return character.isLetter || character == "'" || character == SmartPunctuation.apostrophe
  }

  /// Applies the whole run's casing to text, which is what a text replacement wants: an
  /// expansion replaces the run from its first character, so the case of that character is
  /// the one that governs. A correction wants `wordCasing` instead, because it replaces
  /// only the word the run ends in.
  public func cased(_ text: String) -> String { casing.applied(to: text) }
}

/// How a word is cased when it is committed.
///
/// Three cases rather than a `Bool`, because caps lock is a third thing and a boolean
/// could not say it: with `startsCapitalized` a word typed under caps lock went into the
/// field as `DEF` and into the bar as `Def`, so tapping the bar's own literal replaced
/// what had been typed with something else. Measured on a simulator, 2026-09-06.
public enum WordCasing: Sendable, Equatable {
  /// Shift was off: the word is committed exactly as the matcher produced it.
  case lower
  /// Shift was armed for one tap, or auto-capitalization was: the first letter goes up.
  case capitalized
  /// Caps lock was on: every letter goes up.
  case upper

  /// Puts this casing on text the matcher produced.
  ///
  /// `.capitalized` touches only the first letter: a correction can be a different length
  /// from the taps that produced it ("dont" is four taps and "don't" is five characters),
  /// so there is no honest per-tap mapping. `.upper` has no such problem — every letter
  /// goes up however many there are.
  public func applied(to text: String) -> String {
    switch self {
    case .lower:
      return text
    case .capitalized:
      guard let first = text.first else { return text }
      return String(first).uppercased() + text.dropFirst()
    case .upper:
      return text.uppercased()
    }
  }
}

/// Turns the word in progress into the bar, and decides what a space commits.
public struct Predictor: Sendable {
  public let matcher: ConstellationMatcher

  /// The person's own shortcuts, which sit **beside** the matcher rather than inside it.
  ///
  /// Every rule below that mentions them is a rule about an exact string, decided before
  /// any scoring happens. Nothing they contain reaches the constellation search, the
  /// lexicon or the cost function. SPEC.md section 10 open question 1.
  public let replacements: TextReplacements

  /// How readily a boundary replaces the typing with a reading of it, read at the moment a
  /// resolution is computed rather than stored, so the app's setting takes on the next
  /// keystroke without the keyboard being rebuilt — the same live-read arrangement the
  /// clock and the cursor gain use in `KeyboardController`. At `.off` the boundary commits
  /// the literal and the reading is still offered in the bar; SPEC.md section 6.3 and
  /// `SharedSettings.autocorrection`.
  ///
  /// **It is a function and not a value so that a test hands it one without a container**,
  /// and it defaults to `.standard`, which is what a `Predictor` built with no opinion
  /// should do.
  public let autocorrection: @Sendable () -> Autocorrection

  public init(
    matcher: ConstellationMatcher,
    replacements: TextReplacements = .none,
    autocorrection: @escaping @Sendable () -> Autocorrection = { .standard },
  ) {
    self.matcher = matcher
    self.replacements = replacements
    self.autocorrection = autocorrection
  }

  public func literal(for word: WordInProgress) -> String { word.literal }

  /// The bar, as a view of the resolution. Kept as an entry point so that a test or a
  /// driver can ask for one half; it derives nothing.
  public func bar(for word: WordInProgress) -> CandidateBar { resolve(word).bar }

  /// What a space, a return or a punctuation mark should actually insert, as a view of the
  /// resolution. Kept for the same reason as `bar(for:)`; it derives nothing.
  public func commit(for word: WordInProgress) -> Commit { resolve(word).commit }

  /// What the strip shows and what a boundary does about the run, decided together.
  ///
  /// **This is the one place**, and I12 is the reason it is one. The run is cut into
  /// stretches of taps and struck characters (`WordInProgress.segments`); every stretch that
  /// ends a word is decided by `decide(_:)`, and the decision for the last one is also the
  /// bar, because the word the run ends in is the word the bar is about (A.78). So the word
  /// a boundary puts in the field for that stretch is `bar.taken`, read off the same value
  /// the view draws, and no second ranking exists for it to come from.
  ///
  /// Neither "always correct" nor "only on tap": the boundary chooses, comparing how far
  /// the taps sat from the keys they struck against how much further the best word sits
  /// from them. SPEC.md section 6.3. A word typed sloppily but unambiguously has a best
  /// match barely worse than its own literal, and corrects. A deliberate non-word — a
  /// name, an abbreviation, a password — has a best match far worse than its literal, and
  /// stands.
  public func resolve(_ word: WordInProgress) -> Resolution {
    guard !word.isEmpty else { return .empty }
    // The literal is cased by nobody: it is the characters the field holds.
    let literal = word.literal

    // **A shortcut is checked before anything is scored, and it wins.** Everything after
    // this point is the matcher deciding what somebody probably meant; a text replacement
    // is what they said they meant, in Settings, in advance. It takes the middle slot and
    // empties the right one, which is what stock does rather than what seemed tidy:
    // measured on an iPhone 17 Pro simulator running iOS 26.5 on 2026-09-07, typing `omw`
    // gave two bubbles, `"Omw"` and `On my way!`, with the second one highlighted and no
    // third. SPEC.md Appendix A.52. An expansion replaces the run from its first character,
    // so it takes the run's casing rather than the word's. The commit is spelled
    // `.correction` because `Commit` says what the boundary does to the characters in the
    // field — replace them — and not where the replacement came from.
    if let expansion = replacements.expansion(for: literal) {
      let shown = word.cased(expansion)
      return Resolution(
        bar: CandidateBar(literal: literal, primary: shown, secondary: nil, takes: .primary),
        commit: .correction(shown),
      )
    }

    // **The run is corrected in pieces, because a constellation cannot span a symbol.**
    // `hrllo, wprld` is two words with a comma and a space between them, and each of them
    // is scored on its own; the comma goes through untouched. A stretch of taps that the
    // run continues *inside* — `don` before an apostrophe — is not a finished word and is
    // left alone, which is the rule the apostrophe used to get by throwing the whole record
    // away. `WordInProgress.segments` is where the cutting happens.
    //
    // A stretch that stands goes back exactly as typed. A stretch that is replaced takes
    // the word's casing, put on here one stretch at a time, because the run's own casing is
    // the casing of its first character and that character may be a symbol: `*Hrllo`
    // corrected as a whole run gave `*hello`, which takes a capital the person typed back
    // out of the field. Every stretch of taps in a run belongs to the word it ends in — a
    // boundary settles everything in front of it — so `wordCasing` is theirs.
    var text = ""
    var corrected = false
    var last: Decision?
    for segment in word.segments {
      switch segment {
      case .struck(let character):
        text.append(character)
        last = nil
      case .taps(let neighborhoods, let typed, let endsTheWord):
        guard endsTheWord else {
          text += typed
          last = nil
          continue
        }
        let decision = decide(neighborhoods)
        last = decision
        switch decision.takes {
        case .literal:
          text += typed
        case .primary:
          text += word.wordCasing.applied(to: decision.primary!)
          corrected = true
        }
      }
    }
    let commit: Commit = corrected ? .correction(text) : .literal(text)

    // **The bar is about the word the run ends in, not about the whole run.** A run
    // carries a symbol so that a shortcut can span one and a constellation cannot span
    // anything, so reading the bar off the whole run left every run with a symbol in it
    // with no prediction at all — `*hrllo` offered nothing. The word is the taps at the
    // end; the characters in front of it are already in the field and ride along on each
    // bubble, so that what a bubble shows is still exactly what tapping it types.
    //
    // No decision means the run does not end in a word the matcher can read: it ends in a
    // symbol, or the word has an apostrophe or a digit in it. Both had a literal and no
    // prediction before this and still do. SPEC.md Appendix A.78. `last` and `word.tail`
    // describe the same stretch — the last segment of taps is the tail when it ends the
    // run — and the prefix is what is in front of it.
    guard let decision = last, let tail = word.tail else {
      return Resolution(
        bar: CandidateBar(literal: literal, primary: nil, secondary: nil, takes: .literal),
        commit: commit,
      )
    }
    let shown = { (text: String) in tail.prefix + word.wordCasing.applied(to: text) }
    return Resolution(
      bar: CandidateBar(
        literal: literal,
        primary: decision.primary.map(shown),
        secondary: decision.secondary.map(shown),
        takes: decision.takes,
      ),
      commit: commit,
    )
  }

  /// What to offer for text a person has selected in the field, or nothing.
  ///
  /// **A selection is one more input the strip can be about, and it is scored the way a
  /// run of taps is.** Each letter is placed at its key's centre — the word's own
  /// constellation — and the same trie is searched the same way, so a misspelling a person
  /// went back and selected gets the reading a run of the same taps would. What is
  /// different is what the answer is for: stock draws a selected word's replacement alone
  /// in the strip, with no literal and no pill, and a space replaces the selection with a
  /// space rather than with the offer (A.86); the extension learns of a selection through
  /// `textDidChange` with `selectedText` set (A.87). So this returns an offer and not a
  /// `Resolution`: there is no boundary decision in it to make.
  ///
  /// `nil` when the selection is not one word of letters — a selection with a space, a
  /// digit or punctuation in it is not something one constellation describes — when the
  /// selection is already a word the lexicon knows, by A.16's rule that what a person
  /// typed is not second-guessed, or when nothing edit-free reads better. The offer takes
  /// the selection's own casing: `Provife` offers `Provide`, `PROVIFE` offers `PROVIDE`.
  public func replacement(forSelection selection: String) -> String? {
    guard !selection.isEmpty, selection.allSatisfy(\.isLetter) else { return nil }
    let lowered = selection.lowercased()
    var taps: [TapNeighborhood] = []
    for character in lowered {
      guard let key = matcher.geometry.key(for: character),
        let neighborhood = matcher.neighborhood(for: key.center)
      else { return nil }
      taps.append(neighborhood)
    }
    if matcher.lexicon.entries(forTapForm: lowered).contains(where: { $0.insertion == lowered }) {
      return nil
    }
    guard let best = matcher.readings(for: taps).first(where: { $0.edits == 0 }),
      best.text != lowered
    else { return nil }
    let casing: WordCasing =
      selection.allSatisfy(\.isUppercase)
      ? .upper : (selection.first?.isUppercase == true ? .capitalized : .lower)
    return casing.applied(to: best.text)
  }

  /// One stretch of taps, decided: what the two right-hand slots offer, in the matcher's
  /// lowercase, and whether a boundary takes the middle one.
  private struct Decision {
    let primary: String?
    let secondary: String?
    let takes: TakenSlot
  }

  /// **The commit policy and the offer, from one ranking.** This is where the two halves
  /// of I12 meet: the ranking is read once, `correction(in:for:)` says whether the boundary
  /// replaces the word, and if it does, the replacement *is* the middle slot. If it does
  /// not, the middle slot is the best reading on offer, edits and all, and the boundary
  /// leaves the typing alone; an edit-carrying reading like `Burls` for `URLs` is still
  /// offered, unlit, and a tap on it still applies it.
  private func decide(_ neighborhoods: [TapNeighborhood]) -> Decision {
    let typed = matcher.literal(for: neighborhoods)
    // `readings` and not `candidates`: a run of taps can be two words with a space missing
    // between them, and a split is a reading of the taps like any other. It is charged the
    // distance from the tap to the space bar and carries no edit of its own, so it competes
    // on the same terms and passes through every rule below unchanged. SPEC.md A.34.
    let ranked = matcher.readings(for: neighborhoods)

    // **The autocorrection switch lives on this one line, because this is the one place a
    // boundary decides to overwrite.** Off, the correction is never consulted, so the
    // boundary takes the literal and the reading below is still offered in the bar — the
    // switch turns off the automatic swap, not the suggestion. SPEC.md section 6.3, I12.
    if let policy = autocorrection().policy,
      let replacement = correction(in: ranked, for: neighborhoods, under: policy)
    {
      let others = ranked.map(\.text).filter { $0 != typed && $0 != replacement }
      return Decision(primary: replacement, secondary: others.first, takes: .primary)
    }

    // A prediction identical to the literal is not shown twice. The literal slides into
    // the middle, where the eye is already looking, and the runner-up takes the right-hand
    // slot. SPEC.md section 6.1.
    let distinct = ranked.map(\.text).filter { $0 != typed }
    if ranked.first?.text == typed {
      return Decision(primary: typed, secondary: distinct.first, takes: .literal)
    }
    return Decision(
      primary: distinct.first, secondary: distinct.dropFirst().first, takes: .literal)
  }

  /// What one stretch of taps should be replaced by, or nothing if what was typed stands.
  ///
  /// This is the commit policy itself, and every word this keyboard has ever corrected went
  /// through it. It became a function of a stretch of taps rather than of the whole run on
  /// 2026-09-08, when a run stopped being all taps; a run with no symbol in it is one
  /// stretch, so nothing about the policy changed with it. On 2026-09-10 it stopped ranking
  /// for itself and took the ranking `decide(_:)` had already made, so that the bar and the
  /// boundary cannot read two lists; nothing about the policy changed with that either.
  private func correction(
    in ranked: [Candidate], for neighborhoods: [TapNeighborhood], under policy: CorrectionPolicy,
  ) -> String? {
    let literal = matcher.literal(for: neighborhoods)

    // **A correction may re-read a tap freely, and supposes a tap dropped, doubled or swapped
    // only at a price, which the level sets.**
    //
    // The search reaches a word by matching a tap to a letter at the distance between them,
    // or by supposing the taps are not what happened: a letter never tapped, a stray tap, two
    // taps in the other order, a letter outside the block, a space never struck. The first is
    // the constellation method working; `Candidate.edits` counts the rest. A boundary weighs
    // every reading with `policy.weight(of:)` and takes the cheapest, so an edit-free reading
    // competes as it always did and an edit-carrying one has to beat it by the price. A space
    // never struck is never bought; `CorrectionPolicy.weight(of:)` says why.
    //
    // **The price is not a ban, and until 0.0.86 it was one.** A.29 found every edit-carrying
    // candidate in its probe set was junk — `iphone` → `phone`, `borekey` → `horsey` — and
    // refused them all. Its probe set had no long word with a slip in it, and that was the
    // case that was reported as a weakness on long words. Measured
    // in A.98, a dropped letter in a word of ten or more was the matcher's top reading most
    // of the time and was committed none of the time. What A.29's junk has in common is that
    // it is short, so the price is set by length: `standard` accepts an edit from nine taps,
    // where the probe set's longest junk is eight.
    //
    // **This is a choice among readings and not a veto on the top one, and the difference
    // cost a real correction.** The rule first written here refused to commit when the single
    // best candidate carried an edit, and then `hrllo` stopped correcting in the hand at
    // 402pt, because off-centre taps had let an edit-carrying candidate overtake `hello` at
    // the top of the list. SPEC.md Appendix A.29.
    //
    // The ranking arrives from `decide(_:)` rather than being made here, so that the word
    // this returns and the word the bar offers are read off one list. SPEC.md I12. Ties keep
    // the ranking's own order.
    var choice: (candidate: Candidate, cost: Double)?
    for candidate in ranked {
      let priced = policy.weight(of: candidate)
      guard priced.isFinite else { continue }
      let cost = Tuning.comparableCost(priced)
      if choice == nil || cost < choice!.cost { choice = (candidate, cost) }
    }
    guard let (best, bestCost) = choice else { return nil }
    if best.text == literal { return nil }

    // **A word the user actually typed is never replaced.** The rule below asks only
    // whether a candidate sits close enough to the taps, and a close-enough candidate can
    // be a different real word: reported in use, `editing` going in as `doting`, and
    // a trailing `s` dropped to leave another word entirely. Nothing in the cost tells
    // those apart from a genuine typo, because a typo and a correctly typed word land in
    // the same place when the fingers are accurate.
    //
    // The test is the insertion and not the tap form, so the corrections that exist to
    // rewrite a word into a different string still fire: `dont` is in the lexicon with
    // `don't` as its insertion, so it is not "already a word" by this rule, while
    // `editing` inserts itself and is. SPEC.md Appendix A.16.
    //
    // What to suggest and when to overwrite are two decisions. This changes only the
    // second: the candidate is still offered in the bar, and a tap on it still applies.
    if matcher.lexicon.entries(forTapForm: literal).contains(where: { $0.insertion == literal }) {
      return nil
    }

    // **Why an edit carries a price of its own rather than only the matcher's penalty.** The
    // matcher charges a dropped tap a flat 1.5 while the slack grows by half a key per tap,
    // so with nothing more an edit is affordable from three taps up: `iphone` → `phone` paid
    // 1.5 against a slack of 3.0, and `borekey` → `horsey` survived by half a unit out of
    // 4.0. At dead centre every one-key slip in the probe set reaches its word with no edit
    // at all — `becahse` → `because` at 1.5 is still edit-free, `h` to `c` being two keys of
    // distance — and every edit-carrying candidate of eight taps or fewer is junk: `iphone`,
    // `jonah` → `josh`, `hte` → `hate`, `ios` → `bios`, `borekey`, `asdf` → `add`, `wifi` →
    // `wig`, `kocienda` → `kickers`. The price moves the point where an edit becomes
    // affordable to a length, and `CorrectionPolicy` says which. SPEC.md A.29 and A.98.
    //
    // What to suggest and when to overwrite stay two decisions. An edit-carrying candidate
    // is still ranked, still shown in the bar, and a tap on it still applies it.

    // **A tie keeps the literal.** The comparison is strict, and that is not a rounding
    // preference — it is the only side of an exact tie the asymmetry permits. A tie means
    // the evidence is exactly balanced between what the user typed and something else,
    // while the two outcomes cost very different amounts to undo: a wrong autocorrection
    // has to be noticed, selected and retyped, a missed one costs a backspace. So where
    // the arithmetic cannot separate them, the typing wins.
    //
    // Measured at dead-centre taps, where `literalCost` is exactly zero and the slack is
    // therefore `0.5 * tapCount` and nothing else, six of eleven unwanted rewrites were
    // exact ties and stood on this rule: `jonah` → `josh`, `isnthere` → `anthers`,
    // `qwer` → `weer`, `ios` → `bios`, `hte` → `hate`, `teh` → `eh`. SPEC.md A.22.
    //
    // Five of those six carry an edit and so never reach this comparison any more — the
    // rule above stops them one line earlier and for a different reason. `qwer` → `weer`
    // is the one still standing here, and it is why this stays a rule rather than becoming
    // a historical note: an exact tie between two edit-free readings is a real state.
    //
    // **A tie in arithmetic is a tie here, whatever IEEE made of the sum.** `np` → `no`
    // and `pw` → `ow` accumulate 0.9999999999999997 against a slack of 1.0, and `urls` →
    // `irks` 1.9999999999999996 against 2.0 — parts in 10^16 under the boundary, from
    // summing distances that are each 1.0 by construction. This comment called that "a
    // known limit of the rule, not a defect in it" until 2026-09-10, when the reproduction
    // of the `URLs` report found it underneath the casing collapse it described: at
    // dead-centre taps a four-letter acronym's fate was the rounding direction of a float
    // sum, `urls`, `ios`, `sdk`, `gps` and `pdf` landing under and `faq`, `ceo` and `fbi`
    // over. So the comparison is made on the grid that ranking already compares on —
    // `Tuning.comparableCost`, a millionth of a key — and not within a tolerance, which is
    // not transitive and would be a constant with nothing measured behind it. The grid is
    // a statement of how finely a cost can mean anything, and it is one statement, made
    // once.
    //
    // **What the grid does not settle.** Under the Manhattan metric a tap that leans toward
    // a rival key lowers the rival's cost and raises the literal's by the same amount, and
    // a tap that leans away moves both equally; so per position the rival gains up to a
    // full key and the literal never gains at all. A word whose best rival differs by one
    // adjacent key in half its positions therefore sits exactly on the slack at dead centre
    // and under it for almost any real touch: `URLs` at integer points within 0.4pt of the
    // centres scores `irks` 2.043511 against 2.046665 and is rewritten, as are `PDFs`,
    // `SDKs` and `NASA`, in a host on the simulator where stock keeps all of them. That is
    // a fact about the slack rule and the metric, not about rounding, and it is recorded
    // and left open. SPEC.md Appendix A.85.
    let slack = policy.slack(
      literalCost: matcher.literalCost(for: neighborhoods), taps: neighborhoods.count)
    return bestCost < Tuning.comparableCost(slack) ? best.text : nil
  }
}
