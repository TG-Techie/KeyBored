// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.

import Foundation
import Testing

@testable import KeyBored

/// Addresses here are placeholders: the real ones are a build setting and belong to no tracked file.
struct DiagnosticsMailTests {
  @Test func aBuildWithNoRecipientHasNoEmail() {
    let mail = DiagnosticsMail(to: "", cc: "")
    #expect(!mail.isAvailable)
    #expect(mail.url(subject: "s", report: "r") == nil)
    #expect(!DiagnosticsMail(to: "  ", cc: "a@example.com").isAvailable)
  }

  @Test func theLinkCarriesTheRecipientsTheSubjectAndTheReport() throws {
    let mail = DiagnosticsMail(to: "a+tag@example.com", cc: "b@example.com")
    let url = try #require(mail.url(subject: "BoreKey diagnostics", report: "line 1\nx=1&y=2+3"))
    #expect(url.scheme == "mailto")

    let parts = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
    #expect(parts.path == "a+tag@example.com")
    let fields = Dictionary(
      uniqueKeysWithValues: (parts.queryItems ?? []).map { ($0.name, $0.value ?? "") })
    #expect(fields["cc"] == "b@example.com")
    #expect(fields["subject"] == "BoreKey diagnostics")
    #expect(fields["body"] == "line 1\nx=1&y=2+3")
    // The report's own `&` and `+` must not leak out as field separators or spaces.
    #expect(url.absoluteString.contains("x%3D1%26y%3D2%2B3"))
  }

  @Test func noCopyLineWhenNobodyIsCopied() throws {
    let url = try #require(DiagnosticsMail(to: "a@example.com", cc: "").url(subject: "s", report: "r"))
    #expect(!url.absoluteString.contains("cc="))
  }
}
