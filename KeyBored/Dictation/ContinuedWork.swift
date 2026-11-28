// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// Every string here is read by the public; AGENTS.md, "Who the app's text is written for".
//
// References:
//   SPEC.md Appendix A.110 — transcribing an audio file, and what happens when the person leaves.
//   Apple, "Performing long-running tasks on iOS and iPadOS" (read 2026-11-26): a continued
//     processing task starts in the foreground from a person's action, keeps running in the
//     background, shows its progress in a Live Activity the person can cancel from, and must
//     report progress or be ended as stuck.
//     https://developer.apple.com/documentation/backgroundtasks/performing-long-running-tasks-on-ios-and-ipados
//   BackgroundTasks.framework headers, iOS 26.5 SDK: BGTaskRequest.h (the identifier is the bundle
//     id, a context and `.*` in BGTaskSchedulerPermittedIdentifiers; each request names one
//     instance of it), BGTaskScheduler.h ("The system kills the app on the second registration of
//     the same task identifier"; continued processing registrations are exempt from registering
//     before launch finishes).
//   Apple, "Extending your app's background execution time": `beginBackgroundTask`, the fallback.
//     https://developer.apple.com/documentation/uikit/extending-your-app-s-background-execution-time

import BackgroundTasks
import UIKit
import os

/// Keeps work the person started running when they leave the app, for as long as iOS allows, and
/// shows how far it has got while they are away.
///
/// **On iOS 26 it is a continued processing task**: iOS keeps the app running, draws the work's
/// title and progress in a Live Activity, and offers a way to stop it there, which arrives as
/// `onExpire`. **Before iOS 26, or when iOS will not start one now**, it asks for the usual few
/// moments of background time and, when they run out, gives them back so the app is suspended
/// rather than ended: the work picks up where it stopped when the person comes back. It draws the
/// same title, line and progress in a Live Activity of its own (`ContinuedWorkActivity`), which reads
/// as paused while the app is suspended and whose Stop arrives as `onExpire` too. Exactly one of the
/// two activities shows: iOS's when it runs the task, the app's when it will not.
///
/// It does not ask for the GPU in the background. That needs an entitlement on the app's account,
/// so Core ML runs without it while the app is away.
@MainActor
final class ContinuedWork {
  /// The context in this app's `BGTaskSchedulerPermittedIdentifiers` entry, `<bundle id>.transcribe.*`.
  nonisolated static let context = "transcribe"

  private let title: String
  private let onExpire: @MainActor () -> Void
  private let log = Logger(subsystem: "com.tg-techie.app.keybored", category: "continued-work")

  /// The running task, once iOS has started it. `AnyObject` only because the type is iOS 26's.
  private var task: AnyObject?
  private var background: UIBackgroundTaskIdentifier = .invalid
  /// The app's own Live Activity, while the work runs on background time.
  private var activity: ContinuedWorkActivity?
  private var fraction = 0.0
  private var subtitle: String
  /// How it ended, if it has: a task iOS starts after this is ended at once.
  private var outcome: Bool?

  /// Starts holding the app awake for the work. Call it from the person's action, in the foreground.
  init(title: String, subtitle: String, onExpire: @escaping @MainActor () -> Void) {
    self.title = title
    self.subtitle = subtitle
    self.onExpire = onExpire
    if #available(iOS 26, *), submitContinued() { return }
    holdBackgroundTime()
    activity = ContinuedWorkActivity(title: title, subtitle: subtitle) { [weak self] in
      self?.expired()
    }
  }

  /// How far the work has got, 0–1, and a line saying so.
  func report(fraction: Double, subtitle: String) {
    self.fraction = min(max(fraction, 0), 1)
    self.subtitle = subtitle
    if #available(iOS 26, *), let task = task as? BGContinuedProcessingTask { show(on: task) }
    activity?.report(fraction: self.fraction, subtitle: subtitle)
  }

  /// The work is over, finished or not. Lets the app be suspended again.
  func end(success: Bool) {
    guard outcome == nil else { return }
    outcome = success
    if #available(iOS 26, *), let task = task as? BGContinuedProcessingTask {
      if success { report(fraction: 1, subtitle: subtitle) }
      task.setTaskCompleted(success: success)
    }
    activity?.end(success: success)
    activity = nil
    releaseBackgroundTime()
  }

  // MARK: - iOS 26: a continued processing task

  @available(iOS 26, *)
  private func submitContinued() -> Bool {
    guard let bundle = Bundle.main.bundleIdentifier else { return false }
    // One identifier per run: registering one a second time ends the app.
    let identifier = "\(bundle).\(Self.context).\(UUID().uuidString)"
    let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) {
      [weak self] task in
      MainActor.assumeIsolated {
        guard let task = task as? BGContinuedProcessingTask else { return }
        self?.began(task) ?? task.setTaskCompleted(success: false)
      }
    }
    guard registered else {
      log.error("continued task not registered; is the identifier permitted in Info.plist?")
      return false
    }
    let request = BGContinuedProcessingTaskRequest(identifier: identifier, title: title, subtitle: subtitle)
    // Start now or not at all: work queued for later would begin after this has already finished.
    request.strategy = .fail
    do {
      try BGTaskScheduler.shared.submit(request)
      log.notice("continued task submitted")
      return true
    } catch {
      log.error("continued task refused: \(error.localizedDescription, privacy: .public)")
      return false
    }
  }

  @available(iOS 26, *)
  private func began(_ task: BGContinuedProcessingTask) {
    log.notice("continued task began")
    if let outcome {
      task.setTaskCompleted(success: outcome)
      return
    }
    self.task = task
    task.progress.totalUnitCount = Self.units
    task.expirationHandler = { [weak self] in
      DispatchQueue.main.async { MainActor.assumeIsolated { self?.expired() } }
    }
    show(on: task)
  }

  @available(iOS 26, *)
  private func show(on task: BGContinuedProcessingTask) {
    task.progress.completedUnitCount = Int64(fraction * Double(Self.units))
    task.updateTitle(title, subtitle: subtitle)
  }

  /// Stopped from either Live Activity, or ended by iOS.
  private func expired() {
    guard outcome == nil else { return }
    log.notice("continued task expired")
    onExpire()
    end(success: false)
  }

  /// Fine enough that a long recording's progress visibly moves.
  private static let units: Int64 = 1_000

  // MARK: - Otherwise: background time

  private func holdBackgroundTime() {
    background = UIApplication.shared.beginBackgroundTask(withName: title) { [weak self] in
      // Out of time. Handing it back lets iOS suspend the app with the work paused in it; holding on
      // gets the app ended, and the work with it.
      MainActor.assumeIsolated { self?.releaseBackgroundTime() }
    }
  }

  private func releaseBackgroundTime() {
    guard background != .invalid else { return }
    UIApplication.shared.endBackgroundTask(background)
    background = .invalid
  }
}
