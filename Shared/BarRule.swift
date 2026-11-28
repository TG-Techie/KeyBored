// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md Appendix A.48 — the paste key is a UIPasteControl, and stock has no paste key.
//   SPEC.md Appendix A.49 — the pasteboard has a counter and no clock.

/// What the keyboard does about the clipboard, which is one choice and not two.
///
/// **Three states, and the fourth that two switches would have made is the reason it is an
/// enum.** Whether the button appears and whether the clipboard is read look like separate
/// questions, and a pair of booleans would let somebody select "read what is on the
/// clipboard and offer nothing", which is a keyboard that looks at your text for no reason
/// anybody asked for. That state is not discouraged here, it is unrepresentable.
///
/// The paste toggle is separate from whether the keyboard reads the content, so the setting has
/// three states: off, on (conventional), and on with a preview. The three cases below follow
/// that order.
public enum PasteOffer: String, CaseIterable, Sendable {
  /// No offer, and the pasteboard is never touched.
  case off

  /// The offer appears when there is something to paste. The keyboard asks whether text is
  /// present and never what it is: `hasStrings` and `changeCount`, both of which A.41 and
  /// A.49 measured as silent.
  case conventional

  /// The offer shows what it would paste, which means reading the text.
  ///
  /// **This is the state that costs an alert**, because reading the contents is
  /// `UIPasteboard.general.string` and A.41 measured that raising iOS's modal "allow paste"
  /// alert. It is experimental and it is not the default.
  case preview
}

/// What the strip above the keys is carrying, which is one thing at a time.
///
/// **The words and the paste offer are two arms of one value, not two views taking turns
/// being hidden.** A pair of flags would leave "a suggestion and an offer at once"
/// expressible, which is a state nobody asked for and which the view would then be obliged
/// to rule out everywhere it draws.
public enum BarContent: Equatable, Sendable {
  /// The three word slots. `.empty` is a real and common value of this arm: an empty stock
  /// bar still draws its two rules, and so does this one.
  case candidates(CandidateBar)
  /// The strip is a single offer to paste what is on the clipboard.
  ///
  /// **The preview text is part of the value rather than something the view fetches**, so
  /// that the only code which can put clipboard contents on screen is the rule that was
  /// allowed to read them. `nil` is the conventional offer, which knows there is text and
  /// not what it says.
  case paste(preview: String?)
  /// The strip is one offer to replace the text the person has selected, drawn alone: no
  /// literal, no runner-up, no pill, because a boundary does not take it — a space replaces
  /// the selection with a space. That is stock's third strip shape, measured on a selected
  /// misspelling in Messages on 2026-09-10 (SPEC.md Appendix A.86).
  case replacement(String)

  /// Whether the strip is the offer, whichever kind of offer it is.
  ///
  /// The two arms of `paste` differ in what they draw and never in what the strip is for,
  /// so every caller that only wants to know "is the offer up" asks this rather than
  /// matching both cases and getting one of them wrong later.
  public var isOfferingPaste: Bool {
    if case .paste = self { return true }
    return false
  }
}

/// Everything about the typing that the strip's rule is allowed to look at.
///
/// **One value rather than three parameters**, so that changing which of them the rule
/// consults is a change inside `BarRule` and not a change to what the keyboard hands over.
/// Every field here is something the controller already knows; nothing is computed for this.
public struct TypingState: Equatable, Sendable {
  /// The words on offer, cased the way committing them would case them.
  public let candidates: CandidateBar

  /// The offer to replace a selection, when the input is a selection and there is one.
  /// The candidates are empty whenever this is set: the two are the two cases of
  /// `TypingInput`, and the controller fills one or the other.
  public let replacement: String?

  /// Whether the field is a password field.
  public let isSecure: Bool

  public init(
    candidates: CandidateBar,
    replacement: String? = nil,
    isSecure: Bool,
  ) {
    self.candidates = candidates
    self.replacement = replacement
    self.isSecure = isSecure
  }
}

/// Decides what the strip carries. **The rule lives here and nowhere else.**
///
/// The rule is a deep module, so its logic can change without changing the wiring between the
/// keyboard and the clipboard. The keyboard asks and does not know how the answer is reached;
/// the clipboard is behind `Clipboard` so this type never touches `UIPasteboard`.
///
/// **The rule has been three different rules in one morning, which is the reason for the
/// module rather than an argument against it.**
///
/// 1. **Latch on the first keystroke**, shipped in 0.0.23 and 0.0.24: offer while there is
///    something to paste and nothing has been typed since the keyboard came up.
/// 2. **Recency plus not typing**, chosen and never built. A.49 measured that
///    iOS gives a keyboard no age for anything on the pasteboard, so "recently copied"
///    could not be written honestly.
/// 3. **Presence, yielding to the word in progress**, shipped 0.0.25 through 0.0.31.
///    Presence alone was judged broken, and the offer stepped aside once a word was being typed.
/// 4. **The latch again**, from 2026-09-08. Typing brought the offer back at every word
///    boundary, which was judged unwelcome, and every return of it is a fresh look at the
///    clipboard.
/// 5. **Never hidden**, from 2026-09-08 and what is below. The offer was to show whenever the
///    pasteboard had something on it, and any hiding was to come after a time delay rather than
///    after typing. The hiding code was removed.
///
/// 6. **The offer takes the strip only when there is no prediction on it**, from
///    2026-09-08 and what is built below. Rule 5 lasted one commit.
///
/// **Ruling 6 is a precedence between the two arms of `BarContent`, not a latch, not a
/// delay, and not a fact about typing.** The candidates win the strip when they have a
/// prediction in them; the offer takes it when they do not. Nothing else withholds the
/// offer except a secure field.
///
/// **It is not rule 3 in new clothes, and the difference is testable.** Rule 3 stepped
/// aside because a word was in progress, whether or not that word produced anything to
/// draw. This one steps aside only when there is something to draw. A word in progress that
/// yields no candidates — an unanchored run, which gets no bar at all — keeps the offer
/// under ruling 6 and lost it under rule 3. `anUnanchoredRunKeepsTheOfferAndShowsNoCandidates`
/// is that case, and it is the test that separates the rule that was kept from the one that was
/// rejected.
///
/// **What rule 4 was really protecting survives ruling 6.** The objection was to the
/// clipboard being *read* at every return of the offer, not to the button moving; the
/// contents are read once per distinct clipboard and a return of the offer does not buy
/// another look. `previewText()` is where that lives and
/// `aWordBoundaryCostsNoFreshLookAtTheClipboard` is what holds it.
///
/// **A time delay is a constraint on any future hiding and is not built.** Ruling 6 does not
/// hide anything on typing, so it does not need one.
///
/// **So this module has now been six rules in a day and that is the case for it.** Rule 1
/// and rule 4 are the same rule sixteen hours apart, and the second time cost two lines
/// because the input was still here and the reasoning was written down. Nothing in the
/// keyboard, the controller or the view moved for any of them.
///
/// **The password field is a lean and not an absolute**: the offer leans towards staying away
/// from a secure field. If it ever conflicts with another requirement, this is the clause that
/// gives.
///
/// **The offer can be switched off entirely, and it can also be asked for more**, which is
/// the fourth thing this rule has had to be and the reason it is a module. Whether paste support
/// is enabled is a control, and off is one of its three states. Off means the
/// strip carries candidates and nothing else, which is the same thing it carries while a
/// word is in progress, so there is no gap where a button was.
///
/// **Order matters and is deliberate.** The clipboard is asked last, after everything that
/// can withhold the offer without it, so a keyboard whose owner turned the offer off never
/// touches the pasteboard, a password field never touches it, a bar carrying a prediction
/// never touches it, and the one member of `Clipboard` that sees the text is reached only in
/// the state that was chosen for it.
public struct BarRule: Sendable {
  private let clipboard: any Clipboard
  private let offer: @Sendable () -> PasteOffer

  /// Where a read survives this process being torn down. `PasteCache` says why it has to.
  private let store: any PasteCacheStore

  /// The last contents successfully read, and which clipboard it was of. Only a read that
  /// saw text is kept; see `previewText()`.
  ///
  /// **Still here with the store beside it, and it is not a second copy of the same
  /// decision.** This one answers the twenty questions a paragraph of typing asks without
  /// touching the disk; the store answers the first question of each presentation without
  /// touching the pasteboard. They are two costs, and each one is paid where it is cheapest.
  private var cachedPreview: (changeCount: Int, text: String)?

  /// `offer` is a closure rather than a stored value because the setting lives in the
  /// shared container and a person can change it in the app while the keyboard is on
  /// screen. A value copied in at `init` would be the answer from whenever the keyboard
  /// was built.
  public init(
    clipboard: any Clipboard = SystemClipboard(),
    offer: @escaping @Sendable () -> PasteOffer = { SharedSettings.pasteOffer },
    store: any PasteCacheStore = SharedPasteCacheStore(),
  ) {
    self.clipboard = clipboard
    self.offer = offer
    self.store = store
  }

  /// The number a caller watches to know when to ask again.
  ///
  /// **It is here rather than on the view so that nothing outside this file touches
  /// `UIPasteboard`.** A.49 measured what this number is worth: it survives the keyboard
  /// not being resident, and it moves for reasons that are not a person copying — a
  /// shutdown and boot took it from 284 to 285 with the contents unchanged. So a change in
  /// it means **ask again** and never "something was copied"; the rule below still asks
  /// `hasText`.
  public var clipboardChangeCount: Int { clipboard.changeCount }

  /// Whether anything about the clipboard can change what the strip carries.
  ///
  /// **This is what lets a caller stop touching the pasteboard rather than merely stop
  /// acting on it.** The rule below would already answer `.candidates` with the offer
  /// switched off, but a caller that keeps asking `clipboardChangeCount` to know when to
  /// re-run it is still reading `UIPasteboard` on a timer, and the whole point of the
  /// control is that a person can turn that off. `KeyboardView` asks this before every
  /// read, so with the offer off the pasteboard is not touched at all.
  ///
  /// **It takes the state because a secure field makes the answer depend on it.** In a
  /// password field the strip carries candidates whatever is on the clipboard, so nothing
  /// about the clipboard can change it and there is nothing left to poll for. A rule that
  /// withheld the offer while a timer kept reading the pasteboard twice a second would be
  /// answering the question this control asks with a no and acting like a yes.
  ///
  /// **A prediction on the bar is the same case**, by ruling 6: while the candidates hold
  /// the strip, no clipboard makes the offer appear, so there is nothing to watch for until
  /// the bar empties — and the bar emptying is a controller change, which runs the rule
  /// again anyway. This is why the poll going quiet mid-word costs nothing.
  public func watchesTheClipboard(for state: TypingState) -> Bool {
    offer() != .off && !state.isSecure && !state.candidates.hasPrediction
  }

  /// **Every early return is answered without the pasteboard, and the switch at the end is
  /// where the two on states differ.** That ordering is what makes the privacy claim a
  /// property of the code: off reaches nothing, conventional reaches only the two silent
  /// members, and preview is the one state that sees the text.
  public mutating func content(for state: TypingState) -> BarContent {
    // Ruling 6, and the password field beside it: the candidates take the strip when they
    // have a prediction in them, and a secure field gets candidates whatever is on the
    // clipboard. Nothing else about the typing withholds the offer.
    // A replacement for a selection is a prediction in the sense ruling 6 means: it is
    // what the keyboard has to offer about the text, and it takes the strip. Stock drew it
    // over its own next-word predictions (A.86); against the paste offer it is unmeasured,
    // and this is the reading that treats the two offers about typing the same way.
    if let replacement = state.replacement { return .replacement(replacement) }
    guard !state.isSecure, !state.candidates.hasPrediction else {
      return .candidates(state.candidates)
    }
    switch offer() {
    case .off:
      return .candidates(state.candidates)
    case .conventional:
      guard clipboard.hasText else { return .candidates(state.candidates) }
      return .paste(preview: nil)
    case .preview:
      // The read comes first and `hasText` is the fallback, which is the opposite of what
      // it looks like it should be. Measured in Messages on 2026-09-08: before the person
      // has allowed a read, `hasStrings` answers false as well, so a rule that asked it
      // first would never read, never raise iOS's alert, and never be allowed — the offer
      // could not appear at all. Asking for the text is what puts the question to them.
      //
      // **The read's three answers are three answers and were being collapsed into two.**
      // A read that came back empty is the pasteboard saying there is nothing to paste, and
      // a read that was withheld is the pasteboard saying nothing at all. Both used to
      // arrive here as `nil`, `hasText` was consulted for both, and `hasStrings` answers
      // true for a pasteboard holding an empty string — so an empty clipboard drew a bare
      // `Paste` button. Reproduced on 2026-09-09 in Messages on 0.0.42: pasteboard set to an
      // empty string, keyboard presented, and the offer stood with nothing behind it.
      // When the pasteboard has answered, its answer is the one that counts.
      switch previewRead() {
      case .text(let text):
        return .paste(preview: text)
      case .empty, .withheld:
        // **Both are the pasteboard declining to hand over content, and both draw nothing.**
        //
        // Withheld used to stand the button up on `hasStrings`, which is right only while
        // iOS's alert is on screen and about to be answered. That case was ruled out: the
        // setting is always either Allow or Deny once answered. With Paste from Other Apps at
        // Allow a read answers and this case is not reached; at Deny it is permanent, and a button that is always there
        // and can never insert anything is worse than no button, because it never resolves.
        //
        // **The read still happens, which is what raises the alert for anyone who is on Ask
        // anyway.** The offer simply appears on the recompute after the answer rather than
        // standing empty during it, which is also what closes the one-behind preview.
        //
        // The three answers stay three at the point of reading, because that is where the
        // difference is real; they collapse here, where the decision is the same either way.
        return .candidates(state.candidates)
      }
    }
  }

  /// What the clipboard said about its own contents when it was last asked.
  ///
  /// **Three answers rather than an optional, because two of them are not the same thing.**
  /// A pasteboard that answers with an empty string has told this keyboard there is nothing
  /// to paste; a pasteboard that answers nothing has told it nothing, because iOS's alert is
  /// up or the read was refused. Collapsing both into `nil` is what drew a `Paste` button
  /// over an empty clipboard: the caller fell back to `hasStrings`, which answers true for a
  /// pasteboard holding an empty string. `Clipboard.text` has always distinguished them and
  /// this is where that distinction stopped.
  private enum PreviewRead {
    /// There is text, and this is it.
    case text(String)
    /// The pasteboard answered, and there is nothing on it to paste.
    case empty
    /// No answer: the alert is up, or the read was refused. **Not an empty clipboard.**
    case withheld
  }

  /// The clipboard's text, read once per distinct clipboard rather than once per question.
  ///
  /// **A read of the contents is a thing iOS tells the person about, so the count of them is
  /// part of the design and not an optimisation.** With Paste from Other Apps at Ask it is a
  /// modal alert; with it at Allow it is a banner that slides down from the top of the
  /// screen. A build that read on every recompute made the banner slide up and down
  /// repeatedly, which is what this cache prevents.
  ///
  /// `content(for:)` is asked again on every keystroke, every document change and every tick
  /// of the clipboard poll, and before this cache each of those was another read. The
  /// clipboard's identity is `changeCount`, so a cached answer is good until that number
  /// moves — which means a person who copies something new while the keyboard is up still
  /// sees the new text, and a person who types sees one read rather than twenty.
  ///
  /// **The cache is what keeps ruling 6 from re-creating the unwelcome repeated look.** The offer
  /// now leaves the strip and comes back every time the bar empties, so a rule that read on
  /// every appearance would read once a word. Reads are counted per distinct clipboard and
  /// not per presentation of the button, so a whole paragraph of typing costs one.
  ///
  /// **The cache outlives this process, and that is what makes it one read per copy.** It
  /// used to live only in the line below, which is in the extension's own process — and A.49
  /// measured that process being torn down between presentations, so the first read of every
  /// presentation was a fresh one. `PasteCache` is where it is kept and why it is kept there.
  ///
  /// **A read that saw nothing is not cached, and that is the whole of what went wrong on
  /// 2026-09-08.** iOS answers the first read of an item with `nil` and puts its alert up,
  /// and the answer arrives only on a later read once the person has allowed it. Caching
  /// that `nil` against the change count made the refusal permanent for that clipboard:
  /// measured in Messages, allow the alert, dismiss the keyboard, bring it back, and the
  /// preview never appeared, because every later read was answered from the cache. So the
  /// cache holds successes and a miss is asked again next time it is wanted. **Persisting it
  /// makes that rule matter more, not less**: a cached refusal in memory lasted one
  /// presentation, and a cached refusal on disk would last until the clipboard changed.
  private mutating func previewRead() -> PreviewRead {
    let count = clipboard.changeCount
    if let cached = cachedPreview, cached.changeCount == count { return .text(cached.text) }
    // The stored answer from an earlier presentation, which is what makes this one to one
    // with copying rather than one to one with the keyboard appearing.
    if let stored = store.load(), stored.changeCount == count {
      cachedPreview = (changeCount: count, text: stored.text)
      return .text(stored.text)
    }
    guard let text = clipboard.text else { return .withheld }
    guard !text.isEmpty else { return .empty }
    cachedPreview = (changeCount: count, text: text)
    store.save(PasteCache(changeCount: count, text: text))
    return .text(text)
  }
}
