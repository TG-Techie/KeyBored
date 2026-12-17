// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// Every string here is read by the public; AGENTS.md, "Who the app's text is written for".
//
// References:
//   SPEC.md Appendix A.91 — the dictation trial.
//   Apple, "Configuring open access for a custom keyboard": the extension cannot capture
//   audio, so the keyboard opens this app to listen; this is the screen the app shows
//   while it does, so a hold never opens to a settings list and silence.

import SwiftUI
import UIKit

/// The screen the app shows when the keyboard opens it for a dictation.
///
/// **It exists so that a hold is never silent, and it reads one value.** Everything it draws
/// — the status, the action that unblocks a blocked start, whether the live text is showing —
/// is a function of `recorder.state`, so it cannot report two things that disagree. Before
/// 0.0.54 this screen and the settings screen each mapped `status`, `micAuthorization` and
/// the model's availability on their own, and the two drew combinations that could not all be
/// true, so the screen was incoherent. Presented by
/// `KeyBoredApp` on `DictationRecorder.isPresentingLiveDictation`.
///
/// **Design choices** (there is no open iOS reference to match):
/// the blocking prerequisite is turned into the one action that clears it, right here, because
/// the person is already here and wants to talk; and the microphone, asked for in setup, is
/// shown rather than re-requested where it was already granted.
struct DictationLiveScreen: View {
  @Environment(DictationRecorder.self) private var recorder
  @State private var diagnosticsCopy = CopyConfirmation(idleTitle: "Copy Diagnostics")
  @Environment(\.openURL) private var openURL
  private let diagnosticsMail = DiagnosticsMail.current

  private var state: DictationRecorder.DictationState { recorder.state }

  var body: some View {
    NavigationStack {
      List {
        Section {
          LabeledContent("Status", value: state.headline)
          if !recorder.settled.isEmpty || !recorder.volatile.isEmpty {
            DictationTranscriptView(settled: recorder.settled, volatile: recorder.volatile)
          }
        } footer: {
          Text(state.guidance)
        }

        DictationBlockerSection()

        // The nested engine/microphone/transcription indicator and the two distinct stop controls,
        // so a person on the live screen can end the transcription while keeping the microphone, or
        // turn the microphone off, rather than one ambiguous Stop (SPEC.md A.91).
        DictationEngineSection()

        Section {
          LabeledContent("Microphone Access", value: recorder.micAuthorization.accessLabel)
          LabeledContent("Engine", value: recorder.selectedEngine?.displayName ?? "None")
          if let model = recorder.selectedModel {
            LabeledContent("Selected Model", value: model.displayName)
          }
        } header: {
          Text("Setup")
        }

        // Not a feature: a way to hand over what went wrong in one paste when dictation does not
        // start, so a report does not become a round of questions. The technical detail is on the
        // clipboard, not drawn here. AGENTS.md, "Who the app's text is written for".
        Section {
          Button(diagnosticsCopy.title, systemImage: diagnosticsCopy.symbol) {
            diagnosticsCopy.copy(recorder.diagnosticReport)
          }
          .contentTransition(.symbolEffect(.replace))
          .sensoryFeedback(.success, trigger: diagnosticsCopy.justCopied) { _, copied in copied }
          // Only on a build that was given a recipient (`DiagnosticsMail`); a build without one
          // draws nothing here rather than a button that cannot go anywhere.
          if diagnosticsMail.isAvailable {
            Button("Email Diagnostics", systemImage: "envelope") {
              if let link = diagnosticsMail.url(
                subject: "\(Branding.displayName) diagnostics", report: recorder.diagnosticReport)
              {
                openURL(link)
              }
            }
          }
        } footer: {
          Text(SettingsFooter.copyDiagnostics)
        }
      }
      .navigationTitle("Dictation")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("Done") {
            Task { await recorder.stop() }
            recorder.isPresentingLiveDictation = false
          }
        }
      }
    }
  }
}
