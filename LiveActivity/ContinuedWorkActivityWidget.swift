// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md A.110 — transcribing an audio file, and what happens when the person leaves the app.
//   https://developer.apple.com/design/human-interface-guidelines/live-activities — read 2026-11-18
//     through its data endpoint.

import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

/// Long work the app keeps running while the person is away: its title, the line under it, a bar, and
/// Stop, as iOS draws a continued processing task. Every presentation lays out one
/// `ContinuedWorkActivityReading`.
struct ContinuedWorkActivityWidget: Widget {
  var body: some WidgetConfiguration {
    ActivityConfiguration(for: ContinuedWorkActivityAttributes.self) { context in
      ContinuedWorkPanel(reading: reading(context))
        .padding(14)
    } dynamicIsland: { context in
      let reading = reading(context)
      return DynamicIsland {
        DynamicIslandExpandedRegion(.leading) {
          WorkGlyph(reading: reading)
            .font(.title2)
            .padding(.leading, 6)
            .padding(.top, 4)
        }
        DynamicIslandExpandedRegion(.center) {
          WorkTitles(reading: reading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        DynamicIslandExpandedRegion(.bottom) {
          WorkProgressAndStop(reading: reading)
            .padding(.top, 4)
        }
      } compactLeading: {
        WorkGlyph(reading: reading)
      } compactTrailing: {
        if let percent = reading.percent {
          Text(percent)
            .monospacedDigit()
        }
      } minimal: {
        if let fraction = reading.fraction {
          ProgressView(value: fraction)
            .progressViewStyle(.circular)
        } else {
          WorkGlyph(reading: reading)
        }
      }
    }
  }

  private func reading(_ context: ActivityViewContext<ContinuedWorkActivityAttributes>)
    -> ContinuedWorkActivityReading
  {
    ContinuedWorkActivityReading(
      title: context.attributes.title, state: context.state, isStale: context.isStale)
  }
}

/// A waveform while it works, a checkmark once it is done.
struct WorkGlyph: View {
  let reading: ContinuedWorkActivityReading

  var body: some View {
    Image(systemName: reading.isDone ? "checkmark.circle.fill" : "waveform")
      .foregroundStyle(reading.isDone ? Color.green : Color.primary)
      .contentTransition(.symbolEffect(.replace))
  }
}

struct WorkTitles: View {
  let reading: ContinuedWorkActivityReading

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(reading.title)
        .font(.headline)
        .lineLimit(1)
      Text(reading.line)
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }
  }
}

struct WorkProgressAndStop: View {
  let reading: ContinuedWorkActivityReading

  var body: some View {
    HStack(spacing: 12) {
      if let fraction = reading.fraction {
        ProgressView(value: fraction)
      } else {
        Spacer(minLength: 0)
      }
      if reading.offersStop {
        Button(intent: StopContinuedWorkIntent()) {
          Label(ContinuedWorkActivityReading.stopTitle, systemImage: "stop.fill")
        }
        .buttonStyle(.borderedProminent)
        .tint(.gray)
        .font(.subheadline.weight(.semibold))
      }
    }
  }
}

/// The Lock Screen banner, laid out like the expanded presentation.
struct ContinuedWorkPanel: View {
  let reading: ContinuedWorkActivityReading

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 12) {
        WorkGlyph(reading: reading)
          .font(.title2)
        WorkTitles(reading: reading)
        Spacer(minLength: 0)
      }
      WorkProgressAndStop(reading: reading)
    }
  }
}
