// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// The transcription pipeline exercised with real audio on the tier-1 platform, the iOS
// simulator. These tests run the real
// WhisperKit base model and assert on the text that would reach the field, so a regression like
// the special-token leak fails here before it reaches a device.
//
// They download a model and load CoreML — about twenty seconds and a network fetch on a cold
// machine — so they are kept out of the fast inner loop with `-skip-testing`, not with a code
// gate: `.enabled(if:)` reads the simulator process environment, which xcodebuild does not let
// the command line reach, so such a gate can never be turned back on from a release script. The
// default run skips them and the release run selects them, both from the command line:
//   fast loop: xcodebuild ... test -skip-testing:'KeyBoredTests/WhisperPipelineTests'
//   release:   xcodebuild ... test -only-testing:'KeyBoredTests/WhisperPipelineTests'
// AGENTS.md carries the first, RELEASING.md the second (the gate before any archive).

import AVFoundation
import Foundation
import Testing

@testable import KeyBored

@Suite
struct WhisperPipelineTests {

  /// The gating question first: does WhisperKit load its CoreML models on this platform at all?
  /// If it throws, the error text is the evidence for whether the pipeline can be tested here.
  @Test func whisperKitLoadsOnThisPlatform() async throws {
    let engine = WhisperKitEngine()
    let model = try #require(engine.models.first { $0.id == "openai_whisper-base" })
    if await engine.availability(of: model) != .ready {
      try await engine.prepare(model) { _ in }
    }
    try await engine.load(model) { _ in }
    #expect(await engine.isLoaded(model))
    print("WHISPERKIT LOADED OK on \(ProcessInfo.processInfo.operatingSystemVersionString)")
  }

  /// The real thing: synthesized speech through the whole pipeline, asserting the field text is
  /// clean. This is the test that would have caught the token leak.
  @Test func theFieldGetsCleanSpeechWithNoSpecialTokens() async throws {
    let sentence = "The quick brown fox jumps over the lazy dog."
    let samples = try await Self.synthesize(sentence)
    #expect(samples.count > 16000, "synthesis produced too little audio: \(samples.count) samples")

    let engine = WhisperKitEngine()
    let model = try #require(engine.models.first { $0.id == "openai_whisper-base" })
    if await engine.availability(of: model) != .ready {
      try await engine.prepare(model) { _ in }
    }
    try await engine.load(model) { _ in }
    let session = try await engine.makeSession(model: model, input: .microphone)

    var i = 0
    let chunk = 8000
    while i < samples.count {
      let end = min(i + chunk, samples.count)
      if let buf = Self.buffer(Array(samples[i..<end])) { session.append(buf) }
      i = end
      try await Task.sleep(for: .milliseconds(120))
    }
    let text = try await session.finish()

    print("PIPELINE FIELD TEXT: >>>\(text)<<<")
    #expect(!text.contains("<|"), "special/timestamp tokens leaked into the field: \(text)")
    #expect(
      !text.uppercased().contains("[BLANK_AUDIO]"), "[BLANK_AUDIO] leaked into the field: \(text)")
    let low = text.lowercased()
    #expect(
      low.contains("fox") || low.contains("dog") || low.contains("quick"),
      "sample words absent — transcription may have failed: \(text)")
  }

  // MARK: - In-process audio (no audio input device needed, runs on the simulator)

  /// Synthesizes speech to 16 kHz mono float32 samples with `AVSpeechSynthesizer.write`, so the
  /// test needs no microphone and no bundled file.
  static func synthesize(_ text: String) async throws -> [Float] {
    let synth = AVSpeechSynthesizer()
    let utterance = AVSpeechUtterance(string: text)
    utterance.rate = AVSpeechUtteranceDefaultSpeechRate

    var raw: [(AVAudioFormat, [Float])] = []
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
      var resumed = false
      synth.write(utterance) { buffer in
        guard let pcm = buffer as? AVAudioPCMBuffer else { return }
        if pcm.frameLength == 0 {
          if !resumed { resumed = true; continuation.resume() }
          return
        }
        if let ch = pcm.floatChannelData {
          raw.append((pcm.format, Array(UnsafeBufferPointer(start: ch[0], count: Int(pcm.frameLength)))))
        }
      }
    }
    guard let sourceFormat = raw.first?.0 else { return [] }
    let flat = raw.flatMap(\.1)
    return try resampleToWhisper(flat, from: sourceFormat)
  }

  /// Converts mono float32 at the synth's rate to the 16 kHz the engine wants.
  static func resampleToWhisper(_ samples: [Float], from source: AVAudioFormat) throws -> [Float] {
    if Int(source.sampleRate) == 16000 { return samples }
    guard
      let target = AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false),
      let mono = AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: source.sampleRate, channels: 1,
        interleaved: false),
      let converter = AVAudioConverter(from: mono, to: target),
      let input = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: AVAudioFrameCount(samples.count))
    else { return samples }
    input.frameLength = AVAudioFrameCount(samples.count)
    for (i, s) in samples.enumerated() { input.floatChannelData![0][i] = s }
    let capacity = AVAudioFrameCount(Double(samples.count) * 16000 / source.sampleRate + 8192)
    guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return samples }
    // The converter's input block is `@Sendable`, but it runs synchronously inside `convert` and
    // hands back the one buffer once. A holder carries the buffer and the delivered flag across
    // that boundary without tripping strict concurrency on a captured mutable var.
    let source0 = OneShotBuffer(input)
    var err: NSError?
    converter.convert(to: out, error: &err) { _, status in
      guard let buffer = source0.take() else { status.pointee = .noDataNow; return nil }
      status.pointee = .haveData
      return buffer
    }
    if let err { throw err }
    let n = Int(out.frameLength)
    guard n > 0 else { return [] }
    return Array(UnsafeBufferPointer(start: out.floatChannelData![0], count: n))
  }

  /// Delivers a single buffer to an `AVAudioConverter` input block exactly once. Marked
  /// `@unchecked Sendable` because the block that reads it runs synchronously within `convert`, so
  /// there is no actual concurrent access to the buffer or the flag.
  final class OneShotBuffer: @unchecked Sendable {
    private var buffer: AVAudioPCMBuffer?
    init(_ b: AVAudioPCMBuffer) { buffer = b }
    func take() -> AVAudioPCMBuffer? {
      defer { buffer = nil }
      return buffer
    }
  }

  static func buffer(_ samples: [Float]) -> AVAudioPCMBuffer? {
    guard
      let fmt = AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false),
      let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(samples.count))
    else { return nil }
    buf.frameLength = AVAudioFrameCount(samples.count)
    for (i, s) in samples.enumerated() { buf.floatChannelData![0][i] = s }
    return buf
  }
}

// MARK: - A recording on disk (SPEC.md A.110)

extension WhisperPipelineTests {
  /// **A recording on disk, transcribed the way the app does it**: through `FileTranscriber` and the
  /// recorder's selected Whisper model. The file is AAC in an m4a, as Voice Memos writes, in stereo
  /// with the speech on the right channel only, so the read has to decode, mix down and feed a
  /// session opened for a file.
  @MainActor
  @Test func aRecordingOnDiskIsTranscribed() async throws {
    let url = try await Self.writeSpeech("The quick brown fox jumps over the lazy dog.")
    let engine = WhisperKitEngine()
    let recorder = DictationRecorder(engines: [engine], requestMicrophone: { true })
    let model = try #require(recorder.selectedModel)
    if await engine.availability(of: model) != .ready {
      try await engine.prepare(model) { _ in }
    }
    let files = FileTranscriber(recorder: recorder)
    files.transcribe(url)
    await files.jobForTesting?.value
    let text = try #require(files.transcript, "no transcript: \(String(describing: files.emptyLine))")
    print("WHISPER FILE TEXT (\(model.id)): >>>\(text)<<<")
    #expect(!text.contains("<|"))
    let low = text.lowercased()
    #expect(low.contains("fox") || low.contains("dog") || low.contains("quick"), "\(text)")
  }

  /// Synthesized speech written as stereo AAC at 16 kHz, speech on the right channel and silence on
  /// the left. Returns the file's URL in the temporary directory.
  static func writeSpeech(_ sentence: String) async throws -> URL {
    let samples = try await synthesize(sentence)
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("speech-\(UUID().uuidString).m4a")
    let settings: [String: Any] = [
      AVFormatIDKey: kAudioFormatMPEG4AAC,
      AVSampleRateKey: 16_000,
      AVNumberOfChannelsKey: 2,
    ]
    let file = try AVAudioFile(
      forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
    let buffer = try #require(
      AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(samples.count)))
    buffer.frameLength = AVAudioFrameCount(samples.count)
    for (i, sample) in samples.enumerated() {
      buffer.floatChannelData![0][i] = 0
      buffer.floatChannelData![1][i] = sample
    }
    try file.write(from: buffer)
    return url
  }
}
