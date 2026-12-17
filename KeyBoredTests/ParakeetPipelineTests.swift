// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// The Parakeet transcription pipeline exercised with real audio on the tier-1 platform, the
// iOS simulator — the same file-fed gate as WhisperPipelineTests, for the vendored FluidAudio
// engine (Vendor/FluidAudio). It runs the real Parakeet model and asserts on the text that
// would reach the field, so a regression in the FluidAudio path fails here before a device.
//
// It downloads the Parakeet model and loads CoreML — larger and slower than Whisper's — so like
// WhisperPipelineTests it is kept out of the fast inner loop with `-skip-testing`, not a code
// gate, and selected explicitly for a release:
//   fast loop: xcodebuild ... test -skip-testing:'KeyBoredTests/ParakeetPipelineTests'
//   release:   xcodebuild ... test -only-testing:'KeyBoredTests/ParakeetPipelineTests'
// The audio helpers are WhisperPipelineTests' — synthesis, resample and buffer are engine
// agnostic, so they are reused rather than duplicated.

import AVFoundation
import Foundation
import Testing

@testable import KeyBored

@Suite
struct ParakeetPipelineTests {

  /// The gating question first: does the vendored FluidAudio load its Parakeet CoreML models on
  /// this platform at all? If it throws, the error text is the evidence for whether the pipeline
  /// can be tested here — the same question WhisperPipelineTests answers for WhisperKit.
  @Test func parakeetLoadsOnThisPlatform() async throws {
    let engine = ParakeetEngine()
    let model = try #require(engine.models.first)
    if await engine.availability(of: model) != .ready {
      try await engine.prepare(model) { _ in }
    }
    let parts = CallTrail(keeping: 10)
    let load = parts.asked("load")
    try await engine.load(model) { parts.began($0, of: load) }
    parts.returned(load)
    #expect(await engine.isLoaded(model))
    // Each file is named as CoreML begins it, in the order FluidAudio loads them (A.113).
    let named = parts.lines.dropFirst().map { $0.split(separator: " ").first.map(String.init) ?? "" }
    #expect(
      named == [
        "Preprocessor.mlmodelc", "Encoder.mlmodelc", "Decoder.mlmodelc", "JointDecisionv3.mlmodelc",
        "decoder",
      ])
    print("PARAKEET LOAD PARTS", parts.lines)
    print("PARAKEET LOADED OK on \(ProcessInfo.processInfo.operatingSystemVersionString)")
  }

  /// The real thing: synthesized speech through the whole Parakeet pipeline, asserting the field
  /// text is clean and carries the spoken words.
  @Test func theFieldGetsCleanSpeech() async throws {
    let sentence = "The quick brown fox jumps over the lazy dog."
    let samples = try await WhisperPipelineTests.synthesize(sentence)
    #expect(samples.count > 16000, "synthesis produced too little audio: \(samples.count) samples")

    let engine = ParakeetEngine()
    let model = try #require(engine.models.first)
    if await engine.availability(of: model) != .ready {
      try await engine.prepare(model) { _ in }
    }
    try await engine.load(model) { _ in }
    let session = try await engine.makeSession(model: model, input: .microphone)

    var i = 0
    let chunk = 8000
    while i < samples.count {
      let end = min(i + chunk, samples.count)
      if let buf = WhisperPipelineTests.buffer(Array(samples[i..<end])) { session.append(buf) }
      i = end
      try await Task.sleep(for: .milliseconds(120))
    }
    let text = try await session.finish()

    print("PARAKEET FIELD TEXT: >>>\(text)<<<")
    #expect(!text.contains("<|"), "special/timestamp tokens leaked into the field: \(text)")
    #expect(
      !text.uppercased().contains("[BLANK_AUDIO]"), "[BLANK_AUDIO] leaked into the field: \(text)")
    let low = text.lowercased()
    #expect(
      low.contains("fox") || low.contains("dog") || low.contains("quick"),
      "sample words absent — transcription may have failed: \(text)")
  }
}

// MARK: - A recording on disk (SPEC.md A.110)

extension ParakeetPipelineTests {
  /// The same file path as WhisperPipelineTests' `aRecordingOnDiskIsTranscribed`, on Parakeet: an
  /// m4a through `FileTranscriber` and the recorder's selected model.
  @MainActor
  @Test func aRecordingOnDiskIsTranscribed() async throws {
    let url = try await WhisperPipelineTests.writeSpeech("The quick brown fox jumps over the lazy dog.")
    let engine = ParakeetEngine()
    let recorder = DictationRecorder(engines: [engine], requestMicrophone: { true })
    let model = try #require(recorder.selectedModel)
    if await engine.availability(of: model) != .ready {
      try await engine.prepare(model) { _ in }
    }
    let files = FileTranscriber(recorder: recorder)
    files.transcribe(url)
    await files.jobForTesting?.value
    let text = try #require(files.transcript, "no transcript: \(String(describing: files.emptyLine))")
    print("PARAKEET FILE TEXT: >>>\(text)<<<")
    let low = text.lowercased()
    #expect(low.contains("fox") || low.contains("dog") || low.contains("quick"), "\(text)")
  }
}
