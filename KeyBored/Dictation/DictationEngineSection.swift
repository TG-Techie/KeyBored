// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// Every string here is read by the public; AGENTS.md, "Who the app's text is written for".
//
// References:
//   SPEC.md A.91 (the nested states: model ⊃ microphone ⊃ dictation), A.100 (one dictation state).

import SwiftUI
import UIKit

/// The nested-state indicator and the dictation controls, on the Dictation tab and the live screen.
///
/// Three label and value rows, outermost first: the model holds the microphone, which holds the
/// dictation. The sessions nest, and the order carries that nesting, so each row's trailing dot
/// fills while its state is on. Indenting the rows carried it until 0.0.95 and broke the list's
/// one leading edge.
/// The microphone and dictation rows, and the controls, are `DictationStatus`, the value both
/// keyboards and the Live Activity draw, so the app says what they say (SPEC.md A.100). Only a live
/// dictation is the recording red; a held mic is calm, as on the keyboard's mic mark (A.93).
struct DictationEngineSection: View {
  @Environment(DictationRecorder.self) private var recorder
  @Environment(AppSettings.self) private var settings

  var body: some View {
    let status = recorder.dictationStatus
    Section {
      StateRow(
        "Model", value: recorder.modelValue, on: recorder.isModelResident, color: .green,
        isWorking: recorder.isLoadingModel)
      StateRow(
        "Microphone", value: status.microphoneValue, on: status.microphone != .off,
        color: .secondary, isWorking: recorder.isTurningOnMicrophone)
      if let dictation = status.dictationValue {
        StateRow(
          "Dictation", value: dictation, on: true, color: status.isRecording ? .red : .secondary)
      }
      if let failure = recorder.modelLoadFailureLine {
        Text(failure).font(.footnote).foregroundStyle(.red)
      }
      // Pause and the microphone's own control are in every state, dimmed when there is nothing for
      // them to do, so neither has to be looked for.
      if recorder.canTryAgain {
        Button("Try Again") { Task { await recorder.tryAgain() } }
      }
      if recorder.canLoadModel {
        Button("Load Model") { Task { await recorder.warmSelectedEngine() } }
      }
      if status.canStopDictation {
        Button(DictationStatus.Action.stop.title) { Task { await recorder.stop() } }
      }
      Button(status.canResume ? DictationStatus.resumeTitle : DictationStatus.pauseTitle) {
        recorder.setPaused(status.canPause)
      }
      .disabled(status.pauseControl == nil)
      if status.canTurnOffMicrophone {
        Button(DictationStatus.turnOffMicrophoneTitle, role: .destructive) {
          Task { await recorder.turnOffMicrophone() }
        }
      } else {
        Button(DictationStatus.turnOnMicrophoneTitle) {
          Task { await recorder.turnOnMicrophone() }
        }
        .disabled(!recorder.canTurnOnMicrophone(keeping: settings.keepsMicrophoneOn))
      }
    } header: {
      Text("Microphone and Model")
    } footer: {
      Text(recorder.engineFooter(keeping: settings.keepsMicrophoneOn))
    }
  }
}

/// One state as a label, its value, and the dot that fills while it is on.
private struct StateRow: View {
  let title: String
  let value: String
  let on: Bool
  let color: Color
  let isWorking: Bool

  init(_ title: String, value: String, on: Bool, color: Color, isWorking: Bool = false) {
    self.title = title
    self.value = value
    self.on = on
    self.color = color
    self.isWorking = isWorking
  }

  var body: some View {
    LabeledContent(title) {
      HStack(spacing: 8) {
        if isWorking { ProgressView().controlSize(.small) }
        Text(value)
        // The value beside it says the same thing in words, so VoiceOver is not read the dot.
        Image(systemName: on ? "circle.fill" : "circle")
          .font(.caption2)
          .foregroundStyle(on ? color : Color.secondary)
          .accessibilityHidden(true)
      }
    }
  }
}

/// The one action that clears whatever stops a dictation starting, when there is one. The choice of
/// action and its wording is the model's (`recorder.blockerAction`); this only picks the widget.
struct DictationBlockerSection: View {
  @Environment(DictationRecorder.self) private var recorder

  var body: some View {
    if let action = recorder.blockerAction {
      Section { control(for: action) }
    }
  }

  @ViewBuilder
  private func control(for action: DictationRecorder.BlockerAction) -> some View {
    switch action {
    case .openSettings:
      Link(action.title, destination: URL(string: UIApplication.openSettingsURLString)!)
    case .allowMicrophone:
      Button(action.title) {
        Task {
          await recorder.requestMicPermission()
          await recorder.retry()
        }
      }
    case .download(let model):
      Button(action.title) {
        Task { await recorder.downloadAndStart(model) }
      }
    case .downloading(_, let fraction):
      ProgressView(value: fraction) { Text(action.title) }
    }
  }
}
