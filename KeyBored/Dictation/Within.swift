// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md Appendix A.104 — the wait that a load could not be made to end, and the measurements.
//   Swift, `withThrowingTaskGroup`: a group waits for every child before it returns, cancelled or
//   not, which is why none is used here.

import Foundation

/// Thrown when the work has not finished in time. Its own type so a caller can tell a timeout from
/// the work's own error, which `DictationRecorder.failureReason` does.
struct DictationTimeout: Error {
  let seconds: Double
}

extension Task where Failure == any Error {
  /// This task's value, or an error as soon as `seconds` pass or the caller is cancelled.
  ///
  /// **The wait ends whether or not the task does.** A model load is a synchronous CoreML call that
  /// takes no notice of cancellation, so anything that ends by waiting for it can wait for ever. The
  /// task itself is left alone: it may be shared, and other callers may still be waiting on it.
  func value(within seconds: Double) async throws -> Success {
    let first = FirstAnswer<Success>()
    let work = self
    Task<Void, Never> { first.give(await work.result) }
    let timer = Task<Void, Never> {
      try? await Task<Never, Never>.sleep(for: .seconds(seconds))
      first.give(.failure(DictationTimeout(seconds: seconds)))
    }
    defer { timer.cancel() }
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { first.deliver(to: $0) }
    } onCancel: {
      first.give(.failure(Swift.CancellationError()))
    }
  }
}

/// Runs `work`, or throws `DictationTimeout` if it has not finished within `seconds`, or
/// `CancellationError` if the caller is cancelled first. The work is asked to cancel when the wait
/// ends without it, and may carry on regardless; nothing waits for it.
func withTimeout<T: Sendable>(
  seconds: Double, _ work: @escaping @Sendable () async throws -> T,
) async throws -> T {
  let task = Task { try await work() }
  defer { task.cancel() }
  return try await task.value(within: seconds)
}

/// The first of several answers, handed to the one continuation waiting for it. The answer and the
/// continuation may arrive in either order and from any thread, hence the lock.
private final class FirstAnswer<Value: Sendable>: @unchecked Sendable {
  private let lock = NSLock()
  private var answer: Result<Value, any Error>?
  private var waiting: CheckedContinuation<Value, any Error>?

  func give(_ result: Result<Value, any Error>) {
    let continuation = lock.withLock { () -> CheckedContinuation<Value, any Error>? in
      guard answer == nil else { return nil }
      answer = result
      defer { waiting = nil }
      return waiting
    }
    continuation?.resume(with: result)
  }

  func deliver(to continuation: CheckedContinuation<Value, any Error>) {
    let ready = lock.withLock { () -> Result<Value, any Error>? in
      if answer == nil { waiting = continuation }
      return answer
    }
    if let ready { continuation.resume(with: ready) }
  }
}
