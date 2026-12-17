// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   RFC 6068 — the `mailto` URI scheme: `to` in the path, `cc`, `subject` and `body` as
//   percent-encoded query fields, and `+` literal in an address.

import Foundation

/// A pre-addressed email carrying the diagnostics report, for the button beside Copy Diagnostics.
///
/// **The addresses are not in this repository.** They are build settings, `DIAGNOSTICS_EMAIL_TO`
/// and `DIAGNOSTICS_EMAIL_CC`, which the app's `Info.plist` copies into `DiagnosticsEmailTo` and
/// `DiagnosticsEmailCc`, and the builder supplies them in the untracked `Local.xcconfig`
/// (`Signing.xcconfig` says how). A build made without them has no recipient, `isAvailable` is
/// false, and the screen draws no Email button, so a public clone builds and runs and simply has
/// nothing to email. Which address a report goes to is the builder's, not the project's.
///
/// A value type with no UIKit in it: the screen asks `url(for:)` and hands the answer to
/// `openURL`, so what the message says is testable without a mail account.
struct DiagnosticsMail {
  /// Who the message is addressed to, and who is copied. Empty means not configured.
  let to: String
  let cc: String

  /// The build's addresses, read off the bundle.
  static var current: DiagnosticsMail {
    let info = Bundle.main.infoDictionary
    return DiagnosticsMail(
      to: (info?["DiagnosticsEmailTo"] as? String) ?? "",
      cc: (info?["DiagnosticsEmailCc"] as? String) ?? ""
    )
  }

  /// Whether this build has anyone to send a report to. An unset build setting reaches the plist
  /// as an empty string, so empty is "not configured" and never a message to nobody.
  var isAvailable: Bool { !to.trimmingCharacters(in: .whitespaces).isEmpty }

  /// The `mailto` link for `report`, or `nil` when there is no recipient.
  ///
  /// Every query value is percent-encoded down to the unreserved characters, `+` and `&`
  /// included: a report has both, and an unencoded `+` is read as a space by some mail clients.
  /// The address in the path keeps its literal `+`, which is how RFC 6068 says to carry it.
  func url(subject: String, report: String) -> URL? {
    guard isAvailable else { return nil }
    var fields = [("subject", subject), ("body", report)]
    if !cc.trimmingCharacters(in: .whitespaces).isEmpty { fields.insert(("cc", cc), at: 0) }
    let query = fields.map { "\($0.0)=\(Self.encoded($0.1))" }.joined(separator: "&")
    return URL(string: "mailto:\(to)?\(query)")
  }

  private static let unreserved = CharacterSet(
    charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

  private static func encoded(_ text: String) -> String {
    text.addingPercentEncoding(withAllowedCharacters: unreserved) ?? ""
  }
}
