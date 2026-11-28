// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   The four-tab information architecture this draws was researched 2026-09-14 against
//   SPEC A.91, Apple's HIG and the reference keyboards.
//   Apple, Human Interface Guidelines, Navigation and search: a tab bar lets people "navigate
//   between top-level sections" and "People should always know where they are". This is why the
//   gate, the settings, dictation and the try-it tools are four destinations rather than one
//   scrolling page.
//
// Every string a person sees here is written for the public; AGENTS.md, "Who the app's text is
// written for". The section blocks themselves live in ContentView.swift and are shared with the
// single-list root, so this file adds no visible copy of its own beyond the tab names.

import SwiftUI

/// The four-tab root: Setup, Keyboard, Dictation, Try It. It is one of the app's two roots, the
/// other being the single-list `ContentView`, and `RootView` chooses between them on
/// `settings.useTabbedLayout`.
///
/// **It is a layout and nothing more.** Every tab is an arrangement of the same section blocks
/// the single-list root composes — `SetupSections`, `KeyboardSettingsSections`, `TryItSections`,
/// `BuildInfoSection`, `LayoutSelectorSection` — over the same `AppSettings` and
/// `DictationRecorder` read from the environment. Neither root holds business logic; both are
/// thin over the identical models, which is the separation the project requires, since business logic and presentation
/// must not be intermingled. AGENTS.md, "Business
/// logic is separated from presentation".
///
/// **Each tab titles itself with the app's name and lets its section headers do the
/// sub-labelling**, exactly as the single-list root does, so the tabbed root reads as the same
/// content split across tabs rather than as a second app. The tab bar carries the top-level
/// names. Dictation is the one exception: it reuses `DictationScreen` whole, which sets its own
/// title.
///
/// **Setup is a first-class destination because it is a gate, not a setting** (HIG: a tab bar is
/// for top-level sections), and dictation gets its own tab so its state model is one tap away
/// rather than buried under Experimental, which is where the single-list root keeps it. The
/// live dictation screen stays a `fullScreenCover` raised by the keyboard's hold — it is a mode,
/// not a tab — and `KeyBoredApp` still owns it.
struct TabbedRootView: View {
  var body: some View {
    TabView {
      // Setup: the gate, plus the build readouts (a person trying the keyboard still needs them, but they are not
      // front-page furniture) and the switch back to the single-list layout.
      Tab("Setup", systemImage: "checklist") {
        NavigationStack {
          List {
            SetupSections()
            BuildInfoSection()
            LayoutSelectorSection()
          }
          .navigationTitle(Branding.displayName)
        }
      }

      // Keyboard: the everyday settings, in one place. HIG Settings: minimize and group.
      Tab("Keyboard", systemImage: "keyboard") {
        NavigationStack {
          List {
            KeyboardSettingsSections()
          }
          .navigationTitle(Branding.displayName)
        }
      }

      // Dictation: the whole trial screen, reused as-is, so its always-coherent state model is
      // one tap away rather than under Experimental. It carries its own navigation title.
      Tab("Dictation", systemImage: "mic") {
        NavigationStack {
          DictationScreen()
        }
      }

      // Try It: the try-it tools, off on their own so a person exercising the keyboard is not
      // scrolling past every setting to reach them.
      Tab("Try It", systemImage: "hand.tap") {
        NavigationStack {
          List {
            TryItSections()
          }
          .navigationTitle(Branding.displayName)
        }
      }
    }
  }
}
