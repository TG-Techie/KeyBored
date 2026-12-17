// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.

// References:
//   SPEC.md Appendix A.107.

import UIKit

/// The strip while an emoji is being searched for: what has been typed, and what it finds.
///
/// It is the whole of what is over the keys, `KeyboardMetrics.Strip.emojiSearch` tall, and
/// `EmojiPanelMetrics` places the field and the results in it.
final class EmojiSearchStrip: UIView {
  var onEmoji: ((String) -> Void)?
  var onClose: (() -> Void)?
  var onTouchDown: (() -> Void)?

  static let fieldColor = UIColor { traits in
    traits.userInterfaceStyle == .dark
      ? UIColor(white: 1, alpha: 0.12) : UIColor(white: 1, alpha: 0.5)
  }

  private let field = UIView()
  private let glass = UIImageView(
    image: UIImage(
      systemName: "magnifyingglass",
      withConfiguration: UIImage.SymbolConfiguration(pointSize: 14)))
  private let queryLabel = UILabel()
  private let caret = UIView()
  private let closeButton = UIButton(type: .custom)
  private let noResults = UILabel()
  private let results: UICollectionView
  private let flow = UICollectionViewFlowLayout()
  private var items: [EmojiBoard.Item] = []
  private var typed = ""
  private var typedBeforeCaret = ""
  let metrics: EmojiPanelMetrics

  private static let queryFont = UIFont.systemFont(ofSize: 16)

  init(metrics: EmojiPanelMetrics) {
    self.metrics = metrics
    flow.scrollDirection = .horizontal
    flow.minimumLineSpacing = 0
    results = UICollectionView(frame: .zero, collectionViewLayout: flow)
    super.init(frame: .zero)

    field.backgroundColor = Self.fieldColor
    field.layer.cornerRadius = 10
    field.clipsToBounds = true
    field.isAccessibilityElement = true
    field.accessibilityTraits = .searchField
    addSubview(field)
    glass.tintColor = .secondaryLabel
    glass.contentMode = .center
    field.addSubview(glass)
    queryLabel.font = Self.queryFont
    // The end of a long query is where it is being typed.
    queryLabel.lineBreakMode = .byTruncatingHead
    field.addSubview(queryLabel)
    caret.backgroundColor = .tintColor
    caret.layer.cornerRadius = 1
    field.addSubview(caret)

    closeButton.setImage(
      UIImage(
        systemName: "xmark.circle.fill",
        withConfiguration: UIImage.SymbolConfiguration(pointSize: 15)), for: .normal)
    closeButton.tintColor = .secondaryLabel
    closeButton.accessibilityLabel = "Close Search"
    closeButton.addAction(
      UIAction { [weak self] _ in
        self?.onTouchDown?()
        self?.onClose?()
      }, for: .touchUpInside)
    addSubview(closeButton)

    results.backgroundColor = .clear
    results.showsHorizontalScrollIndicator = false
    results.alwaysBounceHorizontal = true
    results.hidesEdgeEffects()
    results.dataSource = self
    results.delegate = self
    results.register(EmojiCell.self, forCellWithReuseIdentifier: EmojiCell.identifier)
    addSubview(results)
    noResults.text = "No Emoji Found"
    noResults.font = .systemFont(ofSize: 15)
    noResults.textColor = .secondaryLabel
    noResults.textAlignment = .center
    noResults.isHidden = true
    addSubview(noResults)
  }

  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func show(_ search: EmojiSearch) {
    typed = search.query
    typedBeforeCaret = String(search.query.prefix(search.caret))
    queryLabel.text = typed.isEmpty ? "Search Emoji" : typed
    queryLabel.textColor = typed.isEmpty ? .secondaryLabel : KeyboardView.keyTextColor
    field.accessibilityLabel = "Search Emoji"
    field.accessibilityValue = typed
    if items.map(\.text) != search.results.map(\.text) {
      items = search.results
      results.reloadData()
      results.contentOffset = .zero
    }
    noResults.isHidden = !items.isEmpty || typed.isEmpty
    setNeedsLayout()
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    // A microphone that is on keeps the strip's end, and a field that reached it stops short of it.
    field.frame = metrics.searchFieldFrame
    field.frame.size.width = min(field.frame.width, bounds.width - 2 * field.frame.minX)
    let height = field.frame.height
    closeButton.frame = CGRect(
      x: field.frame.maxX - 34, y: field.frame.minY, width: 34, height: height)
    glass.frame = CGRect(x: 6, y: 0, width: 22, height: height)
    let room = CGRect(x: 32, y: 0, width: field.bounds.width - 32 - 34, height: height)
    queryLabel.frame = room
    let width = (typedBeforeCaret as NSString).size(withAttributes: [.font: Self.queryFont]).width
    caret.frame = CGRect(
      x: room.minX + min(width, room.width), y: height / 4, width: 2, height: height / 2)

    results.frame = metrics.searchResultsFrame
    results.frame.size.width = max(0, bounds.width - results.frame.minX)
    noResults.frame = results.frame
    let pitch = metrics.searchResultPitch
    flow.itemSize = CGSize(width: pitch, height: results.frame.height)
    let inset = metrics.searchResultLeadingInset - pitch / 2
    results.contentInset = UIEdgeInsets(top: 0, left: inset, bottom: 0, right: inset)
  }

  var itemsForTesting: [String] { items.map(\.text) }
  var fieldFrameForTesting: CGRect { field.frame }
  var resultsForTesting: UICollectionView { results }
}

extension EmojiSearchStrip: UICollectionViewDataSource, UICollectionViewDelegate {
  func collectionView(_ view: UICollectionView, numberOfItemsInSection section: Int) -> Int {
    items.count
  }

  func collectionView(_ view: UICollectionView, cellForItemAt path: IndexPath) -> UICollectionViewCell {
    let cell = view.dequeueReusableCell(withReuseIdentifier: EmojiCell.identifier, for: path)
    (cell as? EmojiCell)?.show(items[path.item], pointSize: metrics.searchResultPointSize)
    return cell
  }

  func collectionView(_ view: UICollectionView, didHighlightItemAt path: IndexPath) {
    onTouchDown?()
  }

  func collectionView(_ view: UICollectionView, didSelectItemAt path: IndexPath) {
    view.deselectItem(at: path, animated: false)
    onEmoji?(items[path.item].text)
  }
}
