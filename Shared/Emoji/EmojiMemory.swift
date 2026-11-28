// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.

// References:
//   SPEC.md Appendix A.107 — the two sections of the emoji panel.
//   https://developer.apple.com/documentation/foundation/nsdata/writingoptions/completefileprotection
//   PRIVACY.md — this writes down which emoji were inserted and on which days.

import Foundation

/// How often each emoji was inserted on each of the last sixty days, and the skin tone each was last
/// given. **No times**: the order within a day is all the two sections need.
struct EmojiUse: Codable, Equatable {
  struct Count: Codable, Equatable {
    var emoji: String
    var times: Int
  }

  struct Day: Codable, Equatable {
    /// `2026-11-25`, in the phone's own calendar day, so that days compare as text.
    var date: String
    /// Most recently used last.
    var counts: [Count]
  }

  /// Oldest first.
  var days: [Day] = []
  /// By the untoned emoji.
  var tones: [String: String] = [:]
  /// The Clear this has already obeyed.
  var cleared: Date?

  static let daysKept = 60
  static let todayLimit = 15
  static let frequentLimit = 30

  mutating func add(_ emoji: String, on date: Date) {
    let today = Self.day(date)
    if days.last?.date != today { days.append(Day(date: today, counts: [])) }
    var day = days.removeLast()
    var times = 1
    if let known = day.counts.firstIndex(where: { $0.emoji == emoji }) {
      times += day.counts.remove(at: known).times
    }
    day.counts.append(Count(emoji: emoji, times: times))
    days.append(day)
    dropOld(asOf: date)
  }

  /// Forgets what a Clear in the app asked to be forgotten. The tones stay: a person chose each one.
  mutating func obey(clear: Date?) {
    guard let clear, clear != cleared else { return }
    days = []
    cleared = clear
  }

  private mutating func dropOld(asOf date: Date) {
    let oldest = Self.oldestKept(asOf: date)
    days.removeAll { $0.date < oldest }
  }

  func today(asOf date: Date) -> [String] {
    let today = Self.day(date)
    return Self.ranked(days.filter { $0.date == today }, limit: Self.todayLimit)
  }

  func frequent(asOf date: Date) -> [String] {
    let oldest = Self.oldestKept(asOf: date)
    return Self.ranked(days.filter { $0.date >= oldest }, limit: Self.frequentLimit)
  }

  /// Most used first, and the more recent first among equals.
  private static func ranked(_ days: [Day], limit: Int) -> [String] {
    var times: [String: Int] = [:]
    var recency: [String: Int] = [:]
    for (order, count) in days.flatMap(\.counts).enumerated() {
      times[count.emoji, default: 0] += count.times
      recency[count.emoji] = order
    }
    return times.keys
      .sorted { (times[$0]!, recency[$0]!) > (times[$1]!, recency[$1]!) }
      .prefix(limit).map { $0 }
  }

  private static func oldestKept(asOf date: Date) -> String {
    day(Calendar.current.date(byAdding: .day, value: 1 - daysKept, to: date) ?? date)
  }

  static func day(_ date: Date) -> String {
    let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
  }
}

/// Where `EmojiUse` is kept between presentations.
protocol EmojiUseStorage {
  func load() -> EmojiUseLoad
  func save(_ use: EmojiUse)
}

/// **A read that failed is not an empty history.** The file cannot be read while the phone is locked,
/// and writing over it then would replace two months with one emoji.
enum EmojiUseLoad {
  case use(EmojiUse)
  case unreadable
}

/// The extension's own Application Support, because a keyboard without Full Access may not write to
/// the app group: Apple's words; only the simulator was measured (SPEC.md A.46). The app cannot reach
/// this, so its Clear arrives as a date in `SharedSettings`.
struct FileEmojiUseStorage: EmojiUseStorage {
  var file: URL? = FileManager.default
    .urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
    .appendingPathComponent("EmojiUse.json", isDirectory: false)

  func load() -> EmojiUseLoad {
    guard let file else { return .unreadable }
    guard FileManager.default.fileExists(atPath: file.path) else { return .use(EmojiUse()) }
    guard let data = FileManager.default.contents(atPath: file.path),
      let use = try? JSONDecoder().decode(EmojiUse.self, from: data)
    else { return .unreadable }
    return .use(use)
  }

  func save(_ use: EmojiUse) {
    guard let file, let data = try? JSONEncoder().encode(use) else { return }
    try? FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? data.write(to: file, options: [.atomic, .completeFileProtection])
  }
}

/// Keeps nothing past the process, for the container app's try-it keyboard and for tests.
final class MemoryEmojiUseStorage: EmojiUseStorage {
  var use = EmojiUse()
  func load() -> EmojiUseLoad { .use(use) }
  func save(_ use: EmojiUse) { self.use = use }
}

/// What the panel remembers: which emoji a person uses, and in which tone.
@MainActor
public final class EmojiMemory {
  private let storage: any EmojiUseStorage
  private let keepsHistory: () -> Bool
  private let clearedAt: () -> Date?
  private let now: () -> Date

  init(
    storage: any EmojiUseStorage,
    keepsHistory: @escaping () -> Bool = { SharedSettings.emojiHistory },
    clearedAt: @escaping () -> Date? = { SharedSettings.emojiHistoryCleared },
    now: @escaping () -> Date = { Date() },
  ) {
    self.storage = storage
    self.keepsHistory = keepsHistory
    self.clearedAt = clearedAt
    self.now = now
  }

  /// What is stored, with any Clear since obeyed, or `nil` while it cannot be read.
  private func stored() -> EmojiUse? {
    guard case .use(var use) = storage.load() else { return nil }
    let before = use
    use.obey(clear: clearedAt())
    if use != before { storage.save(use) }
    return use
  }

  /// The two sections as they stand, or `nil` for neither when the history is off.
  func history() -> (today: [String], frequent: [String])? {
    guard let use = stored(), keepsHistory() else { return nil }
    return (use.today(asOf: now()), use.frequent(asOf: now()))
  }

  func tones() -> [String: String] { stored()?.tones ?? [:] }

  func used(_ emoji: String) {
    guard keepsHistory(), var use = stored() else { return }
    use.add(emoji, on: now())
    storage.save(use)
  }

  func chose(tone: String, for emoji: Emoji) {
    guard var use = stored() else { return }
    use.tones[emoji.text] = tone == emoji.text ? nil : tone
    storage.save(use)
  }
}
