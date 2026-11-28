// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md A.110 — transcribing an audio file, and what happens when the person leaves the app.
//   ContinuedWork.swift — the one owner of this object, and when it makes one.
//   https://developer.apple.com/documentation/activitykit/displaying-live-data-with-live-activities
//     "In general, your app needs to be in the foreground to start a Live Activity. You can update
//     or end a Live Activity from your app while it runs in the background". Read 2026-11-18.

// `Activity` is not marked Sendable in the SDK. Every use here is on the main actor and is handed only
// to ActivityKit's own async calls, which is the unannotated-module case `@preconcurrency` is for.
@preconcurrency import ActivityKit
import Foundation
import os

/// The Live Activity for long work when iOS will not draw one: what a continued processing task
/// shows, drawn by the app. `ContinuedWork` makes one only when it falls back to background time, and
/// ends it when the work ends.
///
/// **It says when the app has stopped.** The app refreshes the activity while it works; iOS suspends
/// the app when its background time is up, the refreshes stop, and within `staleAfter` the activity
/// reads as paused (`ContinuedWorkActivityReading`) instead of counting down a time left that is no
/// longer moving.
@MainActor
final class ContinuedWorkActivity {
  /// How long the content stays current without a refresh, and how often the app refreshes it while
  /// the work runs. Short, because a suspended app's activity should say so soon.
  nonisolated static let staleAfter: TimeInterval = 45
  nonisolated static let refreshInterval: TimeInterval = 15

  /// Whether a new reading is worth sending: a whole percent more, or a different line. Progress
  /// arrives many times a second on a short window, and every send is an update for iOS to draw.
  nonisolated static func changed(
    from shown: ContinuedWorkActivityAttributes.ContentState,
    to next: ContinuedWorkActivityAttributes.ContentState,
  ) -> Bool {
    let percent = { (state: ContinuedWorkActivityAttributes.ContentState) in
      state.fraction.map { Int($0 * 100) }
    }
    return percent(shown) != percent(next) || shown.subtitle != next.subtitle
      || shown.isDone != next.isDone
  }

  private let activity: Activity<ContinuedWorkActivityAttributes>
  private var shown: ContinuedWorkActivityAttributes.ContentState
  private var refresh: Timer?
  /// ActivityKit's calls are async; chaining them keeps an update from landing after the end.
  private var lastCall: Task<Void, Never>?
  private static let log = Logger(subsystem: "com.tg-techie.app.keybored", category: "continued-work")

  /// Shows the activity, with Stop calling `onStop`; `nil` when iOS will not show one (Live
  /// Activities turned off for the app, say). Call it in the foreground.
  init?(title: String, subtitle: String, onStop: @escaping @MainActor () -> Void) {
    let state = ContinuedWorkActivityAttributes.ContentState(fraction: nil, subtitle: subtitle)
    do {
      activity = try Activity.request(
        attributes: ContinuedWorkActivityAttributes(title: title),
        content: Self.content(state),
        pushType: nil,
      )
    } catch {
      Self.log.error("activity refused: \(error.localizedDescription, privacy: .public)")
      return nil
    }
    shown = state
    ContinuedWorkActions.stop = onStop
    startRefresh()
  }

  /// How far the work has got, and the line saying so.
  func report(fraction: Double, subtitle: String) {
    let next = ContinuedWorkActivityAttributes.ContentState(fraction: fraction, subtitle: subtitle)
    guard Self.changed(from: shown, to: next) else { return }
    shown = next
    let content = Self.content(next)
    chain { [activity] in await activity.update(content) }
  }

  /// The work is over. Finished work stays on screen saying so, for iOS to take down in its own
  /// time; work that stopped or failed goes at once, because the app's own screen says why.
  func end(success: Bool) {
    refresh?.invalidate()
    refresh = nil
    ContinuedWorkActions.stop = nil
    var final = shown
    final.isDone = success
    if success { final.fraction = 1 }
    let content = ActivityContent(state: final, staleDate: nil)
    let policy: ActivityUIDismissalPolicy = success ? .default : .immediate
    chain { [activity] in await activity.end(content, dismissalPolicy: policy) }
  }

  /// A fresh process is running no work, so any activity still up is from a process that ended
  /// without ending it, and the work it shows went with that process. Called once at launch.
  static func endLeftovers() {
    for leftover in Activity<ContinuedWorkActivityAttributes>.activities {
      Task { await leftover.end(nil, dismissalPolicy: .immediate) }
    }
  }

  private static func content(_ state: ContinuedWorkActivityAttributes.ContentState)
    -> ActivityContent<ContinuedWorkActivityAttributes.ContentState>
  {
    ActivityContent(state: state, staleDate: Date().addingTimeInterval(staleAfter))
  }

  /// Re-sends the content with a later stale date while the app runs, including the stretches where
  /// the work reports nothing (Parakeet's seams, after its windows).
  private func startRefresh() {
    let timer = Timer(timeInterval: Self.refreshInterval, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self else { return }
        let content = Self.content(self.shown)
        self.chain { [activity = self.activity] in await activity.update(content) }
      }
    }
    RunLoop.main.add(timer, forMode: .common)
    refresh = timer
  }

  private func chain(_ call: @escaping @MainActor () async -> Void) {
    let previous = lastCall
    lastCall = Task {
      await previous?.value
      await call()
    }
  }
}
