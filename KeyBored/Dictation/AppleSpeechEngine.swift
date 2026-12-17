// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   Apple, Speech framework, iOS 26: `SpeechAnalyzer`, `SpeechTranscriber`,
//   `AssetInventory`. The analyzer runs Apple's on-device models; the assets for a locale
//   are downloaded by the system on request and shared by every app that asks for them.
//   TypeWhisper's SpeechAnalyzerPlugin (typewhisper-mac, a9e84fd, GPL-3.0), read for the
//   sequence of calls and not copied: installation request, download, reserve the locale,
//   then a transcriber with `.volatileResults` fed through an `AsyncStream<AnalyzerInput>`.

import AVFoundation
import Foundation
import Speech

/// Apple's on-device transcriber, one model per locale.
///
/// **First because it is the only engine with a true live session and no third-party
/// code.** It reports volatile text while the person is still speaking and finalises
/// behind them, which is what puts words into the field as they are said; and its models
/// are fetched by iOS after install, which is the "download after the fact" that was allowed.
/// This counts as one of the
/// "few different local models". WhisperKit is the second engine, not yet here.
@available(iOS 26, *)
final class AppleSpeechEngine: DictationEngine, @unchecked Sendable {
  let id = "apple-speech"
  let displayName = "Apple Speech"

  /// The locales this device can run, as models. Read once; the list is a property of the
  /// OS, not of what is downloaded.
  private(set) var models: [DictationModel] = []

  /// The locale a model id names. `Locale.identifier` is the id, so this is a lookup.
  private var locales: [String: Locale] = [:]
  /// Set once the catalogue is filled, so a second call returns at once. The coordinator
  /// single-flights `loadCatalogue`, so this is only ever read and written serially.
  private var didLoadCatalogue = false

  /// Fills `models` from what the OS supports. The coordinator single-flights this, so it runs
  /// once however many callers arrive together. **Both dictionaries are built locally and assigned
  /// in one step at the end**, rather than mutating `self.locales` inside the loop: the earlier
  /// in-loop write (`locales[...] =` while the list was still being filled) is where two racing
  /// tasks corrupted the dictionary and crashed (EXC_BAD_ACCESS, crashlog 2026-09-14).
  func loadCatalogue() async {
    if didLoadCatalogue { return }
    let supported = await SpeechTranscriber.supportedLocales
    var models: [DictationModel] = []
    var locales: [String: Locale] = [:]
    for locale in supported.sorted(by: { $0.identifier < $1.identifier }) {
      let name = Locale.current.localizedString(forIdentifier: locale.identifier)
        ?? locale.identifier
      models.append(
        DictationModel(id: locale.identifier, displayName: name, detail: "Apple Speech, on device"))
      locales[locale.identifier] = locale
    }
    self.models = models
    self.locales = locales
    didLoadCatalogue = true
  }

  func availability(of model: DictationModel) async -> DictationModelAvailability {
    guard let locale = locales[model.id] else { return .unsupported("Not a known locale.") }
    let transcriber = SpeechTranscriber(locale: locale, preset: .transcription)
    do {
      if try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) == nil {
        return .ready
      }
      return .notDownloaded
    } catch {
      return .unsupported(error.localizedDescription)
    }
  }

  func prepare(_ model: DictationModel, progress: @escaping @Sendable (Double) -> Void)
    async throws
  {
    guard let locale = locales[model.id] else {
      throw DictationEngineError.unsupported("Not a known locale.")
    }
    let transcriber = SpeechTranscriber(locale: locale, preset: .transcription)
    if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
      let watched = request.progress
      let watcher = Task {
        while !watched.isFinished, !Task.isCancelled {
          progress(watched.fractionCompleted)
          try? await Task.sleep(for: .milliseconds(200))
        }
      }
      defer { watcher.cancel() }
      try await request.downloadAndInstall()
    }
    try await AssetInventory.reserve(locale: locale)
    progress(1)
  }

  func preferredFormat(for model: DictationModel) async -> AVAudioFormat? {
    guard let locale = locales[model.id] else { return nil }
    let transcriber = SpeechTranscriber(locale: locale, preset: .transcription)
    return await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber])
  }

  /// Apple's analyzer is built per session and loads fast, and the locale's models are managed by
  /// the system rather than held in this app's memory, so there is no separate in-memory model to
  /// warm: "loaded" for this engine is the locale's assets being installed and reserved, which
  /// `prepare` does and `availability` reads. `load` therefore only confirms that, so the
  /// coordinator can warm both engines through the same call.
  func load(_ model: DictationModel, part: @escaping @Sendable (String) -> Void) async throws {
    guard await availability(of: model) == .ready else {
      throw DictationEngineError.modelNotReady(model.displayName)
    }
  }

  func isLoaded(_ model: DictationModel) async -> Bool {
    await availability(of: model) == .ready
  }

  func makeSession(model: DictationModel, input: DictationInput) async throws
    -> any DictationSession
  {
    guard let locale = locales[model.id] else {
      throw DictationEngineError.unsupported("Not a known locale.")
    }
    let session = AppleSpeechSession(locale: locale, source: input)
    try await session.start()
    return session
  }
}

/// One live analysis: audio in through an `AsyncStream`, text out as the transcriber
/// reports it.
@available(iOS 26, *)
private final class AppleSpeechSession: DictationSession, @unchecked Sendable {
  let updates: AsyncStream<DictationUpdate>
  private let updateContinuation: AsyncStream<DictationUpdate>.Continuation

  private let transcriber: SpeechTranscriber
  private let analyzer: SpeechAnalyzer
  private let input: AsyncStream<AnalyzerInput>
  private let inputContinuation: AsyncStream<AnalyzerInput>.Continuation
  private let reader: Task<String, Error>
  private var finished = false

  /// Volatile results are the live reading of words still being spoken. A file has no such words:
  /// its audio is all there, so only final results are asked for, and they arrive as the analyzer
  /// works through it.
  init(locale: Locale, source: DictationInput) {
    let transcriber = SpeechTranscriber(
      locale: locale,
      transcriptionOptions: [],
      reportingOptions: source == .microphone ? [.volatileResults] : [],
      attributeOptions: [],
    )
    self.transcriber = transcriber
    self.analyzer = SpeechAnalyzer(modules: [transcriber])
    (input, inputContinuation) = AsyncStream<AnalyzerInput>.makeStream()
    (updates, updateContinuation) = AsyncStream<DictationUpdate>.makeStream()
    let continuation = updateContinuation
    // The transcriber reports two kinds of result: final ones, which are appended to what
    // is settled, and volatile ones, which replace each other until a final one arrives.
    // Each report is turned into one update with both strings, which is the split
    // `DictationTranscript` carries.
    reader = Task<String, Error> {
      var settled = ""
      for try await result in transcriber.results {
        let text = String(result.text.characters)
        if result.isFinal {
          settled += text
          continuation.yield(DictationUpdate(settled: settled, volatile: ""))
        } else {
          continuation.yield(DictationUpdate(settled: settled, volatile: text))
        }
      }
      continuation.finish()
      return settled
    }
  }

  func start() async throws {
    try await analyzer.start(inputSequence: input)
  }

  /// A yield after `finish()` is dropped by the stream itself, so there is no flag to
  /// read here from the audio thread.
  func append(_ buffer: AVAudioPCMBuffer) {
    inputContinuation.yield(AnalyzerInput(buffer: buffer))
  }

  func finish() async throws -> String {
    guard !finished else { return try await reader.value }
    finished = true
    inputContinuation.finish()
    try await analyzer.finalizeAndFinishThroughEndOfInput()
    return try await reader.value
  }

  func cancel() async {
    finished = true
    inputContinuation.finish()
    reader.cancel()
    updateContinuation.finish()
  }
}
