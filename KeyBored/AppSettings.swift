// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   Shared/SharedSettings.swift — the container this reads and writes, and what it may hold.
//   Shared/DerivedWords.swift, Shared/VerbatimSkips.swift — the word files the screens show.
//   SPEC.md Appendix A.84 — the measurement that produced this file.

import Observation
import SwiftUI

/// The container app's one live view of what a person has set, and the lists those
/// settings govern. Every control on every screen reads through this object and writes
/// through it, and nothing in the app holds a copy of a setting.
///
/// **Why there is an object at all, when the container is a `UserDefaults` suite a view
/// could read directly.** Before 2026-09-10 every switch and slider was a `@State` seeded
/// from `SharedSettings` and written back by an `onChange`. That is five private copies of
/// the store, each taken at a moment SwiftUI chooses rather than the moment the screen is
/// looked at, and it produced a switch that showed off again after the screen was left and
/// reopened. Measured on a simulator through the accessibility bridge:
/// the write landed and survived a relaunch, and the switch read back off because the
/// child screen's `@State` had been seeded when the parent's body built the destination,
/// not when the screen appeared; it re-seeded only when something else made the parent
/// re-render. The row on the front page was the same fault on another schedule — a `@State`
/// summary refreshed in an `onAppear` that sat on the `NavigationStack` and so fired once
/// per launch. Two copies of one value, each stale by its own rule, and the defect
/// expressible on every control because every control had a copy.
///
/// **So the settings are computed, not stored.** Each property reads the container on
/// every access and writes it on every set, registering with the observation system by
/// hand so that a screen which read a setting is re-rendered when any screen writes it.
/// There is no value to go stale because there is no value held. A `UserDefaults` read is
/// a dictionary lookup in this process, which is why this is affordable where a file read
/// would not be.
///
/// **The word lists are stored, and there is one path that reloads them.** Reading one
/// opens a file, and SwiftUI evaluates a body far more often than a list changes, so they
/// are cached here — but every mutation the app can make goes through this object and
/// reloads the list it touched, and `reload()` re-reads everything when the app comes back
/// to the front, because the keyboard may have written while the app was away. A screen
/// cannot show a count the store no longer has, because no screen holds a count.
///
/// **What this is not.** Not a second settings channel: `SharedSettings` still owns the
/// keys and the defaults, and the keyboard still reads it directly. This is the app's view
/// of it, and it exists because a view needs to be told when what it shows has changed.
@MainActor
@Observable
final class AppSettings {
  /// Bumped by `reload()`. Every computed setting reads it, so bumping it re-renders every
  /// screen that shows a setting — the one lever that says "the container may have changed
  /// underneath you" without this object knowing which key did.
  private var generation = 0

  private(set) var keptWords: WordList?
  private(set) var derivedLists: [WordSource: DerivedList?] = [:]

  /// The two Setup-gate facts, held here rather than in each root's own `@State` so that both
  /// roots — the single-list `ContentView` and the tabbed root — read the identical value.
  /// They are snapshots re-read by `reload()` on every foreground for the same reason the word
  /// lists are: `KeyboardSetup.current` reads the enabled-keyboards preference and the reports in
  /// the shared container, neither of which should run on every `body`, and the only way either
  /// changes is a trip to Settings and back. Before 0.0.69 `ContentView` owned both as `@State`
  /// and refreshed them in its own `scenePhase` handler; hoisting the settings object above the
  /// two roots left the gate facts without a shared home, and this is it.
  private(set) var keyboards = KeyboardSetup(keyboards: [])

  private let keptWordStore = SharedVerbatimSkipStore()

  init() {
    reload()
  }

  /// Re-read everything from the container and the files. Called when the app comes to the
  /// front, because the keyboard's list rebuilds and the keyboard's kept words can both have
  /// changed while it was away.
  func reload() {
    generation += 1
    hasClearedEmojiHistory = false
    keptWords = keptWordStore.list()
    for source in WordSource.allCases {
      derivedLists[source] = DerivedWords.list(for: source)
    }
    keyboards = KeyboardSetup.current
  }

  /// Whether the container answered at all. See `SharedSettings.isReachable`.
  var isReachable: Bool {
    _ = generation
    return SharedSettings.isReachable
  }

  // MARK: - Settings, read through and written through

  /// How readily a space, a return or a punctuation mark replaces a word with the keyboard's
  /// reading of it. `SharedSettings.autocorrection` owns the storage and the default.
  var autocorrection: Autocorrection {
    get {
      access(keyPath: \.autocorrection)
      _ = generation
      return SharedSettings.autocorrection
    }
    set {
      withMutation(keyPath: \.autocorrection) {
        SharedSettings.setAutocorrection(newValue)
      }
    }
  }

  /// What the keyboard does about the clipboard. `PasteOffer` carries the three states.
  ///
  /// **Leaving the preview state deletes what the last read stored, rather than leaving it
  /// unread.** Only that state justifies holding a copy of the clipboard, so when it is no
  /// longer selected the copy goes. Ignoring it would leave the text on disk outliving the
  /// setting that put it there. `PasteCache` is the file. It lives in the setter because it
  /// is a consequence of the setting changing, whichever control changed it.
  var pasteOffer: PasteOffer {
    get {
      access(keyPath: \.pasteOffer)
      _ = generation
      return SharedSettings.pasteOffer
    }
    set {
      withMutation(keyPath: \.pasteOffer) {
        SharedSettings.setPasteOffer(newValue)
        if newValue != .preview { SharedPasteCacheStore().clear() }
      }
    }
  }

  /// Whether the keyboard writes down a word you kept over its own suggestion.
  var recordsVerbatimSkips: Bool {
    get {
      access(keyPath: \.recordsVerbatimSkips)
      _ = generation
      return SharedSettings.recordsVerbatimSkips
    }
    set {
      withMutation(keyPath: \.recordsVerbatimSkips) {
        SharedSettings.setRecordsVerbatimSkips(newValue)
      }
    }
  }

  /// Whether swiping across the letters types a word (SPEC.md A.103).
  var swipeTyping: Bool {
    get {
      access(keyPath: \.swipeTyping)
      _ = generation
      return SharedSettings.swipeTyping
    }
    set {
      withMutation(keyPath: \.swipeTyping) {
        SharedSettings.setSwipeTyping(newValue)
      }
    }
  }

  /// Whether tracking parameters come off links as they are pasted.
  var cleansLinksOnPaste: Bool {
    get {
      access(keyPath: \.cleansLinksOnPaste)
      _ = generation
      return SharedSettings.cleansLinksOnPaste
    }
    set {
      withMutation(keyPath: \.cleansLinksOnPaste) {
        SharedSettings.setCleansLinksOnPaste(newValue)
      }
    }
  }

  /// Whether the emoji panel counts what is inserted from it (SPEC.md A.107).
  var emojiHistory: Bool {
    get {
      access(keyPath: \.emojiHistory)
      _ = generation
      return SharedSettings.emojiHistory
    }
    set {
      withMutation(keyPath: \.emojiHistory) {
        SharedSettings.setEmojiHistory(newValue)
      }
    }
  }

  /// Asks the keyboard to forget the emoji it has counted, which it does when its panel next opens.
  func clearEmojiHistory() {
    SharedSettings.clearEmojiHistory()
    hasClearedEmojiHistory = true
  }

  /// Whether Clear has been pressed and nothing can have been counted since, because the app has not
  /// been left. The counts are the keyboard's and the app cannot see them.
  private(set) var hasClearedEmojiHistory = false

  /// Whether the dictation trial is on (SPEC.md A.91). Read through on every access like
  /// the rest, so the keyboard's next hold sees what this switch says.
  var dictationTrial: Bool {
    get {
      access(keyPath: \.dictationTrial)
      _ = generation
      return SharedSettings.dictationTrial
    }
    set {
      withMutation(keyPath: \.dictationTrial) {
        SharedSettings.setDictationTrial(newValue)
      }
    }
  }

  /// Whether the app offers dictation's controls: the microphone in Setup, Keep Microphone On, and
  /// the live sections of the Dictation screen. **Either keyboard can dictate**: the typing keyboard
  /// once Dictate by Holding Return is on, the voice keyboard whenever it is added. An earlier
  /// version let the switch alone decide this, which hid the microphone from the voice keyboard
  /// while it was using it.
  var offersDictation: Bool {
    dictationTrial || keyboards.voiceKeyboardMayBeAdded
  }

  /// Which of the app's two roots is shown: the single scrolling list, or the four-tab layout.
  ///
  /// **App-local, not in `SharedSettings`, and that is deliberate.** Every other setting on this
  /// object is a choice the keyboard reads, so it lives in the shared container and `PRIVACY.md`
  /// accounts for it. This one is a preference about how the container app draws itself; the
  /// keyboard has no use for it. It goes in the app's own `UserDefaults` for the same reason
  /// `DictationRecorder.selectedEngineID` does — a container-only choice does not belong in the
  /// channel whose whole claim is that it carries only what crosses to the keyboard. It is read
  /// through and written through like the rest so a toggle in either root re-renders the other.
  ///
  /// **On by default: the tabbed layout is the shipped default, and both roots stay first-class.**
  /// The selector is reachable from a control in both layouts so either can be turned off from the
  /// other, and the single list is a maintained, supported layout behind the toggle rather than a
  /// legacy path.
  var useTabbedLayout: Bool {
    get {
      access(keyPath: \.useTabbedLayout)
      _ = generation
      return Self.usesTabbedLayout(stored: UserDefaults.standard.object(forKey: Self.useTabbedLayoutKey) as? Bool)
    }
    set {
      withMutation(keyPath: \.useTabbedLayout) {
        UserDefaults.standard.set(newValue, forKey: Self.useTabbedLayoutKey)
      }
    }
  }
  private static let useTabbedLayoutKey = "app.useTabbedLayout"

  /// The effective layout given what the store holds, as a pure decision so the default is
  /// testable without the global store. **An absent value means the person has never chosen, and
  /// the default is the tabbed layout; a present value is honoured.** `UserDefaults.bool(forKey:)`
  /// folds absent into `false`, which would make the single list the default and cannot express
  /// this; reading the object and mapping it here keeps the two apart. Pure and `static` for the
  /// same reason `DictationRecorder.shouldClearLeftoverRequest` is: the store-backed property is
  /// hard to test in isolation (a value a prior process persisted cannot be made to read absent
  /// in-process on the simulator, the cfprefsd caching AGENTS.md flags), so the decision it turns
  /// on is a pure function a test drives directly.
  nonisolated static func usesTabbedLayout(stored: Bool?) -> Bool { stored ?? true }

  /// Whether the app keeps the microphone open between dictations so the next start does not reopen
  /// the app and move focus to it (SPEC.md A.91). **On by default**; the setting is the off switch for those who do not want the microphone held open,
  /// in which case dictation behaves as it did in 0.0.70.
  ///
  /// **App-local like `useTabbedLayout`, and the keyboard never reads it.** The storage key and the
  /// default live on `DictationRecorder`, which is the runtime consumer; this is the bindable view a
  /// toggle holds, read through and written through so the switch and the recorder agree. The
  /// keyboard learns the effect through the armed heartbeat, not this key, so it stays off the
  /// shared container and `PRIVACY.md`.
  var keepsMicrophoneOn: Bool {
    get {
      access(keyPath: \.keepsMicrophoneOn)
      _ = generation
      let stored = UserDefaults.standard.object(forKey: DictationRecorder.keepMicrophoneOnKey)
      return DictationRecorder.keepsMicrophoneOn(stored: stored as? Bool)
    }
    set {
      withMutation(keyPath: \.keepsMicrophoneOn) {
        UserDefaults.standard.set(newValue, forKey: DictationRecorder.keepMicrophoneOnKey)
      }
    }
  }

  /// The curve the space bar's trackpad uses. Written through on every change so the
  /// keyboard picks it up on its next drag.
  var cursorGain: CursorGain {
    get {
      access(keyPath: \.cursorGain)
      _ = generation
      return SharedSettings.cursorGain
    }
    set {
      withMutation(keyPath: \.cursorGain) {
        SharedSettings.setCursorGain(newValue)
      }
    }
  }

  /// Puts the shipped curve back. `SharedSettings.resetCursorGain` says why that is a
  /// removal and not a write of `.standard`.
  func resetCursorGain() {
    withMutation(keyPath: \.cursorGain) {
      SharedSettings.resetCursorGain()
    }
  }

  /// The word sources the keyboard predicts with. A set rather than a property per source,
  /// because `WordSource` is meant to grow without this file changing; the set is the one
  /// key path the observation system tracks for all of them.
  var enabledSources: Set<WordSource> {
    get {
      access(keyPath: \.enabledSources)
      _ = generation
      return Set(WordSource.allCases.filter { SharedSettings.isEnabled($0) })
    }
    set {
      withMutation(keyPath: \.enabledSources) {
        for source in WordSource.allCases {
          SharedSettings.setEnabled(newValue.contains(source), for: source)
        }
      }
    }
  }

  /// One source's switch, as a binding a `Toggle` can hold.
  func isEnabled(_ source: WordSource) -> Binding<Bool> {
    Binding(
      get: { self.enabledSources.contains(source) },
      set: { on in
        if on { self.enabledSources.insert(source) } else { self.enabledSources.remove(source) }
      })
  }

  // MARK: - The word lists, and the four things a person can do to them

  func derivedList(for source: WordSource) -> DerivedList? {
    derivedLists[source] ?? nil
  }

  /// Takes words out and keeps them out. `DerivedList` says why a removal has to be
  /// remembered and why the kept-words list needs no such memory.
  func remove(_ words: [String], from source: WordSource) {
    for word in words { DerivedWords.remove(word, from: source) }
    derivedLists[source] = DerivedWords.list(for: source)
  }

  /// Discards the stored list so the keyboard rebuilds it on its next appearance; the app
  /// cannot ask iOS for the words itself.
  func rebuild(_ source: WordSource) {
    DerivedWords.clear(source)
    derivedLists[source] = DerivedWords.list(for: source)
  }

  func clear(_ source: WordSource) {
    DerivedWords.clear(source)
    derivedLists[source] = nil
  }

  func removeKeptWords(_ words: [String]) {
    for word in words { keptWordStore.remove(word) }
    keptWords = keptWordStore.list()
  }

  func clearKeptWords() {
    keptWordStore.clear()
    keptWords = nil
  }

  // MARK: - What the front page's rows say

  /// What a word source row says on its right: how many words it holds, or why it holds
  /// none. **Switched off and holding nothing are different**, and a row that said "0" for
  /// both would send somebody to Clear when what they wanted was the switch.
  func summary(of source: WordSource) -> String {
    guard isEnabled(source).wrappedValue else { return "Off" }
    return derivedList(for: source).map { "\($0.count)" } ?? "None"
  }

  /// What the kept-words row says, on the same rule.
  var keptWordsSummary: String {
    guard recordsVerbatimSkips else { return "Off" }
    return keptWords.map { "\($0.count)" } ?? "None"
  }
}
