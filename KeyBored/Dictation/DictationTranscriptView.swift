// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md Appendix A.91 — the dictation trial.

import SwiftUI

/// The dictated text, in a region that grows to fit up to a maximum and then scrolls inside
/// itself.
///
/// **A live transcript has no bound on its length, and a plain `Text` in a `List` row grows the
/// row with it** — a minute of speech pushes everything else off the screen. It gets a maximum
/// height with its own scroll. So the text sits in a `ScrollView` capped at
/// `maxHeight`; below that it takes only the height it needs, so a short dictation is not a tall
/// empty box. It keeps the newest words in view as they arrive, and stays selectable so the text
/// can still be copied out, which is the reason it is drawn at all.
struct DictationTranscriptView: View {
  let settled: String
  /// The engine's current, still-revisable reading of the audio since `settled`, drawn grey.
  let volatile: String

  /// The tallest the region grows before it scrolls instead. Room for several lines without
  /// crowding the rows around it.
  private static let maxHeight: CGFloat = 200

  @State private var contentHeight: CGFloat = 0

  private var text: Text {
    Text(settled) + Text(volatile).foregroundStyle(.secondary)
  }

  var body: some View {
    ScrollViewReader { proxy in
      ScrollView {
        text
          .font(.body)
          .frame(maxWidth: .infinity, alignment: .leading)
          .textSelection(.enabled)
          .background(
            GeometryReader { geometry in
              Color.clear.preference(key: HeightKey.self, value: geometry.size.height)
            })
        // A zero-height anchor at the end, so the newest words can be scrolled into view as they
        // arrive without pinning to any particular line of the text.
        Color.clear.frame(height: 0).id(Self.bottom)
      }
      .onPreferenceChange(HeightKey.self) { contentHeight = $0 }
      // Grow to the content, then stop at the cap and scroll. `max(1, …)` keeps the first frame,
      // before the height is measured, from collapsing to nothing.
      .frame(height: max(1, min(contentHeight, Self.maxHeight)))
      .onChange(of: settled + volatile) {
        withAnimation { proxy.scrollTo(Self.bottom, anchor: .bottom) }
      }
    }
  }

  private static let bottom = "dictation.transcript.bottom"

  private struct HeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
      value = max(value, nextValue())
    }
  }
}
