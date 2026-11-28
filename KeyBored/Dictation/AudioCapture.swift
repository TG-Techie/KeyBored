// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md Appendix A.91 — why capture is in the app and not the keyboard.
//   Apple, `AVAudioSession`, `AVAudioEngine`, `AVAudioConverter`.

import AVFoundation
import Foundation

/// Where each captured buffer goes, swappable without stopping the microphone.
///
/// **The tap runs on the audio thread and the destination changes on the main actor**, so the
/// two cannot touch the same variable without a lock: this holds the current destination behind
/// one, so the tap reads it and the recorder swaps it while the microphone stays open. That is
/// what lets a dictation end and the next begin without tearing down capture — the destination
/// goes from the live session to `nil` (discard) and back to a new session — which is the whole
/// mechanism behind keeping the app armed between dictations (SPEC.md A.91). `nil` discards, so a
/// buffer that arrives between dictations is dropped rather than fed to an engine that is gone.
private final class AudioRouter: @unchecked Sendable {
  private let lock = NSLock()
  private var downstream: (@Sendable (AVAudioPCMBuffer) -> Void)?

  func route(to sink: (@Sendable (AVAudioPCMBuffer) -> Void)?) {
    lock.lock()
    downstream = sink
    lock.unlock()
  }

  func receive(_ buffer: AVAudioPCMBuffer) {
    lock.lock()
    let sink = downstream
    lock.unlock()
    sink?(buffer)
  }
}

/// The microphone, as a stream of buffers in the format an engine asked for.
///
/// **Capture lives in the app because the keyboard cannot do it** (A.91: the extension's
/// audio session activates and its IO unit refuses to start). The session category is
/// `.record` so that the app keeps capturing after the person swipes back to the host,
/// together with the `audio` background mode in `Info.plist`; that pairing is what
/// TypeWhisper and Wispr Flow both rely on for "dictation continues once you're back".
///
/// **The tap is installed once and left running while the app is armed.** `start` opens the
/// microphone and feeds every buffer to the `AudioRouter`; `route(to:)` chooses which session
/// hears them, or `nil` to discard between dictations; `stop` tears the whole thing down. Keeping
/// the tap running between dictations is what keeps the app background-alive so the next start
/// needs no URL into the app (SPEC.md A.91).
final class AudioCapture: @unchecked Sendable {
  private let engine = AVAudioEngine()
  private var converter: AVAudioConverter?
  private let router = AudioRouter()
  /// The node the tap is on: the microphone, or on a simulator given a recording, the player that
  /// stands in for it (`SimulatorMicrophone`).
  private var tapped: AVAudioNode?

  /// Chooses where captured buffers go while the microphone stays open: a live session's
  /// `append`, or `nil` to discard them between dictations.
  func route(to sink: (@Sendable (AVAudioPCMBuffer) -> Void)?) {
    router.route(to: sink)
  }

  /// Why `start` could not begin capturing. Thrown so the recorder can report it rather than
  /// the app crashing on an invalid audio graph; the message is shown to the person.
  enum CaptureError: LocalizedError {
    /// The audio session activated but the input route is not up yet, so the input format is
    /// invalid and there is nothing to tap. **This is retryable, not final** — the route settles
    /// a beat after a URL-scheme launch, which is why a hold "sometimes" starts. The recorder
    /// retries `start` on this before giving up; only if it never settles does the person see
    /// `microphoneUnavailable`. dictus-ios defers to `didBecomeActive` and retries for the same
    /// reason; SPEC.md A.91.
    case inputNotReady
    /// The input route never came up across the retries. This is the one the person sees.
    case microphoneUnavailable

    var errorDescription: String? {
      switch self {
      case .inputNotReady, .microphoneUnavailable: "The microphone is not available right now."
      }
    }
  }

  /// Asks for the microphone if it has not been asked for, and answers whether it is
  /// granted. The prompt names this app and uses `NSMicrophoneUsageDescription` from its
  /// `Info.plist`.
  static func requestPermission() async -> Bool {
    switch AVAudioApplication.shared.recordPermission {
    case .granted: return true
    case .denied: return false
    default: return await AVAudioApplication.requestRecordPermission()
    }
  }

  /// Starts the microphone and hands each buffer, converted to `format`, to whatever `route(to:)`
  /// has selected — nothing until a session is routed in, so the first buffers between arming and
  /// the first dictation are discarded rather than lost to an engine that is not there.
  ///
  /// The tap runs on the audio thread; the routed sink is called there and must not block, which
  /// is why it is a synchronous closure the recorder bridges into its session's async `append`
  /// with a task. `format` is fixed for the life of this capture, so a change of engine or model
  /// disarms and re-arms rather than re-formatting a running tap.
  func start(format: AVAudioFormat?) throws {
    #if targetEnvironment(simulator)
      if let recording = SimulatorMicrophone.recording {
        return try startPlaying(recording, format: format)
      }
    #endif
    let session = AVAudioSession.sharedInstance()
    // Set the category once, not on every start. iOS charges a latency penalty for changing it
    // mid-use and refuses the change outright from the background (forum thread 727129); the
    // recorder defers the start until the app is active, so re-activating is safe while a
    // redundant re-set is merely wasteful. Reading the session's own state is the guard, so the
    // category cannot be set twice. dictus-ios; SPEC.md A.91.
    if session.category != .record || session.mode != .measurement {
      try session.setCategory(.record, mode: .measurement, options: [])
    }
    try session.setActive(true)

    let input = engine.inputNode
    let source = input.outputFormat(forBus: 0)
    // The input node's format is only valid once the session actually holds the microphone.
    // If `setActive(true)` returned but the input route is not established — which is what a
    // simulator with no audio input shows, and what a device can show if capture starts a hair
    // before the route settles — `source` is 0 Hz / 0 channels, and `installTap` with it does
    // not throw: it raises an uncaught `com.apple.coreaudio.avfaudio` exception
    // (`IsFormatSampleRateAndChannelCountValid`) that terminates the app. So the app opened on
    // a hold and then vanished, with no error to show. Throwing `inputNotReady` instead lets the
    // recorder retry while the route settles (`startCapture`), and surface a failure only if it
    // never does — which is why a hold that "sometimes" started now starts. Measured on the
    // iPhone 17 Pro simulator, 2026-09-13; SPEC.md A.91.
    guard source.sampleRate > 0, source.channelCount > 0 else {
      throw CaptureError.inputNotReady
    }
    try tap(input, source: source, format: format)
    engine.prepare()
    try engine.start()
  }

  /// Converts what `node` puts out to `format` and hands it to the router, on the audio thread.
  private func tap(_ node: AVAudioNode, source: AVAudioFormat, format: AVAudioFormat?) throws {
    let target = format ?? source
    converter = source == target ? nil : AVAudioConverter(from: source, to: target)
    let converter = self.converter
    tapped = node

    let router = self.router
    node.installTap(onBus: 0, bufferSize: 4096, format: source) { buffer, _ in
      guard let converter else {
        router.receive(buffer)
        return
      }
      let ratio = target.sampleRate / source.sampleRate
      let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up))
      guard let converted = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity)
      else { return }
      var consumed = false
      var error: NSError?
      converter.convert(to: converted, error: &error) { _, status in
        if consumed {
          status.pointee = .noDataNow
          return nil
        }
        consumed = true
        status.pointee = .haveData
        return buffer
      }
      guard error == nil, converted.frameLength > 0 else { return }
      router.receive(converted)
    }
  }

  func stop() {
    router.route(to: nil)
    tapped?.removeTap(onBus: 0)
    tapped = nil
    engine.stop()
    converter = nil
    try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
  }
}

#if targetEnvironment(simulator)
  /// **A microphone for the simulator, which this Mac cannot give it.** The Mac the project is built
  /// on has no audio input (`system_profiler SPAudioDataType` lists speakers only, 2026-11-27), so on
  /// the simulator the microphone never opens, and with it the Live Activity, a dictation, and every
  /// state of both keyboards' dictation strips could not be seen. Given a recording, the
  /// app plays it, looped, into the same tap the microphone feeds, through the rest of the real path:
  /// the armed heartbeat, the requests, the Live Activity, the keyboards. Compiled out of every
  /// device build.
  ///
  /// Set by the person running the simulator, never by the app, in the preferences inside the app's
  /// container. Written to the bare domain (`defaults write com.tg-techie.app.keybored ...`) it does
  /// not reach the app: measured 2026-11-27 with `dictation.engine`, which the app went on ignoring.
  ///
  ///     C=$(xcrun simctl get_app_container booted com.tg-techie.app.keybored data)
  ///     xcrun simctl spawn booted defaults write "$C/Library/Preferences/com.tg-techie.app.keybored" \
  ///       simulator.microphoneRecording "$C/tmp/speech.m4a"
  ///
  /// What it does not stand in for: the device's audio session (it plays, silently, rather than
  /// records, which is what keeps a simulator app running in the background), the orange
  /// microphone indicator, interruptions, and anything about real speech.
  enum SimulatorMicrophone {
    static let recordingKey = "simulator.microphoneRecording"

    static var recording: URL? {
      guard let path = UserDefaults.standard.string(forKey: recordingKey), !path.isEmpty else {
        return nil
      }
      return URL(fileURLWithPath: path)
    }
  }

  extension AudioCapture {
    fileprivate func startPlaying(_ recording: URL, format: AVAudioFormat?) throws {
      let session = AVAudioSession.sharedInstance()
      try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
      try session.setActive(true)
      let file = try AVAudioFile(forReading: recording)
      guard
        let buffer = AVAudioPCMBuffer(
          pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))
      else { throw CaptureError.microphoneUnavailable }
      try file.read(into: buffer)
      let player = AVAudioPlayerNode()
      engine.attach(player)
      engine.connect(player, to: engine.mainMixerNode, format: file.processingFormat)
      // Heard by the tap, not the room.
      engine.mainMixerNode.outputVolume = 0
      try tap(player, source: file.processingFormat, format: format)
      engine.prepare()
      try engine.start()
      player.scheduleBuffer(buffer, at: nil, options: .loops)
      player.play()
    }
  }
#endif
