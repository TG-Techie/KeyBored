// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// Every string here is read by the public; AGENTS.md, "Who the app's text is written for".

import SwiftUI

/// The libraries, data, and models the app is built with, each opening to its own terms.
struct CreditsScreen: View {
  var body: some View {
    List(CreditGroup.all) { group in
      Section {
        ForEach(group.credits) { credit in
          NavigationLink {
            CreditScreen(credit: credit)
          } label: {
            VStack(alignment: .leading) {
              Text(credit.name)
              Text(credit.license).font(.footnote).foregroundStyle(.secondary)
            }
          }
        }
      } header: {
        Text(group.title)
      }
    }
    .navigationTitle("Credits")
  }
}

/// One credit: who made it, what it is here for, and its terms.
private struct CreditScreen: View {
  let credit: Credit

  var body: some View {
    List {
      Section {
        LabeledContent("By", value: credit.author)
        LabeledContent("License", value: credit.license)
        Link("Open Project Page", destination: credit.project)
      } footer: {
        Text(credit.purpose)
      }

      switch credit.terms {
      case .link(let url):
        Section {
          Link("Read the License", destination: url)
        }
      case .text(let texts):
        ForEach(texts, id: \.self) { text in
          Section {
            VStack(alignment: .leading, spacing: 8) {
              ForEach(Array(text.paragraphs.enumerated()), id: \.offset) { _, paragraph in
                Text(paragraph)
              }
            }
            .font(.footnote)
            .textSelection(.enabled)
          }
        }
      }
    }
    .navigationTitle(credit.name)
    .navigationBarTitleDisplayMode(.inline)
  }
}
