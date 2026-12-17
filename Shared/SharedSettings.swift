// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md Appendix A.46 — the probe that measured a keyboard without full access
//   sharing a container with its host app, and the boundary on that measurement.
//   PRIVACY.md — what this container is allowed to hold, which is settings and nothing
//   else. A change here is a change to that document.

import CoreGraphics
import Foundation

/// Everything the container app and the keyboard share, and the whole of what crosses
/// between them: the cursor curve, whether a key press buzzes, whether the keyboard offers
/// a Paste button, whether each word source is switched on, and whether the keyboard had
/// Full Access the last time it was on screen.
///
/// **Nothing you typed goes through here and nothing ever should.** The container is a
/// settings channel: the app writes what a person chose, the keyboard reads it, and
/// `PRIVACY.md` says so in terms a reader can check against this file. `recordsVerbatimSkips`
/// is the closest this comes to the line and stays on the right side of it — it is a boolean
/// saying whether a word may be written down, and the words themselves are a file that
/// `VerbatimSkips` owns.
///
/// **A word source's switch is a setting; its words are not, and they are not here.** The
/// lists themselves are files in the same app group, written and read by `DerivedWords`,
/// because a list of the names in somebody's contacts is not something a person chose and
/// does not belong in a settings channel whose whole claim is that it carries nothing
/// derived from the phone. The two are described separately in `PRIVACY.md` for the same
/// reason, and only one of them has a Clear button.
///
/// **One key runs the other way and it is the only one.** `reportedFullAccess(of:)` is
/// written by each keyboard and read by the app, because `hasFullAccess` exists only in the
/// extension and is wanted only in the app. It carries a boolean about a permission and
/// nothing about anybody's typing; `FullAccess` is where it is turned into something to show. Anything that
/// carried a keystroke, a word, or a count of either would make that document false, which
/// `AGENTS.md` names as the change to think hardest about.
///
/// **`PRIVACY.md` names what this carries, so adding a key here is an edit to that document
/// as well.** It is checkable against the `Key` list below, which is why the list is one
/// block near the top rather than spread down the file.
///
/// It is a `UserDefaults` suite rather than a file in the container because the whole
/// payload is five numbers and a flag, and because a suite is atomic per key without a
/// format to version.
public enum SharedSettings {
  /// The app group both targets declare. It is written here once and in the two
  /// entitlements files, which is one place too many — but an entitlement cannot be read
  /// from a build setting, and a Swift constant cannot be put in a plist, so the two have
  /// to agree by inspection. `SPEC.md` A.47 carries the command that checks they do.
  public static let appGroupIdentifier = "group.com.tg-techie.app.keybored"

  /// `nil` when the container is not reachable — which happens on a device where the
  /// entitlement did not make it into the signed product, and is a real state rather than
  /// a theoretical one, because that is exactly what shipped before 0.0.21.
  ///
  /// Every caller treats `nil` as "no setting stored", so the keyboard falls back to
  /// `CursorGain.standard` and keeps working. **The failure is loud where it can be acted
  /// on**: the app's own screen says whether it could reach the container, rather than
  /// silently showing sliders that move nothing.
  public static var store: UserDefaults? { UserDefaults(suiteName: appGroupIdentifier) }

  /// Whether the shared container answered at all.
  public static var isReachable: Bool { store != nil }

  private enum Key {
    static let autocorrection = "typing.autocorrection"
    /// The switch `autocorrection` replaced in 0.0.86. Read once, so that somebody who had
    /// turned it off is still off, and removed on the first write of the level.
    static let legacyAutocorrects = "typing.autocorrect"
    static let pasteOffer = "paste.offerState"
    static let cleansLinksOnPaste = "paste.cleansLinks"
    /// One per keyboard, suffixed with its bundle identifier, so the typing and voice keyboards
    /// never overwrite each other's report. `reportedFullAccess(of:)` is the only thing that
    /// spells them.
    static let reportedFullAccessPrefix = "fullAccess.lastReported."
    /// One per `WordSource`, suffixed with its raw value, so a source added later needs no
    /// key added here. `wordSourceEnabled(_:)` is the only thing that spells them.
    static let wordSourceEnabledPrefix = "words.enabled."
    static let recordsVerbatimSkips = "skips.record"
    static let slowPointsPerCharacter = "cursor.slowPointsPerCharacter"
    static let fastPointsPerCharacter = "cursor.fastPointsPerCharacter"
    static let slowSpeed = "cursor.slowSpeed"
    static let fastSpeed = "cursor.fastSpeed"
    static let speedSmoothing = "cursor.speedSmoothing"
    static let dictationTrial = "dictation.trial"
    static let swipeTyping = "typing.swipe"
    static let emojiHistory = "emoji.history"
    static let emojiHistoryCleared = "emoji.historyCleared"
  }

  /// How readily a word boundary replaces what was typed with a close reading of it, which
  /// is the commit policy in SPEC.md section 6.3. **`.standard` when never set.** At `.off`
  /// every boundary commits exactly what was typed; the reading is still offered in the bar
  /// for a tap, because turning off the automatic swap is not the same as turning off the
  /// suggestion. One value, read live by `Predictor.decide`, so a change here takes on the
  /// next keystroke. `Autocorrection` has the levels.
  ///
  /// It was a switch until 0.0.86. The choice it stood for is between the space bar picking the
  /// suggestion or keeping what was typed, with the present behavior as the default. The switch's
  /// off is the level's
  /// `.off`, carried over from the old key until the level is first written.
  public static var autocorrection: Autocorrection {
    guard let store else { return .standard }
    if let raw = store.string(forKey: Key.autocorrection), let level = Autocorrection(rawValue: raw) {
      return level
    }
    if store.object(forKey: Key.legacyAutocorrects) != nil,
      !store.bool(forKey: Key.legacyAutocorrects)
    {
      return .off
    }
    return .standard
  }

  public static func setAutocorrection(_ level: Autocorrection) {
    store?.set(level.rawValue, forKey: Key.autocorrection)
    store?.removeObject(forKey: Key.legacyAutocorrects)
  }

  /// What the keyboard does about the clipboard. `PasteOffer` carries the three states and
  /// why there are three rather than two switches.
  ///
  /// **Conventional when never set**, because the offer is the feature and the state that
  /// costs an alert is not something to put somebody in without their asking. A person who
  /// has not been to this setting has not asked for the offer to be gone and has certainly
  /// not asked to be prompted. `BarRule` is the only reader, and it is asked before the
  /// clipboard so that `off` means the pasteboard is not consulted at all.
  ///
  /// **The key is `paste.offerState` and the old `paste.offer` is left where it is.** That
  /// one held a `Bool` and 0.0.29 shipped writing it. Reading a `Bool` through a string
  /// would answer `nil` and land on the default, which quietly turns the offer back on for
  /// somebody who had switched it off, so the new setting gets its own key and anybody who
  /// had chosen `off` in 0.0.29 sets it once more. The build was out with internal testing for
  /// two hours; migrating a value that few people set is more code to be wrong in than the
  /// thing it saves.
  ///
  /// It has three states (off, on, and on with a preview) rather than two switches.
  public static var pasteOffer: PasteOffer {
    guard let store, let raw = store.string(forKey: Key.pasteOffer),
      let offer = PasteOffer(rawValue: raw)
    else { return .conventional }
    return offer
  }

  public static func setPasteOffer(_ offer: PasteOffer) {
    store?.set(offer.rawValue, forKey: Key.pasteOffer)
  }

  /// Whether tracking parameters come off links as they are pasted. `LinkCleaner` is what
  /// they come off with, and it says which parameters and why the list is short.
  ///
  /// **On when never set.** The list is the conservative one, so a link it changes is one whose
  /// only change is a parameter that says where a click came from, and a parameter missed costs
  /// nothing anybody can see. The feature is optional: the switch in the app is the only thing
  /// that writes the key, so a stored choice was made by somebody and is kept.
  public static var cleansLinksOnPaste: Bool {
    cleansLinks(stored: store?.object(forKey: Key.cleansLinksOnPaste) as? Bool)
  }

  /// What the stored choice, or the lack of one, comes to. Pure, so that a test can ask about the
  /// lack of one without a container that some earlier run wrote to.
  static func cleansLinks(stored: Bool?) -> Bool { stored ?? true }

  public static func setCleansLinksOnPaste(_ on: Bool) {
    store?.set(on, forKey: Key.cleansLinksOnPaste)
  }

  /// Whether the experimental dictation is switched on: a hold on a key opens the app to
  /// listen, and what it hears is typed into the field (SPEC.md A.91).
  ///
  /// **Off when never set, and off is the state that changes nothing.** The feature is
  /// experimental and optional. With it off the hold is an ordinary key press,
  /// the app never asks for the microphone, and nothing about a dictation exists in the
  /// container. `KeyboardView` reads it per hold, the same way the cursor curve is read
  /// per drag, so a switch in the app takes effect on the next hold.
  public static var dictationTrial: Bool {
    store?.bool(forKey: Key.dictationTrial) ?? false
  }

  public static func setDictationTrial(_ on: Bool) {
    store?.set(on, forKey: Key.dictationTrial)
  }

  /// Whether a finger drawn across the letters types a word (SPEC.md A.103).
  ///
  /// **On when never set.** Stock's
  /// is too (SPEC.md A.103). Only the app's switch writes it, so a stored choice was made by somebody
  /// and is kept. `KeyboardView` reads it as each finger lands.
  public static var swipeTyping: Bool {
    swipesType(stored: store?.object(forKey: Key.swipeTyping) as? Bool)
  }

  /// What the stored choice, or the lack of one, comes to. Pure, so that a test can ask about the
  /// lack of one without a container that some earlier run wrote to.
  static func swipesType(stored: Bool?) -> Bool { stored ?? true }

  public static func setSwipeTyping(_ on: Bool) {
    store?.set(on, forKey: Key.swipeTyping)
  }

  /// Whether the emoji panel keeps count of the emoji inserted from it, for its Today and
  /// Frequently Used sections (SPEC.md A.107).
  ///
  /// **On when never set.** The counts are the keyboard's own file, `EmojiMemory`'s, and not here.
  public static var emojiHistory: Bool {
    keepsEmojiHistory(stored: store?.object(forKey: Key.emojiHistory) as? Bool)
  }

  static func keepsEmojiHistory(stored: Bool?) -> Bool { stored ?? true }

  public static func setEmojiHistory(_ on: Bool) {
    store?.set(on, forKey: Key.emojiHistory)
  }

  /// When somebody last asked for the counts to be cleared. The app cannot reach the keyboard's
  /// file, so it leaves the date here and the keyboard forgets what it had counted by the next time
  /// it reads it.
  public static var emojiHistoryCleared: Date? {
    store?.object(forKey: Key.emojiHistoryCleared) as? Date
  }

  public static func clearEmojiHistory() {
    store?.set(Date(), forKey: Key.emojiHistoryCleared)
  }

  /// Whether the keyboard should predict with the words from this source.
  ///
  /// **On when never set.** The default is on wherever the permission allows it: the enable toggle starts on
  /// when the app has permission to read the source, and
  /// neither source needs a permission, so both start on. `SourcePermission` is where the
  /// third state lives when a source that does need one arrives.
  public static func isEnabled(_ source: WordSource) -> Bool {
    guard let store, store.object(forKey: wordSourceKey(source)) != nil else { return true }
    return store.bool(forKey: wordSourceKey(source))
  }

  public static func setEnabled(_ on: Bool, for source: WordSource) {
    store?.set(on, forKey: wordSourceKey(source))
  }

  private static func wordSourceKey(_ source: WordSource) -> String {
    Key.wordSourceEnabledPrefix + source.rawValue
  }

  /// Whether the keyboard remembers a word you kept over its own suggestion, and predicts
  /// from it so it stops correcting that word.
  ///
  /// **Off when never set, and this is the one default in this file chosen against the
  /// feature rather than for it.** Every other setting here starts wherever the thing it
  /// controls is most useful. This one starts off because turning it on is what makes
  /// "Nothing you type is written down" and "the keyboard does not learn" stop being true of
  /// a phone, and nobody arrives at a new keyboard having asked for that. `VerbatimSkips` is
  /// the store; it asks this before it writes to disk in `record(_:)` and again before it
  /// hands any word to the matcher in `entries()`, so off is off for both halves.
  ///
  /// **The switch is a setting and the words are not.** It records a choice a person made,
  /// which is what this container is for; the words go in a file of their own, for the same
  /// reason the word lists do.
  public static var recordsVerbatimSkips: Bool {
    store?.bool(forKey: Key.recordsVerbatimSkips) ?? false
  }

  public static func setRecordsVerbatimSkips(_ on: Bool) {
    store?.set(on, forKey: Key.recordsVerbatimSkips)
  }

  // MARK: - The one thing the keyboard tells the app

  /// What a keyboard last saw of its own Full Access, or `nil` when it has never said. Keyed by
  /// the keyboard's bundle identifier: the app has two keyboards, each reports from its own
  /// process, and one shared key let the last one presented speak for both. Whether iOS lets the
  /// two differ is not measured; keying them apart means the app never has to assume it.
  ///
  /// **`nil` is three situations at once and the app must not collapse them.** The keyboard
  /// may never have been on screen since it was added; the container may be unreachable; and
  /// the keyboard may have been unable to write, because Apple's guide gives a keyboard
  /// without open access "read-only access to containing app's shared containers". The third
  /// one is the awkward one: not having the permission is one of the reasons you cannot
  /// report not having it. `FullAccess.State.unreported` carries all three deliberately.
  public static func reportedFullAccess(of keyboard: String) -> Bool? {
    let key = Key.reportedFullAccessPrefix + keyboard
    guard let store, store.object(forKey: key) != nil else { return nil }
    return store.bool(forKey: key)
  }

  /// A keyboard says what it saw, under its own bundle identifier. Does nothing when the
  /// container refuses the write, which is a state rather than an error: the app reads that as
  /// not having heard.
  public static func reportFullAccess(_ granted: Bool, for keyboard: String) {
    store?.set(granted, forKey: Key.reportedFullAccessPrefix + keyboard)
  }

  /// What both keyboard extensions call: reports under the calling extension's own identifier,
  /// which is its main bundle's.
  public static func reportOwnFullAccess(_ granted: Bool) {
    guard let keyboard = Bundle.main.bundleIdentifier else { return }
    reportFullAccess(granted, for: keyboard)
  }

  // MARK: - What the app tells the keyboard

  /// The gain the keyboard should use: whatever was stored, or the shipped curve.
  ///
  /// **A partially written setting reads as no setting at all.** The five numbers are one
  /// choice, and four of them plus a default for the fifth is a curve nobody picked, so a
  /// missing key sends the whole read back to `CursorGain.standard` rather than filling a
  /// gap.
  public static var cursorGain: CursorGain {
    guard let store,
      let slowStep = number(Key.slowPointsPerCharacter, in: store),
      let fastStep = number(Key.fastPointsPerCharacter, in: store),
      let slowSpeed = number(Key.slowSpeed, in: store),
      let fastSpeed = number(Key.fastSpeed, in: store),
      let smoothing = number(Key.speedSmoothing, in: store)
    else { return .standard }

    return CursorGain(
      slowPointsPerCharacter: slowStep,
      fastPointsPerCharacter: fastStep,
      slowSpeed: slowSpeed,
      fastSpeed: fastSpeed,
      speedSmoothing: smoothing,
    )
  }

  /// Writes a gain for the keyboard to pick up on its next drag. Does nothing when the
  /// container is unreachable, which the app reports rather than hides.
  public static func setCursorGain(_ gain: CursorGain) {
    guard let store else { return }
    store.set(Double(gain.slowPointsPerCharacter), forKey: Key.slowPointsPerCharacter)
    store.set(Double(gain.fastPointsPerCharacter), forKey: Key.fastPointsPerCharacter)
    store.set(Double(gain.slowSpeed), forKey: Key.slowSpeed)
    store.set(Double(gain.fastSpeed), forKey: Key.fastSpeed)
    store.set(Double(gain.speedSmoothing), forKey: Key.speedSmoothing)
  }

  /// Puts the shipped curve back by removing the stored one, so that "reset" and "never
  /// set" are the same state rather than two that could drift.
  public static func resetCursorGain() {
    guard let store else { return }
    for key in [
      Key.slowPointsPerCharacter, Key.fastPointsPerCharacter, Key.slowSpeed, Key.fastSpeed,
      Key.speedSmoothing,
    ] {
      store.removeObject(forKey: key)
    }
  }

  /// `object(forKey:)` rather than `double(forKey:)`, because the latter answers 0 for a
  /// key that was never written and 0 is a value a person could have chosen.
  private static func number(_ key: String, in store: UserDefaults) -> CGFloat? {
    (store.object(forKey: key) as? Double).map { CGFloat($0) }
  }
}
