// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md A.101 — what each presentation shows and why.
//   https://developer.apple.com/design/human-interface-guidelines/live-activities — read 2026-11-18
//     through its data endpoint.

import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

/// The extension exists only to draw the app's Live Activities: the microphone's, and long work the
/// app keeps running while the person is away. It has no home screen widget.
@main
struct DictationActivityBundle: WidgetBundle {
  var body: some Widget {
    DictationActivityWidget()
    ContinuedWorkActivityWidget()
  }
}

/// Every presentation lays out one `DictationActivityReading`, which takes its words and symbols from
/// `DictationStatus`, so the activity cannot name a state the keyboards and the app do not.
struct DictationActivityWidget: Widget {
  var body: some WidgetConfiguration {
    ActivityConfiguration(for: DictationActivityAttributes.self) { context in
      DictationActivityPanel(reading: DictationActivityReading(context.state, isStale: context.isStale))
        .padding(14)
    } dynamicIsland: { context in
      let reading = DictationActivityReading(context.state, isStale: context.isStale)
      return DynamicIsland {
        DynamicIslandExpandedRegion(.leading) {
          MicrophoneGlyph(reading: reading)
            .font(.title2)
            .padding(.leading, 6)
            .padding(.top, 4)
        }
        DynamicIslandExpandedRegion(.center) {
          DictationActivityTitles(reading: reading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        DynamicIslandExpandedRegion(.bottom) {
          DictationActivityControls(reading: reading)
            .padding(.top, 4)
        }
      } compactLeading: {
        MicrophoneGlyph(reading: reading)
      } compactTrailing: {
        // Only while words are being written, so the trailing side adds a fact rather than repeating
        // the leading one; otherwise the leading glyph carries the state alone (HIG, compact).
        if reading.isRecording {
          Image(systemName: "waveform")
            .foregroundStyle(.red)
        }
      } minimal: {
        MicrophoneGlyph(reading: reading)
      }
      .keylineTint(reading.isRecording ? .red : nil)
    }
  }
}

/// The microphone in the symbol iOS itself uses for its state, red while words are being written,
/// as on both keyboards.
struct MicrophoneGlyph: View {
  let reading: DictationActivityReading

  var body: some View {
    Image(systemName: reading.symbol)
      .foregroundStyle(reading.isRecording ? Color.red : Color.primary)
      .contentTransition(.symbolEffect(.replace))
  }
}

struct DictationActivityTitles: View {
  let reading: DictationActivityReading

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(reading.title)
        .font(.headline)
      if let line = reading.line {
        Text(line)
          .font(.subheadline)
          .foregroundStyle(.secondary)
          .lineLimit(1)
      }
    }
  }
}

/// Pause or Resume, and Turn Off: the controls the voice keyboard offers, in the same words.
struct DictationActivityControls: View {
  let reading: DictationActivityReading

  var body: some View {
    if reading.offersTurnOff {
      HStack(spacing: 10) {
        if let pause = reading.pause {
          Button(intent: SetDictationPausedIntent(paused: pause.pauses)) {
            Label(pause.title, systemImage: pause.symbol)
              .frame(maxWidth: .infinity)
          }
          .tint(.gray)
        }
        // Under "Microphone on", which already names what it turns off (SPEC.md A.112).
        Button(intent: TurnOffMicrophoneIntent()) {
          Label(DictationStatus.turnOffTitle, systemImage: DictationStatus.turnOffMicrophoneSymbol)
            .frame(maxWidth: .infinity)
        }
        .tint(.red)
      }
      .buttonStyle(.borderedProminent)
      .font(.subheadline.weight(.semibold))
    }
  }
}

/// The Lock Screen banner, which the HIG asks to lay out like the expanded presentation.
struct DictationActivityPanel: View {
  let reading: DictationActivityReading

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 12) {
        MicrophoneGlyph(reading: reading)
          .font(.title2)
        DictationActivityTitles(reading: reading)
        Spacer(minLength: 0)
      }
      DictationActivityControls(reading: reading)
    }
  }
}
