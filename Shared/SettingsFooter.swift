// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   AGENTS.md, "Who the app's text is written for" — the audience is the public, a
//   technical reader who needs to know what a control does, not our process or doubts.
//   AGENTS.md, "The documents that decide a string" — Apple's Writing guidance: "Describe
//   what it does when turned on, and people can infer the opposite", and "If you can use
//   fewer words, do so."
//
// **Every settings footer in the app is a value here, and that is the point.** Footers were
// running two and three times the height of the rows they explained, because each was a
// small paragraph written inline in a view. Footers are checked mechanically and written for a
// human audience. Two things follow from gathering them here:
//
//   - **One place to read the app's voice.** A footer that has drifted long, or into
//     describing a mechanism rather than a control, is visible beside its neighbours rather
//     than buried in a `Section` closure.
//   - **They can be measured.** `FooterLengthTests` renders each of these at the footnote
//     font and the grouped-list width and fails the build when one wraps past two lines. A
//     footer inlined as a string literal in a view could not be reached by that test, which
//     is why `FooterLengthTests` also forbids one: every footer comes from a named value,
//     here or on the state type it describes.
//
// The state-derived footers live on the type whose state they read — `FullAccess.State`,
// `KeyboardInstallation.State`, `DictationRecorder.MicAuthorization`, and
// `DictationState.guidance` — so a view maps a model value to a string rather than deciding
// it (the spine rule, AGENTS.md). Those types delegate their wording to the constants below,
// so the copy still has one home.

import Foundation

/// The copy for every settings footer in the container app, gathered so it can be read as
/// one voice and measured as one budget. See the file header.
enum SettingsFooter {
  // MARK: - Typing and words (KeyboardSettingsSections)

  static var autocorrection: String {
    "Replaces a word with a close suggestion when you press space. Stronger levels fix "
      + "more slips."
  }

  static var swipeTyping: String {
    "Slide a finger through a word's letters and lift to type it."
  }

  static var emojiHistory: String {
    "Counts the emoji you insert over 60 days, on this device, to show the ones you use "
      + "most and today."
  }

  static var cleanLinks: String {
    "Removes tracking parameters, such as utm_source and fbclid, from pasted links."
  }

  static var pasteButton: String {
    "Off never reads the clipboard; On checks for text to paste; preview reads it to show, "
      + "so iOS asks."
  }

  static var words: String {
    "\(Branding.displayName) predicts from a built-in word list. Turning on a source adds "
      + "its words to it."
  }

  static var corrections: String {
    "Remembers a word when you tap the left suggestion to keep it, so it stops being "
      + "corrected. Nothing else is saved."
  }

  // MARK: - Try It (TryItSections, CursorScreen, FieldsScreen)

  static var tryItCursor: String {
    "Drag the space bar to move the cursor, and set how far it travels."
  }

  static var tryItFieldKinds: String {
    "Type in a field of each kind, and switch to the system keyboard to compare."
  }

  static var cursorField: String {
    "Touch and hold the space bar here, then slide to move the cursor."
  }

  static var cursorTravel: String {
    "Set how far your finger moves per character, dragging slowly and dragging fast."
  }

  static var cursorSpeeds: String {
    "Below the first speed it uses the slow setting, above the second the fast, and blends "
      + "between."
  }

  static var cursorSteadiness: String {
    "Smooths the cursor by averaging your finger's speed as you drag."
  }

  static var fieldsSystemKeyboard: String {
    "Shows the system keyboard in these fields instead of \(Branding.displayName)."
  }

  static var fieldKindsList: String {
    "What the field asks for decides the bottom row. iOS has no emoji field kind; that key "
      + "is on the keyboard."
  }

  static var returnKeys: String {
    "The return key each field requests. All other traits are identical."
  }

  // MARK: - Word sources and kept words (WordSourceScreen, KeptWordsScreen)

  static var wordSourceState: String {
    "Rebuilt the next time the keyboard appears. The date is when the list changed, not "
      + "when it was read."
  }

  static var wordSourceActions: String {
    "Rebuild discards the list and rebuilds it on the keyboard's next appearance. Clear "
      + "discards it without rebuilding."
  }

  static var storedNotTransmitted: String {
    "Stored on this device. Not transmitted."
  }

  static var keptWordsToggle: String {
    "Remembers a word you keep over its correction, so it stops being corrected. Stays on "
      + "this device."
  }

  static var keptWordsState: String {
    "Saved on this device and used for suggestions. Not transmitted."
  }

  /// The list is full. `count` is `SharedVerbatimSkipStore.capacity`, kept out of the copy's
  /// home so the number stays a single source of truth.
  static func keptWordsFull(capacity: Int) -> String {
    "This list is full at \(capacity) words, so no more are saved. Clear it to start again."
  }

  static var keptWordsActions: String {
    "Clear deletes the saved words. Export sends them wherever you choose."
  }

  // MARK: - Layout and routing (LayoutSelectorSection, SettingsRouteGroup, DictationEntry)

  static var tabbedLayout: String {
    "Show the app as four tabs instead of one scrolling list."
  }

  static var settingsRoute: String {
    "Set Paste from Other Apps to Allow, so iOS stops asking each time you paste."
  }

  static var dictationEntry: String {
    "Hold the return key to dictate. Off until you turn it on."
  }

  // MARK: - Setup states (delegated to by the state types)

  static var installationAdded: String {
    "Tap the globe key to switch keyboards. Touch and hold it for a list."
  }

  static var installationNotAdded: String {
    "To add a keyboard, go to Settings, then tap General, then Keyboard, then Keyboards, then Add "
      + "New Keyboard."
  }

  static var fullAccessGranted: String {
    "Turns on haptics and the Paste button in other apps. \(Branding.displayName) does not "
      + "send what you type."
  }

  /// Off, the footer is the path to turn it on and nothing else, the same shape as
  /// `installationNotAdded`: the status row already says it is off, and two lines cannot hold
  /// the route as well as what the permission buys, so the route wins because it is the
  /// actionable half. What Full Access buys, and that nothing typed is sent, is on
  /// `fullAccessGranted`.
  static func fullAccessDenied(for keyboard: String) -> String {
    FullAccess.settingsSentence(for: keyboard)
  }

  static var microphoneGranted: String {
    "Lets dictation hear you. Speech becomes text on this device, not recorded or sent."
  }

  static var microphoneDenied: String {
    "Allow microphone access in Settings, Privacy & Security, Microphone to dictate."
  }

  static var microphoneNotDetermined: String {
    "Dictation needs microphone access to hear you."
  }

  // MARK: - Dictation screen (DictationScreen, DictationLiveScreen, DictationEngineSection)

  static var dictateToggle: String {
    "Hold the return key to dictate; speech becomes text on this device. Needs Full Access "
      + "and the microphone."
  }

  static var keepMicrophoneOn: String {
    "Leaves the microphone on after a dictation, so the next one starts right away."
  }

  static var models: String {
    "A model downloads once and runs on this device. The checked one is used for dictation "
      + "and audio files."
  }

  static var audioFiles: String {
    "Transcribes a recording on this device with the checked model. Recordings can also be "
      + "shared to \(Branding.displayName)."
  }

  static var clearDictationData: String {
    "Removes the last dictation's text kept for the keyboard. It clears on its own once "
      + "typed."
  }

  static var copyDiagnostics: String {
    "Copies technical details to share when reporting a dictation problem."
  }

  static var engineMicReady: String {
    "The microphone is on, so the next dictation starts right away."
  }

  static var turnOnMicrophone: String {
    "Turn On Microphone gets it ready, so the next dictation starts right away."
  }

  static var enginePreloading: String {
    "The selected model loads when the app opens, so the first dictation starts right away."
  }

  /// Every footer this type owns, labelled, for `FooterLengthTests` to measure. A new
  /// static footer above is added here too; the source guard in that test makes sure a view
  /// cannot smuggle in a footer that bypasses this roster (it forbids a string literal in a
  /// `footer:` closure), and the length test fails the build if any string here wraps past
  /// two lines. The dictation status line (`DictationState.guidance`) and a word source's
  /// `explanation` are footers that live on their own types; that test measures them from
  /// there, alongside this roster.
  static var allForTesting: [(label: String, text: String)] {
    [
      ("autocorrection", autocorrection),
      ("swipeTyping", swipeTyping),
      ("emojiHistory", emojiHistory),
      ("pasteButton", pasteButton),
      ("cleanLinks", cleanLinks),
      ("words", words),
      ("corrections", corrections),
      ("tryItCursor", tryItCursor),
      ("tryItFieldKinds", tryItFieldKinds),
      ("cursorField", cursorField),
      ("cursorTravel", cursorTravel),
      ("cursorSpeeds", cursorSpeeds),
      ("cursorSteadiness", cursorSteadiness),
      ("fieldsSystemKeyboard", fieldsSystemKeyboard),
      ("fieldKindsList", fieldKindsList),
      ("returnKeys", returnKeys),
      ("wordSourceState", wordSourceState),
      ("wordSourceActions", wordSourceActions),
      ("storedNotTransmitted", storedNotTransmitted),
      ("keptWordsToggle", keptWordsToggle),
      ("keptWordsState", keptWordsState),
      ("keptWordsFull", keptWordsFull(capacity: 1000)),
      ("keptWordsActions", keptWordsActions),
      ("tabbedLayout", tabbedLayout),
      ("settingsRoute", settingsRoute),
      ("dictationEntry", dictationEntry),
      ("installationAdded", installationAdded),
      ("installationNotAdded", installationNotAdded),
      ("fullAccessGranted", fullAccessGranted),
      // The longest keyboard name, the voice keyboard's (project.yml), is the binding case.
      ("fullAccessDenied", fullAccessDenied(for: "\(Branding.displayName) Voice")),
      ("microphoneGranted", microphoneGranted),
      ("microphoneDenied", microphoneDenied),
      ("microphoneNotDetermined", microphoneNotDetermined),
      ("dictateToggle", dictateToggle),
      ("keepMicrophoneOn", keepMicrophoneOn),
      ("models", models),
      ("audioFiles", audioFiles),
      ("clearDictationData", clearDictationData),
      ("copyDiagnostics", copyDiagnostics),
      ("engineMicReady", engineMicReady),
      ("turnOnMicrophone", turnOnMicrophone),
      ("enginePreloading", enginePreloading),
    ]
  }
}
