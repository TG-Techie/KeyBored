// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md A.91 (the dictation handoff), A.99 (the voice keyboard).

import UIKit

/// The voice keyboard: a second keyboard in the same app, for dictating and nothing else.
///
/// It exists so that dictation can start as soon as the keyboard is presented, without removing
/// anything from the typing keyboard. It is the typing keyboard's dictation with the keys taken away: the same `DictationClient`,
/// the same app doing the listening (a keyboard extension cannot record, A.91), and the same
/// container carrying the words back.
///
/// **What it adds is one rule, and the rule is the client's.** On every presentation it adopts a
/// live dictation if there is one and otherwise calls `beginIfArmed()`: when the app is holding
/// the microphone the dictation starts at once and focus stays in the host; when it is not, the
/// big button starts it, because opening the app from an appear would loop (A.99).
///
/// What it draws is the client's `DictationStatus`, the same value the typing keyboard's strip draws;
/// this file maps it to views and decides nothing about dictation itself (SPEC.md A.100).
final class VoiceKeyboardViewController: UIInputViewController {
  private var dictation: DictationClient!

  private let micImage = MicrophoneImageView()
  private let micLabel = UILabel()
  private let micRow = UIStackView()
  private let lineLabel = UILabel()
  private let actionButton = UIButton(type: .system)
  private let pauseButton = UIButton(type: .system)
  private let turnOffButton = UIButton(type: .system)
  private let micControls = UIStackView()
  private let globeButton = UIButton(type: .system)
  private let deleteButton = UIButton(type: .system)
  private let returnButton = UIButton(type: .system)

  private var heightConstraint: NSLayoutConstraint!

  /// The same delete repeat and key-press tap as the typing keyboard's keys, so correcting what was
  /// dictated by holding delete works here as it does there.
  private let deleteRepeat = KeyRepeat()
  private lazy var keyFeedback = KeyPressFeedback(view: view)

  override func viewDidLoad() {
    super.viewDidLoad()
    // The system's keyboard material shows through, as on the typing keyboard (A.11).
    view.backgroundColor = .clear

    dictation = DictationClient(
      document: ProxyDocument(proxy: textDocumentProxy),
      store: SharedDictationStore(),
      hasFullAccess: { [weak self] in self?.hasFullAccess ?? false },
      open: { [weak self] url in
        guard let self else { return }
        openThroughResponderChain(url, from: self)
      },
      feedback: DictationFeedback(view: view),
    )
    dictation.onChange = { [weak self] in self?.render() }

    buildViews()
    heightConstraint = view.heightAnchor.constraint(equalToConstant: declaredHeight)
    heightConstraint.priority = .required - 1
    render()
  }

  /// The same height the typing keyboard declares, so switching between the two with the globe
  /// does not move the host's layout.
  private var declaredHeight: CGFloat {
    let width = view.bounds.width > 0 ? view.bounds.width : UIScreen.main.bounds.width
    return KeyboardMetrics(width: width, posture: Posture(traitCollection)).declaredHeight
  }

  override func viewWillLayoutSubviews() {
    super.viewWillLayoutSubviews()
    heightConstraint.constant = declaredHeight
    globeButton.isHidden = !needsInputModeSwitchKey
  }

  /// The presentation is the trigger. Deferred to here rather than `viewWillAppear` because the
  /// height constraint only survives once the view is in a window (see the typing keyboard's
  /// `viewDidAppear`), and the start belongs to the same moment.
  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    heightConstraint.isActive = true
    SharedSettings.reportOwnFullAccess(hasFullAccess)
    dictation.present()
    dictation.beginIfArmed()
    render()
  }

  override func viewWillDisappear(_ animated: Bool) {
    super.viewWillDisappear(animated)
    deleteRepeat.stop()
    dictation.dismiss()
  }

  // MARK: - Drawing the face

  private func buildViews() {
    // The microphone indicator: a symbol and the app's words for the state, calm rather than the
    // recording colour, the way the typing keyboard's mic mark is (SPEC.md A.93).
    micImage.symbolConfiguration = UIImage.SymbolConfiguration(textStyle: .subheadline)
    micImage.tintColor = .secondaryLabel
    micLabel.font = .preferredFont(forTextStyle: .subheadline)
    micLabel.textColor = .secondaryLabel
    micLabel.adjustsFontForContentSizeCategory = true
    micRow.addArrangedSubview(micImage)
    micRow.addArrangedSubview(micLabel)
    micRow.spacing = 6
    micRow.alignment = .center

    lineLabel.font = .preferredFont(forTextStyle: .body)
    lineLabel.textAlignment = .center
    lineLabel.numberOfLines = 2
    lineLabel.adjustsFontForContentSizeCategory = true

    var primary = UIButton.Configuration.filled()
    primary.cornerStyle = .capsule
    primary.buttonSize = .large
    actionButton.configuration = primary
    actionButton.addTarget(self, action: #selector(actionTapped), for: .touchUpInside)

    var pause = UIButton.Configuration.plain()
    pause.imagePadding = 6
    pauseButton.configuration = pause
    pauseButton.addTarget(self, action: #selector(pauseTapped), for: .touchUpInside)
    // Beside "Microphone on", which already names what it turns off (SPEC.md A.112).
    var turnOff = UIButton.Configuration.plain()
    turnOff.title = DictationStatus.turnOffTitle
    turnOff.image = UIImage(systemName: DictationStatus.turnOffMicrophoneSymbol)
    turnOff.imagePadding = 6
    turnOffButton.configuration = turnOff
    turnOffButton.accessibilityLabel = DictationStatus.turnOffMicrophoneTitle
    turnOffButton.addTarget(self, action: #selector(turnOffTapped), for: .touchUpInside)
    micControls.addArrangedSubview(pauseButton)
    micControls.addArrangedSubview(turnOffButton)
    micControls.spacing = 16

    globeButton.setImage(UIImage(systemName: "globe"), for: .normal)
    globeButton.accessibilityLabel = "Next Keyboard"
    // Apple's documented wiring for the switch key: every touch event goes to the system's own
    // handler, which does the tap and the long-press list.
    globeButton.addTarget(
      self, action: #selector(handleInputModeList(from:with:)), for: .allTouchEvents)

    deleteButton.setImage(UIImage(systemName: "delete.left"), for: .normal)
    deleteButton.accessibilityLabel = "Delete"
    // Down, not up, as a key: the first delete lands with the finger, and holding repeats it.
    deleteButton.addTarget(self, action: #selector(deleteWentDown), for: .touchDown)
    deleteButton.addTarget(
      self, action: #selector(deleteWentUp), for: [.touchUpInside, .touchUpOutside, .touchCancel])

    returnButton.setImage(UIImage(systemName: "return"), for: .normal)
    returnButton.accessibilityLabel = "Return"
    returnButton.addTarget(self, action: #selector(returnTapped), for: .touchUpInside)
    returnButton.addTarget(self, action: #selector(keyWentDown), for: .touchDown)

    for button in [globeButton, deleteButton, returnButton] {
      button.tintColor = .label
      button.setPreferredSymbolConfiguration(
        UIImage.SymbolConfiguration(textStyle: .title2), forImageIn: .normal)
    }

    let bottomRow = UIStackView(arrangedSubviews: [globeButton, UIView(), deleteButton, returnButton])
    bottomRow.spacing = 24
    let column = UIStackView(
      arrangedSubviews: [micRow, lineLabel, actionButton, micControls])
    column.axis = .vertical
    column.alignment = .center
    column.spacing = 12

    for subview in [column, bottomRow] {
      subview.translatesAutoresizingMaskIntoConstraints = false
      view.addSubview(subview)
    }
    let margins = view.layoutMarginsGuide
    NSLayoutConstraint.activate([
      column.centerXAnchor.constraint(equalTo: view.centerXAnchor),
      column.centerYAnchor.constraint(equalTo: view.centerYAnchor, constant: -16),
      column.leadingAnchor.constraint(greaterThanOrEqualTo: margins.leadingAnchor),
      column.trailingAnchor.constraint(lessThanOrEqualTo: margins.trailingAnchor),
      lineLabel.widthAnchor.constraint(lessThanOrEqualTo: margins.widthAnchor),
      bottomRow.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
      bottomRow.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
      bottomRow.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -8),
    ])
  }

  /// Draws the status. On screen, a change eases in rather than snapping: buttons fade and the
  /// column settles around them, and the line cross-fades, so going from Start to Stop to Pause reads
  /// as one face changing rather than a new one each time (SPEC.md A.102). The first draw, before
  /// the view is in a window, is immediate.
  private func render() {
    let status = dictation.status
    micImage.draw(status)
    micLabel.text = status.microphoneTitle
    if lineLabel.text != status.line, view.window != nil {
      UIView.transition(
        with: lineLabel, duration: 0.2, options: [.transitionCrossDissolve, .allowUserInteraction],
        animations: { self.lineLabel.text = status.line })
    } else {
      lineLabel.text = status.line
    }
    lineLabel.textColor = status.isRecording ? .systemRed : .label
    actionButton.configuration?.title = status.primaryAction?.title
    actionButton.configuration?.baseBackgroundColor =
      status.primaryAction == .stop ? .systemRed : .tintColor
    let pause = status.pauseControl
    if let pause {
      pauseButton.configuration?.title = pause.title
      pauseButton.configuration?.image = UIImage(systemName: pause.symbol)
    }
    // The mic's two controls come and go as one row, so they fade together rather than squeezing
    // into each other. Which of them the row holds is set only while it shows, so a row fading out
    // keeps what it had.
    let showsMicControls = status.canTurnOffMicrophone
    if showsMicControls {
      pauseButton.isHidden = pause == nil
      turnOffButton.isHidden = false
    }
    // New words and titles take their size at once; only what appears or goes is animated below,
    // so the mic row does not slide while its label changes width.
    if view.window != nil { UIView.performWithoutAnimation { view.layoutIfNeeded() } }

    let shown: [(UIView, Bool)] = [
      (micRow, status.hasFullAccess),
      (actionButton, status.primaryAction != nil),
      (micControls, showsMicControls),
    ]
    let apply = {
      for (subview, isShown) in shown {
        // Setting `isHidden` to its current value inside an animation unbalances a stack view's
        // count, so only a change is applied.
        if subview.isHidden == isShown { subview.isHidden = !isShown }
        subview.alpha = isShown ? 1 : 0
      }
      self.view.layoutIfNeeded()
    }
    guard view.window != nil else { return apply() }
    UIView.animate(
      withDuration: 0.3, delay: 0, usingSpringWithDamping: 0.9, initialSpringVelocity: 0,
      options: [.beginFromCurrentState, .allowUserInteraction], animations: apply)
  }

  // MARK: - Actions

  @objc private func actionTapped() {
    switch dictation.status.primaryAction {
    case .start?: dictation.begin()
    case .stop?, .dismiss?: dictation.stopDictation()
    case nil: break
    }
  }

  @objc private func pauseTapped() { dictation.setPaused(dictation.status.canPause) }
  @objc private func turnOffTapped() { dictation.turnOffMicrophone() }
  @objc private func keyWentDown() { keyFeedback.keyWentDown() }
  @objc private func returnTapped() { textDocumentProxy.insertText("\n") }

  @objc private func deleteWentDown() {
    keyFeedback.keyWentDown()
    textDocumentProxy.deleteBackward()
    deleteRepeat.start { [weak self] in self?.textDocumentProxy.deleteBackward() }
  }

  @objc private func deleteWentUp() { deleteRepeat.stop() }
}
