// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md A.101 — the Live Activity.
//   https://developer.apple.com/documentation/widgetkit/adding-interactivity-to-widgets-and-live-activities
//     "if the intent conforms to ... LiveActivityIntent ... the system performs the app intent in
//     the app's process." Read 2026-11-18.

import ActivityKit
import AppIntents
import Foundation

/// What the app and the Live Activity widget share, and nothing else: compiled into both, never
/// into a keyboard. The content state is `DictationStatus` itself, so the activity draws the one
/// dictation state (SPEC.md A.100) in the words every other surface already uses.
struct DictationActivityAttributes: ActivityAttributes {
  typealias ContentState = DictationStatus
}

/// The app's side of the activity's buttons. The intents below run in the app's process (see the
/// reference above), where `DictationLiveActivity` registers the recorder's own entry points here at
/// launch. So a button on the activity calls exactly what the app's Pause and Turn Off Microphone
/// buttons call; there is no second implementation of either. In the widget's process this stays
/// `nil` and is never reached.
@MainActor
enum DictationActivityActions {
  static var setPaused: ((Bool) -> Void)?
  static var turnOffMicrophone: (() async -> Void)?
}

/// Pause or resume the dictation from the Live Activity.
struct SetDictationPausedIntent: LiveActivityIntent {
  static let title: LocalizedStringResource = "Pause Dictation"
  /// The activity's button, not something to offer in Shortcuts.
  static let isDiscoverable = false

  @Parameter(title: "Paused")
  var paused: Bool

  init() {}
  init(paused: Bool) { self.paused = paused }

  @MainActor
  func perform() async throws -> some IntentResult {
    DictationActivityActions.setPaused?(paused)
    return .result()
  }
}

/// Turn Off Microphone from the Live Activity: ends any dictation, and the activity with it.
struct TurnOffMicrophoneIntent: LiveActivityIntent {
  static let title: LocalizedStringResource = "Turn Off Microphone"
  static let isDiscoverable = false

  init() {}

  @MainActor
  func perform() async throws -> some IntentResult {
    await DictationActivityActions.turnOffMicrophone?()
    return .result()
  }
}

/// What the activity shows, decided once from the status and whether the app has kept it current,
/// so the widget's views only lay it out (AGENTS.md, "Business logic is separated from
/// presentation"). Stale means the app has not refreshed the activity within its interval, which
/// happens only if the app ended without the chance to end it: the reading then stops claiming a
/// state it cannot vouch for, and offers no button that would act on a session that may be gone.
struct DictationActivityReading: Equatable {
  let title: String
  let line: String?
  let symbol: String
  /// Words are being written now: drawn in the recording colour, with the waveform beside it.
  let isRecording: Bool
  /// Pause or Resume, while there is a dictation to pause.
  let pause: DictationStatus.PauseControl?
  let offersTurnOff: Bool

  init(_ status: DictationStatus, isStale: Bool) {
    if isStale {
      title = DictationStatus.staleTitle
      line = DictationStatus.staleLine
      symbol = "mic.badge.xmark"
      isRecording = false
      pause = nil
      offersTurnOff = false
      return
    }
    title = status.microphoneTitle
    line = status.dictationLine
    symbol = status.microphoneSymbol
    isRecording = status.isRecording
    pause = status.pauseControl
    offersTurnOff = status.canTurnOffMicrophone
  }
}
