// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md Appendix A.91 — the dictation trial and the two shapes of engine.
//   DictationEngine.swift — the protocol this conforms to.
//   ChunkedDictationSession.swift — the live session this hands a transcribe closure to.
//   WhisperKit 1.1.0 (argmaxinc/WhisperKit, MIT), read from the resolved checkout, not
//   copied. The calls used here, with their signatures as verified on 2026-09-12:
//     WhisperKit.sampleRate = 16000 (static), mono Float32.
//     static func download(variant:downloadBase:...progressCallback:) async throws -> URL,
//       where ProgressCallback = @Sendable (Progress) -> Void, read via .fractionCompleted.
//     init(_ config: WhisperKitConfig) async throws; with modelFolder set and load unset it
//       loads from that folder and does not touch the network.
//     func transcribe(audioArray: [Float], ...) async throws -> [TranscriptionResult];
//       each result carries `.segments` ([TranscriptionSegment] with `.text`, `.start`, `.end`)
//       and a joined `.text`; the speech text is the segments filtered through WhisperTranscript.
//     var progress: Progress, replaced with a fresh one after each finished decode; a decode adds
//       a child that counts frames over its seek clips (WhisperKit.swift runTranscribeTask,
//       TranscribeTask.swift; read 2026-11-26).
//   WhisperKit is a non-Sendable mutable class, so the instance is confined to an actor
//   (`WhisperKitBox`) and only a `String` crosses back to the session's @Sendable closure.

import AVFoundation
import Foundation
import WhisperKit
import os

/// OpenAI's Whisper models, compiled to Core ML and run on the device by WhisperKit.
///
/// **Not a live stream: it decodes a block of audio and returns its text.** So it is driven
/// through `ChunkedDictationSession`, which re-decodes the run of captured audio on an
/// interval and reports each reading as volatile until the final decode. That is the
/// difference a person sees from Apple Speech, whose words settle as they are spoken; here
/// the grey text can still change until Stop. SPEC.md A.91.
///
/// The model is not bundled: `prepare` downloads the chosen variant from Hugging Face into
/// the app's Application Support directory on first use, which is the one network access
/// this engine makes and the reason it is named in DEPENDENCIES.md and the PRIVACY proposal.
final class WhisperKitEngine: DictationEngine, @unchecked Sendable {
  let id = "whisperkit"
  let displayName = "Whisper"

  /// A curated subset of the `argmaxinc/whisperkit-coreml` variants: the three sizes that
  /// are sensible to run on a phone, smallest first. `base` is the default (it is listed
  /// first, which is what `DictationRecorder` falls back to). These variant ids are the
  /// long-standing Whisper sizes in that repository; the download resolves each against the
  /// repo and fails loudly if one is absent rather than guessing.
  let models: [DictationModel] = [
    DictationModel(
      id: "openai_whisper-base",
      displayName: "Whisper Base",
      detail: "Whisper base, on device",
    ),
    DictationModel(
      id: "openai_whisper-tiny",
      displayName: "Whisper Tiny",
      detail: "Whisper tiny, on device",
    ),
    DictationModel(
      id: "openai_whisper-small",
      displayName: "Whisper Small",
      detail: "Whisper small, on device",
    ),
  ]

  private let log = Logger(subsystem: "com.tg-techie.app.keybored", category: "whisperkit")

  /// Holds the model in memory, so a warm app's hold pays no load. See `load`.
  private let loader = WhisperKitLoader()

  /// The Hugging Face repository these variants come from — WhisperKit's own default
  /// (WhisperKit.swift `download(from:)`). Named here because the folder each variant lands in
  /// is derived from it below rather than stored.
  private static let repo = "argmaxinc/whisperkit-coreml"

  /// Written last, once the download has fully returned, so its presence means the whole model
  /// is on disk. A folder alone is not enough: an interrupted download leaves a folder with only
  /// some files, so presence is this marker, which makes a partial download unrepresentable as
  /// ready. Presence means loadable, not merely present.
  private static let completeMarker = ".keybored-complete"

  /// Where downloaded models live: the app's own Application Support, recomputed every launch
  /// from `FileManager` and never stored. Apple, File System Programming Guide, "Accessing Files
  /// and Directories" > "Locating Items in the Standard Directories": "Consider that these
  /// directories may be in different locations if your app is sandboxed. As a result, always use
  /// the NSFileManager method URLsForDirectory:inDomains: with the NSUserDomainMask as the domain
  /// to locate the specific directory that you should use to store this data." A stored absolute
  /// path captures the container's identifier, which is not stable across installs, so it goes
  /// stale while the files persist and availability wrongly reports the model gone — the
  /// re-download reported 2026-09-14. Nothing is stored; the location is derived at ask-time.
  private let downloadBase: URL = {
    let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appending(path: "WhisperKit", directoryHint: .isDirectory)
    try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    return base
  }()

  /// The folder a variant lands in, as a pure function of the recomputed `downloadBase`, the
  /// repo and the variant id — no stored path. WhisperKit writes the model under
  /// `HubApi.localRepoLocation(repo)`, which is `downloadBase/models/<repo id>` (WhisperKit
  /// checkout, ArgmaxCore/External/Hub/HubApi.swift:350-351), and `download` returns that folder
  /// appended with the variant path. For these three ids the repo folder name is the id itself,
  /// so the derivation matches what `download` returns; a future id whose repo folder differs
  /// would fail `prepare`'s artifact check loudly rather than mark the wrong folder ready.
  private func variantFolder(_ id: String) -> URL {
    downloadBase
      .appending(path: "models", directoryHint: .isDirectory)
      .appending(path: Self.repo, directoryHint: .isDirectory)
      .appending(path: id, directoryHint: .isDirectory)
  }

  private func markerURL(_ id: String) -> URL {
    variantFolder(id).appending(path: Self.completeMarker)
  }

  /// The three compiled models WhisperKit's loader opens for a variant (WhisperKit checkout,
  /// WhisperKit.swift `loadModels`, via `ModelUtilities.detectModelURL` named "MelSpectrogram",
  /// "AudioEncoder", "TextDecoder", each an `.mlmodelc` or `.mlpackage`). This is what
  /// "loadable" means; the marker is the source of truth for completeness and this is the cheap
  /// guard that the folder the marker sits in is the one the loader can open.
  private func hasLoadableArtifacts(_ id: String) -> Bool {
    let folder = variantFolder(id)
    let fm = FileManager.default
    return ["MelSpectrogram", "AudioEncoder", "TextDecoder"].allSatisfy { name in
      fm.fileExists(atPath: folder.appending(path: "\(name).mlmodelc").path)
        || fm.fileExists(atPath: folder.appending(path: "\(name).mlpackage").path)
    }
  }

  /// Present means downloaded, complete and loadable: the completeness marker exists and the
  /// loader's artifacts are on disk. A pure filesystem answer against the live container, with no
  /// network and nothing stored.
  private func isPresent(_ id: String) -> Bool {
    FileManager.default.fileExists(atPath: markerURL(id).path) && hasLoadableArtifacts(id)
  }

  func availability(of model: DictationModel) async -> DictationModelAvailability {
    isPresent(model.id) ? .ready : .notDownloaded
  }

  func prepare(_ model: DictationModel, progress: @escaping @Sendable (Double) -> Void)
    async throws
  {
    _ = try await WhisperKit.download(
      variant: model.id,
      downloadBase: downloadBase,
    ) { p in
      progress(p.fractionCompleted)
    }
    // `download` returns only after the snapshot has written every matched file, so the model is
    // complete now. Confirm the loader's artifacts are present, then write the marker as the
    // final step: from here `availability` answers ready from disk alone.
    guard hasLoadableArtifacts(model.id) else {
      throw DictationEngineError.failed("The downloaded model is missing files.")
    }
    try Data().write(to: markerURL(model.id))
    progress(1)
    log.notice("whisperkit model ready \(model.id, privacy: .public)")
  }

  func load(_ model: DictationModel, part: @escaping @Sendable (String) -> Void) async throws {
    guard isPresent(model.id) else { throw DictationEngineError.modelNotReady(model.displayName) }
    try await loader.load(id: model.id, folder: variantFolder(model.id))
  }

  func isLoaded(_ model: DictationModel) async -> Bool {
    await loader.isLoaded(model.id)
  }

  func unload() async {
    await loader.unload()
  }

  /// WhisperKit works in 16 kHz mono Float32 (`WhisperKit.sampleRate`), so capture converts
  /// to that once and the session never resamples.
  func preferredFormat(for model: DictationModel) async -> AVAudioFormat? {
    AVAudioFormat(
      commonFormat: .pcmFormatFloat32,
      sampleRate: Double(WhisperKit.sampleRate),
      channels: 1,
      interleaved: false,
    )
  }

  func makeSession(model: DictationModel, input: DictationInput) async throws
    -> any DictationSession
  {
    // The model is loaded ahead of the hold by `load`; a session reuses that in-memory box
    // rather than building a fresh one each dictation.
    guard let box = await loader.box(for: model.id) else {
      throw DictationEngineError.modelNotReady(model.displayName)
    }
    // Each preview decode resumes at the confirmed point (`resumeAt`), so it processes only the
    // new audio rather than the whole run. How often, and that a file has none, is the input's.
    return ChunkedDictationSession(input: input) { samples, resumeAt, progress in
      try await box.transcribe(samples, from: resumeAt, reached: { progress(.reached($0)) })
    }
  }

  /// How every decode is configured, for a dictation and a file alike: from `resumeAt` onward, with
  /// the special tokens left out of the text and no first-token give-up. A pure value so a test can
  /// read it.
  ///
  /// `clipTimestamps` is how WhisperKit resumes part way (Configurations.swift: "Array of
  /// timestamps (in seconds) to split the audio into segments"), so only the new, unconfirmed audio
  /// is decoded — the windowing behind `SegmentConfirmation`.
  ///
  /// `skipSpecialTokens`: `DecodingOptions` defaults it to false, and under that default WhisperKit
  /// folds the start-of-transcript, language, task and per-word timestamp markers into each
  /// segment's own `text` (SegmentSeeker.swift: `slicedTextTokens = skipSpecialTokens ? wordTokens :
  /// slicedTokens`). We read `segment.text` for the per-segment times the windowed re-decode needs,
  /// so those markers would otherwise reach the field as literal `<|startoftranscript|><|en|>...`
  /// text. Turning it on strips them at the source and leaves the decode unchanged; `withoutTimestamps`
  /// stays off for the same reason. `[BLANK_AUDIO]`
  /// is decoded text rather than a special token, so `WhisperTranscript` drops that instead.
  ///
  /// `firstTokenLogProbThreshold` is off. WhisperKit defaults it to -1.5, and a window whose first
  /// token is less likely than that stops at once with no text and is retried hotter; when every
  /// temperature does the same, the empty result is kept and the seek moves on a whole 30-second
  /// window (TextDecoder.swift `isFirstTokenLogProbTooLow`, TranscribeTask.swift
  /// `decodeWithFallback`). On a 31-minute recording that dropped nine windows of loud speech, 270 s,
  /// with nothing to say so. Off, none was dropped, 18% more words came back, and the decode was
  /// faster because the retries stopped. It is WhisperKit's own addition, not one of Whisper's
  /// fallback rules. Silence still decodes to an annotation with it off — 1.1.0 does not compute
  /// the no-speech probability that would otherwise catch it (TextDecoder.swift: "TODO: implement no
  /// speech prob"), and the model narrates it itself. SPEC.md A.111.
  static func decodingOptions(from resumeAt: TimeInterval) -> DecodingOptions {
    var options = DecodingOptions()
    options.clipTimestamps = [Float(resumeAt)]
    options.skipSpecialTokens = true
    options.firstTokenLogProbThreshold = nil
    return options
  }
}

/// Holds the one loaded `WhisperKitBox` and the id it is for, so the load happens once, ahead of
/// the hold, and every session on that model reuses it. An actor because `WhisperKitEngine` is
/// `@unchecked Sendable` and the coordinator drives `load`/`isLoaded`/`makeSession` from the main
/// actor: the box and its id are the mutable state those calls share, so they live here where the
/// isolation is real.
private actor WhisperKitLoader {
  private var box: WhisperKitBox?
  private var loadedID: String?

  func isLoaded(_ wanted: String) -> Bool { loadedID == wanted && box != nil }

  func box(for wanted: String) -> WhisperKitBox? { loadedID == wanted ? box : nil }

  func load(id wanted: String, folder: URL) async throws {
    if loadedID == wanted, box != nil { return }
    let newBox = try await WhisperKitBox(modelFolder: folder)
    box = newBox
    loadedID = wanted
  }

  /// Releases the box so the model leaves memory. The next `load` rebuilds it from the folder.
  func unload() {
    box = nil
    loadedID = nil
  }
}

/// Holds the one `WhisperKit` instance. It is a non-Sendable mutable class, so it lives
/// behind an actor and only its text result leaves; the session's audio-thread `append`
/// never touches it, because `ChunkedDictationSession` buffers and calls `transcribe` here
/// from its own task.
private actor WhisperKitBox {
  private let kit: WhisperKit

  init(modelFolder: URL) async throws {
    // modelFolder set and load left to default means "load from this folder, do not
    // download"; verbose off so the framework does not log on every decode.
    kit = try await WhisperKit(
      WhisperKitConfig(
        modelFolder: modelFolder.path,
        verbose: false,
        logLevel: .none,
      ))
  }

  /// Decodes the captured samples from `resumeAt` seconds onward and returns the segments, times
  /// absolute to the start of the recording, configured by `WhisperKitEngine.decodingOptions`.
  /// Non-speech annotations are not dropped here; `WhisperTranscript` does that where the text is
  /// assembled, so this stays a faithful map of what the model returned.
  ///
  /// `reached` hears how far into the recording the decode has got. WhisperKit counts its own
  /// progress over the audio it was asked to decode, from `resumeAt` to the end, so a fraction of
  /// that is a point between the two.
  func transcribe(
    _ samples: [Float],
    from resumeAt: TimeInterval,
    reached: @escaping @Sendable (TimeInterval) -> Void,
  ) async throws -> [DecodedSegment] {
    // A fraction of a second of audio is not worth a decode and some models dislike it.
    guard samples.count >= WhisperKit.sampleRate / 10 else { return [] }
    // The kit starts a fresh `Progress` after each finished decode, so it is read here, before this
    // one, and watched only for its length.
    let end = TimeInterval(samples.count) / TimeInterval(WhisperKit.sampleRate)
    let watching = kit.progress.observe(\.fractionCompleted) { progress, _ in
      reached(resumeAt + progress.fractionCompleted * (end - resumeAt))
    }
    defer { watching.invalidate() }
    let options = WhisperKitEngine.decodingOptions(from: resumeAt)
    let results = try await kit.transcribe(audioArray: samples, decodeOptions: options)
    return results.flatMap { result in
      result.segments.map {
        DecodedSegment(text: $0.text, start: TimeInterval($0.start), end: TimeInterval($0.end))
      }
    }
  }
}
