// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md Appendix A.91 — the dictation trial and the two shapes of engine.
//   DictationEngine.swift — the protocol this conforms to.
//   ChunkedDictationSession.swift — the live session this hands a transcribe closure to.
//   WhisperKitEngine.swift — the sibling block engine; this mirrors its load/isLoaded shape.
//   FluidAudio, vendored in-tree at Vendor/FluidAudio (FluidInference/FluidAudio 0.15.7,
//   Apache-2.0). The calls used here, with signatures verified against 0.15.7 on 2026-09-12:
//     AsrModels.defaultCacheDirectory(for: .v3) -> URL, and
//       AsrModels.modelsExist(at:) -> Bool: a no-network existence check.
//     AsrModels.downloadAndLoad(...progressHandler:) async throws -> AsrModels, where
//       ProgressHandler = @Sendable (DownloadProgress) -> Void, read via .fractionCompleted.
//     AsrModels.loadFromCache(version: .v3) async throws -> AsrModels.
//     AsrManager is a `public actor`; AsrManager().loadModels(_:), .decoderLayerCount,
//       transcribe(_ samples: [Float], decoderState: inout TdtDecoderState) async throws
//       -> ASRResult, text via result.text.
//     TdtDecoderState.make(decoderLayers:) -> TdtDecoderState.
//     AsrManager.transcriptionProgressStream: AsyncThrowingStream<Double, Error> { get async },
//       0–1 of the samples, emitted only for a run over ASRConstants.maxModelSamples (~15 s);
//       one session at a time (AsrManager.swift, Shared/ProgressEmitter.swift; read 2026-11-26).

import AVFoundation
import FluidAudio
import Foundation
import os

/// NVIDIA's Parakeet TDT model (v3), run on the device by FluidAudio.
///
/// **Not a live stream either**: like Whisper it returns the text of a block of audio, so it
/// runs through `ChunkedDictationSession` and its text stays volatile until Stop. FluidAudio
/// does have a streaming manager, but it takes buffers on its own schedule and is the later
/// move behind this same interface; for the trial the one-shot `[Float]` decode is used and
/// the session re-decodes the run on an interval. SPEC.md A.91.
///
/// **It does not window its re-decode.** FluidAudio's one-shot decode returns text with no
/// per-segment timing, so this engine ignores `resumeAt` and re-decodes the whole captured run
/// each interval, reporting it as a single tentative segment. `SegmentConfirmation` degrades to
/// a whole-run decode in exactly this case — correct, just not windowed — and everything stays
/// volatile until `finish`. Windowing would follow FluidAudio's streaming manager, not this path.
///
/// **Output is un-normalized (no inverse text normalization).** The vendored FluidAudio drops
/// the NeMo text-processing engine (Vendor/FluidAudio/VENDORING.md), so numbers and the like are
/// spelled as spoken rather than formatted ("twenty twenty-six", not "2026"). Whisper, the
/// default engine, does no ITN either.
///
/// One model, downloaded from Hugging Face by `prepare` into FluidAudio's cache directory —
/// the one network access this engine makes (`ParakeetLoader` holds the library offline otherwise), named in DEPENDENCIES.md and the PRIVACY proposal.
final class ParakeetEngine: DictationEngine, @unchecked Sendable {
  let id = "parakeet"
  let displayName = "Parakeet"

  let models: [DictationModel] = [
    DictationModel(
      id: "parakeet-tdt-0.6b-v3",
      displayName: "Parakeet",
      detail: "NVIDIA Parakeet, on device",
    )
  ]

  private let log = Logger(subsystem: "com.tg-techie.app.keybored", category: "parakeet")

  /// Holds the loaded models in memory so a warm app's hold pays no load, the same shape as
  /// `WhisperKitEngine`'s loader. See `load`.
  private let loader = ParakeetLoader()

  /// FluidAudio's own cache for the v3 models; `modelsExist` answers from disk with no
  /// network, which is what `availability` needs.
  private var cacheDirectory: URL { AsrModels.defaultCacheDirectory(for: .v3) }

  func availability(of model: DictationModel) async -> DictationModelAvailability {
    // Files that would not load need fetching again, and `prepare` is what fetches them.
    guard AsrModels.modelsExist(at: cacheDirectory), await !loader.couldNotLoad else {
      return .notDownloaded
    }
    return .ready
  }

  func prepare(_ model: DictationModel, progress: @escaping @Sendable (Double) -> Void)
    async throws
  {
    try await loader.fetch { progress($0) }
    progress(1)
    log.notice("parakeet model ready")
  }

  func load(_ model: DictationModel, part: @escaping @Sendable (String) -> Void) async throws {
    guard AsrModels.modelsExist(at: cacheDirectory) else {
      throw DictationEngineError.modelNotReady(model.displayName)
    }
    try await loader.load(part: part)
  }

  func isLoaded(_ model: DictationModel) async -> Bool {
    await loader.isLoaded
  }

  func unload() async {
    await loader.unload()
  }

  /// Parakeet's `[Float]` path is 16 kHz mono and does not resample, so capture converts to
  /// that once. (At least 300 ms of audio is required; the session guards the short case.)
  func preferredFormat(for model: DictationModel) async -> AVAudioFormat? {
    AVAudioFormat(
      commonFormat: .pcmFormatFloat32,
      sampleRate: 16000,
      channels: 1,
      interleaved: false,
    )
  }

  func makeSession(model: DictationModel, input: DictationInput) async throws
    -> any DictationSession
  {
    // Reuse the models `load` brought into memory; no network and no load on the hold.
    guard let loaded = await loader.loaded() else {
      throw DictationEngineError.modelNotReady(model.displayName)
    }
    let asr = loaded.asr
    let layers = loaded.layers
    // FluidAudio counts the windows of a long run as they are handed to its workers. After the last
    // one it re-decodes the gaps at the seams between windows (`ChunkProcessor.repairSeamGaps`),
    // which the vendored copy counts as probes done of probes found (see
    // Vendor/FluidAudio/VENDORING.md). How many probes there will be is not known until the windows
    // are merged, so the windows' rate cannot estimate the whole run, and the session says so; the
    // seams are estimated on their own. On a 31-minute recording the seams were 43–54 s after
    // 94–113 s of windows (SPEC.md A.110).
    let sentences = input.breaksIntoParagraphs
    return ChunkedDictationSession(input: input, decodedCountsTheWholeRun: false) {
      samples, _, report in
      // Parakeet requires at least 300 ms of 16 kHz audio (4800 samples).
      guard samples.count >= 4800 else { return [] }
      let end = TimeInterval(samples.count) / 16000
      // A run longer than one model window (~15 s) is decoded window by window, and FluidAudio
      // reports how far it has got on its one progress stream, which that decode then finishes.
      // A shorter run never touches the stream, so it is not watched: a watcher cancelled on a
      // stream that never finished would end it for the next long run, which would show nothing.
      var watcher: Task<Void, Error>?
      if samples.count > ASRConstants.maxModelSamples {
        let progress = await asr.transcriptionProgressStream
        watcher = Task {
          for try await reading in progress {
            report(ParakeetEngine.reading(reading, end: end))
          }
        }
      }
      defer { watcher?.cancel() }
      // A fresh decoder state each pass: the chunked session hands the whole run of audio every
      // interval, so each call starts from nothing rather than advancing a stream.
      var state = TdtDecoderState.make(decoderLayers: layers)
      let result = try await asr.transcribe(samples, decoderState: &state)
      let text = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !text.isEmpty else { return [] }
      // A file is laid out in paragraphs at the pauses between sentences, so its one decode is
      // handed back a sentence at a time with each one's place in the recording.
      if sentences, let timings = result.tokenTimings, !timings.isEmpty {
        let words = buildWordTimings(from: timings).map {
          DecodedSegment(text: $0.word, start: $0.startTime, end: $0.endTime)
        }
        let split = ParakeetEngine.sentences(from: words)
        if !split.isEmpty { return split }
      }
      // One segment spanning the whole run. Every decode of a dictation starts from the beginning
      // of the recording (this engine ignores `resumeAt`), so it must not hand the confirmation
      // segments to confirm: the next decode would hand the same ones back. See the type doc above.
      return [DecodedSegment(text: text, start: 0, end: end)]
    }
  }

  /// FluidAudio's reading of a run `end` seconds long, as the session reports it. The last window
  /// is never reported, so the last window reading is within one window of the end; from there
  /// every window has been handed out, and it is reported as the end.
  nonisolated static func reading(_ progress: TranscriptionProgress, end: TimeInterval)
    -> DecodeProgress
  {
    switch progress {
    case .windows(let fraction):
      let window = TimeInterval(ASRConstants.maxModelSamples) / 16000
      let at = fraction * end
      return .reached(at >= end - window ? end : at)
    case .seamRepair(let done, let of):
      return .finishing(done: done, of: of)
    }
  }

  /// `words`, one segment each, grouped into sentences, each a segment from its first word's start
  /// to its last word's end. A sentence ends at a word `Paragraphs.endsSentence` says ends one;
  /// words after the last such word are a sentence of their own.
  static func sentences(from words: [DecodedSegment]) -> [DecodedSegment] {
    var sentences: [DecodedSegment] = []
    var current: [DecodedSegment] = []
    func close() {
      guard let first = current.first, let last = current.last else { return }
      let text = current.map(\.text).joined(separator: " ")
      sentences.append(DecodedSegment(text: text, start: first.start, end: last.end))
      current = []
    }
    for word in words {
      current.append(word)
      if Paragraphs.endsSentence(word.text) { close() }
    }
    close()
    return sentences
  }
}

/// Holds the one loaded FluidAudio `AsrManager` and its decoder layer count, so the load happens
/// once, ahead of the hold, and every session reuses it. An actor because `ParakeetEngine` is
/// `@unchecked Sendable` and the coordinator drives `load`/`isLoaded`/`makeSession` from the main
/// actor: the manager and its loaded flag are the mutable state those calls share, so they live
/// here where the isolation is real. `AsrManager` is itself an actor, so it crosses back safely.
private actor ParakeetLoader {
  private var asr: AsrManager?
  private var layers: Int?
  /// The last load failed on the files themselves, so they are not offered as ready until `fetch`.
  private(set) var couldNotLoad = false

  init() {
    // Left online, FluidAudio answers a failed load by deleting the model and downloading it again
    // inside the load, which a person sees only as "Loading model" (SPEC.md A.104). Only `fetch`
    // goes online. It is one switch for the whole library, which is why it is thrown in one place.
    ModelHub.offlineMode = true
  }

  /// Downloads the model, and checks that it loads. Files already here that do load are kept.
  func fetch(progress: @escaping @Sendable (Double) -> Void) async throws {
    ModelHub.offlineMode = false
    defer { ModelHub.offlineMode = true }
    _ = try await AsrModels.downloadAndLoad { progress($0.fractionCompleted) }
    couldNotLoad = false
  }

  var isLoaded: Bool { asr != nil }

  func loaded() -> (asr: AsrManager, layers: Int)? {
    guard let asr, let layers else { return nil }
    return (asr, layers)
  }

  /// `part` is told each model file as CoreML begins it, then the decoder's own setup: FluidAudio
  /// reports `.compiling(modelName:)` before each `MLModel(contentsOf:)` and an empty name once that
  /// file is in, and the files load one after another (`ModelHub.loadModelsOnce`).
  func load(part: @escaping @Sendable (String) -> Void) async throws {
    if asr != nil { return }
    do {
      // Load from the cache `availability` already confirmed. The library is offline.
      let models = try await AsrModels.loadFromCache(version: .v3) { progress in
        if case .compiling(let name) = progress.phase, !name.isEmpty { part(name) }
      }
      part("decoder setup")
      let manager = AsrManager()
      try await manager.loadModels(models)
      layers = await manager.decoderLayerCount
      asr = manager
    } catch {
      couldNotLoad = !(error is CancellationError)
      throw error
    }
  }

  /// Releases the manager so the models leave memory. The next `load` reloads from the cache.
  func unload() {
    asr = nil
    layers = nil
  }
}
