// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md A.101 — the Live Activity: when it exists, what removes it, and why.
//   https://developer.apple.com/documentation/activitykit/displaying-live-data-with-live-activities
//     "In general, your app needs to be in the foreground to start a Live Activity. You can update
//     or end a Live Activity from your app while it runs in the background". Read 2026-11-18.

// `Activity` is not marked Sendable in the SDK. Every use here is on the main actor and is handed only
// to ActivityKit's own async calls, which is the unannotated-module case `@preconcurrency` is for.
@preconcurrency import ActivityKit
import Foundation
import Observation
import os

/// The one place the app talks to ActivityKit. **The activity exists exactly while the app holds the
/// microphone**: it follows `DictationRecorder.dictationStatus`, starts when the microphone opens,
/// carries the status as its content while it is held, and ends the moment it closes, by whatever
/// surface closed it. Nothing else in the app starts, updates or ends it.
///
/// It is started where the microphone is armed, which is always with the app active (a start runs
/// only from an active app, `DictationRecorder.startPending`), which is where ActivityKit allows a
/// request. Updates and the end can then come from the background, where an armed app keeps running.
@MainActor
final class DictationLiveActivity {
  /// **Whether removing the activity turns off the microphone.** On: swiping the activity away
  /// is read as asking the microphone to turn off, so a held microphone is never left with nothing on
  /// screen to show it. Off: only the activity goes, and it is not offered again until the next
  /// time the microphone opens. It is one switch, on by default.
  /// The system ending it (its eight-hour limit) is treated the
  /// same, because the reason is the same: the microphone and the thing showing it share a lifetime.
  nonisolated static let dismissalTurnsOffMicrophone = true

  /// How long the activity's content stays current without a refresh, and how often the app
  /// refreshes it. An app that is ended without the chance to end its activity stops refreshing, and
  /// within `staleAfter` the activity says it no longer knows rather than showing "Microphone on"
  /// over a microphone that may have closed with the process.
  nonisolated static let staleAfter: TimeInterval = 150
  nonisolated static let refreshInterval: TimeInterval = 60

  /// What to do to the activity for a given status. Pure, so the rule is tested without ActivityKit.
  enum Step: Equatable {
    case none
    case request(DictationStatus)
    case update(DictationStatus)
    case end
  }

  /// `showing` is the content of the activity on screen, `nil` when there is none. `declined` is
  /// whether this microphone session already went without one — the request failed (Live Activities
  /// turned off in Settings, say) or the person removed it with `dismissalTurnsOffMicrophone` off — so it
  /// is not asked for again until the microphone has closed.
  nonisolated static func step(
    showing: DictationStatus?,
    status: DictationStatus,
    declined: Bool,
  ) -> Step {
    guard status.microphone != .off else { return showing == nil ? .none : .end }
    guard let showing else { return declined ? .none : .request(status) }
    return showing == status ? .none : .update(status)
  }

  /// The status to show, read under observation tracking so every change to it reaches `reflect`.
  private let status: @MainActor () -> DictationStatus
  private let turnOffMicrophone: @MainActor () async -> Void
  private var activity: Activity<DictationActivityAttributes>?
  private var showing: DictationStatus?
  private var declined = false
  /// Activities this object ended itself, so their end is not read as the person removing them.
  private var endedHere: Set<String> = []
  /// ActivityKit's calls are async; chaining them keeps an update from landing after the end.
  private var lastCall: Task<Void, Never>?
  private var refresh: Timer?
  private let log = Logger(subsystem: "com.tg-techie.app.keybored", category: "live-activity")

  /// Follows the recorder: its one status, and its own Pause and Turn Off Microphone, the same entry
  /// points the app's screens and the keyboards' requests reach.
  convenience init(recorder: DictationRecorder) {
    self.init(
      status: { recorder.dictationStatus },
      setPaused: { [weak recorder] paused in recorder?.setPaused(paused) },
      turnOffMicrophone: { [weak recorder] in await recorder?.turnOffMicrophone() },
    )
  }

  /// The narrow interface the activity needs, so it can be driven without a microphone.
  init(
    status: @escaping @MainActor () -> DictationStatus,
    setPaused: @escaping @MainActor (Bool) -> Void,
    turnOffMicrophone: @escaping @MainActor () async -> Void,
  ) {
    self.status = status
    self.turnOffMicrophone = turnOffMicrophone
    // The activity's buttons run in this process and call these (`DictationActivityActions`).
    DictationActivityActions.setPaused = setPaused
    DictationActivityActions.turnOffMicrophone = turnOffMicrophone
    endLeftovers()
    follow()
  }

  /// A fresh process holds no microphone, so any activity still up is from a process that ended
  /// without ending it.
  private func endLeftovers() {
    for leftover in Activity<DictationActivityAttributes>.activities {
      endedHere.insert(leftover.id)
      chain("end leftover") { await leftover.end(nil, dismissalPolicy: .immediate) }
    }
  }

  /// Reflects the status now and again on every change to it, for the life of the app.
  private func follow() {
    let status = withObservationTracking {
      self.status()
    } onChange: { [weak self] in
      Task { @MainActor in self?.follow() }
    }
    reflect(status)
  }

  private func reflect(_ status: DictationStatus) {
    switch Self.step(showing: showing, status: status, declined: declined) {
    case .none: break
    case .request(let status): request(status)
    case .update(let status): update(status)
    case .end: end()
    }
    if status.microphone == .off { declined = false }
  }

  private func request(_ status: DictationStatus) {
    do {
      let activity = try Activity.request(
        attributes: DictationActivityAttributes(), content: content(status), pushType: nil)
      self.activity = activity
      showing = status
      Self.trail.returned(Self.trail.asked("request"))
      startRefresh()
      watchRemoval(of: activity)
    } catch {
      declined = true
      log.error("request failed: \(error.localizedDescription, privacy: .public)")
    }
  }

  private func update(_ status: DictationStatus) {
    guard let activity else { return }
    showing = status
    let content = content(status)
    chain("update") { await activity.update(content) }
  }

  private func end() {
    guard let activity else { return }
    endedHere.insert(activity.id)
    forget()
    chain("end") { await activity.end(nil, dismissalPolicy: .immediate) }
  }

  private func forget() {
    activity = nil
    showing = nil
    refresh?.invalidate()
    refresh = nil
  }

  /// The person swiped the activity away, or the system ended it: either way the microphone is now
  /// held with nothing showing it, which `dismissalTurnsOffMicrophone` decides about.
  private func watchRemoval(of activity: Activity<DictationActivityAttributes>) {
    let id = activity.id
    let updates = activity.activityStateUpdates
    Task { [weak self] in
      for await state in updates where state == .dismissed || state == .ended {
        await self?.removed(id)
        return
      }
    }
  }

  private func removed(_ id: String) async {
    guard endedHere.remove(id) == nil, activity?.id == id else { return }
    forget()
    declined = true
    log.notice(
      "removed outside the app; turns off the microphone: \(Self.dismissalTurnsOffMicrophone)")
    if Self.dismissalTurnsOffMicrophone { await turnOffMicrophone() }
  }

  private func content(_ status: DictationStatus) -> ActivityContent<DictationStatus> {
    ActivityContent(state: status, staleDate: Date().addingTimeInterval(Self.staleAfter))
  }

  /// Re-sends the content with a later stale date while the microphone is held.
  private func startRefresh() {
    refresh?.invalidate()
    let timer = Timer(timeInterval: Self.refreshInterval, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self, let showing = self.showing, let activity = self.activity else { return }
        let content = self.content(showing)
        self.chain("refresh") { await activity.update(content) }
      }
    }
    RunLoop.main.add(timer, forMode: .common)
    refresh = timer
  }

  /// Runs ActivityKit's calls one after another, and records each in `trail`: when it was asked for,
  /// and when it returned.
  private func chain(_ kind: String, _ call: @escaping @MainActor () async -> Void) {
    let previous = lastCall
    let index = Self.trail.asked(kind)
    lastCall = Task {
      await previous?.value
      await call()
      Self.trail.returned(index)
    }
  }

  /// The last calls to ActivityKit, for Copy Diagnostics. On a phone the activity went
  /// stale while the app still held the microphone, which the 150 s rule reads as an app that has
  /// quit. This says which of the two ways that happens it was: refreshes asked for and returned
  /// means iOS did not draw them; one asked for and never returned holds every call after it.
  static var trail = Trail()

  struct Trail {
    private struct Call {
      let kind: String
      let asked: Date
      var returned: Date?
    }

    private var calls: [Call] = []
    private var dropped = 0
    private static let kept = 12

    mutating func asked(_ kind: String, at now: Date = Date()) -> Int {
      if calls.count == Self.kept {
        calls.removeFirst()
        dropped += 1
      }
      calls.append(Call(kind: kind, asked: now))
      return dropped + calls.count - 1
    }

    mutating func returned(_ index: Int, at now: Date = Date()) {
      let position = index - dropped
      guard calls.indices.contains(position) else { return }
      calls[position].returned = now
    }

    /// One line per call, oldest first: "refresh <time> returned <time>" or "… not returned".
    var lines: [String] {
      calls.map { call in
        let asked = call.asked.formatted(date: .omitted, time: .standard)
        let returned = call.returned.map {
          "returned \($0.formatted(date: .omitted, time: .standard))"
        } ?? "not returned"
        return "\(call.kind) \(asked) \(returned)"
      }
    }
  }
}
