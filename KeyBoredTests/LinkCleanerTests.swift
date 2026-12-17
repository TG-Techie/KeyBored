// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md Appendix A.68 — where a pasted string can be rewritten at all.

import CoreGraphics
import Testing

@testable import KeyBored

// MARK: - Links that must come back untouched
//
// These are first because they are the ones that matter. A cleaner that misses a tracking
// parameter costs a person nothing they can see; one that takes a real parameter off breaks
// a link they believed they had copied, and they find out when it does not open.

/// A link with no query at all is not rebuilt, so nothing about it can change.
@Test func aLinkWithNoQueryIsUntouched() {
  #expect(LinkCleaner.cleaned("https://example.com/page") == "https://example.com/page")
}

/// **A link whose whole query is meaningful comes back byte for byte.** The search terms, the
/// page number and the sort order are the address, not decoration on it.
@Test func aLinkWhoseQueryIsAllMeaningfulIsUntouched() {
  let url = "https://example.com/search?q=constellation&page=3&sort=recent"
  #expect(LinkCleaner.cleaned(url) == url)
}

/// **Unusual encoding survives, because a link with nothing to remove is never re-serialised.**
/// `URLComponents` is allowed to normalise percent-encoding when it rebuilds a URL, and this
/// is the test that says it never gets the chance.
@Test func aLinkWithNothingToRemoveIsNeverReserialised() {
  let url = "https://example.com/a%2Fb?q=%C3%A9t%C3%A9&empty=&flag"
  #expect(LinkCleaner.cleaned(url) == url)
}

/// A scheme this file does not understand is left alone, query and all.
@Test func aNonWebSchemeIsUntouched() {
  let mail = "mailto:someone@example.com?subject=utm_source"
  #expect(LinkCleaner.cleaned(mail) == mail)
  let custom = "myapp://open?utm_source=newsletter"
  #expect(LinkCleaner.cleaned(custom) == custom)
}

/// Ordinary prose is returned as it arrived, including text that merely mentions a parameter.
@Test func textWithNoLinkInItIsUntouched() {
  let text = "remind me to ask about utm_source and gclid tomorrow"
  #expect(LinkCleaner.cleaned(text) == text)
}

// MARK: - What comes off

/// A share link with the whole Urchin family on it, the case the cleaner exists for.
@Test func theUtmFamilyComesOff() {
  let dirty =
    "https://example.com/article"
    + "?utm_source=newsletter&utm_medium=email&utm_campaign=spring&utm_content=header"
  #expect(LinkCleaner.cleaned(dirty) == "https://example.com/article")
}

/// **A tracking parameter alone leaves no bare `?` behind.** `queryItems = []` renders as a
/// trailing question mark, which is a visible change to a link nobody asked us to reshape.
@Test func removingTheOnlyParameterRemovesTheQuestionMark() {
  #expect(
    LinkCleaner.cleaned("https://example.com/page?fbclid=IwAR0abc")
      == "https://example.com/page")
}

/// The meaningful parameters keep their order and their values; only the tracking ones go.
@Test func theMeaningfulParametersSurviveInOrder() {
  let dirty = "https://example.com/search?q=keyboard&utm_source=x&page=2&gclid=abc&sort=new"
  #expect(LinkCleaner.cleaned(dirty) == "https://example.com/search?q=keyboard&page=2&sort=new")
}

/// A fragment is part of where the link points and is carried across a rebuild.
@Test func theFragmentSurvivesTheRebuild() {
  #expect(
    LinkCleaner.cleaned("https://example.com/doc?utm_id=42#section-3")
      == "https://example.com/doc#section-3")
}

/// Matched without regard to case: `UTM_SOURCE` is the same parameter and is no more content
/// than the lowercase spelling of it.
@Test func theMatchIgnoresCase() {
  #expect(
    LinkCleaner.cleaned("https://example.com/a?UTM_Source=x&keep=1")
      == "https://example.com/a?keep=1")
}

// MARK: - The parameter that depends on the host

/// **`si` comes off YouTube and nowhere else**, which is the case that made the host-specific
/// list a second list rather than more entries in the first one. Two letters could mean
/// anything on a host we do not know.
@Test func siComesOffYouTubeAndStaysElsewhere() {
  #expect(
    LinkCleaner.cleaned("https://youtu.be/dQw4w9WgXcQ?si=abc123")
      == "https://youtu.be/dQw4w9WgXcQ")
  #expect(
    LinkCleaner.cleaned("https://www.youtube.com/watch?v=dQw4w9WgXcQ&si=abc123")
      == "https://www.youtube.com/watch?v=dQw4w9WgXcQ")

  let elsewhere = "https://maps.example.com/place?si=north-entrance"
  #expect(LinkCleaner.cleaned(elsewhere) == elsewhere)
}

/// The host is matched as a registrable domain rather than as a string, so the subdomains
/// YouTube actually serves are covered without any of them being listed.
@Test func theHostMatchCoversSubdomains() {
  #expect(
    LinkCleaner.cleaned("https://music.youtube.com/watch?v=abc&si=xyz")
      == "https://music.youtube.com/watch?v=abc")
}

/// And it is a domain match rather than a suffix match on the whole string: a host that
/// merely ends in the same letters is a different site.
@Test func aHostThatMerelyEndsInTheSameLettersIsNotYouTube() {
  let impostor = "https://notyoutube.com/watch?v=abc&si=xyz"
  #expect(LinkCleaner.cleaned(impostor) == impostor)
}

// MARK: - Links inside a person's own words

/// A link in a sentence is cleaned and the sentence is not.
@Test func aLinkInsideProseIsCleanedAndTheProseIsNot() {
  #expect(
    LinkCleaner.cleaned("have a look at https://example.com/a?utm_source=x when you can")
      == "have a look at https://example.com/a when you can")
}

/// **The full stop that ends the sentence is not part of the address**, and neither is the
/// bracket that closes the aside. Both are peeled off before the link is read and put back
/// after it is rewritten.
@Test func trailingPunctuationIsNotPartOfTheLink() {
  #expect(
    LinkCleaner.cleaned("see https://example.com/a?gclid=1.")
      == "see https://example.com/a.")
  #expect(
    LinkCleaner.cleaned("(https://example.com/a?igshid=2)")
      == "(https://example.com/a)")
}

/// Two links in one paste are both cleaned, and the line breaks between them are kept as
/// they were.
@Test func everyLinkInAPasteIsCleaned() {
  let dirty = "https://a.example/1?utm_source=x\nhttps://b.example/2?fbclid=y"
  #expect(LinkCleaner.cleaned(dirty) == "https://a.example/1\nhttps://b.example/2")
}

// MARK: - The setting, and what it is by default

/// **On when nobody has said otherwise**, and a stored choice either way is kept. Asked of the pure
/// function, because a container that some earlier run wrote to cannot be made to read absent.
@Test func pasteCleaningIsOnUntilItIsTurnedOff() {
  #expect(SharedSettings.cleansLinks(stored: nil))
  #expect(SharedSettings.cleansLinks(stored: true))
  #expect(!SharedSettings.cleansLinks(stored: false))
}

/// With it off, what was copied is what arrives, byte for byte.
@MainActor
@Test func aPasteIsUntouchedWhenTheSettingIsOff() {
  let document = PasteSink()
  let controller = KeyboardController(
    width: 402, lexicon: EnglishLexicon.make(), document: document)
  controller.cleansPastedLinks = { false }

  controller.insertPastedText("https://example.com/a?utm_source=x")
  #expect(document.text == "https://example.com/a?utm_source=x")
}

/// And with it on, the paste that reaches the field is the cleaned one. This is the wiring
/// test: it is the only one that says the cleaner is actually reached from a paste.
@MainActor
@Test func aPasteIsCleanedWhenTheSettingIsOn() {
  let document = PasteSink()
  let controller = KeyboardController(
    width: 402, lexicon: EnglishLexicon.make(), document: document)
  controller.cleansPastedLinks = { true }

  controller.insertPastedText("https://example.com/a?utm_source=x&q=1")
  #expect(document.text == "https://example.com/a?q=1")
}

/// A document that records what was put in it, which is the whole of what these two need.
@MainActor
private final class PasteSink: TextDocument {
  private var contents = DocumentContents()

  var text: String {
    get { contents.text }
    set { contents.replaceAll(with: newValue) }
  }

  var textBeforeInput: String? { contents.before }
  var traits: DocumentTraits = .unspecified

  func insertText(_ text: String) { contents.insert(text) }
  func deleteBackward() { contents.deleteBackward() }
  func moveCursor(byCharacterOffset offset: Int) {
    contents.moveCursor(byCharacterOffset: offset)
  }
}
