// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md Appendix A.41 — reading the clipboard's contents raises an alert, once per
//   extension launch, and A.49 — the change count survives the extension not being
//   resident, which is the whole reason this cache can be persisted at all.
//   SPEC.md Appendix A.77 — why this is a file rather than memory, and the protection
//   class it is written with.
//   https://developer.apple.com/documentation/foundation/nsdata/writingoptions/completefileprotectionunlessopen
//   PRIVACY.md — this is the only thing in the project that writes what you copied.

import Foundation

/// The last clipboard text this keyboard was allowed to read, and which clipboard it was of.
///
/// `changeCount` is the clipboard's identity and the only identity there is: A.49 read the
/// iOS 26.5 SDK and there is no timestamp, no age and no "set at" on `UIPasteboard`. So a
/// stored text is good exactly while that number has not moved.
public struct PasteCache: Sendable, Codable, Equatable {
  public let changeCount: Int
  public let text: String

  public init(changeCount: Int, text: String) {
    self.changeCount = changeCount
    self.text = text
  }
}

/// Where the cache lives between one presentation of the keyboard and the next.
///
/// **A protocol for the same reason `Clipboard` is one**: the rule that decides what the
/// strip carries does not know whether the answer came from a file, and the thing that
/// touches the file decides nothing. It is also what lets the tests run without an app
/// group, which the test bundle does not have.
public protocol PasteCacheStore: Sendable {
  func load() -> PasteCache?
  func save(_ cache: PasteCache)
  func clear()
}

/// The real one: a file in the app group, encrypted by iOS while the device is locked.
///
/// **Why a file at all, when the keyboard already had a cache.** `BarRule` held the last
/// read in a `private var`, which lives in the extension's process — and A.49 measured that
/// `viewDidLoad` runs on every presentation, so that process is torn down and rebuilt each
/// time the keyboard comes up. The cache died with it, and the first read of every
/// presentation raised iOS's alert. The paste happened too
/// often: on every presentation, where it should be one to one, and it still pasted every time the app switched —
/// switching apps means a new host, a new extension process, and an empty cache.
///
/// **The keyboard writes it and the keyboard reads it.** The container app is suspended
/// while the keyboard is up, so it cannot watch the clipboard on the keyboard's behalf; what
/// it does is clear this when the Paste button leaves the preview state.
///
/// **iOS encrypts it and this project implements nothing.** The file is left to iOS to protect at
/// rest, and the class chosen is "already open". That is `.completeFileProtectionUnlessOpen`, which Apple
/// documents as: "your app cannot open the file to read it or write to it when the device is
/// locked, but your app can create new files with this class. If one of these files is open
/// when the device is locked, your app can read and write to the opened file."
///
/// **Our access pattern is not the one that class was designed for, and it still fits.**
/// The class exists for a file held open across a lock; this one is opened fresh on each
/// presentation. Every one of those opens happens while somebody is typing, and a read that
/// fails for any reason — locked, missing, corrupt — answers `nil`, which is a cache miss
/// and puts the keyboard back to reading the clipboard exactly as it does today. There is no
/// state in which a failure here is worse than not having the cache.
public struct SharedPasteCacheStore: PasteCacheStore {
  public init() {}

  static var file: URL? {
    FileManager.default
      .containerURL(forSecurityApplicationGroupIdentifier: SharedSettings.appGroupIdentifier)?
      .appendingPathComponent("PasteCache.json", isDirectory: false)
  }

  public func load() -> PasteCache? {
    guard let file = Self.file,
      let data = FileManager.default.contents(atPath: file.path)
    else { return nil }
    return try? JSONDecoder().decode(PasteCache.self, from: data)
  }

  public func save(_ cache: PasteCache) {
    guard let file = Self.file, let data = try? JSONEncoder().encode(cache) else { return }
    try? data.write(to: file, options: [.atomic, .completeFileProtectionUnlessOpen])
  }

  public func clear() {
    guard let file = Self.file else { return }
    try? FileManager.default.removeItem(at: file)
  }
}
