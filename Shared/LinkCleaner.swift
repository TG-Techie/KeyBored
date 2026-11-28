// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md Appendix A.68 — where a pasted string can be rewritten, and why cleaning is
//   available in every paste state.

import Foundation

/// Takes the tracking parameters off links in a pasted string.
///
/// **The whole of it is a string in and a string out**, with no pasteboard, no document and
/// no UIKit, because that is what makes it testable against a table of real URLs rather than
/// against a keyboard. `KeyboardController.insertPastedText(_:)` is the only caller and
/// A.68 says why that point exists at all: a `UIPasteControl` hands its payload to
/// `paste(itemProviders:)` on a target that is ours, so a paste is already a `String` in this
/// process before anything reaches the field.
///
/// **The governing rule is that a link nobody needed to change comes back untouched, byte for
/// byte.** Nothing here rebuilds a URL that had no tracking parameter in it, so a person who
/// pastes a link with unusual encoding, a bare `?`, an empty fragment or a case this file has
/// never seen gets exactly what they copied. A cleaner that quietly normalises everything it
/// touches would be doing something nobody asked for on every paste, and it would be
/// invisible in exactly the cases where it was wrong.
///
/// **What it will not do**, and each of these is a decision rather than an omission:
///
/// - It rewrites nothing but the query. Scheme, host, port, path and fragment are carried
///   across as they arrived, and a URL that is not `http` or `https` is not touched at all.
/// - It does not shorten, expand, follow or resolve anything. No request is made; there is
///   nothing here that could reach the network even if the keyboard were allowed to.
/// - It does not guess at parameters. The list below is short on purpose, and a doubtful
///   parameter is left out rather than added quietly. **A cleaner that strips something
///   meaningful is worse than one that strips too little**, because the person cannot see what
///   went missing and believes they pasted what they copied. That is the reason for the shape
///   of this file.
public enum LinkCleaner {

  /// Parameters taken off any `http` or `https` link.
  ///
  /// **Everything here is a parameter whose only job is to say where a click came from.**
  /// The `utm_` family is Urchin's, carried by every analytics suite since; `fbclid`,
  /// `gclid`, `dclid` and `msclkid` are the click identifiers Facebook, Google and Microsoft
  /// append to outbound links; `igshid` is Instagram's share identifier; `mc_eid` and
  /// `mc_cid` are Mailchimp's per-recipient and per-campaign identifiers.
  ///
  /// **`ref` is deliberately not here.** It is a referrer on some sites and a route to real
  /// content on others, and this file's rule is that a doubtful parameter stays.
  ///
  /// Matched without regard to case, because a link carrying `UTM_SOURCE` means the same
  /// thing as one carrying `utm_source` and neither is content.
  public static let trackingParameters: Set<String> = [
    "utm_source",
    "utm_medium",
    "utm_campaign",
    "utm_term",
    "utm_content",
    "utm_id",
    "utm_name",
    "utm_reader",
    "fbclid",
    "gclid",
    "dclid",
    "msclkid",
    "igshid",
    "mc_eid",
    "mc_cid",
  ]

  /// Parameters taken off only on the hosts that use them for tracking.
  ///
  /// **`si` is the case that made this a second list rather than more entries in the first.**
  /// YouTube's share sheet appends `si` to identify the share; `si` on any other host is a
  /// two-letter parameter that could mean anything, and stripping it there would be exactly
  /// the failure this file is shaped to avoid. So the host has to match, and it matches the
  /// registrable domain rather than the exact string, so `www.youtube.com`, `m.youtube.com`
  /// and `music.youtube.com` are all covered without listing them.
  public static let hostSpecificTrackingParameters: [String: Set<String>] = [
    "youtube.com": ["si"],
    "youtu.be": ["si"],
  ]

  /// The schemes a link has to be in for anything here to touch it.
  ///
  /// Not a general "is this a URL" test: `mailto:`, `tel:`, `data:` and every custom scheme
  /// an app registers are left alone, because a query in one of those is not a web link's
  /// query and nothing here knows what it means.
  private static let cleanableSchemes: Set<String> = ["http", "https"]

  /// Punctuation that wraps a link rather than belonging to it, peeled off a word before it
  /// is read as a URL and put back afterwards.
  ///
  /// A link in a real message arrives inside prose — "have a look at (https://x.example/a?b),
  /// it's the one" — and the brackets, the comma and the full stop are the sentence rather
  /// than the address. Both sets are made of characters that **cannot appear at that end of a
  /// URL**, which is what makes peeling them safe: a URL never begins with a bracket or a
  /// quotation mark, and none of the sentence-enders can be the last character of one.
  private static let leadingPunctuation = Set("([{<\"'\u{201C}\u{2018}")
  private static let trailingPunctuation = Set(".,;:!?\u{201D}\u{2019}\")]}>'")

  /// The same string with tracking parameters removed from the links in it.
  ///
  /// **A word at a time, split on whitespace**, which is a rule that can be stated in one
  /// sentence and read off a paste. It is not a URL detector: it does not find bare
  /// `example.com` without a scheme, and it does not try to work out where a link ends inside
  /// an unspaced run of text. Both of those need heuristics, and a heuristic that is wrong
  /// here rewrites somebody's message.
  public static func cleaned(_ text: String) -> String {
    guard text.contains("http") else { return text }

    var result = ""
    result.reserveCapacity(text.count)
    var word = ""

    for character in text {
      if character.isWhitespace {
        result += cleanedWord(word)
        word = ""
        result.append(character)
      } else {
        word.append(character)
      }
    }
    result += cleanedWord(word)
    return result
  }

  /// One whitespace-free run, with the punctuation around it set aside and restored.
  private static func cleanedWord(_ word: String) -> String {
    guard !word.isEmpty else { return word }

    var link = Substring(word)
    var head = ""
    while let first = link.first, leadingPunctuation.contains(first) {
      head.append(first)
      link = link.dropFirst()
    }
    var tail = ""
    while let last = link.last, trailingPunctuation.contains(last) {
      tail = String(last) + tail
      link = link.dropLast()
    }

    guard let cleanedLink = cleanedLink(String(link)) else { return word }
    return head + cleanedLink + tail
  }

  /// One candidate link, or `nil` when nothing about it changes.
  ///
  /// **`nil` rather than the input, so the caller returns the original characters.** The
  /// difference matters: `URLComponents` re-serialising a URL is allowed to change its
  /// percent-encoding, and a link with nothing to remove must come back exactly as it was
  /// typed. Only a link this actually took a parameter off is ever rebuilt.
  private static func cleanedLink(_ link: String) -> String? {
    guard var components = URLComponents(string: link),
      let scheme = components.scheme?.lowercased(),
      cleanableSchemes.contains(scheme),
      let items = components.queryItems,
      !items.isEmpty
    else { return nil }

    let host = components.host?.lowercased() ?? ""
    let hostSpecific = hostSpecificTrackingParameters
      .first { host == $0.key || host.hasSuffix("." + $0.key) }?
      .value ?? []

    let kept = items.filter {
      let name = $0.name.lowercased()
      return !trackingParameters.contains(name) && !hostSpecific.contains(name)
    }
    guard kept.count != items.count else { return nil }

    // An empty list has to become `nil`, because `queryItems = []` leaves a bare `?` on the
    // end of the address. A link whose only parameter was tracking should read as though it
    // never had a query at all.
    components.queryItems = kept.isEmpty ? nil : kept
    return components.string
  }
}
