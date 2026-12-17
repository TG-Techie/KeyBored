// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md section 10 for what the container app is for, and Appendix A.35 for the
//   report that made this screen what it is.
//
//   Apple's own documents, which decide the wording here. AGENTS.md, "The documents that
//   decide a string", carries the passages and what each one settles; these are the URLs.
//
//   https://developer.apple.com/design/human-interface-guidelines/writing
//   https://developer.apple.com/design/human-interface-guidelines/settings
//   https://developer.apple.com/design/human-interface-guidelines/toggles
//   https://support.apple.com/guide/applestyleguide/welcome/web
//   https://support.apple.com/en-us/102420  — how Apple writes a route through Settings
//
// Who every string in this file is written for:
//
//   The audience is the public, not us. Specifically a technical reader — somebody who
//   will happily read a unit and a threshold — who needs enough context to know what a
//   control does, or information that is genuinely necessary and not already on the
//   screen. Not our vocabulary, not our process, and not our uncertainty. A footer
//   explains the controls above it; it is not the place to confess what we did and did
//   not measure, and it is not a second label.
//
//   This screen is also used by people trying a build, and they are owed the same plain
//   sentence as anyone else. SPEC.md section 10.
//
// How the front page's list is divided:
//
//   A header names the subject of everything under it and may span several groups. A
//   footer belongs to exactly one group and explains only those rows. Nothing else goes in
//   a footer — steps somebody has to follow are rows, because a step is acted on rather
//   than read past. Rows share a group when a person changing one is in the same frame of
//   mind as a person changing the other.
//
//   In SwiftUI that is consecutive `Section`s where only the first carries a header, which
//   is how iOS's own Settings draws a heading over more than one block.
//
//   **The rule that one section gets one footer was wrong.** It is what SwiftUI's `Section`
//   enforces, so it reads as the shape of the API rather than as a choice, and the choice it
//   silently makes is to merge unrelated explanations into one paragraph. All three sections
//   had done it: adding the keyboard with Full Access, haptics with the Paste button, the
//   cursor drag with the field kinds. Footers belong to one group each, and a header may span
//   several groups: the merge is a heading spanning groups, not a paragraph spanning subjects.
//
//   Before the rearrangement, two sections of six had headers, every settings row was its own
//   section, and the footer slot did three different jobs. **The order is not a record of
//   requests row by row:** the two placements that were asked for specifically are noted where
//   they apply, and the rest is judgment.

import SwiftUI
import UIKit

/// The container app: a settings space, and a place to try the keyboard before installing
/// it.
///
/// The app version, commit and build are shown here rather than buried, because a person
/// reporting a problem needs to say which build they were holding, and TestFlight's own
/// version number does not identify the source.
/// The top of the app, and the one place the two roots are chosen between.
///
/// **There are two roots and the choice between them is a model value, not a view's.** The
/// four-tab `TabbedRootView` is the default and the single scrolling list (`ContentView`) is the
/// other, both supported. Which one shows is `settings.useTabbedLayout`, held on `AppSettings` so
/// it is read and written the same way every other setting is and a toggle in either root
/// switches the other. Both roots are thin
/// arrangements of the same section blocks over the same models, which is what makes two layouts
/// affordable: the logic is on the model, and the roots only lay it out. AGENTS.md, "Business
/// logic is separated from presentation".
struct RootView: View {
  @Environment(AppSettings.self) private var settings

  var body: some View {
    if settings.useTabbedLayout {
      TabbedRootView()
    } else {
      ContentView()
    }
  }
}

/// The single-list root: every section on one scrolling page, which is how the app shipped
/// through 0.0.68. It composes the same section blocks the tabbed root does, so neither root
/// carries logic the other lacks; the order is Setup, the keyboard settings, the things to
/// try, then the experimental trials and the build readouts.
struct ContentView: View {
  var body: some View {
    NavigationStack {
      List {
        SetupSections()
        KeyboardSettingsSections()
        TryItSections()
        // Experimental trials, at the bottom and off by default: dictation, and the tabbed
        // layout revision itself. Both are experimental and optional, so they stay out of the
        // way until turned on.
        DictationEntrySection()
        LayoutSelectorSection()
        BuildInfoSection()
      }
      .navigationTitle(Branding.displayName)
    }
  }
}

/// The Setup gate — adding the keyboard, Full Access, the microphone, the Settings route — as
/// one block both roots draw. **Setup is one heading over its groups**: `InstallationGroup`
/// carries the "Setup" header and the groups below it carry none, which is how a heading spans
/// more than one group. The gate facts come off the shared `AppSettings`, so the single-list
/// root and the tabbed root's Setup tab read the identical values from the identical model.
struct SetupSections: View {
  @Environment(AppSettings.self) private var settings
  /// The dictation trial's recorder, read here so the microphone — a dictation prerequisite —
  /// can be turned on as part of Setup rather than only from the Dictation screen.
  @Environment(DictationRecorder.self) private var dictation

  var body: some View {
    // Adding the keyboard, turning Full Access on and going to Settings belong together by
    // what a person does with them: all three are done once when the app is installed and then
    // never touched, so they share one heading. They stay separate groups because they are
    // separate explanations, and a group carries one footer.
    InstallationGroup(setup: settings.keyboards)
    FullAccessGroup(setup: settings.keyboards)
    // The microphone is a fourth Setup step, shown once a keyboard can dictate (the hold is on,
    // or the voice keyboard is added), because dictation is its only use and a keyboard asking
    // for the microphone with no reason on screen would be the thing to worry about. It is
    // offered in Setup as well as on the Dictation screen, so it can be turned on with the rest
    // of Setup. It
    // reports the state and turns the permission on; it does not re-ask once granted.
    if settings.offersDictation {
      MicrophoneGroup(recorder: dictation)
    }
    SettingsRouteGroup()
  }
}

/// The everyday keyboard settings — auto-correction, the paste offer, the word sources, the
/// kept words — as one block. Whether paste support is enabled is a control. Moving the cursor
/// is a feature to try, not a control. This is the control half, and `TryItSections` is the
/// try-it half.
///
/// **There is no key-press haptics control here, and there is nothing to add.** iOS's own
/// Haptic Feedback switch in Settings ▸ General ▸ Keyboard is the only source (0.0.74); a
/// switch here would be the redundant duplicate of a systemwide setting the Human Interface
/// Guidelines, Settings, tell an app not to add. `KeyPressHaptics` carries the account.
struct KeyboardSettingsSections: View {
  @Environment(AppSettings.self) private var settings

  var body: some View {
    @Bindable var settings = settings
    Section {
      // "Auto-Correction", hyphenated and title case, because that is what iOS calls
      // the same control in its own Keyboard settings and this project follows Apple's
      // vocabulary rather than its own ear (AGENTS.md, "The documents that decide a
      // string"; the runtime strings give "Auto-Capitalization" in the same style). A
      // picker and not a switch because it has four states, off among them, and a strength
      // beside a switch could be set while the switch is off. `Autocorrection` carries the levels.
      Picker("Auto-Correction", selection: $settings.autocorrection) {
        ForEach(Autocorrection.allCases, id: \.self) { level in
          Text(level.title).tag(level)
        }
      }
      .pickerStyle(.menu)
    } header: {
      Text("Typing")
    } footer: {
      // On first; the off part a reader cannot infer is that suggestions stay on the bar.
      Text(SettingsFooter.autocorrection)
    }

    Section {
      // iOS's own name for the same control in its Keyboard settings.
      Toggle("Slide to Type", isOn: $settings.swipeTyping)
    } footer: {
      Text(SettingsFooter.swipeTyping)
    }

    Section {
      Toggle("Frequently Used Emoji", isOn: $settings.emojiHistory)
      Button("Clear Emoji History", role: .destructive) { settings.clearEmojiHistory() }
        .disabled(settings.hasClearedEmojiHistory)
    } footer: {
      Text(SettingsFooter.emojiHistory)
    }

    Section {
      // One control with three states rather than two switches. `PasteOffer` says why the
      // fourth state two switches would have made is one nobody should be able to select.
      Picker("Paste Button", selection: $settings.pasteOffer) {
        Text("Off").tag(PasteOffer.off)
        Text("On").tag(PasteOffer.conventional)
        // "On (with preview)" and not "On, with a preview". The parenthesis is what says this
        // qualifies the "On" above it rather than being a third unrelated choice. An option label
        // is a name and not a sentence, so it takes no comma and no article.
        Text("On (with preview)").tag(PasteOffer.preview)
      }
      .pickerStyle(.menu)
    } footer: {
      Text(SettingsFooter.pasteButton)
    }

    Section {
      Toggle("Clean Pasted Links", isOn: $settings.cleansLinksOnPaste)
    } footer: {
      Text(SettingsFooter.cleanLinks)
    }

    // Where the keyboard's words come from, under the controls because each row is a
    // switch with a screen behind it rather than a thing to try. Each source has its own detail
    // screen and feature toggle (on by default where permissions permit), and those screens carry
    // the controls for clearing, refreshing and exporting that data.
    Section {
      ForEach(WordSource.allCases, id: \.self) { source in
        NavigationLink {
          WordSourceScreen(source: source)
        } label: {
          LabeledContent(source.displayName, value: settings.summary(of: source))
        }
      }
    } header: {
      Text("Words")
    } footer: {
      // What a source adds, and to what: a reader has to be told there is a built-in list
      // before "words from iOS" means anything.
      Text(SettingsFooter.words)
    }

    // Its own section rather than a third row under Words. The sources there are derived
    // lists iOS refills at each presentation; this is the one list built from what you
    // pressed, off by default, and the only thing the keyboard writes down. Turned on it
    // feeds the prediction like those sources do, but it is a different kind of thing —
    // your corrections, not a refilled phone list — and `VerbatimSkips` has the
    // distinction.
    //
    // Headed for what the list is about rather than for where it comes from: "Typing" is
    // already the header on the controls above, and two sections cannot share one.
    Section {
      NavigationLink {
        KeptWordsScreen()
      } label: {
        LabeledContent("Words You Kept", value: settings.keptWordsSummary)
      }
    } header: {
      Text("Corrections")
    } footer: {
      Text(SettingsFooter.corrections)
    }
  }
}

/// The try-it features, the cursor drag and the field kinds, as one block. Moving the cursor is
/// a feature to try, not a control, and these come after the settings above.
///
/// The cursor screen keeps its own sliders rather than lending them to the groups above. 0.0.22
/// put the field and the sliders on the front page, so the field could be tried without swapping
/// to and from a detail. The cursor drag and its text box then moved into their own detail
/// screen. The field goes with the sliders, so that screen is one place you can drag in and
/// adjust from without leaving.
struct TryItSections: View {
  var body: some View {
    Section {
      NavigationLink("Moving the Cursor") { CursorScreen() }
    } header: {
      Text("Try It")
    } footer: {
      Text(SettingsFooter.tryItCursor)
    }

    Section {
      NavigationLink("Field Kinds") { FieldsScreen() }
    } footer: {
      Text(SettingsFooter.tryItFieldKinds)
    }
  }
}

/// The row that opens the dictation trial, on the single-list root only. The tabbed root gives
/// dictation a whole tab instead, so this entry does not appear there. Experimental, off by
/// default: the screen carries the switch and everything a person needs to run it. It sits at
/// the bottom under Experimental. SPEC.md A.91.
private struct DictationEntrySection: View {
  var body: some View {
    Section {
      NavigationLink("Dictation") { DictationScreen() }
    } header: {
      Text("Experimental")
    } footer: {
      Text(SettingsFooter.dictationEntry)
    }
  }
}

/// The switch between the two roots, reachable from both so it can be turned on and off from
/// either. It is a plain `Toggle` over `settings.useTabbedLayout`, which is the whole of the
/// selector — the model holds the choice and this only draws it. Written for the public
/// (AGENTS.md): the footer says what turning it on does, and lets the off state be inferred.
struct LayoutSelectorSection: View {
  @Environment(AppSettings.self) private var settings

  var body: some View {
    @Bindable var settings = settings
    Section {
      Toggle("Tabbed Layout", isOn: $settings.useTabbedLayout)
    } footer: {
      Text(SettingsFooter.tabbedLayout)
    }
  }
}

/// The three build readings a person quotes in a report, and the way to the credits. One group and
/// no footer: they need a heading to say what they are and nothing else said about them. Shown at
/// the foot of the single-list root and under the tabbed root's Setup tab, the same rows either way.
struct BuildInfoSection: View {
  var body: some View {
    Section {
      LabeledContent("Version", value: BuildInfo.version)
      LabeledContent("Build", value: BuildInfo.build)
      LabeledContent("Commit", value: BuildInfo.commit ?? "Unknown")
      NavigationLink("Credits") { CreditsScreen() }
    } header: {
      Text("About")
    }
  }
}

/// The field to drag in and the numbers that decide what the drag does, on one screen of
/// its own.
///
/// **It was the front page in 0.0.22 and it is a detail screen again.** The field and the
/// sliders went to the front page so they would be reachable without swapping screens, and the
/// whole of it, the cursor drag and its text box, then moved into its own detail. The
/// property that mattered is preserved either way and it is why the field is *above* the
/// sliders: the keyboard covers the bottom of the screen the moment the field takes focus,
/// so a slider below it is one you have to dismiss the keyboard to reach.
///
/// **Four of these five numbers are guesses and this comment is where that belongs.** Only
/// the slow end has a measurement behind it; the fast end has never been exercised anywhere
/// but on a phone, because the Simulator delivers dragged events at about 360 pt/s however
/// fast they are posted. That is a fact about our instruments and it used to be printed in
/// the footer, where it told the reader about our doubts instead of telling them what the
/// control does. SPEC.md A.40.
private struct CursorScreen: View {
  @Environment(AppSettings.self) private var settings

  var body: some View {
    List {
      // The failure is loud where somebody can act on it, and it is a section of its own
      // rather than a footer note. Sliders that move nothing because the entitlement did
      // not reach the signed product look exactly like sliders that work, and that is the
      // state every build before 0.0.21 was in.
      if !settings.isReachable {
        Section {
          Label {
            Text("The keyboard cannot read these settings.")
          } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
          }
        }
      }

      Section {
        TryItView()
          // Tall enough for the whole of the seeded passage at 20pt on a 402pt screen,
          // which is six lines of about 23.6pt plus the text container's 8pt above and
          // below. Measured, because the two shorter heights tried before this one each
          // cut the last line through the middle of its glyphs, which reads as a drawing
          // defect rather than as something to scroll.
          .frame(height: 160)
          .listRowInsets(EdgeInsets())
      } footer: {
        Text(SettingsFooter.cursorField)
      }

      Section {
        GainSlider(
          title: "Slow: Finger Travel per Character",
          value: binding(\.slowPointsPerCharacter) { $0.with(slowPointsPerCharacter: $1) },
          range: CursorGain.pointsPerCharacterRange, decimals: 1, unit: " pt")
        GainSlider(
          title: "Fast: Finger Travel per Character",
          value: binding(\.fastPointsPerCharacter) { $0.with(fastPointsPerCharacter: $1) },
          range: CursorGain.pointsPerCharacterRange, decimals: 1, unit: " pt")
      } footer: {
        Text(SettingsFooter.cursorTravel)
      }

      Section {
        GainSlider(
          title: "Slowest Below",
          value: binding(\.slowSpeed) { $0.with(slowSpeed: $1) },
          range: CursorGain.speedRange, decimals: 0, unit: " pt/s")
        GainSlider(
          title: "Full Speed Above",
          value: binding(\.fastSpeed) { $0.with(fastSpeed: $1) },
          range: CursorGain.speedRange, decimals: 0, unit: " pt/s")
      } footer: {
        Text(SettingsFooter.cursorSpeeds)
      }

      Section {
        GainSlider(
          title: "Steadiness",
          value: binding(\.speedSmoothing) { $0.with(speedSmoothing: $1) },
          range: CursorGain.smoothingRange, decimals: 2)
      } footer: {
        Text(SettingsFooter.cursorSteadiness)
      }

      Section {
        Button("Reset") { settings.resetCursorGain() }
          .disabled(settings.cursorGain == .standard)
      }
    }
    .navigationTitle("Moving the Cursor")
    .navigationBarTitleDisplayMode(.inline)
  }

  /// A binding to one number of the curve that puts every change back through
  /// `CursorGain.with`, so a slider cannot produce a value the type would have refused.
  /// The read is a key path and the write is the matching `with` call, named at each use
  /// site so the pair is visible in one line rather than inferred. Both go through
  /// `settings`, so a slider reads the curve the keyboard will use and nothing in between.
  private func binding(
    _ read: KeyPath<CursorGain, CGFloat>,
    write: @escaping (CursorGain, CGFloat) -> CursorGain,
  ) -> Binding<CGFloat> {
    Binding(
      get: { settings.cursorGain[keyPath: read] },
      set: { settings.cursorGain = write(settings.cursorGain, $0) })
  }
}

/// One number, its name and its value, over a slider.
///
/// The value is written beside the name rather than under the thumb: a person reporting
/// what felt right has to be able to read the number back, and a slider with no number on
/// it turns a report into "about two thirds along".
private struct GainSlider: View {
  let title: String
  @Binding var value: CGFloat
  let range: ClosedRange<CGFloat>
  let decimals: Int
  var unit: String = ""

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      HStack {
        Text(title)
        Spacer()
        Text(Double(value).formatted(.number.precision(.fractionLength(decimals))) + unit)
          .foregroundStyle(.secondary)
          .monospacedDigit()
      }
      .font(.callout)
      Slider(value: $value, in: range)
    }
  }
}

/// Whether the keyboard is added, and everything a person has to do about it.
///
/// **The status is the row and the instructions are the footer, which is Apple's own
/// shape.** Read out of the iOS 26.5 runtime on 2026-09-08 rather than reasoned about:
/// across the 72 preference pages in `System/Library/PreferenceBundles`, there are 270
/// `PSGroupCell`s, 168 switches, 123 link lists — and **not one `PSStaticTextCell`**.
/// Apple never puts explanatory prose in a row. Every sentence of it is a group's
/// `footerText`, including the ones that tell you to go somewhere. SPEC.md A.58.
///
/// **The three states say three different things and none of them is a guess.** Added says
/// so and gives the globe. Not added gives the path through Settings. Unknown says the app
/// could not tell, which is worth a case of its own, because instructions presented as fact
/// to somebody who has already followed them read as the app being broken.
private struct InstallationGroup: View {
  let setup: KeyboardSetup

  var body: some View {
    Section {
      ForEach(setup.keyboards) { keyboard in
        Label {
          Text(keyboard.installationLine)
        } icon: {
          SetupMark(done: keyboard.installation == .added, known: keyboard.installation != .unknown)
        }
      }
    } header: {
      // The only header in Setup. The groups below it carry none, which is how a heading
      // spans more than one group: `Section` takes one header and one footer and no more,
      // read off the SwiftUI interface in the iOS 26.5 SDK, and Apple's own pages do this
      // wherever a subject needs several explanations — `HearingAidSettings.plist` has a
      // labelled group followed by three unlabelled ones, each with its own footer.
      Text("Setup")
    } footer: {
      // The copy is `KeyboardSetup.installationFooter`, which delegates to `SettingsFooter`.
      // Two properties of it worth keeping in mind here:
      //
      // **It names no place by position.** An earlier footer said "on the Try it screen
      // below" and was false in two shipped builds as the layout moved. The added-case copy
      // records the globe key, a reason, not a position.
      //
      // **The not-added copy is a written path, not a link**, because iOS offers no
      // dependable deep link into Keyboards and `openSettingsURLString` lands on this app's
      // own page. Apple's Writing guidance prefers a link "rather than trying to describe its
      // location", so this is the exception; it is written the way Apple writes a path on
      // iPhone, a sentence with "then" (support.apple.com/en-us/102420, read 2026-09-08).
      Text(setup.installationFooter)
    }
  }
}

/// Whether the keyboard has Full Access, and how to change it.
///
/// **The app cannot ask iOS this question, so the row is a report from the keyboard.**
/// `hasFullAccess` is a property of `UIInputViewController`; the extension writes what it
/// saw into the shared container at each presentation and this reads it back. `FullAccess`
/// carries the reasoning and the three cases.
///
/// **The awkward case is `unreported` and it is the one to write carefully.** It means the
/// keyboard has not said, which happens when it has never been on screen, when the
/// container is unreachable, and when it could not write — and a keyboard without Full
/// Access has read-only access to that container, so the last of those is a thing this very
/// permission causes. So the sentence for that case has to be true whether or not Full
/// Access is on, and says what to do rather than what is.
///
/// No header: it is the second group under Setup. See `InstallationGroup`.
private struct FullAccessGroup: View {
  let setup: KeyboardSetup

  var body: some View {
    Section {
      ForEach(setup.keyboards) { keyboard in
        Label {
          Text(keyboard.fullAccessLine)
        } icon: {
          SetupMark(done: keyboard.fullAccess == .granted, known: keyboard.fullAccess != .unreported)
        }
      }
    } footer: {
      // The copy is `KeyboardSetup.fullAccessFooter`, which delegates to `SettingsFooter`: what the
      // permission buys and that nothing typed is sent, plus the path to turn it on when it
      // is off. The reassurance sits on this row because Full Access is the permission a
      // person would reasonably worry about. What it buys is a claim not yet checked against
      // Apple's docs (SPEC.md A.53), so the wording promises a capability, not a fix.
      Text(setup.fullAccessFooter)
    }
  }
}

/// The mark beside a Setup row: done, not done, or not known, in the colours Setup has always
/// used for the three.
private struct SetupMark: View {
  let done: Bool
  let known: Bool

  var body: some View {
    if done {
      Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
    } else if known {
      Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
    } else {
      Image(systemName: "questionmark.circle.fill").foregroundStyle(.secondary)
    }
  }
}

/// The microphone, as a Setup step for dictation.
///
/// **It is here because dictation is the only thing that uses it and the person is being
/// asked to set dictation up.** It was missing from Setup, and the
/// permission was requested only as a side effect of the Dictation screen's switch, so a
/// person who turned dictation on elsewhere, or declined the prompt, had no Setup step that
/// named the microphone or offered to turn it on. Shown only while the trial is on, so the
/// keyboard never asks for the microphone with no reason a person can see.
///
/// **`notDetermined` gets a button and `denied` a route to Settings**, because iOS only
/// shows its own permission prompt once: after a decline, the app can no longer ask and the
/// only way back is Settings. `granted` reports and does nothing. No header: it is a group
/// under Setup, like the two above it.
private struct MicrophoneGroup: View {
  let recorder: DictationRecorder

  var body: some View {
    Section {
      switch recorder.micAuthorization {
      case .granted:
        Label {
          Text("Microphone access allowed.")
        } icon: {
          Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        }
      case .denied:
        Label {
          Text("Microphone access denied.")
        } icon: {
          Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
        }
        Link("Open Settings", destination: URL(string: UIApplication.openSettingsURLString)!)
      case .notDetermined:
        Button("Allow Microphone Access") {
          Task { await recorder.requestMicPermission() }
        }
      }
    } footer: {
      Text(recorder.micAuthorization.footer)
    }
    .task { recorder.refreshMicAuthorization() }
  }
}

/// The way into Settings, and the one setting there that this app cannot show the state of.
///
/// **`openSettingsURLString` is the only deep link iOS gives an app and it opens this app's
/// own page rather than the keyboard's**, so the written paths in the groups above stand on
/// their own without it.
///
/// **The row is named for what it gets you and not for where it goes.** It used to read
/// "Open BoreKey in Settings", which named the page rather than the permission, and its footer
/// did not say what the permission was for. Where the button goes is something a person can see
/// the moment they are there; what it is for is the thing only the row can tell them.
///
/// **Paste from Other Apps is on that same page**, which is why the two share a group. It had
/// been missing from Setup, which did not prompt for it to be set to always even when it was
/// already enabled. A.41 measured the row and its three choices on 2026-09-06, and measured that
/// Allow silences the alert. The app cannot read it and cannot set it, so all it can do is
/// say where it is.
///
/// No header: it is the third group under Setup. See `InstallationGroup`.
private struct SettingsRouteGroup: View {
  var body: some View {
    Section {
      if let url = URL(string: UIApplication.openSettingsURLString) {
        // A link is labelled with what it does. Apple's Human Interface Guidelines,
        // Writing: "When labeling buttons and links, it's almost always best to use a
        // verb." It used to be labelled "Always Allow Paste", which is the name of a
        // setting on the page this opens rather than a description of the tap.
        Link("Open Settings", destination: url)
      }
    } footer: {
      Text(SettingsFooter.settingsRoute)
    }
  }
}

/// The one lexicon the container app reads.
///
/// Reading and parsing 75,646 words is not free, every field wants the identical immutable
/// result, and the field screen puts more than twenty fields on one screen. A second copy
/// would be cost without a difference. The extension is untouched and still builds its own,
/// because it only ever has one keyboard.
@MainActor
private enum AppLexicon {
  static let shared = EnglishLexicon.make()
}

/// One field on the field screen, and the single trait it sets away from its default.
///
/// **Exactly one trait, and the type is what enforces it.** The screen exists so that a
/// difference between this keyboard and stock can be attributed to the thing that caused
/// it; a field that changed two traits at once would show a difference nobody could pin
/// down, so a field like that is not expressible here.
/// One word source: whether the keyboard predicts with it, what it is holding, and the
/// four things a person can do to it.
///
/// **One screen for both sources rather than two screens that look alike.** What differs
/// between them is one property — who can go and get the words — and it changes the name of
/// one button and the sentence under it. Everything else is the same because it is the same
/// thing: a derived list, replaced rather than added to, with a switch and a Clear.
private struct WordSourceScreen: View {
  let source: WordSource

  @Environment(AppSettings.self) private var settings

  private var list: DerivedList? { settings.derivedList(for: source) }

  var body: some View {
    List {
      Section {
        Toggle("Use These Words", isOn: settings.isEnabled(source))
      } footer: {
        Text(source.explanation)
      }

      Section {
        LabeledContent("Words", value: list.map { "\($0.count)" } ?? "None")
        LabeledContent("Last changed", value: lastChanged)
      } footer: {
        Text(stateFooter)
      }

      Section {
        Button(refreshTitle) { settings.rebuild(source) }
          .disabled(!settings.isEnabled(source).wrappedValue)
        Button("Clear", role: .destructive) { settings.clear(source) }
          .disabled(list == nil)
        if let words = list?.words, !words.isEmpty {
          ShareLink("Export", item: words.joined(separator: "\n"))
        }
      } footer: {
        Text(actionsFooter)
      }

      // A section per letter, so that the list carries the index iOS puts down the side of
      // a long alphabetical list. SwiftUI spells it itself as of iOS 26 and no UIKit is involved:
      // `sectionIndexLabel(_:)` on a section is the whole of it, because Apple documents
      // the index as visible by default once any section carries a label — which is why
      // `listSectionIndexVisibility(_:)` is not written here. The sections above have no
      // label and so are not in the index, which is the same sentence in the same document.
      // The modifier is iOS 26 only, so it is applied through `sectionIndexLabelIfAvailable`
      // at the foot of this file, which is a no-op below 26; on the 18.7 deployment target
      // the list scrolls without the side index rather than failing to build.
      // SPEC.md Appendix A.79 has the URLs.
      ForEach(letterGroups) { group in
        Section {
          ForEach(group.words, id: \.self) { Text($0) }
            .onDelete { offsets in
              settings.remove(offsets.map { group.words[$0] }, from: source)
            }
        } header: {
          Text(group.label)
        } footer: {
          // Said once, at the end, where somebody is looking at names from their own
          // contacts on a screen and is entitled to know where they go. It is the same
          // claim `PRIVACY.md` makes at length and the same one the code can be read for.
          if group.id == letterGroups.last?.id {
            Text(SettingsFooter.storedNotTransmitted)
          }
        }
        .sectionIndexLabelIfAvailable(Text(group.label))
      }
    }
    .navigationTitle(source.displayName)
  }

  private var lastChanged: String {
    guard let list else { return "Never" }
    return list.changed.formatted(date: .abbreviated, time: .shortened)
  }

  /// **"Last changed" and not "last checked", and the difference is worth a sentence.**
  /// iOS hands the keyboard its words at every presentation, so a date meaning "last read"
  /// would move all day and tell nobody anything. A date that has not moved in a week means
  /// the words have not changed in a week, not that something is broken.
  /// **"Last changed" and not "last checked".** iOS hands the keyboard its words at every
  /// presentation, so a date meaning "last read" would move all day and tell nobody
  /// anything; a date that has not moved in a week means the words have not changed.
  private var stateFooter: String { SettingsFooter.wordSourceState }

  /// Not "Refresh": the app cannot ask iOS for the keyboard's words, so this discards the
  /// stored list and the keyboard rebuilds it on its next appearance. A button is named for
  /// what it does.
  private let refreshTitle = "Rebuild on Next Use"

  private var actionsFooter: String { SettingsFooter.wordSourceActions }

  private var letterGroups: [LetterGroup] { LetterGroup.groups(of: list?.words ?? []) }
}

/// One letter of the stored words, and the words that begin with it.
///
/// Not private, so that the rule about which letter a word belongs under is testable
/// without a screen: the `#` case has no word to fall into it on the test simulator, which
/// is exactly the sort of branch that is never seen until somebody's contact is named `+1`.
struct LetterGroup: Identifiable {
  let label: String
  var words: [String]

  var id: String { label }

  static func label(for word: String) -> String {
    guard let first = word.first, first.isLetter else { return "#" }
    return String(first).uppercased()
  }

  /// Words cut into the sections the index points at.
  ///
  /// **The label is the first character, and a word that does not begin with a letter goes
  /// under `#`,** which is where the Contacts app puts one. `WordList` keeps its words
  /// sorted ignoring case, so the groups come out in order and each letter is one section.
  static func groups(of words: [String]) -> [LetterGroup] {
    var groups: [LetterGroup] = []
    for word in words {
      let label = label(for: word)
      if groups.last?.label == label {
        groups[groups.count - 1].words.append(word)
      } else {
        groups.append(LetterGroup(label: label, words: [word]))
      }
    }
    return groups
  }
}

/// The words you kept over the keyboard's own suggestion, with the switch that decides
/// whether they are remembered and predicted from.
///
/// **It looks like `WordSourceScreen` and is deliberately not it.** A word source is a list
/// the keyboard predicts from, rebuilt from something iOS hands it; this is a list of things
/// you pressed, which nothing rebuilds and which is off until you ask for it. Turned on it
/// does reach the prediction, so the keyboard stops correcting those words — but it is built
/// from your corrections rather than refilled from the phone. The two screens share a shape
/// because a person reads them the same way, and share no code that would let one become the
/// other. `VerbatimSkips` carries the whole distinction.
private struct KeptWordsScreen: View {
  @Environment(AppSettings.self) private var settings

  private var list: WordList? { settings.keptWords }

  var body: some View {
    @Bindable var settings = settings
    List {
      Section {
        Toggle("Remember Words You Correct", isOn: $settings.recordsVerbatimSkips)
      } footer: {
        // Sentence case, and it says what turning it on does. The HIG: "Describe what it
        // does when turned on, and people can infer the opposite."
        Text(SettingsFooter.keptWordsToggle)
      }

      Section {
        LabeledContent("Words", value: list.map { "\($0.count)" } ?? "None")
        LabeledContent("Last changed", value: lastChanged)
      } footer: {
        Text(stateFooter)
      }

      Section {
        Button("Clear", role: .destructive) { settings.clearKeptWords() }
          .disabled(list == nil)
        if let words = list?.words, !words.isEmpty {
          ShareLink("Export", item: words.joined(separator: "\n"))
        }
      } footer: {
        Text(SettingsFooter.keptWordsActions)
      }

      // The same alphabetical index as the word list screen, for the same reason and by the
      // same modifier. SPEC.md Appendix A.79 has the URLs.
      // Swipe to delete one word, in addition to viewing them. The words
      // are addressed by what they say rather than by where they sit, because the offsets a
      // section hands back are into that section and the store holds one list.
      ForEach(LetterGroup.groups(of: list?.words ?? [])) { group in
        Section {
          ForEach(group.words, id: \.self) { Text($0) }
            .onDelete { offsets in settings.removeKeptWords(offsets.map { group.words[$0] }) }
        } header: {
          Text(group.label)
        }
        .sectionIndexLabelIfAvailable(Text(group.label))
      }
    }
    .navigationTitle("Words You Kept")
  }

  private var lastChanged: String {
    guard let list else { return "Never" }
    return list.changed.formatted(date: .abbreviated, time: .shortened)
  }

  /// **The full list is a state on the screen rather than a silent stop.** The store keeps a
  /// fixed number of words and stops rather than forgetting the oldest, so the one thing a
  /// person needs to be told is that it has stopped and what to do about it.
  private var stateFooter: String {
    guard let list, list.count >= SharedVerbatimSkipStore.capacity else {
      return SettingsFooter.keptWordsState
    }
    return SettingsFooter.keptWordsFull(capacity: SharedVerbatimSkipStore.capacity)
  }

}

private struct FieldCase: Identifiable {
  enum Asks {
    case keyboard(UIKeyboardType)
    case returnKey(UIReturnKeyType)
  }

  let title: String
  let asks: Asks

  var id: String { title }

  /// The twelve `UIKeyboardType` values. Three of them change the bottom row this keyboard
  /// draws — web address, email address and web search — and the rest are here because
  /// "we draw the standard row for it" is a claim that has never been put beside stock.
  /// SPEC.md Appendix A.39.
  static let kinds: [FieldCase] = [
    FieldCase(title: "Text", asks: .keyboard(.default)),
    FieldCase(title: "Text, ASCII only", asks: .keyboard(.asciiCapable)),
    FieldCase(title: "Numbers and punctuation", asks: .keyboard(.numbersAndPunctuation)),
    FieldCase(title: "Web address", asks: .keyboard(.URL)),
    FieldCase(title: "Email address", asks: .keyboard(.emailAddress)),
    FieldCase(title: "Web search", asks: .keyboard(.webSearch)),
    FieldCase(title: "Handles and hashtags", asks: .keyboard(.twitter)),
    FieldCase(title: "Number pad", asks: .keyboard(.numberPad)),
    FieldCase(title: "Number pad, ASCII", asks: .keyboard(.asciiCapableNumberPad)),
    FieldCase(title: "Decimal pad", asks: .keyboard(.decimalPad)),
    FieldCase(title: "Phone number", asks: .keyboard(.phonePad)),
    FieldCase(title: "Name or phone number", asks: .keyboard(.namePhonePad)),
  ]

  /// The twelve `UIReturnKeyType` values, including the three this keyboard treats as one.
  /// `.google` and `.yahoo` are search keys from before those were separate products, and
  /// `DocumentTraits.ReturnKey` collapses them into `.search` on the understanding that
  /// stock draws all three the same. **That understanding has never been checked against a
  /// stock keyboard**, and these two rows are how somebody checks it.
  static let returnKeys: [FieldCase] = [
    FieldCase(title: "Default", asks: .returnKey(.default)),
    FieldCase(title: "Go", asks: .returnKey(.go)),
    FieldCase(title: "Search", asks: .returnKey(.search)),
    FieldCase(title: "Google", asks: .returnKey(.google)),
    FieldCase(title: "Yahoo", asks: .returnKey(.yahoo)),
    FieldCase(title: "Send", asks: .returnKey(.send)),
    FieldCase(title: "Join", asks: .returnKey(.join)),
    FieldCase(title: "Next", asks: .returnKey(.next)),
    FieldCase(title: "Route", asks: .returnKey(.route)),
    FieldCase(title: "Done", asks: .returnKey(.done)),
    FieldCase(title: "Continue", asks: .returnKey(.continue)),
    FieldCase(title: "Emergency Call", asks: .returnKey(.emergencyCall)),
  ]
}

/// A field of every kind an app can ask for, so that what this keyboard does with each one
/// can be seen and compared without leaving the app.
///
/// **The switch at the top is the point of the screen.** Every row below is something the
/// stock keyboard renders a particular way, and most of them have never been put beside
/// it. Turning the switch on hands the same field back to iOS, which presents whatever
/// keyboard the field asked for — same field, same size, same place on the screen, one
/// thing changed. SPEC.md section 10 lists what that comparison is still owed.
private struct FieldsScreen: View {
  @State private var systemKeyboard = false

  var body: some View {
    List {
      Section {
        Toggle("Use the System Keyboard", isOn: $systemKeyboard)
      } footer: {
        Text(SettingsFooter.fieldsSystemKeyboard)
      }

      Section {
        ForEach(FieldCase.kinds) { row($0) }
      } header: {
        Text("Field Kinds")
      } footer: {
        // The list of kinds includes emoji. iOS has no emoji field kind, so the
        // sentence says where the emoji key actually is rather than leaving the reader
        // looking for a field that cannot exist.
        Text(SettingsFooter.fieldKindsList)
      }

      Section {
        ForEach(FieldCase.returnKeys) { row($0) }
      } header: {
        Text("Return Keys")
      } footer: {
        Text(SettingsFooter.returnKeys)
      }
    }
    .navigationTitle("Field Kinds")
    .navigationBarTitleDisplayMode(.inline)
  }

  private func row(_ field: FieldCase) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(field.title)
        .font(.caption)
        .foregroundStyle(.secondary)
      // An empty text view draws nothing at all, so without a fill there is no way to see
      // where a field is or where to tap. The shape is the one iOS gives a search field
      // rather than one of ours.
      TestField(asks: field.asks, usesSystemKeyboard: systemKeyboard)
        .frame(height: 24)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Color(.tertiarySystemFill), in: .rect(cornerRadius: 10))
    }
  }
}

/// One try-it field: a real text view carrying one real trait.
///
/// The trait is set on the view itself rather than being passed to the keyboard, so what
/// the keyboard sees comes back through `UITextInputTraits` by exactly the path a host
/// app's field would use. Anything shorter than that would be testing our own plumbing.
private struct TestField: UIViewRepresentable {
  let asks: FieldCase.Asks
  let usesSystemKeyboard: Bool

  func makeUIView(context: Context) -> KeyBoredTextView {
    let view = KeyBoredTextView()
    view.font = .systemFont(ofSize: 17)
    view.textContainerInset = .zero
    view.textContainer.lineFragmentPadding = 0
    view.isScrollEnabled = false
    switch asks {
    case .keyboard(let type): view.keyboardType = type
    case .returnKey(let type): view.returnKeyType = type
    }
    view.usesSystemKeyboard = usesSystemKeyboard
    return view
  }

  func updateUIView(_ view: KeyBoredTextView, context: Context) {
    view.usesSystemKeyboard = usesSystemKeyboard
  }
}

/// **A view rather than a view controller, and that is the whole of why it works here.**
/// Embedded in a `List` row, a `UIViewControllerRepresentable`'s child controller never
/// took a tap: the field drew, and tapping it neither raised the keyboard nor placed a
/// caret. Measured on an iPhone 17 Pro simulator, 2026-09-07, with taps at three heights
/// inside the row. Wrapping the text view directly removes the containment and with it the
/// question of which responder chain the field is on.
private struct TryItView: UIViewRepresentable {
  func makeUIView(context: Context) -> KeyBoredTextView {
    // A plain field: it sets no traits, so it asks the keyboard for nothing and gets every
    // default. That is deliberate, and it is the field the try-it screen varies away from.
    KeyBoredTextView(seed: Self.seed)
  }
  func updateUIView(_ view: KeyBoredTextView, context: Context) {}

  /// **Seeded text rather than a placeholder.** Placeholder text disappears the moment a
  /// field takes focus, and this field has focus for the whole time somebody is dragging
  /// the space bar — so a placeholder would empty the field at exactly the moment the
  /// cursor is the thing being tried. It runs to more than one line so the fast end of the
  /// travel sliders has somewhere to go, and it is about nothing in particular so that
  /// reading it is not part of the exercise.
  private static let seed = """
    The rain held off until late in the afternoon, and by then most of the market had \
    packed up. Two stalls at the far end were still selling bread, and a man with a \
    folding table was giving away the tomatoes he had grown too many of.
    """
}

/// A real, editable text view whose keyboard is KeyBored.
///
/// **The keyboard is the text view's `inputView`, not a subview underneath it**, and that
/// is the whole design of this screen rather than a detail of it. Presented that way, the
/// text view is a first responder like any other: it draws a caret, a tap puts the
/// insertion point where the finger landed, and the keyboard's plate runs to the bottom of
/// the screen with the home indicator over it, exactly as a keyboard's does. Every one of
/// those came free, and none of them was true before.
///
/// **What it does not give up is the original intent.** This field used to have
/// `isEditable = false`, so that KeyBored would be the only way to put text in it. That decision was right and it is kept: a text view with a custom
/// `inputView` never shows the system keyboard, so KeyBored is still the only thing that
/// can type here. What went wrong was the mechanism — switching editing off took the
/// caret, the selection and the tap with it. The symptoms were: no cursor drawn, and no way to
/// select a different part of the text by tapping or using the space bar. The first two were
/// this screen. SPEC.md Appendix A.35.
final class KeyBoredTextView: UITextView, UITextViewDelegate {
  /// Holds the keyboard at the top of the input view, with the band iOS would fill with
  /// its own globe and dictation strip left empty below it.
  private let keyboardHost = TryItKeyboardHost()
  private let keyboardView = KeyboardView(frame: .zero)
  private var controller: KeyboardController?

  /// A selection made in this field reaches the keyboard the way a host's reaches the
  /// extension: as a document change with `selectedText` set (A.87). The view is its own
  /// delegate for that one callback, so that the app's field and a real host are the same
  /// input to the controller.
  func textViewDidChangeSelection(_ textView: UITextView) {
    controller?.documentDidChange()
  }

  /// Whether iOS draws its own keyboard here instead of this one.
  ///
  /// **This is what makes the field screen a measurement surface rather than a
  /// demonstration.** Every variation on that screen is something stock renders a
  /// particular way, and the only honest comparison is the same field, at the same size, on
  /// the same screen, with one thing changed. Putting `inputView` back to `nil` is the
  /// whole mechanism: iOS then presents whatever keyboard the field's own traits ask for,
  /// which is the reference this project measures itself against.
  var usesSystemKeyboard = false {
    didSet {
      guard usesSystemKeyboard != oldValue else { return }
      inputView = usesSystemKeyboard ? nil : keyboardHost
      reloadInputViews()
    }
  }

  init(seed: String = "") {
    super.init(frame: .zero, textContainer: nil)
    font = .systemFont(ofSize: 20)
    backgroundColor = .clear
    text = seed
    delegate = self

    keyboardView.backgroundColor = KeyboardView.plateColor
    keyboardView.autoresizingMask = .flexibleWidth
    // The input view is taller than the keyboard by the strip iOS draws below a real
    // extension, and the keyboard sits at the top of it. Without that band the keys land
    // 213px lower here than in any host app, because an input view runs to the bottom of
    // the screen and an extension's does not. See `StockMetrics.systemBottomStripHeight`.
    keyboardHost.backgroundColor = KeyboardView.plateColor
    keyboardHost.translatesAutoresizingMaskIntoConstraints = false
    keyboardHost.addSubview(keyboardView)
    inputView = keyboardHost

    // The same two lines the extension needs, for the same reason: the bar's paste button
    // is a `UIPasteControl`, it delivers through `paste(itemProviders:)` on its target,
    // and it draws itself disabled until the target says it can take a string. A
    // `UITextView` already knows how to paste, but not from a control pointed at it, so
    // the override below is this screen's and not UIKit's. SPEC.md Appendix A.48.
    pasteConfiguration = UIPasteConfiguration(forAccepting: NSString.self)
    keyboardView.wirePasteControl(to: self)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("KeyBoredTextView is created in code") }

  override func layoutSubviews() {
    super.layoutSubviews()
    // The keyboard is as wide as the extension's input view would be over this screen, not
    // as wide as this field, which a list row insets. In portrait that is the screen; in
    // landscape iOS keeps a column at each side for its globe and microphone, so the keys sit
    // in the middle. Its height and every size on it follow the width and the posture: see
    // `KeyboardMetrics`, which is asked once here and handed to both frames and the
    // controller, so the try-it keyboard is the extension's in both ways up.
    let screenWidth = window?.bounds.width ?? bounds.width
    guard screenWidth > 0 else { return }
    let posture = Posture(traitCollection)
    let metrics = KeyboardMetrics(
      width: screenWidth - 2 * KeyboardMetrics.systemSideColumnWidth(posture), posture: posture)
    if controller == nil {
      let controller = KeyboardController(
        width: metrics.width, lexicon: AppLexicon.shared, document: TextViewDocument(self))
      keyboardView.onKey = { [weak self] key, point in
        self?.controller?.handle(key, at: point)
      }
      keyboardView.wireEmoji(to: controller)
      keyboardView.onBubble = { [weak self] slot, text in
        self?.controller?.commitBubble(slot, text: text)
      }
      keyboardView.onReplacement = { [weak self] text in
        self?.controller?.commitReplacement(text)
      }
      keyboardView.onCursorMove = { [weak self] offset in
        self?.controller?.moveCursor(byCharacterOffset: offset)
      }
      keyboardView.onAlternate = { [weak self] character in
        self?.controller?.insertAlternate(character)
      }
      keyboardView.onStroke = { [weak self] stroke in
        self?.controller?.handle(stroke) ?? false
      }
      // There is no other input mode to go to inside the app, so it is the emoji key here
      // whatever the phone.
      controller.inputModeKey = .emoji
      controller.onChange = { [weak self] in self?.render() }
      self.controller = controller
    }
    controller?.resize(width: metrics.width, posture: posture)
    render()
  }

  /// Routed through the controller rather than `UITextView`'s own paste, so that the try
  /// it field pastes by exactly the path the extension does — a boundary for the word in
  /// progress, then the text. Anything this screen did differently would be a difference
  /// between the keyboard people try and the keyboard people install.
  override func paste(itemProviders: [NSItemProvider]) {
    guard
      let provider = itemProviders.first(where: { $0.canLoadObject(ofClass: NSString.self) })
    else { return }
    provider.loadObject(ofClass: NSString.self) { [weak self] object, _ in
      guard let text = object as? String, !text.isEmpty else { return }
      Task { @MainActor in self?.controller?.insertPastedText(text) }
    }
  }

  /// Draws what the controller says, at the height it says. A layout draws, so drawing never asks for one.
  private func render() {
    guard let controller else { return }
    placeKeyboard(controller)
    keyboardView.apply(controller)
  }

  private func placeKeyboard(_ controller: KeyboardController) {
    let metrics = controller.geometry.metrics
    let height = metrics.totalHeight + controller.heightOverTheKeys
    let screenWidth = window?.bounds.width ?? bounds.width
    keyboardView.frame = CGRect(
      x: (screenWidth - metrics.width) / 2, y: 0, width: metrics.width, height: height)
    keyboardHost.height = height + metrics.systemBottomStripHeight
  }
}

/// The container app's text destination. The extension has its own, over
/// `UITextDocumentProxy`; both are a handful of lines because `TextDocument` asks for
/// almost nothing.
///
/// **Everything here is asked of the text view at its insertion point**, which is what
/// makes this screen behave like the field the extension actually types into. The earlier
/// version appended to `textView.text` and deleted with `removeLast()`, so a tap that
/// moved the caret would have been ignored even if there had been one to move; text
/// always arrived at the end. `UITextView` conforms to `UIKeyInput`, so the correct
/// versions are the ones it already implements.
final class TextViewDocument: TextDocument {
  private let textView: UITextView

  init(_ textView: UITextView) {
    self.textView = textView
  }

  /// What sits before the caret, which is what the matcher reads to decide whether a word
  /// is in progress. Everything before the *start* of the selection, so that selecting a
  /// range and typing reads the same as typing at its leading edge.
  var textBeforeInput: String? {
    guard
      let selection = textView.selectedTextRange,
      let toCaret = textView.textRange(from: textView.beginningOfDocument, to: selection.start)
    else {
      return textView.text
    }
    return textView.text(in: toCaret)
  }

  /// What sits after the caret, or after the end of a selected range.
  var textAfterInput: String? {
    guard
      let selection = textView.selectedTextRange,
      let toEnd = textView.textRange(from: selection.end, to: textView.endOfDocument)
    else {
      return nil
    }
    return textView.text(in: toEnd)
  }

  /// The selected text, when the selection is a range and not a caret. The text view
  /// reports a caret as an empty range, which is no selection.
  var selectedText: String? {
    guard let selection = textView.selectedTextRange, !selection.isEmpty else { return nil }
    return textView.text(in: selection)
  }

  /// What this field asks the keyboard for, read off the field itself and translated by
  /// the same code the extension uses — `DocumentTraits(field:)` in `Shared/`.
  ///
  /// **It was hardcoded to `.unspecified` until the field screen existed**, on the true
  /// observation that the try-it field sets no traits. The answer was right and the way it
  /// was reached was not: a constant cannot follow a field that starts asking for
  /// something, and the fields on that screen do. The try-it field still reports `.unspecified`,
  /// because it still asks for nothing, and that is now a reading rather than an assertion.
  var traits: DocumentTraits { DocumentTraits(field: textView) }

  func insertText(_ text: String) {
    textView.insertText(text)
  }

  func deleteBackward() {
    textView.deleteBackward()
  }

  /// **Clamped here, unlike the extension's**, because `UITextInput` answers a position
  /// past either end with `nil` rather than with the nearest one — so an offset the field
  /// cannot honour has to become the largest one it can, or a fast drag would simply stop
  /// moving the caret partway to the end.
  func moveCursor(byCharacterOffset offset: Int) {
    guard let caret = textView.selectedTextRange?.start else { return }
    let limit = offset < 0 ? textView.beginningOfDocument : textView.endOfDocument
    let reach = textView.offset(from: caret, to: limit)
    let clamped = offset < 0 ? max(offset, reach) : min(offset, reach)
    guard let moved = textView.position(from: caret, offset: clamped) else { return }
    textView.selectedTextRange = textView.textRange(from: moved, to: moved)
  }
}

// MARK: - iOS 26 affordances gated for the 18.7 deployment target

private extension View {
  /// Applies the iOS 26 alphabetical index down the side of a list, and does nothing on
  /// earlier systems. That index is the one 26-only affordance the app uses — the two lists
  /// above explain why they carry it — and the deployment target is 18.7, so the modifier
  /// cannot be called unconditionally without failing to build on every system below 26.
  /// Kept here once, so both call sites read as though the modifier were always there and
  /// the "no side index below 26" state is not expressible where they sit.
  @ViewBuilder
  func sectionIndexLabelIfAvailable(_ label: Text) -> some View {
    if #available(iOS 26, *) {
      sectionIndexLabel(label)
    } else {
      self
    }
  }
}

/// What stands in the app for the system's keyboard window: as tall as it is told, and able to change
/// while it is up, which a plain `UIView` is not. UIKit reads that one's height once.
private final class TryItKeyboardHost: UIInputView {
  init() {
    super.init(frame: .zero, inputViewStyle: .default)
    allowsSelfSizing = true
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("TryItKeyboardHost is created in code") }

  var height: CGFloat = 0 {
    didSet {
      guard height != oldValue else { return }
      invalidateIntrinsicContentSize()
    }
  }

  override var intrinsicContentSize: CGSize {
    CGSize(width: UIView.noIntrinsicMetric, height: height)
  }
}
