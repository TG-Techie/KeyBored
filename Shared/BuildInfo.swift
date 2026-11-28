// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.

import Foundation

/// Which build this is, read off the bundle rather than written down here.
///
/// The same arrangement as `Branding`, and for the same reason: the version lives once,
/// in `MARKETING_VERSION` in `project.yml`, and a copy in Swift would be a second place
/// to forget. The commit is the interesting one — it is stamped into the product's
/// `Info.plist` by a build phase, because nothing evaluated from `project.yml` can run
/// `git`, and a checked-in constant would be a number somebody has to remember.
///
/// The container app shows the version, commit and build, so the build in use can be read off the screen.
public enum BuildInfo {
  /// `MARKETING_VERSION`, the number shown in TestFlight. `0.0.17`.
  public static var version: String {
    string(for: "CFBundleShortVersionString") ?? "unknown"
  }

  /// `CURRENT_PROJECT_VERSION`, the build number within one version. It restarts at 1
  /// whenever the version moves, so it only identifies a build alongside the version.
  public static var build: String {
    string(for: "CFBundleVersion") ?? "unknown"
  }

  /// The abbreviated commit this was built from, with a trailing `+` when the tree had
  /// uncommitted changes at build time.
  ///
  /// `nil` rather than a placeholder when the stamp is missing, so a caller can say
  /// "not recorded" in its own words instead of showing the word `unknown` as though it
  /// were a hash. It is missing when the build was made outside a git checkout — which
  /// builds rather than fails, because needing a repository to compile would be worse
  /// than not knowing the commit.
  ///
  /// **It is also `nil` in the test bundle, and an assertion written here is blind to
  /// what a phone shows.** The stamping phase runs on the app and the extension, not on
  /// the tests, so anything a test reads through this property is the missing case and
  /// only the missing case. `theSpaceBarMarkNamesTheKeyboardAndTheVersionItIs` in
  /// `KeyBoredTests/BrandingTests.swift` asserted for weeks that the space bar's mark is
  /// the app's name, a space, and digits and dots — while the mark on every shipped build
  /// carried a commit hash as well, which that assertion would have failed on. It passed
  /// because it never saw the string a phone draws. So a test that reads `commit` is
  /// testing the no-repository path; anything about the stamped string has to be read off
  /// a build.
  public static var commit: String? {
    guard let value = string(for: "GitCommit"), value != "unknown", !value.isEmpty else {
      return nil
    }
    return value
  }

  /// The one line that says which build this is: the app's name, its version, and the
  /// commit in brackets.
  ///
  /// **It exists so that the build being looked at can be named without opening the app.** It is also
  /// offered as a Siri Shortcut, which returns
  /// the name, version, and \"(nnnnnn)\" commit string of the present
  /// version of the app.
  ///
  /// **Both the shortcut and the app's own Build section read this**, so the string a person gets
  /// back from Siri is the string on the screen and there is no second place for the format
  /// to drift.
  ///
  /// A build made outside a git checkout has no commit to name, and says so in words rather
  /// than showing empty brackets or the word `unknown` where a hash goes.
  public static var summary: String {
    let name = "\(Branding.displayName) \(version)"
    guard let commit else { return "\(name) (no commit recorded)" }
    return "\(name) (\(commit))"
  }

  /// True when the commit carries the dirty marker: this build contains changes that are
  /// in no commit, so the hash beside it does not describe it completely.
  public static var isFromADirtyTree: Bool { commit?.hasSuffix("+") == true }

  private static func string(for key: String) -> String? {
    Bundle(for: BundleToken.self).infoDictionary?[key] as? String
  }
}

/// Resolves to whichever bundle this code was compiled into. See `EnglishLexicon`.
private final class BundleToken {}
