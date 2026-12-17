// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md Appendix A.91 — the dictation trial: what the extension cannot do, what the
//   references do instead, and why the transcript crosses the container in this shape.
//   TypeWhisper's iOS documentation (typewhisper.com, src/data/ios-docs.ts, read
//   2026-09-11): "the extension only exchanges the selected state and result through the
//   shared app container." This is that exchange, with one addition: the result is
//   handed over while it is still growing, so the keyboard can put it in the field live.

import Foundation

/// One dictation, as the app tells it to the keyboard.
///
/// **Two strings rather than one, because a live transcriber changes its mind.** Apple's
/// `SpeechTranscriber` with `.volatileResults` reports text that may still be revised until
/// it marks it final; WhisperKit re-decodes a growing window. `settled` is text the engine
/// will not take back; `volatile` is its current reading of the audio since. The keyboard
/// shows both and replaces only the second, so the field never loses a word the engine
/// had already committed and never keeps one it withdrew.
///
/// **`revision` is what makes polling cheap and ordering safe.** The keyboard reads the
/// file on a timer; a revision it has already applied is skipped without comparing text,
/// and a file written by an older session than the one the keyboard started cannot be
/// mistaken for the live one because `session` will not match.
public struct DictationTranscript: Codable, Equatable, Sendable {
  /// Where the dictation is in its life. `finished` and `failed` are terminal: the
  /// keyboard applies the last edit and stops listening to the file.
  public enum State: String, Codable, Sendable {
    /// The app is capturing audio and the strings below may still grow or change.
    case listening
    /// The engine has finalised: `settled` is the whole result and `volatile` is empty.
    case finished
    /// The app could not capture or transcribe. `failure` says what it saw, for the app's
    /// own screen; the keyboard leaves whatever text it had already inserted.
    case failed
  }

  public var session: UUID
  public var revision: Int
  public var settled: String
  public var volatile: String
  public var state: State
  public var failure: String?
  public var changed: Date
  /// The name and size of the model this dictation is using, e.g. "Whisper Base", so the
  /// keyboard's strip can name it while transcribing. The app is the one place that knows which
  /// model a dictation runs on (the keyboard never learns the engine), so it publishes it here
  /// rather than the keyboard deriving a second reading. Optional so an older container file, and
  /// a state where no model applies, both decode.
  public var model: String?

  public init(
    session: UUID, revision: Int, settled: String, volatile: String, state: State,
    failure: String? = nil, model: String? = nil, changed: Date = Date(),
  ) {
    self.session = session
    self.revision = revision
    self.settled = settled
    self.volatile = volatile
    self.state = state
    self.failure = failure
    self.model = model
    self.changed = changed
  }

  /// What the field should contain for this dictation right now.
  public var shown: String { settled + volatile }

  public var isTerminal: Bool { state != .listening }
}

/// What the keyboard asks of the app over the container: start a new dictation, or stop the
/// live one.
///
/// **A start is a request here only when the app is already alive and armed.** The keyboard
/// cannot start audio capture itself (A.91), so a cold start — the app not running — still has
/// to bring the app to the front with the `borekey://dictate` URL, and iOS's way of doing that
/// carries the audio session with it. But once the app is armed (holding the microphone open
/// between dictations so it stays background-alive, SPEC.md A.91, the Keep Microphone On setting), a
/// start no longer needs to open the app: the keyboard writes a `.start` request and the armed
/// app begins capturing without ever coming to the front, so focus stays in the host. The
/// keyboard chooses the path by whether the app's armed heartbeat is fresh (`DictationHandoff`).
///
/// **A stop is never the URL.** The person is back in the host by then and opening the app would
/// throw them out of it, so a stop is always this file the app watches. Wispr Flow's keyboard
/// shows the same shape from the outside: "Stop-recording toggle: Appears while dictating outside
/// the Flow app" (docs.wisprflow.ai, "Adapting to iOS 26.4", read 2026-09-11).
public struct DictationRequest: Codable, Equatable, Sendable {
  public enum Action: String, Codable, Sendable {
    /// Begin a dictation for `session` without opening the app. Honoured only by an armed app;
    /// a cold start still comes in over the URL, because a suspended app cannot be woken by a
    /// file it is not running to read.
    case start
    /// End the transcription session named by `session`, leaving the microphone on when
    /// Keep Microphone On is on. The transcription session, not the microphone session (SPEC.md A.91,
    /// the nested states).
    case stop
    /// Turn Off Microphone: release the tap and unload the model, ending a dictation in progress
    /// with it (SPEC.md A.112). Honoured by an armed app with or without a dictation; its `session`
    /// is a fresh id, for symmetry, and is not matched.
    case disarm
    /// Pause the dictation in progress: the microphone stays held and nothing heard is typed until
    /// `.resume`.
    case pause
    case resume
  }

  public var session: UUID
  public var action: Action
  public var made: Date

  public init(session: UUID, action: Action, made: Date = Date()) {
    self.session = session
    self.action = action
    self.made = made
  }
}

/// The app's "I am alive and armed" signal, written on a timer while the app holds the
/// microphone open between dictations (SPEC.md A.91, the Keep Microphone On setting).
///
/// **It is what lets the keyboard start a dictation without opening the app.** A suspended or
/// terminated app writes nothing, so a stale heartbeat means the app is gone and a start must
/// come in over the URL; a fresh one means the app is armed and a `.start` request will be seen.
/// The freshness window is the keyboard's (`DictationClient`), the same shape as the transcript's
/// liveness window: a signal older than a small multiple of the write interval was left by a
/// process that is gone. `at` is the last write; the keyboard compares it to now.
public struct ArmedHeartbeat: Codable, Equatable, Sendable {
  public var at: Date
  /// The dictation in progress is paused (`DictationStatus.Dictation.paused`).
  public var paused: Bool
  public init(at: Date = Date(), paused: Bool = false) {
    self.at = at
    self.paused = paused
  }
}

/// How much of a dictation a keyboard has already put into a field, persisted to the container so it
/// survives the keyboard being torn down (the delivered mark, SPEC.md A.91).
///
/// **It is the follower's baseline, moved to shared storage.** A keyboard that adopts a live
/// dictation on presentation restores this and continues from it, so text already placed in one
/// field is never re-inserted into the next — the multiple-paragraphs replay of a dictation that was
/// sent and then adopted after a teardown. Without it a fresh keyboard starts
/// from nothing and inserts the whole transcript. `inserted` is the prefix of the transcript's
/// `shown` that reached a field — the same text the transcript file already holds, so this adds no
/// new category of stored text; DictationHandoff describes both.
public struct DictationDelivery: Codable, Equatable, Sendable {
  public var session: UUID
  public var revision: Int
  public var inserted: String

  public init(session: UUID, revision: Int, inserted: String) {
    self.session = session
    self.revision = revision
    self.inserted = inserted
  }
}

/// The arithmetic that keeps a host field in step with a transcript, with no view and no
/// file in it, so it can be tested with strings.
///
/// A keyboard extension can do two things to a field: insert text at the caret and delete
/// one character behind it. So "the field should now show X, and it showed Y" is a number
/// of deletes and a string to insert, taken from the longest common prefix of the two.
/// Deleting back to the prefix and inserting the rest is the smallest edit those two
/// operations can express, and it never touches text the person typed before the
/// dictation started, because that text is not in either string.
///
/// **A write touches only text of this clip that is still at the caret, and that is the whole contract.** The
/// follower's record of what it inserted can go stale between revisions: the person sends the message
/// (emptying the field), edits the dictated text by hand, moves the caret, or taps another field, all
/// while transcription is still live. Rewriting then would delete whatever is now in front of the
/// caret and paste a correction of text that has moved on — the send-then-repopulate replay. So `reconcile` reads the field before it
/// deletes: a correction proceeds only while the field still holds, at the caret, the text it would
/// remove; otherwise the follower re-anchors and writes only what is genuinely new. And a field with
/// nothing before the caret holds none of the clip at all, so the clip is closed and nothing more of
/// it is written, appends included (SPEC.md A.94c). A keyboard can only ever delete backward from the
/// caret, so "still there" is "still at the caret", which is the same limit the mechanism already has.
public struct TranscriptFollower: Equatable, Sendable {
  /// What this follower's account says is in the field's dictated tail for this session — the
  /// baseline a rewrite diffs against, no longer trusted blind but checked against the field first.
  public private(set) var inserted: String
  /// The last revision applied, so a re-read of the same file is a no-op.
  public private(set) var revision: Int

  public init() {
    inserted = ""
    revision = -1
  }

  /// Seeds a follower to a delivered baseline restored on adoption (the delivered mark), so a
  /// re-presented keyboard continues from what a previous one delivered rather than re-inserting from
  /// nothing (SPEC.md A.91).
  public init(inserted: String, revision: Int) {
    self.inserted = inserted
    self.revision = revision
  }

  public struct Edit: Equatable, Sendable {
    /// How many characters to delete behind the caret before inserting.
    public let deleteBackward: Int
    public let insert: String

    public var isEmpty: Bool { deleteBackward == 0 && insert.isEmpty }
  }

  /// What `reconcile` asks of the field.
  public enum Step: Equatable, Sendable {
    /// Delete and insert at the caret.
    case edit(Edit)
    /// The field holds none of this clip: nothing precedes the caret, so it was sent or cleared. Nothing
    /// more of this transcript is written, and the follower answers `nil` from here on. What the person
    /// says next belongs to a new transcript, which the client starts (SPEC.md A.94c).
    case closed
  }

  /// Whether the clip this follower was writing has been closed by the field emptying under it.
  public private(set) var isClosed = false

  /// Plans the field change for a new transcript, records the new baseline, and returns the step to
  /// take — or `nil` when there is nothing to do. `fieldBefore` is what the host reports before the
  /// caret (`documentContextBeforeInput`): a bounded suffix of the field, empty when nothing is there.
  ///
  /// **The four outcomes, all one rule: write only onto text of this clip that is still at the caret.**
  /// - Nothing precedes the caret after this clip has written: the clip is **closed**. A send or a
  ///   clear empties the field, and whatever this transcript says next, a correction or an extension,
  ///   is the sent message's and not the field's. Extensions are the common case: an engine reads the
  ///   last words of a message after the send, because it runs behind the voice, and 0.0.79 to 0.0.81
  ///   let them through as appends (SPEC.md A.94c). The host's `nil` is passed here as empty, because
  ///   Messages and Safari report `nil` when nothing precedes the caret (SPEC.md A.87).
  /// - A pure append (no previously-inserted text is being rewritten) lands at the caret, wherever it
  ///   now is, while the field still holds something before it: this is what lets typing and dictation
  ///   interleave.
  /// - A rewrite applies while the field is consistent with what it would delete. `fieldBefore` is a
  ///   bounded suffix, so consistency is over the overlap: the shorter of `fieldBefore` and the
  ///   deleted text is a suffix of the longer. A rewrite longer than the returned context still applies
  ///   in full, because `deleteBackward` reaches past the visible window, and never-withholding (0.0.72)
  ///   is the rule a truncated context must not break from the other side.
  /// - Otherwise the field has moved on under text that is still there (a hand edit, the caret moved):
  ///   the follower re-anchors and writes nothing this revision, taking the transcript as its new
  ///   baseline, so the stale text is not rewritten and new speech continues as appends.
  public mutating func reconcile(
    _ transcript: DictationTranscript, fieldBefore: String,
  ) -> Step? {
    guard !isClosed, transcript.revision > revision else { return nil }
    revision = transcript.revision
    if !inserted.isEmpty, fieldBefore.isEmpty {
      isClosed = true
      return .closed
    }
    let target = transcript.shown
    let common = inserted.commonPrefix(with: target)
    let toDelete = String(inserted.dropFirst(common.count))
    let toInsert = String(target.dropFirst(common.count))
    let opensTheClip = inserted.isEmpty
    inserted = target

    if toDelete.isEmpty {
      guard !toInsert.isEmpty else { return nil }
      // The clip's first words are the only ones that meet text the person already had, so the space
      // between them is decided here and nowhere else. It is written to the field and kept out of
      // `inserted`, which stays the transcript's own text: every later diff, the delivered mark, and
      // the closing rule read the clip, and the space before it is the field's.
      let lead = opensTheClip ? Self.separator(before: fieldBefore, clip: toInsert) : ""
      return .edit(Edit(deleteBackward: 0, insert: lead + toInsert))
    }
    let consistent = fieldBefore.hasSuffix(toDelete) || toDelete.hasSuffix(fieldBefore)
    if !consistent { return nil }
    return .edit(Edit(deleteBackward: toDelete.count, insert: toInsert))
  }

  /// The space a clip opens with, so it does not join the word before the caret: "on the" and a
  /// second dictation's "the lazy dog" made "on thethe lazy dog", and "five." and "On the" made
  /// "five.On the" (measured 2026-11-27). An engine transcribes one utterance and knows
  /// nothing of the field, so the join is the keyboard's to make.
  ///
  /// A space goes in unless the caret already begins a word, or the clip begins with a mark that
  /// attaches to what precedes it. The caret begins a word after nothing, whitespace, an opening
  /// bracket, or an opening quote — the same places `SmartPunctuation` opens a quote, and for a
  /// straight quote that same rule says whether it opened or closed. `fieldBefore` is what the host
  /// reports before the caret, empty when it reports nothing, which reads as the start of the field.
  static func separator(before fieldBefore: String, clip: String) -> String {
    guard let first = clip.first, !first.isWhitespace, !attachingMarks.contains(first) else { return "" }
    guard let previous = fieldBefore.last, !previous.isWhitespace else { return "" }
    switch previous {
    case "(", "[", "{", SmartPunctuation.openingDoubleQuote, SmartPunctuation.openingSingleQuote:
      return ""
    case "\"", "'":
      let quote: SmartPunctuation.Quote = previous == "\"" ? .double : .single
      return SmartPunctuation.opens(quote, after: fieldBefore.dropLast().last) ? "" : " "
    default:
      return " "
    }
  }

  /// Marks that close onto the text before them, so a clip opening with one takes no space.
  private static let attachingMarks: Set<Character> = [
    ".", ",", ";", ":", "!", "?", ")", "]", "}", "…", SmartPunctuation.quote,
    SmartPunctuation.apostrophe,
  ]
}
