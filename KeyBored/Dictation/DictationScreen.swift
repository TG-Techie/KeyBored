// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
//
// Every string here is read by the public; AGENTS.md, "Who the app's text is written for",
// and the Apple documents it cites. A footer says what a control does when it is on.
//
// References:
//   SPEC.md Appendix A.91 — the dictation trial.

import SwiftUI
import UniformTypeIdentifiers

/// The dictation trial's one screen: the switch, what is being heard right now, audio files,
/// and the models to download.
///
/// **The status it shows is `recorder.state` and nothing else**, the same value the live
/// screen and the Setup section read, so the reading of a dictation is the same wherever it
/// is read. Before 0.0.54 this screen mapped `status`, `micAuthorization` and Full Access on
/// its own and could draw rows that disagreed, so the result was
/// incoherent.
struct DictationScreen: View {
  @Environment(AppSettings.self) private var settings
  @Environment(DictationRecorder.self) private var recorder
  @Environment(FileTranscriber.self) private var files

  private var state: DictationRecorder.DictationState { recorder.state }

  var body: some View {
    @Bindable var settings = settings
    @Bindable var recorder = recorder
    @Bindable var files = files
    List {
      Section {
        Toggle("Dictate by Holding Return", isOn: $settings.dictationTrial)
      } footer: {
        Text(SettingsFooter.dictateToggle)
      }
      .onChange(of: settings.dictationTrial) { _, on in
        // Ask for the microphone here as well as in Setup, so turning the feature on from
        // this screen also opens straight into capture on the first hold rather than into a
        // permission prompt. Permission belongs in setup.
        if on { Task { await recorder.requestMicPermission() } }
      }

      if settings.offersDictation {
        Section {
          Toggle("Keep Microphone On Between Dictations", isOn: $settings.keepsMicrophoneOn)
        } footer: {
          Text(SettingsFooter.keepMicrophoneOn)
        }

        Section {
          LabeledContent("Status", value: state.headline)
          if !recorder.settled.isEmpty || !recorder.volatile.isEmpty {
            DictationTranscriptView(settled: recorder.settled, volatile: recorder.volatile)
          }
        } header: {
          Text("Transcription")
        } footer: {
          Text(state.guidance)
        }

        DictationBlockerSection()

        // The nested engine/microphone/transcription indicator and the two distinct stop controls.
        // It replaces the single "Stop" that used to sit here and only ever ended the transcription,
        // which was a defect: neither stop ended the microphone session (SPEC.md A.91).
        DictationEngineSection()
      }

      // A file needs a model and nothing of the hold, so this and the two sections after it are drawn
      // whether or not dictating by holding return is on. SPEC.md A.110.
      Section {
        Button("Transcribe Audio File") { files.isChoosingFile = true }
          .disabled(files.isTranscribing)
        if files.canReopen, let name = files.fileName {
          Button { files.reopen() } label: {
            LabeledContent("Show Last Transcript", value: name)
          }
        }
      } header: {
        Text("Audio Files")
      } footer: {
        Text(SettingsFooter.audioFiles)
      }

      if recorder.engines.count > 1 {
        Section {
          Picker("Engine", selection: $recorder.selectedEngineID) {
            ForEach(recorder.engines, id: \.id) { engine in
              Text(engine.displayName).tag(engine.id)
            }
          }
        }
      }

      Section {
        // The selected engine's own catalogue state drives this, not a global flag: an engine that
        // loaded shows its models even while another is still loading or has failed, so one stuck
        // engine no longer hides the rest (SPEC.md A.94a). A failure names the engine and why.
        switch recorder.selectedEngineCatalogue {
        case .loaded:
          ForEach(recorder.selectedEngine?.models ?? []) { model in
            ModelRow(model: model, selected: recorder.selectedModel == model) {
              recorder.selectedModelID = model.id
            }
          }
        case .failed(let reason):
          Text(recorder.modelsUnavailableLine(reason: reason)).foregroundStyle(.secondary)
        case .loading, .none:
          HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text("Loading…").foregroundStyle(.secondary)
          }
        }
      } header: {
        Text("Models")
      } footer: {
        Text(SettingsFooter.models)
      }

      if settings.offersDictation {
        Section {
          Button("Clear Dictation Data", role: .destructive) { recorder.clearHandoff() }
        } footer: {
          Text(SettingsFooter.clearDictationData)
        }
      }
    }
    .navigationTitle("Dictation")
    .fileImporter(isPresented: $files.isChoosingFile, allowedContentTypes: [.audio]) { result in
      files.picked(result)
    }
    .task {
      recorder.refreshMicAuthorization()
      await recorder.loadCatalogue()
    }
  }
}

private struct ModelRow: View {
  @Environment(DictationRecorder.self) private var recorder
  let model: DictationModel
  let selected: Bool
  let select: () -> Void

  var body: some View {
    HStack {
      Button(action: select) {
        VStack(alignment: .leading) {
          Text(model.displayName)
          Text(recorder.readinessLine(for: model)).font(.footnote).foregroundStyle(.secondary)
        }
      }
      .buttonStyle(.plain)
      Spacer()
      switch recorder.availability[model] {
      case .ready, .none:
        if selected { Image(systemName: "checkmark").foregroundStyle(.tint) }
      case .notDownloaded:
        Button("Download") { Task { await recorder.download(model) } }
          .buttonStyle(.borderless)
      case .downloading(let fraction):
        ProgressView(value: fraction).frame(width: 80)
      case .unsupported(let why):
        Text(why).font(.footnote).foregroundStyle(.secondary)
      }
    }
  }
}
