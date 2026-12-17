// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.

import Foundation
import Testing

@testable import KeyBored

/// What Copy Diagnostics carries of the Live Activity trail: the last five minutes, and no more than
/// 2,000 characters, newest first to be kept.
struct CallTrailReportTests {
  private let now = Date(timeIntervalSinceReferenceDate: 800_000_000)

  private func trail(_ entries: [(kind: String, secondsAgo: Double)]) -> CallTrail {
    let trail = CallTrail(keeping: 100)
    for entry in entries {
      let at = now.addingTimeInterval(-entry.secondsAgo)
      trail.returned(trail.asked(entry.kind, at: at), at: at)
    }
    return trail
  }

  @Test func entriesOlderThanTheWindowAreLeftOut() {
    let trail = trail([("old", 400), ("inside", 299), ("new", 1)])
    let lines = trail.lines(within: 300, maxCharacters: 2_000, now: now)
    #expect(lines.count == 2)
    #expect(lines[0].hasPrefix("inside"))
    #expect(lines[1].hasPrefix("new"))
  }

  @Test func theCharacterCapKeepsTheNewestAndDropsTheOldest() {
    var entries: [(kind: String, secondsAgo: Double)] = []
    for number in 0..<50 {
      entries.append((kind: "call\(number)", secondsAgo: Double(50 - number)))
    }
    let trail = trail(entries)
    let lines = trail.lines(within: 300, maxCharacters: 300, now: now)
    #expect(lines.joined(separator: "\n").count + 1 <= 300)
    #expect(lines.last?.hasPrefix("call49") == true)
    #expect(lines.first?.hasPrefix("call0") == false)
  }

  @Test func aStaleStateAndTheRefreshesBeforeItFitTheDefaultCap() {
    // A phone's worst case in the window: a refresh a minute for five minutes, the stale state, and
    // an update and its state around each of ten status changes.
    var entries: [(kind: String, secondsAgo: Double)] = []
    for minute in 0..<5 {
      entries.append((kind: "refresh", secondsAgo: Double(minute) * 60 + 10))
    }
    for change in 0..<10 {
      let secondsAgo = Double(change) * 25 + 5
      entries.append((kind: "update", secondsAgo: secondsAgo))
      entries.append((kind: "state active", secondsAgo: secondsAgo))
    }
    entries.append(("state stale", 3))
    let lines = trail(entries).lines(
      within: DictationLiveActivity.reportWindow,
      maxCharacters: DictationLiveActivity.reportCharacters, now: now)
    #expect(lines.contains { $0.hasPrefix("state stale") })
    #expect(lines.count == entries.count)
  }

  @Test func aCallStillRunningIsKeptWhateverItsAge() {
    let trail = CallTrail(keeping: 10)
    trail.asked("update", at: now.addingTimeInterval(-3_600))
    let lines = trail.lines(within: 300, maxCharacters: 2_000, now: now)
    #expect(lines.count == 1)
    #expect(lines[0].contains("not returned"))
  }
}
