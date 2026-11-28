// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md Appendix A.75 — what could and could not be verified on this machine.

import AppIntents

/// Answers "which build of this am I looking at" from Siri and from the Shortcuts app.
///
/// **The string comes from `BuildInfo.summary` and is not assembled here**, so what Siri
/// says back is what the app's own Build section shows. A version formatted twice is a
/// version that eventually disagrees with itself.
///
/// **The intent is in the container app rather than the keyboard**, because the commit is
/// stamped into every product's `Info.plist` and the app is the one of the two that Siri
/// and Shortcuts can run.
struct GetVersionIntent: AppIntent {
  static let title: LocalizedStringResource = "Get Version"

  static let description = IntentDescription(
    "Returns this app's name, version and the commit it was built from.")

  /// Nothing about answering needs the app in front of you, and opening it to read one
  /// line would be the slower version of what this intent is for.
  static let openAppWhenRun = false

  func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
    let summary = BuildInfo.summary
    return .result(value: summary, dialog: IntentDialog(stringLiteral: summary))
  }
}

/// Puts the intent in front of a person without them having to build a shortcut first.
///
/// An `AppShortcutsProvider` is what makes an action appear in the Shortcuts app's gallery
/// for this app and gives Siri phrases to listen for. `.applicationName` resolves to
/// `CFBundleDisplayName`, which is the one place the app's name is written — see
/// `Branding`.
struct BoreKeyAppShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(
      intent: GetVersionIntent(),
      phrases: [
        "What version of \(.applicationName) is this",
        "\(.applicationName) version",
      ],
      shortTitle: "Get Version",
      systemImageName: "info.circle",
    )
  }
}
