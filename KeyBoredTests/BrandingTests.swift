// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.

import Testing

@testable import KeyBored

/// The brand appears in exactly two places in this repository: `PRODUCT_DISPLAY_NAME` in
/// `project.yml`, and the literal below.
///
/// The literal is deliberate and is not a second source. It is the assertion that the
/// build setting actually reached the bundle, which nothing else checks — an empty or
/// missing `CFBundleDisplayName` builds, installs and runs, and shows the target name in
/// Settings instead of the brand. Renaming the app is therefore two edits, and doing only
/// the first fails here loudly rather than shipping a keyboard called something else.
@Test func theBundleCarriesTheBrand() {
  #expect(Branding.displayName == "BoreKey")
}

/// The space bar's corner mark is the only place the version is visible on a phone, so
/// it is the only place a bundle key going missing would show — and it would show as the
/// word "unknown" sitting on the keyboard rather than as anything failing. Both halves
/// are read off the bundle by design; this is what notices when the bundle stops
/// carrying them.
///
/// **The last assertion passed for the wrong reason until 2026-09-07 and is worth the
/// note.** The mark carried the commit hash as well, and this test never saw it: a test
/// bundle is built outside the stamping phase, so `BuildInfo.commit` is `nil` here and the
/// mark under test was two thirds of the mark on the phone. The hash is gone now, so the assertion covers the whole string — but the shape of the miss is
/// the one AGENTS.md names, an instrument reporting a pass over a region it never reached.
@MainActor
@Test func theSpaceBarMarkNamesTheKeyboardAndTheVersionItIs() {
  let mark = KeyboardView.spaceBarMark
  #expect(mark.hasPrefix("BoreKey "))
  #expect(!mark.contains("unknown"), "the mark reads \"\(mark)\", so a bundle key is missing")
  #expect(mark.dropFirst("BoreKey ".count).allSatisfy { $0.isNumber || $0 == "." })
}

/// **What the Siri Shortcut answers with**, in the only case a test can see it.
///
/// `BuildInfo.summary` is the one line offered to Siri: the app's name, its
/// version, and the commit in brackets. Both `GetVersionIntent` and the app's own Build
/// section read it, so what Siri says back is what the screen shows.
///
/// **This is the no-repository path and only the no-repository path.** A test bundle is
/// built outside the phase that stamps `GitCommit`, so `BuildInfo.commit` is `nil` here
/// however the build was made — the same blind spot the test above records. So what this
/// holds is the name, the version, and that a missing stamp is said in words rather than
/// shown as empty brackets. **Anything about the stamped form has to be read off a build**,
/// and SPEC.md A.75 says what was and was not read off one.
@Test func theVersionSummaryNamesTheAppAndSaysWhenThereIsNoCommit() {
  let summary = BuildInfo.summary
  #expect(summary.hasPrefix("BoreKey \(BuildInfo.version) ("))
  #expect(summary.hasSuffix(")"))
  #expect(!summary.contains("unknown"), "\(summary): a bundle key is missing")
  #expect(BuildInfo.commit == nil, "a test bundle carries no stamp; see the docstring")
  #expect(summary == "BoreKey \(BuildInfo.version) (no commit recorded)")
}
