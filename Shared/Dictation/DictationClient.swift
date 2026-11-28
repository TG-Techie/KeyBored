// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md Appendix A.91 — the dictation trial, and the iOS state cases this handles.
//   TypeWhisper iOS documentation, read 2026-09-11: "TypeWhisper opens and starts a
//   keyboard recording. Use the previous-app link at the top left to return to the
//   original text field." and "keep the TypeWhisper keyboard selected until insertion
//   finishes."
//   Wispr Flow, "Set up the Flow keyboard on iPhone", read 2026-09-11: "activating the
//   microphone from the Flow keyboard may take you to the Wispr Flow app. Swipe right on
//   the bottom bar to return to your previous app — dictation continues once you're back."

import Foundation
import os

/// Where the keyboard reads a dictation from and leaves its one request. A protocol so
/// the client can be tested against strings rather than an app group.
public protocol DictationStore: AnyObject {
  func transcript() -> DictationTranscript?
  /// Answers whether the request landed. It does not from a keyboard without Full Access.
  func requestStop(_ session: UUID) -> Bool
  /// Whether a stop for `session` is waiting in the container. The app keeps a stop there until it has
  /// written the `.finished` that answers it, so this is true for the whole time a dictation is being
  /// ended — the one record that it is ending, which a presentation reads so it does not adopt it.
  func stopPending(for session: UUID) -> Bool
  /// Asks the app to begin a dictation without being opened. Answers whether the request landed,
  /// which it does not from a keyboard without Full Access. Only an armed app reads it.
  func requestStart(_ session: UUID) -> Bool
  /// Asks the armed app to turn off the microphone: release the tap and unload the model, ending a
  /// dictation in progress with it. Turn Off Microphone, as distinct from `requestStop`'s Stop
  /// Dictation (SPEC.md A.91, A.112). Answers whether the request landed.
  func requestDisarm() -> Bool
  /// Asks the armed app to pause the dictation in progress, or to resume it. Answers whether it landed.
  func requestPause(_ paused: Bool) -> Bool
  /// The app's last stamp that it holds the microphone, and whether its dictation is paused, or `nil` when it
  /// never has. Its freshness says whether the mic is held and whether a start can skip the URL.
  func armedHeartbeat() -> ArmedHeartbeat?
  /// Removes a finished transcript so that no later presentation inserts it again.
  func consume(_ session: UUID)
  /// Records how much of `session` this keyboard has delivered to the field (the delivered mark), so a
  /// keyboard that adopts the dictation after a teardown restores the baseline and does not re-insert
  /// what already reached a field (SPEC.md A.91). Needs Full Access to land, like the requests above.
  func recordDelivered(_ session: UUID, inserted: String, revision: Int)
  /// The delivered mark for `session`, or `nil` when none was written — a cold-open dictation this
  /// process never typed into, where adopting inserts the whole transcript (the 0.0.72 rule).
  func delivered(for session: UUID) -> DictationDelivery?
}

/// The real store: the files in the app group.
public final class SharedDictationStore: DictationStore {
  public init() {}
  public func transcript() -> DictationTranscript? { DictationHandoff.transcript() }
  public func requestStop(_ session: UUID) -> Bool {
    DictationHandoff.write(DictationRequest(session: session, action: .stop))
  }
  public func requestStart(_ session: UUID) -> Bool {
    DictationHandoff.write(DictationRequest(session: session, action: .start))
  }
  public func stopPending(for session: UUID) -> Bool {
    guard let request = DictationHandoff.request() else { return false }
    return request.session == session && request.action == .stop
  }
  public func requestDisarm() -> Bool {
    // Disarm ends whatever the one microphone is doing, so the session it names is not matched by
    // the app; a fresh id keeps the request well-formed (SPEC.md A.91).
    DictationHandoff.write(DictationRequest(session: UUID(), action: .disarm))
  }
  public func requestPause(_ paused: Bool) -> Bool {
    DictationHandoff.write(DictationRequest(session: UUID(), action: paused ? .pause : .resume))
  }
  public func armedHeartbeat() -> ArmedHeartbeat? { DictationHandoff.armedHeartbeat() }
  public func consume(_ session: UUID) {
    guard DictationHandoff.transcript()?.session == session else { return }
    DictationHandoff.clear()
  }
  public func recordDelivered(_ session: UUID, inserted: String, revision: Int) {
    DictationHandoff.write(
      DictationDelivery(session: session, revision: revision, inserted: inserted))
  }
  public func delivered(for session: UUID) -> DictationDelivery? {
    guard let delivery = DictationHandoff.delivery(), delivery.session == session else { return nil }
    return delivery
  }
}

/// The keyboard's half of a dictation: it asks the app to start, follows what the app
/// writes into the host field, and asks the app to stop.
///
/// **It knows nothing about audio, engines or models, and nothing about which key started
/// it.** Those are the app's `DictationRecorder` and `KeyboardView`'s hold respectively.
/// The trigger of holding is internal to the keyboard module, separate from the dictation module,
/// so the two meet at a streaming interface and a stop interface. The streaming interface is `poll()` reading a
/// `DictationTranscript`; the stop interface is `stop()`.
///
/// **The iOS state this is written around.** Starting a dictation brings the app to the
/// front, which dismisses the keyboard, and iOS may tear this process down while the app is
/// up. So a client cannot assume it will be the one that sees the text arrive: any client
/// that is presented while the container holds a live dictation adopts it, inserting
/// everything the transcript shows so far, because nothing was inserted before the jump.
/// The same rule covers the person coming back into a different app: the text lands in
/// whichever field has the keyboard, which is what both references do.
@MainActor
public final class DictationClient {
  public enum Phase: Equatable, Sendable {
    case idle
    /// The app has been asked to open; nothing has been inserted yet.
    case starting(UUID)
    /// The app is capturing and this client is inserting what arrives.
    case listening(UUID)
    /// Stop was asked for; the app's final revision is still to come.
    case stopping(UUID)
    /// The start did not happen, or a live dictation ended abnormally: the strip shows the
    /// reason and a tap dismisses it. This is what makes a start bounded — it never spins
    /// forever — and what surfaces a failure rather than clearing it in silence. The string is the line shown on the strip.
    case failed(String)
  }

  /// How fresh the container's `.listening` must be to count as a live capture. The app rewrites
  /// it every second while capturing (its heartbeat), so a `.listening` older than this was left
  /// by a process that is gone: it is cleared, not adopted, so a tap never lands on a dead
  /// dictation and the red bar does not reappear on every presentation.
  public var livenessWindow: TimeInterval = 3

  /// How long a start may sit with no transcript from the app before the strip shows a
  /// dismissable failure. Longer than a cold open that loads a model, short enough that a start
  /// the app never answered does not spin indefinitely.
  public var startTimeout: TimeInterval = 15
  private var startDeadline: Date?

  /// How long the strip stays on "Stopping..." before it shows a dismissable failure. A stop is
  /// acknowledged by the app writing its terminal transcript; if none arrives by this deadline the
  /// request was missed (or the app is gone), and the person sees that rather than a strip that
  /// spins forever. Generous enough to cover a long dictation's finalise, which runs with the
  /// heartbeat off. Owed: the code cause of a genuinely missed request (SPEC.md A.91).
  public var stopTimeout: TimeInterval = 10
  private var stopDeadline: Date?

  public private(set) var phase: Phase = .idle {
    didSet {
      guard phase != oldValue else { return }
      scheduleLivePoll()
      statusChanged()
    }
  }

  /// The name and size of the model the app is transcribing with, e.g. "Whisper Base", read from
  /// the transcript the app writes. The strip names it while transcribing; `nil` when nothing is
  /// live or the app has not yet named it. It is the app's one reading crossing the container, not
  /// a second one the keyboard derives. A change fires `onChange` so the strip
  /// refreshes when the model is first named even though the phase has not moved.
  public private(set) var activeModel: String? {
    didSet { if activeModel != oldValue { statusChanged() } }
  }

  /// What the app's microphone is doing, in every phase, read from its heartbeat (`pollMicrophone`).
  /// `.off` without Full Access, because the keyboard cannot then reach the container.
  public private(set) var microphone: DictationStatus.Microphone = .off {
    didSet { if microphone != oldValue { statusChanged() } }
  }

  /// Whether the app's dictation is paused, read from the same heartbeat.
  private var paused = false {
    didSet { if paused != oldValue { statusChanged() } }
  }

  /// The one value both keyboards draw (SPEC.md A.100).
  public var status: DictationStatus {
    let dictation: DictationStatus.Dictation? =
      switch phase {
      case .idle: nil
      case .starting: .starting
      case .listening: paused ? .paused(model: activeModel) : .live(model: activeModel)
      case .stopping: .stopping
      case .failed(let reason): .failed(reason)
      }
    return DictationStatus(
      microphone: microphone, dictation: dictation, hasFullAccess: hasFullAccess())
  }

  /// Called when `status` changes.
  public var onChange: (() -> Void)?

  /// The tap for the moment words start being written (SPEC.md A.102). The client feeds it, so
  /// both keyboards give it at the same moment and neither controller tracks a previous status.
  private let feedback: DictationFeedback?

  private func statusChanged() {
    feedback?.follow(status)
    onChange?()
  }

  private let document: TextDocument
  private let store: DictationStore
  private let open: (URL) -> Void
  private let hasFullAccess: () -> Bool
  private var follower = TranscriptFollower()

  /// The keyboard's own side of the loop, which has no other window: the extension draws in
  /// a host process and cannot be inspected from a screen. This is what a device reading
  /// reads. Same subsystem as the app's recorder, a different category so the two halves
  /// separate.
  private let log = Logger(subsystem: "com.tg-techie.app.keybored", category: "dictation-kb")

  /// - Parameters:
  ///   - document: where the text goes; the same `TextDocument` the controller types into.
  ///   - store: the container, or a fake.
  ///   - hasFullAccess: asked at each start, because the stop request and, on iOS 26,
  ///     opening the app both need it (A.91). Without it the hold does nothing and the
  ///     app's own screen says why.
  ///   - open: how this process opens a URL. A keyboard extension has no
  ///     `UIApplication`; the controller finds one on the responder chain.
  ///   - feedback: the tap when words start being written; `nil` in tests that do not count it.
  public init(
    document: TextDocument,
    store: DictationStore,
    hasFullAccess: @escaping () -> Bool,
    open: @escaping (URL) -> Void,
    feedback: DictationFeedback? = nil,
  ) {
    self.document = document
    self.store = store
    self.hasFullAccess = hasFullAccess
    self.open = open
    self.feedback = feedback
  }

  public var isActive: Bool { phase != .idle }

  /// Why a hold could not begin a dictation.
  ///
  /// **The keyboard can know exactly one of these at the moment of the hold, which is why
  /// there is one case.** Opening the app needs Full Access, so without it the hold cannot
  /// even reach the app, and the app's own screen — the one 0.0.54 made say why a start is
  /// blocked — never comes up to say it. Every other prerequisite (the microphone, a model)
  /// is the app's to surface once it is open, so the keyboard does not, and cannot, name them
  /// here. The type is an enum rather than a bool so a later reason has a place to go without
  /// the callers changing shape.
  public enum StartBlock: Equatable, Sendable {
    case fullAccessOff
  }

  /// What a hold on the trigger key does: starts when idle, stops otherwise.
  ///
  /// **Returns the reason a start could not happen**, so the keyboard can say so on the strip
  /// rather than the hold failing in silence; `nil` when it started, stopped, or was already
  /// stopping. Only a start can be blocked, so a stop always returns `nil`.
  @discardableResult
  public func toggle() -> StartBlock? {
    switch phase {
    case .idle: return begin()
    case .starting, .listening:
      stop()
      return nil
    case .stopping:
      return nil
    case .failed:
      // A hold on a shown failure clears it and starts fresh, so the person is never stuck
      // holding against a notice that will not move.
      phase = .idle
      return begin()
    }
  }

  /// Stop Dictation: ends the dictation and leaves the microphone as it is, or dismisses a shown
  /// failure. Nothing while already stopping.
  public func stopDictation() {
    switch phase {
    case .starting, .listening: stop()
    case .failed: phase = .idle
    case .idle, .stopping: break
    }
  }

  /// Turn Off Microphone: asks the app to release the microphone, ending any dictation with it, in
  /// one tap from any phase (the name is in SPEC.md A.112). The app finishes a live dictation before it releases the
  /// mic, so its words are delivered, and this client follows that to the end as it would a stop. A
  /// dictation still starting has typed nothing and the disarm ends it in the app, so the client
  /// leaves it at once rather than waiting out the start deadline into a failure that did not happen.
  public func turnOffMicrophone() {
    guard status.canTurnOffMicrophone, store.requestDisarm() else { return }
    microphone = .off
    paused = false
    switch phase {
    case .listening(let session):
      stopDeadline = Date().addingTimeInterval(stopTimeout)
      phase = .stopping(session)
    case .starting:
      activeModel = nil
      phase = .idle
    case .idle, .stopping, .failed:
      break
    }
  }

  /// Reads the app's microphone into `microphone`. Polled once a second for as long as the keyboard
  /// is presented, because the mic outlives a dictation. The app removes the heartbeat when it lets
  /// go of the mic, so a release reads at once.
  public func pollMicrophone() {
    guard hasFullAccess(), let heartbeat = freshHeartbeat() else {
      microphone = .off
      paused = false
      return
    }
    microphone = .on
    paused = heartbeat.paused
  }

  /// Pause and Resume: the microphone stays held and the dictation stays in progress, and what is
  /// heard is not typed while paused.
  public func setPaused(_ paused: Bool) {
    guard paused ? status.canPause : status.canResume, store.requestPause(paused) else { return }
    self.paused = paused
  }

  // MARK: - Presentation, and the polls it runs

  /// Ten times a second while a dictation is live: a file read and a revision compare.
  private static let livePollInterval: TimeInterval = 0.1
  /// Once a second while presented, so the mic reading follows the app.
  private static let microphonePollInterval: TimeInterval = 1
  private var livePoll: Timer?
  private var microphonePoll: Timer?

  /// The keyboard appeared: adopt a live dictation if there is one, read the mic, and keep reading
  /// it while presented. Both keyboards call this and `dismiss`, and nothing else about polling.
  public func present() {
    // What is already true when the keyboard appears is a look, not a change: no tap for it.
    feedback?.reset()
    feedback?.follow(status)
    didPresent()
    pollMicrophone()
    microphonePoll?.invalidate()
    microphonePoll = repeating(Self.microphonePollInterval) { $0.pollMicrophone() }
  }

  public func dismiss() {
    microphonePoll?.invalidate()
    microphonePoll = nil
    willDismiss()
  }

  private func scheduleLivePoll() {
    livePoll?.invalidate()
    livePoll = isActive ? repeating(Self.livePollInterval) { $0.poll() } : nil
  }

  private func repeating(
    _ interval: TimeInterval, _ tick: @escaping @MainActor (DictationClient) -> Void,
  ) -> Timer {
    let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { if let self { tick(self) } }
    }
    RunLoop.main.add(timer, forMode: .common)
    return timer
  }

  /// How fresh the app's heartbeat must be to count as a held mic. Older than this, it was left by a
  /// process iOS has reclaimed, and only the URL can bring the app back up to capture.
  public var armedLivenessWindow: TimeInterval = 3

  private func freshHeartbeat() -> ArmedHeartbeat? {
    guard let heartbeat = store.armedHeartbeat(),
      Date().timeIntervalSince(heartbeat.at) < armedLivenessWindow
    else { return nil }
    return heartbeat
  }

  private func appIsArmed() -> Bool { freshHeartbeat() != nil }

  /// Starts a fresh session. Nothing is inserted until the app writes. Returns the reason it could
  /// not, or `nil` on success.
  ///
  /// **Two ways to start, chosen by whether the app is armed.** An armed app is alive in the
  /// background with the microphone open, so a `.start` request over the container begins it without
  /// bringing it to the front and focus stays in the host (SPEC.md A.91). An app that is not armed is
  /// not running, and a file cannot wake it, so the `borekey://dictate` URL opens it — the cold path,
  /// and the only one before the app is armed for the first time.
  @discardableResult
  public func begin() -> StartBlock? {
    guard phase == .idle else { return nil }
    guard hasFullAccess() else {
      log.notice("hold ignored: Full Access is off")
      return .fullAccessOff
    }
    let session = UUID()
    follower = TranscriptFollower()
    activeModel = nil
    phase = .starting(session)
    startDeadline = Date().addingTimeInterval(startTimeout)
    if appIsArmed(), store.requestStart(session) {
      log.notice("app is armed; starting over the container without opening it")
    } else {
      log.notice("app is not armed; opening it for a dictation")
      open(DictationHandoff.startURL(for: session))
    }
    return nil
  }

  /// What a presentation of the voice keyboard does: starts a dictation **only when the app is
  /// armed**, so the start goes over the container and focus stays in the host. Returns whether it
  /// started.
  ///
  /// **A presentation never takes the cold path, by construction.** Opening the app from an appear
  /// would bring the app to the front, the person would swipe back, the keyboard would present
  /// again, and the app would open again: a loop with no way out but switching keyboards. So from
  /// cold the voice keyboard waits for a tap, which is `begin()`, and once that first dictation has
  /// armed the app every later presentation starts on its own (SPEC.md A.99).
  ///
  /// Called after `didPresent()`, which may already have adopted a live dictation; the `.idle`
  /// guard is what keeps an adopted session from being superseded by a fresh one.
  @discardableResult
  public func beginIfArmed() -> Bool {
    guard phase == .idle, hasFullAccess(), appIsArmed() else { return false }
    return begin() == nil
  }

  /// Asks the app to finish. The final text still arrives through `poll()`. Arms the stop deadline
  /// so a request the app never confirms surfaces on the strip rather than leaving it on
  /// "Stopping..." forever.
  public func stop() {
    guard let session = currentSession, phase != .stopping(session) else { return }
    if store.requestStop(session) {
      stopDeadline = Date().addingTimeInterval(stopTimeout)
      phase = .stopping(session)
    }
  }

  /// Called when the keyboard is about to be dismissed: ends a dictation this keyboard has been
  /// typing into, so it cannot be replayed into another app.
  ///
  /// **It stops only a dictation whose text this keyboard has already put into the field in front of
  /// the person, and that is what makes it fail toward inserting rather than withholding.** A
  /// dismissal has two causes that matter here. One is the person leaving a field the keyboard was
  /// typing into — switching apps, or submitting a field that then closes — after which the live
  /// transcript, if left running, is adopted by whatever keyboard presents next, replaying app A's
  /// words into app B, as reported on a device. The other is the cold-open handoff: the keyboard opened the app to capture and is being
  /// torn down, having inserted nothing yet, and that dictation must survive to be adopted on return.
  ///
  /// The two are told apart by the one fact that is always reliable in this process: whether this
  /// client has inserted any of this dictation's text (`phase == .listening` and the follower has
  /// inserted). If it has, the person is leaving a field we typed into, so the dictation and the app's
  /// capture are ended. If it has not — a `.starting` cold open, or an adoption before its first word —
  /// nothing is stopped, because stopping a dictation with nothing inserted yet withholds the whole of
  /// it, which is the 0.0.72 failure. So the guard can only ever end a dictation whose text is already
  /// placed; it has no path that withholds. What it does not close is a still-live cold-open dictation
  /// the person carries from the app straight into a *different* app, which no keyboard can tell from a
  /// return to the original field, because the extension is given no host identity and
  /// `documentIdentifier` does not survive the teardown (SPEC.md A.91).
  ///
  /// **The stop is the whole of it: nothing is cleared here.** The stop request is the record that this
  /// dictation is ending, and the app keeps it until the `.finished` that answers it is written, so a
  /// presentation in between reads it and does not adopt (`didPresent`); the `.finished` is then cleared
  /// by whichever presentation finds it. Clearing here as well is what 0.0.77 to 0.0.80 did, and
  /// `DictationHandoff.clear()` takes the request with the transcript: the stop was gone before the app
  /// could read it, the app kept transcribing, and the next presentation adopted the live dictation with
  /// its delivered mark deleted too, typing the whole transcript again after the copy already in the
  /// field (SPEC.md A.94b).
  public func willDismiss() {
    guard let session = currentSession, case .listening = phase, !follower.inserted.isEmpty else {
      return
    }
    log.notice("keyboard dismissed while typing a dictation; ending it so it does not replay elsewhere")
    store.requestStop(session)
    activeModel = nil
    phase = .idle
  }

  /// Called when the keyboard is presented: takes over a dictation the app is *still running*
  /// for a session this process has not seen, so live text lands even if the process that
  /// started it is gone.
  ///
  /// **Only a live `.listening` is adopted here; a terminal transcript never is.** A `.finished`
  /// or `.failed` transcript belongs to the keyboard that followed its session live, through
  /// `poll`, which is session-guarded. A fresh presentation did not start that session, so
  /// adopting its terminal transcript inserted a previous dictation's text into whatever field
  /// was now frontmost — the 0.0.66 replay, where text from a use in another app arrived in the
  /// next field after the message it belonged to had been sent. So a terminal
  /// transcript found on present is cleared, never inserted, which also stops any later
  /// presentation from finding it.
  public func didPresent() {
    guard hasFullAccess() else { return }
    // A session already live on THIS instance means the keyboard was backgrounded and re-presented
    // without being torn down — the person left the host and came back. Nothing to adopt: the follower
    // keeps its baseline, and `poll` reconciles against the field as it is now.
    if currentSession != nil { return }
    guard phase == .idle, let transcript = store.transcript() else { return }
    switch transcript.state {
    case .listening:
      // Only adopt a `.listening` the app is actively refreshing. A `.listening` whose heartbeat
      // has aged past the liveness window was left by a process that is gone, and adopting it is
      // the red bar that reappeared on every presentation with the mic off.
      // Derive from what is true now, not the last value written: a stale one is cleared.
      guard Date().timeIntervalSince(transcript.changed) < livenessWindow else {
        log.notice("ignoring stale listening on present")
        store.consume(transcript.session)
        return
      }
      // A dictation being ended — a keyboard was dismissed while typing it and asked the app to stop —
      // is not adopted. The app is finalising it and will write `.finished`, which a later presentation
      // clears; adopting it in between would type it into the field in front of the person again.
      guard !store.stopPending(for: transcript.session) else {
        log.notice("not adopting a dictation that is being stopped")
        return
      }
      // Adopt the live dictation, restoring the delivered mark as the follower's baseline. A fresh
      // keyboard cannot see what a torn-down one typed, so without the mark it would start empty and
      // re-insert the whole transcript into whatever field is frontmost — the multiple-paragraphs
      // replay of a dictation that was sent and then adopted after the app was killed. With the mark it continues from what was delivered, and `reconcile` (which reads
      // the field) drops anything the current field does not hold. A cold-open return has no mark,
      // so the baseline is empty and the whole transcript lands — the 0.0.72 rule, kept by
      // construction (SPEC.md A.91).
      log.notice("adopting a live dictation on present, restoring the delivered baseline")
      follower = Self.adoptingFollower(delivered: store.delivered(for: transcript.session))
      activeModel = transcript.model
      phase = .listening(transcript.session)
      poll()
    case .finished, .failed:
      // Not this keyboard's to insert: it did not start the session. Clear it so no later
      // presentation replays it, and insert nothing.
      log.notice("clearing a terminal dictation on present, not adopting it")
      activeModel = nil
      store.consume(transcript.session)
    }
  }

  /// Reads the container and brings the field up to date. Cheap when nothing changed:
  /// one file read and a revision compare.
  public func poll() {
    // Bounded start: the app answers a start by writing a transcript for this session. If none
    // has arrived by the deadline, the app never came up (the open failed, or it crashed on
    // launch) — show a dismissable failure instead of a strip that spins forever.
    if case .starting(let session) = phase, let deadline = startDeadline, Date() > deadline,
      store.transcript()?.session != session
    {
      log.notice("start timed out with no transcript from the app")
      activeModel = nil
      phase = .failed("Dictation didn’t start.")
      return
    }

    // Bounded stop: the app confirms a stop by writing its terminal transcript. If none has arrived
    // by the deadline, the request was missed or the app is gone — show a dismissable failure rather
    // than leaving the strip on "Stopping..." forever. A terminal transcript that IS present falls
    // through to the terminal handling below, which applies the last edit and clears the strip.
    if case .stopping(let session) = phase, let deadline = stopDeadline, Date() > deadline {
      let terminal = store.transcript().map { $0.session == session && $0.isTerminal } ?? false
      if !terminal {
        log.notice("stop not confirmed by the app before the deadline")
        stopDeadline = nil
        store.consume(session)
        activeModel = nil
        phase = .failed("Dictation didn’t stop.")
        return
      }
    }

    guard let session = currentSession, let transcript = store.transcript(),
      transcript.session == session
    else { return }
    // The app's one reading of which model is transcribing, so the strip can name it.
    activeModel = transcript.model

    // A live `.listening` whose heartbeat has gone stale means the app died mid-dictation: end
    // the strip with a dismissable notice rather than following text that will never come. Only
    // while `.listening`: during `.stopping` the heartbeat is intentionally off while the engine
    // finalises, which for a long dictation can outlast the window, and that is not a death.
    if case .listening = phase, transcript.state == .listening,
      Date().timeIntervalSince(transcript.changed) > livenessWindow
    {
      log.notice("listening went stale mid-dictation; app appears gone")
      store.consume(session)
      activeModel = nil
      phase = .failed("Dictation stopped.")
      return
    }

    if case .starting = phase {
      phase = .listening(session)
      log.notice("first transcript arrived, following it into the field")
    }

    // Reconcile against the field as it actually is: a correction rewrites only text still at the
    // caret, where the field has moved on (a hand edit, the caret moved) the follower re-anchors and
    // writes only new speech, and where the field has emptied under the clip (a send, a clear, a
    // different field) the clip is closed (TranscriptFollower.reconcile). A `nil` context is nothing
    // before the caret, the reading `KeyboardController` makes too: it is what Messages and Safari
    // report there, measured (SPEC.md A.87), and an emptied field after a send is exactly that.
    switch follower.reconcile(transcript, fieldBefore: document.textBeforeInput ?? "") {
    case .edit(let edit)?:
      for _ in 0..<edit.deleteBackward { document.deleteBackward() }
      if !edit.insert.isEmpty { document.insertText(edit.insert) }
    case .closed?:
      carryOn(afterClosing: session, transcript)
      return
    case nil:
      break
    }
    // Persist the delivered mark so a keyboard that adopts this dictation after a teardown restores
    // the baseline rather than re-inserting everything. Only while live: a terminal transcript is
    // consumed just below, which clears the mark. `reconcile` advances the follower's revision to the
    // transcript's exactly when it processes it, so this records only a revision actually reconciled.
    if !transcript.isTerminal, follower.revision == transcript.revision {
      store.recordDelivered(session, inserted: follower.inserted, revision: transcript.revision)
    }

    if transcript.isTerminal {
      // The last edit is applied above; now leave the strip. A failure is shown and dismissable so
      // the person sees why the text stopped; a finish just clears, since the text is already in.
      store.consume(session)
      activeModel = nil
      if transcript.state == .failed {
        log.notice("dictation failed, showing notice")
        phase = .failed(transcript.failure ?? "Dictation failed.")
      } else {
        log.notice("dictation finished, consumed")
        phase = .idle
      }
    }
  }

  /// The follower to adopt a live dictation with: seeded from the delivered mark when one survives a
  /// teardown, so already-delivered text is not re-inserted; empty for a cold-open return, where the
  /// whole transcript still lands (SPEC.md A.91).
  /// The field emptied under the clip, so nothing more of `session` is written: not a correction, and
  /// not the words the engine reads after the send, which were said for the message that was sent.
  ///
  /// **A live dictation carries on as a new transcription.** The dictation does not end at a send;
  /// the chunk of dictated text that was sent is cleared from anything that will be written back.
  /// The transcript has no boundary between the sent message and what is
  /// said next, and the app's engines re-read the whole run, so the only boundary that can be drawn is
  /// a new transcription: a start for a fresh session, which the armed app takes as superseding the
  /// live one (`DictationRecorder.watchRequests`). The microphone stays open throughout. A dictation
  /// the person already asked to stop simply ends here; its final reading is the sent message's too.
  private func carryOn(afterClosing session: UUID, _ transcript: DictationTranscript) {
    log.notice("the field emptied under the dictation; not writing the rest of that clip")
    activeModel = nil
    if transcript.isTerminal { store.consume(session) }
    guard case .listening = phase, !transcript.isTerminal else {
      phase = .idle
      return
    }
    phase = .idle
    begin()
  }

  private static func adoptingFollower(delivered: DictationDelivery?) -> TranscriptFollower {
    guard let delivered else { return TranscriptFollower() }
    return TranscriptFollower(inserted: delivered.inserted, revision: delivered.revision)
  }

  private var currentSession: UUID? {
    switch phase {
    case .idle, .failed: return nil
    case .starting(let s), .listening(let s), .stopping(let s): return s
    }
  }
}
