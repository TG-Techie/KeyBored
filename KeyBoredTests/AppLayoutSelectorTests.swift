// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   KeyBored/AppSettings.swift — the model that holds the selector.
//   KeyBored/ContentView.swift — RootView, which reads the selector to pick a root.
//   KeyBored/TabbedRootView.swift — the four-tab root the selector switches to.

import Foundation
import Testing

@testable import KeyBored

// MARK: - What these are
//
// The app has two roots — the single scrolling list and the four-tab layout — and the choice
// between them is `AppSettings.useTabbedLayout`, a model value rather than a view's own state.
// The tabbed layout is the default, and both roots stay first-class. These pin the two things a root switch depends on: the selector defaults to the
// tabbed layout when nothing has been chosen, and it is read through the store so a change in one
// root is seen by the other.
//
// The default is tested through the pure `usesTabbedLayout(stored:)` rather than through
// `UserDefaults.standard`, because a value a prior process persisted cannot be made to read
// absent in-process on the simulator (removeObject does not evict it for a synchronous read —
// the cfprefsd caching AGENTS.md flags), so "absent reads as the default" is only reliably
// checkable as the pure decision. The round-trip test does touch the store, sets in-process
// (which is visible) and restores the key it found.

private let layoutKey = "app.useTabbedLayout"

/// **On by default: an absent choice is the tabbed layout.** Someone who never opens the selector
/// gets the tabbed root; a stored choice is honoured either way. This is the case `UserDefaults.bool(forKey:)` cannot express, which is why
/// the getter maps the stored optional through `usesTabbedLayout(stored:)`.
@Test func theLayoutSelectorDefaultsToTheTabbedLayout() {
  #expect(AppSettings.usesTabbedLayout(stored: nil) == true)
  #expect(AppSettings.usesTabbedLayout(stored: false) == false)
  #expect(AppSettings.usesTabbedLayout(stored: true) == true)
}

/// **The selector is read through the store, not held.** A second `AppSettings` sees what the
/// first wrote, so the toggle a person flips in one root is the value the other root reads —
/// which is the whole point of the choice being a model property. Same read-through discipline
/// as every other setting on the object. The key is saved and put back so the test leaves the
/// app's defaults as it found them, the way AGENTS.md asks a test that reads device state to.
@MainActor
@Test func theLayoutSelectorRoundTripsThroughTheStore() {
  let saved = UserDefaults.standard.object(forKey: layoutKey)
  defer {
    if let saved { UserDefaults.standard.set(saved, forKey: layoutKey) }
    else { UserDefaults.standard.removeObject(forKey: layoutKey) }
  }

  let settings = AppSettings()
  settings.useTabbedLayout = true
  #expect(settings.useTabbedLayout == true)
  #expect(AppSettings().useTabbedLayout == true)

  settings.useTabbedLayout = false
  #expect(settings.useTabbedLayout == false)
  #expect(AppSettings().useTabbedLayout == false)
}
