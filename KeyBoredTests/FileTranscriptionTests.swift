// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md Appendix A.110 — transcribing an audio file.
//
// No model runs here. The real engines on a real file are in WhisperPipelineTests and
// ParakeetPipelineTests, skipped in the fast loop like the rest of those suites.

import AVFoundation
import FluidAudio
import Foundation
import Testing

@testable import KeyBored

/// A WAV in the test's temporary directory: `seconds` of a 440 Hz tone at `rate`, on the right
/// channel only when `channels` is 2, so a reader that remaps rather than mixes reads silence.
func writeTone(seconds: Double, rate: Double = 44_100, channels: AVAudioChannelCount = 2) throws -> URL {
  let url = FileManager.default.temporaryDirectory
    .appendingPathComponent("tone-\(UUID().uuidString).wav")
  let format = try #require(
    AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: channels, interleaved: false))
  let frames = AVAudioFrameCount(seconds * rate)
  let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
  buffer.frameLength = frames
  let toned = Int(channels) - 1
  for i in 0..<Int(frames) {
    for channel in 0..<Int(channels) {
      buffer.floatChannelData![channel][i] =
        channel == toned ? 0.5 * sin(2 * .pi * 440 * Float(i) / Float(rate)) : 0
    }
  }
  let file = try AVAudioFile(forWriting: url, settings: format.settings)
  try file.write(from: buffer)
  return url
}

/// Collects what a reader hands on. The sink is `@Sendable`, so the frames are counted under a lock.
private final class Collected: @unchecked Sendable {
  private let lock = NSLock()
  private var samples: [Float] = []
  private var formats: [AVAudioFormat] = []

  func take(_ buffer: AVAudioPCMBuffer) {
    let chunk = Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
    lock.withLock {
      samples.append(contentsOf: chunk)
      formats.append(buffer.format)
    }
  }
  var count: Int { lock.withLock { samples.count } }
  var rms: Float {
    lock.withLock { samples.isEmpty ? 0 : (samples.map { $0 * $0 }.reduce(0, +) / Float(samples.count)).squareRoot() }
  }
  var allFormats: [AVAudioFormat] { lock.withLock { formats } }
}

private let sixteenKMono = AVAudioFormat(
  commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!

@Suite
struct AudioFileReaderTests {
  /// **A stereo file at 44.1 kHz reaches an engine as 16 kHz mono, with both channels in it.** The
  /// tone is on the right channel only, so a converter left to remap channels would hand on the
  /// silent left one and the RMS would be zero.
  @Test func aStereoFileIsResampledAndMixedDownToTheEnginesFormat() async throws {
    let url = try writeTone(seconds: 1)
    let collected = Collected()
    try await AudioFileReader.read(url, as: sixteenKMono) { collected.take($0) }
    #expect(abs(collected.count - 16_000) < 400, "16 kHz frames for one second: \(collected.count)")
    #expect(collected.rms > 0.05, "the right channel was dropped: rms \(collected.rms)")
    #expect(collected.allFormats.allSatisfy { $0 == sixteenKMono })
  }

  /// With no format asked for, the file is handed on in its own processing format, every frame.
  @Test func withNoFormatEveryFrameComesThroughAsIs() async throws {
    let url = try writeTone(seconds: 0.5, rate: 16_000, channels: 1)
    let collected = Collected()
    try await AudioFileReader.read(url, as: nil) { collected.take($0) }
    #expect(collected.count == 8_000)
  }

  @Test func theDurationIsReadFromTheHeader() throws {
    let url = try writeTone(seconds: 1.5)
    #expect(abs(try AudioFileReader.duration(of: url) - 1.5) < 0.01)
  }

  @Test func aFileWithNoAudioIsRefused() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("not-audio-\(UUID()).m4a")
    try Data("not audio".utf8).write(to: url)
    #expect(throws: (any Error).self) { try AudioFileReader.duration(of: url) }
    await #expect(throws: (any Error).self) {
      try await AudioFileReader.read(url, as: sixteenKMono) { _ in }
    }
  }
}

@Suite
struct FileSessionTests {
  /// **A file is decoded once.** With no preview interval the block engines' session decodes only at
  /// `finish`, so a long recording is not decoded a second time part way through. SPEC.md A.110.
  @Test func aSessionWithNoIntervalDecodesOnlyAtFinish() async throws {
    let calls = Counter()
    let session = ChunkedDictationSession(input: .file) { samples, _, _ in
      calls.increment()
      return [DecodedSegment(text: "\(samples.count) samples", start: 0, end: 1)]
    }
    for _ in 0..<10 {
      session.append(try #require(WhisperPipelineTests.buffer([Float](repeating: 0.1, count: 1_600))))
    }
    try await Task.sleep(for: .milliseconds(300))
    #expect(calls.value == 0, "a decode ran before finish")
    let text = try await session.finish()
    #expect(calls.value == 1)
    #expect(text == "16000 samples")
  }

  /// **The final decode's progress reaches `progress`, and the stream ends with the session**, so a
  /// file's progress bar can follow it and its reader is not left waiting.
  @Test func theFinalDecodesProgressReachesTheSession() async throws {
    let session = ChunkedDictationSession(input: .file) { _, _, progress in
      progress(.reached(2.5))
      return [DecodedSegment(text: "done", start: 0, end: 5)]
    }
    session.append(try #require(WhisperPipelineTests.buffer([Float](repeating: 0.1, count: 1_600))))
    _ = try await session.finish()
    var readings: [DecodeProgress] = []
    for await reading in session.progress { readings.append(reading) }
    #expect(readings == [.reached(2.5)])
  }

  /// **A final decode that fails, with nothing previewed before it, is a failure and not an empty
  /// transcript.** A file has no previews, so empty text here would say the recording has no speech.
  @Test func aFailedFinalDecodeWithNothingKeptThrows() async throws {
    struct Broke: Error {}
    let session = ChunkedDictationSession(input: .file) { _, _, _ in throw Broke() }
    session.append(try #require(WhisperPipelineTests.buffer([Float](repeating: 0.1, count: 1_600))))
    await #expect {
      _ = try await session.finish()
    } throws: { error in
      guard case DictationEngineError.decodeFailed(let inner) = error else { return false }
      return inner is Broke
    }
  }

  /// A cancelled final decode is a cancellation, which the file screen treats as already handled,
  /// not as a failure to report.
  @Test func aCancelledFinalDecodeStaysACancellation() async throws {
    let session = ChunkedDictationSession(input: .file) { _, _, _ in throw CancellationError() }
    session.append(try #require(WhisperPipelineTests.buffer([Float](repeating: 0.1, count: 1_600))))
    await #expect(throws: CancellationError.self) { _ = try await session.finish() }
  }
}

@Suite
struct ParagraphTests {
  private func segment(_ text: String, _ start: TimeInterval, _ end: TimeInterval) -> DecodedSegment {
    DecodedSegment(text: text, start: start, end: end)
  }

  /// **A paragraph ends where the speaker paused after a sentence**, and nowhere else: a short pause
  /// after a sentence, or a long one inside a sentence, keeps the paragraph going.
  @Test func aParagraphEndsAtALongPauseAfterASentence() {
    let twenty = Array(repeating: "word", count: 19).joined(separator: " ") + " thought."
    let text = Paragraphs.text(of: [
      segment(twenty, 0, 2),
      segment("Still the first.", 2.4, 4),
      segment("And then", 4.5, 7),
      segment("more of it.", 9.5, 11),
      segment("A new one.", 13, 14),
    ])
    #expect(text == "\(twenty) Still the first. And then more of it.\n\nA new one.")
  }

  /// A short reply between two pauses joins what follows it rather than standing alone.
  @Test func aShortReplyIsNotAParagraphOfItsOwn() {
    let twenty = Array(repeating: "word", count: 19).joined(separator: " ") + " thought."
    let text = Paragraphs.text(of: [
      segment(twenty, 0, 5),
      segment("Yes.", 8, 8.5),
      segment("And the next thing.", 11, 12),
    ])
    #expect(text == "\(twenty)\n\nYes. And the next thing.")
  }

  /// A long stretch with no pause is still broken, at the first sentence end past the limit, so a
  /// minute of steady talk is not a page with no break.
  @Test func aRunOnParagraphEndsAtTheNextSentence() {
    let sentence = Array(repeating: "word", count: 60).joined(separator: " ") + "."
    let segments = (0..<3).map { segment(sentence, TimeInterval($0) * 20, TimeInterval($0) * 20 + 20) }
    let paragraphs = Paragraphs.text(of: segments).components(separatedBy: "\n\n")
    #expect(paragraphs.count == 2, "120 words in two sentences, then a third: one break")
  }

  /// What is not speech is left out, and the pause across it counts from the speech either side.
  @Test func nonSpeechIsLeftOutAndThePauseSpansIt() {
    let text = Paragraphs.text(of: [
      segment("Before.", 0, 1),
      segment("[BLANK_AUDIO]", 1, 1.4),
      segment("After.", 1.6, 2),
    ])
    #expect(text == "Before. After.")
  }

  @Test func aSentenceEndsAtItsStopPastAnyClosingQuote() {
    #expect(Paragraphs.endsSentence("He said \u{201C}no.\u{201D}"))
    #expect(Paragraphs.endsSentence("Really?"))
    #expect(!Paragraphs.endsSentence("and then,"))
    #expect(!Paragraphs.endsSentence(""))
  }

  /// Parakeet's words are grouped into sentences, each spanning its words, so a file's pauses can be
  /// seen between them; trailing words with no stop are a sentence of their own.
  @Test func parakeetsWordsAreGroupedIntoSentences() {
    let sentences = ParakeetEngine.sentences(from: [
      segment("Hello", 0, 0.4), segment("there.", 0.5, 0.9),
      segment("How", 2.5, 2.7), segment("are", 2.8, 2.9), segment("you?", 3, 3.3),
      segment("And", 4, 4.2),
    ])
    #expect(sentences == [
      segment("Hello there.", 0, 0.9),
      segment("How are you?", 2.5, 3.3),
      segment("And", 4, 4.2),
    ])
  }

  /// A dictation is never broken into paragraphs: it goes into a field someone is writing in.
  @Test func onlyAFileIsLaidOutInParagraphs() {
    #expect(DictationInput.file.breaksIntoParagraphs)
    #expect(!DictationInput.microphone.breaksIntoParagraphs)
  }
}

@Suite
struct FileProgressTests {
  /// No estimate from a run that has barely moved, or has not run for long: the first readings are
  /// the least representative, and an estimate that swings is worse than none.
  @Test func anEstimateWaitsForEnoughOfTheRun() {
    #expect(FileTranscriber.remaining(from: 0, to: 0.01, after: 60) == nil)
    #expect(FileTranscriber.remaining(from: 0, to: 0.5, after: 2) == nil)
  }

  /// A quarter of the recording in 30 seconds leaves three quarters, at the same rate: 90 seconds.
  @Test func theEstimateIsTheRestAtTheRateSoFar() throws {
    let left = try #require(FileTranscriber.remaining(from: 0.25, to: 0.5, after: 30))
    #expect(abs(left - 60) < 0.001)
  }

  /// **Parakeet's seams are a stage of their own.** FluidAudio's window fractions are a point in
  /// the recording, the last within a window of the end read as the end; its seam probes are the
  /// finishing stage, counted as they are.
  @Test func parakeetsReadingsAreTheDecodeAndThenItsSeams() {
    let window = TimeInterval(ASRConstants.maxModelSamples) / 16000
    #expect(ParakeetEngine.reading(.windows(0.5), end: 600) == .reached(300))
    #expect(ParakeetEngine.reading(.windows(1 - window / 600 / 2), end: 600) == .reached(600))
    #expect(
      ParakeetEngine.reading(.seamRepair(done: 3, of: 32), end: 600)
        == .finishing(done: 3, of: 32))
  }

  @Test func timeLeftRoundsUpToTheMinute() {
    #expect(FileTranscriber.timeLeft(20) == "Less than a minute left")
    #expect(FileTranscriber.timeLeft(61) == "About 2 min left")
    #expect(FileTranscriber.timeLeft(3_600 + 300) == "About 1 hr, 5 min left")
  }
}

final class Counter: @unchecked Sendable {
  private let lock = NSLock()
  private var count = 0
  func increment() { lock.withLock { count += 1 } }
  var value: Int { lock.withLock { count } }
}

/// An engine that hears a file and answers with how much of it arrived, and records how its session
/// was opened. `ready` false makes its one model not downloaded.
private final class FileEngine: DictationEngine, @unchecked Sendable {
  let id = "file-test"
  let displayName = "File Test"
  let models = [DictationModel(id: "file-test-model", displayName: "Test Model", detail: "test")]
  let ready: Bool
  /// What the decode reports as it goes, a tenth of a second apart so each is read before the next.
  let readings: [DecodeProgress]
  /// How many of the first decodes throw, as a model that fails part way does.
  private var failuresLeft: Int
  private let lock = NSLock()
  private var inputs: [DictationInput] = []
  var openedWith: [DictationInput] { lock.withLock { inputs } }

  init(ready: Bool, failing: Int = 0, readings: [DecodeProgress] = []) {
    self.ready = ready
    self.readings = readings
    failuresLeft = failing
  }

  struct ModelBroke: Error {}

  func availability(of model: DictationModel) async -> DictationModelAvailability {
    ready ? .ready : .notDownloaded
  }
  func prepare(_ model: DictationModel, progress: @escaping @Sendable (Double) -> Void) async throws {}
  func load(_ model: DictationModel, part: @escaping @Sendable (String) -> Void) async throws {}
  func isLoaded(_ model: DictationModel) async -> Bool { true }
  func preferredFormat(for model: DictationModel) async -> AVAudioFormat? { sixteenKMono }
  func makeSession(model: DictationModel, input: DictationInput) async throws
    -> any DictationSession
  {
    let fails = lock.withLock { () -> Bool in
      inputs.append(input)
      defer { failuresLeft -= 1 }
      return failuresLeft > 0
    }
    let readings = readings
    return ChunkedDictationSession(input: .file) { samples, _, progress in
      if fails { throw ModelBroke() }
      for reading in readings {
        progress(reading)
        try await Task.sleep(for: .milliseconds(100))
      }
      return [DecodedSegment(text: "heard \(samples.count / 1_000) thousand", start: 0, end: 1)]
    }
  }
}

@MainActor
@Suite
struct FileTranscriberTests {
  /// The whole path with a stand-in engine: the file is read in the engine's format, the session is
  /// opened as a file, and its text is the result. Two seconds at 16 kHz is 32 thousand samples.
  @Test func aFileIsTranscribedOnTheSelectedModel() async throws {
    let engine = FileEngine(ready: true)
    let files = FileTranscriber(recorder: DictationRecorder(engines: [engine], requestMicrophone: { true }))
    files.transcribe(try writeTone(seconds: 2))
    #expect(files.isPresented)
    await files.jobForTesting?.value
    #expect(engine.openedWith == [.file])
    #expect(files.transcript == "heard 32 thousand")
    #expect(files.title == "Transcript")
  }

  /// A model not yet downloaded is a sentence that says where to get it, not an error code.
  @Test func aModelNotDownloadedSaysWhereToGetIt() async throws {
    let files = FileTranscriber(
      recorder: DictationRecorder(engines: [FileEngine(ready: false)], requestMicrophone: { true }))
    files.transcribe(try writeTone(seconds: 1))
    await files.jobForTesting?.value
    #expect(files.transcript == nil)
    #expect(files.emptyLine == "Test Model isn't downloaded yet. Download it under Models on the Dictation screen.")
  }

  @Test func aFileWithNoAudioSaysSo() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("not-audio-\(UUID()).m4a")
    try Data("not audio".utf8).write(to: url)
    let files = FileTranscriber(
      recorder: DictationRecorder(engines: [FileEngine(ready: true)], requestMicrophone: { true }))
    files.transcribe(url)
    await files.jobForTesting?.value
    #expect(files.emptyLine == FileTranscriber.unreadable)
  }

  /// Only a file URL is a recording; the dictation URL the keyboard opens the app with is not.
  @Test func onlyAFileURLIsOpenedAsARecording() throws {
    let files = FileTranscriber(
      recorder: DictationRecorder(engines: [FileEngine(ready: true)], requestMicrophone: { true }))
    #expect(!files.open(try #require(URL(string: "borekey://dictate?session=x"))))
    #expect(!files.isPresented)
    files.cancel()
  }

  /// **Done closes the screen and keeps the transcript**, so closing it does not throw away minutes of
  /// work: it opens again from the Dictation screen, and the next file replaces it.
  @Test func doneKeepsTheTranscriptToOpenAgain() async throws {
    let files = FileTranscriber(
      recorder: DictationRecorder(engines: [FileEngine(ready: true)], requestMicrophone: { true }))
    files.transcribe(try writeTone(seconds: 1))
    await files.jobForTesting?.value
    files.done()
    #expect(!files.isPresented)
    #expect(files.canReopen)
    files.reopen()
    #expect(files.isPresented)
    #expect(files.transcript == "heard 16 thousand")

    files.transcribe(try writeTone(seconds: 2))
    await files.jobForTesting?.value
    #expect(files.transcript == "heard 32 thousand")
  }

  /// **A model that throws part way says so, and offers to try again**, rather than reporting a
  /// recording with no speech in it. Try Again runs the same file.
  @Test func aModelThatFailsSaysSoAndCanTryAgain() async throws {
    let files = FileTranscriber(
      recorder: DictationRecorder(engines: [FileEngine(ready: true, failing: 1)], requestMicrophone: { true }))
    files.transcribe(try writeTone(seconds: 2))
    await files.jobForTesting?.value
    #expect(files.transcript == nil)
    #expect(files.emptyLine == FileTranscriber.decodeFailed)
    #expect(files.title == "Couldn't Transcribe")
    #expect(files.canRetry)

    files.retry()
    await files.jobForTesting?.value
    #expect(files.transcript == "heard 32 thousand")
    #expect(!files.canRetry)
  }

  /// A file with no audio would fail the same way again, so it offers no retry.
  @Test func aFileWithNoAudioOffersNoRetry() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("not-audio-\(UUID()).m4a")
    try Data("not audio".utf8).write(to: url)
    let files = FileTranscriber(
      recorder: DictationRecorder(engines: [FileEngine(ready: true)], requestMicrophone: { true }))
    files.transcribe(url)
    await files.jobForTesting?.value
    #expect(!files.canRetry)
  }

  /// A failure has nothing worth opening again, so Done lets it go.
  @Test func doneLetsAFailureGo() async throws {
    let files = FileTranscriber(
      recorder: DictationRecorder(engines: [FileEngine(ready: false)], requestMicrophone: { true }))
    files.transcribe(try writeTone(seconds: 1))
    await files.jobForTesting?.value
    files.done()
    #expect(files.phase == .idle)
    #expect(!files.canReopen)
  }

  /// **Finishing is a stage of its own, after the whole decode.** Its count fills the finishing bar
  /// while the decode's stays full, and a reading of the decode arriving after it is not a step
  /// back.
  @Test func finishingIsCountedAfterTheDecode() async throws {
    let engine = FileEngine(
      ready: true,
      readings: [.reached(1), .reached(2), .finishing(done: 0, of: 4), .finishing(done: 1, of: 4), .reached(1)])
    let files = FileTranscriber(recorder: DictationRecorder(engines: [engine], requestMicrophone: { true }))
    files.transcribe(try writeTone(seconds: 2))
    await files.jobForTesting?.value
    #expect(files.fraction == 1)
    #expect(files.finishingFraction == 0.25)
  }

  /// The length and the model are two rows, not one sentence.
  @Test func lengthAndModelAreSeparateLines() async throws {
    let files = FileTranscriber(
      recorder: DictationRecorder(engines: [FileEngine(ready: true)], requestMicrophone: { true }))
    files.transcribe(try writeTone(seconds: 2))
    await files.jobForTesting?.value
    #expect(files.lengthLine == "2 sec")
    #expect(files.modelLine == "Test Model")
  }
}

@Suite
struct ContinuedWorkActivityTests {
  private typealias State = ContinuedWorkActivityAttributes.ContentState

  /// While the app runs, the activity shows the work's own line and offers Stop.
  @Test func runningWorkShowsItsLine() {
    let reading = ContinuedWorkActivityReading(
      title: "Transcribing Interview", state: State(fraction: 0.4, subtitle: "About 3 min left"),
      isStale: false)
    #expect(reading.line == "About 3 min left")
    #expect(reading.percent == "40%")
    #expect(reading.offersStop)
  }

  /// **Once the app has stopped refreshing it, the activity says the work is paused**, not a time
  /// left that is no longer counting down: iOS has suspended the app with the work inside it.
  @Test func staleWorkReadsAsPaused() {
    let reading = ContinuedWorkActivityReading(
      title: "Transcribing Interview", state: State(fraction: 0.4, subtitle: "About 3 min left"),
      isStale: true)
    #expect(reading.line == ContinuedWorkActivityReading.pausedLine)
    #expect(reading.fraction == 0.4)
  }

  /// Finished work says so and offers nothing to stop, stale or not.
  @Test func doneWorkSaysSo() {
    let reading = ContinuedWorkActivityReading(
      title: "Transcribing Interview", state: State(fraction: 1, subtitle: "", isDone: true),
      isStale: true)
    #expect(reading.line == ContinuedWorkActivityReading.doneLine)
    #expect(!reading.offersStop)
  }

  /// Only a whole percent more, or a new line, is sent: progress arrives far more often than the
  /// activity needs redrawing.
  @Test func onlyAVisibleChangeIsSent() {
    let shown = State(fraction: 0.401, subtitle: "About 3 min left")
    #expect(!ContinuedWorkActivity.changed(from: shown, to: State(fraction: 0.409, subtitle: "About 3 min left")))
    #expect(ContinuedWorkActivity.changed(from: shown, to: State(fraction: 0.41, subtitle: "About 3 min left")))
    #expect(ContinuedWorkActivity.changed(from: shown, to: State(fraction: 0.401, subtitle: "About 2 min left")))
  }
}
