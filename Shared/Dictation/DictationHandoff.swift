// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md Appendix A.91 — the dictation trial.
//   PRIVACY.md — this is the one place other than the paste cache where text a person
//   produced sits in the shared container, and that document does not yet say so. The
//   sentence that describes it is still to be written; until then this file is where a reader
//   checks what crosses.
//   Apple, "Configuring open access for a custom keyboard": without open access a keyboard
//   has "read-only access to the containing app's shared containers", so the stop request
//   below lands only with Full Access, and the transcript can be read without it.

import Foundation

/// The two files the app and the keyboard pass between them during a dictation, and the
/// URL that starts one.
///
/// **Its own directory and its own type, not `SharedSettings`.** That suite's docstring
/// says nothing a person typed goes through it and nothing ever should, and a transcript
/// is exactly that. `DerivedWords`, `VerbatimSkips` and `PasteCache` are the precedent: a
/// thing that is not a setting gets a file the app can describe on its own terms and clear
/// on its own button.
///
/// **What crosses is short-lived and replaced, never appended.** One transcript file holds
/// the current dictation and is overwritten by the next; `clear()` removes it when the
/// dictation ends and the keyboard has read the last revision. TypeWhisper's documentation
/// describes its own exchange as "the short-lived recording state and result"; this is the
/// same claim, made checkable by there being one file.
public enum DictationHandoff {
  /// The URL scheme the app registers, and the host that names a start. Read from the app's
  /// `Info.plist` by iOS and spelled here once for the keyboard to build.
  public static let scheme = "borekey"
  private static let startHost = "dictate"

  /// The URL that opens the app and starts a dictation for `session`.
  ///
  /// **It carries the session and nothing else.** The field the hold began in is not carried: the app
  /// never sees the field, and the field's identity does not survive the round trip this URL sets off
  /// (the keyboard is torn down while the app is up), so an echoed identity could not be matched on the
  /// way back (SPEC.md A.91). Field anchoring is the keyboard's own, within a single presentation.
  public static func startURL(for session: UUID) -> URL {
    var components = URLComponents()
    components.scheme = scheme
    components.host = startHost
    components.queryItems = [URLQueryItem(name: "session", value: session.uuidString)]
    return components.url!
  }

  /// The session a start URL names, or `nil` for any other URL the app is handed.
  public static func session(from url: URL) -> UUID? {
    guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
      components.scheme == scheme, components.host == startHost,
      let value = components.queryItems?.first(where: { $0.name == "session" })?.value
    else { return nil }
    return UUID(uuidString: value)
  }

  /// Where the files live, or `nil` when the app group is unreachable — the same real
  /// state `SharedSettings.store` has, and for the same reasons.
  static var directory: URL? {
    FileManager.default
      .containerURL(forSecurityApplicationGroupIdentifier: SharedSettings.appGroupIdentifier)?
      .appendingPathComponent("Dictation", isDirectory: true)
  }

  static var transcriptFile: URL? {
    directory?.appendingPathComponent("transcript.json", isDirectory: false)
  }
  static var requestFile: URL? {
    directory?.appendingPathComponent("request.json", isDirectory: false)
  }
  static var armedFile: URL? {
    directory?.appendingPathComponent("armed.json", isDirectory: false)
  }
  /// The delivered mark: how much of the live dictation a keyboard has already put in a field, so a
  /// keyboard that adopts it after a teardown continues from there rather than re-inserting it all
  /// (SPEC.md A.91). Written by the keyboard, read by the next keyboard; the same short-lived, cleared
  /// text as the transcript, holding a prefix of it.
  static var deliveryFile: URL? {
    directory?.appendingPathComponent("delivery.json", isDirectory: false)
  }

  public static func transcript() -> DictationTranscript? {
    read(transcriptFile)
  }

  public static func request() -> DictationRequest? {
    read(requestFile)
  }

  /// The app's last armed heartbeat, or `nil` when it has never written one or has cleared it on
  /// disarm. The keyboard reads this to decide whether a start can skip the URL. SPEC.md A.91.
  public static func armedHeartbeat() -> ArmedHeartbeat? {
    read(armedFile)
  }

  /// The delivered mark for the live dictation, or `nil` when none was written. SPEC.md A.91.
  public static func delivery() -> DictationDelivery? {
    read(deliveryFile)
  }

  /// The keyboard records how much of the live dictation it has delivered to the field. Written on
  /// each edit that lands, read by a keyboard that adopts the dictation after a teardown.
  @discardableResult
  public static func write(_ delivery: DictationDelivery) -> Bool {
    write(delivery, to: deliveryFile)
  }

  /// The app stamps that it is alive and armed. Written on a timer while the microphone is held
  /// open between dictations; the keyboard reads its freshness.
  @discardableResult
  public static func writeArmedHeartbeat(_ heartbeat: ArmedHeartbeat = ArmedHeartbeat()) -> Bool {
    write(heartbeat, to: armedFile)
  }

  /// Removes the armed heartbeat, so the keyboard reads the app as gone at once rather than
  /// waiting for the last stamp to age out. The app calls this on disarm.
  public static func clearArmed() {
    if let url = armedFile { try? FileManager.default.removeItem(at: url) }
  }

  /// Replaces the transcript. Answers whether the write landed, which it does not from a
  /// keyboard without Full Access; the app is the only writer of this file, so from there
  /// a `false` is a container that is not reachable.
  @discardableResult
  public static func write(_ transcript: DictationTranscript) -> Bool {
    write(transcript, to: transcriptFile)
  }

  /// Leaves a request for the app. From the keyboard this needs Full Access; without it
  /// the write does not land, and the keyboard's own state says so (`DictationClient`).
  @discardableResult
  public static func write(_ request: DictationRequest) -> Bool {
    write(request, to: requestFile)
  }

  public static func clearRequest() {
    if let url = requestFile { try? FileManager.default.removeItem(at: url) }
  }

  /// Removes the transcript, the request and the delivered mark. The app calls this when a dictation
  /// is over and the result has had time to be read; nothing about a dictation outlives it in the
  /// container, the delivered mark included, so a finished session leaves nothing for the next
  /// presentation to restore.
  public static func clear() {
    for url in [transcriptFile, requestFile, deliveryFile].compactMap({ $0 }) {
      try? FileManager.default.removeItem(at: url)
    }
  }

  private static func read<T: Decodable>(_ url: URL?) -> T? {
    guard let url, let data = FileManager.default.contents(atPath: url.path) else { return nil }
    return try? JSONDecoder().decode(T.self, from: data)
  }

  private static func write<T: Encodable>(_ value: T, to url: URL?) -> Bool {
    guard let url, let directory, let data = try? JSONEncoder().encode(value) else {
      return false
    }
    do {
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      try data.write(to: url, options: .atomic)
      return true
    } catch {
      return false
    }
  }
}
