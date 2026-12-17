// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md Appendix A.91 — the dictation trial. The keyboard's half is tested here with
//   strings in place of the container and a field in place of the host; the app's half
//   needs a microphone and is read on a device.

import AVFoundation
import CoreGraphics
import Foundation
import Testing
import UIKit

@testable import KeyBored

// MARK: - The arithmetic

/// Applies a follower edit to a plain string standing in for the field's text before the caret, so a
/// test drives the whole reconcile loop the way `poll` does: reconcile, apply, feed the result back.
private func applyEdit(_ step: TranscriptFollower.Step?, to field: inout String) {
  guard case .edit(let edit)? = step else { return }
  field.removeLast(edit.deleteBackward)
  field += edit.insert
}

@Test func aFollowerInsertsWhatIsNewAndDeletesOnlyWhatChanged() {
  var follower = TranscriptFollower()
  var field = ""
  let session = UUID()
  let first = DictationTranscript(
    session: session, revision: 1, settled: "", volatile: "hello wor", state: .listening)
  let e1 = follower.reconcile(first, fieldBefore: field)
  #expect(e1 == .edit(.init(deleteBackward: 0, insert: "hello wor")))
  applyEdit(e1, to: &field)

  // The engine revises its volatile tail: only what differs is retyped, and only because the field
  // still holds "wor" at the caret.
  let second = DictationTranscript(
    session: session, revision: 2, settled: "hello ", volatile: "there", state: .listening)
  let e2 = follower.reconcile(second, fieldBefore: field)
  #expect(e2 == .edit(.init(deleteBackward: 3, insert: "there")))
  applyEdit(e2, to: &field)
  #expect(field == "hello there")

  // The same revision again is nothing to do.
  #expect(follower.reconcile(second, fieldBefore: field) == nil)

  // A tail that only grows costs no deletes.
  let third = DictationTranscript(
    session: session, revision: 3, settled: "hello ", volatile: "there you", state: .listening)
  let e3 = follower.reconcile(third, fieldBefore: field)
  #expect(e3 == .edit(.init(deleteBackward: 0, insert: " you")))
  applyEdit(e3, to: &field)

  // A final result that agrees is nothing to do; an empty append is nil, not an empty edit.
  let final = DictationTranscript(
    session: session, revision: 4, settled: "hello there you", volatile: "", state: .finished)
  #expect(follower.reconcile(final, fieldBefore: field) == nil)
}

// MARK: - A clip meets the text before it

@Test(arguments: [
  // The two specimens, measured 2026-11-27: each was a second dictation joined onto the first.
  ("on the", "the lazy dog", " "),
  ("five.", "On the simulator", " "),
  // The caret already begins a word.
  ("", "hello", ""),
  ("Dear ", "hello", ""),
  ("line\n", "hello", ""),
  ("go (", "hello", ""),
  ("say \u{201C}", "hello", ""),
  // A straight quote takes the space when it closed and none when it opened.
  ("say \"", "hello", ""),
  ("\"done\"", "and then", " "),
  // A clip that opens with a mark which attaches to what precedes it.
  ("hello", ", there", ""),
  ("hello", ".", ""),
  ("hello", " there", ""),
])
func aClipTakesASpaceOnlyWhereItWouldJoinAWord(before: String, clip: String, separator: String) {
  #expect(TranscriptFollower.separator(before: before, clip: clip) == separator)
}

@Test func theSpaceBeforeAClipIsWrittenOnceAndNeverRewritten() {
  // The space is the field's, not the transcript's: a correction of the clip's first word deletes back
  // to the space and no further, and the delivered account is the clip alone.
  var follower = TranscriptFollower()
  var field = "on the"
  let session = UUID()
  let first = DictationTranscript(
    session: session, revision: 1, settled: "", volatile: "teh lazy", state: .listening)
  applyEdit(follower.reconcile(first, fieldBefore: field), to: &field)
  #expect(field == "on the teh lazy")
  #expect(follower.inserted == "teh lazy")
  let rewrite = DictationTranscript(
    session: session, revision: 2, settled: "", volatile: "the lazy dog", state: .listening)
  applyEdit(follower.reconcile(rewrite, fieldBefore: field), to: &field)
  #expect(field == "on the the lazy dog")
}

// MARK: - The follower reads the field before it rewrites (SPEC.md A.91)

@Test func aSendClosesTheClipAndNothingMoreOfItIsWritten() {
  // The specimen (0.0.77): dictated text was sent, the field emptied, and the
  // engine's finalize correction landed the tail back in the empty field. And its sequel (0.0.81): the words the engine read after the send, an extension rather than a correction, landed
  // as an append. With nothing before the caret the field holds none of the clip, so the clip closes
  // and neither is written (SPEC.md A.94c).
  var follower = TranscriptFollower()
  var field = ""
  let session = UUID()
  let live = DictationTranscript(
    session: session, revision: 1, settled: "by name", volatile: ". Period. Ping",
    state: .listening)
  applyEdit(follower.reconcile(live, fieldBefore: field), to: &field)
  #expect(field == "by name. Period. Ping")

  field = ""  // sent

  // A correction and an extension of the sent clip, in either order: the first closes, the rest are
  // nothing to do.
  let correction = DictationTranscript(
    session: session, revision: 2, settled: "by name", volatile: ", period, ping",
    state: .listening)
  #expect(follower.reconcile(correction, fieldBefore: field) == .closed)
  #expect(follower.isClosed)
  let extension_ = DictationTranscript(
    session: session, revision: 3, settled: "by name", volatile: ", period, ping me", state: .listening)
  #expect(follower.reconcile(extension_, fieldBefore: field) == nil)
  #expect(field == "")
}

@Test func aSendClosesTheClipEvenWhenWhatFollowsOnlyExtendsIt() {
  var follower = TranscriptFollower()
  var field = ""
  let session = UUID()
  applyEdit(
    follower.reconcile(
      DictationTranscript(
        session: session, revision: 1, settled: "", volatile: "the clip", state: .listening),
      fieldBefore: field), to: &field)
  field = ""  // sent
  let tail = DictationTranscript(
    session: session, revision: 2, settled: "", volatile: "the clip and its tail", state: .listening)
  #expect(follower.reconcile(tail, fieldBefore: field) == .closed, "an extension was let through as an append")
}

@Test func aDictationIntoAnEmptyFieldIsNotClosedBeforeItHasWritten() {
  // Closing is about a clip that has written and is gone. A dictation that has not written yet starts
  // in an empty field as a matter of course.
  var follower = TranscriptFollower()
  let first = DictationTranscript(
    session: UUID(), revision: 1, settled: "", volatile: "hello", state: .listening)
  #expect(follower.reconcile(first, fieldBefore: "") == .edit(.init(deleteBackward: 0, insert: "hello")))
}

@Test func aHandEditOfTheDictatedTextIsNotFoughtByACorrection() {
  // The person deletes part of what was dictated; a later correction that would rewrite it finds the
  // field no longer ends with that text and re-anchors rather than deleting the person's edit.
  var follower = TranscriptFollower()
  var field = ""
  let session = UUID()
  applyEdit(
    follower.reconcile(
      DictationTranscript(
        session: session, revision: 1, settled: "", volatile: "teh quick", state: .listening),
      fieldBefore: field), to: &field)
  #expect(field == "teh quick")
  // The person hand-fixes "teh" and trims the tail: the field no longer ends with "quick".
  field = "the"
  let correction = DictationTranscript(
    session: session, revision: 2, settled: "", volatile: "teh quack", state: .listening)
  let edit = follower.reconcile(correction, fieldBefore: field)
  #expect(edit == nil)
  #expect(field == "the", "the hand edit is left alone")
}

@Test func aRewriteLongerThanTheReturnedContextStillApplies() {
  // documentContextBeforeInput is a bounded suffix, not the whole field. A correction whose deleted
  // text is longer than the returned context is consistent when the context is a suffix of it, and it
  // applies in full — withholding it would break never-withhold from the truncation side.
  let session = UUID()
  var field = "hello world"
  var follower = TranscriptFollower(inserted: "hello world", revision: 1)
  // The host returns only the last four characters, shorter than the eleven the correction rewrites.
  let truncated = String(field.suffix(4))
  #expect(truncated == "orld")
  let correction = DictationTranscript(
    session: session, revision: 2, settled: "HELLO WORLD", volatile: "", state: .listening)
  // toDelete ("hello world") is longer than the context ("orld"); the context is a suffix of it, so
  // the overlap is consistent and the full rewrite applies, deleting past the visible window.
  let edit = follower.reconcile(correction, fieldBefore: truncated)
  #expect(edit == .edit(.init(deleteBackward: 11, insert: "HELLO WORLD")))
  applyEdit(edit, to: &field)
  #expect(field == "HELLO WORLD")
}

@Test func aStartURLCarriesItsSessionAndNothingElseIsAStart() {
  let session = UUID()
  let url = DictationHandoff.startURL(for: session)
  #expect(url.scheme == "borekey")
  #expect(DictationHandoff.session(from: url) == session)
  #expect(DictationHandoff.session(from: URL(string: "borekey://settings")!) == nil)
  #expect(DictationHandoff.session(from: URL(string: "https://example.com/dictate?session=x")!) == nil)
}

// MARK: - The client against a fake container

@MainActor
private final class Field: TextDocument {
  private var contents = DocumentContents()
  var text: String { contents.text }
  /// What the host reports before the caret when that is not the field's contents: `.some(nil)` for a
  /// host that declines to say, `.some(text)` for a reading that has not caught up with an edit the
  /// host made itself. `nil` reads the field.
  var reportedContext: String??
  var textBeforeInput: String? { reportedContext ?? contents.before }
  var traits: DocumentTraits = .unspecified
  /// The field's identity, which a dictation binds to (SPEC.md A.91, target binding). Settable so a
  /// test can simulate the person tapping into a different field under a running keyboard.
  var documentIdentifier: UUID? = UUID()
  func insertText(_ text: String) { contents.insert(text) }
  func deleteBackward() { contents.deleteBackward() }
  func moveCursor(byCharacterOffset offset: Int) {
    contents.moveCursor(byCharacterOffset: offset)
  }
  /// Simulates the person tapping a different, empty field under a keyboard that stays up: the
  /// contents the keyboard reads are now empty and the field's identity changes.
  func switchToEmptyField() {
    contents = DocumentContents()
    documentIdentifier = UUID()
  }
  /// Simulates the field being emptied in place — a send, or a select-all-delete — without a change
  /// of identity.
  func emptyInPlace() { contents = DocumentContents() }
}

private final class FakeStore: DictationStore {
  var current: DictationTranscript?
  var stops: [UUID] = []
  var starts: [UUID] = []
  var consumed: [UUID] = []
  var canWrite = true
  /// When the app last stamped it is armed, or `nil` for an app that is not running. The client
  /// reads this to decide whether a start skips the URL.
  var armedAt: Date?
  func transcript() -> DictationTranscript? { current }
  /// The one request the container holds, as `request.json` does: the last one written, until the app
  /// takes it or `consume` clears it. `stops` and `starts` are the history; this is what the app can see.
  var pendingRequest: DictationRequest?
  func requestStop(_ session: UUID) -> Bool {
    guard canWrite else { return false }
    stops.append(session)
    pendingRequest = DictationRequest(session: session, action: .stop)
    return true
  }
  func requestStart(_ session: UUID) -> Bool {
    guard canWrite else { return false }
    starts.append(session)
    pendingRequest = DictationRequest(session: session, action: .start)
    return true
  }
  func stopPending(for session: UUID) -> Bool {
    pendingRequest?.session == session && pendingRequest?.action == .stop
  }
  var disarms = 0
  func requestDisarm() -> Bool {
    guard canWrite else { return false }
    disarms += 1
    return true
  }
  /// Whether the app's heartbeat says its dictation is paused.
  var armedPaused = false
  func armedHeartbeat() -> ArmedHeartbeat? {
    armedAt.map { ArmedHeartbeat(at: $0, paused: armedPaused) }
  }
  var pauses: [Bool] = []
  func requestPause(_ paused: Bool) -> Bool {
    guard canWrite else { return false }
    pauses.append(paused)
    return true
  }
  func consume(_ session: UUID) {
    consumed.append(session)
    // `DictationHandoff.clear()` removes the transcript, the request and the delivered mark together.
    if current?.session == session { current = nil }
    if delivery?.session == session { delivery = nil }
    pendingRequest = nil
  }
  /// The delivered mark, as the container would hold it: written on each edit, restored on adoption.
  var delivery: DictationDelivery?
  func recordDelivered(_ session: UUID, inserted: String, revision: Int) {
    guard canWrite else { return }
    delivery = DictationDelivery(session: session, revision: revision, inserted: inserted)
  }
  func delivered(for session: UUID) -> DictationDelivery? {
    guard let delivery, delivery.session == session else { return nil }
    return delivery
  }
}

@MainActor
private func makeClient(
  field: Field, store: FakeStore, fullAccess: Bool = true,
  feedback: DictationFeedback? = nil, opened: @escaping (URL) -> Void = { _ in },
) -> DictationClient {
  DictationClient(
    document: field, store: store, hasFullAccess: { fullAccess }, open: opened, feedback: feedback)
}

@MainActor
@Test func aHoldOpensTheAppAndTheTextFollowsTheTranscriptIntoTheField() {
  let field = Field()
  field.insertText("Dear ")
  let store = FakeStore()
  var opened: URL?
  let client = makeClient(field: field, store: store) { opened = $0 }

  client.toggle()
  guard let opened, let session = DictationHandoff.session(from: opened) else {
    Issue.record("the hold did not open the app on a start URL")
    return
  }
  #expect(client.phase == .starting(session))
  #expect(field.text == "Dear ")

  // The app writes as it hears.
  store.current = DictationTranscript(
    session: session, revision: 1, settled: "", volatile: "hel", state: .listening)
  client.poll()
  #expect(client.phase == .listening(session))
  #expect(field.text == "Dear hel")
  store.current = DictationTranscript(
    session: session, revision: 2, settled: "hello ", volatile: "there", state: .listening)
  client.poll()
  #expect(field.text == "Dear hello there")

  // A second hold is a stop request; the last revision still lands and ends it.
  client.toggle()
  #expect(store.stops == [session])
  #expect(client.phase == .stopping(session))
  store.current = DictationTranscript(
    session: session, revision: 3, settled: "hello there.", volatile: "", state: .finished)
  client.poll()
  #expect(field.text == "Dear hello there.")
  #expect(client.phase == .idle)
  #expect(store.consumed == [session])
}

@MainActor
@Test func twoDictationsInARowAreSeparatedByASpace() {
  // The specimen: a second dictation's first word landed against the first's last.
  let field = Field()
  let store = FakeStore()
  var opened: URL?
  let client = makeClient(field: field, store: store) { opened = $0 }
  for (index, words) in ["five.", "On the simulator"].enumerated() {
    opened = nil
    client.toggle()
    guard let opened, let session = DictationHandoff.session(from: opened) else {
      Issue.record("dictation \(index + 1) did not open the app on a start URL")
      return
    }
    store.current = DictationTranscript(
      session: session, revision: 1, settled: words, volatile: "", state: .finished)
    client.poll()
    #expect(client.phase == .idle)
  }
  #expect(field.text == "five. On the simulator")
}

@MainActor
@Test func theClientNamesTheModelTheAppIsTranscribingWith() {
  // The app names the model in the transcript it writes; the keyboard reads that one reading for
  // the strip rather than deriving a second. It is nil until the app says, and
  // clears when the dictation ends.
  let field = Field()
  let store = FakeStore()
  var opened: URL?
  let client = makeClient(field: field, store: store) { opened = $0 }

  client.toggle()
  guard let opened, let session = DictationHandoff.session(from: opened) else {
    Issue.record("the hold did not open the app on a start URL")
    return
  }
  #expect(client.activeModel == nil)

  store.current = DictationTranscript(
    session: session, revision: 1, settled: "", volatile: "hel", state: .listening,
    model: "Whisper Base")
  client.poll()
  #expect(client.activeModel == "Whisper Base")

  store.current = DictationTranscript(
    session: session, revision: 2, settled: "hello", volatile: "", state: .finished,
    model: "Whisper Base")
  client.poll()
  #expect(client.activeModel == nil, "the model name outlived the dictation")
}

@MainActor
@Test func aPresentedKeyboardAdoptsADictationTheAppIsRunning() {
  // The process that started it is gone; this one is fresh and the field is empty.
  let field = Field()
  let store = FakeStore()
  let session = UUID()
  store.current = DictationTranscript(
    session: session, revision: 4, settled: "so far ", volatile: "so good", state: .listening)
  let client = makeClient(field: field, store: store)
  client.didPresent()
  #expect(client.phase == .listening(session))
  #expect(field.text == "so far so good")
}

@MainActor
@Test func aStaleDictationIsNotAdopted() {
  let field = Field()
  let store = FakeStore()
  store.current = DictationTranscript(
    session: UUID(), revision: 1, settled: "old", volatile: "", state: .listening,
    changed: Date(timeIntervalSinceNow: -3600))
  let client = makeClient(field: field, store: store)
  client.didPresent()
  #expect(client.phase == .idle)
  #expect(field.text == "")
}

// MARK: - The armed no-URL start (SPEC.md A.91, keep-listening)

/// **On by default, and a stored choice is honoured.** The keep-listening setting decides whether
/// the app holds the microphone open between dictations; it defaults on, and the off case is the setting for those who do not want the mic held
/// open. Tested as the pure decision because a value a prior process persisted cannot be made to
/// read absent in-process on the simulator (the cfprefsd caching AGENTS.md flags).
@Test func keepMicrophoneOnDefaultsOnAndHonoursAStoredChoice() {
  #expect(DictationRecorder.keepsMicrophoneOn(stored: nil) == true)
  #expect(DictationRecorder.keepsMicrophoneOn(stored: false) == false)
  #expect(DictationRecorder.keepsMicrophoneOn(stored: true) == true)
}

@MainActor
@Test func aHoldStartsOverTheContainerWhenTheAppIsArmed() {
  // The app is alive and armed (a fresh heartbeat), so the hold must start it with a `.start`
  // request over the container and NOT open the URL, so focus stays in the host (SPEC.md A.91).
  let field = Field()
  let store = FakeStore()
  store.armedAt = Date()
  var opened: URL?
  let client = makeClient(field: field, store: store) { opened = $0 }

  client.toggle()
  guard case .starting(let session) = client.phase else {
    Issue.record("the hold did not enter the starting phase")
    return
  }
  #expect(store.starts == [session])
  #expect(opened == nil, "an armed start must not open the app")
}

@MainActor
@Test func aHoldOpensTheAppWhenTheArmedHeartbeatIsStale() {
  // A heartbeat older than the liveness window was left by a process iOS has reclaimed: the app is
  // gone, so a file cannot reach it and the hold must fall back to the URL cold path.
  let field = Field()
  let store = FakeStore()
  store.armedAt = Date(timeIntervalSinceNow: -10)
  var opened: URL?
  let client = makeClient(field: field, store: store) { opened = $0 }

  client.toggle()
  #expect(store.starts.isEmpty)
  #expect(opened != nil, "a stale heartbeat must fall back to opening the app")
}

@MainActor
@Test func anArmedStartThatCannotBeWrittenFallsBackToTheURL() {
  // The heartbeat is fresh but the container refuses the write (no Full Access, unreachable): the
  // start must not vanish. It falls back to the URL rather than sitting on a request nothing reads.
  let field = Field()
  let store = FakeStore()
  store.armedAt = Date()
  store.canWrite = false
  var opened: URL?
  let client = makeClient(field: field, store: store) { opened = $0 }

  client.toggle()
  #expect(store.starts.isEmpty)
  #expect(opened != nil, "a failed armed start must fall back to opening the app")
}

@MainActor
@Test func aRecentButUnrefreshedListeningIsNotAdopted() {
  // The reported defect: a `.listening` recent enough to be within the coarse adoption window but
  // whose heartbeat has not refreshed it — the app that wrote it is gone. It must not be adopted,
  // or the red "Listening, tap to stop" bar reappears on every presentation with the mic off, and
  // a tap on it turns into a start that never leaves "Starting". A live app
  // refreshes `changed` every second, so thirty seconds stale is dead.
  let field = Field()
  let store = FakeStore()
  store.current = DictationTranscript(
    session: UUID(), revision: 1, settled: "ghost", volatile: "", state: .listening,
    changed: Date(timeIntervalSinceNow: -30))
  let client = makeClient(field: field, store: store)
  client.didPresent()
  #expect(client.phase == .idle)
  #expect(field.text == "")
}

@MainActor
@Test func aFinishedDictationFromAnotherSessionIsNotReplayedOnPresent() {
  // The 0.0.66 replay: a dictation finished in one app and was never
  // consumed — the person left, or sent the message that emptied the field — so its transcript
  // sits in the container. A fresh keyboard presenting in another app must not adopt and insert
  // it, which dumped a previous use's text into the new field before the person's new words. A
  // terminal transcript belongs to the keyboard that followed its session live (through `poll`,
  // which is session-guarded), never to whichever field next shows a keyboard. It is cleared on
  // present so no later presentation finds it, and nothing is inserted.
  let field = Field()
  field.insertText("new field ")
  let store = FakeStore()
  let previous = UUID()
  store.current = DictationTranscript(
    session: previous, revision: 7, settled: "text from a previous app.", volatile: "",
    state: .finished, changed: Date())
  let client = makeClient(field: field, store: store)
  client.didPresent()
  #expect(field.text == "new field ", "a finished transcript from another session was replayed")
  #expect(client.phase == .idle)
  #expect(store.consumed == [previous], "the stale finished transcript was not cleared")
}

// MARK: - Anchoring a dictation to its field within a presentation (SPEC.md A.91)

@MainActor
@Test func aFieldSwitchUnderAStayingKeyboardDoesNotDumpTheClipAndFollowsTheCaret() {
  // Behaviour change from the earlier guard: tapping a different field under a
  // keyboard that stays up no longer ends the dictation with a notice. The follower reads the new
  // field, sees it holds none of the clip, and closes the clip; the microphone stays open, the
  // dictation carries on as a new transcription, and new speech lands in the field in front of the
  // person (SPEC.md A.91, A.94c).
  let field = Field()
  let store = FakeStore()
  store.armedAt = Date()
  let client = makeClient(field: field, store: store)
  client.toggle()
  guard case .starting(let session) = client.phase else {
    Issue.record("did not start")
    return
  }
  #expect(store.starts == [session], "the armed start was not requested")

  store.current = DictationTranscript(
    session: session, revision: 1, settled: "", volatile: "hello", state: .listening)
  client.poll()
  #expect(field.text == "hello")

  // The person taps a different, empty field under the running keyboard.
  field.switchToEmptyField()

  // A re-decode correction of the first clip (it would delete "hello" and retype it): it is not
  // rewritten into the new field, because that field does not hold it.
  store.current = DictationTranscript(
    session: session, revision: 2, settled: "Hello", volatile: "", state: .listening)
  client.poll()
  #expect(field.text == "", "the clip was dumped into the field the dictation had left")
  guard case .starting(let next) = client.phase, next != session else {
    Issue.record("the field switch ended the dictation: \(client.phase)")
    return
  }

  // New speech, on the new transcription, lands in the new field.
  store.current = DictationTranscript(
    session: next, revision: 1, settled: "", volatile: "next", state: .listening)
  client.poll()
  #expect(field.text == "next", "new speech did not follow the caret into the new field")
}

@MainActor
@Test func aFreshKeyboardAdoptsALiveDictationIntoTheFieldInFrontOfItNow() {
  // The regression fix: no text was being put in the field. On the cold-open round
  // trip the app opens to capture, the keyboard is torn down, and the person returns to the field.
  // The re-presented keyboard's documentIdentifier is NOT the one the dictation began under — the
  // identity does not survive a teardown — so a fresh keyboard MUST still adopt the live dictation and
  // stream it into the field in front of the person, rather than withholding it because the identity
  // did not match (SPEC.md A.91). 0.0.72 withheld it, and dictation stopped working on the device.
  let field = Field()
  field.insertText("returned ")
  let store = FakeStore()
  let session = UUID()
  store.current = DictationTranscript(
    session: session, revision: 2, settled: "hello ", volatile: "there", state: .listening,
    changed: Date())
  let client = makeClient(field: field, store: store)
  client.didPresent()
  #expect(client.phase == .listening(session), "a fresh keyboard did not adopt the live dictation")
  #expect(field.text == "returned hello there", "the dictated text was withheld on return to the field")
}

@MainActor
@Test func aFreshKeyboardDoesNotAdoptAStaleOrTerminalDictationOnPresent() {
  // The bounds that remain on adoption, unchanged by the fix above: a `.listening` whose heartbeat has
  // aged out was left by a process that is gone (do not adopt, clear it), and a terminal transcript
  // belongs to the keyboard that followed it live (do not adopt, clear it). Only a live, fresh
  // dictation is adopted (SPEC.md A.91; the 0.0.66/0.0.67 replay bounds).
  let staleField = Field()
  let staleStore = FakeStore()
  let stale = UUID()
  staleStore.current = DictationTranscript(
    session: stale, revision: 1, settled: "old", volatile: "", state: .listening,
    changed: Date(timeIntervalSinceNow: -60))
  let staleClient = makeClient(field: staleField, store: staleStore)
  staleClient.didPresent()
  #expect(staleClient.phase == .idle, "a stale listening transcript was adopted")
  #expect(staleField.text == "", "a stale dictation was inserted")
  #expect(staleStore.consumed == [stale], "a stale dictation was not cleared")

  let doneField = Field()
  let doneStore = FakeStore()
  let done = UUID()
  doneStore.current = DictationTranscript(
    session: done, revision: 3, settled: "done", volatile: "", state: .finished, changed: Date())
  let doneClient = makeClient(field: doneField, store: doneStore)
  doneClient.didPresent()
  #expect(doneClient.phase == .idle, "a terminal transcript was adopted")
  #expect(doneField.text == "", "a terminal dictation was replayed on present")
  #expect(doneStore.consumed == [done], "a terminal dictation was not cleared")
}

@MainActor
@Test func aLiveDictationRecordsTheDeliveredMark() {
  // The delivered mark advances with the text the keyboard puts in the field, so a keyboard that
  // adopts after a teardown can restore it (SPEC.md A.91).
  let field = Field()
  let store = FakeStore()
  let session = UUID()
  store.current = DictationTranscript(
    session: session, revision: 3, settled: "so far ", volatile: "so good", state: .listening,
    changed: Date())
  let client = makeClient(field: field, store: store)
  client.didPresent()
  #expect(field.text == "so far so good")
  #expect(store.delivery?.inserted == "so far so good", "the delivered mark did not follow the text")
  #expect(store.delivery?.revision == 3)
}

@MainActor
@Test func adoptionAfterASendRestoresTheDeliveredMarkAndDoesNotDumpTheClip() {
  // The hard-kill residual. A keyboard
  // delivered a dictation and was torn down without willDismiss firing, so the app is still capturing.
  // A fresh keyboard presenting into an empty field restores the delivered mark and does not re-insert
  // what already reached the earlier field; new speech after adoption lands (SPEC.md A.91).
  let field = Field()
  let store = FakeStore()
  let session = UUID()
  store.current = DictationTranscript(
    session: session, revision: 5, settled: "the whole message", volatile: "", state: .listening,
    changed: Date())
  store.delivery = DictationDelivery(session: session, revision: 5, inserted: "the whole message")
  let client = makeClient(field: field, store: store)
  client.didPresent()
  #expect(client.phase == .listening(session))
  #expect(field.text == "", "the delivered clip was dumped into the new field on adoption")

  // The new field holds none of the clip, so it is closed and the dictation carries on as a new
  // transcription: new speech lands, and the rest of the old transcript never does (A.94c).
  store.current = DictationTranscript(
    session: session, revision: 6, settled: "the whole message", volatile: " and more",
    state: .listening, changed: Date())
  client.poll()
  #expect(field.text == "", "the delivered clip's tail landed in the new field")
  guard case .starting(let next) = client.phase else {
    Issue.record("the adopted dictation did not carry on: \(client.phase)")
    return
  }
  store.current = DictationTranscript(
    session: next, revision: 1, settled: "", volatile: "and more", state: .listening, changed: Date())
  client.poll()
  #expect(field.text == "and more", "new speech after adoption did not land")
}

// MARK: - Ending a dictation on dismissal so it does not replay into another app (SPEC.md A.91)

@MainActor
@Test func aDictationTypedIntoAFieldStopsWhenTheKeyboardIsDismissedSoItCannotReplay() {
  // The armed path, and the case that was reported: keep-listening is on, the
  // keyboard has been typing a dictation into app A, and the person switches to app B. The dismissal
  // of A's keyboard ends the dictation and the app's capture, so a keyboard presenting next in app B
  // finds nothing live to adopt and the words do not "plop" into B. The guard fires only because this
  // keyboard had already inserted text, so ending it places nothing at risk — the text is in A.
  let fieldA = Field()
  let store = FakeStore()
  store.armedAt = Date()
  let clientA = makeClient(field: fieldA, store: store)
  clientA.toggle()
  guard case .starting(let session) = clientA.phase else {
    Issue.record("the armed start did not begin")
    return
  }
  store.current = DictationTranscript(
    session: session, revision: 1, settled: "hello ", volatile: "there", state: .listening,
    changed: Date())
  clientA.poll()
  #expect(fieldA.text == "hello there", "the dictation was not typing into field A")

  // The person leaves app A: A's keyboard is dismissed.
  clientA.willDismiss()
  #expect(store.pendingRequest?.action == .stop, "leaving a field the dictation was typing into did not stop it")
  #expect(store.consumed.isEmpty, "the dismissal cleared the container, which takes the stop with it")
  #expect(clientA.phase == .idle)

  // App B's fresh keyboard presents while the app is still finalising: its heartbeat has rewritten
  // `.listening`, and the pending stop is what says the dictation is ending, so it is not adopted.
  store.current = DictationTranscript(
    session: session, revision: 2, settled: "hello ", volatile: "there", state: .listening,
    changed: Date())
  let fieldB = Field()
  let clientB = makeClient(field: fieldB, store: store)
  clientB.didPresent()
  #expect(fieldB.text == "", "app A's dictation replayed into app B after the switch")
  #expect(clientB.phase == .idle)
}

@MainActor
@Test func aColdOpenHandoffIsNotStoppedByDismissalAndIsAdoptedOnReturn() {
  // The cold path, and the fail-open half of the guard. On a cold open the keyboard opens the app to
  // capture and is torn down having inserted nothing; that dismissal must NOT stop the dictation, or
  // the returning keyboard finds a terminal transcript and no text is ever inserted — the 0.0.72 sin.
  // The guard leaves a pre-insertion dictation alone, so the live one survives the handoff and the
  // fresh keyboard adopts it on return.
  let fieldA = Field()
  let store = FakeStore()  // not armed: the hold takes the cold path and opens the app
  var opened: URL?
  let clientA = makeClient(field: fieldA, store: store) { opened = $0 }
  clientA.toggle()
  guard let opened, let session = DictationHandoff.session(from: opened) else {
    Issue.record("the hold did not open the app on a start URL")
    return
  }
  #expect(clientA.phase == .starting(session))

  // The app opening dismisses the keyboard before any text has been inserted.
  clientA.willDismiss()
  #expect(store.stops.isEmpty, "the cold-open handoff was stopped, which withholds the whole dictation")
  #expect(store.consumed.isEmpty, "the cold-open transcript was cleared on the handoff dismissal")

  // The app captures; the person returns to the field; a fresh keyboard is rebuilt and adopts.
  store.current = DictationTranscript(
    session: session, revision: 3, settled: "hello ", volatile: "world", state: .listening,
    changed: Date())
  let returned = Field()
  returned.insertText("back ")
  let clientReturned = makeClient(field: returned, store: store)
  clientReturned.didPresent()
  #expect(clientReturned.phase == .listening(session), "the returning keyboard did not adopt the dictation")
  #expect(returned.text == "back hello world", "the cold-open dictation was withheld on return")
}

@MainActor
@Test func anAdoptedDictationBeforeItsFirstWordIsNotStoppedByDismissal() {
  // The other fail-open boundary: a keyboard that has adopted a live dictation but not yet inserted a
  // word (`.listening`, nothing typed) is still pre-insertion, so a dismissal must not stop it either.
  // Stopping it would clear a live transcript the person is still owed, and the guard keys on inserted
  // text precisely so this case falls on the do-not-withhold side.
  let field = Field()
  let store = FakeStore()
  let session = UUID()
  store.current = DictationTranscript(
    session: session, revision: 1, settled: "", volatile: "", state: .listening, changed: Date())
  let client = makeClient(field: field, store: store)
  client.didPresent()
  #expect(client.phase == .listening(session), "the live dictation was not adopted")

  client.willDismiss()
  #expect(store.stops.isEmpty, "an adoption before its first word was stopped on dismissal")
  #expect(store.consumed.isEmpty, "an adoption before its first word was cleared on dismissal")
}

// MARK: - The nested states: the mic the app holds, Turn Off Microphone, and Pause (A.100, A.112)

@MainActor
@Test func theKeyboardReadsTheAppsMicrophoneFromItsHeartbeat() {
  // The microphone session as distinct from the dictation: while the app holds the mic it writes a
  // fresh heartbeat, paused or not, and the keyboard reads that into `microphone` (SPEC.md A.91).
  let field = Field()
  let store = FakeStore()
  let client = makeClient(field: field, store: store)
  client.pollMicrophone()
  #expect(client.microphone == .off, "read as on before any heartbeat")

  store.armedAt = Date()
  client.pollMicrophone()
  #expect(client.microphone == .on, "a fresh heartbeat did not read as an open mic")

  // A pause belongs to a dictation; with none, the heartbeat's flag cannot make one up.
  store.armedPaused = true
  client.pollMicrophone()
  #expect(client.microphone == .on, "a paused heartbeat read as a microphone that is not on")
  #expect(client.status.dictation == nil, "a paused heartbeat with no dictation showed one")

  // A heartbeat older than the liveness window is a process iOS has reclaimed, not a held mic.
  store.armedAt = Date().addingTimeInterval(-30)
  client.pollMicrophone()
  #expect(client.microphone == .off, "a stale heartbeat still read as a held mic")
}

@MainActor
@Test func withoutFullAccessTheKeyboardNeverReadsTheMicAsOpen() {
  // Without Full Access the keyboard cannot reach the container, so it cannot know the mic is held
  // and must not claim it is (SPEC.md A.91).
  let field = Field()
  let store = FakeStore()
  store.armedAt = Date()
  let client = makeClient(field: field, store: store, fullAccess: false)
  client.pollMicrophone()
  #expect(client.microphone == .off)
  #expect(!client.status.hasFullAccess)
  #expect(client.status.primaryAction == nil)
}

@MainActor
@Test func theMicrophoneIsReadInEveryPhaseNotOnlyAtRest() {
  // The mic outlives a dictation, so it is stated while one is starting or live too, on every
  // surface (SPEC.md A.99, A.100).
  let field = Field()
  let store = FakeStore()
  store.armedAt = Date()
  let client = makeClient(field: field, store: store)
  client.toggle()
  guard case .starting = client.phase else {
    Issue.record("did not start")
    return
  }
  client.pollMicrophone()
  #expect(client.status == DictationStatus(microphone: .on, dictation: .starting))
}

@MainActor
@Test func turnOffMicrophoneAtRestReleasesItInOneTap() {
  // One tap (then named Stop Listening; SPEC.md A.112). At rest it writes the
  // disarm request, never a stop for a dictation, and the keyboard reads the mic as off at once.
  let field = Field()
  let store = FakeStore()
  store.armedAt = Date()
  let client = makeClient(field: field, store: store)
  client.pollMicrophone()
  #expect(client.status.canTurnOffMicrophone)

  client.turnOffMicrophone()
  #expect(store.disarms == 1, "Turn Off Microphone did not ask the app to release it")
  #expect(store.stops.isEmpty, "Turn Off Microphone asked to stop a dictation instead")
  #expect(client.microphone == .off)
  #expect(!client.status.canTurnOffMicrophone)
  #expect(client.phase == .idle)
}

@MainActor
@Test func turnOffMicrophoneWhileDictatingEndsBothAndStillDeliversTheWords() {
  // One tap from a live dictation: the app finishes the dictation before it releases the mic, and
  // the keyboard follows it to the end as it would a stop, so the last words still land.
  let field = Field()
  let store = FakeStore()
  store.armedAt = Date()
  let client = makeClient(field: field, store: store)
  client.toggle()
  guard case .starting(let session) = client.phase else {
    Issue.record("did not start")
    return
  }
  store.current = DictationTranscript(
    session: session, revision: 1, settled: "", volatile: "hello", state: .listening)
  client.poll()
  client.pollMicrophone()
  #expect(client.status.isRecording)

  client.turnOffMicrophone()
  #expect(store.disarms == 1)
  #expect(client.phase == .stopping(session), "a live dictation was not followed to its end")
  #expect(client.microphone == .off)

  store.armedAt = nil
  store.current = DictationTranscript(
    session: session, revision: 2, settled: "hello there.", volatile: "", state: .finished)
  client.poll()
  #expect(client.phase == .idle)
  #expect(field.text == "hello there.", "the words of a dictation ended by Turn Off Microphone were lost")
}

@MainActor
@Test func turnOffMicrophoneWhileStartingLeavesTheStartAtOnce() {
  // Nothing is typed before the first transcript, and the app's disarm ends a start it is preparing,
  // so the strip returns to rest at once instead of timing out into "didn't start".
  let field = Field()
  let store = FakeStore()
  store.armedAt = Date()
  let client = makeClient(field: field, store: store)
  client.pollMicrophone()
  client.toggle()
  guard case .starting = client.phase else {
    Issue.record("did not start")
    return
  }
  client.turnOffMicrophone()
  #expect(store.disarms == 1)
  #expect(client.phase == .idle)
  #expect(client.status == DictationStatus(microphone: .off))
}

@MainActor
@Test func pauseHoldsTheMicAndKeepsTheDictationGoing() {
  // Pause: the mic stays held and the dictation stays in progress, but nothing heard is typed, and
  // every surface says so from the one status.
  let field = Field()
  let store = FakeStore()
  store.armedAt = Date()
  let client = makeClient(field: field, store: store)
  client.toggle()
  guard case .starting(let session) = client.phase else {
    Issue.record("did not start")
    return
  }
  store.current = DictationTranscript(
    session: session, revision: 1, settled: "", volatile: "hi", state: .listening, model: "Whisper Base")
  client.poll()
  client.pollMicrophone()

  client.setPaused(true)
  #expect(store.pauses == [true])
  #expect(client.microphone == .on)
  #expect(client.status.dictation == .paused(model: "Whisper Base"))
  #expect(client.phase == .listening(session), "pausing ended the dictation")
  #expect(!client.status.isRecording)
  #expect(client.status.dictationLine == "Paused \u{00B7} Whisper Base")

  client.setPaused(false)
  #expect(store.pauses == [true, false])
  #expect(client.status.dictation == .live(model: "Whisper Base"))
  #expect(client.status.dictationLine == "Typing what you say \u{00B7} Whisper Base")
}

@MainActor
@Test func pauseDoesNothingWithoutADictation() {
  // Each dictation starts unpaused, so a pause with none would mean nothing (SPEC.md A.112): with the
  // microphone off, and with it on and nothing being dictated, Pause asks the app for nothing.
  let field = Field()
  let store = FakeStore()
  let client = makeClient(field: field, store: store)
  client.pollMicrophone()
  client.setPaused(true)
  store.armedAt = Date()
  client.pollMicrophone()
  client.setPaused(true)
  #expect(store.pauses.isEmpty)
  #expect(client.status == DictationStatus(microphone: .on))
}

@Test func theDictationStatusOffersOnlyWhatItsStateAllows() {
  // The one value every surface draws (SPEC.md A.100): each control is offered from it, so no
  // surface can offer an action the state does not allow.
  typealias S = DictationStatus
  let rest = S(microphone: .off)
  #expect(rest.primaryAction == .start && !rest.canTurnOffMicrophone && !rest.canStopDictation)
  #expect(rest.pauseControl == nil)
  #expect(rest.line == "The app opens to turn on the microphone.")

  let held = S(microphone: .on)
  #expect(held.primaryAction == .start && held.canTurnOffMicrophone)
  #expect(held.pauseControl == nil, "Pause was offered with no dictation to pause")
  #expect(held.line == "Ready for the next dictation.")

  let live = S(microphone: .on, dictation: .live(model: nil))
  #expect(live.primaryAction == .stop && live.canStopDictation && live.isRecording)
  #expect(live.line == "Typing what you say")
  #expect(live.pauseControl == S.PauseControl(title: "Pause", symbol: "pause.fill", pauses: true))

  let paused = S(microphone: .on, dictation: .paused(model: nil))
  #expect(paused.canResume && !paused.canPause && !paused.isRecording)
  #expect(paused.primaryAction == .stop && paused.canTurnOffMicrophone)
  #expect(paused.pauseControl == S.PauseControl(title: "Resume", symbol: "mic.fill", pauses: false))

  #expect(S(microphone: .on, dictation: .starting).primaryAction == .stop)
  #expect(S(microphone: .off, dictation: .stopping).primaryAction == nil)
  #expect(!S(microphone: .off, dictation: .stopping).canStopDictation)
  let failed = S(microphone: .off, dictation: .failed("Dictation didn’t start."))
  #expect(failed.primaryAction == .dismiss)
  #expect(failed.line == "Dictation didn’t start.")

  let blind = S(microphone: .off, dictation: nil, hasFullAccess: false)
  #expect(blind.primaryAction == nil)
  #expect(blind.line == "Turn on Full Access to dictate.")

  #expect(S.Microphone.allCases.map { S(microphone: $0).microphoneSymbol } == ["mic", "mic.fill"])
  #expect(
    S.Microphone.allCases.map { S(microphone: $0).microphoneTitle }
      == ["Microphone off", "Microphone on"])
  #expect(S.Microphone.allCases.map { S(microphone: $0).microphoneValue } == ["Off", "On"])
  #expect([live, paused].map(\.dictationValue) == ["Dictating", "Paused"])
  #expect(failed.dictationValue == "Failed" && S(microphone: .on).dictationValue == nil)
  #expect(S.Action.start.title == "Start Dictation" && S.Action.stop.title == "Stop Dictation")
}

@Test func aDisarmRequestRoundTripsThroughTheContainerShape() {
  // The action the keyboard writes for Turn Off Microphone decodes back as itself (SPEC.md A.91).
  let request = DictationRequest(session: UUID(), action: .disarm)
  let data = try! JSONEncoder().encode(request)
  let back = try! JSONDecoder().decode(DictationRequest.self, from: data)
  #expect(back.action == .disarm)
}

@MainActor
@Test func aStartTheAppNeverAnswersEndsInADismissableFailure() {
  // Bounded start: if the app never writes a transcript for the session (the open failed, or it
  // crashed on launch), the strip must not spin on "Starting" forever. Past the deadline it shows
  // a dismissable failure, and a tap clears it.
  let field = Field()
  let store = FakeStore()
  let client = makeClient(field: field, store: store)
  client.startTimeout = 0
  client.begin()
  client.poll()
  guard case .failed = client.phase else {
    Issue.record("a start with no answer did not end in a failure: \(client.phase)")
    return
  }
  client.stopDictation()
  #expect(client.phase == .idle)
}

@MainActor
@Test func theStripSurfacesAStopTheAppNeverConfirms() {
  // Bounded stop (0.0.67-successor, bound 5): a stop the app never confirms — the request was
  // missed, or the app is gone — must not leave the strip on "Stopping..." forever. Past the
  // deadline with no terminal transcript it shows a dismissable failure, the same shape as the
  // bounded start above.
  let field = Field()
  let store = FakeStore()
  var opened: URL?
  let client = makeClient(field: field, store: store) { opened = $0 }
  client.toggle()
  guard let opened, let session = DictationHandoff.session(from: opened) else {
    Issue.record("the hold did not open the app on a start URL")
    return
  }
  store.current = DictationTranscript(
    session: session, revision: 1, settled: "", volatile: "hi", state: .listening)
  client.poll()
  #expect(client.phase == .listening(session))

  client.stopTimeout = 0
  client.stopDictation()  // a tap while listening is a stop
  #expect(client.phase == .stopping(session))
  #expect(store.stops == [session])

  // The container still holds the live `.listening`; the app wrote no terminal transcript. Past the
  // deadline that reads as a missed stop.
  client.poll()
  guard case .failed = client.phase else {
    Issue.record("a stop the app never confirmed did not surface: \(client.phase)")
    return
  }
  client.stopDictation()
  #expect(client.phase == .idle)
}

@MainActor
@Test func aStopConfirmedAtTheDeadlineStillEndsNormally() {
  // The deadline must not steal a stop the app did confirm: a terminal transcript present when the
  // deadline passes falls through to the normal finish, not the missed-stop failure.
  let field = Field()
  let store = FakeStore()
  var opened: URL?
  let client = makeClient(field: field, store: store) { opened = $0 }
  client.toggle()
  guard let opened, let session = DictationHandoff.session(from: opened) else {
    Issue.record("the hold did not open the app on a start URL")
    return
  }
  store.current = DictationTranscript(
    session: session, revision: 1, settled: "", volatile: "hi", state: .listening)
  client.poll()
  client.stopTimeout = 0
  client.stopDictation()
  // The app confirms with a finished transcript, and the deadline has also passed.
  store.current = DictationTranscript(
    session: session, revision: 2, settled: "hi.", volatile: "", state: .finished)
  client.poll()
  #expect(client.phase == .idle)
  #expect(field.text == "hi.")
}

@Test func aStopMadeWhileStartingIsKeptNotDropped() {
  // The tap-to-stop miss: a stop the keyboard writes while its strip still shows "Starting" is for
  // the session now starting, and must survive the start's request-cleanup so `watchRequests`
  // honours it once capture is up. A request from an earlier session is stale and cleared.
  let starting = UUID()
  #expect(
    DictationRecorder.shouldClearLeftoverRequest(
      requestSession: starting, startingSession: starting) == false,
    "a stop for the starting session was dropped; the dictation would run on after tap-to-stop")
  #expect(
    DictationRecorder.shouldClearLeftoverRequest(
      requestSession: UUID(), startingSession: starting) == true)
  #expect(
    DictationRecorder.shouldClearLeftoverRequest(requestSession: nil, startingSession: starting) == true)
}

@MainActor
private final class ExclusionCounters {
  var active = 0
  var maxActive = 0
  var ran = 0
}

@MainActor
@Test func startAndStopNeverOverlapTheirCriticalSections() async {
  // The '!ses' fix: start and stop run through one lifecycle chain, so a stop's session deactivate
  // never overlaps a start's activate. Several operations fired concurrently run one strictly after
  // the other, never interleaved — proven on the serialization primitive, since the real
  // activate/deactivate is device-only capture. `maxActive == 1` is the non-overlap: a critical
  // section that yields and sleeps across awaits would let a second one in if it were not
  // serialized.
  let recorder = DictationRecorder(engines: [])
  let counters = ExclusionCounters()
  // Tasks created in this @MainActor test inherit its isolation, so nothing crosses actors.
  let tasks = (1...5).map { _ in
    Task { @MainActor in
      await recorder.runExclusivelyForTesting {
        counters.active += 1
        counters.maxActive = max(counters.maxActive, counters.active)
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(3))
        counters.ran += 1
        counters.active -= 1
      }
    }
  }
  for task in tasks { await task.value }
  #expect(counters.maxActive == 1, "lifecycle operations overlapped; the session activate/deactivate can race")
  #expect(counters.ran == 5, "not every operation ran")
}

@MainActor
@Test func aTranscriptFromAnotherSessionIsIgnored() {
  let field = Field()
  let store = FakeStore()
  let client = makeClient(field: field, store: store)
  client.begin()
  store.current = DictationTranscript(
    session: UUID(), revision: 9, settled: "somebody else", volatile: "", state: .listening)
  client.poll()
  #expect(field.text == "")
}

@MainActor
@Test func withoutFullAccessTheHoldDoesNothing() {
  let field = Field()
  let store = FakeStore()
  var openedAnything = false
  let client = makeClient(field: field, store: store, fullAccess: false) { _ in openedAnything = true }
  client.toggle()
  #expect(client.phase == .idle)
  #expect(!openedAnything)
}

@MainActor
@Test func aFailedDictationEndsWithWhatWasTyped() {
  let field = Field()
  let store = FakeStore()
  let client = makeClient(field: field, store: store)
  client.begin()
  guard case .starting(let session) = client.phase else {
    Issue.record("did not start")
    return
  }
  store.current = DictationTranscript(
    session: session, revision: 1, settled: "half", volatile: "", state: .listening)
  client.poll()
  store.current = DictationTranscript(
    session: session, revision: 2, settled: "half", volatile: "", state: .failed,
    failure: "microphone taken")
  client.poll()
  // The text typed so far stays, and the failure is surfaced on the strip with the app's own
  // reason rather than cleared in silence: an error state is not rounded up
  // to a clean finish. A tap then dismisses it.
  #expect(field.text == "half")
  #expect(client.phase == .failed("microphone taken"))
  client.stopDictation()
  #expect(client.phase == .idle)
}

// MARK: - The key

@MainActor
@Test func theHoldKeyIsTheReturnKeyAndTheViewReportsItWithoutNamingIt() {
  let view = KeyboardView(
    frame: CGRect(x: 0, y: 0, width: 430, height: StockMetrics.totalHeight(forWidth: 430)))
  view.apply(KeyboardController(width: 430, lexicon: EnglishLexicon.make(), document: Field()))
  view.isDictationEnabled = { true }
  var holds = 0
  view.onDictationHold = { holds += 1 }
  #expect(KeyboardView.dictationHoldRole == .newline)
  view.fireDictationHoldForTesting()
  #expect(holds == 1)
}

/// A thumb resting on the return key to open dictation wobbles, and that wobble must not
/// cancel the hold.
///
/// This is the 0.0.58 defect, where the hold did not open the dictation reliably. The
/// pre-arm drift gate exists for the space bar's trackpad, where a moving finger is a drag
/// and not a hold; the dictation hold has no such second meaning, so a finger that drifts
/// past the slop before the delay must still arm. The cursor's own drift gate is unchanged
/// and tested separately.
@MainActor
@Test func theReturnHoldSurvivesADriftAndStillOpensDictation() async throws {
  let view = KeyboardView(
    frame: CGRect(x: 0, y: 0, width: 430, height: StockMetrics.totalHeight(forWidth: 430)))
  view.apply(KeyboardController(width: 430, lexicon: EnglishLexicon.make(), document: Field()))
  view.isDictationEnabled = { true }
  view.cursorHoldDelay = 0.01
  var holds = 0
  view.onDictationHold = { holds += 1 }

  let returnKey = view.geometry!.keys.first { $0.role == .newline }!
  view.beginDictationHoldForTesting(at: returnKey.center)
  // Drift well past the slop, the way a thumb does over half a second.
  view.moveHeldTouchForTesting(
    to: CGPoint(x: returnKey.center.x + view.cursorHoldSlop + 20, y: returnKey.center.y))

  let deadline = Date().addingTimeInterval(5)
  while !view.isDictationArmedForTesting, Date() < deadline {
    try await Task.sleep(for: .milliseconds(5))
  }
  #expect(view.isDictationArmedForTesting, "a drift cancelled the return-key dictation hold")
  #expect(holds == 1, "the dictation did not open after a drifting hold")
}

// MARK: - The single state model

/// **Every state a screen can show has a headline and guidance, so no screen ever draws a
/// blank row or a dead end.** Both dictation screens and the Setup section render from these,
/// which is what makes the reading of a dictation the same wherever it is read — the
/// incoherence was three screens each mapping the pieces on
/// their own.
@Test func everyDictationStateNamesItselfAndItsFix() {
  let model = DictationModel(id: "base", displayName: "Whisper Base", detail: "")
  let all: [DictationRecorder.DictationState] = [
    .blocked(.fullAccessOff),
    .blocked(.microphoneNotAsked),
    .blocked(.microphoneDenied),
    .blocked(.modelNotDownloaded(model)),
    .blocked(.modelDownloading(model, 0.5)),
    .blocked(.unavailable("No speech model is available on this device.")),
    .ready,
    .preparing,
    .listening,
    .finishing,
    .failed("Something went wrong."),
  ]
  for state in all {
    // Guidance is what tells a person what to do next; it is never empty, so no state is a
    // dead end.
    #expect(!state.guidance.isEmpty)
    // Every state has a headline: the Status row is never blank (2026-11-27, the live screen drew
    // a running dictation as an empty row when the hold-return switch was off).
    #expect(!state.headline.isEmpty)
  }
}

/// **A raw OSStatus never reaches the Status card or the keyboard strip.** The 0.0.66 report
/// showed "The operation couldn't be completed. (OSStatus error 561210739.)"
/// on the card: an AVAudioSession activation error's raw text, put there by `fail` passing
/// `error.localizedDescription` straight through. The classifier is the boundary that makes that
/// unrepresentable — our own typed errors keep their person-facing wording, and anything else,
/// the `'!ses'` OSStatus among it, becomes a plain sentence with the raw detail kept for the log
/// and the diagnostic report only.
@Test func aFailureReasonIsAlwaysASentenceNeverARawOSStatus() {
  let osStatus = NSError(domain: NSOSStatusErrorDomain, code: 561210739)
  let shown = DictationRecorder.userFacingReason(for: osStatus)
  #expect(!shown.isEmpty)
  #expect(!shown.contains("OSStatus"), "a raw OSStatus reached the person-facing reason: \(shown)")
  #expect(!shown.contains("561210739"), "a raw error code reached the person-facing reason: \(shown)")
  #expect(shown == DictationRecorder.genericFailure)

  // Our own typed errors are already sentences, so they are kept rather than flattened.
  #expect(
    DictationRecorder.userFacingReason(for: AudioCapture.CaptureError.microphoneUnavailable)
      == "The microphone is not available right now.")
  #expect(
    DictationRecorder.userFacingReason(for: DictationEngineError.failed("the model is missing files."))
      == "the model is missing files.")
}

/// An engine whose only job in a test is to count how many times its catalogue load runs, with a
/// suspension point so concurrent callers interleave. It pins the single-flight guarantee.
private final class CountingCatalogueEngine: DictationEngine, @unchecked Sendable {
  let id = "counting"
  let displayName = "Counting"
  let models: [DictationModel] = []
  private let lock = NSLock()
  private var calls = 0
  var loadCatalogueCalls: Int { lock.withLock { calls } }
  func loadCatalogue() async {
    // Yield so a racing coordinator guard lets a second caller in before the first records.
    await Task.yield()
    lock.withLock { calls += 1 }
  }
  func availability(of model: DictationModel) async -> DictationModelAvailability { .notDownloaded }
  func prepare(_ model: DictationModel, progress: @escaping @Sendable (Double) -> Void) async throws {}
  func load(_ model: DictationModel, part: @escaping @Sendable (String) -> Void) async throws {}
  func isLoaded(_ model: DictationModel) async -> Bool { false }
  func preferredFormat(for model: DictationModel) async -> AVAudioFormat? { nil }
  func makeSession(model: DictationModel, input: DictationInput) async throws
    -> any DictationSession
  {
    throw DictationEngineError.failed("no session in this test")
  }
}

/// **Catalogue loading is single-flighted, so concurrent callers never race the engines' state.**
/// The 0.0.66 crash (crashlog 2026-09-14, iOS 27.0) was EXC_BAD_ACCESS at
/// AppleSpeechEngine.swift:47: on a cold open, `warmSelectedEngine` (the launch/foreground warm)
/// and `start(session:)` (the hold) both entered `loadCatalogue` while the first was still filling
/// its dictionaries. The coordinator now joins concurrent callers to one load, so an engine's
/// `loadCatalogue` runs exactly once however many arrive together.
@MainActor
@Test func concurrentCatalogueLoadsRunEachEngineOnce() async {
  let engine = CountingCatalogueEngine()
  let recorder = DictationRecorder(engines: [engine])
  // Each `Task` created here inherits the test's @MainActor isolation, exactly as the app's two
  // real callers do (becameActive spawns the warm and the start as main-actor tasks). They
  // interleave at loadCatalogue's await, which is the window the crash raced through.
  var tasks: [Task<Void, Never>] = []
  for _ in 0..<8 { tasks.append(Task { await recorder.loadCatalogue() }) }
  for task in tasks { await task.value }
  #expect(
    engine.loadCatalogueCalls == 1,
    "catalogue loaded \(engine.loadCatalogueCalls) times; the concurrent guard raced")
}

/// A fake engine whose catalogue load can hang and whose model load can succeed, throw, or hang, so a
/// test can drive the per-engine catalogue state and the model-load failure a real stall would produce
/// without waiting the real timeout window (SPEC.md A.94a).
///
/// **Its hangs take no notice of cancellation**, as a CoreML load does not. They were cancellable
/// sleeps until 0.0.94, and every test of the timeout passed while the timeout could not end a real
/// load (SPEC.md A.104).
private final class ScriptedEngine: DictationEngine, @unchecked Sendable {
  enum Load: Sendable { case succeed, throwError, hang }
  let id: String
  let displayName: String
  let models: [DictationModel]
  let catalogueHangs: Bool
  let loadBehaviour: Load
  init(
    id: String, models: [DictationModel] = [], catalogueHangs: Bool = false, load: Load = .succeed,
  ) {
    self.id = id
    self.displayName = id.capitalized
    self.models = models
    self.catalogueHangs = catalogueHangs
    self.loadBehaviour = load
  }
  func loadCatalogue() async {
    if catalogueHangs { await neverReturns() }
  }
  // `.ready`, so a warm-up gets past the availability gate and actually attempts the load.
  func availability(of model: DictationModel) async -> DictationModelAvailability { .ready }
  func prepare(_ model: DictationModel, progress: @escaping @Sendable (Double) -> Void) async throws {}
  func load(_ model: DictationModel, part: @escaping @Sendable (String) -> Void) async throws {
    switch loadBehaviour {
    case .succeed: return
    case .throwError: throw DictationEngineError.failed("the model is missing files.")
    case .hang: await neverReturns()
    }
  }
  func isLoaded(_ model: DictationModel) async -> Bool { false }
  func preferredFormat(for model: DictationModel) async -> AVAudioFormat? { nil }
  func makeSession(model: DictationModel, input: DictationInput) async throws
    -> any DictationSession
  {
    throw DictationEngineError.failed("no session in this test")
  }
}

private func scriptedModel(_ id: String) -> DictationModel {
  DictationModel(id: id, displayName: id.capitalized, detail: "test")
}

/// **A stalled engine's catalogue fails on its own and the working engines still load.** This is the
/// device defect's fix: the old single `catalogueLoaded` bool flipped true only after an unbounded
/// serial loop over every engine, so one engine that never returned (AppleSpeechEngine's
/// `SpeechTranscriber.supportedLocales`, suspected on the iOS 27 beta) hung the whole Models screen.
/// Now each engine loads under its own timeout: the hung one becomes `.failed` while the others are
/// `.loaded`, and the catalogue is settled either way (SPEC.md A.94a).
@MainActor
@Test func aStalledEngineCatalogueFailsWhileTheOthersLoad() async {
  let good = ScriptedEngine(id: "good", models: [scriptedModel("g1")])
  let stalled = ScriptedEngine(id: "stalled", catalogueHangs: true)
  let recorder = DictationRecorder(engines: [good, stalled], catalogueTimeout: 0.1)
  await recorder.loadCatalogue()
  #expect(recorder.catalogue["good"] == .loaded)
  if case .failed = recorder.catalogue["stalled"] {} else {
    Issue.record("the stalled engine should be .failed, was \(String(describing: recorder.catalogue["stalled"]))")
  }
  #expect(recorder.catalogueSettled)
  // The selected (first) engine loaded, so its models are shown rather than hidden behind the stall.
  #expect(recorder.selectedEngineCatalogue == .loaded)
}

/// **A stored engine this build does not offer reads as the first engine everywhere**, not only in
/// `selectedEngine`: the Models section keys its catalogue by the same id. Found 2026-11-26, when
/// a simulator whose stored choice was Whisper failed the two tests around this one.
@MainActor
@Test func aStoredEngineNotOfferedReadsAsTheFirstEverywhere() async {
  let previous = UserDefaults.standard.string(forKey: "dictation.engine")
  UserDefaults.standard.set("not-in-this-build", forKey: "dictation.engine")
  defer { UserDefaults.standard.set(previous, forKey: "dictation.engine") }
  let recorder = DictationRecorder(engines: [ScriptedEngine(id: "good", models: [scriptedModel("g1")])])
  await recorder.loadCatalogue()
  #expect(recorder.selectedEngineID == "good")
  #expect(recorder.selectedEngine?.id == "good")
  #expect(recorder.selectedEngineCatalogue == .loaded)
}

/// The selected engine being the stalled one still leaves the screen usable: its state is `.failed`
/// with a named line, not a permanent spinner, and a person can switch engines (SPEC.md A.94a).
@MainActor
@Test func aStalledSelectedEngineSurfacesAsFailedNotLoading() async {
  let stalled = ScriptedEngine(id: "stalled", catalogueHangs: true)
  let good = ScriptedEngine(id: "good", models: [scriptedModel("g1")])
  let recorder = DictationRecorder(engines: [stalled, good], catalogueTimeout: 0.1)
  await recorder.loadCatalogue()
  guard case .failed(let reason) = recorder.selectedEngineCatalogue else {
    Issue.record("selected engine should be .failed, was \(String(describing: recorder.selectedEngineCatalogue))")
    return
  }
  #expect(recorder.modelsUnavailableLine(reason: reason).contains("is unavailable"))
}

/// **A model load that hangs times out to a named failure, not a spinner that never resolves.** The
/// in-memory load path had the same shape as the catalogue: a bool set true with no failed state, so a
/// stuck `engine.load` left it loading forever (SPEC.md A.94a).
@MainActor
@Test func aModelLoadThatHangsTimesOutToAFailure() async {
  let engine = ScriptedEngine(id: "e", models: [scriptedModel("m")], load: .hang)
  let recorder = DictationRecorder(engines: [engine], modelLoadTimeout: 0.1)
  await recorder.warmSelectedEngine()
  #expect(recorder.modelLoadFailure != nil)
  #expect(recorder.modelLoadFailureLine?.contains("did not load") == true)
}

/// A model load that throws surfaces the engine's own reason, not a timeout.
@MainActor
@Test func aModelLoadThatThrowsSurfacesTheReason() async {
  let engine = ScriptedEngine(id: "e", models: [scriptedModel("m")], load: .throwError)
  let recorder = DictationRecorder(engines: [engine])
  await recorder.warmSelectedEngine()
  #expect(recorder.modelLoadFailure == "the model is missing files.")
}

/// Turn On Microphone is there to be pressed only where it would leave the microphone on.
@Test func turnOnMicrophoneIsOfferedOnlyWhereItHasSomethingToDo() {
  func offered(
    _ state: DictationRecorder.DictationState, armed: Bool = false, starting: Bool = false,
    keeping: Bool = true,
  ) -> Bool {
    DictationRecorder.canTurnOnMicrophone(
      from: state, armed: armed, starting: starting, keeping: keeping)
  }
  #expect(offered(.ready))
  #expect(offered(.failed("x")))
  #expect(!offered(.ready, armed: true))
  #expect(!offered(.ready, starting: true))
  // Released as the person leaves the app, so it would be of no use.
  #expect(!offered(.ready, keeping: false))
  for state: DictationRecorder.DictationState in [
    .blocked(.fullAccessOff), .preparing, .listening, .finishing,
  ] {
    #expect(!offered(state))
  }
}

/// What stops Turn On Microphone is said where a dictation's would be, and it leaves nothing running.
@MainActor
@Test func turnOnMicrophoneThatCannotLoadTheModelSaysSo() async {
  let saved = DictationSettingsSnapshot.capture()
  defer { saved.restore() }
  SharedSettings.setDictationTrial(true)
  let engine = ScriptedEngine(id: "e", models: [scriptedModel("m")], load: .throwError)
  let recorder = DictationRecorder(engines: [engine], requestMicrophone: { true })
  await recorder.turnOnMicrophone()
  #expect(recorder.status == .failed("the model is missing files."))
  #expect(!recorder.isArmed)
  #expect(!recorder.isTurningOnMicrophone)
  // Nothing was being dictated, so there is nothing to start over.
  #expect(!recorder.canTryAgain)
}

@MainActor
@Test func turnOnMicrophoneWithoutMicrophoneAccessRestsOnThatBlocker() async {
  let engine = ScriptedEngine(id: "e", models: [scriptedModel("m")])
  let recorder = DictationRecorder(engines: [engine], requestMicrophone: { false })
  await recorder.turnOnMicrophone()
  #expect(recorder.status == .idle)
  #expect(recorder.micAuthorization == .denied)
  #expect(!recorder.isArmed)
}

/// A dictation that failed can be started over; loading the model is offered after a load that failed.
@MainActor
@Test func whatFailedCanBeTriedAgain() async {
  let saved = DictationSettingsSnapshot.capture()
  defer { saved.restore() }
  SharedSettings.setDictationTrial(true)
  let engine = ScriptedEngine(id: "e", models: [scriptedModel("m")], load: .throwError)
  let recorder = DictationRecorder(engines: [engine], requestMicrophone: { true })
  #expect(!recorder.canTryAgain)
  await recorder.start(session: UUID())
  #expect(recorder.canTryAgain)
  #expect(recorder.canLoadModel)
}

/// `withTimeout` throws when the work overruns and returns the work's value when it finishes in time —
/// the primitive both load paths rely on to reach a terminal state (SPEC.md A.94a).
@Test func withTimeoutThrowsOnOverrunAndReturnsAFastResult() async throws {
  await #expect(throws: DictationTimeout.self) {
    try await withTimeout(seconds: 0.05) { await neverReturns() }
  }
  let value = try await withTimeout(seconds: 5) { 42 }
  #expect(value == 42)
}

/// **A microphone prerequisite is reported as access, never as the microphone being on.**
/// The shipped 0.0.54/0.0.55 screens read authorization — a durable permission — and drew it
/// as "Microphone on" / "On" / "off", which claimed a live capture that was not happening:
/// A device showed no orange indicator while the row said On (2026-09-13, and Apple's
/// "About the orange and green indicators", support.apple.com/en-us/108331, says the
/// indicator means "the microphone is being used"). Only a live dictation is on, and the
/// Status row and the OS indicator are what say so. This pins the shared presentation to the
/// access wording so the on/off claim cannot come back through it.
@Test func aMicrophonePrerequisiteReadsAsAccessNotAsOn() {
  for blocker: DictationRecorder.Blocker in [.microphoneNotAsked, .microphoneDenied] {
    let state = DictationRecorder.DictationState.blocked(blocker)
    #expect(state.headline == "Microphone access needed")
    #expect(state.guidance.hasPrefix("Allow microphone access"))
  }
}

/// **Dictate by Holding Return does not change what a dictation reads as.** It is the typing
/// keyboard's way in; the voice keyboard dictates without it, and on 2026-11-27 the live screen drew
/// that dictation as a blank Status row because the switch was off. So the state with the switch off
/// is the state with it on.
@MainActor
@Test func theHoldReturnSwitchDoesNotChangeTheState() {
  let saved = DictationSettingsSnapshot.capture()
  defer { saved.restore() }
  SharedSettings.setDictationTrial(true)
  let on = DictationRecorder(engines: []).state
  SharedSettings.setDictationTrial(false)
  let off = DictationRecorder(engines: []).state
  #expect(off == on)
  #expect(!off.headline.isEmpty)
}

/// **Full Access off is a named, actionable dictation state rather than silence.** This is
/// the fix for the report that holding return did nothing: the keyboard cannot open the app
/// without Full Access, so the app names it as the blocker rather than the hold failing with
/// no word anywhere. 2026-09-12.
@MainActor
@Test func withoutFullAccessTheStateIsBlockedOnIt() {
  let saved = DictationSettingsSnapshot.capture()
  defer { saved.restore() }
  SharedSettings.setDictationTrial(true)
  DictationSettingsSnapshot.reportFullAccess(false)
  let recorder = DictationRecorder(engines: [])
  #expect(recorder.state == .blocked(.fullAccessOff))
}

// MARK: - Model-owned strings and actions (the separation: the view renders, the model decides)

@MainActor
@Test func theMicrophoneRowReadsAccessNotOn() {
  // The row is the permission, never "On": only a live capture is on (SPEC A.91; the 0.0.56
  // correction). The mapping is on the model so the live screen and any settings screen read the
  // same word.
  #expect(DictationRecorder.MicAuthorization.granted.accessLabel == "Allowed")
  #expect(DictationRecorder.MicAuthorization.denied.accessLabel == "Denied")
  #expect(DictationRecorder.MicAuthorization.notDetermined.accessLabel == "Not allowed")
}

@MainActor
@Test func aBlockerActionIsLabelledWithAVerbFirst() {
  let model = DictationModel(id: "m", displayName: "Whisper Base", detail: "x")
  #expect(DictationRecorder.BlockerAction.openSettings.title == "Open Settings")
  #expect(DictationRecorder.BlockerAction.allowMicrophone.title == "Allow Microphone Access")
  #expect(DictationRecorder.BlockerAction.download(model).title == "Download Whisper Base")
  #expect(DictationRecorder.BlockerAction.downloading(model, 0.5).title == "Downloading Whisper Base")
}

@MainActor
@Test func theBlockerActionForFullAccessOffIsOpenSettings() {
  // The model, not the view, decides that a full-access block is cleared by opening Settings.
  let saved = DictationSettingsSnapshot.capture()
  defer { saved.restore() }
  SharedSettings.setDictationTrial(true)
  DictationSettingsSnapshot.reportFullAccess(false)
  let recorder = DictationRecorder(engines: [])
  #expect(recorder.state == .blocked(.fullAccessOff))
  #expect(recorder.blockerAction == .openSettings)
}

@MainActor
@Test func anIdleRecorderStatesTheSameRestEverySurfaceDraws() {
  // The app's side of the one status (SPEC.md A.100): with no mic held and nothing typing it is the
  // same value a keyboard reads with no heartbeat, so the app and the keyboards cannot disagree at
  // rest. The model row's value is the model's, read by the picker and the indicator alike.
  let recorder = DictationRecorder(engines: [])
  #expect(recorder.dictationStatus.microphone == .off && recorder.dictationStatus.dictation == nil)
  #expect(!recorder.isModelResident)
  #expect(recorder.modelValue == "Not loaded")
}

/// **A cold open holds the session until the app is active; it does not start capture.** The
/// keyboard opens the app on a URL that arrives while the process is still inactive, and
/// starting the audio session from there fails — the silent hold seen on device. So a
/// `handle` on an inactive app presents the live screen and reads "Starting", but holds the
/// request rather than running the start path; `becameActive` is what starts it. Grounded in
/// getdictus/dictus-ios and two Apple-staff forum answers; the differential is in
/// SPEC.md A.91. The start/capture path itself is
/// device-only (the simulator ships no speech models and cannot capture), so only the hold is
/// asserted here.
@MainActor
@Test func aColdOpenHoldsTheSessionUntilTheAppIsActive() {
  let saved = DictationSettingsSnapshot.capture()
  defer { saved.restore() }
  SharedSettings.setDictationTrial(true)
  let recorder = DictationRecorder(engines: [])
  recorder.handle(DictationHandoff.startURL(for: UUID()), appIsActive: false)
  #expect(recorder.isPresentingLiveDictation)
  #expect(recorder.state == .preparing)
  #expect(recorder.hasPendingDictationForTesting)
}

/// **A stop during the pending window cancels the start rather than being dropped.** The cold open
/// above holds the session until the app is active; if the person taps Stop or Done in that window,
/// the stop has to cancel the pending session, or `becameActive` starts capturing the dictation
/// they just stopped. Before 0.0.69 `performStop` guarded on `live`, which is nil before capture, so
/// the stop fell through and the pending session survived to be started — a genuinely missed stop.
/// This asserts the pending session is gone after the stop, so nothing is left for `startPending` to
/// start. The capture path itself is device-only (the simulator ships no speech models), which is
/// why only the cancellation is asserted here.
@MainActor
@Test func aStopDuringTheColdOpenWindowCancelsTheStart() async {
  let saved = DictationSettingsSnapshot.capture()
  defer { saved.restore() }
  SharedSettings.setDictationTrial(true)
  let recorder = DictationRecorder(engines: [])
  recorder.handle(DictationHandoff.startURL(for: UUID()), appIsActive: false)
  #expect(recorder.hasPendingDictationForTesting)

  await recorder.stop()

  #expect(!recorder.hasPendingDictationForTesting)
  #expect(recorder.state != .preparing)
}

/// Saves and restores the two shared-container keys the state reads, so a test that sets them
/// does not leak into the next one — the clipboard-and-appearance rule in AGENTS.md, applied
/// to the settings a dictation state is computed from.
private struct DictationSettingsSnapshot {
  let trial: Bool
  let fullAccess: [String: Bool?]

  static func capture() -> DictationSettingsSnapshot {
    DictationSettingsSnapshot(
      trial: SharedSettings.dictationTrial,
      fullAccess: Dictionary(
        uniqueKeysWithValues: KeyboardInstallation.embedded.map {
          ($0.id, SharedSettings.reportedFullAccess(of: $0.id))
        }))
  }

  /// Every keyboard reports the same, which is the case the recorder's blocker reads.
  static func reportFullAccess(_ granted: Bool) {
    for keyboard in KeyboardInstallation.embedded {
      SharedSettings.reportFullAccess(granted, for: keyboard.id)
    }
  }

  func restore() {
    SharedSettings.setDictationTrial(trial)
    for (id, reported) in fullAccess {
      if let reported {
        SharedSettings.reportFullAccess(reported, for: id)
      } else {
        SharedSettings.store?.removeObject(forKey: "fullAccess.lastReported." + id)
      }
    }
  }
}

// MARK: - The on-keyboard notice

/// **A hold that cannot start a dictation reports why, so the keyboard is not silent.** With
/// Full Access off the keyboard cannot open the app, so the app's own screen never comes up to
/// say why; the client hands the reason back for the strip to show. This is the deferred half
/// of the 0.0.54 "a hold is never silent" fix.
@MainActor
@Test func aHoldWithoutFullAccessReportsWhyItCannotStart() {
  let field = Field()
  let store = FakeStore()
  let blocked = makeClient(field: field, store: store, fullAccess: false)
  #expect(blocked.toggle() == .fullAccessOff)
  #expect(blocked.begin() == .fullAccessOff)

  // With Full Access a start is not blocked, so nothing is reported.
  let ok = makeClient(field: Field(), store: FakeStore(), fullAccess: true)
  #expect(ok.toggle() == nil)
}

/// The notice takes the whole strip: it is drawn, and the words, the replacement and the rules
/// between the slots are not, so the strip still carries one thing at a time.
@MainActor
@Test func theNoticeTakesTheStripAndTapsOnItDoNothing() {
  let view = KeyboardView(
    frame: CGRect(x: 0, y: 0, width: 430, height: StockMetrics.totalHeight(forWidth: 430)))
  view.apply(KeyboardController(width: 430, lexicon: EnglishLexicon.make(), document: Field()))

  view.showDictationNotice(for: .fullAccessOff)
  #expect(view.dictationNoticeForTesting == "Turn on Full Access to dictate")
  #expect(view.replacementTitleForTesting == nil)
  #expect(!view.areDividersDrawnForTesting)
  // A point in the strip resolves to no bubble while the notice is up.
  #expect(view.bubbleSlotForTesting(at: CGPoint(x: 215, y: 10)) == nil)
}

/// A real interaction clears the notice at once, rather than a stale line lingering over what
/// the person is now doing. `apply(_:)` is that interaction — a keystroke, a document change,
/// a fresh presentation all run it.
@MainActor
@Test func aRealInteractionClearsTheNotice() {
  let view = KeyboardView(
    frame: CGRect(x: 0, y: 0, width: 430, height: StockMetrics.totalHeight(forWidth: 430)))
  let controller = KeyboardController(width: 430, lexicon: EnglishLexicon.make(), document: Field())
  view.apply(controller)
  view.showDictationNotice(for: .fullAccessOff)
  #expect(view.dictationNoticeForTesting != nil)
  view.apply(controller)
  #expect(view.dictationNoticeForTesting == nil)
}

/// `AudioCapture.start` reads the input node's format and installs a tap with it. When the audio
/// session activates but the input route is not available — every simulator, and a device where
/// capture begins a hair before the route settles — that format is 0 Hz, and `installTap` raises
/// an uncatchable `com.apple.coreaudio.avfaudio` exception that terminates the app rather than
/// throwing. The guard turns that into a thrown `CaptureError` the recorder reports. This test
/// reaching its end at all is the proof: an uncatchable exception would take the whole suite
/// down. Measured crash condition `IsFormatSampleRateAndChannelCountValid(format)`, 2026-09-13.
@Test func audioCaptureReportsAnInvalidInputFormatRatherThanCrashing() {
  let capture = AudioCapture()
  do {
    try capture.start(format: nil)
    // If this simulator did route a valid input, capture actually started; leave it clean.
    capture.stop()
  } catch {
    // The intended path on a simulator: an invalid format is a thrown error, not a crash.
  }
}

// MARK: - The keyboard's live-dictation strip (SPEC.md A.91, A.100)

@MainActor
private func stripView() -> KeyboardView {
  let view = KeyboardView(
    frame: CGRect(x: 0, y: 0, width: 402, height: StockMetrics.totalHeight(forWidth: 402)))
  view.configure(geometry: KeyboardGeometry(width: 402, plane: .letters), shift: .off)
  return view
}

/// The strip draws `DictationStatus` and nothing else: its summary is `dictationSummary`, and its
/// controls are the model's Pause or Resume and Stop or Dismiss, each labelled (SPEC.md A.112). Only a
/// dictation being typed with the mic open is the recording colour. Two grey lines would be the
/// incoherence this guards against, so the test asserts the colour, not only the text.
@MainActor
@Test func theStripDrawsTheOneDictationStatus() {
  let view = stripView()
  #expect(view.dictationBarTextForTesting == nil, "the strip drew a dictation with none set")
  #expect(view.dictationControlsForTesting.isEmpty)
  #expect(!view.micMarkShownForTesting, "the mic mark showed with the mic off")

  view.dictation = DictationStatus(microphone: .off, dictation: .starting)
  #expect(view.dictationBarTextForTesting == "Starting\u{2026}")
  #expect(view.dictationControlsForTesting == ["Stop"])
  #expect(!view.dictationBarIsRecordingColorForTesting, "starting drew in the recording colour")
  #expect(!view.micMarkShownForTesting, "starting lit the mic mark before the microphone was open")

  // Dictating names the model when the app has said which (SPEC.md A.93), and
  // the mic mark stays lit beside it because the mic is held.
  view.dictation = DictationStatus(microphone: .on, dictation: .live(model: "Whisper Base"))
  #expect(view.dictationBarTextForTesting == "Dictating \u{00B7} Whisper Base")
  #expect(view.dictationControlsForTesting == ["Pause", "Stop"])
  #expect(view.dictationBarIsRecordingColorForTesting, "dictating did not draw in the recording colour")
  #expect(view.micMarkShownForTesting, "dictating did not keep the mic mark lit")

  // Paused is still a dictation but not recording: the words say so, the red goes, and the strip
  // offers the way back.
  view.dictation = DictationStatus(microphone: .on, dictation: .paused(model: nil))
  #expect(view.dictationBarTextForTesting == "Paused")
  #expect(view.dictationControlsForTesting == ["Resume", "Stop"])
  #expect(!view.dictationBarIsRecordingColorForTesting, "a paused dictation drew in the recording colour")
  #expect(view.micMarkShownForTesting, "a paused dictation hid the mic mark")

  // The mic held between dictations does not take the strip: it is the small trailing mark, so the
  // bubbles stay usable (SPEC.md A.93).
  view.dictation = DictationStatus(microphone: .on)
  #expect(view.dictationBarTextForTesting == nil, "the mic-open state took the strip instead of a small mark")
  #expect(view.micMarkShownForTesting)

  // Finishing is its own line, never "Starting", and has nothing to press.
  view.dictation = DictationStatus(microphone: .on, dictation: .stopping)
  #expect(view.dictationBarTextForTesting == "Finishing\u{2026}")
  #expect(view.dictationControlsForTesting.isEmpty)
  #expect(!view.dictationBarIsRecordingColorForTesting)

  // A failure says what happened and offers Dismiss; the reason itself no longer says "tap".
  view.dictation = DictationStatus(microphone: .off, dictation: .failed("Dictation didn’t start."))
  #expect(view.dictationBarTextForTesting == "Dictation didn’t start.")
  #expect(view.dictationControlsForTesting == ["Dismiss"])
  #expect(!view.dictationBarIsRecordingColorForTesting, "a failure drew in the recording colour")

  view.dictation = DictationStatus(microphone: .off)
  #expect(view.dictationBarTextForTesting == nil, "the strip kept the dictation after it cleared")
}

/// Each strip control does what its word says and nothing else: Stop stops, Pause and Resume pause
/// and resume, Dismiss clears a failure, and the mic mark at the trailing end is Turn Off
/// Microphone in one tap from any state (SPEC.md A.100, A.112). The summary is
/// words, so a tap on it does nothing — the whole strip is no longer one stop.
@MainActor
@Test func theStripsControlsActAndItsMicMarkTurnsOffTheMicrophone() {
  let view = stripView()
  var stops = 0
  var turnOffs = 0
  var pauses: [Bool] = []
  view.onDictationStop = { stops += 1 }
  view.onTurnOffMicrophone = { turnOffs += 1 }
  view.onDictationPause = { pauses.append($0) }

  view.dictation = DictationStatus(microphone: .on, dictation: .live(model: "Whisper Base"))
  view.setNeedsLayout()
  view.layoutIfNeeded()
  view.tapStripForTesting(at: CGPoint(x: 40, y: 10))
  #expect(stops == 0 && turnOffs == 0 && pauses.isEmpty, "a tap on the summary acted")
  #expect(view.bubbleSlotForTesting(at: CGPoint(x: 40, y: 10)) == nil)

  let stop = try! #require(view.dictationControlCentreForTesting("Stop"))
  view.tapStripForTesting(at: stop)
  #expect(stops == 1 && pauses.isEmpty && turnOffs == 0)

  let pause = try! #require(view.dictationControlCentreForTesting("Pause"))
  view.tapStripForTesting(at: pause)
  #expect(pauses == [true] && stops == 1)

  view.dictation = DictationStatus(microphone: .on, dictation: .paused(model: "Whisper Base"))
  let resume = try! #require(view.dictationControlCentreForTesting("Resume"))
  view.tapStripForTesting(at: resume)
  #expect(pauses == [true, false])

  view.tapStripForTesting(at: CGPoint(x: 396, y: 10))
  #expect(turnOffs == 1, "the mic mark on a dictation's strip did not turn off the microphone")
  #expect(stops == 1, "the mic mark stopped only the dictation")

  view.dictation = DictationStatus(microphone: .off, dictation: .failed("Dictation didn’t start."))
  let dismiss = try! #require(view.dictationControlCentreForTesting("Dismiss"))
  view.tapStripForTesting(at: dismiss)
  #expect(stops == 2, "Dismiss did not clear the failure")
}

/// The mic-open state is small and beside the bubbles (SPEC.md A.93): only the trailing mic region
/// turns off the microphone, and every other point in the strip is still a bubble.
@MainActor
@Test func theMicOnMarkTurnsItOffOnlyFromItsRegionAndLeavesTheBubblesUsable() {
  let view = stripView()
  var stops = 0
  var turnOffs = 0
  view.onDictationStop = { stops += 1 }
  view.onTurnOffMicrophone = { turnOffs += 1 }

  view.dictation = DictationStatus(microphone: .on)
  view.tapStripForTesting(at: CGPoint(x: 396, y: 10))
  #expect(turnOffs == 1, "a tap on the mic mark did not turn off the microphone")

  #expect(
    view.bubbleSlotForTesting(at: CGPoint(x: 40, y: 10)) == .literal,
    "the mic-open state stole a bubble's tap")
  view.tapStripForTesting(at: CGPoint(x: 40, y: 10))
  #expect(stops == 0 && turnOffs == 1, "a tap on a bubble stopped something")

  // With the mic off there is no mark and nothing to stop.
  view.dictation = DictationStatus(microphone: .off)
  #expect(view.bubbleSlotForTesting(at: CGPoint(x: 396, y: 10)) != nil)
}

/// The return key carries a mic mark whenever dictation is enabled, so the hold-to-dictate
/// affordance is visible without a manual — always, not only while dictating (SPEC.md A.93).
@MainActor
@Test func theReturnKeyIsMarkedWhenDictationIsEnabled() {
  let view = KeyboardView(
    frame: CGRect(x: 0, y: 0, width: 402, height: StockMetrics.totalHeight(forWidth: 402)))

  view.isDictationEnabled = { true }
  view.configure(geometry: KeyboardGeometry(width: 402, plane: .letters), shift: .off)
  #expect(view.returnKeyMarksDictationForTesting, "the return key had no dictation mark with the trial on")

  view.isDictationEnabled = { false }
  view.configure(geometry: KeyboardGeometry(width: 402, plane: .letters), shift: .off)
  #expect(!view.returnKeyMarksDictationForTesting, "the return key kept the dictation mark with the trial off")
}

/// The return key doubles as the dictation key, and while a dictation can be stopped a hold stops
/// it, so its badge switches from the hold-to-start mic to a stop (SPEC.md A.93).
/// Never a slashed mic: that is the microphone turning off, which a hold does not do (A.112). The mic
/// held between dictations keeps the plain mic, because there a hold starts a new dictation.
@MainActor
@Test func theReturnBadgeSwitchesToHoldToEndWhileADictationIsTyping() {
  let view = KeyboardView(
    frame: CGRect(x: 0, y: 0, width: 402, height: StockMetrics.totalHeight(forWidth: 402)))
  view.isDictationEnabled = { true }
  view.configure(geometry: KeyboardGeometry(width: 402, plane: .letters), shift: .off)
  #expect(view.returnKeyDictationBadgeForTesting == "mic", "the resting badge was not the hold-to-start mic")

  view.dictation = DictationStatus(microphone: .on, dictation: .live(model: "Whisper Base"))
  #expect(view.returnKeyDictationBadgeForTesting == "stop.fill")
  #expect(view.returnKeyMarksDictationForTesting, "the return cap lost its badge while a dictation was live")

  view.dictation = DictationStatus(microphone: .off, dictation: .starting)
  #expect(view.returnKeyDictationBadgeForTesting == "stop.fill", "a hold during startup stops it")

  view.dictation = DictationStatus(microphone: .on)
  #expect(view.returnKeyDictationBadgeForTesting == "mic", "a hold with only the mic held starts a dictation")

  view.isDictationEnabled = { false }
  #expect(view.returnKeyDictationBadgeForTesting == nil, "a disabled trial still marked the return key")
}

// MARK: - Whisper's non-speech annotations (SPEC.md A.91)

/// Whisper narrates silence and sound as bracketed words in their own segments, and WhisperKit
/// passes them through; `WhisperTranscript.speech` drops them so only recognized speech reaches the
/// field. The two seen on a device on 2026-09-13 were `[BLANK_AUDIO]` and `[ Silence ]`.
@Test func theSpeechTextDropsWhispersNonSpeechAnnotations() {
  // The reported case: a spoken segment between two silence annotations, each its own segment.
  #expect(
    WhisperTranscript.speech(fromSegments: ["[BLANK_AUDIO]", "Please review the recipe.", "[ Silence ]"])
      == "Please review the recipe.")
  // The wider family, since the rule is the enclosure and not a list.
  #expect(WhisperTranscript.speech(fromSegments: ["[MUSIC]", "(upbeat music)", "♪ la la ♪"]) == "")
  // Segments carrying WhisperKit's own `<|…|>` special-token characters are trimmed too.
  #expect(WhisperTranscript.speech(fromSegments: ["<|hello|>", "[BLANK_AUDIO]"]) == "hello")
  // All-silence yields empty, which the pipeline shows as no text rather than an artefact.
  #expect(WhisperTranscript.speech(fromSegments: ["[BLANK_AUDIO]", "  ", "[ Silence ]"]) == "")
}

/// The strip must be structural: a whole enclosed segment is non-speech, but a speech segment that
/// merely contains a bracket is kept, so real words are never dropped for punctuation.
@Test func onlyAWhollyEnclosedSegmentIsANonSpeechAnnotation() {
  #expect(WhisperTranscript.isNonSpeechAnnotation("[BLANK_AUDIO]"))
  #expect(WhisperTranscript.isNonSpeechAnnotation("[ Silence ]"))
  #expect(WhisperTranscript.isNonSpeechAnnotation("(silence)"))
  // Speech that contains a bracket is not enclosed by it, so it is speech.
  #expect(!WhisperTranscript.isNonSpeechAnnotation("hello (there)"))
  #expect(!WhisperTranscript.isNonSpeechAnnotation("the meeting [was] moved"))
  // A lone bracket is not an enclosure and must not read as one.
  #expect(!WhisperTranscript.isNonSpeechAnnotation("["))
  // A real sentence survives untouched.
  #expect(WhisperTranscript.speech(fromSegments: ["Buy milk (two)."]) == "Buy milk (two).")
}

// MARK: - Windowed re-decode confirmation (SPEC.md A.91)

private func seg(_ text: String, _ start: TimeInterval, _ end: TimeInterval) -> DecodedSegment {
  DecodedSegment(text: text, start: start, end: end)
}

/// A dictation short enough to have no segments behind the last few confirms nothing and does not
/// move the resume point, so the whole decode is re-run each time — the old behaviour, kept for the
/// short case where it is cheap.
@Test func aShortDecodeConfirmsNothingAndKeepsResumingFromTheStart() {
  var c = SegmentConfirmation()  // requiredForConfirmation defaults to 2
  c.ingest([seg("the", 0, 1), seg("cat", 1, 2)])
  #expect(c.resumeAt == 0)
  #expect(c.text == "the cat")
}

/// Once enough segments sit behind them, the leading segments are confirmed and the next decode
/// resumes from the end of the last confirmed one, so already-decoded audio is not decoded again.
@Test func decodesAreWindowedByConfirmingLeadingSegments() {
  var c = SegmentConfirmation()
  c.ingest([seg("the", 0, 1), seg("quick", 1, 2), seg("brown", 2, 3), seg("fox", 3, 4)])
  #expect(c.resumeAt == 2)  // "the" and "quick" confirmed; the last two stay tentative
  #expect(c.text == "the quick brown fox")

  // The next decode resumed at 2 and returns the tentative tail plus new audio. The confirmed
  // prefix must accumulate rather than repeat: "brown" is confirmed once, not twice.
  c.ingest([seg("brown", 2, 3), seg("fox", 3, 4), seg("jumps", 4, 5)])
  #expect(c.resumeAt == 3)
  #expect(c.text == "the quick brown fox jumps")
}

/// A non-speech annotation drops out of the text but still counts for timing, so the resume point
/// moves past silence rather than decoding it again.
@Test func aConfirmedAnnotationAdvancesTheResumePointButAddsNoText() {
  var c = SegmentConfirmation()
  c.ingest([seg("hello", 0, 1), seg("[BLANK_AUDIO]", 1, 2), seg("world", 2, 3), seg("[ Silence ]", 3, 4)])
  #expect(c.resumeAt == 2)  // advanced past the confirmed annotation at 1-2
  #expect(c.text == "hello world")
}

/// Finishing confirms everything left and clears the tentative tail, so the settled text is the
/// whole dictation with nothing still grey.
@Test func finalizingConfirmsTheRemainingSegments() {
  var c = SegmentConfirmation()
  c.ingest([seg("one", 0, 1), seg("two", 1, 2), seg("three", 2, 3), seg("four", 3, 4)])
  c.finalize([seg("three", 2, 3), seg("four", 3, 4), seg("five", 4, 5)])
  #expect(c.text == "one two three four five")
  #expect(c.tentative.isEmpty)
}

// MARK: - The 0.0.80 reappearance (2026-09-23): a dismissal's stop, and a rewrite after a send (A.94b)

/// Through the real container: a dismissal while typing a dictation leaves its stop for the app to
/// read. Until 0.0.81 `willDismiss` cleared the container straight after writing the stop, and
/// `DictationHandoff.clear()` takes `request.json` with the transcript, so the app never saw it.
@MainActor
@Test func aDismissalsStopReachesTheContainerAndStaysThere() throws {
  let store = SharedDictationStore()
  let field = Field()
  let session = UUID()
  DictationHandoff.clear()
  defer { DictationHandoff.clear() }
  try #require(DictationHandoff.write(DictationTranscript(
    session: session, revision: 1, settled: "", volatile: "The train", state: .listening,
    changed: Date())))
  let client = DictationClient(document: field, store: store, hasFullAccess: { true }, open: { _ in })
  client.didPresent()
  #expect(field.text == "The train", "the live dictation was not adopted and typed")

  client.willDismiss()
  #expect(DictationHandoff.request()?.session == session, "the stop was not left for the app to read")
  #expect(store.stopPending(for: session))
  #expect(DictationHandoff.delivery()?.inserted == "The train", "the delivered mark went with the stop")
}

/// The whole chain the report shows (three copies of one dictation, each longer): a
/// dismissal while typing, the app's heartbeat rewriting `.listening` while it finalises, and the
/// keyboard presenting again into the same field. The presentation reads the pending stop and does not
/// adopt, so nothing is typed a second time.
@MainActor
@Test func aPresentationWhileADictationIsBeingStoppedTypesNothingAgain() {
  let field = Field()
  let store = FakeStore()
  store.armedAt = Date()
  let first = makeClient(field: field, store: store)
  first.toggle()
  guard case .starting(let session) = first.phase else {
    Issue.record("the armed start did not begin")
    return
  }
  store.current = DictationTranscript(
    session: session, revision: 1, settled: "", volatile: "The train leaves", state: .listening,
    changed: Date())
  first.poll()
  #expect(field.text == "The train leaves")

  first.willDismiss()
  #expect(store.pendingRequest?.action == .stop, "the stop did not survive the dismissal")
  store.current = DictationTranscript(
    session: session, revision: 2, settled: "", volatile: "The train leaves soon", state: .listening,
    changed: Date())

  let second = makeClient(field: field, store: store)
  second.didPresent()
  #expect(field.text == "The train leaves", "the transcript was typed again after the copy in the field")
  #expect(second.phase == .idle, "a dictation being stopped was adopted")
}

/// After a send, a revision rewrites the first word ("Well" to
/// "While"). Messages reports `nil` before the caret of an emptied field (A.87); 0.0.79 read that as
/// "unknown" and applied the rewrite, whose deletes met an empty field and whose insert typed
/// the rest of the sentence into it. Now `nil` is nothing before the caret and the follower re-anchors.
@MainActor
@Test func aRewriteAfterASendTypesNothingIntoTheEmptiedField() {
  let field = Field()
  let store = FakeStore()
  store.armedAt = Date()
  let client = makeClient(field: field, store: store)
  client.toggle()
  guard case .starting(let session) = client.phase else {
    Issue.record("the armed start did not begin")
    return
  }
  store.current = DictationTranscript(
    session: session, revision: 1, settled: "", volatile: "Well the bus is late.", state: .listening,
    changed: Date())
  client.poll()
  field.emptyInPlace()  // the send
  field.reportedContext = .some(nil)
  store.current = DictationTranscript(
    session: session, revision: 2, settled: "", volatile: "While the bus is late,", state: .listening,
    changed: Date())
  client.poll()
  #expect(field.text == "", "the rewrite's tail landed in the emptied field")
}

// MARK: - A send closes the clip, appends included (2026-09-24, A.94c)

/// A reported symptom was text still typed into the box after a send. Parakeet
/// transcribes up to two seconds behind the voice, so the last words of a message are often read
/// after the send. They extend the transcript, and 0.0.81 let an extension through as an append,
/// into the emptied field.
@MainActor
@Test func aSentClipsTailTranscribedAfterTheSendIsNotTyped() {
  let field = Field()
  let store = FakeStore()
  store.armedAt = Date()
  let client = makeClient(field: field, store: store)
  client.toggle()
  guard case .starting(let session) = client.phase else {
    Issue.record("the armed start did not begin")
    return
  }
  store.current = DictationTranscript(
    session: session, revision: 1, settled: "", volatile: "Well the bus is late", state: .listening,
    changed: Date())
  client.poll()
  field.emptyInPlace()  // the send
  field.reportedContext = .some(nil)
  store.current = DictationTranscript(
    session: session, revision: 2, settled: "", volatile: "Well the bus is late again today.",
    state: .listening, changed: Date())
  client.poll()
  #expect(field.text == "", "the sent message's tail was typed into the emptied field")

  // The dictation carries on as a fresh transcription, so what is said next lands on its own.
  guard case .starting(let next) = client.phase, next != session else {
    Issue.record("the dictation did not carry on after the send: \(client.phase)")
    return
  }
  #expect(store.pendingRequest == DictationRequest(session: next, action: .start, made: store.pendingRequest!.made))
  field.reportedContext = nil
  store.current = DictationTranscript(
    session: next, revision: 1, settled: "", volatile: "Two other things", state: .listening,
    changed: Date())
  client.poll()
  #expect(field.text == "Two other things")
}

/// The same after tapping the red bar to stop: the stop's final reading lands after the send.
@MainActor
@Test func aStoppedDictationSentBeforeItFinishesTypesNothing() {
  let field = Field()
  let store = FakeStore()
  store.armedAt = Date()
  let client = makeClient(field: field, store: store)
  client.toggle()
  guard case .starting(let session) = client.phase else {
    Issue.record("the armed start did not begin")
    return
  }
  store.current = DictationTranscript(
    session: session, revision: 1, settled: "", volatile: "Well the bus is late", state: .listening,
    changed: Date())
  client.poll()
  client.stopDictation()
  #expect(client.phase == .stopping(session))
  field.emptyInPlace()  // sent while the app finishes
  field.reportedContext = .some(nil)
  store.current = DictationTranscript(
    session: session, revision: 2, settled: "Well the bus is late again today.", volatile: "",
    state: .finished, changed: Date())
  client.poll()
  #expect(field.text == "", "the stop's final reading was typed into the emptied field")
  #expect(client.phase == .idle)
  #expect(store.consumed == [session])
}

/// The armed app takes a start from rest and over a live transcription (the carry-on after a send),
/// never for the session it is already running, and not while it is preparing or finalising a stop.
@Test func theAppTakesAStartFromRestOrOverALiveTranscription() {
  let live = UUID()
  let next = UUID()
  #expect(DictationRecorder.takesStart(for: next, status: .idle, live: nil))
  #expect(DictationRecorder.takesStart(for: next, status: .listening, live: live))
  #expect(!DictationRecorder.takesStart(for: live, status: .listening, live: live))
  #expect(!DictationRecorder.takesStart(for: next, status: .preparing, live: live))
  #expect(!DictationRecorder.takesStart(for: next, status: .finishing, live: live))
  #expect(!DictationRecorder.takesStart(for: next, status: .failed("x"), live: nil))
}

// MARK: - The voice keyboard (SPEC.md A.99)

@MainActor
@Test func aPresentationStartsADictationOverTheContainerWhenTheAppIsArmed() {
  let field = Field()
  let store = FakeStore()
  store.armedAt = Date()
  var opened: URL?
  let client = makeClient(field: field, store: store) { opened = $0 }

  #expect(client.beginIfArmed())
  #expect(store.starts.count == 1, "an armed presentation did not ask the app to start")
  #expect(opened == nil, "a presentation must never open the app")
  #expect(client.phase == .starting(store.starts[0]))
}

@MainActor
@Test func aPresentationNeverOpensTheAppFromCold() {
  // Opening the app from an appear loops: the app comes forward, the person swipes back, the
  // keyboard presents again. So from cold a presentation does nothing and the button starts it.
  for heartbeat in [nil, Date(timeIntervalSinceNow: -10)] as [Date?] {
    let store = FakeStore()
    store.armedAt = heartbeat
    var opened: URL?
    let client = makeClient(field: Field(), store: store) { opened = $0 }
    #expect(!client.beginIfArmed())
    #expect(opened == nil)
    #expect(store.starts.isEmpty)
    #expect(client.phase == .idle)
  }
}

@MainActor
@Test func aPresentationDoesNotSupersedeADictationAlreadyRunning() {
  let store = FakeStore()
  store.armedAt = Date()
  let client = makeClient(field: Field(), store: store)
  client.begin()
  let first = store.starts
  #expect(!client.beginIfArmed(), "a second presentation started over a live dictation")
  #expect(store.starts == first)
}

@MainActor
@Test func aPresentationWithoutFullAccessStartsNothing() {
  let store = FakeStore()
  store.armedAt = Date()
  let client = makeClient(field: Field(), store: store, fullAccess: false)
  #expect(!client.beginIfArmed())
  #expect(store.starts.isEmpty)
}

@MainActor
@Test func bothKeyboardsDrawTheClientsStatusAndItFollowsThePhase() {
  // The voice keyboard and the typing keyboard's strip draw `client.status` and nothing else
  // (SPEC.md A.100), so the phase-to-status mapping is the whole of what either can show.
  let field = Field()
  let store = FakeStore()
  store.armedAt = Date()
  let client = makeClient(field: field, store: store)
  var changes = 0
  client.onChange = { changes += 1 }
  client.pollMicrophone()
  #expect(client.status == DictationStatus(microphone: .on))
  #expect(changes == 1, "reading the mic did not tell the surfaces")

  client.toggle()
  guard case .starting(let session) = client.phase else {
    Issue.record("did not start")
    return
  }
  #expect(client.status.dictation == .starting)
  store.current = DictationTranscript(
    session: session, revision: 1, settled: "", volatile: "hi", state: .listening, model: "Parakeet")
  client.poll()
  #expect(client.status.dictation == .live(model: "Parakeet"))
  client.stopDictation()
  #expect(client.status.dictation == .stopping)
  #expect(client.microphone == .on, "Stop Dictation turned off the microphone too; only Turn Off Microphone does")
  store.current = DictationTranscript(
    session: session, revision: 2, settled: "hi.", volatile: "", state: .failed, failure: "lost it")
  client.poll()
  #expect(client.status.dictation == .failed("lost it"))
  #expect(client.status.primaryAction == .dismiss)
}

// MARK: - The moment words start being written (SPEC.md A.102)

@Test func beganRecordingIsOnlyTheMomentWordsStartBeingWritten() {
  let rest = DictationStatus(microphone: .on)
  let starting = DictationStatus(microphone: .on, dictation: .starting)
  let live = DictationStatus(microphone: .on, dictation: .live(model: nil))
  let named = DictationStatus(microphone: .on, dictation: .live(model: "Whisper Base"))
  let paused = DictationStatus(microphone: .on, dictation: .paused(model: "Whisper Base"))
  let stopping = DictationStatus(microphone: .on, dictation: .stopping)

  #expect(live.beganRecording(since: starting), "a start going live is the moment")
  #expect(named.beganRecording(since: paused), "a resume is the moment")
  #expect(!named.beganRecording(since: live), "the model being named is not a new start")
  #expect(!paused.beganRecording(since: named), "a pause is not a start")
  #expect(!stopping.beganRecording(since: live), "a stop is not a start")
  #expect(!starting.beganRecording(since: rest), "starting has typed nothing yet")
}

@MainActor
@Test func theFeedbackTapsOnceWhenADictationGoesLiveAndNotOnAppearing() {
  var taps = 0
  var enabled = true
  let feedback = DictationFeedback(play: { taps += 1 }, isEnabled: { enabled })
  let field = Field()
  let store = FakeStore()
  store.armedAt = Date()
  let client = makeClient(field: field, store: store, feedback: feedback)
  client.present()
  client.toggle()
  guard case .starting(let session) = client.phase else {
    Issue.record("did not start")
    return
  }
  #expect(taps == 0, "starting is not yet the moment to talk")

  store.current = DictationTranscript(
    session: session, revision: 1, settled: "", volatile: "hi", state: .listening)
  client.poll()
  #expect(taps == 1, "no tap when the dictation went live")

  store.current = DictationTranscript(
    session: session, revision: 2, settled: "", volatile: "hi", state: .listening,
    model: "Whisper Base")
  client.poll()
  #expect(taps == 1, "the model being named tapped again")

  client.setPaused(true)
  client.setPaused(false)
  #expect(taps == 2, "a resume is words starting again and taps once")

  // The system's keyboard haptic switch, off.
  enabled = false
  client.setPaused(true)
  client.setPaused(false)
  #expect(taps == 2, "tapped with keyboard haptics off")
  client.dismiss()
}

@MainActor
@Test func appearingOverADictationAlreadyBeingWrittenDoesNotTap() {
  // `DictationClient.present()` resets the feedback and feeds it what is already true, so a keyboard
  // that appears over live words has seen no start and gives no tap.
  var taps = 0
  let feedback = DictationFeedback(play: { taps += 1 }, isEnabled: { true })
  let live = DictationStatus(microphone: .on, dictation: .live(model: nil))
  feedback.follow(DictationStatus(microphone: .on))
  feedback.reset()
  feedback.follow(live)
  #expect(taps == 0, "a first look after a reset tapped")
  feedback.follow(DictationStatus(microphone: .on, dictation: .paused(model: nil)))
  feedback.follow(live)
  #expect(taps == 1, "a resume after the first look did not tap")
}

@MainActor
@Test func theMicrophoneBreathesOnlyWhileWordsAreBeingWritten() {
  let mic = MicrophoneImageView()
  mic.draw(DictationStatus(microphone: .on))
  #expect(!mic.isBreathingForTesting)
  mic.draw(DictationStatus(microphone: .on, dictation: .live(model: nil)))
  #expect(mic.isBreathingForTesting == !UIAccessibility.isReduceMotionEnabled)
  mic.draw(DictationStatus(microphone: .on, dictation: .paused(model: nil)))
  #expect(!mic.isBreathingForTesting, "a paused dictation breathed")
  #expect(mic.image != nil)
}
