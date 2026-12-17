// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md Appendix A.91 — the dictation trial and the iOS state cases.
//   Shared/Dictation/DictationHandoff.swift — the two files this reads and writes.
//   TypeWhisper iOS documentation, read 2026-09-11: "TypeWhisper opens and starts a
//   keyboard recording" and "The main app finishes transcription and the keyboard inserts
//   the result". This is the app's side of that, with the result handed over as it grows.

import AVFoundation
import Foundation
import Observation
import UIKit
import os

/// The app's half of a dictation: opened by the keyboard's URL, it captures the
/// microphone, runs the chosen engine, writes every change of the transcript into the
/// container, and stops when the keyboard asks or the person taps Stop here.
///
/// **One object, one dictation at a time, and every state a screen can show is a
/// property here.** The engine and model come from the catalogue below; the keyboard
/// never learns which, and this never learns which key started it.
@MainActor
@Observable
final class DictationRecorder {
  /// The session's own lifecycle, and only that. A prerequisite that stops a dictation from
  /// starting — the microphone, the model, the engine — is not a `Status`: it is computed
  /// live from the thing itself in `restingState()`, so a screen can never show a stale
  /// "needs the microphone" after the microphone has been turned on. `state` is what a screen
  /// reads; this is one of its inputs.
  enum Status: Equatable {
    case idle
    case preparing
    case listening
    case finishing
    case failed(String)
  }

  /// Whether the microphone has been granted, asked for when the trial is switched on and
  /// shown on both the settings screen and the live screen, so the first hold never waits
  /// on a prompt. Permission belongs in setup.
  enum MicAuthorization: Equatable {
    case notDetermined
    case granted
    case denied
  }

  /// **The whole of what any screen shows about dictation, as one value.** The settings
  /// screen, the live screen and the Setup section all render from this and nothing else, so
  /// two rows can never disagree — the incoherence reported on 2026-09-12 was three
  /// screens each reading `status`, `micAuthorization`, `availability` and Full Access on
  /// their own and drawing combinations that could not all be true at once. `Status` remains
  /// the session's own lifecycle; `state` folds it together with the prerequisites into the
  /// single reading a person sees. The state model exists so that only coherent states can be
  /// modelled.
  ///
  /// **Dictate by Holding Return is not a state of dictation.** It is the typing keyboard's way in,
  /// and the voice keyboard dictates whatever it says, so a dictation the voice keyboard is running
  /// reads as that dictation. Until 2026-11-27 this had an `off` case for the switch, and the live
  /// screen drew a running dictation as a blank Status row with the switch's footer and no switch.
  /// The Dictation screen, which has the switch, decides what to show beside it.
  enum DictationState: Equatable {
    /// A dictation cannot start until this is resolved. Every blocker
    /// names its own fix, so no state is a dead end a person cannot act on.
    case blocked(Blocker)
    /// On, every prerequisite met, not dictating. A hold will start straight into capture.
    case ready
    case preparing
    case listening
    case finishing
    /// Capture or transcription failed after a dictation had started. Distinct from a
    /// `blocked` prerequisite, which stopped one from starting.
    case failed(String)
  }

  /// Why a dictation cannot start, in the order the start path meets them, each with the one
  /// action that clears it. **`fullAccessOff` is first because it is the one the keyboard
  /// cannot get past silently**: without Full Access the hold in the host does nothing and
  /// says nothing (`DictationClient.begin`), so the app is where that is made visible.
  enum Blocker: Equatable {
    /// The keyboard has not reported Full Access, so it cannot open this app on a hold or
    /// write the stop request: no keyboard of the app's has reported it (`KeyboardSetup`).
    case fullAccessOff
    case microphoneNotAsked
    case microphoneDenied
    /// A known model that is simply not on the device yet; the fix is a download.
    case modelNotDownloaded(DictationModel)
    case modelDownloading(DictationModel, Double)
    /// No engine, or no model this device can run: a state the person cannot resolve here,
    /// so it reports rather than offers an action. The string is for the screen.
    case unavailable(String)
  }

  private(set) var status: Status = .idle
  private(set) var micAuthorization: MicAuthorization = .notDetermined

  /// The single reading every dictation screen renders. `Status` is the session lifecycle;
  /// this folds it together with Full Access, the microphone and the model so that what a person
  /// sees is one coherent value rather than four independent ones.
  var state: DictationState {
    switch status {
    case .preparing: return .preparing
    case .listening: return .listening
    case .finishing: return .finishing
    case .failed(let why): return .failed(why)
    case .idle: return restingState()
    }
  }

  /// What the state is when no dictation is running: the first unmet prerequisite, or
  /// `ready`. The order is the order the start path checks them, so the screen at rest names
  /// the same thing a hold would stop on.
  private func restingState() -> DictationState {
    guard KeyboardSetup.current.anyHasFullAccess else { return .blocked(.fullAccessOff) }
    switch micAuthorization {
    case .notDetermined: return .blocked(.microphoneNotAsked)
    case .denied: return .blocked(.microphoneDenied)
    case .granted: break
    }
    guard selectedEngine != nil else {
      return .blocked(.unavailable("Dictation is not available on this device."))
    }
    guard let model = selectedModel else {
      return .blocked(.unavailable("No speech model is available on this device."))
    }
    return blockerState(for: model)
  }

  private func blockerState(for model: DictationModel) -> DictationState {
    switch availability[model] {
    case .ready: return .ready
    default: return .blocked(blockerForModel(model))
    }
  }

  private func blockerForModel(_ model: DictationModel) -> Blocker {
    switch availability[model] {
    case .downloading(let fraction): return .modelDownloading(model, fraction)
    case .unsupported(let why): return .unavailable(why)
    default: return .modelNotDownloaded(model)
    }
  }

  /// Raised when the keyboard opens the app for a dictation, so the app presents the live
  /// screen over whatever it was showing. Before this, `handle` ran the whole start path
  /// behind the settings list and a device saw the app open and nothing else. SPEC.md A.91.
  var isPresentingLiveDictation = false
  /// The current session's text, for this app's own screen. The keyboard reads the same
  /// strings from the container.
  private(set) var settled = ""
  private(set) var volatile = ""
  private(set) var session: UUID?

  /// Which model is loaded in memory right now, or `nil`. The coordinator holds this so a start
  /// can tell warm (this equals the selected model, load returns at once) from cold (a load the
  /// person sees). RAM is a state the coordinator owns, alongside model-on-disk (`availability`)
  /// and capture (`status`).
  private(set) var loadedModelID: String?

  /// Whether the selected model is being read into memory right now — the preload at launch, or a
  /// cold start's load before capture. It is the model rung's loading state, which is meant
  /// to be prominent rather than a footer. Read off the loads rather than set
  /// around them: it is true while something is waiting for the selected model, so a load that
  /// outlived its limit, which nothing waits for, is the failure line and not a spinner.
  var isLoadingModel: Bool {
    guard let id = selectedModel?.id, loadedModelID != id, let load = loads[id] else { return false }
    return load.waiting > 0
  }

  /// The loads running now, by model id. **One per model, however many ask**: launch, each
  /// foreground, and a hold all land on the same one. A load is never given up, because nothing can
  /// end it; it is only no longer waited for (SPEC.md A.104).
  private var loads: [String: ModelLoad] = [:]

  /// Every load since launch: when it began and in what app state, each part as it began, how it
  /// ended, the app going to the background or coming back while one ran, and a wait given up on.
  /// For Copy Diagnostics: a load that never returns names the part it stopped in, and whether the
  /// app was put away under it (SPEC.md A.113).
  let loadTrail = CallTrail(keeping: 30)

  /// The app's state as UIKit has it, for a load's line in `loadTrail`.
  private static var appStateLabel: String {
    switch UIApplication.shared.applicationState {
    case .active: "active"
    case .inactive: "inactive"
    case .background: "background"
    @unknown default: "unknown"
    }
  }

  /// One load. A reference, so that whoever waits on it counts itself out of the load it waited on
  /// and not out of whichever one the model has now.
  @MainActor @Observable
  fileprivate final class ModelLoad {
    var waiting = 0
    /// The model was released while it was still loading, so it is let go of when it lands unless
    /// something asks for it again first.
    var isUnwanted = false
    @ObservationIgnored private(set) var task: Task<Void, any Error>!

    init(_ work: @escaping @MainActor (ModelLoad) async throws -> Void) {
      task = Task { try await work(self) }
    }
  }

  /// The one dictation state every surface draws (SPEC.md A.100), from the app's side: the same value
  /// both keyboards read off the container and the Live Activity shows.
  var dictationStatus: DictationStatus {
    let model = selectedModel?.displayName
    let dictation: DictationStatus.Dictation? =
      switch status {
      case .idle: nil
      case .preparing: .starting
      case .listening: isPaused ? .paused(model: model) : .live(model: model)
      case .finishing: .stopping
      case .failed(let reason): .failed(reason)
      }
    return DictationStatus(microphone: isArmed ? .on : .off, dictation: dictation)
  }

  /// Whether the selected model is in memory: the outer rung, which the mic and a dictation sit in.
  var isModelResident: Bool { loadedModelID != nil && loadedModelID == selectedModel?.id }

  /// Whether Load Model has anything to do: the model is on this device and not in memory.
  var canLoadModel: Bool {
    guard let selectedModel else { return false }
    return availability[selectedModel] == .ready && !isModelResident && !isLoadingModel
  }

  /// Whether a dictation failed and can be started over.
  var canTryAgain: Bool {
    if case .failed = state { return session != nil }
    return false
  }

  /// Whether Turn On Microphone has anything to do. `keeping` is the Keep Microphone On setting,
  /// without which the microphone would be released as the person left the app (`disarmOnBackground`).
  func canTurnOnMicrophone(keeping: Bool) -> Bool {
    Self.canTurnOnMicrophone(
      from: state, armed: isArmed, starting: isTurningOnMicrophone, keeping: keeping)
  }

  nonisolated static func canTurnOnMicrophone(
    from state: DictationState, armed: Bool, starting: Bool, keeping: Bool,
  ) -> Bool {
    guard keeping, !armed, !starting else { return false }
    switch state {
    case .ready, .failed: return true
    case .blocked, .preparing, .listening, .finishing: return false
    }
  }

  /// The sentence under the microphone and model.
  func engineFooter(keeping: Bool) -> String {
    if isArmed { return SettingsFooter.engineMicReady }
    return keeping ? SettingsFooter.turnOnMicrophone : SettingsFooter.enginePreloading
  }

  /// What the model is doing, as the value beside a "Model" label and under its name in the picker.
  var modelValue: String {
    if isModelResident { return "Ready" }
    return isLoadingModel ? "Loading" : "Not loaded"
  }

  /// How one engine's catalogue load turned out. Per engine, so an engine that stalls does not hide
  /// the others: the Models section shows the models of an engine that loaded, a spinner for one still
  /// loading, and a named failure for one that failed or timed out (fail loudly, operating-values.md).
  /// This replaces the single `catalogueLoaded` bool, which was one global flag with no failed state,
  /// flipped true only after an unbounded loop over every engine — so one engine hung the whole screen
  /// with no way past it (SPEC.md A.94a).
  enum EngineCatalogue: Equatable, Sendable {
    case loading
    case loaded
    case failed(String)
    var isLoaded: Bool { if case .loaded = self { return true } else { return false } }
  }

  let engines: [any DictationEngine]
  /// Each engine's catalogue state, keyed by engine id. Absent until its load begins.
  private(set) var catalogue: [String: EngineCatalogue] = [:]
  /// The catalogue is settled once no engine is still loading — every engine has loaded or failed. A
  /// warm-up or a cold start waits on this, not on all engines succeeding, so a failed engine never
  /// blocks a start on a working one.
  var catalogueSettled: Bool {
    !engines.isEmpty
      && engines.allSatisfy { engine in
        guard let state = catalogue[engine.id] else { return false }
        if case .loading = state { return false }
        return true
      }
  }
  /// The selected engine's catalogue state, for the Models section to map to a spinner, a failure
  /// line, or its model rows (the spine rule; the view reads this, it does not compute it).
  var selectedEngineCatalogue: EngineCatalogue? { catalogue[selectedEngineID] }

  /// The line the Models section shows when the selected engine's catalogue failed: the engine named,
  /// then the reason it gave. Written for the public technical reader (AGENTS.md), so it says which
  /// engine is unavailable and why, not what went wrong inside it.
  func modelsUnavailableLine(reason: String) -> String {
    "\(selectedEngine?.displayName ?? "This engine") is unavailable. \(reason)"
  }

  /// The line the engine section shows when the last in-memory model load failed, or nil when there is
  /// none to show. What happened, then the reason. Public register (AGENTS.md); cleared when the next
  /// load begins.
  var modelLoadFailureLine: String? {
    guard let modelLoadFailure else { return nil }
    return "Model did not load. \(modelLoadFailure)"
  }
  /// The reason the selected engine's model load failed or timed out, or nil. The engine section shows
  /// it so a stuck in-memory load surfaces as a named failure rather than a permanent spinner
  /// (SPEC.md A.94a). Cleared when a load begins.
  private(set) var modelLoadFailure: String?
  /// The one in-flight catalogue load. Concurrent callers join this rather than each starting
  /// their own: a plain `guard !catalogueLoaded` is checked before the load's first `await` and so
  /// lets every caller that arrives during the load through, which is what ran the engines'
  /// catalogue fill more than once at once and crashed on the shared dictionaries (crashlog
  /// 2026-09-14). Holding the load as a task and awaiting it is the single-flight that makes
  /// concurrent callers share one run.
  private var catalogueLoad: Task<Void, Never>?

  /// How long a single engine's catalogue load and a model load may run before they are treated as
  /// failed. Provisional, set from reasoning rather than a device: a
  /// catalogue fill is sub-second normally (a locale list, a filesystem check), so 8s is slack; a
  /// first-run model load compiles CoreML and can take tens of seconds, so 60s is the ceiling, not the
  /// expectation. The device reading is what tunes these; a value too small fails a slow but honest
  /// load (SPEC.md A.94a).
  static let catalogueTimeout: Double = 8
  static let modelLoadTimeout: Double = 60

  /// The public-register reason a load failed, for the Models section and the engine section. A
  /// timeout says so plainly; anything else is the error's own description. Nonisolated so the
  /// catalogue task group can build it off the actor.
  nonisolated static func failureReason(_ error: Error) -> String {
    if error is DictationTimeout { return "It timed out." }
    return (error as NSError).localizedDescription
  }

  /// Which engine and model a dictation uses. App-side settings, in the app's own
  /// defaults rather than the shared container, because the keyboard has no use for them.
  ///
  /// **Always one of `engines`**: a stored choice this build does not offer reads as the first engine,
  /// here, so everything keyed by it (`selectedEngine`, `selectedEngineCatalogue`) agrees on which
  /// engine that is. Before 0.0.101 the fallback was made in `selectedEngine` alone, and the Models
  /// section read the raw stored id and found no catalogue for it.
  var selectedEngineID: String {
    get {
      access(keyPath: \.selectedEngineID)
      let stored = UserDefaults.standard.string(forKey: Self.engineKey)
      return engines.first { $0.id == stored }?.id ?? engines.first?.id ?? ""
    }
    set {
      withMutation(keyPath: \.selectedEngineID) {
        UserDefaults.standard.set(newValue, forKey: Self.engineKey)
      }
      // Changing the engine changes the audio format the armed tap was opened for, so disarm now
      // while the app is foreground and idle rather than re-arming from the background on the next
      // start. A no-op when nothing is armed.
      Task { await disarmIfIdle() }
    }
  }
  var selectedModelID: String? {
    get {
      access(keyPath: \.selectedModelID)
      return UserDefaults.standard.string(forKey: Self.modelKey)
    }
    set {
      withMutation(keyPath: \.selectedModelID) {
        UserDefaults.standard.set(newValue, forKey: Self.modelKey)
      }
      Task { await disarmIfIdle() }
    }
  }

  /// Disarms only if the microphone is open and no dictation is running, so a settings change that
  /// invalidates the armed tap (a new engine or model, with a possibly different format) releases it
  /// for a clean re-arm on the next start. A no-op mid-dictation and when nothing is armed.
  private func disarmIfIdle() async {
    guard status == .idle, isArmed else { return }
    await disarm()
  }
  private static let engineKey = "dictation.engine"
  private static let modelKey = "dictation.model"

  /// Whether the app holds the microphone open between dictations so it stays background-alive and
  /// the next start needs no trip into the app (SPEC.md A.91). **App-local, not in `SharedSettings`,
  /// and the keyboard never reads it**: the keyboard decides whether it can start without the URL by
  /// the freshness of the armed heartbeat, which only an armed app writes, so the setting's effect
  /// reaches the keyboard through that signal rather than through a shared key. `AppSettings` exposes
  /// the same key as a bindable property; this is the runtime read. The key keeps the setting's first
  /// name, Keep Listening (SPEC.md A.112), so a choice already made carries over.
  static let keepMicrophoneOnKey = "dictation.keepListening"

  /// The effective Keep Microphone On choice given what the store holds, pure so the default is testable
  /// without the global store (the cfprefsd caching AGENTS.md flags). **On when never chosen**, which
  /// is the intended default; the setting is the off switch for those who do not want
  /// the microphone held open. Same shape as `AppSettings.usesTabbedLayout`.
  nonisolated static func keepsMicrophoneOn(stored: Bool?) -> Bool { stored ?? true }

  var keepsMicrophoneOn: Bool {
    Self.keepsMicrophoneOn(
      stored: UserDefaults.standard.object(forKey: Self.keepMicrophoneOnKey) as? Bool)
  }

  var selectedEngine: (any DictationEngine)? {
    engines.first { $0.id == selectedEngineID }
  }
  var selectedModel: DictationModel? {
    guard let engine = selectedEngine else { return nil }
    if let id = selectedModelID, let model = engine.models.first(where: { $0.id == id }) {
      return model
    }
    // Apple Speech: the phone's own language first, so the trial works before anybody
    // visits the picker.
    return engine.models.first { $0.id == Locale.current.identifier } ?? engine.models.first
  }

  /// Per-model download state, for the picker.
  private(set) var availability: [DictationModel: DictationModelAvailability] = [:]

  private let log = Logger(subsystem: "com.tg-techie.app.keybored", category: "dictation")
  private var capture: AudioCapture?
  private var live: (any DictationSession)?
  private var updateReader: Task<Void, Never>?
  private var requestWatch: Timer?
  /// The one in-flight start or stop. **A start and a stop never overlap**: each enqueues behind
  /// the last through `runExclusively`, so a stop's `AVAudioSession.setActive(false)` always
  /// finishes before the next start's `setActive(true)`, and a start's activation finishes before
  /// a stop deactivates. The two racing across their `await`s — a `stop` from `watchRequests` or an
  /// interruption while a `becameActive` start was mid-flight — is what could leave the session
  /// half torn down and hand back the `'!ses'` OSStatus (561210739; the name `ExpiredSession` is
  /// not in this SDK, so it is not asserted). Same single-flight shape as `catalogueLoad`, applied
  /// to the session lifecycle rather than the catalogue.
  private var lifecycleOp: Task<Void, Never>?
  /// Republishes `.listening` on an interval while capturing, so the container's `changed`
  /// timestamp stays fresh even through silence. That freshness is how the keyboard tells a live
  /// capture from a `.listening` left behind by a process that is gone: a dead app stops the
  /// heartbeat, the timestamp ages past the keyboard's liveness window, and the stale bar is
  /// cleared rather than adopted. The interval is a third of that window.
  private var heartbeat: Timer?
  private static let heartbeatInterval: TimeInterval = 1
  private var revision = 0
  private var interruptionObserver: NSObjectProtocol?

  /// Whether the microphone is held open right now — the app is armed. `capture` is the running tap,
  /// non-nil for the whole armed lifetime rather than only during a transcription, so this is the one
  /// reading of armed state. While armed and idle the tap discards audio; a start routes a session in.
  var isArmed: Bool { capture != nil }

  /// Rewrites the armed heartbeat on an interval for the whole armed lifetime, so the keyboard can
  /// tell an armed app from one iOS has reclaimed and start without the URL only when it is alive
  /// (SPEC.md A.91). Separate from `heartbeat`, which republishes the transcript for the keyboard to
  /// follow and runs only while listening; this runs whenever the mic is open, idle included.
  private var armedHeartbeat: Timer?

  /// The model the running capture was armed for. A start that finds capture already up but for a
  /// different model disarms and re-arms, because `AudioCapture`'s format is fixed for the life of the
  /// tap; without this a model change would feed the new engine audio in the old model's format.
  private var armedModelID: String?

  /// The per-engine catalogue-load and model-load timeouts this recorder uses. Default to the static
  /// provisional values; a test injects short ones so it can assert the failed state a real timeout
  /// would produce without waiting the real window.
  private let catalogueTimeoutSeconds: Double
  private let modelLoadTimeoutSeconds: Double
  /// Asks for the microphone. A test answers it, because on a device never asked it is a prompt.
  private let requestMicrophone: @Sendable () async -> Bool

  init(
    engines: [any DictationEngine]? = nil,
    catalogueTimeout: Double = DictationRecorder.catalogueTimeout,
    modelLoadTimeout: Double = DictationRecorder.modelLoadTimeout,
    requestMicrophone: @escaping @Sendable () async -> Bool = AudioCapture.requestPermission,
  ) {
    self.requestMicrophone = requestMicrophone
    self.engines = engines ?? Self.availableEngines
    self.catalogueTimeoutSeconds = catalogueTimeout
    self.modelLoadTimeoutSeconds = modelLoadTimeout
  }

  /// The engines this OS can run, in picker order, first being the default.
  ///
  /// Apple Speech is first where it exists: it is the only true live stream and carries no
  /// third-party code, so on iOS 26 it is the default. It needs `SpeechAnalyzer`, which is
  /// iOS 26, and the deployment target is 18.7, so it is gated and simply absent below 26 —
  /// where WhisperKit becomes the default instead. WhisperKit (iOS 16+) clears the 18.7
  /// floor, so from 0.0.52 dictation is no longer a 26-only feature: its model is downloaded
  /// on first use rather than shipped. Parakeet is last, so it is never the default: it is an
  /// opt-in third engine, its model downloaded on first use like Whisper's, and its output is
  /// un-normalized (Vendor/FluidAudio/VENDORING.md). SPEC.md A.91.
  static var availableEngines: [any DictationEngine] {
    var engines: [any DictationEngine] = []
    if #available(iOS 26, *) {
      engines.append(AppleSpeechEngine())
    }
    engines.append(WhisperKitEngine())
    engines.append(ParakeetEngine())
    return engines
  }

  /// Fills each engine's model list and reads download state, once however many callers arrive
  /// together. The screen, the launch/foreground warm and the hold's start all call this; on a
  /// cold open the warm and the start land within the same instant, so it is single-flighted:
  /// the first caller starts the load and every other awaits the same task.
  func loadCatalogue() async {
    if catalogueSettled { return }
    if let inFlight = catalogueLoad {
      await inFlight.value
      return
    }
    let task = Task { @MainActor [weak self] in
      guard let self else { return }
      // Each engine's catalogue load runs concurrently and under its own timeout, so one engine that
      // stalls fails on its own after `catalogueTimeout` while the others load and show. The loop that
      // ran them in series with no timeout is what let a single stuck engine — AppleSpeechEngine's
      // `SpeechTranscriber.supportedLocales` is the suspect on the iOS 27 beta — hang the whole Models
      // screen behind one flag (SPEC.md A.94a). The engine calls are Sendable; the group's tasks touch
      // no `self`, they return the per-engine outcome for this actor to record.
      let timeout = self.catalogueTimeoutSeconds
      await withTaskGroup(of: (String, EngineCatalogue).self) { group in
        for engine in self.engines where !(self.catalogue[engine.id]?.isLoaded ?? false) {
          self.catalogue[engine.id] = .loading
          let id = engine.id
          group.addTask {
            do {
              try await withTimeout(seconds: timeout) { await engine.loadCatalogue() }
              return (id, .loaded)
            } catch {
              return (id, .failed(Self.failureReason(error)))
            }
          }
        }
        for await (id, state) in group {
          self.catalogue[id] = state
        }
      }
      await self.refreshAvailability()
    }
    catalogueLoad = task
    await task.value
  }

  func refreshAvailability() async {
    for engine in engines {
      for model in engine.models {
        availability[model] = await engine.availability(of: model)
      }
    }
  }

  // MARK: - Microphone, asked for in setup

  /// The microphone state right now, without asking. `AVAudioApplication` answers
  /// synchronously; `.undetermined` means it has never been asked.
  static func currentMicAuthorization() -> MicAuthorization {
    switch AVAudioApplication.shared.recordPermission {
    case .granted: return .granted
    case .denied: return .denied
    default: return .notDetermined
    }
  }

  func refreshMicAuthorization() {
    micAuthorization = Self.currentMicAuthorization()
  }

  /// Asks for the microphone and records the answer. Called when the trial switch is turned
  /// on so that the first hold opens straight into capture rather than into a prompt.
  func requestMicPermission() async {
    let granted = await requestMicrophone()
    micAuthorization = granted ? .granted : .denied
  }

  /// Re-runs the start path for the current session after the live screen has cleared a
  /// prerequisite: the microphone was granted, or the model finished downloading. Only there: the tab
  /// has the same controls and nobody on it is waiting to dictate.
  func retry() async {
    guard isPresentingLiveDictation else { return }
    await tryAgain()
  }

  /// Starts the dictation that failed over again, from either screen.
  func tryAgain() async {
    guard let session else { return }
    await start(session: session)
  }

  /// Downloads the model the live screen is waiting on, then starts capture if it is ready.
  func downloadAndStart(_ model: DictationModel) async {
    await download(model)
    if availability[model] == .ready { await retry() }
  }

  /// Ends a start that could not begin, and releases the keyboard from waiting. Unlike
  /// `fail`, no capture had begun: the reason is a prerequisite the person can resolve — the
  /// microphone, a model, the engine — and `state` reads that reason live from the thing
  /// itself, so this only has to return to rest. `restingState()` then names the blocker and
  /// its fix. The keyboard is told with a `failed` transcript so it stops waiting for text.
  private func standDown() {
    status = .idle
    publish(state: .failed)
    guard !isArmed else { return }
    requestWatch?.invalidate()
    requestWatch = nil
  }

  func download(_ model: DictationModel) async {
    guard let engine = engines.first(where: { $0.models.contains(model) }) else { return }
    availability[model] = .downloading(0)
    do {
      try await engine.prepare(model) { fraction in
        Task { @MainActor in self.availability[model] = .downloading(fraction) }
      }
      availability[model] = .ready
    } catch {
      availability[model] = .notDownloaded
      let detail = (error as NSError).localizedDescription
      log.error("model download failed: \(detail, privacy: .public)")
      lastFailureDetail = detail
      // A download failure is a sentence a person can act on, not the underlying URL/network
      // error text; the raw detail goes to the log and the diagnostic report.
      status = .failed("\(model.displayName) could not be downloaded.")
    }
  }

  // MARK: - A dictation

  /// A session the keyboard has asked for by URL but that has not begun capturing yet, because
  /// capture can only start once the app is genuinely foreground-active. A URL-scheme open
  /// delivers the URL while the process is still `.inactive`, and `AVAudioSession.setActive(true)`
  /// from there fails — the hold that opened the app and then did nothing, which was seen on
  /// device. So the request waits here and `startPending` runs it once the app is active. This is
  /// how other keyboard-to-app dictation apps do it (getdictus/dictus-ios starts on
  /// `didBecomeActive`, not in its URL handler), and it is what two Apple-staff forum answers and
  /// the `AVAudioSession.ErrorCode.cannotInterruptOthers` definition require; the differential and
  /// its sources are in SPEC.md A.91.
  private var pendingSession: UUID?

  /// The URL the keyboard opened this app with. Anything that is not a start is ignored.
  ///
  /// Records the request and presents the live screen, but does not start capture unless the app
  /// is already active. On a cold open from a hold it is not, and `becameActive` starts it the
  /// instant it is. `appIsActive` is the scene phase read at the moment the URL arrived.
  func handle(_ url: URL, appIsActive: Bool) {
    guard let session = DictationHandoff.session(from: url) else { return }
    // Present the live screen before anything else runs, so the app never opens from a
    // hold and sits on the settings list while the start path succeeds or fails unseen.
    // SPEC.md A.91; the silence seen on 0.0.50.
    refreshMicAuthorization()
    isPresentingLiveDictation = true
    pendingSession = session
    // "Starting" is what the live screen shows while the request waits for the app to become
    // active, so that window is never blank.
    status = .preparing
    if appIsActive { startPending() }
  }

  /// The app reached the foreground-active state. A dictation whose URL arrived while the app was
  /// still inactive — the cold open from a hold — starts now, when `AVAudioSession` can actually
  /// be made active. A no-op when nothing is pending.
  func becameActive() {
    if !loads.isEmpty { loadTrail.noted("app active, load running") }
    startPending()
    Task { await warmSelectedEngine() }
  }

  /// Loads the selected engine's model into memory ahead of any hold, so a warm app's dictation
  /// starts with only capture and never pays a model load on the hold. Called on launch and each
  /// foreground, never on the hold. Best-effort and silent on anything not ready: a real start
  /// still checks and loads, and warming a model that is not downloaded is not this method's job.
  /// The app owns model loading; the keyboard never triggers it.
  func warmSelectedEngine() async {
    do {
      try await settleCatalogue()
      guard let engine = selectedEngine, let model = selectedModel else { return }
      try await settleAvailability(of: model, on: engine)
      // Already resident from an earlier warm or a start: nothing to load.
      guard availability[model] == .ready, loadedModelID != model.id else { return }
      try await bringIntoMemory(model, on: engine)
    } catch {
      log.error("warm-up load failed: \(error.localizedDescription, privacy: .public)")
    }
  }

  /// Waits for the catalogue, but not past its limit: the selected engine may need nothing from the
  /// engine that is holding it up.
  private func settleCatalogue() async throws {
    do {
      try await withTimeout(seconds: catalogueTimeoutSeconds) { await self.loadCatalogue() }
    } catch let timeout as DictationTimeout {
      log.error("catalogue still loading after \(timeout.seconds, privacy: .public) s; going on without it")
    }
  }

  private func settleAvailability(of model: DictationModel, on engine: any DictationEngine) async throws {
    guard availability[model] != .ready else { return }
    availability[model] = try await withTimeout(seconds: catalogueTimeoutSeconds) {
      await engine.availability(of: model)
    }
  }

  /// Brings `model` into memory, joining the load already running for it, and waits no longer than
  /// the limit or the caller's own cancellation. A load that outlives its wait carries on, and counts
  /// when it lands.
  private func bringIntoMemory(_ model: DictationModel, on engine: any DictationEngine) async throws {
    modelLoadFailure = nil
    let load = loads[model.id] ?? beginLoad(of: model, on: engine)
    load.isUnwanted = false
    load.waiting += 1
    defer { load.waiting -= 1 }
    do {
      try await load.task.value(within: modelLoadTimeoutSeconds)
    } catch let cancelled as CancellationError {
      throw cancelled
    } catch {
      if let timeout = error as? DictationTimeout {
        loadTrail.noted("gave up waiting for \(model.id) after \(Int(timeout.seconds)) s")
      }
      modelLoadFailure = Self.failureReason(error)
      throw error
    }
  }

  private func beginLoad(of model: DictationModel, on engine: any DictationEngine) -> ModelLoad {
    let trail = loadTrail
    let entry = trail.asked("load \(model.id), app \(Self.appStateLabel)")
    let load = ModelLoad { load in
      defer { self.loads[model.id] = nil }
      do {
        repeat {
          try await engine.load(model) { trail.began($0, of: entry) }
          guard load.isUnwanted else {
            self.loadedModelID = model.id
            self.modelLoadFailure = nil
            trail.returned(entry, note: "loaded")
            return
          }
          await engine.unload()
          // Asked for again while it was being let go of: load it again, in this same load.
        } while !load.isUnwanted
        trail.returned(entry, note: "let go")
      } catch {
        trail.returned(entry, note: "failed: \(error.localizedDescription)")
        // An engine that could not load what is on disk says it needs fetching again.
        self.availability[model] = await engine.availability(of: model)
        throw error
      }
    }
    loads[model.id] = load
    return load
  }

  /// What the app does about the microphone and model when it goes to the background.
  ///
  /// **Armed and keeping listening: stay as it is.** When the microphone is open and the
  /// keep-listening setting is on, staying alive in the background with the mic and model held is the
  /// whole point — it is what lets the next start skip the URL and keep focus in the host — so this
  /// does nothing, and the app runs on as a background-audio app (SPEC.md A.91). This is the accepted
  /// cost of the setting: the microphone indicator stays lit while armed.
  ///
  /// **Otherwise release.** With the setting off (0.0.70's behaviour), or a model merely warmed and
  /// never armed, a backgrounded app is suspended and a suspended app holding a
  /// large speech model is the first thing jetsam takes — so the tap and the model are released. The
  /// next foreground warms the model again, and the next hold re-arms.
  ///
  /// **A no-op while a dictation is live**, whatever the setting: that capture owns the microphone
  /// and the app is background-running with audio, so the idle guard leaves it alone.
  ///
  /// Before 0.0.71 this guarded `session == nil`, and `session` was never cleared after the first
  /// dictation, so it was a dead no-op that never released anything (SPEC.md A.91). The armed state
  /// is now what decides when the microphone and model are held, and this reads it.
  func disarmOnBackground() async {
    if !loads.isEmpty { loadTrail.noted("app background, load running") }
    guard status == .idle, fileHolds == 0 else { return }
    if isArmed, keepsMicrophoneOn { return }
    guard isArmed || loadedModelID != nil || !loads.isEmpty else { return }
    await disarm()
  }

  // MARK: - A file

  /// How many audio files are being transcribed on the selected model right now. While any is, going
  /// to the background keeps the model, as a live dictation does: releasing it would not stop the
  /// file's session, which holds its own reference, but the next foreground would load a second copy
  /// beside it. SPEC.md A.110.
  private var fileHolds = 0

  /// Runs `work` on the selected engine and model, brought into memory first and kept there until
  /// `work` returns. **This is the whole of what a file shares with a dictation**: the same engine, the
  /// same model and the same load, joined rather than repeated, and nothing of the microphone. Throws
  /// `DictationEngineError.modelNotReady` when the selected model is not downloaded, and
  /// `.unsupported` when there is no model to select.
  func withSelectedModel<T>(
    _ work: (any DictationEngine, DictationModel) async throws -> T,
  ) async throws -> T {
    try await settleCatalogue()
    guard let engine = selectedEngine, let model = selectedModel else {
      throw DictationEngineError.unsupported("No speech model is available on this device.")
    }
    try await settleAvailability(of: model, on: engine)
    guard availability[model] == .ready else {
      throw DictationEngineError.modelNotReady(model.displayName)
    }
    try await bringIntoMemory(model, on: engine)
    fileHolds += 1
    defer { fileHolds -= 1 }
    return try await work(engine, model)
  }

  /// Starts a held request, exactly once, and only with both halves present: a pending session,
  /// and an active app (by construction — the only callers are a URL that arrived while already
  /// active and the app becoming active). Activating the session from an inactive app is therefore
  /// not a path this code can take.
  private func startPending() {
    guard let session = pendingSession else { return }
    pendingSession = nil
    Task { await start(session: session) }
  }

  /// Testing hook: whether a URL-requested session is held, waiting for the app to become
  /// active. The fix for the silent hold is that capture starts only from an active app, so a
  /// cold (inactive) open holds the request here rather than starting it; a test reads this to
  /// prove the hold without driving the capture path, which is device-only. SPEC.md A.91.
  var hasPendingDictationForTesting: Bool { pendingSession != nil }

  /// Runs `work` after any start or stop already in flight has finished, and holds the next one
  /// until this returns. The whole point is the `AVAudioSession` activate/deactivate pair: they
  /// must not interleave, or the session is left half torn down and the next activation fails with
  /// `'!ses'`. See `lifecycleOp`.
  private func runExclusively(_ work: @escaping @MainActor () async -> Void) async {
    await enqueue(work).value
  }

  private func enqueue(_ work: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
    let prior = lifecycleOp
    let task = Task { @MainActor in
      await prior?.value
      await work()
    }
    lifecycleOp = task
    return task
  }

  /// Testing hook for the start/stop serialization: enqueues `work` on the same lifecycle chain
  /// `start` and `stop` use, so a test can prove two concurrent operations never overlap their
  /// critical sections — the `'!ses'` guarantee, without driving the device-only capture path. Not
  /// called by the app.
  func runExclusivelyForTesting(_ work: @escaping @MainActor () async -> Void) async {
    await runExclusively(work)
  }

  /// Starts capturing for `session`, serialized against any stop so their session activations never
  /// overlap. Every failure is written into the container as a `failed` transcript so the keyboard
  /// stops waiting; `state` then names the blocker from the prerequisite itself, so the app screen
  /// says what happened.
  ///
  /// **The newest start is the one that counts.** An earlier one that has not got going is cancelled
  /// rather than waited for, as a stop cancels it, so the queue behind it always moves.
  func start(session: UUID) async {
    startInProgress?.cancel()
    let task = enqueue { [weak self] in await self?.performStart(session: session) }
    startInProgress = task
    await task.value
  }

  /// The start last asked for. Cancelling one that has finished does nothing.
  private var startInProgress: Task<Void, Never>?

  /// Ends a start that was cancelled before it got going: nothing was heard, so the keyboard is told
  /// its dictation finished empty, and the microphone is left as the keep-listening setting says.
  private func abandonStart() async {
    await discardLive()
    settled = ""
    volatile = ""
    publish(state: .finished)
    // Only its own: a request made since belongs to the dictation that replaced it.
    if DictationHandoff.request()?.session == session { DictationHandoff.clearRequest() }
    if isArmed, keepsMicrophoneOn {
      session = nil
      status = .idle
      startArmedHeartbeat()
    } else if isArmed {
      await performDisarm()
    } else {
      requestWatch?.invalidate()
      requestWatch = nil
      session = nil
      status = .idle
    }
  }

  /// Whether the leftover request in the container should be cleared as a start begins, given the
  /// session that request names (or `nil` for none). A request from an earlier session is stale and
  /// cleared; a request for the session now starting is a stop the keyboard made during the
  /// "Starting" window and is kept, so `watchRequests` honours it once capture is up rather than the
  /// tap being dropped. Takes the session id rather than the request so it crosses no module
  /// boundary and is tested directly (the tap-to-stop miss, SPEC.md A.91).
  nonisolated static func shouldClearLeftoverRequest(
    requestSession: UUID?, startingSession: UUID,
  ) -> Bool {
    requestSession != startingSession
  }

  /// Whether a `.start` from the keyboard is taken now, given the recorder's status and the session it
  /// is running. From rest it begins a dictation. Over a live transcription it supersedes it: the
  /// keyboard asks for that when the field empties under the clip (a send), so what is said next is a
  /// new transcript and the sent message's last words, which the engine reads after the send, are never
  /// typed (SPEC.md A.94c). `performStart` ends the live one without disarming. Anything else waits:
  /// the request stays and is read again every 0.2 s, so a start that arrives while a stop finalises is
  /// taken once it is done. Pure and static, like `shouldClearLeftoverRequest`, so it is tested directly.
  nonisolated static func takesStart(for session: UUID, status: Status, live: UUID?) -> Bool {
    guard session != live else { return false }
    return status == .idle || status == .listening
  }

  private func performStart(session: UUID) async {
    // A restart supersedes a transcription that is still live: end it without disarming, since the
    // microphone stays open across the change. Call the body directly rather than the enqueuing
    // `stop()`, which would wait on this very task and deadlock.
    if self.live != nil { await discardLive() }
    self.session = session
    settled = ""
    volatile = ""
    revision = 0
    status = .preparing
    // Clear a leftover request from an earlier session, but keep a stop the keyboard has already
    // made for THIS session. It is written while the keyboard's strip still shows "Starting", and
    // before this guard, clearing every request here dropped that tap so the dictation ran on after
    // the person had asked it to stop (the tap-to-stop miss). `watchRequests` honours a kept stop
    // within a tick, the load included.
    if Self.shouldClearLeftoverRequest(
      requestSession: DictationHandoff.request()?.session, startingSession: session)
    {
      DictationHandoff.clearRequest()
    }
    // No `.listening` is written yet: `.listening` in the container means the microphone is
    // capturing, and it is not until `startCapture` below returns. Writing it here, on intent,
    // is what let the keyboard show "Listening" with the mic off and adopt a start that then
    // failed. Until capture runs the keyboard shows "Starting", from its own
    // phase, and the app screen shows "Preparing" from `status`.

    guard !Task.isCancelled else {
      await abandonStart()
      return
    }
    // Watched from here rather than from the microphone opening, so a stop made on the keyboard
    // while it says "Starting" ends a start that is still loading.
    watchRequests()

    do {
      guard let (engine, model) = try await openMicrophone() else {
        standDown()
        return
      }
      let live = try await engine.makeSession(model: model, input: .microphone)
      self.live = live
      try Task.checkCancellation()
      isPaused = false
      routeCapture()
      updateReader = Task { [weak self] in
        for await update in live.updates {
          guard let self, !Task.isCancelled else { return }
          self.settled = update.settled
          self.volatile = update.volatile
          self.publish(state: .listening)
        }
      }
      status = .listening
      // Capture is running now, so this is the first honest `.listening`: buffers are arriving.
      publish(state: .listening)
      startHeartbeat()
      log.notice("dictation started, engine \(engine.id, privacy: .public)")
    } catch {
      if Task.isCancelled { await abandonStart() } else { fail(error) }
    }
  }

  /// Brings the selected model into memory and opens the microphone for it, or `nil` when something a
  /// person has to clear is in the way, which `state` reads from the thing itself. Both a dictation and
  /// Turn On Microphone get the microphone here.
  private func openMicrophone() async throws -> (any DictationEngine, DictationModel)? {
    let granted = await requestMicrophone()
    micAuthorization = granted ? .granted : .denied
    guard granted else { return nil }
    // The catalogue first, and before the model is chosen: a cold open from the keyboard's
    // URL is a fresh process where no screen has run `.task`, so `models` is empty and
    // `selectedModel` is nil until this fills it.
    try await settleCatalogue()
    guard let engine = selectedEngine else { return nil }
    // The engine exists but the OS reports no speech model for it, which is what a
    // simulator (no downloaded speech assets) and a device with no supported locale both
    // look like. A model that is known but simply not downloaded is the availability check
    // just below, which `state` reports as a download rather than as unavailable.
    guard let model = selectedModel else { return nil }
    try await settleAvailability(of: model, on: engine)
    guard availability[model] == .ready else { return nil }

    // The armed tap's format is fixed for its life, so a start for a different model than the one
    // the microphone was opened for tears the tap down first and re-arms below with the new format.
    if capture != nil, armedModelID != model.id {
      teardownCapture()
    }

    // Load into memory if a foreground warm-up has not already: idempotent, and instant when
    // the app is warm, so a warm hold is only capture. On a cold open this is the model load
    // the person sees as "Preparing" here and the keyboard shows as "Starting"; the keyboard
    // never loads a model, the app does. `loading` is shown while it runs.
    try await bringIntoMemory(model, on: engine)
    try Task.checkCancellation()
    // Arm the microphone if it is not already open — the first dictation of an armed run, or a
    // cold start. A subsequent start while armed skips all of this and only routes a new session
    // into the tap that is already running, which is what keeps focus in the host (SPEC.md A.91).
    if capture == nil {
      let format = await engine.preferredFormat(for: model)
      capture = try await startCapture(format: format)
      armedModelID = model.id
      watchInterruptions()
      startArmedHeartbeat()
    }
    return (engine, model)
  }

  // MARK: - The microphone on with no dictation

  /// Turn On Microphone: opens the microphone and types nothing, so the next hold starts without a
  /// trip into the app. The counterpart of Turn Off Microphone.
  func turnOnMicrophone() async {
    isTurningOnMicrophone = true
    let task = enqueue { [weak self] in await self?.performTurnOnMicrophone() }
    startInProgress = task
    await task.value
    isTurningOnMicrophone = false
  }

  /// True from Turn On Microphone until the microphone is open or the try has ended.
  private(set) var isTurningOnMicrophone = false

  private func performTurnOnMicrophone() async {
    // A dictation that began while this waited its turn has the microphone already.
    guard capture == nil, !Task.isCancelled else { return }
    session = nil
    status = .idle
    isPaused = false
    // What is in the container now was asked of an app whose microphone was off.
    DictationHandoff.clearRequest()
    watchRequests()
    do {
      guard try await openMicrophone() != nil else {
        standDown()
        return
      }
      log.notice("listening, with no dictation")
    } catch {
      if Task.isCancelled { await abandonStart() } else { fail(error) }
    }
  }

  /// How long to keep retrying the capture start while the input route settles, and the gap
  /// between tries. A URL-scheme launch from a hold delivers the app active but the microphone
  /// route a beat behind, so the first `installTap` can meet a 0-channel format; retrying over a
  /// short window is what turns "sometimes starts" into "starts", the way dictus-ios retries on
  /// `didBecomeActive`. SPEC.md A.91.
  private static let captureRetryWindow: TimeInterval = 1.5
  private static let captureRetryGap: Duration = .milliseconds(100)

  /// Starts capture, retrying only the not-yet-ready case until the input route settles. Any
  /// other error is a real failure and is thrown at once; only when the route never comes up
  /// across the window is `microphoneUnavailable` thrown, which is the line the person sees.
  ///
  /// The capture is handed back only once it is running, so `isArmed` is never true of one that is not.
  private func startCapture(format: AVAudioFormat?) async throws -> AudioCapture {
    let capture = AudioCapture()
    let deadline = Date().addingTimeInterval(Self.captureRetryWindow)
    while true {
      do {
        try capture.start(format: format)
        return capture
      } catch AudioCapture.CaptureError.inputNotReady where Date() < deadline {
        do {
          try await Task.sleep(for: Self.captureRetryGap)
        } catch {
          capture.stop()
          throw error
        }
      } catch {
        capture.stop()
        guard case AudioCapture.CaptureError.inputNotReady = error else { throw error }
        throw AudioCapture.CaptureError.microphoneUnavailable
      }
    }
  }

  /// Finishes the dictation: no more audio, the engine finalises, the last transcript is written as
  /// `finished`. Called by the Stop button here and by the keyboard's request. Serialized against a
  /// start so the session's deactivate never overlaps a start's activate (`'!ses'`).
  ///
  /// A start still under way is cancelled first, so the stop does not queue behind a model load.
  func stop() async {
    if status == .preparing { startInProgress?.cancel() }
    await runExclusively { [weak self] in await self?.performStop() }
  }

  private func performStop() async {
    // A stop asked for while the session is only *pending* — the keyboard's URL arrived while the
    // app was still inactive, so `handle` recorded the request and set `.preparing` but capture has
    // not begun and `startPending` is waiting on `becameActive`. The live screen shows its Stop and
    // Done during that window, so a person can ask to stop here; before 0.0.69 this fell through the
    // `guard let live` below (no capture yet, so `live` is nil), the request was dropped, and
    // `becameActive` then started capturing the dictation that had already been stopped — a
    // genuinely missed stop. Cancelling the pending session is the whole of the fix: nothing is
    // capturing and no container session exists yet (`session` is set only in `performStart`, so
    // `publish` is a no-op here), so there is nothing to finalise. The leftover request is cleared
    // so a later `performStart` does not adopt it. SPEC.md A.91.
    if pendingSession != nil {
      pendingSession = nil
      status = .idle
      DictationHandoff.clearRequest()
      return
    }
    guard let live, status == .listening || status == .preparing else { return }
    status = .finishing
    stopHeartbeat()
    // The microphone stays open across the stop when armed: stop feeding this session, not the tap.
    capture?.route(to: nil)
    do {
      let text = try await live.finish()
      updateReader?.cancel()
      updateReader = nil
      settled = text
      volatile = ""
      publish(state: .finished)
      status = .idle
      log.notice("dictation finished, \(text.count, privacy: .public) characters")
    } catch {
      fail(error)
      return
    }
    self.live = nil
    isPaused = false
    DictationHandoff.clearRequest()
    // Stay armed when the setting is on: keep the tap and the request watch running, drop the
    // session, and let the armed heartbeat keep telling the keyboard the app is alive so the next
    // start needs no URL. When the setting is off, release everything — that is 0.0.70's behaviour.
    if keepsMicrophoneOn {
      session = nil
      startArmedHeartbeat()
    } else {
      log.notice("releasing after the stop: Keep Microphone On is off")
      await performDisarm()
    }
  }

  private func fail(_ error: Error) {
    let detail = (error as NSError).localizedDescription
    log.error("dictation failed: \(detail, privacy: .public)")
    lastFailureDetail = detail
    stopHeartbeat()
    stopArmedHeartbeat()
    requestWatch?.invalidate()
    requestWatch = nil
    updateReader?.cancel()
    updateReader = nil
    // A failure releases the microphone and model: whatever broke, the armed tap is not to be
    // trusted, so this is a full disarm rather than a stay-armed. The next hold re-arms.
    capture?.stop()
    capture = nil
    armedModelID = nil
    DictationHandoff.clearArmed()
    if let live { Task { await live.cancel() } }
    live = nil
    removeInterruptionWatch()
    let reason = Self.userFacingReason(for: error)
    status = .failed(reason)
    publish(state: .failed, failure: reason)
  }

  /// The sentence a person sees for a failed dictation, on the app's Status card and, crossed
  /// through the container as `failure`, on the keyboard's strip. **A raw OSStatus never reaches
  /// either.** Our own errors carry person-facing wording and keep it; anything else — an
  /// `AVAudioSession` activation error such as the `'!ses'` OSStatus 561210739 among them — is
  /// shown as a plain sentence, and its raw detail goes only to the log and the Copy Diagnostics
  /// report. That is what makes "a raw OSStatus on the Status card" a state the model cannot
  /// express. Static, `nonisolated` and internal: it is pure, touches no
  /// actor state, and is called both from `fail` and directly from a test.
  nonisolated static func userFacingReason(for error: Error) -> String {
    switch error {
    case let capture as AudioCapture.CaptureError:
      return capture.errorDescription ?? genericFailure
    case let engine as DictationEngineError:
      return engine.errorDescription ?? genericFailure
    case is DictationTimeout:
      return "The model did not load in time."
    default:
      return genericFailure
    }
  }

  /// Shown when a failure is not one of our own typed errors, so its raw text is not fit for a
  /// person. The `.failed` guidance adds the "try again", so this names the state, not the fix.
  nonisolated static let genericFailure = "Dictation stopped unexpectedly."

  /// The raw text of the last failure, for the diagnostic report only — never drawn on a screen.
  private var lastFailureDetail: String?

  /// Writes the current strings to the container as the next revision. The model name goes with
  /// them so the keyboard's strip can name what is transcribing from the same reading the app
  /// holds, not a second one it derives.
  private func publish(state: DictationTranscript.State, failure: String? = nil) {
    guard let session else { return }
    revision += 1
    DictationHandoff.write(
      DictationTranscript(
        session: session, revision: revision, settled: settled, volatile: volatile,
        state: state, failure: failure, model: selectedModel?.displayName))
  }

  /// The keyboard's requests, read five times a second for the whole armed lifetime. A file rather
  /// than a URL because opening this app from the keyboard would pull the person out of the host
  /// they have gone back to. It honours a `.stop` for the live session, and a `.start` while idle —
  /// the armed no-URL start that keeps focus in the host (SPEC.md A.91). Started when a
  /// start begins and kept while the microphone is armed, not per session, because a `.start` has to be
  /// seen while no session is running.
  private func watchRequests() {
    requestWatch?.invalidate()
    let timer = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self, let request = DictationHandoff.request() else { return }
        switch request.action {
        case .start:
          // From rest, or over a live transcription, and never for the session already running.
          // Clear the request as it is taken so it is not honoured twice; a `.stop` written during
          // the ensuing start is a later write and is kept by `shouldClearLeftoverRequest`, which is
          // the tap-to-stop-while-starting fix.
          guard Self.takesStart(for: request.session, status: self.status, live: self.session) else {
            return
          }
          DictationHandoff.clearRequest()
          Task { await self.start(session: request.session) }
        case .stop:
          guard let live = self.session, request.session == live,
            self.status == .listening || self.status == .preparing
          else { return }
          Task { await self.stop() }
        case .pause, .resume:
          DictationHandoff.clearRequest()
          self.setPaused(request.action == .pause)
        case .disarm:
          // End the microphone session, whatever it is doing: a live transcription is stopped and
          // the tap released together, an idle-armed mic is just released. Honoured only while the
          // app is actually armed, and the request is cleared as it is taken so it fires once. The
          // session is not matched — disarm ends whatever the one microphone is doing (SPEC.md A.91).
          guard self.isArmed else { return }
          DictationHandoff.clearRequest()
          Task { await self.turnOffMicrophone() }
        }
      }
    }
    RunLoop.main.add(timer, forMode: .common)
    requestWatch = timer
  }

  /// Starts the liveness heartbeat: while capturing, rewrite `.listening` every second so the
  /// container's `changed` stays fresh through silence. See `heartbeat`.
  private func startHeartbeat() {
    heartbeat?.invalidate()
    let timer = Timer(timeInterval: Self.heartbeatInterval, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self, self.status == .listening else { return }
        self.publish(state: .listening)
      }
    }
    RunLoop.main.add(timer, forMode: .common)
    heartbeat = timer
  }

  private func stopHeartbeat() {
    heartbeat?.invalidate()
    heartbeat = nil
  }

  /// The microphone is held and the dictation stays in progress, but what is heard is not typed
  /// until it resumes (`DictationStatus.Dictation.paused`, SPEC.md A.112). Published in the armed
  /// heartbeat. Only a dictation in progress pauses, and each one starts unpaused.
  private(set) var isPaused = false

  func setPaused(_ paused: Bool) {
    guard isArmed, status == .listening, paused != isPaused else { return }
    isPaused = paused
    routeCapture()
    DictationHandoff.writeArmedHeartbeat(ArmedHeartbeat(paused: paused))
  }

  /// Feeds the tap into the live dictation unless paused. Between dictations the route is `nil` and
  /// buffers are discarded.
  private func routeCapture() {
    guard let live, status == .listening || status == .preparing, !isPaused else {
      capture?.route(to: nil)
      return
    }
    capture?.route(to: { buffer in live.append(buffer) })
  }

  /// Rewrites the armed heartbeat every second for the whole armed lifetime, idle included, so the
  /// keyboard can tell an armed app from one iOS has reclaimed. See `armedHeartbeat`.
  private func startArmedHeartbeat() {
    DictationHandoff.writeArmedHeartbeat(ArmedHeartbeat(paused: isPaused))
    armedHeartbeat?.invalidate()
    let timer = Timer(timeInterval: Self.heartbeatInterval, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self, self.capture != nil else { return }
        DictationHandoff.writeArmedHeartbeat(ArmedHeartbeat(paused: self.isPaused))
      }
    }
    RunLoop.main.add(timer, forMode: .common)
    armedHeartbeat = timer
  }

  private func stopArmedHeartbeat() {
    armedHeartbeat?.invalidate()
    armedHeartbeat = nil
  }

  /// Ends the live transcription without disarming: stop feeding it, cancel its reader, drop it. The
  /// microphone stays open. Used by a restart that supersedes a running dictation.
  private func discardLive() async {
    capture?.route(to: nil)
    updateReader?.cancel()
    updateReader = nil
    if let live { await live.cancel() }
    live = nil
  }

  /// Tears the microphone tap down while leaving the request watch in place, so a start that found
  /// the tap armed for the wrong model can re-arm with the right format without dropping the watcher.
  private func teardownCapture() {
    capture?.stop()
    capture = nil
    armedModelID = nil
    stopArmedHeartbeat()
    removeInterruptionWatch()
  }

  /// Releases the microphone and the model — the mirror of arming. Stops every timer, tears the tap
  /// down, unloads all engines, clears the armed heartbeat so the keyboard reads the app as gone at
  /// once, and returns to rest. Called when the keep-listening setting is off after a stop, on a
  /// background with it off, and on an interruption. Not called by `fail`, which does its own
  /// teardown and keeps the failure state to show.
  private func performDisarm() async {
    await discardLive()
    capture?.stop()
    capture = nil
    armedModelID = nil
    stopHeartbeat()
    stopArmedHeartbeat()
    removeInterruptionWatch()
    requestWatch?.invalidate()
    requestWatch = nil
    for load in loads.values { load.isUnwanted = true }
    for engine in engines { await engine.unload() }
    loadedModelID = nil
    session = nil
    isPaused = false
    status = .idle
    DictationHandoff.clearArmed()
    log.notice("disarmed: released the microphone and model")
  }

  /// Serialized disarm for callers not already on the lifecycle chain: the scene going to the
  /// background, and an audio interruption.
  func disarm() async {
    await runExclusively { [weak self] in await self?.performDisarm() }
  }

  /// Turn Off Microphone. A dictation in progress is finished first, so its words are delivered
  /// rather than dropped, and then the tap and model are released. This is the one entry point the
  /// app's button, the Live Activity's, and the keyboards' disarm request all use, so they never
  /// differ in whether the last words survive (SPEC.md A.91, A.112).
  func turnOffMicrophone() async {
    // Named in the log because its release otherwise reads exactly as a stop with Keep Microphone On
    // off, and on 2026-11-27 the two could not be told apart afterwards.
    log.notice("Turn Off Microphone")
    if status == .listening || status == .preparing { await stop() }
    await disarm()
  }

  /// A phone call or another app taking the microphone ends the dictation with what was heard so
  /// far and then releases: the tap the interruption broke is not to be trusted, so the app disarms
  /// rather than sitting armed on a dead session, and the next hold re-arms.
  private func watchInterruptions() {
    interruptionObserver = NotificationCenter.default.addObserver(
      forName: AVAudioSession.interruptionNotification, object: nil, queue: .main,
    ) { [weak self] _ in
      Task { @MainActor in
        await self?.stop()
        await self?.disarm()
      }
    }
  }

  private func removeInterruptionWatch() {
    if let interruptionObserver { NotificationCenter.default.removeObserver(interruptionObserver) }
    interruptionObserver = nil
  }

  /// Removes what a dictation left in the container. The Clear button.
  func clearHandoff() {
    DictationHandoff.clear()
  }

  /// A copyable technical summary of everything a dictation start depends on, for a person
  /// reporting that it did not work. **It is not drawn on the screen** — the live screen offers
  /// a button that copies it — so it carries the developer vocabulary the on-screen text may
  /// not (AGENTS.md, "Who the app's text is written for"). One paste answers every branch of the
  /// start path at once: whether the app group crossed, which engine and model were chosen, the
  /// model's asset state, the microphone permission, and the live state and its error string, so
  /// a report does not take a round of questions per hypothesis. SPEC.md A.91.
  var diagnosticReport: String {
    let mark =
      "\(Branding.displayName) \(BuildInfo.version) (\(BuildInfo.build))"
      + (BuildInfo.commit.map { " \($0)" } ?? "")
    let fullAccess = KeyboardSetup.current.keyboards
      .map { "\($0.name)=\(String(describing: $0.fullAccess))" }.joined(separator: ", ")
    let engine = selectedEngine?.id ?? "none"
    let model = selectedModel?.id ?? "none"
    let asset = selectedModel.map { availability[$0].map(String.init(describing:)) ?? "unknown" }
      ?? "no model"
    return [
      mark,
      "state: \(state.diagnosticLabel)",
      "status: \(String(describing: status))",
      "trial: \(SharedSettings.dictationTrial)",
      "fullAccess(app group): \(fullAccess)",
      "mic: \(String(describing: micAuthorization))",
      "armed: \(isArmed)",
      "keepMicrophoneOn: \(keepsMicrophoneOn)",
      "engine: \(engine)",
      "model: \(model)",
      "model asset: \(asset)",
      // The raw text of the last failure, which the Status card deliberately does not show (a
      // person sees a sentence, not an OSStatus); this is where it is kept for a bug report.
      "last failure detail: \(lastFailureDetail ?? "none")",
      "model loads:",
    ].joined(separator: "\n") + loadTrail.lines.map { "\n  \($0)" }.joined()
      + "\nlive activity calls:" + DictationLiveActivity.trail.lines(
        within: DictationLiveActivity.reportWindow, maxCharacters: DictationLiveActivity.reportCharacters,
      ).map { "\n  \($0)" }.joined()
  }
}

extension DictationRecorder.MicAuthorization {
  /// The microphone row's label: the permission, never "On". Only a live capture is "on", and the
  /// Status row plus iOS's orange indicator say that (SPEC A.91; the 0.0.56 correction). A row here
  /// reading "On" from authorization claimed capture that was not happening.
  /// Model-owned so the live screen and any settings screen read the same word for the same state.
  var accessLabel: String {
    switch self {
    case .granted: "Allowed"
    case .denied: "Denied"
    case .notDetermined: "Not allowed"
    }
  }

  /// The footer under the microphone Setup row: what the permission is for when granted, and
  /// how to get back to it once refused. The copy lives in `SettingsFooter`; the state
  /// chooses which, so the view maps a model value rather than deciding it (the spine rule).
  var footer: String {
    switch self {
    case .granted: SettingsFooter.microphoneGranted
    case .denied: SettingsFooter.microphoneDenied
    case .notDetermined: SettingsFooter.microphoneNotDetermined
    }
  }
}

extension DictationRecorder {
  /// The one action that clears the current blocker, as a decision the model makes and a view
  /// renders. **The choice of which action a blocker needs, and its wording, is the model's**; the
  /// view maps each case to a control (a link, a button, a progress bar) and wires it to the
  /// recorder. `nil` when nothing is blocked, or the blocker is one a person cannot act on here
  /// (`unavailable`). This is the spine rule from AGENTS.md: the view maps a model value to a
  /// subview and never decides what the value is.
  enum BlockerAction: Equatable {
    case openSettings
    case allowMicrophone
    case download(DictationModel)
    case downloading(DictationModel, Double)

    /// The label a person sees, a verb first (Apple's writing guidance).
    var title: String {
      switch self {
      case .openSettings: "Open Settings"
      case .allowMicrophone: "Allow Microphone Access"
      case .download(let model): "Download \(model.displayName)"
      case .downloading(let model, _): "Downloading \(model.displayName)"
      }
    }
  }

  var blockerAction: BlockerAction? {
    guard case .blocked(let blocker) = state else { return nil }
    switch blocker {
    case .fullAccessOff, .microphoneDenied: return .openSettings
    case .microphoneNotAsked: return .allowMicrophone
    case .modelNotDownloaded(let model): return .download(model)
    case .modelDownloading(let model, let fraction): return .downloading(model, fraction)
    case .unavailable: return nil
    }
  }

  /// The secondary line under a model's name in the picker: for the selected, downloaded model, the
  /// Model row's own value, so the picker and the indicator agree; otherwise
  /// the model's description, while a download's progress rides the trailing control.
  func readinessLine(for model: DictationModel) -> String {
    guard model.id == selectedModel?.id, availability[model] == .ready else { return model.detail }
    return isModelResident || isLoadingModel ? modelValue : "On this device"
  }
}

extension DictationRecorder.DictationState {
  /// The one line the "Status" row shows, identical on every screen so the reading of a
  /// dictation is the same wherever it is read.
  var headline: String {
    switch self {
    case .blocked(.fullAccessOff): return "Full Access off"
    case .blocked(.microphoneNotAsked), .blocked(.microphoneDenied): return "Microphone access needed"
    case .blocked(.modelNotDownloaded(let model)): return "\(model.displayName) not downloaded"
    case .blocked(.modelDownloading(let model, _)): return "Downloading \(model.displayName)"
    case .blocked(.unavailable(let why)): return why
    case .ready: return "Ready"
    case .preparing: return "Starting"
    // "Dictating", the word `DictationStatus` gives every other surface, so the state reads the
    // same everywhere (the word, SPEC.md A.112).
    case .listening: return "Dictating"
    case .finishing: return "Finishing"
    case .failed(let why): return why
    }
  }

  /// The sentence under the status, saying what to do next. Written for the public
  /// (AGENTS.md): every blocked state names the one action that clears it, so no state is a
  /// dead end.
  var guidance: String {
    switch self {
    case .blocked(.fullAccessOff):
      return
        "Turn on Full Access for \(Branding.displayName) in Settings; without it, holding "
        + "the return key cannot start a dictation."
    case .blocked(.microphoneNotAsked), .blocked(.microphoneDenied):
      return "Allow microphone access for \(Branding.displayName) to dictate."
    case .blocked(.modelNotDownloaded):
      return "Download the model to dictate. It is downloaded once and then runs on this device."
    case .blocked(.modelDownloading):
      return "The model is downloading. Dictation starts on its own when it is ready."
    case .blocked(.unavailable):
      return "Dictation is not available on this device."
    case .ready:
      // Both keyboards start a dictation, so the guidance names both ways in (SPEC.md A.99, A.112).
      return "Hold the return key, or tap Start Dictation on the voice keyboard."
    case .preparing:
      return "Getting the microphone and model ready."
    case .listening:
      return "Speak now. Go back to where you were typing to see the words."
    case .finishing:
      return "Finishing the last words."
    case .failed:
      return "Start a dictation from the keyboard to try again."
    }
  }

  /// A compact one-token label for the diagnostic report — the case, and the blocker or error
  /// inside it — kept short and unlocalised because it is read by whoever is debugging, not by
  /// the person dictating.
  var diagnosticLabel: String {
    switch self {
    case .blocked(let blocker): "blocked(\(blocker))"
    case .ready: "ready"
    case .preparing: "preparing"
    case .listening: "listening"
    case .finishing: "finishing"
    case .failed(let why): "failed(\(why))"
    }
  }
}
