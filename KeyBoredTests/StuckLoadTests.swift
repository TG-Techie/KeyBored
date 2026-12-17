// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md Appendix A.104 — a load that cannot be ended, and everything that used to wait for it.
//   SPEC.md Appendix A.113 — the trail that says where a load stopped.

import AVFoundation
import FluidAudio
import Foundation
import Testing

@testable import KeyBored

/// Never comes back, and does not hear a cancellation.
func neverReturns() async {
  await withUnsafeContinuation { (_: UnsafeContinuation<Void, Never>) in }
}

/// An engine whose loads wait until the test lets them land, deaf to cancellation, and which counts
/// what it was asked for.
private final class HeldEngine: DictationEngine, @unchecked Sendable {
  let id = "held"
  let displayName = "Held"
  let models = [DictationModel(id: "held-model", displayName: "Held", detail: "test")]
  private let lock = NSLock()
  private var held: [UnsafeContinuation<Void, Never>] = []
  private var counts = (loads: 0, unloads: 0)

  var loads: Int { lock.withLock { counts.loads } }
  var unloads: Int { lock.withLock { counts.unloads } }

  func availability(of model: DictationModel) async -> DictationModelAvailability { .ready }
  func prepare(_ model: DictationModel, progress: @escaping @Sendable (Double) -> Void) async throws {}
  func load(_ model: DictationModel, part: @escaping @Sendable (String) -> Void) async throws {
    part("Preprocessor.mlmodelc")
    part("Encoder.mlmodelc")
    await withUnsafeContinuation { continuation in
      lock.withLock {
        counts.loads += 1
        held.append(continuation)
      }
    }
  }
  func land() {
    let landing = lock.withLock { () -> [UnsafeContinuation<Void, Never>] in
      defer { held = [] }
      return held
    }
    for continuation in landing { continuation.resume() }
  }
  func isLoaded(_ model: DictationModel) async -> Bool { false }
  func unload() async { lock.withLock { counts.unloads += 1 } }
  func preferredFormat(for model: DictationModel) async -> AVAudioFormat? { nil }
  func makeSession(model: DictationModel, input: DictationInput) async throws
    -> any DictationSession
  {
    throw DictationEngineError.failed("no session in this test")
  }
}

@MainActor
private func recorder(_ engine: HeldEngine, limit: Double = 60) -> DictationRecorder {
  DictationRecorder(engines: [engine], modelLoadTimeout: limit, requestMicrophone: { true })
}

/// Waits for `condition`, and fails rather than hanging when it never comes.
@MainActor
private func eventually(_ what: Comment, _ condition: () -> Bool) async {
  for _ in 0..<200 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
  #expect(condition(), what)
}

@Suite(.serialized)
@MainActor
struct StuckLoadTests {

  /// The wait is over at the limit, with the work still going.
  @Test func aWaitEndsAtItsLimitWhateverTheWorkDoes() async {
    let began = ContinuousClock.now
    await #expect(throws: DictationTimeout.self) {
      try await withTimeout(seconds: 0.1) { await neverReturns() }
    }
    #expect(ContinuousClock.now - began < .seconds(2))
  }

  /// And at the caller's cancellation, long before the limit.
  @Test func aWaitEndsWhenItsCallerIsCancelled() async {
    let began = ContinuousClock.now
    let waiting = Task { try await withTimeout(seconds: 60) { await neverReturns() } }
    waiting.cancel()
    await #expect(throws: CancellationError.self) { try await waiting.value }
    #expect(ContinuousClock.now - began < .seconds(2))
  }

  /// A start whose model never loads fails by name, and leaves the next one free to run.
  @Test func aStartWhoseModelNeverLoadsFailsAtTheLimit() async {
    let engine = HeldEngine()
    let recorder = recorder(engine, limit: 0.1)
    await recorder.start(session: UUID())
    #expect(recorder.status == .failed("The model did not load in time."))
    #expect(!recorder.isLoadingModel, "nothing waits for it, so nothing spins")
    #expect(recorder.modelLoadFailureLine != nil)
    await recorder.start(session: UUID())
    #expect(recorder.status == .failed("The model did not load in time."))
    #expect(engine.loads == 1, "the second start joined the load already running")
  }

  /// Stop ends a start that is still loading, at once.
  @Test func stopEndsAStartThatIsStillLoading() async {
    let engine = HeldEngine()
    let recorder = recorder(engine)
    let start = Task { await recorder.start(session: UUID()) }
    await eventually("the load began") { recorder.isLoadingModel }
    #expect(recorder.status == .preparing)
    await recorder.stop()
    #expect(recorder.status == .idle)
    #expect(!recorder.isLoadingModel)
    await start.value
  }

  /// A second hold takes over from a stuck first one, and Stop then ends that too.
  @Test func aSecondHoldDoesNotQueueBehindAStuckOne() async {
    let engine = HeldEngine()
    let recorder = recorder(engine)
    let first = UUID()
    let second = UUID()
    let firstStart = Task { await recorder.start(session: first) }
    await eventually("the load began") { recorder.isLoadingModel }
    let secondStart = Task { await recorder.start(session: second) }
    await firstStart.value
    await eventually("the second is the one starting") {
      recorder.session == second && recorder.isLoadingModel
    }
    #expect(recorder.status == .preparing)
    await recorder.stop()
    #expect(recorder.status == .idle)
    await secondStart.value
    #expect(engine.loads == 1)
  }

  /// Launch, foreground, and a hold land on one load.
  @Test func everythingThatWantsTheModelSharesOneLoad() async {
    let engine = HeldEngine()
    let recorder = recorder(engine)
    let launch = Task { await recorder.warmSelectedEngine() }
    let foreground = Task { await recorder.warmSelectedEngine() }
    let hold = Task { await recorder.start(session: UUID()) }
    await eventually("the load began") { engine.loads > 0 }
    try? await Task.sleep(for: .milliseconds(100))
    #expect(engine.loads == 1)
    // The hold is stopped before the load lands, so that no test opens a microphone.
    await recorder.stop()
    await hold.value
    engine.land()
    await launch.value
    await foreground.value
    #expect(recorder.isModelResident)
    #expect(engine.loads == 1)
  }

  /// A load that comes in after its limit still counts.
  @Test func aLoadThatLandsLateIsLoaded() async {
    let engine = HeldEngine()
    let recorder = recorder(engine, limit: 0.1)
    await recorder.warmSelectedEngine()
    #expect(recorder.modelLoadFailure != nil)
    engine.land()
    await eventually("the late load counts") { recorder.isModelResident }
    #expect(recorder.modelLoadFailure == nil)
  }

  /// A model released while it was loading is let go of when it lands.
  @Test func aModelReleasedWhileLoadingIsNotKept() async {
    let engine = HeldEngine()
    let recorder = recorder(engine, limit: 0.1)
    await recorder.warmSelectedEngine()
    await recorder.disarm()
    let before = engine.unloads
    engine.land()
    await eventually("it was let go of") { engine.unloads == before + 1 }
    #expect(!recorder.isModelResident)
  }

  /// Copy Diagnostics names the part a load is stuck in and the wait that gave up on it, and the
  /// load's own line reads as not returned until it lands (A.113).
  @Test func aStuckLoadSaysWhereItStoppedInTheDiagnostics() async {
    let engine = HeldEngine()
    let recorder = recorder(engine, limit: 0.1)
    await recorder.warmSelectedEngine()
    let stuck = recorder.loadTrail.lines
    #expect(stuck.count == 4)
    #expect(stuck[0].hasPrefix("load held-model, app ") && stuck[0].hasSuffix(" not returned"))
    #expect(stuck[1].hasPrefix("  Preprocessor.mlmodelc ") && stuck[1].contains(" returned "))
    #expect(stuck[2].hasPrefix("  Encoder.mlmodelc ") && stuck[2].hasSuffix(" not returned"))
    #expect(stuck[3].hasPrefix("gave up waiting for held-model after 0 s"))
    #expect(recorder.diagnosticReport.contains("model loads:\n  load held-model"))
    engine.land()
    await eventually("the late load counts") { recorder.isModelResident }
    let landed = recorder.loadTrail.lines
    #expect(landed[0].hasSuffix(" (loaded)"))
    #expect(landed[2].hasPrefix("  Encoder.mlmodelc ") && landed[2].contains(" returned "))
  }

  /// Parakeet's library stays offline unless the person is downloading the model.
  @Test func loadingParakeetNeverGoesOnline() {
    _ = ParakeetEngine()
    #expect(ModelHub.offlineMode)
  }
}
