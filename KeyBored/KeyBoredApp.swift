// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.

import SwiftUI

/// The container app. On iOS a custom keyboard ships inside a host app, so this
/// target exists mostly to carry the extension and, later, to hold settings and
/// the enable-the-keyboard walkthrough.
@main
struct KeyBoredApp: App {
  /// The app's half of the dictation trial, owned for the life of the app because a
  /// dictation outlives any one screen: it is started by a URL from the keyboard and
  /// keeps capturing after the person has swiped back to the host. SPEC.md A.91.
  @State private var dictation: DictationRecorder

  /// The Live Activity that shows the microphone while the app holds it. It follows the recorder's
  /// one status and is the only code that talks to ActivityKit; held here only so it lives as long
  /// as the recorder does. SPEC.md A.101.
  @State private var liveActivity: DictationLiveActivity

  /// Transcribes an audio file picked on the Dictation screen or shared to BoreKey from another app,
  /// on the recorder's selected model. Held here because a share opens the app on a file URL, which
  /// arrives before any screen. SPEC.md A.110.
  @State private var files: FileTranscriber

  /// Every setting and word list the screens show, owned here rather than in `ContentView`
  /// because the app has two roots now — the single list and the tabbed layout — and both read
  /// the same object through the environment. It carries the layout selector itself, so which
  /// root `RootView` shows is a model value, not a view's own state. `AppSettings` says why a
  /// view holding its own copy of a setting was a defect.
  @State private var settings = AppSettings()
  @Environment(\.scenePhase) private var scenePhase

  init() {
    let dictation = DictationRecorder()
    _dictation = State(initialValue: dictation)
    _liveActivity = State(initialValue: DictationLiveActivity(recorder: dictation))
    _files = State(initialValue: FileTranscriber(recorder: dictation))
    // Work shown by a process that has since ended went with it.
    ContinuedWorkActivity.endLeftovers()
  }

  var body: some Scene {
    WindowGroup {
      RootView()
        .environment(settings)
        .environment(dictation)
        .environment(files)
        // Preload the selected model into memory from launch, so the first dictation is only
        // capture and never pays a model load on the hold. It loads from the moment the application boots, not from when it is requested. A
        // `.task` runs on first appearance regardless of scene phase, which is the fix: the
        // scene-active `onChange` below does not fire for the initial `.active` on a cold launch,
        // so `becameActive`'s warm never ran at boot. Idempotent with that warm; guarded on the
        // loaded model, so the two never load twice. SPEC.md A.91, the nested states.
        .task { await dictation.warmSelectedEngine() }
        // A hold on the keyboard opens the app on a dictation URL; `handle` raises the live
        // screen over whatever the app was showing, rather than running the start path unseen
        // behind the settings list. Capture itself does not start here: a URL-scheme open fires
        // this while the process is still inactive, where the audio session cannot be made
        // active, so `handle` only starts immediately when the app is already active and the
        // scene-active change below starts it otherwise. SPEC.md A.91.
        //
        // A file URL is a recording shared to BoreKey from another app's share sheet, and goes to the
        // file transcriber instead. SPEC.md A.110.
        .onOpenURL { url in
          if !files.open(url) { dictation.handle(url, appIsActive: scenePhase == .active) }
        }
        .onChange(of: scenePhase) { _, phase in
          switch phase {
          case .active:
            // Re-read everything that can change while the app is away, for whichever root is
            // shown: the settings and word lists, the two Setup-gate facts (both fold into
            // `reload()`), and the microphone permission, which is the whole point of sending a
            // person to Settings from Setup. Before 0.0.69 `ContentView` did this in its own
            // handler; it moved here when the settings object moved above the two roots.
            settings.reload()
            dictation.refreshMicAuthorization()
            dictation.becameActive()
          case .background:
            // What to do with the microphone and model when the app is put away: stay armed if the
            // keep-listening setting is on and the mic is open (that is how the next start avoids
            // reopening the app), otherwise release them so a suspended app is not holding a large
            // model as a jetsam target. A live dictation is background-running with audio and is
            // left alone. `disarmOnBackground` reads the armed state and decides. SPEC.md A.91.
            Task { await dictation.disarmOnBackground() }
          default:
            break
          }
        }
        .sheet(
          isPresented: Binding(get: { files.isPresented }, set: { files.isPresented = $0 }),
          onDismiss: { files.done() },
        ) {
          FileTranscriptionScreen()
            .environment(files)
        }
        .fullScreenCover(
          isPresented: Binding(
            get: { dictation.isPresentingLiveDictation },
            set: { dictation.isPresentingLiveDictation = $0 },
          )
        ) {
          DictationLiveScreen()
            .environment(dictation)
            .environment(settings)
        }
    }
  }
}
