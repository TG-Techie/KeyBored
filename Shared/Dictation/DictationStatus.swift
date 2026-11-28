// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md A.91 (the nested states), A.100 (one dictation state for every surface), A.112 (one
//     vocabulary: the microphone is turned on and off, a dictation is started, paused, and stopped).

import Foundation

/// Everything any surface shows about dictation: whether the app holds the microphone, and what the
/// dictation going into the field is doing. The typing keyboard's strip, the voice keyboard, the app's
/// screens and the Live Activity all draw this one value, so no surface can name a state the others do
/// not have or word it differently (AGENTS.md, "Business logic is separated from presentation").
///
/// **Two things, each with its own noun and its own verbs, and no word shared between them** (SPEC.md
/// A.112). The microphone is turned on and off. A dictation is started, paused and resumed, and
/// stopped. They are orthogonal because the app holds the microphone across dictations (A.91): it can
/// be on with no dictation, and a dictation can be starting before it is on. Turning the microphone off
/// ends a dictation with it, because there is nothing left to hear, and its words are kept.
///
/// Pausing belongs to the dictation, not the microphone: each dictation starts unpaused, so a pause
/// with no dictation would mean nothing, and the type has no way to say one.
///
/// Codable and Hashable because the Live Activity's content state is this value itself
/// (`DictationActivityAttributes.ContentState`): the activity carries the status rather than a copy
/// of some of its fields, so the widget extension draws from the same words as every other surface.
public struct DictationStatus: Hashable, Codable, Sendable {
  public enum Microphone: Hashable, Codable, Sendable, CaseIterable {
    case off
    case on
  }

  public enum Dictation: Hashable, Codable, Sendable {
    case starting
    /// Words are arriving. The model name is the app's, `nil` until it has said.
    case live(model: String?)
    /// Still going, with the microphone held, but nothing heard is typed until it resumes.
    case paused(model: String?)
    case stopping
    /// A start that did not happen or a dictation that ended abnormally, with the reason.
    case failed(String)
  }

  public var microphone: Microphone
  public var dictation: Dictation?
  /// Without Full Access a keyboard can neither open the app nor reach the container (A.91).
  public var hasFullAccess: Bool

  public init(microphone: Microphone, dictation: Dictation? = nil, hasFullAccess: Bool = true) {
    self.microphone = microphone
    self.dictation = dictation
    self.hasFullAccess = hasFullAccess
  }

  // MARK: - What can be done

  /// Turn Off Microphone, in one tap from any state; a dictation in progress ends with it.
  public var canTurnOffMicrophone: Bool { microphone == .on }
  /// Stop Dictation ends the dictation and leaves the microphone as it is.
  public var canStopDictation: Bool {
    switch dictation {
    case .starting?, .live?, .paused?: return true
    case .stopping?, .failed?, nil: return false
    }
  }
  public var canPause: Bool {
    if case .live = dictation { return true }
    return false
  }
  public var canResume: Bool {
    if case .paused = dictation { return true }
    return false
  }
  /// A dictation is in progress or ending, so a keyboard's strip shows it rather than suggestions.
  public var showsDictation: Bool { dictation != nil }

  /// The one action a surface's main button takes now.
  public enum Action: Hashable, Codable, Sendable {
    case start
    case stop
    case dismiss

    public var title: String {
      switch self {
      case .start: return "Start Dictation"
      case .stop: return "Stop Dictation"
      case .dismiss: return "Dismiss"
      }
    }

    /// The same action where `dictationSummary` stands beside the button and already names the
    /// dictation: the typing keyboard's strip, which has room only for short labels. The
    /// accessibility label stays `title`, the full name, as `turnOffTitle` does for the microphone.
    public var shortTitle: String {
      switch self {
      case .stop: return "Stop"
      case .start, .dismiss: return title
      }
    }
  }

  public var primaryAction: Action? {
    guard hasFullAccess else { return nil }
    switch dictation {
    case nil: return .start
    case .starting?, .live?, .paused?: return .stop
    case .stopping?: return nil
    case .failed?: return .dismiss
    }
  }

  /// Whether words are being written now, which surfaces draw in the recording colour.
  public var isRecording: Bool {
    if case .live = dictation { return microphone == .on }
    return false
  }

  /// Whether this status is the moment words started being written, coming from `previous`: a
  /// start that has gone live, or a resume. It is the "go ahead and talk" moment, the one a
  /// keyboard marks with a tap of feedback (`DictationFeedback`), and only that moment: a model
  /// being named, a pause, or a stop changes the status without starting to write.
  public func beganRecording(since previous: DictationStatus) -> Bool {
    isRecording && !previous.isRecording
  }

  // MARK: - The words, once

  public static let turnOnMicrophoneTitle = "Turn On Microphone"
  public static let turnOffMicrophoneTitle = "Turn Off Microphone"
  /// The same action where `microphoneTitle` stands beside the button and already names the
  /// microphone: the voice keyboard and the Live Activity, which have room for two short buttons.
  public static let turnOffTitle = "Turn Off"
  public static let pauseTitle = "Pause"
  public static let resumeTitle = "Resume"
  /// The controls' symbols, drawn beside those words on the voice keyboard and the Live Activity.
  public static let pauseSymbol = "pause.fill"
  public static let resumeSymbol = "mic.fill"
  public static let turnOffMicrophoneSymbol = "mic.slash.fill"
  /// What a hold of the return key does while a dictation can be stopped: it stops the dictation,
  /// and leaves the microphone as it is. Not a slashed mic, which is the microphone turning off.
  public static let stopDictationSymbol = "stop.fill"
  /// What a hold of the return key does otherwise: it starts a dictation.
  public static let startDictationSymbol = "mic"

  /// The return key's dictation mark: what holding it does now.
  public var holdSymbol: String {
    canStopDictation ? Self.stopDictationSymbol : Self.startDictationSymbol
  }

  /// The pause control a surface draws now, Pause or Resume, or `nil` when there is no dictation to
  /// pause. `pauses` is what a tap asks for.
  public struct PauseControl: Hashable, Sendable {
    public let title: String
    public let symbol: String
    public let pauses: Bool
  }

  public var pauseControl: PauseControl? {
    if canPause {
      return PauseControl(title: Self.pauseTitle, symbol: Self.pauseSymbol, pauses: true)
    }
    if canResume {
      return PauseControl(title: Self.resumeTitle, symbol: Self.resumeSymbol, pauses: false)
    }
    return nil
  }

  /// The microphone as the value beside a "Microphone" label; `microphoneTitle` is the same word
  /// where there is no label to stand beside.
  public var microphoneValue: String {
    switch microphone {
    case .off: return "Off"
    case .on: return "On"
    }
  }

  public var microphoneTitle: String { "Microphone \(microphoneValue.lowercased())" }

  /// The SF Symbols iOS itself uses for a microphone and an open one.
  public var microphoneSymbol: String {
    switch microphone {
    case .off: return "mic"
    case .on: return "mic.fill"
    }
  }

  /// One sentence for what is happening, on a surface with room for it.
  public var line: String {
    guard hasFullAccess else { return "Turn on Full Access to dictate." }
    if let dictationLine { return dictationLine }
    return microphone == .off
      ? "The app opens to turn on the microphone." : "Ready for the next dictation."
  }

  /// What the Live Activity says once the app has stopped keeping it current. Stale means the app
  /// has not confirmed the state for longer than its refresh interval, which it does only if it was
  /// ended without the chance to end the activity; so the activity stops claiming a state it cannot
  /// vouch for (AGENTS.md, the "Microphone: On" row of 2026-09-12) and says where to look instead.
  public static let staleTitle = "Microphone status unknown"
  public static var staleLine: String { "Open \(Branding.displayName) to check." }

  /// The dictation as the value beside a "Dictation" label, or `nil` when there is none. A failure
  /// is named here and explained by the sentence a surface has for it (`dictationLine`).
  public var dictationValue: String? {
    switch dictation {
    case .starting?: return "Starting"
    case .live?: return "Dictating"
    case .paused?: return "Paused"
    case .stopping?: return "Finishing"
    case .failed?: return "Failed"
    case nil: return nil
    }
  }

  /// One sentence for the dictation, or `nil` when there is none.
  public var dictationLine: String? {
    switch dictation {
    case .starting?: return "Starting\u{2026}"
    case .live(let model)?: return Self.withModel("Typing what you say", model)
    case .paused(let model)?: return Self.withModel("Paused", model)
    case .stopping?: return "Finishing\u{2026}"
    case .failed(let reason)?: return reason
    case nil: return nil
    }
  }

  /// The dictation in a few words, or `nil` when there is none, for a surface whose controls stand
  /// beside it in one line: the typing keyboard's strip. It uses `dictationValue`'s words, the ones
  /// the app's rows use, so the strip and the Dictation screen name a state the same way.
  public var dictationSummary: String? {
    switch dictation {
    case .starting?: return "Starting\u{2026}"
    case .live(let model)?: return Self.withModel("Dictating", model)
    case .paused(let model)?: return Self.withModel("Paused", model)
    case .stopping?: return "Finishing\u{2026}"
    case .failed(let reason)?: return reason
    case nil: return nil
    }
  }

  private static func withModel(_ words: String, _ model: String?) -> String {
    guard let model, !model.isEmpty else { return words }
    return "\(words) \u{00B7} \(model)"
  }
}
