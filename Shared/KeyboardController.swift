// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md section 6.3 for what a word boundary commits, and PRIVACY.md for the claim
//   that nothing here outlives the word being typed.

import CoreGraphics
import Foundation

/// What the field being typed into says it wants.
///
/// A translation of the `UITextInputTraits` every host's text input already carries, into
/// the terms this routing uses. Translated at the host boundary rather than read here, for
/// two reasons. `Shared/` stays clear of the extension-only half of UIKit, as it does for
/// everything else. And every member of `UITextInputTraits` is an `@optional` protocol
/// requirement, which Swift imports as an optional — `proxy.returnKeyType` has type
/// `UIReturnKeyType?` — so the fallback for "the field did not say" is decided once, in one
/// place, instead of at each use. SPEC.md section 11.
public struct DocumentTraits: Sendable, Equatable {
  /// `UIReturnKeyType`, minus the distinctions stock does not draw: `.google` and
  /// `.yahoo` are search keys from before those were separate products and stock labels
  /// both the same as `.search`.
  public enum ReturnKey: Sendable, Equatable {
    /// The field asked for nothing, so the key is the plain grey one with stock's ↵.
    case newline
    case go
    case search
    case send
    case join
    case next
    case route
    case done
    case emergencyCall
    case `continue`

    /// Stock fills every one of these but `.newline` in blue. Named here rather than in
    /// the view because it is what the case *is*, not how it is drawn.
    public var isAction: Bool { self != .newline }
  }

  /// Which capital the field wants, in `UITextAutocapitalizationType`'s four kinds.
  public enum Autocapitalization: Sendable, Equatable {
    case none
    case words
    case sentences
    case allCharacters
  }

  public var autocapitalization: Autocapitalization

  /// What the field asked its return key to be.
  ///
  /// This used to be the word to draw, a `String?`, on the reasoning that drawing it was
  /// the only thing done with it. That was wrong twice over. **iOS 26 draws glyphs, not
  /// words, for at least two of these** — measured 2026-09-05, a right arrow for `.go` in
  /// Safari's address bar and a magnifier for `.search` in a Contacts search field, both
  /// beside this keyboard on the same simulator. And an action return key is blue where a
  /// plain one is grey, which is a fact about the key rather than about its caption. A
  /// string could carry neither, so the case is carried instead and the drawing is
  /// decided where the drawing happens.
  public var returnKey: ReturnKey

  /// A password field. Nothing is stored either way — PRIVACY.md is unchanged — but the
  /// candidate bar would otherwise print the password in the largest type on screen.
  public var isSecure: Bool

  /// Whether the quote keys may insert curly characters.
  ///
  /// `UITextInputTraits.smartQuotesType` has three values and only one of them is a
  /// refusal: `.no` means the field wants the plain ASCII quote, and `.default` and
  /// `.yes` both leave the keyboard to decide. `SmartPunctuation` explains what is
  /// decided and what was measured; this is only the field's veto.
  public var smartQuotes: Bool

  /// Whether `--` and `...` may be replaced by a dash and an ellipsis.
  ///
  /// `UITextInputTraits.smartDashesType` is the field's half of it, with the same three
  /// values and the same single refusal as `smartQuotes`; Settings' switch is the other half
  /// and is read where the key is struck. The ellipsis follows it, because both replace text
  /// already in front of the cursor; whether stock ties the ellipsis to this trait was not
  /// measured, since no field asking for `.no` has been found to try. SPEC.md Appendix A.114.
  public var smartDashes: Bool

  /// The field asked for its return key to be disabled while there is nothing to submit,
  /// which is `UITextInputTraits.enablesReturnKeyAutomatically`.
  ///
  /// The name is UIKit's and the behaviour drawn from it is stock's, and the two do not
  /// quite agree — see `returnKeyIsDimmed`, which is where the observed rule lives.
  public var enablesReturnKeyAutomatically: Bool

  /// Which bottom row stock gives this field.
  ///
  /// This was `wantsPeriodKey: Bool` until 2026-09-06, when the other three fields were
  /// finally put in front of a stock keyboard. A URL field has no space bar at all, so
  /// "the standard row, and also a period" was never going to describe them: the field
  /// picks a row. All four were measured on the 402pt simulator the same afternoon —
  /// `BottomRow` carries the numbers, SPEC.md Appendix A.39 the account.
  public var bottomRow: BottomRow

  public init(
    autocapitalization: Autocapitalization = .sentences,
    returnKey: ReturnKey = .newline,
    isSecure: Bool = false,
    smartQuotes: Bool = true,
    smartDashes: Bool = true,
    enablesReturnKeyAutomatically: Bool = false,
    bottomRow: BottomRow = .standard,
  ) {
    self.autocapitalization = autocapitalization
    self.returnKey = returnKey
    self.isSecure = isSecure
    self.smartQuotes = smartQuotes
    self.smartDashes = smartDashes
    self.enablesReturnKeyAutomatically = enablesReturnKeyAutomatically
    self.bottomRow = bottomRow
  }

  /// What holds when the field says nothing. `.sentences` is UIKit's own documented
  /// default for `autocapitalizationType`, not a preference of this project's.
  public static let unspecified = DocumentTraits()
}

/// Somewhere text can be inserted and deleted, and read back as far as the cursor.
///
/// The keyboard extension's destination is the host app's text field, reached through
/// `UITextDocumentProxy`. The container app's destination is a text view on screen. This
/// What the shift key is doing, which is three things and not two.
///
/// This was a `Bool` until 2026-09-05, and the missing state was caps lock: a double tap
/// did what a single tap does, so the only way to type two capitals in a row was to hold
/// the field in `.allCharacters`. Off and one-shot both read as "not locked" and one-shot
/// and locked both read as "shifted", so neither pair collapses into a flag without losing
/// the other distinction. Stock draws the difference too — a latched shift is a barred
/// arrow, not a filled one.
public enum ShiftState: Sendable, Equatable {
  /// The next letter comes out as it is drawn on the key.
  case off
  /// The next letter is capitalized, and then the shift releases itself.
  case oneShot
  /// Every letter is capitalized until the shift key is struck again. Auto-shift does
  /// not clear this; only a strike does.
  case locked

  /// How a word begun while the shift stands here is committed when it is *replaced* — a
  /// correction under caps lock comes out `HELLO`, under a one-shot shift `Hello`. What
  /// was typed is not cased by this: each tap records the shift it landed under, and the
  /// literal is read back from that. See `WordCasing` and `WordInProgress.Element`.
  var wordCasing: WordCasing {
    switch self {
    case .off: return .lower
    case .oneShot: return .capitalized
    case .locked: return .upper
    }
  }
}

/// Where a run of text going into the document came from.
///
/// A set rather than an enum because a presentation can have had both, and because the
/// two questions asked of it want different members of it rather than a summary. See
/// `KeyboardController.inputSincePresentation`, which is the only value of this type.
public struct DocumentInput: OptionSet, Sendable, Equatable {
  public let rawValue: Int

  public init(rawValue: Int) {
    self.rawValue = rawValue
  }

  /// Text the user tapped out on this keyboard, including a bubble they chose.
  public static let keys = DocumentInput(rawValue: 1 << 0)

  /// Text that arrived off the clipboard through the paste control. Nothing about it is
  /// kept or scored; see `KeyboardController.insertPastedText(_:)`.
  public static let clipboard = DocumentInput(rawValue: 1 << 1)
}

/// protocol is the whole of what the routing needs from either, which is what lets the
/// same code drive both — and it means the routing can be tested without a keyboard
/// extension, a host app, or a simulator.
///
/// Main-actor isolated because every implementation of it is a piece of UIKit: the host
/// app's text field over `UITextDocumentProxy`, or a text view. Marking it here rather
/// than annotating each conformance is what lets `KeyboardController` hold one without
/// Swift 6 having to assume it might be touched from another thread.
@MainActor
public protocol TextDocument: AnyObject {
  /// What sits before the insertion point, as much of it as the host will give.
  ///
  /// A keyboard has to be able to look at the field it is typing into, not only push
  /// text at it: capitalizing the start of a sentence is a fact about where the cursor
  /// is, and no amount of remembering what this keyboard itself typed can establish it.
  /// `UITextDocumentProxy.documentContextBeforeInput` is exactly this, and is `nil` when
  /// nothing precedes the caret: Messages and Safari both report `nil` there, measured in
  /// SPEC.md A.87, so every reader here takes `nil` as nothing before the caret.
  var textBeforeInput: String? { get }

  /// What sits after the insertion point, as much of it as the host will give:
  /// `UITextDocumentProxy.documentContextAfterInput`. Read for one thing, whether a space is
  /// already there when a suggestion would bring one.
  var textAfterInput: String? { get }

  /// The text the person has selected in the field, or `nil` when nothing is.
  ///
  /// A host tells a keyboard extension about a selection through `textDidChange` with
  /// `UITextDocumentProxy.selectedText` set, and through nothing else: measured in three
  /// fields across Messages and Safari on 2026-09-10, where `selectionDidChange` never
  /// fired at all (SPEC.md Appendix A.87). So this is read inside `documentDidChange()`, and
  /// a selection is one more input the strip can be about. A document that cannot report
  /// one answers `nil`, which is the default below.
  var selectedText: String? { get }

  /// What the field wants of the keyboard. A host that cannot say returns
  /// `.unspecified`; the container app's try-it surface does exactly that.
  var traits: DocumentTraits { get }

  /// The identity of the field this document is, or `nil` for a document that cannot say.
  ///
  /// `UITextDocumentProxy.documentIdentifier` is a `UUID` Apple documents as "the unique
  /// identifier for the document ... Use the identifier to distinguish between documents"
  /// (read 2026-09-15). A dictation is bound to the field it began in by this value, so text
  /// never lands in a field other than the one it was spoken into (SPEC.md A.91, target
  /// binding). A test double, or the container app's try-it surface, answers `nil` — the
  /// default below — and a `nil` identity does not gate insertion, which is the pre-binding
  /// behaviour for a document that never had one.
  var documentIdentifier: UUID? { get }

  func insertText(_ text: String)
  func deleteBackward()

  /// Moves the insertion point by whole characters, forward for a positive offset.
  ///
  /// **Characters and not points, because that is the only unit either host can take.**
  /// `UITextDocumentProxy.adjustTextPosition(byCharacterOffset:)` counts characters and
  /// tells the keyboard nothing about where they are on screen, so the space bar's
  /// trackpad has to convert the finger's travel into characters before it gets here.
  /// `CursorTrackpad` is where that conversion lives and what it costs. An offset that
  /// would leave the document is clamped by the host, not here.
  func moveCursor(byCharacterOffset offset: Int)
}

extension TextDocument {
  /// Nothing after the caret, for a document that cannot say.
  public var textAfterInput: String? { nil }

  /// No selection, for a document that has no way to report one. The two real adapters
  /// override it; a test double that does not is a document in which nothing is ever
  /// selected, which is what most of them are.
  public var selectedText: String? { nil }

  /// No field identity, for a document that has no real field. The keyboard's `ProxyDocument`
  /// overrides it with the proxy's `documentIdentifier`; a test double that does not is a
  /// document with no identity, which does not gate dictation insertion (SPEC.md A.91).
  public var documentIdentifier: UUID? { nil }
}

/// What the strip is about: a run of taps, or text the person selected.
///
/// **One value rather than a run beside an optional selection**, so that
/// "a run in progress and a selection at once" is not a state the controller can hold: the
/// host replaces a selection with whatever is typed next, so the moment a key lands the
/// selection is gone and the run has begun, and the type says exactly that. The run is
/// resolved into a bar and a boundary decision (`Predictor.resolve`); a selection is
/// resolved into one offer to replace it (`Predictor.replacement(forSelection:)`), which is
/// how stock draws it (SPEC.md Appendix A.86).
public enum TypingInput: Sendable {
  case run(WordInProgress)
  case selection(String)
  /// The word just swiped, until anything else is typed. It is not a run: it has no taps to
  /// score again, a boundary has nothing to correct in it, and a delete takes it whole.
  case swiped(SwipedWord)
  /// A word taken from the strip, and the space that came with it, until anything else is typed.
  /// The space is the keyboard's and not the person's, so the next character decides whether it
  /// stands: a space struck by hand is this one, and closing punctuation takes it back.
  case suggested(Suggestion)
  /// A suggestion whose space was just deleted. The caret is at the end of the word the strip put
  /// in, and the strip offers back what that word replaced, until anything else happens. Stock draws
  /// this offer under the word, in the host, where a keyboard cannot draw; here it is the left
  /// bubble, whose job is already "what you typed". SPEC.md Appendix A.109.
  case offeringBack(Suggestion)
}

/// A word taken from the strip, and the text in the field it replaced.
public struct Suggestion: Sendable, Equatable {
  public let text: String
  public let replaced: String
}

/// A word a stroke was read as, and the other words the stroke could have been, best first.
/// Every one of them is cased as it goes into the field.
public struct SwipedWord: Sendable, Equatable {
  public let text: String
  public let others: [String]

  /// What the strip shows: the word in the field, then the two best of the rest.
  var bar: CandidateBar {
    CandidateBar(literal: text, primary: others.first, secondary: others.dropFirst().first)
  }
}

/// Everything that happens between a finger landing on a key and text appearing.
///
/// This is deliberately not in the extension. Routing is where a keyboard's real
/// behaviour lives — what a space commits, what delete undoes, when a word ends — and
/// putting it behind `UIInputViewController` would make all of it reachable only by
/// installing a keyboard and typing on it by hand.
///
/// Nothing here persists. `word` is reset at every boundary, and there is no history,
/// no buffer of past words and no accumulating state of any kind. See PRIVACY.md.
@MainActor
public final class KeyboardController {
  public private(set) var geometry: KeyboardGeometry
  /// Which plane is drawn. Read off `visit`, which is where the whole of the plane's
  /// state lives; see `PlaneVisit`.
  public var plane: Plane { visit.plane }

  /// Where the keyboard is, and whether the run of characters it went there for has begun.
  ///
  /// **One fact and not two.** The numbers and symbols planes are entered to type a run of
  /// characters, and a space is what ends that run and hands the keyboard back — but only
  /// once there is a run to end. Holding "which plane" and "has anything been struck
  /// there" as two variables beside each other is what would let a space struck as the
  /// very first thing on the numbers plane end a run that never started.
  ///
  /// **Measured on stock, 2026-09-06**, Messages' compose field on the 402pt simulator,
  /// reading the top-left cap's ink out of each screenshot rather than trusting the tap:
  ///
  ///     123, then space                    stays on numbers   (twice)
  ///     123, then 1, then space            back to letters
  ///     123, then. , then space           back to letters
  ///     123, #+=, then [ , then space      back to letters, not to numbers
  ///
  /// **Not measured:** whether delete arms it, what a return key does, and whether a space
  /// struck as the first key after `#+=` leaves the symbols plane alone the way it leaves
  /// the numbers plane alone. The first two are left doing nothing here; the third follows
  /// from the rule as written and has not been checked against stock.
  private struct PlaneVisit {
    var plane: Plane = .letters
    /// Whether a key on this plane has put anything in the document yet. Meaningless on
    /// the letters plane, where a space is what a tap *resolved to* and `strike(_:at:)`
    /// handles it.
    var hasStruck = false

    /// The letters plane with nothing struck, which is both where the keyboard starts and
    /// where a space on another plane sends it.
    static let letters = PlaneVisit()
  }

  private var visit = PlaneVisit()
  /// Set from the document rather than remembered: see `updateAutoShift`. The `oneShot`
  /// here is only what holds until the first look, which `init` takes immediately.
  public private(set) var shift: ShiftState = .oneShot

  /// Whether the next letter comes out capitalized. Both shifted states say yes; what
  /// separates them is what happens to the state afterwards.
  public var isShifted: Bool { shift != .off }

  /// How long after a shift strike a second one still latches. Stock's window is around
  /// a third of a second; this was not measured off a stock keyboard, it is the standard
  /// double-tap interval and it feels right. Section 10 has it as a tunable.
  static let capsLockWindow: TimeInterval = 0.3

  /// When the shift key was last struck, on the clock the caller passes to `handle`.
  /// Only a strike moves it, so auto-shift arming the key cannot look like a first tap.
  private var lastShiftTap: TimeInterval = -.greatestFiniteMagnitude
  public private(set) var bar: CandidateBar = .empty

  /// What the field asked for, re-read whenever the document changes. See
  /// `DocumentTraits`; `.unspecified` until a document has been looked at.
  public private(set) var traits: DocumentTraits = .unspecified

  /// What has gone into the document since the keyboard came up.
  ///
  /// It is a set rather than a flag because two different things ask about it and they
  /// are not asking the same question. The dimmed return key wants to know whether the
  /// field has been given anything at all, and a paste counts. The paste offer wants to
  /// know whether the user has started typing, and a paste does not — a keyboard that
  /// takes the offer away the moment you use it is answering a question nobody asked.
  ///
  /// One flag did both jobs until 2026-09-08 and the two readings disagreed on exactly
  /// one case, which is the case a person notices: the flag presumed something about the
  /// user's use case that was not true. Recording the origin instead of a verdict means the
  /// next reader with a third question can answer it here rather than adding a flag.
  public private(set) var inputSincePresentation: DocumentInput = []

  /// Everything the strip's rule looks at, in one value.
  ///
  /// **The controller does not decide what the strip carries.** It says what is true about
  /// the typing and `BarRule` decides, so a change to the rule is an edit in one file and
  /// nothing here moves. The controller is a deep module, so the logic can change later without
  /// changing the wiring between the key and clipboard modules.
  ///
  /// **Two fields came out of this on 2026-09-08 and are not carried unread.** `BarRule`
  /// rule 5 stopped hiding the paste offer for anything about the typing, so
  /// `isTypingAWord` and `hasTypedSincePresentation` had nothing left to answer. They were
  /// carried unread once before, briefly, and that was
  /// cheap because the rule reversed back onto them. This time they are removed outright; `inputSincePresentation` still exists for the dimmed return key, which
  /// is the broad question and was always kept apart from this narrow one.
  public var typingState: TypingState {
    TypingState(candidates: bar, replacement: replacement, isSecure: traits.isSecure)
  }

  /// Whether a pasted link has its tracking parameters taken off on the way in.
  ///
  /// **A closure rather than a stored value, and it is asked at the paste rather than at
  /// build time**, for the same reason `BarRule.offer` is one: the setting lives in the
  /// shared container and a person can change it in the app while the keyboard is on screen.
  ///
  /// **The cleaning is here and not in either paste handler**, because there are two of them
  /// — the extension's and the container app's — and a rule that lived in both could
  /// disagree with itself. Both go through this method, so there is one place where a paste
  /// becomes text in a field and one place where the decision is made.
  public var cleansPastedLinks: @Sendable () -> Bool = { SharedSettings.cleansLinksOnPaste }

  /// How readily a word boundary autocorrects. Handed to every `Predictor` this builds so the
  /// commit policy reads the app's setting live. It is injected at `init` — the app leaves
  /// the default, which reads the shared setting, and a test passes a level so the
  /// correction path does not depend on whatever the last session left in the simulator's
  /// shared container. `SharedSettings.autocorrection` and SPEC.md section 6.3.
  public var autocorrection: @Sendable () -> Autocorrection = { SharedSettings.autocorrection }

  /// Whether a second space makes a period, which is iOS's "." Shortcut switch. Injected for
  /// the same reason `autocorrection` is: a test states the switch rather than inheriting
  /// whatever the simulator's preferences say. `PeriodShortcut` and SPEC.md A.96.
  public var periodShortcut: @Sendable () -> Bool = { PeriodShortcut.isEnabled }

  /// Whether Settings' Smart Punctuation is on, read at each quote, hyphen and period struck.
  /// Injected for the same reason `periodShortcut` is. The field's own refusal is
  /// `DocumentTraits.smartQuotes` and `smartDashes`, and both have to allow it.
  /// `SmartPunctuation` and SPEC.md A.114.
  public var smartPunctuation: @Sendable () -> Bool = { SmartPunctuation.isEnabled }

  /// When the last insertion went in, if it was a space; `nil` once anything else has gone in.
  ///
  /// **The funnel clears it and the space path sets it**, so "the previous insertion was a
  /// space" is the only thing it can mean: a paste, a bubble or a letter between two spaces
  /// goes through `insert` and ends the pair without any of them having to know there is one.
  /// A delete or a cursor move inserts nothing, and whatever it did to the field is read off
  /// the field by `PeriodShortcut.applies`.
  private var lastSpaceInsertion: TimeInterval?

  /// Whether the action return key is drawn greyed out.
  ///
  /// Stock does this and the rule is not the one the trait's name suggests. Measured
  /// 2026-09-06 in a Contacts search field (SPEC.md Appendix A.13): a freshly presented
  /// keyboard on an empty field draws the search key grey; the first keystroke turns it
  /// blue; **deleting back to an empty field leaves it blue**, for the rest of that
  /// presentation; and dismissing and re-presenting greys it again. So it is not "there
  /// is nothing to submit", which would go back to grey — it is "nothing has been typed
  /// yet", which latches.
  ///
  /// Gated on the field's own trait rather than applied everywhere, because Safari's
  /// address bar is empty on a fresh presentation and stock draws its arrow blue there.
  /// Only the action return keys dim; whether stock also dims a plain `↵` in a field that
  /// sets the trait was not tested, and no field that does both was found.
  ///
  /// **And the field has to be empty when the keyboard arrives.** Presented over a field that
  /// already holds text, stock's search key is blue with nothing typed (as seen in Contacts). Both halves are read here, so the latch above still holds: once anything is
  /// typed the first half is false whatever the field holds. SPEC.md Appendix A.109.
  public var returnKeyIsDimmed: Bool {
    traits.returnKey.isAction && traits.enablesReturnKeyAutomatically
      && inputSincePresentation.isEmpty && fieldIsEmpty
  }

  /// Nothing on either side of the caret, as far as the host says.
  private var fieldIsEmpty: Bool {
    (document?.textBeforeInput ?? "").isEmpty && (document?.textAfterInput ?? "").isEmpty
  }

  /// The keyboard has just been put on screen. Re-arms the dimmed return key.
  public func didPresent() {
    inputSincePresentation = []
    face = .keys
    refresh()
  }

  /// What the cap beside `123` is, or `nil` for none. The host answers it from what the
  /// system is offering: see `InputModeKey.forHost(needsSwitchKey:inputModeLanguages:)`.
  ///
  /// It changes the geometry rather than only the drawing, because the cap takes half of
  /// the `123` cell and the space bar starts after it.
  public var inputModeKey: InputModeKey? = nil {
    didSet {
      guard inputModeKey != oldValue else { return }
      if case .emojiSearch(let search) = face { search.keys.inputModeKey = inputModeKey }
      rebuildGeometry()
      refresh()
    }
  }

  /// The bundled English list, kept apart from what the phone supplied so that a word
  /// which has left the phone can leave the keyboard too.
  ///
  /// A trie has no remove, and it should not grow one: taking a word out of a structure
  /// built once at load is a different problem from building it. So a change to
  /// `derivedWords` throws the combined lexicon away and puts the base back, which is the
  /// same operation as the first build and cannot leave a word behind.
  private let baseLexicon: Lexicon
  private var lexicon: Lexicon

  /// The words the phone supplied, on top of the bundled list: the names iOS offers a
  /// keyboard, and the names of the installed apps.
  ///
  /// A `var` for the same reason `textReplacements` is one — the system lexicon arrives
  /// after the keyboard is already on screen. `DerivedWords` is where they are stored
  /// between presentations and which sources are switched on; nothing here knows either.
  public var derivedWords: [LexiconEntry] = [] {
    didSet {
      guard derivedWords != oldValue else { return }
      rebuildLexicon()
      rebuildPredictor()
      refresh()
    }
  }

  private var predictor: Predictor

  /// The person's Text Replacement shortcuts, as the host last told us them.
  ///
  /// A `var` because the answer arrives after the keyboard is already on screen: iOS hands
  /// a keyboard extension its `UILexicon` asynchronously, so the first frame is drawn with
  /// nothing here and the table lands a moment later. Setting it refreshes the bar, which
  /// is why a shortcut typed in that first moment still lights up as soon as the answer
  /// comes back. The container app never sets it and keeps `.none`.
  public var textReplacements: TextReplacements = .none {
    didSet {
      guard textReplacements != oldValue else { return }
      rebuildPredictor()
      refresh()
    }
  }
  /// What the strip is about. See `TypingInput` for why it is one value.
  private var input: TypingInput = .run(WordInProgress())

  /// The run in progress. Reading it while a selection is live gives an empty run, which
  /// is the truth — nothing has been typed since the selection was made — and writing it
  /// ends the selection, which is what typing does in the host.
  private var word: WordInProgress {
    get {
      if case .run(let word) = input { return word }
      return WordInProgress()
    }
    set { input = .run(newValue) }
  }

  /// The offer to replace the selected text, when the input is a selection and the
  /// matcher has one. Read by `typingState`; the view draws it as stock does.
  public private(set) var replacement: String?

  /// Held strongly, and that is the whole of the fix for a keyboard that typed nothing.
  ///
  /// This was `weak`. Both hosts construct their adapter inline — the extension passes
  /// `ProxyDocument(proxy: textDocumentProxy)`, the container app passes
  /// `TextViewDocument(textView)` — so nothing else owned it and it was deallocated the
  /// moment `init` returned. Every `document?.insertText(...)` below then did nothing,
  /// silently, on a device. The tests did not see it because a test holds its fake
  /// document in a local for the length of the test, which is an ownership the real
  /// hosts never have. Nothing a document holds points back here, so owning it is not a
  /// cycle: the controller owns the document, the document owns a proxy or a text view,
  /// and `onChange` is captured weakly by both hosts.
  private var document: TextDocument?

  /// Called whenever the bar, the plane or the shift state changed, so a view can
  /// redraw without polling.
  public var onChange: (() -> Void)?

  /// Where a word kept over the keyboard's own suggestion is written down and, when a person
  /// has asked for that, predicted from so it stops being corrected. `VerbatimSkips` is what
  /// it is; `rebuildLexicon` folds its `entries()` into the matcher.
  ///
  /// **Injected rather than reached for**, so the one decision this file makes about it —
  /// which bubble, and only with a prediction standing — is testable without an app group,
  /// and so that nothing about files is expressible in a controller.
  private let skips: any VerbatimSkipStore

  /// Which emoji the panel puts first. The extension hands over one that keeps a file; every other
  /// keyboard remembers only as long as it lives.
  private let emojiMemory: EmojiMemory

  /// What is on screen where the keys are.
  public private(set) var face: KeyboardFace = .keys

  /// What the strip above the keys is for: the bar, or the field and results of the emoji search
  /// these keys type into.
  private let strip: KeyboardMetrics.Strip

  public init(
    width: CGFloat,
    lexicon: Lexicon,
    document: TextDocument?,
    strip: KeyboardMetrics.Strip = .bar,
    skips: any VerbatimSkipStore = SharedVerbatimSkipStore(),
    emojiMemory: EmojiMemory? = nil,
    autocorrection: @escaping @Sendable () -> Autocorrection = { SharedSettings.autocorrection },
    periodShortcut: @escaping @Sendable () -> Bool = { PeriodShortcut.isEnabled },
    smartPunctuation: @escaping @Sendable () -> Bool = { SmartPunctuation.isEnabled },
  ) {
    self.baseLexicon = lexicon
    self.lexicon = lexicon
    self.document = document
    self.skips = skips
    self.emojiMemory = emojiMemory ?? EmojiMemory(storage: MemoryEmojiUseStorage())
    self.autocorrection = autocorrection
    self.periodShortcut = periodShortcut
    self.smartPunctuation = smartPunctuation
    self.strip = strip
    self.geometry = KeyboardGeometry(width: width, plane: .letters, strip: strip)
    self.predictor = Predictor(
      matcher: ConstellationMatcher(geometry: geometry, lexicon: lexicon),
      replacements: .none, autocorrection: autocorrection)
    // Fold any persisted corrected words into the lexicon before the first keystroke, so a
    // word kept on an earlier visit is already winning. The `derivedWords` setter rebuilds
    // too, but it no-ops when the phone has handed nothing over yet, so this cannot wait for
    // it. Empty and cheap when the feature is off.
    rebuildLexicon()
    rebuildPredictor()
    readTraits()
    updateAutoShift()
  }

  public func attach(_ document: TextDocument) {
    self.document = document
    readTraits()
    updateAutoShift()
  }

  /// Rebuilds the geometry for a new width, posture or plane. The lexicon is reused: it
  /// does not depend on any of them, and rebuilding a 19,000-entry trie on every rotation
  /// would be a visible stall for no reason.
  ///
  /// **The posture is asked for every time and has no default**, because a rotation can
  /// change it without changing anything else a caller would think to pass — and a caller
  /// that left it out would put a landscape phone back on portrait's rows. SPEC.md A.95.
  public func resize(width: CGFloat, posture: Posture) {
    if case .emojiSearch(let search) = face { search.keys.resize(width: width, posture: posture) }
    guard width > 0,
      width != geometry.width || posture != geometry.metrics.posture
        || plane != geometry.plane
    else { return }
    rebuildGeometry(width: width, posture: posture)
    refresh()
  }

  /// The one place a geometry is built after `init`, so a new width, a new plane and the
  /// globe appearing cannot each grow their own copy of these three lines.
  private func rebuildGeometry(width: CGFloat? = nil, posture: Posture? = nil) {
    geometry = KeyboardGeometry(
      width: width ?? geometry.width, plane: plane, inputModeKey: inputModeKey,
      bottomRow: traits.bottomRow, posture: posture ?? geometry.metrics.posture, strip: strip)
    rebuildPredictor()
  }

  /// The one place the combined lexicon is built, from the base and whatever the phone
  /// last supplied. Replaces rather than adds, so nothing survives a source being emptied.
  ///
  /// **A word the bundled list already has is not added again**, and that is not a
  /// deduplication detail: half the apps on a phone are named with ordinary English words.
  /// `Photos` and `photos` are different entries — the insertions differ by a capital — so
  /// without this every one of them would sit in the bar as a second candidate spelled with
  /// a capital, and typing `files` would start offering `Files`. What the phone is good for
  /// is the words the keyboard does not know, so the ones it does know are left alone.
  private func rebuildLexicon() {
    knownWordBands = nil
    lexicon = baseLexicon
    for entry in derivedWords where !baseLexiconKnows(entry) { lexicon.insert(entry) }
    // The words you corrected go in without the base-knows guard above. You chose these
    // exact spellings, so a kept `iphone` should compete even where the bundled list has
    // `iPhone`; `Lexicon.insert` drops a truly identical entry, so a word the list already
    // carries is a no-op, and a differently cased one becomes a candidate that wins its ties
    // by being plain. The guard exists for the bulk machine lists iOS hands over, where
    // adding capitalised duplicates would flood the bar — a handful of words a person kept
    // is the opposite case. `VerbatimSkips.entries()` is empty unless the feature is on.
    for entry in skips.entries() { lexicon.insert(entry) }
  }

  private func baseLexiconKnows(_ entry: LexiconEntry) -> Bool {
    baseLexicon.entries(forTapForm: entry.tapForm)
      .contains { $0.insertion.lowercased() == entry.insertion.lowercased() }
  }

  /// The one place a predictor is built after `init`, so that a new geometry and a new set
  /// of shortcuts cannot each grow their own copy of this and disagree about the other.
  private func rebuildPredictor() {
    predictor = Predictor(
      matcher: ConstellationMatcher(geometry: geometry, lexicon: lexicon),
      replacements: textReplacements, autocorrection: autocorrection)
    knownStrokeDecoder = nil
  }

  /// The stroke decoder for the keyboard as it stands, made by the first stroke that needs one,
  /// so that a person who does not swipe pays nothing for it.
  private var strokeDecoder: StrokeDecoder? {
    if let known = knownStrokeDecoder { return known }
    let bands = knownWordBands ?? EnglishLexicon.bands(for: lexicon)
    knownWordBands = bands
    knownStrokeDecoder = StrokeDecoder(geometry: geometry, lexicon: lexicon, bands: bands)
    return knownStrokeDecoder
  }

  private var knownStrokeDecoder: StrokeDecoder?
  /// Kept apart from the decoder because a rotation needs a new decoder and the same bands.
  private var knownWordBands: WordBands?

  // MARK: - Input

  /// What a strike on `key` at `point` does.
  ///
  /// **On the letters plane the point decides and the cap does not.** Every key the
  /// matcher scores — the letters and the space bar — goes through one neighbourhood, and
  /// what the tap *means* is the nearest scored character to where the finger landed, not
  /// the cap it landed on. So a tap on the space bar that is nearer a letter types the
  /// letter, and a tap low on a letter that is nearer the space bar ends the word. That
  /// is the rule for taps, and it is the constellation method applied to
  /// the key it had been leaving out. SPEC.md A.20.
  ///
  /// The cap is still consulted, for two things it is the authority on: whether this is a
  /// key the matcher scores at all, and what a command key does. Rounding the point to
  /// its key would discard the only signal the matcher runs on.
  public func handle(
    _ key: Key, at point: CGPoint,
    at time: TimeInterval = ProcessInfo.processInfo.systemUptime,
  ) {
    if case .emojiSearch(let search) = face {
      type(key, into: search, at: point, time)
      return
    }
    if plane == .letters, key.scoredCharacter != nil {
      guard let neighborhood = predictor.matcher.neighborhood(for: point) else { return }
      strike(neighborhood, at: time)
      return
    }

    switch key.role {
    case .letter(let letter):
      // Only reached off the letters plane, because the letters plane is resolved above.
      // **A digit or a symbol joins the run rather than ending it**, which is the whole of
      // the fix for the defect found on 2026-09-08: a text replacement whose
      // shortcut is `w/` or `@@` is a run of characters, and a keyboard that threw the run
      // away at the first symbol could never assemble one. It is not scored — the
      // constellation is defined over the letters and the space bar — and `Predictor`
      // corrects the stretches of taps around it and leaves it alone. SPEC.md A.74.
      //
      // What goes in is the character as struck, except for the two quote keys, the hyphen
      // and the period, which stock resolves against the text in front of the cursor and
      // Settings' Smart Punctuation switch — see `SmartPunctuation` — and it is the
      // resolved text that the run records, because the run has to say what is actually in
      // the field.
      //
      // The word in front of it is over and gets its correction here, where a person sees
      // it happen — unless this is a character that sits inside a word, which is the
      // apostrophe and nothing else. What the correction put in the field is folded into
      // the run as settled text; the run itself carries on, because the shortcut may span
      // this character.
      if !WordInProgress.continuesAWord(letter) { settleRun() }
      takeBackSuggestionSpace(before: letter)
      // Read after the correction, not before: it can change the character the quote is
      // resolving against.
      let before = document?.textBeforeInput
      let systemOn = smartPunctuation()
      // A live selection is deleted by a delete, so a replacement cannot take the characters
      // in front of the cursor out from under it; a hyphen struck over one is a hyphen.
      let mayReplace: Bool
      if case .selection = input { mayReplace = false } else { mayReplace = true }
      let struck = SmartPunctuation.strike(
        letter, after: before,
        quotes: systemOn && traits.smartQuotes,
        dashes: systemOn && traits.smartDashes && mayReplace)
      // The characters a dash or an ellipsis replaces leave the field and the run together,
      // so the run goes on saying what is actually in the field.
      for _ in 0..<struck.erases { word.removeLast() }
      erase(struck.erases)
      let previous = before?.dropLast(struck.erases).last
      let anchored =
        word.isEmpty ? !WordInProgress.continuesAWord(previous) : word.isAnchored
      for character in struck.text {
        word.append(struck: character, anchored: anchored)
      }
      insert(struck.text, from: .keys)
      // And the apostrophe, alone among them, hands the keyboard back to the letters
      // plane, because the tap after an apostrophe is nearly always a letter.
      if SmartPunctuation.returnsToLetters(after: letter) {
        visit = .letters
        rebuildGeometry()
      } else {
        // The run this plane was entered for has begun, which is what lets the next space
        // end it.
        visit.hasStruck = true
      }
      // **A symbol has its say about the capital, like every other character.** Without
      // this the one-shot armed for the start of a sentence sat there through the symbol
      // and capitalized whatever came after it: `*Teh` where stock types `*teh`. SPEC.md
      // Appendix A.80.
      updateAutoShift()
      refresh()

    case .literal(let text):
      // **A cap the field added ends the run**, unlike a symbol struck on another plane,
      // and the difference is that this one can carry several characters. `.com` is a key
      // on the address-field row; a run is a sequence of single characters each of which a
      // delete can walk back, and there is nothing measured that says a shortcut should be
      // able to span one of these. What it says goes in exactly as it is, and then the
      // field's capitalization rule gets its say, because a period is one of the things
      // `.sentences` capitalizes after.
      commitWord()
      if let first = text.first { takeBackSuggestionSpace(before: first) }
      insert(text, from: .keys)
      updateAutoShift()
      refresh()

    case .space:
      // Only reached off the letters plane, where the space bar is a cap like any other
      // and there is no constellation for it to be a point in. On the letters plane a
      // space is what a tap *resolved to*, and `strike(_:at:)` is where that happens.
      //
      // **A space ends the run the plane was entered for and hands the keyboard back**,
      // which is stock's behaviour and was measured rather than assumed; `PlaneVisit` has
      // the four cases. A space struck before anything else on the plane ends nothing, so
      // it leaves the plane alone.
      let endsARun = visit.hasStruck
      commitWordWithSpace(at: time)
      guard endsARun else { return }
      visit = .letters
      rebuildGeometry()
      refresh()

    case .newline:
      commitWord()
      insert("\n", from: .keys)
      updateAutoShift()
      refresh()

    case .delete:
      deleteBackward()

    case .shift:
      // Two strikes inside the window latch; anything else toggles. It is the interval
      // alone and not the state it found, because on a keyboard that auto-shift has
      // already armed the first of the two taps turns shift *off* — and stock latches on
      // that pair all the same, which a rule that wanted to find shift on would miss.
      //
      // The edge that leaves: unlatch, then strike again within the window, and it
      // latches instead of arming a one-shot. Stock's behaviour there has not been
      // checked, and it is not a pair of taps anyone makes on purpose.
      let isDoubleTap = time - lastShiftTap < Self.capsLockWindow
      lastShiftTap = time
      shift = isDoubleTap ? .locked : (shift == .off ? .oneShot : .off)
      refresh()

    case .plane(let next):
      // **The plane key is not a boundary and used to be treated as one.** It inserts no
      // character, so the run goes straight through it: tapping `123` in the middle of `w/`
      // is how a person reaches the symbol, and a keyboard that committed the `w` there
      // could never see the shortcut. What ends a run is a character that ends it, which is
      // the space bar, the return key and a cap the field added. SPEC.md A.74.
      visit = PlaneVisit(plane: next)
      rebuildGeometry()
      refresh()

    case .emoji:
      openEmoji()

    case .nextKeyboard:
      break  // The host decides what switching keyboards means; see the view controller.
    }
  }

  /// One strike of the delete key, wherever it is drawn.
  public func deleteBackward() {
    // Delete walks the word back one tap at a time so the bar keeps describing what
    // is actually in the field. Once the word is empty it deletes through whatever
    // came before, which the matcher knows nothing about — so that is also the point
    // at which where the cursor now sits has to be asked about again.
    // A suggestion's space goes on its own, and what the word replaced is offered back.
    if case .suggested(let suggestion) = input, suggestion.replaced != suggestion.text {
      document?.deleteBackward()
      input = .offeringBack(suggestion)
      refresh()
      return
    }
    // A swiped word was one gesture, so one delete takes it back.
    if case .swiped(let swiped) = input {
      erase(swiped.text.count)
      discardWord()
    } else {
      // A delete with a selection live deletes the selection, in both hosts, and the run
      // that follows starts empty.
      if case .selection = input { input = .run(WordInProgress()) }
      word.removeLast()
      document?.deleteBackward()
    }
    if word.isEmpty { updateAutoShift() }
    refresh()
  }

  // MARK: - Emoji

  /// Puts the panel up, with what the memory says now.
  public func openEmoji() {
    face = .emoji(EmojiBoard(catalog: .shared, memory: emojiMemory))
    onChange?()
  }

  /// Back to the letters, which is where stock's `ABC` goes from any plane.
  public func closeEmoji() {
    face = .keys
    visit = .letters
    rebuildGeometry()
    refresh()
  }

  public func searchEmoji() {
    let search = EmojiSearch(catalog: .shared, memory: emojiMemory, like: self)
    search.keys.onChange = { [weak self, weak search] in
      search?.find()
      self?.onChange?()
    }
    face = .emojiSearch(search)
    onChange?()
  }

  /// An emoji struck in the panel or in a search's results. It is a word boundary, like a paste:
  /// whatever was being typed is over and gets its correction before the emoji lands behind it.
  public func insertEmoji(_ text: String) {
    commitWord()
    insert(text, from: .keys)
    if !traits.isSecure { emojiMemory.used(text) }
    updateAutoShift()
    refresh()
  }

  /// A tone chosen for an emoji, which is also a strike of it.
  public func insertEmoji(_ text: String, choosingToneFor emoji: Emoji) {
    emojiMemory.chose(tone: text, for: emoji)
    if case .emoji(let board) = face { board.offer(text, for: emoji) }
    insertEmoji(text)
  }

  /// How much taller than the keys the keyboard is: the panel's height over them, or what a
  /// search's strip has over the bar, which is the same, so the keyboard does not change height
  /// between the panel and its search.
  public var heightOverTheKeys: CGFloat {
    switch face {
    case .keys: return 0
    case .emoji: return EmojiPanelMetrics(geometry.metrics).heightOverTheKeys
    case .emojiSearch(let search): return search.keys.geometry.metrics.stripOverTheBar
    }
  }

  /// The keyboard whose keys are on screen: a search's while one is being typed.
  var keysOnScreen: KeyboardController {
    if case .emojiSearch(let search) = face { return search.keys }
    return self
  }

  private func type(
    _ key: Key, into search: EmojiSearch, at point: CGPoint, _ time: TimeInterval,
  ) {
    switch key.role {
    case .emoji:
      openEmoji()
    case .newline:
      // The best match, and back to what was being written.
      if let best = search.results.first { insertEmoji(best.text) }
      closeEmoji()
    default:
      search.keys.handle(key, at: point, at: time)
    }
  }

  /// Text that arrived from the clipboard rather than from a key.
  ///
  /// It is a word boundary, and it is one for the ordinary reason rather than a special
  /// one: a run of characters is going into the field that this keyboard's matcher never
  /// scored, so whatever word was in progress is over and gets its correction now, before
  /// the pasted text lands behind it. Today the paste button only appears when nothing has
  /// been typed yet, so there is never a word to commit — the call is here because the
  /// rule is about what pasting *is*, and a later heuristic that offers the button mid
  /// sentence must not have to remember to add it.
  ///
  /// Nothing about the pasted text is kept or scored. It goes into the document and the
  /// bar is rebuilt from an empty word, which is what `PRIVACY.md` says happens to every
  /// character this keyboard did not tap out itself.
  public func insertPastedText(_ text: String) {
    commitWord()
    insert(cleansPastedLinks() ? LinkCleaner.cleaned(text) : text, from: .clipboard)
    updateAutoShift()
    refresh()
  }

  /// A character committed from a long-press alternates card — an accent chosen off a letter
  /// key, `é` off `e`.
  ///
  /// **It is the character struck, not a tap the matcher scores.** The person aimed at a cell
  /// and chose a glyph, and there is no constellation for an accented letter in this keyboard's
  /// lexicon, so it does not go through the neighbourhood the way a plain letter does. An accent
  /// is a letter, so it joins the word in progress rather than ending it — the same path a
  /// symbol takes when it continues a run — which keeps a later correction and a delete walking
  /// back over it working as they do for any struck character. The card looked the offer up
  /// under the shift the key stood at, so the character arrives in the case it was drawn in and
  /// shift does not reach it again. SPEC.md A.72.
  public func insertAlternate(_ character: Character) {
    if case .emojiSearch(let search) = face {
      search.keys.insertAlternate(character)
      return
    }
    takeBackSuggestionSpace(before: character)
    let previous = document?.textBeforeInput?.last
    let anchored = word.isEmpty ? !WordInProgress.continuesAWord(previous) : word.isAnchored
    word.append(struck: character, anchored: anchored)
    insert(String(character), from: .keys)
    updateAutoShift()
    refresh()
  }

  /// A tap on one of the three bubbles: the word in progress becomes the bubble's text, and the
  /// space after it goes in too. Erasing exactly `characterCount` characters is safe because every
  /// element of a run put exactly one character in the field.
  ///
  /// A swiped word is taken the same way, and a tap on its left bubble is not a kept word, because
  /// what stands there is the decoder's reading rather than a person's spelling.
  ///
  /// **The slot is carried rather than only the text, because one of the three means
  /// something the other two do not.** Tapping the left bubble while a prediction is
  /// standing is a person saying the keyboard was wrong and their own spelling stands, and
  /// that is the one thing this project writes down and, when turned on, learns from.
  /// `VerbatimSkips` says what is written, where, how it reaches the prediction, and what
  /// makes it off by default; `PRIVACY.md` says it to somebody who did not build it.
  ///
  /// **Both halves of the condition are here and neither is redundant.** The slot says the
  /// person chose their own spelling; `bar.hasPrediction` says there was something to choose
  /// against. A left-bubble tap with an empty middle slot is a tap on the only thing offered
  /// and is not a skip.
  public func commitBubble(_ slot: BubbleSlot, text: String) {
    let replaced: String
    switch input {
    case .selection, .suggested:
      return
    case .offeringBack(let suggestion):
      // Stock's revert: the word goes back as it was typed, with no space, and the strip empties.
      guard slot == .literal else { return }
      erase(suggestion.text.count)
      insert(suggestion.replaced, from: .keys)
      discardWord()
      updateAutoShift()
      refresh()
      return
    case .swiped(let swiped):
      replaced = swiped.text
      erase(swiped.text.count)
    case .run(let word):
      replaced = word.literal
      guard !word.isEmpty, word.isAnchored else { return }
      // Read before the bar is rebuilt, because taking the word below empties it.
      // Recording a new correction folds it into the lexicon at once, so the same word typed
      // moments later wins rather than being corrected again — the bug this path now fixes.
      // `record` answers `false` when the feature is off, when the word is already kept, or
      // when the write did not land, so the rebuild happens only when there is a new word to
      // predict from.
      if slot == .literal, bar.hasPrediction, skips.record(text) {
        rebuildLexicon()
        rebuildPredictor()
      }
      erase(word.characterCount)
    }
    // The bubble already carries the casing it will be typed in — `Predictor.resolve` is
    // the one place that decides it, so that what is shown and what is typed cannot differ.
    if separatesWords, document?.textAfterInput?.first == " " {
      // The space is already there and is the person's, so the caret goes past it and nothing
      // later takes it back. SPEC.md Appendix A.105.
      insert(text, from: .keys)
      document?.moveCursor(byCharacterOffset: 1)
      discardWord()
    } else if separatesWords {
      // One insertion and not two, so that no report from the host can land between the word
      // and its space and be read as the space having gone.
      insert(text + " ", from: .keys)
      input = .suggested(Suggestion(text: text, replaced: replaced))
    } else {
      insert(text, from: .keys)
      discardWord()
    }
    updateAutoShift()
    refresh()
  }

  /// The characters that take back the space a suggestion brought with it, so that a suggestion
  /// and a comma is `word,`. Every key on stock's two symbol planes was struck after a suggestion
  /// and these are the ones that did it; SPEC.md Appendix A.105. The apostrophe is here in both
  /// spellings, because the key carries the curly one and a field can ask for the straight one.
  static let closingSuggestion: Set<Character> = [
    "-", "/", ":", ";", ")", "]", "}", ".", ",", "?", "!", "'",
    SmartPunctuation.apostrophe,
  ]

  /// Called before anything reads the character in front of the caret, because a quote and a new
  /// word's anchor are both decided from it.
  private func takeBackSuggestionSpace(before character: Character) {
    guard case .suggested = input, Self.closingSuggestion.contains(character) else { return }
    erase(1)
    input = .run(WordInProgress())
  }

  /// Whether a stroke across the letters means anything here: on the letters plane, and not in
  /// a password field, where nothing a person types is in any word list.
  public var readsStrokes: Bool {
    guard case .keys = face else { return false }
    return plane == .letters && !traits.isSecure
  }

  /// A finger drawn across the letters and lifted. Answers whether it was read as a word; one
  /// that was not is an ordinary press, and the caller treats it as one. SPEC.md Appendix A.103.
  public func handle(_ stroke: Stroke) -> Bool {
    guard readsStrokes, let decoder = strokeDecoder else { return false }
    let readings = decoder.readings(of: stroke)
    guard !readings.isEmpty else { return false }

    // The word in front is over, like at any boundary, and is corrected before the space lands.
    commitWord()
    separateFromTheWordBefore()
    let words = readings.map { shift.wordCasing.applied(to: $0.insertion) }
    let swiped = SwipedWord(text: words[0], others: Array(words.dropFirst()))
    insert(swiped.text, from: .keys)
    input = .swiped(swiped)
    if shift == .oneShot { shift = .off }
    updateAutoShift()
    refresh()
    return true
  }

  /// The space a swiped word brings with it, so that swiping one word after another is a
  /// sentence. It goes before the swiped word, and before a letter tapped after one; stock puts it
  /// in both places (SPEC.md A.103).
  private func separateFromTheWordBefore() {
    guard separatesWords, Self.needsSpace(after: document?.textBeforeInput) else { return }
    let shiftedByHand = shift == .oneShot
    insert(" ", from: .keys)
    // The space can end a sentence, and the capital is for the word about to go in. A shift
    // already standing here was struck by hand, and the space does not take it back.
    updateAutoShift()
    if shiftedByHand, shift == .off { shift = .oneShot }
  }

  /// Not in an address, where a space is never part of what is being typed.
  private var separatesWords: Bool {
    switch traits.bottomRow {
    case .standard, .webSearch: return true
    case .url, .emailAddress: return false
    }
  }

  /// Whether a word after this text would run into it: after a letter or a digit, or after the
  /// marks that close something. After a space, an opening bracket or a slash, it would not.
  static func needsSpace(after before: String?) -> Bool {
    guard let last = before?.last else { return false }
    return last.isLetter || last.isNumber || ".,!?;:)]}%\u{2019}\u{201D}\u{2026}".contains(last)
  }

  /// Takes characters back out of the field, which is how a word already there is replaced.
  private func erase(_ characters: Int) {
    for _ in 0..<characters { document?.deleteBackward() }
  }

  /// What a tap on the letters plane means, once the matcher has said which character it
  /// was nearest.
  ///
  /// The space is not a special case here so much as the case that ends the word: it is
  /// the one scored character that is not part of any word, so resolving to it is what
  /// says the word before it is finished and may be corrected.
  private func strike(_ neighborhood: TapNeighborhood, at time: TimeInterval) {
    guard neighborhood.literal != " " else {
      commitWordWithSpace(at: time)
      return
    }
    if case .swiped = input { separateFromTheWordBefore() }
    // Whether this tap starts a word, or continues one that was already in the field, is
    // decided once — here, before the character goes in, while the character in front of
    // the cursor is still the one that was there.
    let anchored =
      word.isEmpty ? !WordInProgress.continuesAWord(document?.textBeforeInput?.last) : true
    word.append(neighborhood, casing: shift.wordCasing, anchored: anchored)
    insert(String(cased(neighborhood.literal)), from: .keys)
    // Shift is a one-shot: it applies to the letter that follows it and then releases,
    // which is what the stock keyboard does — except in a field that asked for
    // `.allCharacters`, where releasing it would fight the field on every key.
    if shift == .oneShot, traits.autocapitalization != .allCharacters { shift = .off }
    refresh()
  }

  /// A space: the word in front of it is committed, corrected if the matcher has a better
  /// reading of it, and then the space goes in. Stock accepts its top suggestion on the
  /// space bar in the same way.
  ///
  /// **Or the space before it becomes a period**, when this is the second of two and the
  /// system's "." Shortcut is on. Both space bars, the letters plane's and every other plane's,
  /// arrive here, so there is one place a double space is decided. The correction goes in
  /// first, so `teh` and two spaces is `the. `, which is stock's order (A.96); and the period
  /// goes through the funnel like any character, so auto-shift reads `. ` and arms the capital
  /// for the next sentence with no rule of its own.
  private func commitWordWithSpace(at time: TimeInterval) {
    // The space a suggestion brought is this one, struck by hand: nothing goes in, and a second
    // one counts from here.
    if case .suggested = input {
      input = .run(WordInProgress())
      lastSpaceInsertion = time
      updateAutoShift()
      refresh()
      return
    }
    commitWord()
    let elapsed = lastSpaceInsertion.map { time - $0 }
    if PeriodShortcut.applies(before: document?.textBeforeInput, elapsed: elapsed),
      periodShortcut()
    {
      document?.deleteBackward()
      insert(". ", from: .keys)
    } else {
      insert(" ", from: .keys)
      lastSpaceInsertion = time
    }
    updateAutoShift()
    refresh()
  }

  /// The host reporting that the document changed under the keyboard.
  ///
  /// Something other than a key can move the cursor or empty the field — Safari's clear
  /// button, a tap into a different field, the app setting text of its own. The stock
  /// keyboard follows all of it; this one could not, because `isShifted` was set to
  /// `true` once at construction and thereafter only ever toggled by the shift key. The
  /// visible symptom, in the simulator on 2026-09-05: clearing Safari's find field and
  /// typing gave `hi there` where the stock keyboard gives `Hi there`.
  ///
  /// The system reports the keyboard's own insertions through the same callback, and
  /// those must not disturb the word in progress. The two are told apart by looking: if
  /// what precedes the cursor still ends with the letters this keyboard believes it put
  /// there, the change was its own.
  public func documentDidChange() {
    readTraits()
    // A selection is reported here and nowhere else (A.87), and it is the input while it
    // stands: the run, if there was one, is over, because the caret is no longer at its
    // end. An empty selection is no selection; Safari's address field reports one on the
    // way to selecting its contents.
    if let selected = document?.selectedText, !selected.isEmpty {
      input = .selection(selected)
      updateAutoShift()
      refresh()
      return
    }
    if case .selection = input { input = .run(WordInProgress()) }
    let before = document?.textBeforeInput ?? ""
    if case .swiped(let swiped) = input, !before.hasSuffix(swiped.text) { discardWord() }
    if case .suggested(let suggestion) = input, !before.hasSuffix(suggestion.text + " ") {
      discardWord()
    }
    if case .offeringBack(let suggestion) = input, !before.hasSuffix(suggestion.text) {
      discardWord()
    }
    if !word.isEmpty, !before.hasSuffix(word.literal) {
      discardWord()
    }
    if word.isEmpty { updateAutoShift() }
    refresh()
  }

  /// A tap on the offer to replace the selected text.
  ///
  /// Inserting replaces the selection in both hosts — that is what `insertText` does to a
  /// selected range in a text view and through a document proxy — so nothing is deleted
  /// first. The host then reports the change and the input becomes an empty run.
  public func commitReplacement(_ text: String) {
    guard case .selection = input else { return }
    insert(text, from: .keys)
    updateAutoShift()
    refresh()
  }

  /// Moves the insertion point, which is what the space bar's trackpad does.
  ///
  /// **The word in progress is abandoned rather than committed.** A word's record is a
  /// list of where fingers landed relative to the keys, scored against the letters that
  /// stand between them; move the caret out of that word and every one of those taps is a
  /// measurement of somewhere else. Committing it would apply a correction to text the
  /// typist has just walked away from, which is the worst of the outcomes available —
  /// discarding costs the correction and leaves what was actually typed, which is exactly
  /// what `discardWord` is for. SPEC.md Appendix A.40.
  ///
  /// The extension's host also reports the move back through `textDidChange`, so the
  /// abandonment would happen anyway there; the container app's text view does not, so it
  /// is done here and both hosts behave the same.
  public func moveCursor(byCharacterOffset offset: Int) {
    if case .emojiSearch(let search) = face {
      search.keys.moveCursor(byCharacterOffset: offset)
      return
    }
    guard offset != 0 else { return }
    discardWord()
    document?.moveCursor(byCharacterOffset: offset)
    updateAutoShift()
    refresh()
  }

  /// Applies the correction, if the commit policy says there is one.
  private func commitWord() {
    guard !word.isEmpty else { return }
    // A word this keyboard did not compose the start of is not one it may rewrite: the
    // run is a fragment of it, and `characterCount` characters back from the cursor is not
    // where that word begins. SPEC.md Appendix A.16.
    guard word.isAnchored else {
      discardWord()
      return
    }
    // The boundary reads the same resolution the bar was drawn from, so what goes into the
    // field is the lit bubble and nothing else. SPEC.md I12.
    if case .correction(let text) = predictor.resolve(word).commit {
      for _ in 0..<word.characterCount { document?.deleteBackward() }
      document?.insertText(text)
    }
    discardWord()
  }

  /// Every insertion the user asked for, in one place, so that what a presentation has
  /// been given has somewhere to be recorded. `commitWord`'s own rewrite deliberately does
  /// not go through here: it is this keyboard correcting what the user already typed, and
  /// the tap that triggered it came through one of these.
  ///
  /// The origin is written out at every call rather than defaulted, because it is the
  /// whole reason this funnel exists: an insertion that does not say where it came from
  /// is the state `inputSincePresentation` was built to make unrepresentable.
  private func insert(_ text: String, from origin: DocumentInput) {
    inputSincePresentation.formUnion(origin)
    lastSpaceInsertion = nil
    // Anything inserted replaces a live selection, in both hosts, so the selection is
    // over the moment this runs and the input says so — before the host reports it back,
    // which the container app's field does not do for its own insertions.
    // A swiped word and a suggestion are over for the same reason: something else has been typed.
    switch input {
    case .selection, .swiped, .suggested, .offeringBack: input = .run(WordInProgress())
    case .run: break
    }
    document?.insertText(text)
  }

  /// Throws the word in progress away **without** committing it.
  ///
  /// **This is not the verb a word boundary wants, and it used to be spelled so that it
  /// looked like one.** It was `endWord()`, and it sat at every boundary in `handle` — so
  /// a comma, a digit or the plane key silently deleted the pending correction, and the
  /// space that followed had nothing left to correct. Reported on 2026-09-06: a comma typed at the
  /// end of a misspelled word, then a space, skipped the correction. Reproduced in two taps: `hrllo` then space gives `hello`, `hrllo` then a
  /// comma then space gives `hrllo,`. SPEC.md Appendix A.27.
  ///
  /// So the two verbs are named apart. A boundary calls `commitWord()`. This one means
  /// something narrower and rarer: *the record is no longer valid*, because the document
  /// moved underneath it or because the text it describes is already gone. There are
  /// three such places and no more — the host reporting a change this keyboard did not
  /// make, a bubble whose text has already been inserted, and the apostrophe, which is a
  /// character inside a word rather than a boundary between two.
  private func discardWord() {
    word.reset()
  }

  /// Applies the boundary's correction to the field and leaves the run standing.
  ///
  /// **`commitWord()` is this plus ending the run**, and the two are separate because a
  /// character struck off the letters plane ends the word in front of it without ending the
  /// run: `w/` is one run and two of those things happening at the same key. SPEC.md A.74.
  private func settleRun() {
    guard !word.isEmpty else { return }
    // A run this keyboard did not compose the start of is not one it may rewrite; the
    // characters stay exactly as they went in. SPEC.md Appendix A.16.
    guard word.isAnchored else {
      word.settle(as: word.literal)
      return
    }
    let commit = predictor.resolve(word).commit
    let text = commit.text
    if case .correction = commit {
      for _ in 0..<word.characterCount { document?.deleteBackward() }
      document?.insertText(text)
    }
    word.settle(as: text)
  }

  private func refresh() {
    // The bar arrives cased: `Predictor.resolve` puts each word's own casing on each
    // bubble, so that what a bubble shows is exactly the text tapping it inserts. Showing
    // "dont" over a field already holding "Dont" would make the left bubble — whose whole
    // job is "this is what you typed" — wrong about the one thing it claims.
    // A password field gets no bar. Nothing is stored either way, and PRIVACY.md is
    // unchanged by this — but the bar is the largest type on the keyboard, and printing
    // what someone is typing into a password field there is the one place this keyboard
    // would be worse than the stock one to be seen using. SPEC.md section 11.2.
    // An unanchored word gets no bar at all. The left bubble's job is to say "this is
    // what you typed", and for a fragment of a word already in the field it would be
    // saying it about three letters in the middle of one. Nothing honest fits there.
    switch input {
    case .run(let word):
      bar =
        traits.isSecure || !word.isAnchored
        ? .empty : predictor.resolve(word).bar
      replacement = nil
    case .swiped(let swiped):
      bar = traits.isSecure ? .empty : swiped.bar
      replacement = nil
    case .suggested:
      bar = .empty
      replacement = nil
    case .offeringBack(let suggestion):
      bar = traits.isSecure ? .empty : CandidateBar(literal: suggestion.replaced, primary: nil, secondary: nil)
      replacement = nil
    case .selection(let selected):
      bar = .empty
      replacement = traits.isSecure ? nil : predictor.replacement(forSelection: selected)
    }
    onChange?()
  }

  private func cased(_ character: Character) -> Character {
    isShifted ? Character(String(character).uppercased()) : character
  }

  /// Re-reads the field's traits, and rebuilds the layout if one of them is a layout.
  ///
  /// Most traits only change how a key is drawn or what it inserts. `bottomRow` decides
  /// how many keys the last row has and where each one starts, so it has to reach the
  /// geometry, and the host can change fields under a keyboard that is already on screen.
  private func readTraits() {
    let previous = traits
    traits = document?.traits ?? .unspecified
    if traits.bottomRow != previous.bottomRow { rebuildGeometry() }
  }

  /// Re-arms the one-shot shift from where the insertion point actually is.
  ///
  /// Called only where the shift state is the keyboard's to decide — a word boundary, a
  /// delete back to nothing, a change the host made. A tap on the shift key is the
  /// user's, and nothing here overrides it.
  private func updateAutoShift() {
    // Caps lock is the user's, and it survives every boundary until they strike shift
    // again. Auto-shift arms a one-shot; it does not get to cancel a latch.
    guard shift != .locked else { return }
    let before = document?.textBeforeInput
    switch traits.autocapitalization {
    case .none:
      shift = .off
    case .allCharacters:
      // A field that wants every character capitalized wants exactly what caps lock is,
      // which is also why the letter path above does not release the shift in one.
      shift = .locked
    case .words:
      shift = Self.beginsAWord(before) ? .oneShot : .off
    case .sentences:
      shift = Self.beginsASentence(before) ? .oneShot : .off
    }
  }

  /// Whether text arriving here would begin a word: nothing before it, or whitespace.
  static func beginsAWord(_ before: String?) -> Bool {
    guard let last = before?.last else { return true }
    return last.isWhitespace
  }

  /// The marks a sentence can open with, which are looked through rather than stopped at.
  ///
  /// **Measured against stock rather than reasoned about**, in Messages on an iPhone 17 Pro
  /// simulator running iOS 26.5 on 2026-09-08: of the 45 keys on the two symbol planes,
  /// these are the only three that leave the capital standing. A bracket does not — `[teh`
  /// and `{teh` both come out lowercase, which is why they are not here. Both spellings of
  /// each quote are listed because a field with smart punctuation switched off inserts the
  /// straight one. SPEC.md Appendix A.80.
  static let sentenceOpeners: Set<Character> = [
    "(", "\"", "'", SmartPunctuation.openingDoubleQuote, SmartPunctuation.openingSingleQuote,
  ]

  /// Whether text arriving here would begin a sentence.
  ///
  /// Nothing before the cursor counts, which covers both an empty field and a host that
  /// declines to say: capitalizing at the very start is what the stock keyboard does, so
  /// it is also the honest guess when there is nothing to go on. A terminator has to be
  /// followed by a space — `Dr.` mid-sentence is not a new sentence, and neither is a
  /// cursor sitting directly after the dot.
  ///
  /// **An opening mark is looked through and not stopped at**, so `Hi. (teh` capitalizes
  /// and `go (teh` does not: the mark does not begin a sentence, it just does not end the
  /// one the terminator before it began. Stock was measured doing both.
  static func beginsASentence(_ before: String?) -> Bool {
    guard let before else { return true }
    var sawSpace = false
    for character in before.reversed() {
      if character.isNewline { return true }
      if sentenceOpeners.contains(character) { continue }
      if character == " " {
        sawSpace = true
        continue
      }
      return sawSpace && ".!?".contains(character)
    }
    // Spaces all the way back to the start of what the host gave us.
    return true
  }
}
