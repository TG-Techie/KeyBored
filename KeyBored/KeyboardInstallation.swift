// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.

import Foundation

/// One of this app's keyboards as the app can see it: its name, whether it has been added to iOS,
/// and what it last reported of its own Full Access.
///
/// **The app has two keyboards, the typing keyboard and the voice keyboard (SPEC.md A.99), and
/// each is set up on its own.** Each is added in Settings separately, and each reports Full Access
/// from its own process, so Setup states each one by name rather than one answer for both.
struct AppKeyboard: Equatable, Identifiable {
  /// The extension's bundle identifier: what `AppleKeyboards` lists and what its Full Access
  /// report is keyed by.
  let id: String
  /// The name iOS shows for it, read off the extension's bundle.
  let name: String
  /// Whether this is the voice keyboard, which dictates whatever Dictate by Holding Return says,
  /// read off the `BoreKeyIsVoiceKeyboard` key in its `Info.plist`.
  let isVoice: Bool
  let installation: KeyboardInstallation.State
  let fullAccess: FullAccess.State

  var installationLine: String {
    switch installation {
    case .added: "\(name) is added to your keyboards."
    case .notAdded: "\(name) is not added to your keyboards yet."
    case .unknown: "Could not check whether \(name) is added."
    }
  }

  var fullAccessLine: String {
    switch fullAccess {
    case .granted: "Full Access is on for \(name)."
    case .denied: "Full Access is off for \(name)."
    case .unreported: "Open \(name) once to check Full Access."
    }
  }
}

/// Every keyboard, and the one footer each Setup group carries for all of them.
struct KeyboardSetup: Equatable {
  var keyboards: [AppKeyboard]

  /// How to switch once every keyboard is added; how to add one otherwise. `unknown` is told to
  /// add it too, because the instructions are harmless if it turns out to be present and the
  /// alternative is telling nobody anything.
  var installationFooter: String {
    keyboards.allSatisfy { $0.installation == .added }
      ? SettingsFooter.installationAdded : SettingsFooter.installationNotAdded
  }

  /// What Full Access buys once every keyboard has it; the route for the first that does not.
  var fullAccessFooter: String {
    guard let missing = keyboards.first(where: { $0.fullAccess != .granted }) else {
      return SettingsFooter.fullAccessGranted
    }
    return SettingsFooter.fullAccessDenied(for: missing.name)
  }

  /// Whether dictation can be started from at least one keyboard: Full Access is what lets a
  /// keyboard open the app and write its requests (A.91).
  var anyHasFullAccess: Bool { keyboards.contains { $0.fullAccess == .granted } }

  /// Whether the voice keyboard may be among the person's keyboards: added, or not knowable. It
  /// dictates with no switch to turn on, so while it may be there the app offers what dictation
  /// needs (`AppSettings.offersDictation`). `unknown` counts, for the reason `installationFooter`
  /// gives: hiding the microphone from someone who has the keyboard is the worse mistake.
  var voiceKeyboardMayBeAdded: Bool {
    keyboards.contains { $0.isVoice && $0.installation != .notAdded }
  }

  /// Read fresh: the enabled list from the app's defaults and each report from the container.
  static var current: KeyboardSetup {
    let enabled = UserDefaults.standard.array(forKey: "AppleKeyboards") as? [String]
    return KeyboardSetup(
      keyboards: KeyboardInstallation.embedded.map { keyboard in
        AppKeyboard(
          id: keyboard.id, name: keyboard.name, isVoice: keyboard.isVoice,
          installation: KeyboardInstallation.state(of: keyboard.id, enabled: enabled),
          fullAccess: FullAccess.state(reported: SharedSettings.reportedFullAccess(of: keyboard.id)))
      })
  }
}

/// Whether a keyboard has actually been added to iOS.
///
/// The container app cannot type anywhere except inside itself until a person has been
/// through four screens of Settings, and until 0.0.18 nothing in the app said so. There was no onboarding, note or deep link to Settings to help a person add the keyboard.
/// A screen that tells someone to do a thing they have
/// already done is its own defect, so the instructions are shown against this answer
/// rather than unconditionally.
///
/// **There is no public API that names your own extension among the enabled keyboards.**
/// `UITextInputMode.activeInputModes` describes languages, not extensions. What does work
/// is the `AppleKeyboards` preference, a list of enabled keyboard identifiers readable
/// from the app's own `UserDefaults`. It is a preference rather than an interface, so it
/// can stop being there: when it is absent this reports `.unknown` and says so, rather
/// than reporting `.notAdded` and telling a person to install something they already
/// have.
enum KeyboardInstallation {
  enum State: Equatable {
    /// The extension is among the enabled keyboards.
    case added
    /// The list was readable and the extension is not in it.
    case notAdded
    /// The list could not be read, so nothing is known either way.
    case unknown
  }

  /// The rule, as a function of its inputs, so it can be tested without a preference.
  static func state(of identifier: String, enabled: [String]?) -> State {
    guard let enabled else { return .unknown }
    return enabled.contains(identifier) ? .added : .notAdded
  }

  /// The keyboard extensions embedded in this app, read off its `PlugIns` rather than written
  /// down here: the identifiers and names are written once each in `project.yml`. Filtered to
  /// the keyboard extension point, because a keyboard is not the only kind of extension an app
  /// embeds. Sorted by name, which puts the typing keyboard, named for the app, first. Read once,
  /// because an installed bundle does not change under a running process.
  static let embedded: [(id: String, name: String, isVoice: Bool)] = {
    guard let plugIns = Bundle.main.builtInPlugInsURL,
      let contents = try? FileManager.default.contentsOfDirectory(
        at: plugIns, includingPropertiesForKeys: nil)
    else { return [] }
    return
      contents
      .filter { $0.pathExtension == "appex" }
      .compactMap(Bundle.init(url:))
      .filter {
        ($0.infoDictionary?["NSExtension"] as? [String: Any])?["NSExtensionPointIdentifier"]
          as? String == "com.apple.keyboard-service"
      }
      .compactMap { bundle in
        guard let id = bundle.bundleIdentifier,
          let name = bundle.infoDictionary?["CFBundleDisplayName"] as? String
        else { return nil }
        return (id, name, bundle.infoDictionary?["BoreKeyIsVoiceKeyboard"] as? Bool ?? false)
      }
      .sorted { $0.name < $1.name }
  }()
}
