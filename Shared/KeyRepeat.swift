// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md section 10 — the delete repeat's delay and interval as tunables.

import Foundation

/// What turns a held key into more than one press: a wait, then a steady repeat until the finger
/// lifts. Stock waits about four tenths of a second and then repeats about ten times a second, and
/// accelerates into whole words after a while; this does the first two and not the third, which
/// SPEC.md section 10 records as the difference.
///
/// Both keyboards' delete keys hold one of these, so a held delete behaves the same on the typing
/// keyboard and the voice keyboard. The first press is the caller's, made as the finger lands; this
/// owns only what comes after it.
@MainActor
public final class KeyRepeat {
  /// How long the key has to be held before it starts repeating, and how fast it then repeats.
  /// Properties rather than constants so a test can shorten them: a test that waits out the real
  /// ones measures the machine it runs on as much as the code.
  public var delay: TimeInterval = 0.4
  public var interval: TimeInterval = 0.1

  private var timer: Timer?

  public init() {}

  /// Starts repeating `press` after `delay`, replacing any repeat already running.
  public func start(_ press: @escaping @MainActor () -> Void) {
    stop()
    timer = Self.schedule(after: delay, repeats: false) { [weak self] in
      guard let self else { return }
      press()
      self.timer = Self.schedule(after: self.interval, repeats: true, press)
    }
  }

  public func stop() {
    timer?.invalidate()
    timer = nil
  }

  /// Schedules on the common run-loop modes rather than the default one.
  ///
  /// `Timer.scheduledTimer` puts a timer in `.default` only, so a run loop that has switched to
  /// tracking stops delivering it. A held key is exactly when that can happen, and a delete that
  /// stops repeating the moment something starts tracking is the kind of bug that only shows up on
  /// a device. A `Task` with `Task.sleep` was tried instead and never ran a single tick under the
  /// test host, while the timer does.
  private static func schedule(
    after interval: TimeInterval, repeats: Bool, _ body: @escaping @MainActor () -> Void,
  ) -> Timer {
    let timer = Timer(timeInterval: interval, repeats: repeats) { _ in
      MainActor.assumeIsolated(body)
    }
    RunLoop.main.add(timer, forMode: .common)
    return timer
  }
}
