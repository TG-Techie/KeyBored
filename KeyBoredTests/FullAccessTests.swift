// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md Appendix A.53 — what is and is not documented about a keyboard extension
//   without open access, and the two device symptoms that made this feature.

import Testing

@testable import KeyBored

/// **Three states because there are three situations, not because three reads well.**
@Test func theKeyboardsReportDecidesWhatTheAppShows() {
  #expect(FullAccess.state(reported: true) == .granted)
  #expect(FullAccess.state(reported: false) == .denied)
  #expect(FullAccess.state(reported: nil) == .unreported)
}

/// **Nothing reported is never rendered as Full Access being off**, and this is the
/// assertion that keeps it that way.
///
/// A keyboard without open access has read-only access to the shared container, so being
/// unable to report is one of the things not having the permission does. Collapsing
/// `unreported` into `denied` would state as a fact something that the absence of the fact
/// cannot establish, and it would do it in the one place a person is being told about a
/// permission.
@Test func silenceIsNotADenial() {
  #expect(FullAccess.state(reported: nil) != .denied)
}

/// The route a person reads off their own screen ends with the keyboard's own name, because each
/// of the app's keyboards is its own row in the Keyboards list.
@Test func theWrittenRouteNamesTheKeyboard() {
  let route = FullAccess.settingsSentence(for: "BoreKey Voice")
  #expect(route.hasSuffix("then BoreKey Voice."))
  #expect(route.contains("Keyboards"))
}

/// **Each keyboard is set up on its own** (SPEC.md A.100): the app finds both embedded keyboards,
/// and neither keyboard's report stands in for the other's.
@Test func theAppFindsBothKeyboardsAndKeepsTheirReportsApart() {
  let embedded = KeyboardInstallation.embedded
  #expect(embedded.count == 2, "the app did not find exactly its two keyboards: \(embedded)")
  #expect(embedded.first?.name == Branding.displayName, "the typing keyboard is not listed first")

  let typing = AppKeyboard(id: "t", name: "BoreKey", isVoice: false, installation: .added, fullAccess: .granted)
  let voice = AppKeyboard(id: "v", name: "BoreKey Voice", isVoice: true, installation: .notAdded, fullAccess: .unreported)
  let setup = KeyboardSetup(keyboards: [typing, voice])
  #expect(setup.installationFooter == SettingsFooter.installationNotAdded)
  #expect(setup.fullAccessFooter == FullAccess.settingsSentence(for: "BoreKey Voice"))
  #expect(setup.anyHasFullAccess)
  #expect(voice.installationLine == "BoreKey Voice is not added to your keyboards yet.")
  #expect(voice.fullAccessLine == "Open BoreKey Voice once to check Full Access.")

  let done = KeyboardSetup(keyboards: [typing])
  #expect(done.installationFooter == SettingsFooter.installationAdded)
  #expect(done.fullAccessFooter == SettingsFooter.fullAccessGranted)
  #expect(!KeyboardSetup(keyboards: [voice]).anyHasFullAccess)
}

/// **Either keyboard can dictate**: the voice keyboard with no switch, so while it may be
/// added the app offers the microphone whatever Dictate by Holding Return says.
@Test func theVoiceKeyboardIsFoundByItsOwnDeclarationAndOffersDictation() {
  let embedded = KeyboardInstallation.embedded
  #expect(embedded.filter(\.isVoice).count == 1, "not exactly one voice keyboard: \(embedded)")
  #expect(embedded.first?.isVoice == false, "the typing keyboard reads as the voice keyboard")

  func setup(_ voice: KeyboardInstallation.State) -> KeyboardSetup {
    KeyboardSetup(keyboards: [
      AppKeyboard(id: "t", name: "BoreKey", isVoice: false, installation: .added, fullAccess: .granted),
      AppKeyboard(id: "v", name: "BoreKey Voice", isVoice: true, installation: voice, fullAccess: .granted),
    ])
  }
  #expect(setup(.added).voiceKeyboardMayBeAdded)
  #expect(setup(.unknown).voiceKeyboardMayBeAdded)
  #expect(!setup(.notAdded).voiceKeyboardMayBeAdded)
}

@Test func installationIsReadFromTheEnabledList() {
  #expect(KeyboardInstallation.state(of: "a", enabled: ["a", "b"]) == .added)
  #expect(KeyboardInstallation.state(of: "a", enabled: ["b"]) == .notAdded)
  #expect(KeyboardInstallation.state(of: "a", enabled: nil) == .unknown)
}
