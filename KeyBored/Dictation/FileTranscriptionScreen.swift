// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// Every string here is read by the public; AGENTS.md, "Who the app's text is written for".
//
// References:
//   SPEC.md Appendix A.110 — transcribing an audio file.

import SwiftUI

/// The sheet a file is transcribed in: the file, how far it has got while it works, then the text,
/// with Copy and Share in the bottom bar where they can be reached without scrolling past it.
/// Everything it draws is a value `FileTranscriber` hands it.
struct FileTranscriptionScreen: View {
  @Environment(FileTranscriber.self) private var files

  var body: some View {
    NavigationStack {
      List {
        if let name = files.fileName {
          Section {
            LabeledContent("File", value: name)
            if let length = files.lengthLine {
              LabeledContent("Length", value: length)
            }
            if let model = files.modelLine {
              LabeledContent("Model", value: model)
            }
          }
        }

        Section {
          if files.isTranscribing {
            if files.isFinishing {
              if let part = files.finishingFraction {
                ProgressRow(value: part, caption: "Finishing…", timeLeft: files.timeLeftLine)
              } else {
                HStack(spacing: 8) {
                  ProgressView().controlSize(.small)
                  Text("Finishing…").foregroundStyle(.secondary)
                }
              }
            } else if let fraction = files.fraction {
              ProgressRow(
                value: fraction, caption: files.percentLine ?? "", timeLeft: files.timeLeftLine)
            } else {
              HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Transcribing…").foregroundStyle(.secondary)
              }
            }
            if !files.partial.isEmpty {
              Text(files.partial).foregroundStyle(.secondary)
            }
          } else if let text = files.transcript {
            Text(text).textSelection(.enabled)
          } else if let line = files.emptyLine {
            Text(line).foregroundStyle(.secondary)
          }
        }
      }
      .navigationTitle(files.title)
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        if files.isTranscribing {
          ToolbarItem(placement: .cancellationAction) {
            Button("Cancel") { files.cancel() }
          }
        } else {
          ToolbarItem(placement: .confirmationAction) {
            Button("Done") { files.done() }
          }
        }
        if files.canRetry {
          ToolbarItem(placement: .bottomBar) {
            Button("Try Again", systemImage: "arrow.clockwise") { files.retry() }
              .labelStyle(.titleAndIcon)
          }
        }
        if let text = files.transcript {
          ToolbarItemGroup(placement: .bottomBar) {
            Button(files.copyButton.title, systemImage: files.copyButton.symbol) { files.copy() }
              .labelStyle(.titleAndIcon)
              .contentTransition(.symbolEffect(.replace))
            Spacer()
            ShareLink(item: text)
              .labelStyle(.titleAndIcon)
          }
        }
      }
      .sensoryFeedback(.success, trigger: files.copyButton.justCopied) { _, copied in copied }
    }
    // A swipe down is Done once there is a result, and is held back while it works, where the only
    // way out is Cancel.
    .interactiveDismissDisabled(files.isTranscribing)
  }
}

/// A stage's bar: how far it has got, a caption under it on the left, and the time left on the
/// right once there is an estimate.
private struct ProgressRow: View {
  let value: Double
  let caption: String
  let timeLeft: String?

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      ProgressView(value: value)
      HStack {
        Text(caption)
        Spacer()
        if let timeLeft {
          Text(timeLeft)
        }
      }
      .font(.footnote)
      .foregroundStyle(.secondary)
      .monospacedDigit()
    }
    .padding(.vertical, 4)
  }
}
