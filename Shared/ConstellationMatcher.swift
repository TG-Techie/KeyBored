// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   Ken Kocienda, Creative Selection — the origin of the constellation method.
//   SPEC.md sections 5.5 and 6.3 for the derivation of every constant in Tuning.

import CoreGraphics

/// One tap, recorded as where it landed rather than as what it hit. The position is
/// the signal the whole algorithm runs on; resolving it to a letter at record time
/// would throw that signal away before anything could use it.
public struct Tap: Sendable, Equatable {
  public let point: CGPoint
  public let sequence: Int

  public init(point: CGPoint, sequence: Int) {
    self.point = point
    self.sequence = sequence
  }
}

/// The letters one tap could plausibly have meant, with what each would have cost.
///
/// Never empty: a tap inside the keyboard always has a nearest key, so no caller has
/// to handle the empty case. Always sorted by cost, so `first` is the literal.
public struct TapNeighborhood: Sendable {
  public let candidates: [(letter: Character, cost: Double)]

  public var literal: Character { candidates[0].letter }

  public func cost(of letter: Character) -> Double? {
    candidates.first { $0.letter == letter }?.cost
  }

  public var letters: Set<Character> { Set(candidates.map(\.letter)) }
}

/// What the matcher read a run of taps as: a word, or several words with the spaces
/// between them never struck.
///
/// **One or more, and the count is not a number written down anywhere.** A reading is a
/// first word and however many follow it, so a reading with no words is unrepresentable
/// and a reading with four is not a special case. This used to be `.word(entry)` or
/// `.split(entry, entry)`, and the ceiling of two was the type rather than a rule: no
/// cost, beam or threshold could have produced a third word, and a run of three words
/// typed without spaces had no reading at all. What limits a split is what it costs —
/// every space is charged the real distance from the tap to the space bar — and that is
/// stated in `splits(for:)` rather than in the shape of this type. SPEC.md A.34.
public struct Reading: Sendable, Equatable {
  public let first: LexiconEntry
  public let rest: [LexiconEntry]

  public init(_ first: LexiconEntry, _ rest: [LexiconEntry] = []) {
    self.first = first
    self.rest = rest
  }

  /// Every word in order. Never empty.
  public var words: [LexiconEntry] { [first] + rest }

  /// How many words this reading supposes. One is a plain match; more is a split.
  public var wordCount: Int { rest.count + 1 }

  /// What goes into the document.
  public var text: String { words.map(\.insertion).joined(separator: " ") }

  /// The single entry this reading is, or nothing when it is a split. A split's pieces
  /// are each a single word, and this is how the search takes them apart to build one.
  public var singleWord: LexiconEntry? { rest.isEmpty ? first : nil }

  /// Whether every word here inserts exactly what was tapped. Only used to break ties
  /// towards the reading that changes nothing.
  var isPlain: Bool { words.allSatisfy { $0.insertion == $0.tapForm } }
}

/// A reading the matcher is proposing, and what it cost to propose it.
public struct Candidate: Sendable, Equatable {
  public let reading: Reading
  public let cost: Double
  public let edits: Int

  public init(reading: Reading, cost: Double, edits: Int) {
    self.reading = reading
    self.cost = cost
    self.edits = edits
  }

  public var text: String { reading.text }
}

/// Every number the matcher's behaviour depends on, named and in one place.
///
/// They are constants rather than literals scattered through the search because each
/// one is a claim about how people type, and a claim you cannot find is a claim you
/// cannot revise when real typing disagrees with it.
public enum Tuning {
  /// The 3x3 block of keys around the one that was struck, clamped to the keys that
  /// exist rather than padded. At the corners of the keyboard a neighbourhood is
  /// legitimately smaller than nine; see SPEC.md section 5.2.
  public static let neighborhoodRows = 1
  public static let neighborhoodColumns = 1

  /// What it costs to suppose the user missed a key out, or hit one twice. In
  /// normalized key units, so it is commensurate with the distance costs it competes
  /// against: 1.5 means "a dropped tap is worth about a key and a half of sloppiness".
  public static let omissionPenalty: Double = 1.5
  public static let insertionPenalty: Double = 1.5

  /// Dropped and doubled taps are what fast thumbs on glass produce, so one is
  /// forgiven. One edit covers the overwhelming majority of real slips; allowing two
  /// multiplies the search for words nobody meant.
  public static let maxEdits = 1

  /// What it costs to suppose two taps arrived in the other order.
  ///
  /// **A transposition is one edit here and was two before**, and that is the whole change.
  /// Under a model with only omission and insertion, a swap is one of each, which is two
  /// edits, which is outside `maxEdits` — so the matcher reached no transposition at all,
  /// measured in `MisspellingTests.noTranspositionIsReached`. It is its own transition
  /// rather than a raised budget because raising the budget to two admits every two-edit
  /// candidate everywhere and pays precision across the whole lexicon for one shape of slip.
  ///
  /// **Priced below one omission plus one insertion, and above a plain match.** The two taps
  /// still pay their own distance costs, so this is only the price of the reordering. 1.5 is
  /// the same figure as a single dropped tap, which says a swap is worth about a key and a
  /// half of sloppiness, and nothing has measured a better number.
  ///
  /// Nearly every typo recorded that night was a
  /// transposition.
  public static let transpositionPenalty: Double = 1.5

  /// What it costs to suppose a tap meant a letter nowhere near the key it struck.
  ///
  /// **This is the only transition in the search that models not knowing how a word is
  /// spelled**, as against not hitting what you aimed at. Everything else here is about
  /// fingers: the neighbourhood forgives a tap that landed on the wrong key, an omission a
  /// tap that never happened, an insertion one that should not have, a transposition two
  /// that arrived out of order. A person typing `definately` hit exactly the key they meant
  /// to hit, and the key they meant to hit was `a` where the word has `i`.
  ///
  /// **Priced above every other edit and that is the point.** A substitution outside the
  /// neighbourhood is the largest claim the search can make about a tap — that the letter
  /// under the finger tells us nothing — so it has to lose to any reading that explains the
  /// same taps some other way.
  ///
  /// **Swept rather than reasoned, at 430pt against the bundled list on 2026-09-08.** At
  /// 1.5, the same price as an omission, `teh` stops offering `the` at rank 2 and offers it
  /// at rank 6, behind `meh`, `tbh`, `tea` and `tech`; `hte` does the same. That is the
  /// commonest transposition in English losing to four rare readings of the same three taps,
  /// and it is what a substitution priced level with the other edits costs. **From 2.0 to
  /// 3.0 every row of the suite is identical**, so the band is flat and 2.5 is the middle of
  /// it rather than a measured optimum. SPEC.md A.66 has the sweep.
  ///
  /// **A letter inside the neighbourhood never comes here.** That case is already free —
  /// `seperate` reaches `separate` with zero edits because `a` is in the block around `e` —
  /// and admitting it here as well would price the same reading twice, which is the same
  /// mistake the transposition transition guards against with its `secondLetter !=
  /// firstLetter`.
  public static let substitutionPenalty: Double = 2.5

  /// How finely two costs are told apart, wherever two costs are compared.
  ///
  /// **Two readings that are worth exactly the same do not hold the same `Double`, and
  /// until 2026-09-08 that decided the ranking.** A cost is a sum of distances and
  /// penalties added in whatever order the search reached them, so mathematical equality
  /// survives as bit patterns a few ulps apart. Measured at 430pt: typing `seperate` gives
  /// `desperate` 2.4999999999999996, `separate` 2.5 and `serrate` 2.5000000000000004. Those
  /// are one number in the model and three in the comparator, so the first was offered and
  /// every tie-break rule below it — fewer edits, plain words before contractions,
  /// alphabetical for determinism — never ran at all.
  ///
  /// So ranking compares costs on a grid this fine and the tie-breaks decide what is
  /// genuinely tied. A millionth of a normalized key unit is roughly a billionth of the
  /// width of a key: far above the summation noise, which is around 1e-16, and far below
  /// any difference that means something about where a finger landed.
  ///
  /// **The commit rule compares on the same grid, as of 2026-09-10.** It compared raw
  /// doubles until then, and at dead-centre taps `urls` reached `irks` at
  /// 1.9999999999999996 against a slack of 2.0 — a tie in arithmetic, rewritten. Whether a
  /// sum lands a few ulps under or over its exact value is not information about where a
  /// finger landed, and a rule that read it as information was a rule about the order of
  /// floating-point additions. What the grid settles is that tie and only that tie: a
  /// finger a fraction of a point off centre moves the same sum by far more than a
  /// millionth, and which way it moves is a property of the geometry, recorded in SPEC.md
  /// Appendix A.85 and not decided here.
  ///
  /// **Rounding to a grid rather than comparing within a tolerance**, because a tolerance
  /// is not transitive — `a ~ b` and `b ~ c` with `a < c` is a comparator Swift's sort is
  /// entitled to trap on. A grid gives every cost one bucket and the ordering stays a
  /// strict weak ordering by construction.
  public static let costResolution: Double = 1e-6

  /// A cost as every comparison sees it: on the grid `costResolution` defines.
  public static func comparableCost(_ cost: Double) -> Double {
    (cost / costResolution).rounded()
  }


  /// How many partial matches stay alive. Bounded so that typing time never depends on
  /// how many words happen to look like what is being typed.
  public static let beamWidth = 256

  /// The words a single tap is allowed to be, when a run of taps is read as several words.
  ///
  /// **A set and not a length, because length is the wrong axis and that was measured.**
  /// Written down here rather than derived, because it cannot be derived from the lexicon:
  /// 2of12inf carries every letter of the alphabet as an entry, which is where `govern e t`
  /// and `i k ow` come from. **A different word list needs a different set**, and the next
  /// person to swap the list has to meet this sentence. SPEC.md A.34.
  public static let standaloneLetters: Set<Character> = ["a", "i"]

  /// What it costs to suppose the space between two words was never struck at all.
  ///
  /// **A split used to require a spare tap, and that is why `thankyou` had no reading.** The
  /// walk builds a space by charging one tap to the space bar, so a run of N taps could only
  /// ever split into pieces totalling N - 1 letters. `isnthere` has the spare tap — the `n`
  /// sits above the space bar and is read as it — and `thankyou` does not: eight taps, eight
  /// letters, and the reading `thank you` needs a character nobody typed. It was not a
  /// rejected reading, it was an absent one. Measured in Messages on 2026-09-09, stock offers
  /// `thank you` for those same eight taps and highlights it, so this is a reading this
  /// keyboard was missing rather than one it was declining.
  ///
  /// **It is priced rather than allowed, for the reason the struck space is priced.** The
  /// docstring on `splits(for:)` puts it in one line: a ceiling is not needed to stop
  /// `together` becoming `to get her`, the price is. A space that costs nothing removes
  /// exactly that price, so this is the same 1.5 a dropped letter pays in
  /// `omissionPenalty` — a missing character is a missing character, whichever one it is.
  ///
  /// **And it counts as an edit, and a boundary never commits it.** Every other supposition
  /// that adds a character nobody typed is an edit here, and `CorrectionPolicy.weight(of:)`
  /// refuses a split that carries one at every level. So `thankyou` is offered in the bar and
  /// applies when tapped, and typing a space after it still leaves what was typed. Stock's
  /// commits it; this keyboard's list has no `smartphone`, and a rule that split `thankyou`
  /// would split that too. SPEC.md A.34 and A.98.
  public static let spaceOmissionPenalty: Double = 1.5
}

/// Turns a sequence of taps into ranked words, mechanistically.
///
/// The search is a beam over states of `(trie node, taps consumed, edits used)`. A
/// match consumes a tap and follows an edge; an omission follows an edge without
/// consuming a tap; an insertion consumes a tap without following an edge. Because
/// every transition advances the node depth or the tap index, the state space is a
/// DAG and can be walked layer by layer with no cycle check and no backtracking.
///
/// Nothing here reads a clock, a random number, or any state that survives the call.
/// The same taps and the same lexicon give the same answer, always — which is the
/// point of the whole project.
public struct ConstellationMatcher: Sendable {
  public let geometry: KeyboardGeometry
  public let lexicon: Lexicon

  public init(geometry: KeyboardGeometry, lexicon: Lexicon) {
    self.geometry = geometry
    self.lexicon = lexicon
  }

  // MARK: - Neighbourhoods

  /// The 3x3 block of scored keys around the tap, clamped to the keys that exist.
  ///
  /// There is no row above `q` and no column left of `a`. The block is defined over
  /// the grid and then intersected with the keyboard, so an edge tap simply has fewer
  /// neighbours rather than a special case.
  ///
  /// **The space bar is in the block and used not to be.** The pool was `letterKeys`, so
  /// a tap on a letter could never be scored as a space and a tap on the space bar was
  /// not scored at all — this returned `nil` for it. Widening the pool to `scoredKeys` is
  /// the whole change: the row walk already picks up the bottom row for a tap in row 2
  /// and row 2 for a tap on the space bar, because it finds the block by position rather
  /// than by arithmetic on indices. SPEC.md A.20.
  public func neighborhood(for point: CGPoint) -> TapNeighborhood? {
    guard let hit = geometry.hitTest(point), hit.scoredCharacter != nil else { return nil }

    var found: [(Character, Double)] = []
    for rowOffset in -Tuning.neighborhoodRows...Tuning.neighborhoodRows {
      let row = hit.id.row + rowOffset
      let rowKeys = geometry.scoredKeys.filter { $0.id.row == row }.sorted {
        $0.frame.minX < $1.frame.minX
      }
      guard !rowKeys.isEmpty else { continue }

      // Within the row, the column of the block is the key nearest the tap in x. On
      // the offset rows that is not the same index as the struck key, which is exactly
      // why the block is found by position rather than by arithmetic on indices.
      var nearest = 0
      for (i, key) in rowKeys.enumerated()
      where abs(key.center.x - point.x) < abs(rowKeys[nearest].center.x - point.x) {
        nearest = i
      }

      for columnOffset in -Tuning.neighborhoodColumns...Tuning.neighborhoodColumns {
        let index = nearest + columnOffset
        guard index >= 0, index < rowKeys.count else { continue }
        let key = rowKeys[index]
        found.append((key.scoredCharacter!, geometry.normalizedManhattan(from: point, to: key)))
      }
    }

    guard !found.isEmpty else { return nil }
    // Sorted by cost, then by letter, so the ordering is total and reproducible rather
    // than dependent on the order the rows happened to be walked.
    found.sort { $0.1 == $1.1 ? $0.0 < $1.0 : $0.1 < $1.1 }
    return TapNeighborhood(candidates: found.map { (letter: $0.0, cost: $0.1) })
  }

  /// What the taps literally say: the nearest letter to each, in order. Always
  /// available, never involves the lexicon, and is the ground truth the other two
  /// bubbles are a proposal against.
  public func literal(for neighborhoods: [TapNeighborhood]) -> String {
    String(neighborhoods.map(\.literal))
  }

  /// The intrinsic sloppiness of the typing: how far the fingers landed from the keys
  /// they actually struck. The commit policy compares a correction against this rather
  /// than against zero, because a user typing carelessly should not thereby lose their
  /// corrections, and a user typing precisely should not have them forced on.
  public func literalCost(for neighborhoods: [TapNeighborhood]) -> Double {
    neighborhoods.reduce(0) { $0 + $1.candidates[0].cost }
  }

  // MARK: - The search

  public func candidates(for neighborhoods: [TapNeighborhood], limit: Int = 8) -> [Candidate] {
    guard !neighborhoods.isEmpty else { return [] }
    let tapCount = neighborhoods.count

    // Layer = node depth + taps consumed. Every transition increases it by one, so
    // walking layers in order visits each state after everything that can reach it.
    var layers: [[StateKey: Double]] = Array(
      repeating: [:], count: maxDepth(tapCount) + tapCount + 1)
    layers[0][StateKey(node: 0, taps: 0, edits: 0)] = 0

    var results: [Candidate] = []

    for layer in 0..<layers.count {
      var states = Array(layers[layer])
      guard !states.isEmpty else { continue }

      // Prune to the beam. Sorted by cost, then by the state itself, so that which
      // states survive a tie never depends on dictionary ordering.
      if states.count > Tuning.beamWidth {
        states.sort {
          $0.value == $1.value
            ? ($0.key.node, $0.key.taps, $0.key.edits) < ($1.key.node, $1.key.taps, $1.key.edits)
            : $0.value < $1.value
        }
        states.removeSubrange(Tuning.beamWidth...)
      }

      for (state, cost) in states {
        // A complete word: the trie node is terminal and every tap has been consumed.
        if state.taps == tapCount {
          for index in lexicon.entryIndices(at: state.node) {
            results.append(
              Candidate(
                reading: Reading(lexicon.entries[index]), cost: cost, edits: state.edits))
          }
        }

        let children = lexicon.children(of: state.node)
        guard !children.isEmpty || state.taps < tapCount else { continue }

        if state.taps < tapCount {
          let neighborhood = neighborhoods[state.taps]

          // Match: this tap meant this letter.
          for (letter, stepCost) in neighborhood.candidates {
            guard let next = children[letter] else { continue }
            relax(
              &layers, layer + 1,
              StateKey(node: next, taps: state.taps + 1, edits: state.edits),
              cost + stepCost)
          }

          // Substitution: this tap meant a letter that is not near the key it struck, which
          // is a misspelling rather than a mistype. Only letters outside the neighbourhood,
          // because the ones inside it are already reachable above at no edit at all.
          if state.edits < Tuning.maxEdits {
            for (letter, next) in children where neighborhood.cost(of: letter) == nil {
              relax(
                &layers, layer + 1,
                StateKey(node: next, taps: state.taps + 1, edits: state.edits + 1),
                cost + Tuning.substitutionPenalty)
            }
          }

          // Insertion: this tap was a stray, and the word does not account for it.
          if state.edits < Tuning.maxEdits {
            relax(
              &layers, layer + 1,
              StateKey(node: state.node, taps: state.taps + 1, edits: state.edits + 1),
              cost + Tuning.insertionPenalty)
          }

          // Transposition: these two taps arrived in the other order. Two taps and two
          // trie edges at once, which is why it lands two layers on rather than one.
          //
          // The costs are the honest ones: this tap is charged for meaning the *second*
          // letter and the next tap for meaning the *first*, so a swap of two keys far
          // apart still pays for the distance and only the reordering is discounted.
          if state.edits < Tuning.maxEdits, state.taps + 1 < tapCount {
            let nextNeighborhood = neighborhoods[state.taps + 1]
            for (firstLetter, firstCost) in nextNeighborhood.candidates {
              guard let middle = children[firstLetter] else { continue }
              let grandchildren = lexicon.children(of: middle)
              guard !grandchildren.isEmpty else { continue }
              for (secondLetter, secondCost) in neighborhood.candidates {
                // Swapping a letter with itself is not a swap; it is the match transition
                // above, and admitting it here would price the same reading twice.
                guard secondLetter != firstLetter,
                  let next = grandchildren[secondLetter]
                else { continue }
                relax(
                  &layers, layer + 2,
                  StateKey(node: next, taps: state.taps + 2, edits: state.edits + 1),
                  cost + firstCost + secondCost + Tuning.transpositionPenalty)
              }
            }
          }
        }

        // Omission: the word has a letter here that never got tapped.
        if state.edits < Tuning.maxEdits {
          for (_, next) in children {
            relax(
              &layers, layer + 1,
              StateKey(node: next, taps: state.taps, edits: state.edits + 1),
              cost + Tuning.omissionPenalty)
          }
        }
      }
    }

    // Ties break first towards the reading that supposed least: fewer edits, then the
    // entry that changes nothing, then the inserted text. Never on discovery order: a
    // ranking that depends on how a dictionary happened to enumerate is not
    // mechanistically predictable, however deterministic its scores are.
    return Self.ranked(results, limit: limit)
  }

  /// Sorts readings and keeps the cheapest of each distinct text.
  ///
  /// **At equal cost, the reading that supposed less about what happened wins.** Cost is
  /// distance plus penalties and two readings can arrive at the same number by different
  /// routes: one explaining every tap as struck, the other supposing a letter was dropped
  /// or added. The first is a smaller claim about the person and it goes first.
  ///
  /// The case this was written from, measured 2026-09-08 at 430pt: typing `seperate`
  /// reaches `separate` at 2.500 with **zero edits**, because `a` is inside the
  /// neighbourhood of the `e` that was struck, and `desperate` at 2.500 with **one**. They
  /// tied, `desperate` won on the alphabet, and the word the person typed eight of nine
  /// letters of came second. Nothing about the costs was wrong; the tie-break was.
  ///
  /// Then ties break towards the entry that changes nothing — where `well` and `we'll`
  /// match a tap sequence equally well, the plain word wins, because a keyboard whose
  /// virtue is predictability should not reach for the apostrophe on a coin toss. Beyond
  /// that they break on the inserted text, never on discovery order: a ranking that
  /// depends on how a dictionary happened to enumerate is not mechanistically predictable,
  /// however deterministic its scores are.
  static func ranked(_ readings: [Candidate], limit: Int) -> [Candidate] {
    var sorted = readings
    sorted.sort { a, b in
      let aCost = Tuning.comparableCost(a.cost)
      let bCost = Tuning.comparableCost(b.cost)
      if aCost != bCost { return aCost < bCost }
      if a.edits != b.edits { return a.edits < b.edits }
      let aPlain = a.reading.isPlain
      let bPlain = b.reading.isPlain
      if aPlain != bPlain { return aPlain }
      return a.text < b.text
    }
    var seen = Set<String>()
    var unique: [Candidate] = []
    for candidate in sorted where seen.insert(candidate.text).inserted {
      unique.append(candidate)
      if unique.count == limit { break }
    }
    return unique
  }

  // MARK: - Splits

  /// Readings of these taps as several words, where some of the taps were the spaces
  /// between them.
  ///
  /// **A split is not a transition in the search, and that is the whole design.** The beam
  /// already has a transition shaped exactly like a free edit inserted anywhere at a fixed
  /// price — `omissionPenalty` follows a trie edge without consuming a tap and without ever
  /// reading a neighbourhood. Letting a space through that door would make `together` into
  /// `to get her` for the cost of one omission, at any position, with nothing about the
  /// typing to justify it.
  ///
  /// So a split is built here instead, out of the two things that do look at what happened:
  ///
  /// **The tap that becomes a space has to have the space bar in its own neighbourhood**,
  /// and it is charged the same distance any other letter would be. The space bar is row 3
  /// and `neighborhood(for:)` reads the 3x3 block around the key that was struck, so only
  /// rows 2 and 3 carry a space candidate at all. `isnthere` splits at its `n`, which is
  /// row 2 and sits directly above the space bar. `together` would have to split at `g` or
  /// `h`, which are row 1 and carry no space at any price, and it would need two of them
  /// besides.
  ///
  /// **And every other tap keeps the letter it landed on.** Each piece has to be a word whose
  /// tap form is exactly what those taps literally say. A split is already one supposition
  /// about the typing — that a tap meant a space — and a reading that also re-letters its
  /// way to two words is supposing twice. That is the same judgement A.29 makes about
  /// edits, and it is not free: `jonah` at dead centre reaches `ho ah` by moving one tap
  /// from `j` to `h`, which is a real cost of 1.0 and still lands inside a five-tap word's
  /// slack of 2.5. Requiring the pieces to be literal is what stops it, and it stops the
  /// whole class rather than that word.
  ///
  /// **Both of those are choices this keyboard is making, not laws of the algorithm.** They
  /// hold only while splits are built this way, and two tests hold them:
  /// `aTapAwayFromTheSpaceBarCannotSplit` and `aSplitReadsEveryOtherTapLiterally`. The
  /// moment a split can be reached through the omission transition the first guarantee is
  /// gone and nothing else in the code would notice. SPEC.md A.34.
  ///
  /// **The number of words is not bounded here, and it never was a number.** This was a walk
  /// over one cut point, so two words was the most that could be expressed and a run of
  /// three words typed without spaces had no reading at all — not a rejected one, an absent
  /// one. What replaces it is a walk over prefixes: `partials[i]` holds the readings of the
  /// first `i` taps that end exactly on a word boundary, and each one is extended by
  /// charging one tap to the space bar and reading the taps after it as another word. Every
  /// extension pays for its own space at the distance the finger actually was from the
  /// space bar, so a reading with three words has paid twice and competes on those terms.
  /// A ceiling is not needed to stop `together` becoming `to get her`; the price is.
  ///
  /// **A space does not have to have been struck, and that is the second kind of space here.**
  /// Charging a tap to the space bar is the only way a split could be built until 2026-09-09,
  /// which meant a run of N taps could only split into pieces totalling N - 1 letters:
  /// `isnthere` has the spare tap and `thankyou` does not, so `thank you` was a reading that
  /// could not be expressed rather than one that lost. The walk now extends a prefix both
  /// ways at every boundary — spending the tap, or spending none and paying
  /// `Tuning.spaceOmissionPenalty` — and the second kind carries an edit, because it puts in
  /// a character nobody typed. That is what keeps it in the bar and out of the commit rule.
  ///
  /// **A piece of one tap may only be `a` or `i`, and the rule is a set rather than a
  /// minimum length.** Going from two pieces to any number introduced a class of junk the
  /// old shape could not express — a stray letter stranded in the middle, `government`
  /// reading as `govern e t` and `convince` as `con in e` — because the lexicon carries all
  /// twenty-six letters as entries. `Tuning.standaloneLetters` is what removes it.
  ///
  /// **A minimum length of two was the obvious rule and it is the wrong one.** Measured
  /// 2026-09-07 over fourteen constructed run-ons at perfect taps: it takes `i am`,
  /// `i know` and `i will be`, which are the case this feature exists for, and it still
  /// leaves `himself` reading as `hi self`, whose shortest piece is two.
  ///
  /// **Known limit, and it predates the multi-piece walk:** `into` still reads as `i to`
  /// and `about` as `a out`, edit-free and cheap. Neither can be committed, because the
  /// commit rule never replaces a word the user actually typed, and both are real words.
  /// **Over the thirty real words in that probe a false split never reached the middle
  /// slot** — the intact word was the top reading at cost 0.00 every time, and the split
  /// sat second or third. That is a statement about those thirty words typed dead centre,
  /// not about anybody's typing.
  public func splits(for neighborhoods: [TapNeighborhood], limit: Int = 8) -> [Candidate] {
    // Every piece is at least one tap, and the shortest split that is worth building is two
    // pieces plus the tap a struck space would spend. Three is kept as the floor now that a
    // space can also be omitted, because the only two-tap split an omitted space could reach
    // is a pair of standalone letters — `a i` and `i a` — which is junk in every field.
    let tapCount = neighborhoods.count
    guard tapCount >= 3 else { return [] }

    // **A run that already spells a word is not split, and the cost cannot decide this.**
    //
    // Measured 2026-09-09 at perfect taps: every reading that omits a space costs exactly
    // `spaceOmissionPenalty`, because the taps are all read literally and nothing else is
    // charged. `thank you`, `good morning`, `tog ether` and `key board` all come to 1.50.
    // So the penalty separates a split from a single-word correction and it cannot separate
    // a wanted split from junk — raising it moves all four together and lowering it moves
    // all four together. There is no number here to tune.
    //
    // What does separate them is the run itself. `together` and `keyboard` are words and
    // `thankyou` and `goodmorning` are not, and a person who typed a word meant that word:
    // it is the same rule the commit policy states as "a word the user actually typed is
    // never replaced", applied one step earlier so the junk reading is never built rather
    // than built and then beaten. It also retires two known limits of the struck-space
    // walk in the same motion — `into` reading as `i to` and `about` as `a out` — which
    // survived only because nothing had asked whether the whole run was already a word.
    //
    // **The tap form and not the insertion**, matching `correction(for:)`: `dont` is in the
    // lexicon with `don't` as its insertion, and a run that has a rewrite waiting for it is
    // not a word the person finished typing.
    let literal = String(neighborhoods.map(\.literal))
    guard !lexicon.entries(forTapForm: literal).contains(where: { $0.insertion == literal })
    else { return [] }

    // Literal costs are additive over taps, so one running total answers what any piece of
    // the run costs without re-summing it for every partial reading that ends there.
    var literalPrefix = [Double](repeating: 0, count: tapCount + 1)
    for index in 0..<tapCount {
      literalPrefix[index + 1] = literalPrefix[index] + neighborhoods[index].candidates[0].cost
    }

    // The words the taps in `[from, to)` literally spell, looked up once per piece rather
    // than once per partial reading that could end with it.
    var wordsForPiece: [Int: [LexiconEntry]] = [:]
    func words(from: Int, to: Int) -> [LexiconEntry] {
      let key = from * (tapCount + 1) + to
      if let cached = wordsForPiece[key] { return cached }
      let form = String(neighborhoods[from..<to].map(\.literal))
      // A single tap is only a word if it is one of the letters that stands alone. The
      // filter is here, where every piece of every reading is looked up, so a stranded
      // letter is not a reading that gets rejected later — it is one that is never built.
      let found =
        form.count == 1 && !Tuning.standaloneLetters.contains(form.first!)
        ? []
        : lexicon.entries(forTapForm: form)
      wordsForPiece[key] = found
      return found
    }

    /// A reading of the first `index` taps that ends on a word boundary: the words so far,
    /// what they and the spaces between them have cost, and how many of those spaces were
    /// never struck.
    struct Partial {
      var words: [LexiconEntry]
      var cost: Double
      var edits: Int
    }

    // `partials[i]` covers taps `[0, i)` exactly, with tap `i - 1` the last letter of the
    // last word and no space after it. A single word is the base case, and every longer
    // reading is one of these plus a space plus another word.
    var partials: [[Partial]] = Array(repeating: [], count: tapCount + 1)
    for end in 1...tapCount {
      for entry in words(from: 0, to: end) {
        partials[end].append(Partial(words: [entry], cost: literalPrefix[end], edits: 0))
      }
    }

    var found: [Candidate] = []

    /// Extends every reading in `reachable` with one more word, the taps for which begin at
    /// `start`.
    ///
    /// **The two kinds of space differ in this call and nowhere else**, which is the point of
    /// it being one function: a struck space has spent the tap at the boundary, so the next
    /// word starts after it and pays that tap's distance to the space bar; an omitted space
    /// has spent no tap at all, so the next word starts *at* the boundary and pays
    /// `spaceOmissionPenalty`. Everything downstream — the beam, the piece lookup, the
    /// running cost, what gets recorded as a complete reading — is the same walk either way.
    func extend(from start: Int, spaceCost: Double, spaceEdits: Int, over reachable: [Partial]) {
      // A word after the space needs at least one tap of its own.
      guard start + 1 <= tapCount else { return }
      for end in (start + 1)...tapCount {
        let next = words(from: start, to: end)
        guard !next.isEmpty else { continue }
        let pieceCost = literalPrefix[end] - literalPrefix[start]
        for partial in reachable where partial.edits + spaceEdits <= Tuning.maxEdits {
          for entry in next {
            let extended = Partial(
              words: partial.words + [entry],
              cost: partial.cost + spaceCost + pieceCost,
              edits: partial.edits + spaceEdits,
            )
            partials[end].append(extended)
            if end == tapCount {
              found.append(
                Candidate(
                  reading: Reading(extended.words[0], Array(extended.words.dropFirst())),
                  cost: extended.cost, edits: extended.edits))
            }
          }
        }
      }
    }

    for boundary in 1..<tapCount {
      guard !partials[boundary].isEmpty else { continue }

      // Bounded for the same reason the beam is: how long a keystroke takes must not depend
      // on how many words happen to look like what is being typed. Cheapest first, then by
      // the text, so which readings survive a tie never depends on discovery order.
      var reachable = partials[boundary]
      if reachable.count > Tuning.beamWidth {
        reachable.sort {
          Tuning.comparableCost($0.cost) == Tuning.comparableCost($1.cost)
            ? $0.words.map(\.insertion).joined(separator: " ")
              < $1.words.map(\.insertion).joined(separator: " ")
            : Tuning.comparableCost($0.cost) < Tuning.comparableCost($1.cost)
        }
        reachable.removeSubrange(Tuning.beamWidth...)
      }

      // The space the finger struck. The tap at `boundary` is the one being read as it, so
      // that tap has to have the space bar in its own neighbourhood and is charged the
      // distance to it. No edit: every tap is still accounted for.
      if let struck = neighborhoods[boundary].cost(of: " ") {
        extend(from: boundary + 1, spaceCost: struck, spaceEdits: 0, over: reachable)
      }

      // The space that was never struck. No tap is spent, so the word after it starts at the
      // boundary itself. It is an edit because it puts in a character nobody typed, which is
      // what keeps it out of the commit rule while leaving it in the bar.
      extend(
        from: boundary, spaceCost: Tuning.spaceOmissionPenalty, spaceEdits: 1, over: reachable)
    }

    return Self.ranked(found, limit: limit)
  }

  /// Every reading of these taps, single words and splits together, best first.
  ///
  /// This is what the bar and the commit rule ask for. `candidates(for:)` stays the
  /// single-word search underneath it, because a split is built out of two of those.
  public func readings(for neighborhoods: [TapNeighborhood], limit: Int = 8) -> [Candidate] {
    Self.ranked(
      candidates(for: neighborhoods, limit: limit) + splits(for: neighborhoods, limit: limit),
      limit: limit)
  }

  private func relax(
    _ layers: inout [[StateKey: Double]], _ layer: Int, _ key: StateKey, _ cost: Double
  ) {
    guard layer < layers.count else { return }
    if let existing = layers[layer][key], existing <= cost { return }
    layers[layer][key] = cost
  }

  /// How deep the search may go: the tap count plus the edits it is allowed to spend
  /// inventing letters nobody typed.
  private func maxDepth(_ tapCount: Int) -> Int { tapCount + Tuning.maxEdits }
}

/// One position in the search: how far into a word, how far into the taps, and how
/// many slips have been forgiven to get here. Hoisted to file scope so the relaxation
/// helper can name it.
private struct StateKey: Hashable {
  let node: Int
  let taps: Int
  let edits: Int
}
