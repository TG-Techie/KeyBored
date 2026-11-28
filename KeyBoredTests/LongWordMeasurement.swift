// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md Appendix A.98 — the tables these print, and the levels chosen from them.
//
// **Measurements, not tests: they assert nothing and are disabled.** Remove the `.disabled`
// trait and run one with `-only-testing:'KeyBoredTests/measureCommitEvidence()'` (the
// parentheses matter; AGENTS.md). The first prints one `ROW` line per trial, about sixteen
// thousand, in about a minute; the second prints `PROBE` lines for each level.

import CoreGraphics
import Foundation
import Testing

@testable import KeyBored

private struct SplitMix64: RandomNumberGenerator {
  var state: UInt64
  mutating func next() -> UInt64 {
    state &+= 0x9E37_79B9_7F4A_7C15
    var z = state
    z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
    z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
    return z ^ (z >> 31)
  }
}

private func gaussian(_ rng: inout SplitMix64) -> Double {
  let u1 = max(Double(rng.next() >> 11) / Double(1 << 53), 1e-12)
  let u2 = Double(rng.next() >> 11) / Double(1 << 53)
  return sqrt(-2 * log(u1)) * cos(2 * .pi * u2)
}

@Test(.disabled("A measurement: SPEC.md A.98")) func measureCommitEvidence() {
  let geometry = KeyboardGeometry(width: 402)
  let matcher = ConstellationMatcher(geometry: geometry, lexicon: EnglishLexicon.make())
  let pitchX = geometry.keys.first { $0.letter == "q" }!.frame.width + geometry.columnGap
  let pitchY = geometry.rowPitch
  var rng = SplitMix64(state: 46)
  let words = EnglishLexicon.words().filter { $0.allSatisfy { $0.isLetter && $0.isASCII } }
  var byLength: [Int: [String]] = [:]
  for w in words where (2...14).contains(w.count) { byLength[w.count, default: []].append(w) }

  func taps(_ letters: [Character], sigma: Double) -> [TapNeighborhood] {
    letters.compactMap { c in
      let centre = geometry.key(for: c)!.center
      var p = CGPoint(
        x: centre.x + CGFloat(gaussian(&rng) * sigma) * pitchX,
        y: centre.y + CGFloat(gaussian(&rng) * sigma) * pitchY)
      p.x = min(max(p.x, 1), geometry.width - 1)
      p.y = min(max(p.y, geometry.metrics.barHeight + 1), geometry.height - 1)
      return matcher.neighborhood(for: p)
    }
  }
  func row(_ c: Candidate?) -> String {
    guard let c else { return "-,-,-" }
    return "\(c.reading.singleWord?.tapForm ?? "SPLIT"),\(c.cost),\(c.edits)"
  }

  // kind,sigma,slip,len,wanted,literalCost,literalIsWord,top(word,cost,edits),topEditFree(...)
  for sigma in [0.0, 0.25] {
    for length in 2...14 {
      var pool = byLength[length] ?? []
      pool.shuffle(using: &rng)
      // Held out: a real word typed correctly, with itself removed from what it can become.
      for word in pool.prefix(120) {
        let hoods = taps(Array(word), sigma: sigma)
        let lit = matcher.literalCost(for: hoods)
        let others = matcher.readings(for: hoods, limit: 8).filter {
          $0.reading.singleWord?.tapForm != word
        }
        print("ROW held,\(sigma),none,\(length),\(word),\(lit),0,\(row(others.first)),\(row(others.first { $0.edits == 0 }))")
      }
      guard length >= 4 else { continue }
      for slip in ["none", "omit", "double", "swap", "sub"] {
        for word in pool.prefix(120) {
          var letters = Array(word)
          let i = Int(rng.next() % UInt64(letters.count - 2)) + 1
          switch slip {
          case "omit": letters.remove(at: i)
          case "double": letters.insert(letters[i], at: i)
          case "swap": letters.swapAt(i, i + 1)
          case "sub":
            // A letter two keys away in the same row, outside the 3x3 block.
            let k = geometry.key(for: letters[i])!
            let far = geometry.letterKeys.filter {
              $0.id.row == k.id.row && abs($0.center.x - k.center.x) > 1.5 * pitchX
                && abs($0.center.x - k.center.x) < 2.5 * pitchX
            }
            if let f = far.first, let l = f.letter { letters[i] = l }
          default: break
          }
          let hoods = taps(letters, sigma: sigma)
          let lit = matcher.literalCost(for: hoods)
          let literal = matcher.literal(for: hoods)
          let isWord = matcher.lexicon.entries(forTapForm: literal).contains { $0.insertion == literal }
          let ranked = matcher.readings(for: hoods, limit: 8)
          print("ROW slip,\(sigma),\(slip),\(length),\(word),\(lit),\(isWord ? 1 : 0),\(row(ranked.first)),\(row(ranked.first { $0.edits == 0 }))")
        }
      }
    }
  }
}

@Test(.disabled("A measurement: SPEC.md A.98")) func measureLevelsOnProbes() {
  let geometry = KeyboardGeometry(width: 402)
  let matcher = ConstellationMatcher(geometry: geometry, lexicon: EnglishLexicon.make())
  let pitchX = geometry.keys.first { $0.letter == "q" }!.frame.width + geometry.columnGap
  let pitchY = geometry.rowPitch
  let stand = [
    "screenshot", "screenshots", "smartphone", "workflow", "bluetooth", "cryptocurrency",
    "livestream", "autocorrect", "instagram", "facetime", "spotify", "youtube", "airpods",
    "kocienda", "borekey", "keybored", "tgtechie", "kubernetes", "javascript", "typescript",
    "github", "postgres", "macbook", "airdrop", "iphone", "iphones", "wifi", "jonah",
    "christopher", "jennifer", "elizabeth", "alexander", "washington", "jonathan", "nicholas",
    "superclass", "codebase", "dataset", "datasets", "username", "frontend", "backend",
  ].filter { matcher.lexicon.entries(forTapForm: $0).isEmpty }
  let fix: [(String, String)] = [
    ("environmnt", "environment"), ("unfortunatly", "unfortunately"), ("definately", "definitely"),
    ("recomend", "recommend"), ("accomodate", "accommodate"), ("immediatly", "immediately"),
    ("probaly", "probably"), ("basicly", "basically"), ("especialy", "especially"),
    ("apparantly", "apparently"), ("intresting", "interesting"), ("experiance", "experience"),
    ("convinient", "convenient"), ("tommorow", "tomorrow"), ("beautifl", "beautiful"),
    ("restuarant", "restaurant"), ("goverment", "government"), ("informaiton", "information"),
    ("somethign", "something"), ("communcation", "communication"), ("responsibilty", "responsibility"),
    ("understnading", "understanding"), ("particulary", "particularly"), ("relationshp", "relationship"),
    ("absolutly", "absolutely"), ("professinal", "professional"), ("temperture", "temperature"),
    ("thankyou", "thank you"), ("noone", "no one"),
  ]
  print("PROBE standers (not in lexicon): \(stand.joined(separator: " "))")
  for level in Autocorrection.allCases where level != .off {
    let predictor = Predictor(matcher: matcher, autocorrection: { level })
    var rng = SplitMix64(state: 98)
    func commit(_ typed: String, sigma: Double) -> String {
      var w = WordInProgress()
      for c in typed {
        let centre = geometry.key(for: c)!.center
        let p = CGPoint(
          x: centre.x + CGFloat(gaussian(&rng) * sigma) * pitchX,
          y: centre.y + CGFloat(gaussian(&rng) * sigma) * pitchY)
        if let h = matcher.neighborhood(for: p) { w.append(h) }
      }
      return predictor.commit(for: w).text
    }
    for sigma in [0.0, 0.2] {
      let trials = sigma == 0 ? 1 : 10
      var rewritten: [String] = [], standCount = 0
      for s in stand {
        var bad = 0
        for _ in 0..<trials { let c = commit(s, sigma: sigma); if c != s { bad += 1; if !rewritten.contains("\(s)→\(c)") { rewritten.append("\(s)→\(c)") } } }
        standCount += trials - bad
      }
      var fixed = 0, missed: [String] = []
      for (t, want) in fix {
        var ok = 0
        for _ in 0..<trials { if commit(t, sigma: sigma) == want { ok += 1 } }
        fixed += ok
        if ok < trials { missed.append("\(t)(\(ok)/\(trials))") }
      }
      print("PROBE \(level) sigma \(sigma): stood \(standCount)/\(stand.count * trials), fixed \(fixed)/\(fix.count * trials)")
      print("PROBE   rewritten: \(rewritten.prefix(30).joined(separator: " "))")
      print("PROBE   missed: \(missed.joined(separator: " "))")
    }
  }
}
