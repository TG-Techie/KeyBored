// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   Shared/Resources/README.md for the table, where it came from, and its terms.

import Foundation

/// How commonly each word in a lexicon is used, as a band: 1 for the most used, `rarest` for a
/// word the table does not list.
///
/// **Only the stroke decoder reads this.** Typing keeps its flat prior (SPEC.md 5.4): a tap says
/// which key was meant, and nothing about how common a word is should overrule it. A stroke does
/// not say which of the keys it crosses were meant, so something has to.
public struct WordBands: Sendable {
  static let rarest: UInt8 = 22
  /// Words people chose — their own names, kept words, shortcuts — and the keyboard's short
  /// hand-held lists rank with words in ordinary use rather than with the rarest.
  static let handPicked: UInt8 = 9

  private var bands: [UInt8]

  /// Reads the table straight into an array over the lexicon's entries, walking the trie the
  /// lexicon already is rather than building a second dictionary beside it.
  public init(table: Data, lexicon: Lexicon) {
    bands = lexicon.entries.map { $0.source == .builtin ? Self.rarest : Self.handPicked }
    var node: Int? = 0
    var band: UInt8?
    for byte in table {
      switch byte {
      case 97...122:
        node = node.flatMap { lexicon.children(of: $0)[Character(UnicodeScalar(byte))] }
      case 48...57:
        band = (band ?? 0) * 10 + (byte - 48)
      case 10:
        if let node, let band {
          for entry in lexicon.entryIndices(at: node)
          where lexicon.entries[entry].source == .builtin { bands[entry] = band }
        }
        node = 0
        band = nil
      default:
        continue
      }
    }
  }

  func band(ofEntry entry: Int) -> UInt8 { bands[entry] }
}
