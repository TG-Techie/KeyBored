// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md Appendix A.110 — transcribing an audio file.
//   Apple, AVAudioFile: "reads and writes audio files in their native format ... and provides
//     buffers in the processing format", which is deinterleaved float32 at the file's own rate.
//     https://developer.apple.com/documentation/avfaudio/avaudiofile
//   Apple, AVAudioConverter.downmix: "A Boolean value that indicates whether the framework mixes
//     the channels instead of remapping them." Without it a stereo file loses its right channel.
//     https://developer.apple.com/documentation/avfaudio/avaudioconverter/downmix

import AVFoundation
import Foundation

/// Reads a recording on disk as a run of buffers in the format an engine asks for.
///
/// **It is the file's half of what `AudioCapture` is for the microphone**: something that hands a
/// session buffers in the session's own format. Everything after it — the session, the engine, the
/// text — is the same code a dictation runs. It reads a chunk at a time and hands each buffer on as
/// it is made, so the whole recording is never held twice.
enum AudioFileReader {
  /// The recording's length in seconds, read from its header.
  static func duration(of url: URL) throws -> TimeInterval {
    let file = try AVAudioFile(forReading: url)
    return Double(file.length) / file.fileFormat.sampleRate
  }

  /// Reads the whole of `url`, converted to `format` (the file's own processing format when `nil`),
  /// and hands each buffer to `sink` in order. Each buffer is a fresh one the sink may keep. Stops
  /// with `CancellationError` if the task is cancelled part way.
  ///
  /// Not isolated to any actor, so it runs off the main thread while the screen stays live.
  static func read(
    _ url: URL,
    as format: AVAudioFormat?,
    chunkFrames: AVAudioFrameCount = 16_384,
    into sink: @Sendable (AVAudioPCMBuffer) -> Void,
  ) async throws {
    let file = try AVAudioFile(forReading: url)
    let source = file.processingFormat
    let target = format ?? source

    if target == source {
      while file.framePosition < file.length {
        try Task.checkCancellation()
        guard let buffer = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: chunkFrames) else {
          throw ReadError.noBuffer
        }
        try file.read(into: buffer, frameCount: chunkFrames)
        guard buffer.frameLength > 0 else { return }
        sink(buffer)
      }
      return
    }

    guard let converter = AVAudioConverter(from: source, to: target) else {
      throw ReadError.noConverter
    }
    converter.downmix = true
    let feed = FileFeed(file: file, format: source, chunkFrames: chunkFrames)
    // Room for one input chunk at the target rate, with headroom for the resampler's own delay.
    let ratio = target.sampleRate / source.sampleRate
    let capacity = AVAudioFrameCount((Double(chunkFrames) * ratio).rounded(.up)) + 1024
    while true {
      try Task.checkCancellation()
      guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else {
        throw ReadError.noBuffer
      }
      var error: NSError?
      let status = converter.convert(to: out, error: &error) { _, inputStatus in
        feed.next(inputStatus)
      }
      if let error { throw error }
      if let failure = feed.failure { throw failure }
      if out.frameLength > 0 { sink(out) }
      switch status {
      case .endOfStream: return
      case .error: throw ReadError.conversionFailed
      default: continue
      }
    }
  }

  enum ReadError: Error {
    case noBuffer
    case noConverter
    case conversionFailed
  }

  /// Hands the converter the file one chunk at a time, and says when it has run out. A class
  /// because the converter's input block is `@Sendable` and the file is not: the block runs
  /// synchronously inside `convert`, on the caller's thread, so nothing here is touched from two
  /// places at once, which is what `@unchecked` records.
  private final class FileFeed: @unchecked Sendable {
    private let file: AVAudioFile
    private let format: AVAudioFormat
    private let chunkFrames: AVAudioFrameCount
    private var exhausted = false
    /// A read that failed, kept to throw from the caller, since the block cannot throw.
    private(set) var failure: Error?

    init(file: AVAudioFile, format: AVAudioFormat, chunkFrames: AVAudioFrameCount) {
      self.file = file
      self.format = format
      self.chunkFrames = chunkFrames
    }

    func next(_ status: UnsafeMutablePointer<AVAudioConverterInputStatus>) -> AVAudioBuffer? {
      // Asked for at the end of the file, `AVAudioFile.read` throws rather than returning no frames
      // (measured 2026-11-26, iOS 26.5 simulator: an empty `nilError`), so the end is checked first.
      guard !exhausted, file.framePosition < file.length,
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunkFrames)
      else {
        status.pointee = .endOfStream
        return nil
      }
      do {
        try file.read(into: buffer, frameCount: chunkFrames)
      } catch {
        failure = error
        exhausted = true
        status.pointee = .endOfStream
        return nil
      }
      guard buffer.frameLength > 0 else {
        exhausted = true
        status.pointee = .endOfStream
        return nil
      }
      status.pointee = .haveData
      return buffer
    }
  }
}
