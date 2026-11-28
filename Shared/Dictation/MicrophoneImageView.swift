// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md A.102 — the small moments of dictating.

import UIKit

/// The microphone a UIKit keyboard draws, in the symbol and motion the status gives it.
///
/// Both keyboards draw the mic through this, so the change between `mic`, `mic.fill` and
/// `mic.slash.fill` is the same replace transition on each, and the mic breathes on each while words
/// are being written (`DictationStatus.isRecording`), the way the Dynamic Island's glyph changes on
/// the Live Activity. It holds no state about dictation, only what it last drew, so a redraw with
/// the same status neither restarts the breathing nor replays the transition.
public final class MicrophoneImageView: UIImageView {
  private var drawnSymbol: String?
  private var isBreathing = false

  public var symbolConfiguration: UIImage.SymbolConfiguration? {
    didSet {
      if let drawnSymbol { image = Self.image(drawnSymbol, symbolConfiguration) }
      invalidateIntrinsicContentSize()
    }
  }

  /// One size for all three microphones, the largest of them, so the words beside the mic never
  /// move when it changes, and a stack view never sees the image's size mid-transition: measured on
  /// the simulator, 2026-11-19, the replace transition otherwise let the voice keyboard's mic
  /// collapse for a few frames and its label jump sideways.
  override public var intrinsicContentSize: CGSize {
    DictationStatus.Microphone.allCases
      .compactMap { Self.image(DictationStatus(microphone: $0).microphoneSymbol, symbolConfiguration)?.size }
      .reduce(CGSize.zero) { CGSize(width: max($0.width, $1.width), height: max($0.height, $1.height)) }
  }

  override public init(frame: CGRect) {
    super.init(frame: frame)
    contentMode = .center
  }

  public convenience init() { self.init(frame: .zero) }

  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  public func draw(_ status: DictationStatus) {
    let symbol = status.microphoneSymbol
    if symbol != drawnSymbol, let image = Self.image(symbol, symbolConfiguration) {
      // A first draw, or one off screen, just sets the image: there is nothing yet to change from.
      if drawnSymbol == nil || window == nil {
        self.image = image
      } else {
        // The morphing replace draws the slash on and off and fills the mic in place, where the
        // plain replace slid the old mic up out of its row (recorded on the simulator, 2026-11-19).
        setSymbolImage(image, contentTransition: .replace.magic(fallback: .replace.offUp))
      }
      drawnSymbol = symbol
    }

    // Reduce Motion asks for no ambient motion; the colour and the words still carry the state.
    let breathe = status.isRecording && !UIAccessibility.isReduceMotionEnabled
    guard breathe != isBreathing else { return }
    isBreathing = breathe
    if breathe {
      addSymbolEffect(.breathe, options: .repeating)
    } else {
      removeAllSymbolEffects()
    }
  }

  /// Whether the mic is breathing now, read off what was last drawn, for a test.
  public var isBreathingForTesting: Bool { isBreathing }

  private static func image(
    _ symbol: String, _ configuration: UIImage.SymbolConfiguration?,
  ) -> UIImage? {
    UIImage(systemName: symbol, withConfiguration: configuration)
  }
}
