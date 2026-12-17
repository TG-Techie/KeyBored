// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md Appendix A.104 — the model load that never returns, and A.113, the trail that names it.
//   the Live Activity calls, the first trail.

import Foundation

/// The last few calls of one kind, each with when it was asked for and when it returned, for Copy
/// Diagnostics. **A call that never returned is the reading this exists for**: it is what holds
/// everything queued behind it, and it reads as "not returned" rather than vanishing from the report.
///
/// Calls are recorded from any thread, because a model load reports its parts from whatever thread
/// CoreML is loading on, and a call's time is the time it was recorded rather than when the main
/// actor got round to it. Hence a class behind a lock.
final class CallTrail: @unchecked Sendable {
  private struct Call {
    let kind: String
    let asked: Date
    /// False for an event, which is something that happened rather than a call that returns.
    let returns: Bool
    var returned: Date?
    var note: String?
  }

  private let lock = NSLock()
  private var calls: [Call] = []
  private var dropped = 0
  /// Each call's part that is running now, by the call's index: a part ends when the next begins.
  private var openParts: [Int: Int] = [:]
  private let kept: Int

  init(keeping kept: Int) {
    self.kept = kept
  }

  /// Records a call asked for now, and returns its index for `returned`.
  @discardableResult
  func asked(_ kind: String, at now: Date = Date()) -> Int {
    lock.withLock { append(Call(kind: kind, asked: now, returns: true)) }
  }

  /// Records that the call at `index` returned, and how, if that is worth saying. A part of it still
  /// running ends with it.
  func returned(_ index: Int, note: String? = nil, at now: Date = Date()) {
    lock.withLock {
      if let part = openParts.removeValue(forKey: index) { close(part, at: now) }
      close(index, note: note, at: now)
    }
  }

  /// Records that the call at `index` has begun its part `kind`, which ends the part before it. The
  /// parts of a call run one after another, so where one stopped is where the call is stuck.
  func began(_ kind: String, of index: Int, at now: Date = Date()) {
    lock.withLock {
      if let part = openParts[index] { close(part, at: now) }
      openParts[index] = append(Call(kind: "  " + kind, asked: now, returns: true))
    }
  }

  /// Records something that happened, which has no return.
  func noted(_ kind: String, at now: Date = Date()) {
    lock.withLock { _ = append(Call(kind: kind, asked: now, returns: false)) }
  }

  /// One line per entry, oldest first: "load 10:24:01 returned 10:24:05 (loaded)", "… not returned",
  /// or for an event, its name and time.
  var lines: [String] {
    lock.withLock { calls.map(Self.line) }
  }

  /// The newest entries only: those asked for within `window` of `now`, and no more than
  /// `maxCharacters` of text counting each line's newline, oldest first. **Newest wins at the cap**,
  /// because the report is read for what just happened, and a call still running is kept whatever its
  /// age, since "not returned" is the reading this trail exists for.
  func lines(within window: TimeInterval, maxCharacters: Int, now: Date = Date()) -> [String] {
    lock.withLock {
      var kept: [String] = []
      var used = 0
      for call in calls.reversed() {
        let recent = call.asked >= now.addingTimeInterval(-window)
        let running = call.returns && call.returned == nil
        guard recent || running else { continue }
        let line = Self.line(call)
        guard used + line.count + 1 <= maxCharacters else { break }
        used += line.count + 1
        kept.append(line)
      }
      return kept.reversed()
    }
  }

  private static func line(_ call: Call) -> String {
    let asked = call.asked.formatted(date: .omitted, time: .standard)
    guard call.returns else { return "\(call.kind) \(asked)" }
    let returned = call.returned.map {
      "returned \($0.formatted(date: .omitted, time: .standard))"
    } ?? "not returned"
    return "\(call.kind) \(asked) \(returned)" + (call.note.map { " (\($0))" } ?? "")
  }

  // MARK: - Under the lock

  private func append(_ call: Call) -> Int {
    if calls.count == kept {
      calls.removeFirst()
      dropped += 1
    }
    calls.append(call)
    return dropped + calls.count - 1
  }

  private func close(_ index: Int, note: String? = nil, at now: Date) {
    let position = index - dropped
    guard calls.indices.contains(position), calls[position].returned == nil else { return }
    calls[position].returned = now
    calls[position].note = note
  }
}
