// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.

// References:
//   SPEC.md Appendix A.107.

import UIKit

/// The emoji panel: a search pill, a grid that scrolls sideways through the sections, and a row of
/// `ABC`, the sections' symbols, and delete.
///
/// It reports what was touched and decides nothing about it: what the sections are is `EmojiBoard`'s,
/// and what a strike does is `KeyboardController`'s.
final class EmojiPanel: UIView {
  var onEmoji: ((String) -> Void)?
  var onTone: ((String, Emoji) -> Void)?
  var onSearch: (() -> Void)?
  var onLetters: (() -> Void)?
  var onDelete: (() -> Void)?
  /// A finger has landed on something here, so the feedback a key gives can be given.
  var onTouchDown: (() -> Void)?

  private let board: EmojiBoard
  private let metrics: EmojiPanelMetrics
  private let searchPill = UIButton(type: .custom)
  private let grid: UICollectionView
  private let layout: EmojiGridLayout
  private let lettersButton = UIButton(type: .custom)
  private let deleteButton = UIButton(type: .custom)
  private var tabButtons: [(tab: EmojiBoard.Tab, button: UIButton)] = []
  private let tabHighlight = UIView()
  private let deleteRepeat = KeyRepeat()
  private var toneCard: EmojiToneCard?

  /// The strip's width left to it by a microphone that is listening, or none of it while a dictation
  /// has the strip.
  var searchWidth: CGFloat = 0 {
    didSet {
      guard searchWidth != oldValue else { return }
      setNeedsLayout()
    }
  }

  init(board: EmojiBoard, metrics: EmojiPanelMetrics) {
    self.board = board
    self.metrics = metrics
    layout = EmojiGridLayout(
      metrics: metrics, counts: board.sections.map(\.items.count),
      titleWidths: board.sections.map { EmojiSectionTitle.width(of: $0.title) })
    grid = UICollectionView(frame: .zero, collectionViewLayout: layout)
    super.init(frame: .zero)
    setUpGrid()
    setUpSearchPill()
    setUpBottomRow()
    showTab(at: 0)
  }

  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func isShowing(_ board: EmojiBoard, _ metrics: EmojiPanelMetrics) -> Bool {
    self.board === board && self.metrics == metrics
  }

  // MARK: - Parts

  private func setUpGrid() {
    grid.backgroundColor = .clear
    grid.showsHorizontalScrollIndicator = false
    grid.alwaysBounceHorizontal = true
    grid.contentInsetAdjustmentBehavior = .never
    grid.dataSource = self
    grid.delegate = self
    grid.register(EmojiCell.self, forCellWithReuseIdentifier: EmojiCell.identifier)
    grid.register(
      EmojiSectionTitle.self, forSupplementaryViewOfKind: EmojiGridLayout.titleKind,
      withReuseIdentifier: EmojiSectionTitle.identifier)
    let hold = UILongPressGestureRecognizer(target: self, action: #selector(held(_:)))
    hold.delegate = self
    hold.minimumPressDuration = StockMetrics.cursorHoldDelay
    grid.addGestureRecognizer(hold)
    grid.hidesEdgeEffects()
    addSubview(grid)
  }

  private func setUpSearchPill() {
    var configuration = UIButton.Configuration.plain()
    configuration.title = "Search Emoji"
    configuration.image = UIImage(
      systemName: "magnifyingglass",
      withConfiguration: UIImage.SymbolConfiguration(pointSize: 15))
    configuration.imagePadding = 7
    configuration.baseForegroundColor = .secondaryLabel
    configuration.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 19, bottom: 0, trailing: 12)
    configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer {
      var attributes = $0
      attributes.font = UIFont.systemFont(ofSize: 17)
      return attributes
    }
    configuration.background.backgroundColor = EmojiSearchStrip.fieldColor
    configuration.background.cornerRadius = 12
    searchPill.configuration = configuration
    searchPill.contentHorizontalAlignment = .leading
    searchPill.accessibilityLabel = "Search Emoji"
    searchPill.accessibilityTraits = .searchField
    searchPill.addAction(
      UIAction { [weak self] _ in
        self?.onTouchDown?()
        self?.onSearch?()
      }, for: .touchUpInside)
    addSubview(searchPill)
  }

  private func setUpBottomRow() {
    tabHighlight.backgroundColor = KeyboardView.emojiTabHighlightColor
    tabHighlight.isUserInteractionEnabled = false
    addSubview(tabHighlight)
    for tab in board.tabs {
      let button = UIButton(type: .custom)
      button.setImage(
        UIImage(
          systemName: Self.symbol(for: tab),
          withConfiguration: UIImage.SymbolConfiguration(pointSize: 15)), for: .normal)
      button.tintColor = .secondaryLabel
      button.accessibilityLabel = Self.name(of: tab)
      button.addAction(UIAction { [weak self] _ in self?.scroll(to: tab) }, for: .touchDown)
      addSubview(button)
      tabButtons.append((tab, button))
    }

    lettersButton.setTitle("ABC", for: .normal)
    lettersButton.setTitleColor(KeyboardView.keyTextColor, for: .normal)
    lettersButton.titleLabel?.font = .systemFont(ofSize: 15)
    lettersButton.accessibilityLabel = "letters"
    lettersButton.addAction(
      UIAction { [weak self] _ in
        self?.onTouchDown?()
        self?.onLetters?()
      }, for: .touchDown)
    addSubview(lettersButton)

    deleteButton.setImage(
      UIImage(
        systemName: "delete.backward",
        withConfiguration: UIImage.SymbolConfiguration(pointSize: 18)), for: .normal)
    deleteButton.tintColor = KeyboardView.keyTextColor
    deleteButton.accessibilityLabel = "delete"
    deleteButton.addAction(
      UIAction { [weak self] _ in
        self?.onTouchDown?()
        self?.onDelete?()
        self?.deleteRepeat.start { self?.onDelete?() }
      }, for: .touchDown)
    deleteButton.addAction(
      UIAction { [weak self] _ in self?.deleteRepeat.stop() },
      for: [.touchUpInside, .touchUpOutside, .touchCancel])
    addSubview(deleteButton)
  }

  private static func symbol(for tab: EmojiBoard.Tab) -> String {
    switch tab {
    case .recent: return "clock"
    case .category(.smileys): return "face.smiling"
    case .category(.animals): return "teddybear"
    case .category(.food): return "takeoutbag.and.cup.and.straw"
    case .category(.activity): return "soccerball"
    case .category(.travel): return "car"
    case .category(.objects): return "lightbulb"
    case .category(.symbols): return "heart"
    case .category(.flags): return "flag"
    }
  }

  private static func name(of tab: EmojiBoard.Tab) -> String {
    switch tab {
    case .recent: return "Recent"
    case .category(let category): return category.rawValue
    }
  }

  // MARK: - Layout

  override func layoutSubviews() {
    super.layoutSubviews()
    searchPill.isHidden = searchWidth == 0
    searchPill.frame = metrics.searchFrame
    searchPill.frame.size.width -= bounds.width - searchWidth

    let gridTop = metrics.titleCenterY - 10
    let gridBottom = metrics.firstRowCenterY + (CGFloat(metrics.rows) - 0.5) * metrics.rowPitch
    grid.frame = CGRect(x: 0, y: gridTop, width: bounds.width, height: gridBottom - gridTop)

    let rowTop = gridBottom
    let rowHeight = max(0, 2 * (metrics.tabRowCenterY - rowTop))
    lettersButton.frame = CGRect(
      x: 0, y: rowTop, width: 2 * metrics.abcCenterX, height: rowHeight)
    let deleteHalf = bounds.width - metrics.deleteCenterX
    deleteButton.frame = CGRect(
      x: bounds.width - 2 * deleteHalf, y: rowTop, width: 2 * deleteHalf, height: rowHeight)
    for (index, entry) in tabButtons.enumerated() {
      entry.button.frame = CGRect(
        x: metrics.firstTabCenterX + (CGFloat(index) - 0.5) * metrics.tabPitch, y: rowTop,
        width: metrics.tabPitch, height: rowHeight)
    }
    placeTabHighlight()
    toneCard?.frame = bounds
  }

  private var shownTab: EmojiBoard.Tab?

  private func placeTabHighlight() {
    guard let shown = tabButtons.first(where: { $0.tab == shownTab }) else { return }
    tabHighlight.bounds.size = CGSize(width: metrics.tabDiameter, height: metrics.tabDiameter)
    tabHighlight.layer.cornerRadius = metrics.tabDiameter / 2
    tabHighlight.center = CGPoint(x: shown.button.frame.midX, y: metrics.tabRowCenterY)
  }

  private func showTab(at section: Int) {
    guard board.sections.indices.contains(section) else { return }
    let tab = board.sections[section].tab
    guard tab != shownTab else { return }
    shownTab = tab
    for entry in tabButtons {
      let isShown = entry.tab == tab
      entry.button.tintColor = isShown ? KeyboardView.keyTextColor : .secondaryLabel
      entry.button.accessibilityTraits = isShown ? [.button, .selected] : .button
    }
    placeTabHighlight()
  }

  private func scroll(to tab: EmojiBoard.Tab) {
    guard let section = board.sections.firstIndex(where: { $0.tab == tab }) else { return }
    onTouchDown?()
    let end = max(0, grid.contentSize.width - grid.bounds.width)
    grid.setContentOffset(CGPoint(x: min(layout.start(of: section), end), y: 0), animated: false)
    // Flags are narrower than the panel, so scrolling to the last section can leave an earlier one
    // at the edge; what was asked for is what is lit.
    showTab(at: section)
  }

  // MARK: - Skin tones

  /// Only an emoji with tones has a hold, so that a slow strike on any other still inserts it.
  override func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
    guard gesture is UILongPressGestureRecognizer else {
      return super.gestureRecognizerShouldBegin(gesture)
    }
    return heldItem(at: gesture.location(in: grid)) != nil
  }

  private func heldItem(
    at point: CGPoint,
  ) -> (item: EmojiBoard.Item, choices: [String], cell: UICollectionViewCell)? {
    guard let path = grid.indexPathForItem(at: point), let cell = grid.cellForItem(at: path)
    else { return nil }
    let item = board.sections[path.section].items[path.item]
    let choices = board.choices(for: item.emoji)
    return choices.isEmpty ? nil : (item, choices, cell)
  }

  @objc private func held(_ gesture: UILongPressGestureRecognizer) {
    switch gesture.state {
    case .began:
      guard let (item, choices, cell) = heldItem(at: gesture.location(in: grid)) else { return }
      onTouchDown?()
      let card = EmojiToneCard(
        choices: choices, current: item.text, pointSize: metrics.pointSize,
        over: convert(cell.bounds, from: cell))
      card.frame = bounds
      card.onChoice = { [weak self] text in
        self?.dismissToneCard()
        self?.onTone?(text, item.emoji)
        self?.grid.reloadData()
      }
      card.onDismiss = { [weak self] in self?.dismissToneCard() }
      addSubview(card)
      toneCard = card
    case .changed:
      toneCard?.follow(gesture.location(in: toneCard))
    case .ended:
      // Lifted on a tone chooses it; lifted anywhere else leaves the card up for a tap.
      toneCard?.choose(at: gesture.location(in: toneCard))
    default:
      break
    }
  }

  private func dismissToneCard() {
    toneCard?.removeFromSuperview()
    toneCard = nil
  }

  // MARK: - Testing

  var sectionTitlesForTesting: [String] { board.sections.map(\.title) }
  var gridForTesting: UICollectionView { grid }
}

extension EmojiPanel: UICollectionViewDataSource, UICollectionViewDelegate, UIGestureRecognizerDelegate {
  func numberOfSections(in collectionView: UICollectionView) -> Int { board.sections.count }

  func collectionView(_ view: UICollectionView, numberOfItemsInSection section: Int) -> Int {
    board.sections[section].items.count
  }

  func collectionView(_ view: UICollectionView, cellForItemAt path: IndexPath) -> UICollectionViewCell {
    let cell = view.dequeueReusableCell(withReuseIdentifier: EmojiCell.identifier, for: path)
    (cell as? EmojiCell)?.show(
      board.sections[path.section].items[path.item], pointSize: metrics.pointSize)
    return cell
  }

  func collectionView(
    _ view: UICollectionView, viewForSupplementaryElementOfKind kind: String, at path: IndexPath,
  ) -> UICollectionReusableView {
    let title = view.dequeueReusableSupplementaryView(
      ofKind: kind, withReuseIdentifier: EmojiSectionTitle.identifier, for: path)
    (title as? EmojiSectionTitle)?.show(board.sections[path.section].title)
    return title
  }

  func collectionView(_ view: UICollectionView, didHighlightItemAt path: IndexPath) {
    onTouchDown?()
  }

  func collectionView(_ view: UICollectionView, didSelectItemAt path: IndexPath) {
    view.deselectItem(at: path, animated: false)
    onEmoji?(board.sections[path.section].items[path.item].text)
  }

  func scrollViewDidScroll(_ scrollView: UIScrollView) {
    // Only a finger's scrolling says which section is being looked at; a symbol already has.
    guard scrollView.isTracking || scrollView.isDecelerating else { return }
    showTab(at: layout.section(at: scrollView.contentOffset.x + bounds.width / 4))
  }
}

/// Columns of emoji, section after section, sideways. Every position is arithmetic on an index, so
/// nothing is kept per emoji.
final class EmojiGridLayout: UICollectionViewLayout {
  static let titleKind = "title"

  private let metrics: EmojiPanelMetrics
  private let counts: [Int]
  private let titleWidths: [CGFloat]
  /// The left edge of each section's first column, and one past the last section.
  private let starts: [CGFloat]

  init(metrics: EmojiPanelMetrics, counts: [Int], titleWidths: [CGFloat]) {
    self.metrics = metrics
    self.counts = counts
    self.titleWidths = titleWidths
    var x = metrics.leadingInset - metrics.columnPitch / 2
    starts = zip(counts, titleWidths).reduce(into: [x]) { starts, section in
      let columns = (section.0 + metrics.rows - 1) / metrics.rows
      // A section of one or two columns is still as wide as its own title.
      x += max(CGFloat(columns) * metrics.columnPitch, section.1) + metrics.sectionGap
      starts.append(x)
    }
    super.init()
  }

  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  /// Where to scroll to for a section to stand at the left edge as the first one does.
  func start(of section: Int) -> CGFloat { starts[section] - starts[0] }

  func section(at x: CGFloat) -> Int {
    max(0, min(counts.count - 1, (starts.lastIndex { $0 <= x } ?? 0)))
  }

  override var collectionViewContentSize: CGSize {
    CGSize(
      width: (starts.last ?? 0) - metrics.sectionGap + starts[0],
      height: collectionView?.bounds.height ?? 0)
  }

  override func shouldInvalidateLayout(forBoundsChange newBounds: CGRect) -> Bool { true }

  override func layoutAttributesForElements(in rect: CGRect) -> [UICollectionViewLayoutAttributes]? {
    var all: [UICollectionViewLayoutAttributes] = []
    for section in counts.indices
    where starts[section] < rect.maxX && starts[section + 1] > rect.minX {
      if let title = layoutAttributesForSupplementaryView(
        ofKind: Self.titleKind, at: IndexPath(item: 0, section: section))
      {
        all.append(title)
      }
      let first = max(0, Int((rect.minX - starts[section]) / metrics.columnPitch))
      let last = Int(((rect.maxX - starts[section]) / metrics.columnPitch).rounded(.up))
      let range = (first * metrics.rows)..<max(first * metrics.rows, last * metrics.rows)
      for item in range.clamped(to: 0..<counts[section]) {
        if let cell = layoutAttributesForItem(at: IndexPath(item: item, section: section)) {
          all.append(cell)
        }
      }
    }
    return all
  }

  override func layoutAttributesForItem(at path: IndexPath) -> UICollectionViewLayoutAttributes? {
    guard counts.indices.contains(path.section) else { return nil }
    let attributes = UICollectionViewLayoutAttributes(forCellWith: path)
    let (column, row) = path.item.quotientAndRemainder(dividingBy: metrics.rows)
    let top = metrics.firstRowCenterY - (metrics.titleCenterY - 10) - metrics.rowPitch / 2
    attributes.frame = CGRect(
      x: starts[path.section] + CGFloat(column) * metrics.columnPitch,
      y: top + CGFloat(row) * metrics.rowPitch,
      width: metrics.columnPitch, height: metrics.rowPitch)
    return attributes
  }

  /// A title stays at the left edge while any of its section does.
  override func layoutAttributesForSupplementaryView(
    ofKind kind: String, at path: IndexPath,
  ) -> UICollectionViewLayoutAttributes? {
    guard counts.indices.contains(path.section) else { return nil }
    let attributes = UICollectionViewLayoutAttributes(forSupplementaryViewOfKind: kind, with: path)
    let inset = metrics.columnPitch * 0.15
    let width = titleWidths[path.section]
    let home = starts[path.section] + inset
    let edge = (collectionView?.contentOffset.x ?? 0) + starts[0] + inset
    let furthest = starts[path.section + 1] - metrics.sectionGap - width
    attributes.frame = CGRect(
      x: max(home, min(edge, furthest)), y: 0, width: width, height: 20)
    return attributes
  }
}

/// One emoji in the grid or in a search's results.
final class EmojiCell: UICollectionViewCell {
  static let identifier = "emoji"
  private let picture = EmojiPicture()

  override init(frame: CGRect) {
    super.init(frame: frame)
    contentView.addSubview(picture)
    contentView.layer.cornerRadius = 8
    isAccessibilityElement = true
    accessibilityTraits = .keyboardKey
  }

  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func show(_ item: EmojiBoard.Item, pointSize: CGFloat) {
    picture.show(item.text, pointSize: pointSize)
    accessibilityLabel = item.emoji.name
  }

  override var isHighlighted: Bool {
    didSet {
      contentView.backgroundColor = isHighlighted ? KeyboardView.emojiTabHighlightColor : .clear
    }
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    picture.frame = contentView.bounds
  }
}

/// A section's name above it.
final class EmojiSectionTitle: UICollectionReusableView {
  static let identifier = "title"
  private static let font = UIFont.systemFont(ofSize: 13, weight: .semibold)
  private let label = UILabel()

  override init(frame: CGRect) {
    super.init(frame: frame)
    label.font = Self.font
    label.textColor = .tertiaryLabel
    label.accessibilityTraits = .header
    addSubview(label)
  }

  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func show(_ title: String) { label.text = title.uppercased() }

  static func width(of title: String) -> CGFloat {
    (title.uppercased() as NSString).size(withAttributes: [.font: font]).width.rounded(.up) + 1
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    label.frame = bounds
  }
}

/// The skin tones of one emoji, above it. It covers the panel so that a tap off the card puts it away.
final class EmojiToneCard: UIView {
  var onChoice: ((String) -> Void)?
  var onDismiss: (() -> Void)?

  private let choices: [String]
  private let anchor: CGRect
  private let cellSize: CGFloat
  private let columns: Int
  private let card = UIView()
  private var pictures: [EmojiPicture] = []
  private let highlight = UIView()

  /// Six across: the untoned one and the five tones, and for a pair of people the pairs below.
  init(choices: [String], current: String, pointSize: CGFloat, over anchor: CGRect) {
    self.choices = choices
    self.anchor = anchor
    cellSize = pointSize * 1.35
    columns = min(6, choices.count)
    super.init(frame: .zero)
    backgroundColor = KeyboardView.touchableFill
    accessibilityViewIsModal = true
    card.backgroundColor = KeyboardView.emojiCardColor
    card.layer.cornerRadius = 12
    card.layer.shadowOpacity = 0.25
    card.layer.shadowRadius = 8
    card.layer.shadowOffset = CGSize(width: 0, height: 2)
    addSubview(card)
    highlight.backgroundColor = KeyboardView.alternatesHighlightColor
    highlight.layer.cornerRadius = 8
    highlight.isHidden = true
    card.addSubview(highlight)
    for choice in choices {
      let picture = EmojiPicture()
      picture.show(choice, pointSize: pointSize)
      picture.isAccessibilityElement = true
      picture.accessibilityTraits = .keyboardKey
      picture.accessibilityLabel = Self.name(of: choice)
      card.addSubview(picture)
      pictures.append(picture)
    }
    if let index = choices.firstIndex(of: current) { light(index) }
    addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped(_:))))
  }

  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  private static func name(of choice: String) -> String {
    let tones = choice.unicodeScalars.filter { $0.properties.isEmojiModifier }
      .compactMap { scalar -> String? in
        switch scalar.value {
        case 0x1F3FB: return "light skin tone"
        case 0x1F3FC: return "medium-light skin tone"
        case 0x1F3FD: return "medium skin tone"
        case 0x1F3FE: return "medium-dark skin tone"
        case 0x1F3FF: return "dark skin tone"
        default: return nil
        }
      }
    return tones.isEmpty ? "no skin tone" : tones.joined(separator: ", ")
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    let rows = (choices.count + columns - 1) / columns
    let padding: CGFloat = 6
    let size = CGSize(
      width: CGFloat(columns) * cellSize + 2 * padding,
      height: CGFloat(rows) * cellSize + 2 * padding)
    let x = max(4, min(bounds.width - size.width - 4, anchor.midX - size.width / 2))
    // Above the emoji where there is room, below it in the top rows, and inside the panel always:
    // an extension draws nothing above itself.
    let above = anchor.minY - size.height - 4
    let below = min(anchor.maxY + 4, bounds.height - size.height - 4)
    card.frame = CGRect(origin: CGPoint(x: x, y: above >= 2 ? above : max(2, below)), size: size)
    for (index, picture) in pictures.enumerated() {
      let (row, column) = index.quotientAndRemainder(dividingBy: columns)
      picture.frame = CGRect(
        x: padding + CGFloat(column) * cellSize, y: padding + CGFloat(row) * cellSize,
        width: cellSize, height: cellSize)
    }
    if let lit { highlight.frame = pictures[lit].frame }
  }

  private var lit: Int?

  private func light(_ index: Int?) {
    lit = index
    highlight.isHidden = index == nil
    if let index { highlight.frame = pictures[index].frame }
  }

  private func index(at point: CGPoint) -> Int? {
    let inside = convert(point, to: card)
    return pictures.firstIndex { $0.frame.contains(inside) }
  }

  func follow(_ point: CGPoint) {
    if let index = index(at: point) { light(index) }
  }

  func choose(at point: CGPoint) {
    if let index = index(at: point) { onChoice?(choices[index]) }
  }

  @objc private func tapped(_ gesture: UITapGestureRecognizer) {
    let point = gesture.location(in: self)
    if let index = index(at: point) {
      onChoice?(choices[index])
    } else {
      onDismiss?()
    }
  }
}

extension UIScrollView {
  /// No softening at the edges. iOS 26 blurs what scrolls under a scroll view's edge by default,
  /// which is for content passing under a bar; on a phone it smeared the panel's section titles,
  /// which sit at the grid's top edge with nothing over them (SPEC.md A.107).
  /// Before iOS 26 there is no such effect to hide.
  func hidesEdgeEffects() {
    guard #available(iOS 26, *) else { return }
    for effect in [topEdgeEffect, leftEdgeEffect, bottomEdgeEffect, rightEdgeEffect] {
      effect.isHidden = true
    }
  }
}
