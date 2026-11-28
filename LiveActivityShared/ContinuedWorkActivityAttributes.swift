// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// Every string here is read by the public; AGENTS.md, "Who the app's text is written for".
//
// References:
//   SPEC.md A.110 — transcribing an audio file, and what happens when the person leaves the app.
//   KeyBored/Dictation/ContinuedWork.swift — the only thing that starts this activity, and why.
//   https://developer.apple.com/documentation/widgetkit/adding-interactivity-to-widgets-and-live-activities
//     "if the intent conforms to ... LiveActivityIntent ... the system performs the app intent in
//     the app's process." Read 2026-11-18.

import ActivityKit
import AppIntents
import Foundation

/// Long work the person started and left the app during, shown the way iOS 26 shows a continued
/// processing task: a title, a line under it, how far it has got, and a way to stop it. The app
/// draws its own only when iOS will not run one (`ContinuedWork`), so the two never show together.
struct ContinuedWorkActivityAttributes: ActivityAttributes {
  struct ContentState: Codable, Hashable {
    /// How far the work has got, 0–1, once it can say.
    var fraction: Double?
    /// The line under the title: the time left, or how far it has got.
    var subtitle: String
    /// Over, and finished. Kept on screen so the person sees it is done.
    var isDone: Bool = false
  }

  /// "Transcribing Interview".
  let title: String
}

/// The app's side of the activity's Stop button, registered by the work that is running; `nil` in
/// the widget's process, and whenever nothing is.
@MainActor
enum ContinuedWorkActions {
  static var stop: (() -> Void)?
}

/// Stop from the Live Activity: what Cancel on the work's own screen does.
struct StopContinuedWorkIntent: LiveActivityIntent {
  static let title: LocalizedStringResource = "Stop"
  /// The activity's button, not something to offer in Shortcuts.
  static let isDiscoverable = false

  init() {}

  @MainActor
  func perform() async throws -> some IntentResult {
    ContinuedWorkActions.stop?()
    return .result()
  }
}

/// What the activity shows, decided once so the widget's views only lay it out (AGENTS.md, "Business
/// logic is separated from presentation"). **Stale means the app has stopped running**: it refreshes
/// the activity while it works, and iOS suspends it when its background time is up, with the work
/// paused inside it. The activity then says so rather than a time left that is no longer counting.
struct ContinuedWorkActivityReading: Equatable {
  let title: String
  let line: String
  let fraction: Double?
  let isDone: Bool
  let offersStop: Bool

  init(title: String, state: ContinuedWorkActivityAttributes.ContentState, isStale: Bool) {
    self.title = title
    fraction = state.fraction
    isDone = state.isDone
    if state.isDone {
      line = Self.doneLine
      offersStop = false
    } else if isStale {
      line = Self.pausedLine
      offersStop = true
    } else {
      line = state.subtitle
      offersStop = true
    }
  }

  /// "42%", for the compact presentations.
  var percent: String? {
    fraction.map { $0.formatted(.percent.precision(.fractionLength(0))) }
  }

  static let stopTitle = "Stop"
  static let doneLine = "Done. Open the app to see it."
  static let pausedLine = "Paused. It continues when you open the app."
}
