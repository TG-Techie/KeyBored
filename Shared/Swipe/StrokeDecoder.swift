// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md Appendix A.103 for the score, the constants, and what they were measured to do.
//   Creative Selection, Ken Kocienda (2018): a word is the constellation of its keys.

import CoreGraphics

/// Reads a stroke as a word: the one whose keys, joined up in order, lie closest to the path.
///
/// This is the constellation method with the taps joined together. A word is a line through its
/// letters' centres. The finger's path is charged for straying from that line, and for missing
/// each letter on it, and the walk down the trie finds the words charged least. There is no
/// model: every number is a distance, plus how commonly the word is used, which is what tells
/// `put` from `pit` when one straight line is both.
public struct StrokeDecoder: Sendable {
  /// Distances are in letter pitches, so these mean the same on every phone.
  enum Tuning {
    /// What a letter missed by one pitch costs, where a path that strays one pitch for the length
    /// of one pitch costs 1.
    static let letterWeight: Float = 0.5
    /// What going one pitch backwards along a line costs. Without it a turn back over the line
    /// is free, and `there`, whose `r` lies on the way from `h` to `e`, reads as `the`.
    static let backtrackWeight: Float = 1.0
    /// What one band of rarity costs. There are 21 bands.
    static let bandWeight: Float = 0.08
    /// The furthest a letter may be from the path.
    static let letterRadius: Float = 1.2
    /// How far apart the path's points are once it has been evened out.
    static let spacing: CGFloat = 0.25
    /// A path longer than this, in points at that spacing, is not read: it is longer than any
    /// word's, and the walk costs time in proportion.
    static let maximumPoints = 256
  }

  private let lexicon: Lexicon
  private let bands: WordBands
  private let centers: [SIMD2<Float>]
  private let pitch: CGSize

  public init?(geometry: KeyboardGeometry, lexicon: Lexicon, bands: WordBands) {
    guard let q = geometry.key(for: "q") else { return nil }
    let pitch = CGSize(width: q.frame.width + geometry.columnGap, height: geometry.rowPitch)
    var centers: [SIMD2<Float>] = []
    for letter in Self.alphabet {
      guard let key = geometry.key(for: letter) else { return nil }
      centers.append(Self.scaled(key.center, by: pitch))
    }
    self.lexicon = lexicon
    self.bands = bands
    self.centers = centers
    self.pitch = pitch
  }

  static let alphabet = Array("abcdefghijklmnopqrstuvwxyz")

  static func index(of letter: Character) -> Int? {
    guard let value = letter.asciiValue, (97...122).contains(value) else { return nil }
    return Int(value) - 97
  }

  /// The words the stroke could be, best first. Empty when no word's line is near it.
  public func readings(of stroke: Stroke, limit: Int = 3) -> [LexiconEntry] {
    let path = Self.evened(stroke.points.map { Self.scaled($0, by: pitch) })
    let count = path.count
    guard count > 1, count <= Tuning.maximumPoints else { return [] }
    let infinity = Float.infinity

    // How far every point of the path is from every letter.
    let reach = centers.map { center in path.map { Self.length($0 - center) } }

    // For each pair of letters, the running total of how far the path strays from the line
    // between them, and of how far it goes backwards along it. The cost of drawing that line from point `j` to point `k` is one subtraction.
    var strays: [[Float]?] = Array(repeating: nil, count: 26 * 26)
    func stray(from a: Int, to b: Int) -> [Float] {
      if let known = strays[a * 26 + b] { return known }
      var total: Float = 0
      var sums: [Float] = []
      sums.reserveCapacity(count)
      let line = centers[b] - centers[a]
      let direction = line / Self.length(line)
      for (i, point) in path.enumerated() {
        total += Self.distance(point, from: centers[a], to: centers[b]) * Float(Tuning.spacing)
        if i > 0 {
          let step = point - path[i - 1]
          total += max(0, -(step * direction).sum()) * Tuning.backtrackWeight
        }
        sums.append(total)
      }
      strays[a * 26 + b] = sums
      return sums
    }

    /// A trie node, the letter it ends in, and for each point of the path the least it costs to
    /// have drawn the word so far with that letter there.
    struct Partial {
      let node: Int
      let letter: Int
      let costs: [Float]
      let least: Float
    }

    var found: [(entry: Int, cost: Float)] = []
    var cutoff = infinity
    var pending: [Partial] = []

    for (character, node) in lexicon.children(of: 0) {
      guard let letter = Self.index(of: character), reach[letter][0] <= Tuning.letterRadius
      else { continue }
      var costs = [Float](repeating: infinity, count: count)
      costs[0] = reach[letter][0] * Tuning.letterWeight
      pending.append(Partial(node: node, letter: letter, costs: costs, least: costs[0]))
    }
    // Nearest first letter first, so that the cutoff is low early. The order changes how much is
    // walked and never what is found.
    pending.sort { $0.least > $1.least }

    while let partial = pending.popLast() {
      guard partial.least <= cutoff else { continue }

      let end = partial.costs[count - 1]
      if end < infinity {
        for entry in lexicon.entryIndices(at: partial.node) {
          let cost = end + Float(bands.band(ofEntry: entry)) * Tuning.bandWeight
          guard cost <= cutoff else { continue }
          found.append((entry, cost))
          found.sort {
            $0.cost == $1.cost
              ? lexicon.entries[$0.entry].insertion < lexicon.entries[$1.entry].insertion
              : $0.cost < $1.cost
          }
          if found.count > limit { found.removeLast() }
          if found.count == limit { cutoff = found[limit - 1].cost }
        }
      }

      var next: [Partial] = []
      for (character, node) in lexicon.children(of: partial.node) {
        guard let letter = Self.index(of: character) else { continue }
        // A doubled letter is the same place on the path.
        if letter == partial.letter {
          next.append(
            Partial(node: node, letter: letter, costs: partial.costs, least: partial.least))
          continue
        }
        let sums = stray(from: partial.letter, to: letter)
        var costs = [Float](repeating: infinity, count: count)
        var open = infinity
        var least = infinity
        for k in 0..<count {
          open = min(open, partial.costs[k] - sums[k])
          guard open < infinity, reach[letter][k] <= Tuning.letterRadius else { continue }
          costs[k] = open + sums[k] + reach[letter][k] * Tuning.letterWeight
          least = min(least, costs[k])
        }
        guard least <= cutoff else { continue }
        next.append(Partial(node: node, letter: letter, costs: costs, least: least))
      }
      next.sort { $0.least > $1.least }
      pending.append(contentsOf: next)
    }
    return found.map { lexicon.entries[$0.entry] }
  }

  // MARK: - Geometry

  private static func scaled(_ point: CGPoint, by pitch: CGSize) -> SIMD2<Float> {
    SIMD2(Float(point.x / pitch.width), Float(point.y / pitch.height))
  }

  private static func length(_ v: SIMD2<Float>) -> Float { (v * v).sum().squareRoot() }

  private static func distance(
    _ point: SIMD2<Float>, from a: SIMD2<Float>, to b: SIMD2<Float>,
  ) -> Float {
    let line = b - a
    let squared = (line * line).sum()
    let along = squared == 0 ? 0 : min(1, max(0, ((point - a) * line).sum() / squared))
    return length(point - (a + line * along))
  }

  /// The path with its points evenly spaced, so that a slow finger's many samples weigh no more
  /// than a quick one's few. The first and last points are kept exactly.
  static func evened(_ points: [SIMD2<Float>]) -> [SIMD2<Float>] {
    guard var previous = points.first else { return [] }
    let spacing = Float(Tuning.spacing)
    var even = [previous]
    var owed = spacing
    for point in points.dropFirst() {
      var remaining = length(point - previous)
      while remaining >= owed {
        previous += (point - previous) * (owed / remaining)
        even.append(previous)
        remaining = length(point - previous)
        owed = spacing
      }
      owed -= remaining
      previous = point
    }
    if even.last != previous { even.append(previous) }
    return even
  }
}
