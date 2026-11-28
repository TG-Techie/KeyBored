// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// Every string here is read by the public; AGENTS.md, "Who the app's text is written for".
//
// References:
//   DEPENDENCIES.md (the code), Shared/Resources/README.md (the word lists), SPEC.md A.106.

import Foundation

/// One library, data set, or model the app is built with, and the terms it is used under.
///
/// Adding something to the app means adding it here: this is the list the Credits screen draws, and
/// the notice each licence asks to travel with the product is carried by it.
struct Credit: Identifiable, Hashable {
  let name: String
  let author: String
  /// What the app uses it for.
  let purpose: String
  let license: String
  let project: URL
  /// The terms themselves where the app distributes the work, and where its licence is a link, that
  /// link. The models are downloaded by the person rather than shipped, so theirs are links.
  let terms: Terms

  var id: String { name }

  enum Terms: Hashable {
    case text([LicenseText])
    case link(URL)
  }
}

/// A licence or notice file shipped in the app, verbatim from whoever wrote it.
enum LicenseText: String, CaseIterable {
  case whisperKit = "WhisperKit-LICENSE"
  case swiftTransformers = "swift-transformers-NOTICE"
  case apache = "Apache-2.0"
  case fastcluster = "fastcluster-LICENSE"
  case wordLists = "12dicts-NOTICE"
  case unicode = "Unicode-LICENSE"

  /// The file's paragraphs with the hard line breaks inside each removed, so the text wraps to the
  /// screen instead of to the 80 columns it was written at. A bullet keeps its own line.
  var paragraphs: [String] {
    Self.paragraphs(of: contents)
  }

  /// A missing file is a packaging mistake and not a state a person should meet, so it stops here
  /// rather than drawing an empty licence; `everyLicenseTextShips` is what keeps it from shipping.
  var contents: String {
    guard
      let url = Bundle.main.url(forResource: rawValue, withExtension: "txt"),
      let text = try? String(contentsOf: url, encoding: .utf8)
    else { preconditionFailure("The license text \(rawValue) is not in the app.") }
    return text
  }

  static func paragraphs(of text: String) -> [String] {
    var paragraphs: [String] = []
    var joining = false
    for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
      let trimmed = line.trimmingCharacters(in: .whitespaces)
      if trimmed.isEmpty {
        joining = false
      } else if joining, !trimmed.hasPrefix("*") {
        paragraphs[paragraphs.count - 1] += " " + trimmed
      } else {
        paragraphs.append(trimmed)
        joining = true
      }
    }
    return paragraphs
  }
}

/// The credits in the groups the screen draws them in.
struct CreditGroup: Identifiable {
  let title: String
  let credits: [Credit]
  var id: String { title }

  static let all: [CreditGroup] = [
    CreditGroup(
      title: "Software",
      credits: [
        Credit(
          name: "WhisperKit",
          author: "Argmax, Inc.",
          purpose: "Runs the Whisper speech models on this device.",
          license: "MIT License",
          project: url("https://github.com/argmaxinc/WhisperKit"),
          terms: .text([.whisperKit])),
        Credit(
          name: "swift-transformers",
          author: "Hugging Face SAS",
          purpose: "Downloads models and prepares their text, as part of WhisperKit.",
          license: "Apache License 2.0",
          project: url("https://github.com/huggingface/swift-transformers"),
          terms: .text([.swiftTransformers, .apache])),
        Credit(
          name: "FluidAudio",
          author: "Fluid Inference",
          purpose: "Runs the Parakeet speech model on this device.",
          license: "Apache License 2.0",
          project: url("https://github.com/FluidInference/FluidAudio"),
          terms: .text([.apache])),
        Credit(
          name: "fastcluster",
          author: "Daniel Müllner and Google Inc.",
          purpose: "Included in FluidAudio.",
          license: "BSD 2-Clause License",
          project: url("https://github.com/fastcluster/fastcluster"),
          terms: .text([.fastcluster])),
        Credit(
          name: "VBx",
          author: "BUT Speech@FIT",
          purpose: "Included in FluidAudio.",
          license: "Apache License 2.0",
          project: url("https://github.com/BUTSpeechFIT/VBx"),
          terms: .text([.apache])),
      ]),
    CreditGroup(
      title: "Words and Emoji",
      credits: [
        Credit(
          name: "12dicts",
          author: "Alan Beale, with AGID by Kevin Atkinson and WordNet by Princeton University",
          purpose: "The words the keyboard suggests, and how common each one is.",
          license: "AGID and WordNet licenses",
          project: url("http://wordlist.aspell.net/12dicts/"),
          terms: .text([.wordLists])),
        Credit(
          name: "Unicode Emoji and CLDR",
          author: "Unicode, Inc.",
          purpose: "Which emoji there are, their order, and the words that find them.",
          license: "Unicode License V3",
          project: url("https://cldr.unicode.org"),
          terms: .text([.unicode])),
      ]),
    CreditGroup(
      title: "Speech Models",
      credits: [
        Credit(
          name: "Whisper",
          author: "OpenAI, converted to Core ML by Argmax, Inc.",
          purpose: "Turns speech into text. Downloaded when you choose it.",
          license: "Apache License 2.0",
          project: url("https://huggingface.co/argmaxinc/whisperkit-coreml"),
          terms: .link(url("https://www.apache.org/licenses/LICENSE-2.0"))),
        Credit(
          name: "Parakeet TDT 0.6B v3",
          author: "NVIDIA, converted to Core ML by Fluid Inference",
          purpose: "Turns speech into text. Downloaded when you choose it.",
          license: "CC BY 4.0",
          project: url("https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3"),
          terms: .link(url("https://creativecommons.org/licenses/by/4.0/"))),
      ]),
  ]

  private static func url(_ string: String) -> URL { URL(string: string)! }
}
