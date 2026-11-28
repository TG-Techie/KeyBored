// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.

import UIKit

/// The line a swiping finger leaves behind it, gone shortly after the finger is.
final class SwipeTrail: UIView {
  /// The line's width and how long it takes to go. Ours, not measured off stock.
  private static let width: CGFloat = 7
  private static let fadeDuration: TimeInterval = 0.2

  override class var layerClass: AnyClass { CAShapeLayer.self }
  private var shape: CAShapeLayer { layer as! CAShapeLayer }

  override init(frame: CGRect) {
    super.init(frame: frame)
    isUserInteractionEnabled = false
    shape.fillColor = nil
    shape.lineWidth = Self.width
    shape.lineCap = .round
    shape.lineJoin = .round
  }

  required init?(coder: NSCoder) { fatalError("KeyboardView makes its own trail in code.") }

  func draw(_ points: [CGPoint]) {
    layer.removeAllAnimations()
    alpha = 1
    shape.strokeColor = UIColor.systemBlue.withAlphaComponent(0.5).cgColor
    let path = CGMutablePath()
    path.addLines(between: points)
    shape.path = path
  }

  func fade() {
    UIView.animate(withDuration: Self.fadeDuration) {
      self.alpha = 0
    } completion: { finished in
      // Interrupted means another stroke is already drawing on this view.
      if finished { self.removeFromSuperview() }
    }
  }
}
