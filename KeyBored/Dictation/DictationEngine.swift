// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md Appendix A.91 — the dictation trial.
//   TypeWhisper (github.com/TypeWhisper/typewhisper-mac, a9e84fd, GPL-3.0, read for its
//   shape and not copied): every engine is one object behind one protocol that lists its
//   models, selects one, and transcribes; only its Apple Speech engine is a true live
//   session that takes audio as it arrives and reports text as it changes, and that is
//   the one this trial ships first. TypeWhisperPluginSDK/Sources/.../TypeWhisperPlugin.swift,
//   `TranscriptionEnginePlugin` and `LiveTranscriptionSession`.

import AVFoundation
import Foundation

/// One model an engine can run: a Whisper size, an Apple Speech locale.
struct DictationModel: Identifiable, Equatable, Hashable, Sendable {
  let id: String
  let displayName: String
  /// One line for the picker: size on disk, language, what it is good for.
  let detail: String
}

/// Whether a model can be used right now, and if not, why.
enum DictationModelAvailability: Equatable, Sendable {
  case notDownloaded
  case downloading(Double)
  case ready
  /// This device or OS cannot run it. The string is for the app's own screen.
  case unsupported(String)
}

/// What a live session reports as the audio is analysed.
///
/// `settled` will not change again; `volatile` is the engine's current reading of what
/// came after it and may be revised. `DictationTranscript` carries the same two strings
/// across the container, so the split is made once, here, by the engine that knows.
struct DictationUpdate: Equatable, Sendable {
  let settled: String
  let volatile: String
}

/// A local transcription engine: a catalogue of models, a way to fetch one, and a way to
/// open a live session on it.
///
/// **This is the interface the feature needs — a streaming interface and a stop interface —
/// and nothing about keys, files or the keyboard reaches it.** An engine takes audio
/// buffers and yields text; `DictationRecorder` is what connects a microphone to one end
/// and the container to the other.
protocol DictationEngine: AnyObject, Sendable {
  var id: String { get }
  var displayName: String { get }
  /// Every model this engine offers on this device, whether or not it is downloaded.
  var models: [DictationModel] { get }
  /// Fills any catalogue this engine derives from the OS before it is offered. Most engines have a
  /// static `models` and need nothing; Apple Speech reads the device's supported locales here. It
  /// is a protocol requirement, not only an extension default, so the coordinator dispatches to
  /// the engine's own implementation rather than a downcast — the downcast is what let two tasks
  /// enter `AppleSpeechEngine.loadCatalogue` at once and race its dictionaries (the 0.0.66 crash).
  /// The coordinator single-flights it, so it runs once however many callers arrive together.
  func loadCatalogue() async
  func availability(of model: DictationModel) async -> DictationModelAvailability
  /// Fetches and installs what the model needs. Progress is 0 to 1; a model that is
  /// already ready returns at once.
  func prepare(_ model: DictationModel, progress: @escaping @Sendable (Double) -> Void)
    async throws
  /// The audio format the session wants fed to it, so capture can convert once.
  func preferredFormat(for model: DictationModel) async -> AVAudioFormat?
  /// Brings the model into memory so a session opens without a load on the hold. Idempotent: a
  /// model already loaded returns at once; loading a different one replaces it. The coordinator
  /// calls this on launch and each foreground, never on the hold, so a warm app's dictation
  /// starts with only capture. RAM is a state the app owns, not the keyboard.
  ///
  /// `part` is called with the name of each part of the load as it begins, one after another, so a
  /// load that never returns says which part it is in (SPEC.md A.113). An engine whose load has no
  /// parts worth naming need not call it.
  func load(_ model: DictationModel, part: @escaping @Sendable (String) -> Void) async throws
  /// Whether `model` is in memory right now, so the coordinator can tell a warm start (capture
  /// only) from a cold one (a load the person sees as "Preparing").
  func isLoaded(_ model: DictationModel) async -> Bool
  /// Drops whatever `load` brought into memory, so `isLoaded` is false again and a session needs a
  /// fresh load. The mirror of `load`. The coordinator calls it when the app backgrounds with no
  /// dictation running, so a large model is not held as a jetsam target: Apple's guidance is to
  /// shrink under 50 MB on background, and a backgrounded app is suspended and terminated under
  /// memory pressure with no notice (developer.apple.com, "Identifying high-memory use with jetsam
  /// event reports"; WWDC20 "Why is my app getting killed?"). Only ever called while idle, so it
  /// never races a live session. Engines that hold nothing of their own default to a no-op.
  func unload() async
  /// Opens a session on the model, which must already be loaded. `input` says where the audio
  /// comes from, so an engine that previews its reading while audio arrives can skip the preview
  /// for a file, whose audio arrives all at once and faster than it was spoken.
  func makeSession(model: DictationModel, input: DictationInput) async throws
    -> any DictationSession
}

/// Where a session's audio comes from.
///
/// **The microphone is live: audio arrives as it is spoken**, so a session shows what it has heard so
/// far while it waits for more. **A file arrives all at once**, as fast as it can be read, and then
/// `finish()` is called straight away: there is nothing to preview in the time between, and for an
/// engine that decodes blocks a preview would be a whole extra decode of the recording. SPEC.md A.110.
enum DictationInput: Equatable, Sendable {
  case microphone
  case file

  /// How often a block engine re-decodes what it has heard so far; `nil` for a file, whose only
  /// decode is the final one. Two seconds is long enough that a decode keeps up and short enough
  /// that the field fills while the person is still talking.
  var previewInterval: Duration? {
    switch self {
    case .microphone: .seconds(2)
    case .file: nil
    }
  }

  /// Whether the final text is laid out in paragraphs (`Paragraphs`). A file's transcript is read
  /// on its own screen, where a long one is unreadable as a single block; a dictation goes into a
  /// field someone is writing in, where a blank line they did not ask for is a defect.
  var breaksIntoParagraphs: Bool { self == .file }
}

/// How far a final decode has got, as an engine reports it. SPEC.md A.110.
enum DecodeProgress: Equatable, Sendable {
  /// The decode has reached this many seconds into the recording.
  case reached(TimeInterval)
  /// All of the audio is decoded, and the engine is going back over parts of it: `done` of the
  /// `of` it has found so far. It can find more, so `of` can grow. Parakeet re-decodes the seams
  /// between its windows here.
  case finishing(done: Int, of: Int)
}

/// One dictation in progress on an engine.
protocol DictationSession: AnyObject, Sendable {
  /// Text as it changes. Finishes when `finish()` or `cancel()` has been called.
  var updates: AsyncStream<DictationUpdate> { get }
  /// How far the final decode has got, as it works. A file's progress bar reads this. It is apart
  /// from `updates` because it carries no text: an update with empty text would read as the
  /// transcript being wiped. Finishes with `finish()` or `cancel()`; an engine that cannot say how
  /// far it has got leaves it empty. SPEC.md A.110.
  var progress: AsyncStream<DecodeProgress> { get }
  /// Whether the rate of `.reached` readings can estimate the time left for the whole run. False
  /// for an engine with work after the audio is decoded whose size is not known until it starts:
  /// that work is estimated on its own, from its `.finishing` readings. SPEC.md A.110.
  var decodedCountsTheWholeRun: Bool { get }
  /// Called on the audio thread with each buffer as it is captured, so it must not block:
  /// a session queues the buffer and returns.
  func append(_ buffer: AVAudioPCMBuffer)
  /// No more audio is coming; the whole settled text, once the engine has finalised.
  func finish() async throws -> String
  func cancel() async
}

extension DictationSession {
  /// Apple Speech reports its words as it goes, which is progress enough, and says nothing of how far
  /// it has got.
  var progress: AsyncStream<DecodeProgress> { AsyncStream { $0.finish() } }
  var decodedCountsTheWholeRun: Bool { false }
}

extension DictationEngine {
  /// Most engines' `models` are static, so they need no catalogue load. Only the engine that
  /// derives its list from the OS overrides this.
  func loadCatalogue() async {}

  /// Most engines hold no model of their own to release: Apple Speech's models are system-managed,
  /// so "unloading" is nothing to do here. Only the engines that keep a model in memory
  /// (`WhisperKitEngine`, `ParakeetEngine`) override this.
  func unload() async {}
}

enum DictationEngineError: LocalizedError {
  case modelNotReady(String)
  case unsupported(String)
  case failed(String)
  /// The model threw part way through its decode. What it threw is the framework's own, kept for
  /// the log; the person is told only that the model stopped.
  case decodeFailed(Error)

  var errorDescription: String? {
    switch self {
    case .modelNotReady(let name): "\(name) is not downloaded yet."
    case .unsupported(let why): why
    case .failed(let why): why
    case .decodeFailed: "The model stopped with an error before it finished."
    }
  }
}
