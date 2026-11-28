// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md A.101 — the Live Activity.

import Foundation
import Testing

@testable import KeyBored

// The test bundle compiles `Shared/` itself, so it holds its own `DictationStatus` beside the app's.
// The Live Activity's types are the app's, so every status here is the app's, written out in full.
typealias AppDictationStatus = KeyBored.DictationStatus

@Suite("The Live Activity follows the microphone")
struct LiveActivityStepTests {
  private let off = AppDictationStatus(microphone: .off)
  private let on = AppDictationStatus(microphone: .on)
  private let paused = AppDictationStatus(microphone: .on, dictation: .paused(model: "Whisper Base"))

  @Test func anOpenMicrophoneWithNoActivityRequestsOne() {
    #expect(DictationLiveActivity.step(showing: nil, status: on, declined: false) == .request(on))
  }

  @Test func aPausedDictationKeepsTheMicrophoneHeldAndShown() {
    #expect(
      DictationLiveActivity.step(showing: nil, status: paused, declined: false) == .request(paused))
    #expect(
      DictationLiveActivity.step(showing: on, status: paused, declined: false) == .update(paused))
  }

  @Test func theMicrophoneClosingEndsTheActivity() {
    #expect(DictationLiveActivity.step(showing: on, status: off, declined: false) == .end)
    #expect(DictationLiveActivity.step(showing: on, status: off, declined: true) == .end)
  }

  @Test func aClosedMicrophoneWithNoActivityDoesNothing() {
    #expect(DictationLiveActivity.step(showing: nil, status: off, declined: false) == .none)
  }

  @Test func anUnchangedStatusSendsNoUpdate() {
    #expect(DictationLiveActivity.step(showing: on, status: on, declined: false) == .none)
  }

  @Test func aSessionThatWentWithoutOneIsNotAskedAgain() {
    #expect(DictationLiveActivity.step(showing: nil, status: on, declined: true) == .none)
  }

  @Test func aStartingDictationUpdatesTheActivity() {
    let starting = AppDictationStatus(microphone: .on, dictation: .starting)
    #expect(
      DictationLiveActivity.step(showing: on, status: starting, declined: false)
        == .update(starting))
  }

  /// The decision is one switch; this pins which way it is set so a change
  /// to it is a change to a test as well.
  @Test func removingTheActivityTurnsOffTheMicrophone() {
    #expect(DictationLiveActivity.dismissalTurnsOffMicrophone)
  }

  /// The content goes stale only if the app missed more than one refresh.
  @Test func theContentOutlivesMoreThanOneRefresh() {
    #expect(DictationLiveActivity.staleAfter > 2 * DictationLiveActivity.refreshInterval)
  }
}

@Suite("What Copy Diagnostics says about the Live Activity")
struct LiveActivityTrailTests {
  /// A call that never returns is what would hold every later one, so it must read as such.
  @Test func aCallThatNeverReturnedSaysSo() {
    var trail = DictationLiveActivity.Trail()
    let start = Date(timeIntervalSinceReferenceDate: 0)
    let first = trail.asked("update", at: start)
    trail.returned(first, at: start.addingTimeInterval(1))
    _ = trail.asked("refresh", at: start.addingTimeInterval(60))
    #expect(trail.lines.count == 2)
    #expect(trail.lines[0].hasPrefix("update ") && trail.lines[0].contains(" returned "))
    #expect(trail.lines[1].hasPrefix("refresh ") && trail.lines[1].hasSuffix(" not returned"))
  }

  /// It keeps the last twelve, and a call that returns after older ones have gone still lands on its
  /// own line.
  @Test func keepsTheLastTwelveAndStillMatchesReturns() {
    var trail = DictationLiveActivity.Trail()
    let indices = (0..<15).map { trail.asked("refresh \($0)") }
    trail.returned(indices[14])
    trail.returned(indices[0])
    #expect(trail.lines.count == 12)
    #expect(trail.lines.first?.hasPrefix("refresh 3 ") == true)
    #expect(trail.lines.last?.contains(" returned ") == true)
    #expect(trail.lines.dropLast().allSatisfy { $0.hasSuffix(" not returned") })
  }
}

@Suite("What the Live Activity shows")
struct LiveActivityReadingTests {
  @Test func aMicrophoneOnWithNoDictationOffersOnlyTurnOff() {
    let reading = DictationActivityReading(AppDictationStatus(microphone: .on), isStale: false)
    #expect(reading.title == "Microphone on")
    #expect(reading.line == nil)
    #expect(reading.symbol == "mic.fill")
    #expect(reading.pause == nil, "Pause was offered with no dictation to pause")
    #expect(reading.offersTurnOff)
    #expect(!reading.isRecording)
  }

  @Test func aDictationOffersPauseAndAPausedOneResume() {
    let live = DictationActivityReading(
      AppDictationStatus(microphone: .on, dictation: .live(model: nil)), isStale: false)
    #expect(live.pause?.title == "Pause")
    #expect(live.pause?.pauses == true)
    let paused = DictationActivityReading(
      AppDictationStatus(microphone: .on, dictation: .paused(model: nil)), isStale: false)
    #expect(paused.title == "Microphone on")
    #expect(paused.line == "Paused")
    #expect(paused.pause?.title == "Resume")
    #expect(paused.pause?.pauses == false)
    #expect(paused.offersTurnOff)
    #expect(!paused.isRecording)
  }

  @Test func aLiveDictationIsDrawnAsRecordingAndNamesTheModelOnly() {
    let reading = DictationActivityReading(
      AppDictationStatus(microphone: .on, dictation: .live(model: "Whisper Base")), isStale: false)
    #expect(reading.isRecording)
    #expect(reading.line == "Typing what you say \u{00B7} Whisper Base")
  }

  @Test func staleContentClaimsNoStateAndOffersNoButton() {
    let reading = DictationActivityReading(
      AppDictationStatus(microphone: .on, dictation: .live(model: "Whisper Base")), isStale: true)
    #expect(reading.title == "Microphone status unknown")
    #expect(reading.line?.hasPrefix("Open ") == true)
    #expect(reading.pause == nil)
    #expect(!reading.offersTurnOff)
    #expect(!reading.isRecording)
  }

  @Test func aClosedMicrophoneOffersNothing() {
    let reading = DictationActivityReading(AppDictationStatus(microphone: .off), isStale: false)
    #expect(reading.pause == nil)
    #expect(!reading.offersTurnOff)
  }
}

@Suite("The activity's content is the status itself")
struct LiveActivityContentTests {
  @Test(arguments: [
    AppDictationStatus(microphone: .off),
    AppDictationStatus(microphone: .on, dictation: .starting),
    AppDictationStatus(microphone: .on, dictation: .live(model: "Parakeet")),
    AppDictationStatus(microphone: .on, dictation: .paused(model: nil)),
    AppDictationStatus(microphone: .on, dictation: .stopping),
    AppDictationStatus(microphone: .on, dictation: .failed("The model did not load."), hasFullAccess: false),
  ])
  func roundTripsThroughCoding(_ status: AppDictationStatus) throws {
    let data = try JSONEncoder().encode(status)
    #expect(try JSONDecoder().decode(AppDictationStatus.self, from: data) == status)
  }

  /// ActivityKit refuses content over 4 KB.
  @Test func fitsWellInsideActivityKitsLimit() throws {
    let longest = AppDictationStatus(
      microphone: .on,
      dictation: .failed(String(repeating: "x", count: 200)),
      hasFullAccess: false,
    )
    #expect(try JSONEncoder().encode(longest).count < 1024)
  }
}
