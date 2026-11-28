// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// Every string here is read by the public; AGENTS.md, "Who the app's text is written for".
//
// References:
//   SPEC.md Appendix A.110 — transcribing an audio file.
//   ContinuedWork.swift — what keeps a transcription going when the person leaves the app.

import AVFoundation
import Observation
import UIKit
import os

/// Transcribes one audio file at a time, on the phone, with the selected dictation model.
///
/// **A file is one more session on the dictation engine**, fed by `AudioFileReader` instead of the
/// microphone and opened with `DictationInput.file`. So every engine the Dictation screen offers
/// transcribes files too, with no engine code of its own, and `DictationRecorder.withSelectedModel`
/// is the one place a file and a dictation meet: the same model and the same load.
///
/// **Nothing is written down.** The last transcript is held in memory, in `phase`, so closing its
/// screen does not throw away minutes of work: it can be opened again from the Dictation screen until
/// the next file replaces it or the app is closed. The file is read where it is; the only thing that
/// leaves this object is what the person copies or shares.
@MainActor
@Observable
final class FileTranscriber {
  /// One recording, as the screen describes it.
  struct Recording: Equatable {
    /// Where the recording is read from, so a stopped run can be tried again.
    let url: URL
    let file: String
    /// The recording's length.
    let duration: TimeInterval
    /// The name of the model doing the work.
    let model: String
  }

  enum Phase: Equatable {
    case idle
    case transcribing(Recording)
    case finished(Recording, text: String)
    case failed(file: String, reason: String)
  }

  private(set) var phase: Phase = .idle
  /// What the engine has reported so far, shown while it works. Apple Speech reports as it goes;
  /// the block engines report once, at the end.
  private(set) var partial = ""
  /// How much of the recording has been transcribed, 0–1, once the engine has said; `nil` before
  /// then, and throughout for an engine that does not say (Apple Speech).
  private(set) var fraction: Double?
  /// How much of the work after the audio is decoded is done, 0–1, once the engine counts it
  /// (Parakeet's seams); `nil` before then, and throughout for an engine that does not.
  private(set) var finishingFraction: Double?
  /// The estimate of how long is left of the stage the run is in, once there is enough of it to
  /// make one.
  private(set) var remaining: TimeInterval?
  /// Copy was just pressed, and its button says so for a moment.
  private(set) var justCopied = false
  /// The result screen is up. It is up for the whole of a transcription and its result.
  var isPresented = false
  /// The file picker is up.
  var isChoosingFile = false

  private let recorder: DictationRecorder
  private var job: Task<Void, Never>?
  /// The file of the run that failed, while Try Again can still read it. A file that has no audio
  /// is not kept: trying it again would only fail the same way.
  @ObservationIgnored private var retryable: URL?
  /// The first progress reading of the stage the run is in, and when it came, which the estimate
  /// counts from. The file is read and the model loaded before the first, so neither skews the
  /// rate; each stage has its own rate, so finishing starts a new one.
  @ObservationIgnored private var firstReading: (fraction: Double, at: ContinuousClock.Instant)?
  private let log = Logger(subsystem: "com.tg-techie.app.keybored", category: "file-transcription")

  init(recorder: DictationRecorder) {
    self.recorder = recorder
  }

  // MARK: - Starting

  /// A URL the app was opened with. A file is a recording shared to BoreKey from another app, and is
  /// transcribed; anything else is not this object's, and it says so.
  func open(_ url: URL) -> Bool {
    guard url.isFileURL else { return false }
    transcribe(url)
    return true
  }

  /// The file picker's answer.
  func picked(_ result: Result<URL, Error>) {
    switch result {
    case .success(let url): transcribe(url)
    case .failure(let error): log.error("picker: \(error.localizedDescription, privacy: .public)")
    }
  }

  /// Starts transcribing `url`, replacing whatever was on the result screen.
  func transcribe(_ url: URL) {
    job?.cancel()
    retryable = nil
    partial = ""
    fraction = nil
    finishingFraction = nil
    remaining = nil
    firstReading = nil
    isPresented = true
    job = Task { await run(url) }
  }

  private func run(_ url: URL) async {
    let file = url.deletingPathExtension().lastPathComponent
    // A file picked in Files or shared from another app is lent, not given: it can be read only
    // between these two calls. A file already inside the app needs neither, and returns false.
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    // A long recording takes a while. The screen stays on while it works, and leaving the app keeps
    // it going for as long as iOS allows (`ContinuedWork`).
    UIApplication.shared.isIdleTimerDisabled = true
    let work = ContinuedWork(title: "Transcribing \(file)", subtitle: "Starting") { [weak self] in
      self?.stopped(file: file)
    }
    var succeeded = false
    defer {
      UIApplication.shared.isIdleTimerDisabled = false
      work.end(success: succeeded)
    }

    let duration: TimeInterval
    do {
      duration = try AudioFileReader.duration(of: url)
    } catch {
      phase = .failed(file: file, reason: Self.unreadable)
      return
    }
    let recording = Recording(
      url: url, file: file, duration: duration, model: recorder.selectedModel?.displayName ?? "")
    phase = .transcribing(recording)

    do {
      let text = try await recorder.withSelectedModel { engine, model in
        let format = await engine.preferredFormat(for: model)
        let session = try await engine.makeSession(model: model, input: .file)
        let reader = Task { [weak self] in
          for await update in session.updates { self?.partial = update.settled + update.volatile }
        }
        let progress = Task { [weak self] in
          let estimates = session.decodedCountsTheWholeRun
          for await reading in session.progress {
            self?.heard(reading, of: duration, estimating: estimates, work: work)
          }
        }
        defer {
          reader.cancel()
          progress.cancel()
        }
        do {
          try await AudioFileReader.read(url, as: format) { session.append($0) }
          return try await session.finish()
        } catch {
          await session.cancel()
          throw error
        }
      }
      try Task.checkCancellation()
      phase = .finished(recording, text: text.trimmingCharacters(in: .whitespacesAndNewlines))
      succeeded = true
      log.notice("transcribed a file of \(duration, privacy: .public) s")
    } catch is CancellationError {
      // Cancelled from the screen, which has already gone back to idle, or stopped from outside the
      // app, which has already said so.
    } catch {
      guard !Task.isCancelled else { return }
      retryable = url
      phase = .failed(file: file, reason: Self.reason(for: error))
      log.error("file transcription failed: \(String(describing: error), privacy: .public)")
    }
  }

  /// A progress reading from the engine, on a recording `duration` long. `estimating` is whether
  /// the decode's rate can estimate the whole run; the finishing stage is always estimated, on its
  /// own.
  private func heard(
    _ reading: DecodeProgress, of duration: TimeInterval, estimating: Bool, work: ContinuedWork,
  ) {
    guard isTranscribing, duration > 0 else { return }
    switch reading {
    case .reached(let seconds):
      // Finishing comes after the whole decode, so a reading of the decode is not a step back.
      guard finishingFraction == nil else { return }
      let done = min(max(seconds / duration, 0), 1)
      if Int(done * 10) > Int((fraction ?? -1) * 10) {
        log.notice("reached \(Int(done * 100), privacy: .public)%")
      }
      fraction = done
      estimate(done, estimating: estimating)
    case .finishing(let done, let of):
      let part = of > 0 ? min(Double(done) / Double(of), 1) : 0
      if finishingFraction == nil {
        firstReading = nil
        remaining = nil
      }
      if Int(part * 10) > Int((finishingFraction ?? -1) * 10) {
        log.notice("finishing \(done, privacy: .public) of \(of, privacy: .public)")
      }
      fraction = 1
      finishingFraction = part
      estimate(part, estimating: true)
    }
    work.report(fraction: fraction ?? 0, subtitle: progressDetail ?? "")
  }

  /// The time left of the stage the run is in, from its rate since its first reading.
  private func estimate(_ done: Double, estimating: Bool) {
    let now = ContinuousClock.now
    if !estimating {
      remaining = nil
    } else if let first = firstReading {
      remaining = Self.remaining(from: first.fraction, to: done, after: (now - first.at) / .seconds(1))
    } else {
      firstReading = (done, now)
    }
  }

  /// Testing hook: the transcription in flight, so a test can wait for it rather than poll.
  var jobForTesting: Task<Void, Never>? { job }

  // MARK: - Ending

  /// Stops a transcription in progress and closes the screen. Nothing of it is kept.
  func cancel() {
    job?.cancel()
    job = nil
    phase = .idle
    partial = ""
    isPresented = false
  }

  /// Stopped from outside the app: from the Live Activity iOS shows while it works, or by iOS. The
  /// screen stays up and says so, for when the person comes back.
  private func stopped(file: String) {
    guard case .transcribing(let recording) = phase else { return }
    job?.cancel()
    job = nil
    retryable = recording.url
    phase = .failed(file: file, reason: Self.stoppedEarly)
  }

  /// Runs the file that failed again, on whichever model is selected now.
  func retry() {
    guard let url = retryable else { return }
    transcribe(url)
  }

  /// The run failed in a way that trying again might not.
  var canRetry: Bool {
    guard case .failed = phase else { return false }
    return retryable != nil
  }

  /// Closes the result screen. A transcript is kept to open again; anything else is let go.
  func done() {
    isPresented = false
    if transcript == nil, !isTranscribing {
      phase = .idle
      partial = ""
      retryable = nil
    }
  }

  /// Opens the last transcript's screen again.
  func reopen() {
    guard transcript != nil else { return }
    isPresented = true
  }

  /// Puts the finished text on the clipboard, and says so on the button for a moment.
  func copy() {
    guard let text = transcript else { return }
    UIPasteboard.general.string = text
    justCopied = true
    Task { [weak self] in
      try? await Task.sleep(for: .seconds(2))
      self?.justCopied = false
    }
  }

  // MARK: - What the screen shows

  var isTranscribing: Bool {
    if case .transcribing = phase { return true }
    return false
  }

  /// The finished text, when there is some to copy or share.
  var transcript: String? {
    guard case .finished(_, let text) = phase, !text.isEmpty else { return nil }
    return text
  }

  /// There is a transcript to open again from the Dictation screen.
  var canReopen: Bool { transcript != nil && !isPresented }

  var title: String {
    switch phase {
    case .idle, .transcribing: "Transcribing"
    case .finished: "Transcript"
    case .failed: "Couldn't Transcribe"
    }
  }

  var fileName: String? {
    switch phase {
    case .idle: nil
    case .transcribing(let recording), .finished(let recording, _): recording.file
    case .failed(let file, _): file
    }
  }

  private var recording: Recording? {
    switch phase {
    case .transcribing(let recording), .finished(let recording, _): recording
    case .idle, .failed: nil
    }
  }

  /// "31 min, 40 sec".
  var lengthLine: String? { recording.map { Self.length($0.duration) } }

  /// The model that did, or is doing, the work.
  var modelLine: String? {
    guard let model = recording?.model, !model.isEmpty else { return nil }
    return model
  }

  /// "42%", once the engine has said how far it has got.
  var percentLine: String? {
    fraction.map { $0.formatted(.percent.precision(.fractionLength(0))) }
  }

  /// "About 3 min left", once there is an estimate.
  var timeLeftLine: String? { remaining.map(Self.timeLeft) }

  /// The line under the title in the Live Activity iOS shows while the app is away: the time left,
  /// or how far it has got until there is an estimate.
  private var progressDetail: String? {
    if isFinishing { return finishingFraction == nil ? "Finishing" : timeLeftLine ?? "Finishing" }
    return timeLeftLine ?? percentLine.map { "\($0) done" }
  }

  /// The engine has been through all of the audio and is putting the text together. Parakeet joins
  /// its windows and re-decodes the joins after the last one, which it counts (`finishingFraction`)
  /// and the screen shows as a stage of its own; an engine that does not count it shows "Finishing…"
  /// with no bar, since a full bar saying a minute is left would be wrong for as long as it takes.
  var isFinishing: Bool { isTranscribing && (fraction ?? 0) >= 1 }

  var copyTitle: String { justCopied ? "Copied" : "Copy" }
  var copyImage: String { justCopied ? "checkmark" : "doc.on.doc" }

  /// What the text section says when there is no text to show.
  var emptyLine: String? {
    switch phase {
    case .finished(_, let text) where text.isEmpty: "No speech was found in this recording."
    case .failed(_, let reason): reason
    default: nil
    }
  }

  // MARK: - Rules

  /// "4 min, 12 sec": a length as a person reads it.
  nonisolated static func length(_ seconds: TimeInterval) -> String {
    Duration.seconds(seconds.rounded())
      .formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated))
  }

  /// How long is left, from the rate between two readings `elapsed` seconds apart: `nil` until the
  /// run has moved far enough, for long enough, that the rate means something. The first readings
  /// of a run are the least representative, and an estimate that swings is worse than none.
  nonisolated static func remaining(from start: Double, to now: Double, after elapsed: TimeInterval)
    -> TimeInterval?
  {
    let done = now - start
    guard done >= 0.02, elapsed >= 5 else { return nil }
    return elapsed / done * (1 - now)
  }

  /// "About 3 min left", rounded up to the minute; "Less than a minute left" under one.
  nonisolated static func timeLeft(_ seconds: TimeInterval) -> String {
    guard seconds >= 60 else { return "Less than a minute left" }
    let minutes = (seconds / 60).rounded(.up)
    let text = Duration.seconds(minutes * 60)
      .formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    return "About \(text) left"
  }

  nonisolated static let unreadable = "This file has no audio that can be read."

  nonisolated static let stoppedEarly = "Transcription was stopped before it finished."

  nonisolated static let decodeFailed =
    "The model stopped with an error before it finished. Try again, or choose another model on the Dictation screen."

  /// The sentence for a failure, written for the person and not for us.
  nonisolated static func reason(for error: Error) -> String {
    switch error {
    case DictationEngineError.modelNotReady(let name):
      "\(name) isn't downloaded yet. Download it under Models on the Dictation screen."
    case DictationEngineError.unsupported(let why), DictationEngineError.failed(let why):
      why
    case is AudioFileReader.ReadError:
      unreadable
    case DictationEngineError.decodeFailed:
      decodeFailed
    default:
      (error as NSError).localizedDescription
    }
  }
}
