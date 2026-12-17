// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md Appendix A for where every proportion here came from.

import CoreText
import QuartzCore
import UIKit

extension Posture {
  /// The posture a trait collection is in: landscape exactly when the vertical size class is
  /// compact, which is a phone on its side and never an iPad. Both hosts ask this one question,
  /// so the extension and the try-it keyboard cannot disagree about which way up they are.
  public init(_ traits: UITraitCollection) {
    self = traits.verticalSizeClass == .compact ? .landscape : .portrait
  }
}

/// Draws the keys and the candidate bar, and reports where a touch landed.
///
/// It reports the raw point rather than the key, because the point is what the matcher
/// needs; the key comes along only so the controller can tell a letter from a command
/// without hit-testing twice.
final class KeyboardView: UIView {
  private(set) var geometry: KeyboardGeometry?
  private var keyViews: [KeyID: UIView] = [:]
  private var shift: ShiftState = .off

  /// Whether letters are drawn as capitals. Both shifted states say yes; the glyph on
  /// the shift cap is what tells them apart.
  private var isShifted: Bool { shift != .off }

  /// What the field asked its return key to be.
  private var returnKey: DocumentTraits.ReturnKey = .newline

  /// Whether the action return key is greyed out. See `KeyboardController.returnKeyIsDimmed`.
  private var returnKeyIsDimmed = false

  /// A field that asked for `Go`, `Search`, `Send` and the rest gets stock's blue return
  /// key; a field that said nothing gets the grey one with the ↵ glyph; and an action key
  /// that has nothing to submit yet gets greyed out.
  private var returnAppearance: ReturnKeyAppearance {
    guard returnKey.isAction else { return .plain }
    return returnKeyIsDimmed ? .dimmedAction : .action
  }

  /// How the return key is drawn. Three states rather than two booleans, because a plain
  /// `↵` key is never dimmed and a pair of flags would let it be.
  enum ReturnKeyAppearance {
    case plain
    case action
    case dimmedAction
  }

  var onKey: ((Key, CGPoint) -> Void)?
  var onBubble: ((BubbleSlot, String) -> Void)?
  /// A tap on the offer to replace the selected text.
  var onReplacement: ((String) -> Void)?
  /// The strip's Stop control, or its Dismiss on a failure: both are `DictationClient.stopDictation`,
  /// which stops a dictation in progress and clears a failed one. A hold of the return key is the
  /// other way to stop (SPEC.md A.112).
  var onDictationStop: (() -> Void)?

  /// The strip's Pause or Resume control; `true` asks to pause. Wired to `DictationClient.setPaused`.
  var onDictationPause: ((Bool) -> Void)?

  /// Turn Off Microphone, from a tap on the mic mark: ends any dictation with it, in one tap
  /// (SPEC.md A.100, A.112). Wired to `DictationClient.turnOffMicrophone`.
  var onTurnOffMicrophone: (() -> Void)?

  /// What the strip shows about dictation (SPEC.md A.100, A.112). A dictation takes the strip: what
  /// it is doing, then its own controls, each labelled. The microphone is a small mark at the
  /// trailing edge whether or not a dictation is up, and a tap there is Turn Off Microphone (A.93:
  /// the mic mark is orthogonal to the strip).
  var dictation = DictationStatus(microphone: .off) {
    didSet {
      guard dictation != oldValue else { return }
      updateBar()
      setNeedsLayout()
    }
  }

  var barContent: BarContent = .candidates(.empty) {
    didSet {
      guard barContent != oldValue else { return }
      updateBar()
      setNeedsLayout()
    }
  }

  /// The words the strip is offering, which is none of them while it is offering a paste.
  private var candidates: CandidateBar {
    guard case .candidates(let bar) = barContent else { return .empty }
    return bar
  }

  /// A short-lived line drawn across the whole strip in place of everything else, when a
  /// hold could not start a dictation and there is no app screen to say why.
  ///
  /// **It is separate from `barContent` on purpose, and this is the design decision worth
  /// reading.** `barContent` is the output of `BarRule` — a pure function of the typing and
  /// the clipboard — and `recomputeBarContent()` is the one place that runs. A notice is none
  /// of those things: it is an ephemeral answer to a failed hold, with its own timer, and
  /// putting it inside `BarContent` would make it a value the rule never produces and the next
  /// recompute would erase. So it lives here, and the strip draws the notice when there is one
  /// and the `barContent` otherwise — one thing at a time, decided in `updateBar`.
  private var barNotice: String? {
    didSet {
      guard barNotice != oldValue else { return }
      updateBar()
      setNeedsLayout()
    }
  }

  /// How long a dictation notice stays up before the strip goes back to what it was carrying.
  /// A property, like the hold delays, so a test does not wait it out in wall-clock time.
  var dictationNoticeDuration: TimeInterval = 3
  private var dictationNoticeTimer: Timer?

  private let barStack = UIStackView()
  private var bubbleLabels: [UILabel] = []
  private var dividers: [UIView] = []

  /// The weight the middle slot's word is set in while a boundary is going to take it,
  /// against `barFont` the rest of the time.
  ///
  /// **It is the decision drawn, not a decoration on the best guess**: the word is set in
  /// this weight when `CandidateBar.takes` is `.primary` and at no other time, and `takes`
  /// is the field the controller commits from, so the emphasised bubble and the committed
  /// word are one value (I12). Stock draws the same fact as a pill behind the slot (A.86),
  /// and this keyboard did the same in 0.0.44. The pill did not fit the strip, so the type
  /// carries the state instead.
  /// Semibold rather than italic or underline, because an underline is a third rule on a strip
  /// made of two and reads as a link, and SF's italic at 17pt on this grey is faint; it is
  /// the weight iOS sets the chosen segment of a segmented control in, which is the
  /// reading wanted here. The rules stay drawn: they went with the pill because the pill's
  /// edges did their job, and a weight has no edges. SPEC.md section 6.1.
  static let barFont = UIFont.systemFont(ofSize: 17)
  static let takenFont = UIFont.systemFont(ofSize: 17, weight: .semibold)

  /// The one offer drawn when the strip is about a selection, across the whole strip,
  /// with a rule near each end and nothing else: stock's third strip shape (A.86). The
  /// rules stood 30pt in from each edge on a 430pt phone, the one width measured.
  private let replacementLabel = UILabel()
  private var endRules: [UIView] = []
  private static let endRuleInset: CGFloat = 30

  /// The label a dictation notice is drawn in: one line across the strip, dimmer than a word
  /// because it is a message and not something to tap. It shrinks to fit rather than truncate,
  /// so the whole sentence is legible on the narrowest phone.
  private let noticeLabel = UILabel()

  /// The dictation strip, drawn over everything while there is a dictation: what it is doing
  /// (`dictationLabel`, the model's `dictationSummary`), then its controls as labelled words —
  /// Pause or Resume, and Stop, or Dismiss on a failure — and the mic mark, which is the
  /// microphone's and not the dictation's (SPEC.md A.112). Its own views rather than a reuse of
  /// `noticeLabel` because it is persistent, interactive and coloured. None of them takes touches;
  /// the one touch layer resolves a point through `dictationStripLayout`, the same frames the views
  /// are laid out in, so a control cannot be drawn in one place and answer in another.
  private let dictationBar = UIView()
  private let dictationLabel = UILabel()
  private let dictationPauseLabel = UILabel()
  private let dictationPrimaryLabel = UILabel()
  /// The face the strip's words and controls are set in, named once so the layout's measurement and
  /// the labels cannot drift apart.
  private static let dictationFont = UIFont.systemFont(ofSize: 15, weight: .medium)
  /// The room either side of a control's word that a tap on it still lands in.
  private static let dictationControlPadding: CGFloat = 10
  /// The recording colour, iOS's own language for "audio is being captured", so the transcribing
  /// state is read the way every record button is.
  private static let dictationTranscribingColor = UIColor.systemRed

  /// The small mic mark drawn at the trailing edge while the app holds the microphone. It sits over the strip's trailing margin so the three bubbles
  /// stay readable and usable; a tap on it turns the microphone off. It replaced the full-width
  /// orange "Listening" banner in 0.0.78 (SPEC.md A.93): the banner read as a second alarm beside
  /// the red transcribing one, and the mic-open indicator was meant to be small and not
  /// obstruct the suggestions. It is `mic.fill`, the glyph the return-key mark and both reference
  /// keyboards use, in a calm colour and never the recording red or any orange. It breathes while
  /// words are being written, as the voice keyboard's mic does (`MicrophoneImageView`, A.102).
  private let micMark = MicrophoneImageView()
  /// The calm tint the mic mark is drawn in — the ordinary bar text colour, so it reads as a quiet
  /// status glyph and not as an alarm. Its whole point is that it is not the recording colour.
  private static var dictationMicMarkColor: UIColor { barTextColor }
  /// How wide a strip of the trailing edge stops the microphone when the mic mark is showing. Wider
  /// than the glyph so it is comfortably tappable, and taken from the right of the runner-up bubble
  /// (the least-used slot, whose title is centred and does not reach this far), so the bubbles keep
  /// their taps. SPEC.md A.93.
  private static let micMarkHitWidth: CGFloat = 44

  /// The rule that decides whether the strip carries words or a paste offer.
  ///
  /// **The view does not know the rule and must not learn it.** `BarRule` holds it, and the
  /// clipboard sits behind `Clipboard` so nothing here touches `UIPasteboard`. It is a deep
  /// module, so the logic can change later without changing the wiring between the keys and the
  /// clipboard.
  ///
  /// Settable so that a test can put the keyboard in either clipboard state without touching
  /// the machine's own pasteboard, which is shared with everything else running.
  var barRule = BarRule()

  /// The typing state the strip was last computed from.
  ///
  /// **The poll below re-runs the rule on this and never reaches for a controller, and that
  /// is the invariant to keep while tidying.** A tick means the clipboard may have moved;
  /// nothing about the typing can have changed without the controller saying so, and a tick
  /// that went and asked would be inventing an answer to a question nobody had asked. The
  /// view holding a snapshot is what makes a tick unable to do that.
  private var lastTypingState: TypingState?

  /// The clipboard's change count as it stood when the strip was last computed.
  private var clipboardChangeCountAtLastRule: Int?

  /// The timer that asks whether the clipboard has moved, alive only while on screen.
  private var clipboardWatch: Timer?

  /// How often the clipboard is asked whether it has changed, while the keyboard is up.
  ///
  /// **A choice, not a measurement.** A `changeCount` read is a property access and A.49
  /// measured no consent alert for it across seven presentations, so the cost is small; half
  /// a second is under the point at which the strip visibly lags a copy. Nothing was
  /// measured that says 0.5 is better than 0.3 or 1.0.
  static let clipboardPollInterval: TimeInterval = 0.5

  /// The system's own paste button, and it has to be the system's own.
  ///
  /// Measured 2026-09-07, SPEC.md Appendix A.48, in one build in Contacts' search field
  /// with "Paste from Other Apps" at its default of Ask: reading
  /// `UIPasteboard.general.string` from this keyboard raised iOS's modal alert, whose
  /// default button is **Don't Allow Paste**, and declining returned `nil`. A
  /// `UIPasteControl` in the same build and the same field pasted with no alert and no
  /// banner. The difference is not a permission — it is that a tap on a control iOS
  /// supplied is the user intent iOS is looking for, and a cap this project draws is not.
  ///
  /// So this is the one part of the keyboard that is not drawn here.
  ///
  /// **It is rebuilt on an appearance change rather than recoloured, because its colours
  /// cannot be changed after it is made.** `UIPasteControl.Configuration` is taken at
  /// `init` and the control exposes no configuration afterwards, and — measured 2026-09-07
  /// in the extension in Settings' search field — a dynamic `UIColor` handed to it is
  /// resolved once and never again: the capsule read `#FFFFFF` in dark appearance, where a
  /// letter cap beside it read `#3D3D3D`, so it was a white lozenge among grey caps. It had
  /// been that way since 0.0.23. The colours are therefore resolved explicitly against this
  /// view's traits and the whole control is replaced when those change.
  ///
  /// **And it is `capColor` rather than `capMaterial`, which is the second half of the same
  /// defect.** Every other cap is painted with a wash that composites over whatever the
  /// keyboard material is showing; the control paints over a backdrop of its own, so the
  /// wash landed on the wrong thing — handed the dark material it drew `#DCDCDC`, measured
  /// the same way. `capColor` is the colour that wash composites to, and it is kept for
  /// exactly this: the places with nothing underneath to wash over.
  /// **Built configured, so that an unconfigured one is never on screen.** This was
  /// `UIPasteControl()` with the configured one arriving on the first appearance change,
  /// and the appearance change is the thing that does not happen: measured 2026-09-07 in
  /// the extension in Settings' search field, a fresh presentation drew iOS's own blue
  /// rectangle instead of the grey capsule and stayed that way, because nothing had asked
  /// for a rebuild yet. `lazy` rather than eager only because `makePasteControl()` reads
  /// this view's traits.
  private lazy var pasteControl: UIPasteControl = makePasteControl()
  private var pasteControlStyle: UIUserInterfaceStyle = .unspecified
  private weak var pasteTarget: UIResponder?

  /// The offer as a person sees it: the clipboard glyph and a word, drawn by us.
  ///
  /// **This exists because `UIPasteControl` cannot be drawn the way the strip needs it**,
  /// and the control above is masked away behind it. A label rather than a button for the
  /// same reason the bubbles are labels: no interaction of its own, so there is one answer
  /// to what a point in the strip means.
  private lazy var pasteLabel: UILabel = {
    let label = UILabel()
    label.font = .systemFont(ofSize: 17)
    label.textColor = Self.keyTextColor
    label.textAlignment = .center
    label.isUserInteractionEnabled = false
    label.isHidden = true
    // One line, and a preview longer than the strip is cut with an ellipsis rather than
    // shrunk: a preview at four point sizes down the strip is not a preview.
    label.lineBreakMode = .byTruncatingTail
    return label
  }()

  /// Centres the offer in the bar, whose height is the posture's; `layOutBar` keeps it there.
  private lazy var pasteLabelCenterY = pasteLabel.centerYAnchor.constraint(
    equalTo: topAnchor, constant: StockMetrics.suggestionBarHeight / 2)

  /// The buzz under a key press, which decides for itself whether to happen. `lazy`
  /// because a feedback generator is attached to a view and this is that view.
  private lazy var feedback = KeyPressFeedback(view: self)

  /// Configured to be invisible, because what a person sees is `pasteLabel` and this is
  /// only the thing that takes the tap.
  ///
  /// **A `UIPasteControl` is drawn by another process and always paints a fill**, so there
  /// was no configuration that gave the plain look the strip needs. Both ways of asking for no
  /// fill were measured on 2026-09-07, in the container app and again in Messages:
  /// `.clear` drew an opaque black rounded rectangle, and `UIColor(white: 1, alpha: 0)`
  /// drew `#959595`, which is neither the colour asked for nor the plate behind it. A
  /// translucent `capMaterial` drew the same `#959595`, so alpha reaches nothing.
  /// `compositingFilter` reaches nothing either, on the control's own layer or on a
  /// wrapper. The nearest thing left was a fill matched to what sits behind the control,
  /// which is `pasteControlFill` and shipped that way in 0.0.30; A.61 measured it reading
  /// exactly the host backdrop in both appearances, and it is still a rectangle you can
  /// find. That is what the mask below replaces.
  ///
  /// **What does reach it is a clip**, which is the one part of our drawing the render
  /// server applies to another process's content, measured the same evening. So the
  /// control is masked away to nothing and `pasteLabel` draws the glyph and the word
  /// ourselves at full label colour: solid colour rather than secondary, no capsule, and text
  /// rather than a key, with the clipboard glyph kept.
  ///
  /// **The control keeps the tap and nothing we draw may take it.** A.48 measured that a
  /// paste through `UIPasteControl` raises no alert, and that is a property of the system
  /// control being pressed rather than of the paste itself. `pasteLabel` has no
  /// interaction, `hitTest(_:with:)` routes the strip's points to this control while the
  /// offer is up, and the control is pinned to the label's own frame so that everything
  /// that looks pressable is pressable.
  ///
  /// **Whether masking a system control away is acceptable at review is a question for
  /// whoever submits, and it is ours to raise, not to settle in advance.** What
  /// is done here: the control is present, enabled, unmodified and under the finger; only
  /// its own drawing is clipped, and a label of ours stands where it would have drawn.
  /// Nothing about the paste path changes. The question was parked on 2026-09-07 and not
  /// settled until 2026-09-08.
  ///
  /// **The mask costs the silent paste, and that cost was accepted.** A.59 measured that a
  /// control iOS cannot see raises "Do you want to allow this?" on the first paste in each
  /// host. It was removed on that measurement and restored once the trade was stated: the
  /// alert is the price of the mask. So the alert is deliberate, and the container
  /// app's Paste from Other Apps row is the only place a person is told how to stop it.
  ///
  /// `displayMode`, `cornerStyle` and the two colours are still set, so that a build with
  /// the mask removed for a measurement draws something sane rather than iOS's blue
  /// rectangle. **`pasteControlFill` is therefore set and never seen**, and it is kept
  /// rather than deleted because it is the answer to the question this control raises the
  /// moment anybody removes the mask again: A.61 is the measurement, not a preference, and
  /// re-taking it costs a build and two hosts. The iOS 26.5 SDK header gives the configuration six properties and no more,
  /// which is also why the label cannot name the app the text came from and why the preview
  /// text has to be ours.
  private func makePasteControl() -> UIPasteControl {
    let configuration = UIPasteControl.Configuration()
    configuration.displayMode = .iconAndLabel
    // A key's corner rather than a capsule.
    configuration.cornerStyle = .fixed
    configuration.cornerRadius = StockMetrics.capCornerRadius
    configuration.baseBackgroundColor =
      Self.pasteControlFill.resolvedColor(with: traitCollection)
    configuration.baseForegroundColor = Self.keyTextColor.resolvedColor(with: traitCollection)
    let control = UIPasteControl(configuration: configuration)
    control.isHidden = true
    control.target = pasteTarget
    // An empty mask draws none of it. A layer mask is a clip and a clip is the one thing
    // of ours that reaches another process's content; it does not touch hit testing, so
    // the control still takes every press aimed at it.
    control.layer.mask = CAShapeLayer()
    // Recorded here rather than at the call site, so the control and the appearance its
    // colours were resolved for cannot be set separately and disagree.
    pasteControlStyle = traitCollection.userInterfaceStyle
    return control
  }

  /// Replaces the paste control when the appearance it was built for is no longer the one
  /// on screen. A no-op the rest of the time, which is nearly always.
  ///
  /// **Driven by the trait change itself and not by whatever else happens to run**, which
  /// is the other half of the defect above: this used to be called from `updateBar()`, so
  /// an appearance change while the strip's contents stood still reached nothing.
  private func refreshPasteControlForAppearance() {
    let style = traitCollection.userInterfaceStyle
    guard style != pasteControlStyle else { return }
    let wasHidden = pasteControl.isHidden
    pasteControl.removeFromSuperview()
    pasteLabel.removeFromSuperview()
    pasteControl = makePasteControl()
    pasteControl.isHidden = wasHidden
    placePasteControl()
    // The label's own colour is dynamic and follows on its own; the glyph is an image
    // tinted with a colour resolved for one appearance, so it has to be drawn again.
    updatePasteLabel()
  }

  /// What turns a held delete key into more than one delete (`KeyRepeat`, shared with the voice
  /// keyboard's delete). Held here rather than in the controller because the hold is a property of
  /// the touch, and the touch is this view's; the controller sees the same single delete it always
  /// saw, just more of them. A test shortens its `delay` and `interval`.
  let deleteRepeat = KeyRepeat()

  /// An invisible control over the cap beside `123`, for a host that can wire
  /// `handleInputModeList(from:with:)` to it. See `wireInputModeKey(to:action:)`.
  private let inputModeControl = UIControl()

  /// The space bar hold that turns the keyboard into a trackpad for the insertion point.
  ///
  /// **It lives here for the same reason the delete repeat does**: a hold is a property
  /// of a touch, and touches are this view's. The controller is told what came of it —
  /// so many characters, forward or back — and knows nothing about fingers. Stock's
  /// gesture and its measurements are in SPEC.md Appendix A.40.
  private var hold: Hold?

  /// **One finger held on one key, and the key decides what the hold does.** The space bar's
  /// trackpad and the return key's dictation are the same gesture — a finger held past a delay,
  /// cancelled if it drifts first, swallowing the lift once it has taken — with different
  /// outcomes, so they are one machine and not two beside each other. `AGENTS.md`: a second set
  /// of hold functions beside the first is the shape this replaces. (The delete key's repeat is
  /// a different thing — a timer that fires while the key is down, not an outcome the lift
  /// commits — and stays its own mechanism below.)
  private struct Hold {
    /// The finger this hold belongs to, so a second finger elsewhere neither arms it nor
    /// cancels it.
    let touch: ObjectIdentifier
    /// Where that finger went down, which is what the slop is measured from.
    let origin: CGPoint
    /// What a hold on the landed key does. The key decides it the moment the finger lands, and
    /// it does not change while the finger is down.
    let kind: Kind
    /// Runs until the hold arms; invalidated if the finger lifts or drifts first, and `nil`
    /// once it has armed.
    var timer: Timer?
    /// The live state once the delay has elapsed. **Its presence is what "armed" means**, so
    /// there is no separate flag to disagree with it — the arrangement the trackpad had, now
    /// shared by every kind of hold.
    var live: Live?

    /// The outcome a key's hold produces, chosen at landing.
    ///
    /// **The alternates carry their offer and their key with them**, because both are read at
    /// landing — the offer decides that there is a hold at all, and the key is where the card
    /// is drawn — and neither changes while the finger is down. Carrying them here means the
    /// arm does not have to hit-test the finger's position a second time to find what it
    /// already resolved.
    enum Kind: Equatable {
      case cursor
      case dictation
      case alternates(KeyAlternates.Offer, Key)

      /// Whether a finger that drifts past the slop before the hold arms cancels it.
      ///
      /// **Only the cursor hold, and the reason is what the drift would otherwise become.** On
      /// the space bar a finger that moves before the delay is starting a drag, not holding
      /// still, so it must fall back to an ordinary space rather than arm a trackpad mid-motion.
      /// The dictation and alternates holds have no such second meaning: a thumb resting on the
      /// return key to open dictation, or on a letter to reach its accents, wobbles, and there
      /// is nothing else that wobble could be — cancelling on it just makes the hold fail to
      /// open, which is the 0.0.58 defect: holds did not open reliably.
      /// Stock brings the accent card up through a wobble too. So the drift gate is the
      /// trackpad's alone.
      var cancelsOnPreArmDrift: Bool {
        if case .cursor = self { return true }
        return false
      }
    }

    /// The running outcome of an armed hold, one case per `Kind`.
    ///
    /// The alternates case carries nothing: the card is the live state, and it is the view's
    /// property rather than the hold's, because a redraw or a trait change has to reach it and
    /// those do not carry the hold. So `.alternates` here is only the marker that the card is
    /// up, the same role `.dictation` plays.
    enum Live {
      case cursor(CursorTrackpad)
      case dictation
      case alternates
    }
  }

  /// Whether the keyboard is a trackpad right now.
  private var isTrackingCursor: Bool {
    if case .cursor = hold?.live { return true }
    return false
  }

  // MARK: - The dictation hold

  /// Which key a hold on starts and stops a dictation.
  ///
  /// **This constant is the whole of what the keyboard knows about the trigger, and
  /// changing the key is changing this line.** Choosing another key would stay internal to
  /// the UI part of the keyboard. The hold below is this view's, like the space bar's and the
  /// delete key's; what a hold *means* is `onDictationHold`, and the dictation itself is
  /// `DictationClient`, which never learns which key fired it. SPEC.md A.91.
  ///
  /// Not the space bar, whose hold is the trackpad, and not the globe, whose long press is
  /// iOS's own keyboard list.
  static let dictationHoldRole: KeyRole = .newline

  /// Called when the trigger key has been held long enough. The controller wires it to
  /// `DictationClient.toggle()`; a view with nothing wired here has a return key that
  /// simply returns, however long it is held.
  var onDictationHold: (() -> Void)?

  /// Whether the trial is on, asked at each landing so that the switch in the app takes
  /// effect on the next hold rather than the next process. A property so a test can turn
  /// it on without a shared container.
  var isDictationEnabled: () -> Bool = { SharedSettings.dictationTrial }

  /// Called with the characters the caret should move by, forward for a positive number.
  /// Both hosts wire this to `KeyboardController.moveCursor(byCharacterOffset:)`.
  var onCursorMove: ((Int) -> Void)?

  /// Called with the character a long-press on a letter key settled on — the base letter if
  /// the finger never left the cell it started in, an accent otherwise. Both hosts wire this
  /// to `KeyboardController.insertAlternate(_:)`. The character is already in the case it was
  /// drawn in, because the offer was looked up under the shift the key stood at. SPEC.md A.72.
  var onAlternate: ((Character) -> Void)?

  // MARK: - The stroke

  /// A finger that landed on a letter and may be swiping a word.
  ///
  /// **A press until it travels, and then a stroke until it lifts.** Going live takes the press's
  /// preview, highlight, and hold away, and a hold that arms takes the stroke away, so one finger
  /// is never both. SPEC.md A.103.
  private struct Swipe {
    let touch: ObjectIdentifier
    var stroke: Stroke
    var isLive = false
  }

  private var swipe: Swipe?

  /// The line drawn behind a live stroke.
  private let swipeTrail = SwipeTrail()

  /// Called with a finished stroke, and answers whether it was read as a word. Both hosts wire
  /// this to `KeyboardController.handle(_:)`.
  var onStroke: ((Stroke) -> Bool)?

  /// Whether swiping is on, asked as each finger lands so that the app's switch takes effect on
  /// the next one. A property so a test can turn it on without a shared container.
  var isSwipeEnabled: () -> Bool = { SharedSettings.swipeTyping }

  /// Whether the field and the plane take strokes, from the controller. See `apply(_:)`.
  private var readsStrokes = false

  /// The alternates card, while a long-press on a letter key has one up. **It is the view's
  /// and not the hold's** because a redraw or an appearance change has to reach it and neither
  /// carries the hold; the hold's `.alternates` live case is only the marker that this is
  /// present. `nil` whenever no card is up, so a card that outlived its hold is not a state
  /// this can be in.
  private var alternatesCard: AlternatesCard?

  /// How long the space bar has to be held, and how far the finger may drift while it is
  /// held. Properties rather than constants for the same reason the delete repeat's are:
  /// a test that waits out the real delay measures the machine it runs on.
  var cursorHoldDelay: TimeInterval = StockMetrics.cursorHoldDelay
  var cursorHoldSlop: CGFloat = StockMetrics.cursorHoldSlop

  /// The key previews currently on screen, one per finger.
  ///
  /// **One shared label was correct only because of a bug.** Until 0.0.6 this view had
  /// `isMultipleTouchEnabled` false, so UIKit delivered one finger and discarded the rest
  /// and there was never a second preview to draw. Turning multi-touch on removed that
  /// accidental guarantee and left the single label behind: the second finger down
  /// retargeted the first finger's preview instead of adding one, and the first finger
  /// lifting hid it while the second was still down. Reported on 0.0.7 as the preview
  /// "still not reliably showing when a tap matches a key".
  ///
  /// A preview belongs to a finger, so it is keyed by one. Part of what makes the
  /// keyboard read as stock, so it is a requirement rather than a flourish.
  /// See SPEC.md section 4.
  private var previews: [ObjectIdentifier: KeyPreview] = [:]

  /// Previews that have been used and are waiting to be used again, so that typing does
  /// not allocate a view per keystroke.
  private var sparePreviews: [KeyPreview] = []

  override init(frame: CGRect) {
    super.init(frame: frame)
    setUpBar()
    setUpPreview()
    // Without this UIKit hands this view the first finger of a multi-touch sequence and
    // discards every other one, which at typing speed is most of them. See `touchesBegan`.
    isMultipleTouchEnabled = true
    // The plate has to be drawn for the plate to be touchable. See `touchableFill`.
    backgroundColor = Self.touchableFill
    // Inert until a host asks for it. A control with no targets would still swallow the
    // touch, and the container app's try-it keyboard has no input modes to list.
    inputModeControl.isUserInteractionEnabled = false
    addSubview(inputModeControl)
    // The paste control cannot be recoloured after it is made, so a change of appearance
    // is a change of control. Everything else in this view is painted with dynamic colours
    // and needs nothing here.
    registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: KeyboardView, _) in
      view.refreshPasteControlForAppearance()
    }
  }

  /// Hands the cap beside `123` to a `UIInputViewController`.
  ///
  /// The keyboard list on a long press is not something a keyboard can draw for itself:
  /// `handleInputModeList(from:with:)` is the only route, and it wants a `UIControl` and
  /// the touch event that UIKit hands a control — neither of which a plate that
  /// hit-tests its own touches can supply. So the cap gets an invisible control on top of
  /// it, and the host puts that selector on it. The same selector also handles the short
  /// tap, which is why the extension no longer calls `advanceToNextInputMode()` itself.
  ///
  /// **It is the same wiring whether the cap is the globe or the emoji face**, because it
  /// is the same key underneath: `InputModeKey` says which glyph, and there is no public
  /// API that would let the emoji one do anything different.
  func wireInputModeKey(to target: Any, action: Selector) {
    inputModeControl.addTarget(target, action: action, for: .allTouchEvents)
    inputModeControl.addTarget(self, action: #selector(inputModeTouchDown), for: .touchDown)
    inputModeControl.addTarget(
      self, action: #selector(inputModeTouchUp),
      for: [.touchUpInside, .touchUpOutside, .touchCancel],
    )
    inputModeControl.isUserInteractionEnabled = true
  }

  @objc private func inputModeTouchDown() {
    inputModeCap?.fill = .color(Self.pressedKeyColor)
  }

  @objc private func inputModeTouchUp() {
    inputModeCap?.fill = .resting
  }

  private var inputModeCap: KeyCap? { cap(for: .nextKeyboard) }

  // MARK: - Emoji

  /// The panel, or a search's strip, while either is up. They are made when the controller puts
  /// them up and dropped when it takes them down: a grid of two thousand pictures is not something
  /// to hold while somebody types.
  private var emojiPanel: EmojiPanel?
  private var emojiStrip: EmojiSearchStrip?
  private weak var emojiController: KeyboardController?

  /// What the panel and the search do, which is all the controller's.
  func wireEmoji(to controller: KeyboardController) {
    emojiController = controller
  }

  /// What a panel or a search is drawn over, which is what is not drawn under it.
  private var areKeysCovered: Bool { emojiPanel != nil }
  private var isStripCovered: Bool { emojiPanel != nil || emojiStrip != nil }

  private func show(_ face: KeyboardFace) {
    let wasCovered = isStripCovered
    switch face {
    case .keys:
      dropEmojiPanel()
      dropEmojiStrip()
    case .emoji(let board):
      dropEmojiStrip()
      let panelMetrics = EmojiPanelMetrics(metrics)
      if emojiPanel?.isShowing(board, panelMetrics) != true {
        dropEmojiPanel()
        emojiPanel = makeEmojiPanel(board, panelMetrics)
      }
    case .emojiSearch(let search):
      dropEmojiPanel()
      let stripMetrics = EmojiPanelMetrics(metrics)
      if emojiStrip?.metrics != stripMetrics { dropEmojiStrip() }
      let strip = emojiStrip ?? makeEmojiStrip(stripMetrics)
      emojiStrip = strip
      strip.show(search)
    }
    for cap in keyViews.values { cap.isHidden = areKeysCovered }
    if wasCovered || isStripCovered { updateBar() }
    setNeedsLayout()
  }

  private func makeEmojiPanel(_ board: EmojiBoard, _ metrics: EmojiPanelMetrics) -> EmojiPanel {
    let panel = EmojiPanel(board: board, metrics: metrics)
    panel.onTouchDown = { [weak self] in self?.feedback.keyWentDown() }
    panel.onEmoji = { [weak self] in self?.emojiController?.insertEmoji($0) }
    panel.onTone = { [weak self] in self?.emojiController?.insertEmoji($0, choosingToneFor: $1) }
    panel.onSearch = { [weak self] in self?.emojiController?.searchEmoji() }
    panel.onLetters = { [weak self] in self?.emojiController?.closeEmoji() }
    panel.onDelete = { [weak self] in self?.emojiController?.deleteBackward() }
    addSubview(panel)
    return panel
  }

  private func makeEmojiStrip(_ metrics: EmojiPanelMetrics) -> EmojiSearchStrip {
    let strip = EmojiSearchStrip(metrics: metrics)
    strip.onTouchDown = { [weak self] in self?.feedback.keyWentDown() }
    strip.onEmoji = { [weak self] in self?.emojiController?.insertEmoji($0) }
    strip.onClose = { [weak self] in self?.emojiController?.openEmoji() }
    addSubview(strip)
    return strip
  }

  private func dropEmojiPanel() {
    emojiPanel?.removeFromSuperview()
    emojiPanel = nil
  }

  private func dropEmojiStrip() {
    emojiStrip?.removeFromSuperview()
    emojiStrip = nil
  }

  /// How much of the strip a panel or a search may draw in. A dictation being typed has all of it
  /// and a microphone that is on has its end, on these as on the keys (SPEC.md A.93).
  private var emojiStripWidth: CGFloat {
    if dictation.showsDictation { return 0 }
    return bounds.width - (dictation.canTurnOffMicrophone ? Self.micMarkHitWidth : 0)
  }

  private func layOutEmoji(_ metrics: KeyboardMetrics) {
    emojiPanel?.frame = bounds
    emojiPanel?.searchWidth = emojiStripWidth
    emojiStrip?.frame = CGRect(x: 0, y: 0, width: emojiStripWidth, height: metrics.stripHeight)
    emojiStrip?.isHidden = emojiStripWidth == 0
  }

  /// The panel's or the search's own view for a point on it, or `nil` for one that is this view's.
  private func emojiHit(at point: CGPoint, with event: UIEvent?) -> UIView? {
    if let geometry, point.y < geometry.metrics.stripHeight, point.x >= emojiStripWidth { return nil }
    for view in [emojiPanel, emojiStrip] as [UIView?] {
      guard let view, !view.isHidden, view.frame.contains(point) else { continue }
      return view.hitTest(convert(point, to: view), with: event) ?? view
    }
    return nil
  }

  var emojiPanelForTesting: EmojiPanel? { emojiPanel }
  var emojiStripForTesting: EmojiSearchStrip? { emojiStrip }

  private func setFill(_ fill: KeyCap.Fill, on key: Key) {
    (keyViews[key.id] as? KeyCap)?.fill = fill
  }

  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  // MARK: - Layout

  /// Redraws from a controller's current state. Both hosts — the keyboard extension and
  /// the container app's try-it surface — call exactly this, so neither can drift from
  /// the other in how it renders the same state.
  ///
  /// **The staleness test compares the whole geometry, not a list of the parts of it that
  /// were thought to matter.** It used to name width, plane and the input-mode key, and a
  /// keyboard that learned which kind of field it was in after it had already been built
  /// went on drawing the row it started with: the controller rebuilt its geometry, the
  /// view compared three properties that had not changed, and the two disagreed about what
  /// was on screen. The two things beside it are not geometry — what the return key says,
  /// and whether it is dimmed — so they are still named here, and there is nowhere else a
  /// layout fact could hide. SPEC.md Appendix A.39.
  func apply(_ controller: KeyboardController) {
    let keys = controller.keysOnScreen
    if geometry != keys.geometry
      || returnKey != keys.traits.returnKey
      || returnKeyIsDimmed != keys.returnKeyIsDimmed
    {
      returnKeyIsDimmed = keys.returnKeyIsDimmed
      configure(geometry: keys.geometry, shift: keys.shift, returnKey: keys.traits.returnKey)
    } else {
      setShift(keys.shift)
    }
    show(controller.face)
    readsStrokes = controller.readsStrokes
    lastTypingState = controller.typingState
    // A real interaction supersedes a transient notice: the moment the controller changes —
    // a keystroke, a document change, a fresh presentation — the strip goes back to carrying
    // what the typing says, rather than a notice from an earlier failed hold lingering over it.
    clearDictationNotice()
    recomputeBarContent()
  }

  // MARK: - Watching the clipboard

  /// Runs the strip's rule, and records the clipboard count the answer was reached with.
  ///
  /// **The one place the rule is run**, so the count the poll compares against cannot drift
  /// from the answer on screen.
  /// Shows a short-lived line on the strip when a hold could not start a dictation. Called by
  /// the controller with the reason `DictationClient.toggle()` gave back.
  ///
  /// **This is the whole of "a hold is never silent" for the case the app cannot cover.** With
  /// Full Access off the hold cannot open the app, so the app's own screen — which says why a
  /// start is blocked in every other case — never appears; the keyboard says it here instead.
  /// The line clears itself after `dictationNoticeDuration`, and any real interaction clears it
  /// sooner, because `apply(_:)` does. SPEC.md A.91.
  func showDictationNotice(for block: DictationClient.StartBlock) {
    barNotice = Self.noticeText(for: block)
    dictationNoticeTimer?.invalidate()
    dictationNoticeTimer = schedule(after: dictationNoticeDuration, repeats: false) {
      [weak self] in self?.clearDictationNotice()
    }
  }

  private func clearDictationNotice() {
    dictationNoticeTimer?.invalidate()
    dictationNoticeTimer = nil
    barNotice = nil
  }

  /// The one line drawn for each reason a hold cannot start. Its audience is the public and it
  /// follows Apple's guidance: an action ("Turn on"), the setting named as iOS names it ("Full
  /// Access"), and no more words than that. AGENTS.md, "Who the app's text is written for". The
  /// app's own screen says the same thing at more length as `blocked(.fullAccessOff)`; this is
  /// the strip's width of it.
  private static func noticeText(for block: DictationClient.StartBlock) -> String {
    switch block {
    case .fullAccessOff: return "Turn on Full Access to dictate"
    }
  }

  private func recomputeBarContent() {
    guard let lastTypingState else { return }
    // Not read at all when nothing about the clipboard could change the answer, so that
    // switching the Paste button off means this keyboard stops touching `UIPasteboard`
    // rather than merely stops drawing a button.
    clipboardChangeCountAtLastRule =
      barRule.watchesTheClipboard(for: lastTypingState) ? barRule.clipboardChangeCount : nil
    barContent = barRule.content(for: lastTypingState)
  }

  /// Asks whether the clipboard has moved since the strip was last decided, and re-decides
  /// if it has.
  ///
  /// **A changed count means ask again and nothing more.** A.49 measured the number moving
  /// across a shutdown and boot with the contents unchanged, so it is a trigger and not a
  /// fact about a person copying; `BarRule` still asks `hasText`.
  ///
  /// Not private so that a test can tick it without waiting half a second of wall clock.
  func clipboardMayHaveChanged() {
    // Asked every tick rather than once when the timer started, so turning the Paste
    // button off in the app silences the poll without waiting for a re-presentation, and
    // so the latch silences it the moment the first key goes down.
    guard let lastTypingState, barRule.watchesTheClipboard(for: lastTypingState) else {
      return
    }
    guard barRule.clipboardChangeCount != clipboardChangeCountAtLastRule else { return }
    recomputeBarContent()
  }

  /// **The strip is a snapshot without this, and that was the defect.**
  ///
  /// `BarRule` is asked only from `apply(_:)`, which runs when the controller changes — a
  /// keystroke, a document change, a presentation. Copy something with the keyboard already
  /// on screen and nothing in the project notices: measured 2026-09-07 in Reminders' search
  /// field and in the container app's own try-it field, text put on the pasteboard with the
  /// keyboard up and no offer appearing until a keystroke forced the rule to run. The same
  /// afternoon, it was reported as not reliably working.
  ///
  /// **A notification is not available and a poll is what is left.** A.49 measured
  /// `UIPasteboard.changedNotification` firing zero times in an extension across seven
  /// presentations, including a copy made through iOS's own callout with the keyboard
  /// resident. What the same appendix concluded too broadly, and what was corrected on
  /// 2026-09-07, is that the keyboard is therefore never told: a **re-read** inside one
  /// presentation does see the new clipboard, which is why this works at all.
  ///
  /// `window` is the whole of "on screen" and it serves both hosts, which is why this lives
  /// here rather than in either of them.
  override func didMoveToWindow() {
    super.didMoveToWindow()
    if window == nil {
      stopWatchingTheClipboard()
    } else {
      startWatchingTheClipboard()
      // A presentation is also a moment the answer may be stale, and the container app's
      // try-it field does not always have a controller change to ride in on.
      clipboardMayHaveChanged()
    }
  }

  private func startWatchingTheClipboard() {
    clipboardWatch?.invalidate()
    let watch = Timer.scheduledTimer(
      withTimeInterval: Self.clipboardPollInterval, repeats: true,
    ) { [weak self] _ in
      // The block is `@Sendable` and this view is main-actor isolated. A timer scheduled on
      // the main run loop fires on it, so the isolation is real and asserting it is the
      // honest spelling; a hop would put the answer a run loop later than the tick.
      MainActor.assumeIsolated { self?.clipboardMayHaveChanged() }
    }
    watch.tolerance = 0.1
    clipboardWatch = watch
  }

  /// **`didMoveToWindow` is the whole of the teardown, and there is deliberately no
  /// `deinit` beside it.** A repeating timer is held by the run loop, so one never
  /// invalidated would go on firing after the view is gone; the reason that cannot happen
  /// here is that a view in a window is owned by it, so the only way this object reaches
  /// `deinit` is by leaving its window first, which is the line above. A `deinit` would
  /// also have to be `nonisolated` and cannot touch this property under strict concurrency.
  private func stopWatchingTheClipboard() {
    clipboardWatch?.invalidate()
    clipboardWatch = nil
  }

  /// Points the paste button at the responder that will receive `paste(itemProviders:)`.
  ///
  /// Both hosts have to do this and neither can be defaulted to: the extension pastes
  /// through its `UIInputViewController` and the container app through its text view, and
  /// a `UIPasteControl` with no target reaches for the responder chain, which under a
  /// keyboard extension does not lead anywhere useful. The target also has to carry a
  /// `pasteConfiguration` — without one the control renders permanently disabled, pale
  /// and unpressable, which is what it did for the first two builds of this on
  /// 2026-09-07 with no error anywhere to say why.
  func wirePasteControl(to target: UIResponder) {
    pasteTarget = target
    pasteControl.target = target
  }

  func configure(
    geometry: KeyboardGeometry,
    shift: ShiftState,
    returnKey: DocumentTraits.ReturnKey = .newline,
  ) {
    self.geometry = geometry
    self.shift = shift
    self.returnKey = returnKey
    rebuildKeys()
  }

  func setShift(_ shift: ShiftState) {
    self.shift = shift
    guard let geometry else { return }
    for key in geometry.keys {
      guard let letter = key.letter, let cap = keyViews[key.id] as? KeyCap else { continue }
      cap.text = isShifted ? String(letter).uppercased() : String(letter)
    }
    for key in geometry.keys {
      guard let cap = keyViews[key.id] as? KeyCap else { continue }
      cap.accessibilityLabel = accessibilityLabel(for: key)
    }
    if let shiftKey = geometry.keys.first(where: { $0.role == .shift }),
      let cap = keyViews[shiftKey.id] as? KeyCap
    {
      cap.glyph.image = symbolName(for: shiftKey).flatMap {
        UIImage(systemName: $0, withConfiguration: Self.symbolConfiguration(geometry.metrics))
      }
    }
  }

  /// What the space bar says in its corner: the keyboard's name and the version it is.
  ///
  /// Both read off the bundle rather than written here — `Branding.displayName` and
  /// `KeyBoredVersion.marketing` — so the mark cannot drift from what shipped, which is
  /// the whole point of putting a version on screen. Stock's own mark is a single letter
  /// and this is a dozen; at 13pt that is about a fifth of the space bar's width on a
  /// 430pt phone, so it stays in the corner rather than reaching the middle.
  ///
  /// **It is a testing affordance and it does not survive to the App Store.** The target
  /// is a keyboard dimensionally and functionally identical to stock, and stock has no
  /// name on its space bar, so "identical to stock" and "our mark on the space bar" cannot
  /// both be true at release. It is not gated on a build configuration today because there
  /// is only one: TestFlight builds come out of the same Release configuration an App
  /// Store build would, so a configuration gate would remove it from exactly the builds it
  /// exists for. The gate lands with the branch split AGENTS.md already authorizes — `main`
  /// for the App Store, its own branch for TestFlight — and SPEC.md section 10 carries it
  /// as a release blocker so it is not discovered at submission.
  /// **The commit used to ride beside the version here and no longer does.** It was added
  /// on the 0.0.21 cut so a field report would name a build rather than a version
  /// several builds can share. It came off on 2026-09-07, when the mark kept the version and
  /// lost the hash. The need
  /// it was answering is met by the Build section on the app's front page, which carries
  /// the version, the build number and the commit together, and the mark is the wider of
  /// the two places to have put it: it is on the space bar of every keyboard on every
  /// screen, and it was about a fifth of the space bar on a 430pt phone.
  static var spaceBarMark: String {
    "\(Branding.displayName) \(KeyBoredVersion.marketing)"
  }

  private func rebuildKeys() {
    keyViews.values.forEach { $0.removeFromSuperview() }
    keyViews.removeAll()
    guard let geometry else { return }

    // Every key the geometry emits is drawn. Whether the row has a cap beside `123`, and
    // which of the two it is, is `geometry.inputModeKey` and is settled before this runs:
    // a second test here is a second answer that could disagree with the first.
    for key in geometry.keys {
      let cap = KeyCap(frame: key.frame, metrics: geometry.metrics)
      cap.text = title(for: key)
      cap.textColor = Self.foregroundColor(for: key, appearance: returnAppearance)
      cap.glyph.tintColor = Self.foregroundColor(for: key, appearance: returnAppearance)
      cap.glyph.image = symbolName(for: key).flatMap {
        UIImage(systemName: $0, withConfiguration: Self.symbolConfiguration(geometry.metrics))
      }
      cap.fill = Self.restingFill(for: key, appearance: returnAppearance)
      cap.mark.text = key.role == .space ? Self.spaceBarMark : nil
      cap.mark.textColor =
        Self.keyTextColor.withAlphaComponent(StockMetrics.spaceMarkAlpha)
      // The dictation mark on the return key, shown whenever dictation is enabled so the
      // hold-to-dictate affordance is visible without a manual, not only while dictating
      // (SPEC.md A.93). It says what a hold does now (`DictationStatus.holdSymbol`), and
      // `updateBar` swaps it as the dictation state changes without a rebuild.
      cap.badge.image = key.role == Self.dictationHoldRole ? dictationBadgeImage() : nil
      cap.badge.tintColor =
        Self.foregroundColor(for: key, appearance: returnAppearance).withAlphaComponent(0.7)
      cap.isAccessibilityElement = true
      cap.accessibilityTraits = .keyboardKey
      cap.accessibilityLabel = accessibilityLabel(for: key)
      addSubview(cap)
      keyViews[key.id] = cap
    }
    layOutBar(geometry.metrics)
  }

  /// What VoiceOver says a key is, which is not always what the key draws.
  ///
  /// Every stock key answers to VoiceOver, and until 2026-09-05 half of these did not: a
  /// cap whose content is a `UIImageView` — shift, delete, the globe, and the return key
  /// whenever it draws a glyph — exposed nothing at all, and neither did the blank space
  /// bar. The keys that did were exposed by accident, through the `UILabel` inside them.
  ///
  /// It has a second use that is worth writing down because it cost an evening to find.
  /// A click driven at the simulator through System Events is delivered as an
  /// accessibility activation, so it lands only on elements the app exposes and it lands
  /// at their centre. Before this, driving the keyboard from a script could press a
  /// letter or `123` and silently did nothing at all on shift, delete or space — which
  /// reads exactly like a keyboard whose bottom rows are dead.
  private func accessibilityLabel(for key: Key) -> String {
    switch key.role {
    case .letter(let c): return isShifted ? String(c).uppercased() : String(c)
    // These are not shifted: the period key stock draws in an address field is a period
    // whatever the shift is doing, and `.com` is `.com`.
    case .literal(let text): return text
    case .space: return "space"
    case .delete: return "delete"
    case .shift:
      switch shift {
      case .off: return "shift"
      case .oneShot: return "shift, on"
      case .locked: return "caps lock"
      }
    case .newline:
      let word = Self.returnKeyWord(returnKey)
      return word.isEmpty ? "return" : word
    case .plane(let plane):
      switch plane {
      case .letters: return "letters"
      case .numbers: return "numbers"
      case .symbols: return "symbols"
      }
    case .nextKeyboard: return "next keyboard"
    case .emoji: return "emoji"
    }
  }

  /// The word on a cap, or `""` for a cap that draws a symbol instead.
  ///
  /// The space bar is blank on stock and was labelled "space" here. The return key is a
  /// glyph for every case iOS 26 has been seen drawing one for, and a word only for the
  /// cases nobody has put in front of a stock keyboard yet.
  private func title(for key: Key) -> String {
    switch key.role {
    case .letter(let c): return isShifted ? String(c).uppercased() : String(c)
    case .literal(let text): return text
    case .space: return ""
    case .newline: return Self.returnKeyWord(returnKey)
    case .plane(let plane): return plane == .letters ? "ABC" : (plane == .numbers ? "123" : "#+=")
    case .shift, .delete, .nextKeyboard, .emoji: return ""
    }
  }

  /// The SF Symbol a cap draws, or `nil` when it draws text.
  private func symbolName(for key: Key) -> String? {
    switch key.role {
    case .shift:
      switch shift {
      case .off: return "shift"
      case .oneShot: return "shift.fill"
      // Stock draws a barred arrow while caps lock is on, not a filled one. Drawing the
      // filled arrow for both is what made the latch invisible before it existed.
      case .locked: return "capslock.fill"
      }
    case .delete: return "delete.backward"
    case .nextKeyboard: return "globe"
    case .emoji: return "smiley"
    case .newline: return Self.returnKeySymbol(returnKey)
    default: return nil
    }
  }

  /// The glyph stock draws on the return key, or `nil` where it draws a word.
  ///
  /// Two of these were measured on a simulator on 2026-09-05, side by side with this
  /// keyboard in the same field: `arrow.right` in Safari's address bar, whose field asks
  /// for `.go`, and `magnifyingglass` in a Contacts search field, which asks for
  /// `.search`. `return` for the plain key was measured earlier the same day.
  ///
  /// **The rest are unmeasured and deliberately draw words.** Stock may well have a glyph
  /// for `.send` and `.done` too; no field asking for either has been put beside this
  /// keyboard, and guessing a symbol name is exactly the kind of thing that looks right in
  /// the source and wrong on a phone.
  private static func returnKeySymbol(_ key: DocumentTraits.ReturnKey) -> String? {
    switch key {
    case .newline: return "return"
    case .go: return "arrow.right"
    case .search: return "magnifyingglass"
    default: return nil
    }
  }

  /// The word for the cases with no measured glyph. Empty for the ones that draw one.
  private static func returnKeyWord(_ key: DocumentTraits.ReturnKey) -> String {
    switch key {
    case .newline, .go, .search: return ""
    case .send: return "Send"
    case .join: return "Join"
    case .next: return "Next"
    case .route: return "Route"
    case .done: return "Done"
    case .emergencyCall: return "Emergency Call"
    case .continue: return "Continue"
    }
  }

  /// The weight the glyph keys are drawn at.
  ///
  /// `.light` was thinner than stock and it showed. Counting lit pixels inside each
  /// glyph's bounding box on a stock capture and ours, side by side on a simulator
  /// 2026-09-05: shift 26.1% of its box against our 22.0%, delete 34.0% against 29.2%.
  /// Same shapes, less ink. The `123` cap had the same problem in text rather than in a
  /// symbol — stock's numerals fill an 82×40 box where ours filled 73×36 — which is why
  /// the command font above went from 16 to 18.
  ///
  /// **The size is the metrics' and not a constant here**, because stock sets these smaller in
  /// landscape: `StockMetrics.symbolPointSize` is portrait's, and SPEC.md A.95 has landscape's.
  private static func symbolConfiguration(
    _ metrics: KeyboardMetrics
  ) -> UIImage.SymbolConfiguration {
    UIImage.SymbolConfiguration(pointSize: metrics.symbolPointSize, weight: .regular)
  }

  /// The mic-mark glyph is smaller than a key glyph — it is a status mark in the strip, not a key —
  /// and semibold so it reads at that size. SPEC.md A.93.
  private static let micMarkConfiguration = UIImage.SymbolConfiguration(
    pointSize: 15, weight: .semibold)

  /// The return-key dictation badge is smaller still — a corner mark beside the key's own glyph, not
  /// the key's content. SPEC.md A.93.
  private static let badgeConfiguration = UIImage.SymbolConfiguration(
    pointSize: 12, weight: .regular)

  /// Whether a hold on the return key dictates. A search's return key takes its best match, and the
  /// field a dictation would type into is not the one being typed in.
  private var holdDictates: Bool { isDictationEnabled() && emojiStrip == nil }

  /// The SF Symbol the return key's dictation badge shows now, or `nil` when a hold does not dictate.
  /// What a hold does is the model's (`DictationStatus.holdSymbol`): a mic while it would start a
  /// dictation, a stop while it would stop one. Never a slashed mic, which is the microphone turning
  /// off (SPEC.md A.112). Read by both the key build and `updateBar` so the badge follows the state.
  private func dictationBadgeSymbolName() -> String? {
    guard holdDictates else { return nil }
    return dictation.holdSymbol
  }

  private func dictationBadgeImage() -> UIImage? {
    guard let name = dictationBadgeSymbolName() else { return nil }
    return UIImage(systemName: name, withConfiguration: Self.badgeConfiguration)
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    guard let geometry, geometry.width == bounds.width else { return }
    for key in geometry.keys { keyViews[key.id]?.frame = key.frame }
    if !areKeysCovered,
      let inputModeKey = geometry.keys.first(where: { $0.role == .nextKeyboard })
    {
      inputModeControl.frame = inputModeKey.frame
      bringSubviewToFront(inputModeControl)
    } else {
      inputModeControl.frame = .zero
    }
    layOutBar(geometry.metrics)
    layOutEmoji(geometry.metrics)
  }

  /// The bar and the rules between its slots.
  ///
  /// Measured off a stock keyboard in a Contacts search field on a simulator, 2026-09-05,
  /// with the bar empty: two rules at x 399-401 and 801-803 of 1206, so a third and two
  /// thirds of the width and **three pixels wide, not a hairline**; 72px tall in a 153px
  /// strip, centred to within a couple of pixels. They are drawn whether or not the bar
  /// has anything in it — an empty stock bar still carries both rules, which is why this
  /// does not try to hide them.
  private func layOutBar(_ metrics: KeyboardMetrics) {
    let height = metrics.barHeight
    pasteLabelCenterY.constant = height / 2
    barStack.frame = CGRect(x: 0, y: 0, width: bounds.width, height: height)
    let ruleWidth = StockMetrics.barDividerWidth
    let ruleHeight = StockMetrics.barDividerHeight
    for (index, divider) in dividers.enumerated() {
      divider.frame = CGRect(
        x: (bounds.width / 3) * CGFloat(index + 1) - ruleWidth / 2,
        y: (height - ruleHeight) / 2,
        width: ruleWidth,
        height: ruleHeight,
      )
    }
    replacementLabel.frame = barStack.frame
    // A notice is one line across the whole strip, inset from the ends so it does not run to
    // the edges the way the words' rules do.
    noticeLabel.frame = barStack.frame.insetBy(dx: Self.endRuleInset, dy: 0)
    // The dictation strip fills the whole bar so the colour wash reaches the edges; its words and
    // controls sit where `dictationStripLayout` puts them, which is also where taps resolve.
    dictationBar.frame = barStack.frame
    let strip = dictationStripLayout()
    let origin = dictationBar.frame.origin
    dictationLabel.frame = strip.summary.offsetBy(dx: -origin.x, dy: -origin.y)
    dictationPauseLabel.frame = (strip.pause ?? .zero).offsetBy(dx: -origin.x, dy: -origin.y)
    dictationPrimaryLabel.frame = (strip.primary ?? .zero).offsetBy(dx: -origin.x, dy: -origin.y)
    // The mic-open mark sits in the trailing region of the strip, the same width a tap there stops
    // the microphone from (SPEC.md A.93). It draws the glyph centred in that region.
    micMark.frame = CGRect(
      x: bounds.width - Self.micMarkHitWidth,
      y: 0,
      width: Self.micMarkHitWidth,
      height: barStack.frame.height)
    for (index, rule) in endRules.enumerated() {
      let x = index == 0 ? Self.endRuleInset : bounds.width - Self.endRuleInset
      rule.frame = CGRect(
        x: x - ruleWidth / 2, y: (height - ruleHeight) / 2, width: ruleWidth, height: ruleHeight)
    }
    // The offer's words are cut to the width they are allowed, so the cut cannot be made
    // until there is a width. `updateBar` runs whenever the strip's content changes and
    // this runs whenever its size does; both read the one stored `barContent`, so there is
    // no second copy of what the strip is carrying.
    updatePasteLabel()
  }

  // MARK: - The candidate bar

  private func setUpBar() {
    replacementLabel.font = .systemFont(ofSize: 17)
    replacementLabel.textColor = Self.barTextColor
    replacementLabel.textAlignment = .center
    replacementLabel.isHidden = true
    addSubview(replacementLabel)

    noticeLabel.font = .systemFont(ofSize: 15)
    noticeLabel.textColor = Self.barTextColor
    noticeLabel.textAlignment = .center
    noticeLabel.adjustsFontSizeToFitWidth = true
    noticeLabel.minimumScaleFactor = 0.8
    noticeLabel.isHidden = true
    addSubview(noticeLabel)

    // The strip takes no touches of its own — the one touch layer resolves a tap on it — so both
    // the bar and its label are out of the hit path and cannot shadow `target(at:)`.
    dictationBar.isUserInteractionEnabled = false
    dictationBar.isHidden = true
    dictationLabel.textAlignment = .natural
    dictationLabel.adjustsFontSizeToFitWidth = true
    dictationLabel.minimumScaleFactor = 0.8
    for label in [dictationLabel, dictationPauseLabel, dictationPrimaryLabel] {
      label.isUserInteractionEnabled = false
      label.font = Self.dictationFont
      dictationBar.addSubview(label)
    }
    dictationPauseLabel.textAlignment = .center
    dictationPrimaryLabel.textAlignment = .center
    addSubview(dictationBar)

    for _ in 0..<2 {
      let rule = UIView()
      rule.backgroundColor = Self.barDividerColor
      rule.isHidden = true
      endRules.append(rule)
      addSubview(rule)
    }

    barStack.axis = .horizontal
    barStack.distribution = .fillEqually
    barStack.alignment = .fill
    addSubview(barStack)

    // The small mic-open mark, drawn over the trailing end of the strip on top of the bubbles so
    // the microphone-held state is visible without hiding the words (SPEC.md A.93). It takes no
    // touches of its own — the one touch layer resolves a tap in its region to `.turnOffMicrophone`.
    micMark.isUserInteractionEnabled = false
    micMark.contentMode = .center
    micMark.symbolConfiguration = Self.micMarkConfiguration
    micMark.draw(dictation)
    micMark.tintColor = Self.dictationMicMarkColor
    micMark.isHidden = true
    addSubview(micMark)

    for index in 0..<3 {
      // Labels, not `UIButton(type: .system)`. A system button cross-fades its title on
      // `setTitle(_:for:)`, and the bar is retitled on every single tap, so the
      // suggestions visibly faded in and out while typing — reported from a phone on
      // 2026-09-05 as "the suggested word keep flickering or fading in and out which is
      // super distracting". A label's `text` changes with no animation at all.
      let label = UILabel()
      label.font = Self.barFont
      label.textColor = Self.barTextColor
      label.textAlignment = .center
      // No gesture recognizer and no interaction: a bar slot is resolved from the touch's
      // coordinate by `target(at:)`, the same way a key is. A label that took its own
      // touches would be a second opinion about what a point means, and the whole reason
      // this view hit-tests itself is that there can only be one. See `hitTest`.
      bubbleLabels.append(label)
      barStack.addArrangedSubview(label)

      // Hairlines between the slots, as stock has them. They are what makes three words
      // in a row read as three offers rather than as a sentence; without them the bar
      // was the most obviously non-stock part of the keyboard in a side-by-side.
      if index > 0 {
        let divider = UIView()
        divider.backgroundColor = Self.barDividerColor
        dividers.append(divider)
        addSubview(divider)
      }
    }

    placePasteControl()
  }

  /// Puts the control in the strip and leaves its size to the system.
  ///
  /// **The one thing in this view laid out by constraints rather than by `layoutSubviews`,
  /// and it has to be.** A `UIPasteControl` is drawn for this process rather than by it,
  /// and it reports no size until the system has answered: measured 2026-09-07, both
  /// `sizeThatFits(_:)` and `systemLayoutSizeFitting(_:)` return `.zero` even with the
  /// view in a key window and laid out. Computing a frame from either produces a button
  /// that is present, unhidden and impossible to touch. Constraints leave the size to the
  /// control and take whatever it becomes, whenever it becomes it, which is the only
  /// arrangement that cannot be wrong on the first layout.
  ///
  /// Added last, so that the offer covers the rules rather than being crossed by one.
  private func placePasteControl() {
    addSubview(pasteLabel)
    addSubview(pasteControl)
    pasteLabel.translatesAutoresizingMaskIntoConstraints = false
    pasteControl.translatesAutoresizingMaskIntoConstraints = false
    // The label is the visible thing and so it is the thing that decides where the offer
    // is. The control is pinned to it rather than centred on its own, so that everything
    // which looks pressable is pressable — a preview is as wide as its text and a control
    // sized for the word "Paste" would leave both ends of it dead.
    let insets = Self.pasteOfferInsets
    NSLayoutConstraint.activate([
      pasteLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
      pasteLabelCenterY,
      // The control is the label plus `insets` on each side, so the label's allowance is
      // the offer's allowance less those — which puts the thing a person sees, the pill,
      // at the fraction rather than the text inside it.
      pasteLabel.widthAnchor.constraint(
        lessThanOrEqualTo: widthAnchor,
        multiplier: Self.pasteOfferWidthFraction,
        constant: -(insets.left + insets.right)),
      pasteControl.leadingAnchor.constraint(
        equalTo: pasteLabel.leadingAnchor, constant: -insets.left),
      pasteControl.trailingAnchor.constraint(
        equalTo: pasteLabel.trailingAnchor, constant: insets.right),
      pasteControl.topAnchor.constraint(equalTo: pasteLabel.topAnchor, constant: -insets.top),
      pasteControl.bottomAnchor.constraint(
        equalTo: pasteLabel.bottomAnchor, constant: insets.bottom),
    ])
  }

  /// How much of the strip the paste offer is allowed to take.
  ///
  /// The paste offer takes at most about half to three fifths of the strip's width while it is
  /// showing, so the rest of the strip is kept clear.
  ///
  /// **The room is not for another control**, which is worth stating because the obvious
  /// guess is a share button. The space is left empty on purpose and nothing is put in it.
  ///
  /// 0.55 because the request gave a range and not a number, and the middle of a range is the least
  /// interpretation of one. It was 0.9 until now.
  static let pasteOfferWidthFraction: CGFloat = 0.55

  /// How far the control stands outside the words it wraps. Positive, and each edge is
  /// added or subtracted where it is used, so a sign is never carried in the value.
  static let pasteOfferInsets = UIEdgeInsets(top: 4, left: 8, bottom: 4, right: 8)

  /// Everything the offer's words are drawn from: the preview, the width it is cut to, and the
  /// appearance the glyph is tinted for.
  ///
  /// **The label is redrawn only when this changes, and that is what keeps a layout pass from
  /// scheduling another one.** The label is the one view in this keyboard placed by
  /// constraints, so new text invalidates its intrinsic size, and in an extension UIKit passes
  /// that all the way up and marks the input view as needing layout. `layOutBar` runs on every
  /// pass. Until 2026-11-26 it redrew the label every time, and the label took each redraw as a
  /// change (a trapped `setNeedsLayout` on the input view's layer showed `UILabel
  /// setAttributedText:` reaching `_invalidateLabelSize` on every pass), so every pass
  /// scheduled the next. With text on the
  /// clipboard the extension spun at 100% CPU before it had connected to its host, and iOS gave
  /// the field back to the stock keyboard. Seen on two simulators, with 0.0.99 and 0.0.100.
  /// Drawing from this value only, and only when it changes, means a pass with nothing new
  /// cannot touch the label.
  private struct PasteLabelSource: Equatable {
    var preview: String?
    var room: CGFloat
    var traits: UITraitCollection
  }

  /// What the label on screen was drawn from, or `nil` before it has been drawn.
  private var pasteLabelDrawnFrom: PasteLabelSource?

  /// How many times the label has been drawn, for the test that a layout pass leaves it alone.
  private(set) var pasteLabelDrawsForTesting = 0

  /// The glyph and the text, as one line the label can draw.
  ///
  /// The symbol is `doc.on.clipboard`, which is the one `UIPasteControl` draws itself, kept
  /// so the strip shows the same glyph the system does.
  private static func pasteLabelText(_ source: PasteLabelSource) -> NSAttributedString {
    let line = NSMutableAttributedString()
    let attachment = NSTextAttachment()
    attachment.image = UIImage(systemName: "doc.on.clipboard")?
      .withTintColor(keyTextColor.resolvedColor(with: source.traits),
        renderingMode: .alwaysOriginal)
    line.append(NSAttributedString(attachment: attachment))
    line.append(NSAttributedString(string: "\u{2009}"))
    let text =
      source.preview.map { previewLabel(for: $0, within: source.room) } ?? "Paste"
    line.append(NSAttributedString(string: text))
    return line
  }

  /// Redraws the offer's words if what the strip is carrying, its width, or the appearance has
  /// changed since they were last drawn.
  private func updatePasteLabel() {
    guard case .paste(let preview) = barContent else { return }
    let source = PasteLabelSource(preview: preview, room: pasteLabelRoom, traits: traitCollection)
    guard source != pasteLabelDrawnFrom else { return }
    pasteLabelDrawnFrom = source
    pasteLabelDrawsForTesting += 1
    pasteLabel.attributedText = Self.pasteLabelText(source)
  }

  /// How wide the words on the offer are allowed to be, in points, or a non-positive
  /// number while the view has no width yet.
  ///
  /// **It is derived from the same fraction the constraint uses, so the cut and the box it
  /// has to fit in cannot disagree.** The label sits inside the control by
  /// `pasteOfferInsets` on each side, so the room for text is the control's allowance less
  /// those, less what the glyph and its thin space take.
  private var pasteLabelRoom: CGFloat {
    bounds.width * Self.pasteOfferWidthFraction
      - (Self.pasteOfferInsets.left + Self.pasteOfferInsets.right)
      - Self.pasteGlyphRunWidth
  }

  /// What the button says when it is showing a preview: the word, then the text in quotes.
  ///
  /// The preview is drawn in quotes around the text, with no trailing colon. No build of this
  /// project ever drew a colon; a search across every commit found none.
  ///
  /// **The word stays in front of it**, because a button whose whole label is somebody's
  /// clipboard says nothing about what tapping it does. `Paste “ZEBRA”` reads as an action
  /// with its object; `“ZEBRA”` alone reads as a suggestion, which is what the other three
  /// things in this strip are.
  ///
  /// **Truncation is ours rather than the label's, and that is the reason this function
  /// exists.** `.byTruncatingTail` cuts the closing quote off the end of a long clipboard and
  /// leaves an unbalanced one, so the text is cut here and the quote goes on afterwards. The
  /// ellipsis sits inside the quotes because it is part of what was quoted.
  ///
  /// **The cut is by width and not by a count of characters, and that is what changed on
  /// 2026-09-08.** It used to be 32 characters, chosen as "a little under half the strip at
  /// the reference width" — which was fine while the offer could take nine tenths of the
  /// strip, because our own cut always fell first and the label's truncation was a backstop
  /// nothing reached. Once the offer is held to `pasteOfferWidthFraction` there is no
  /// character count that is right at every width and for every string: `MMMMMMMM` and
  /// `iiiiiiii` are the same eight characters and not the same distance. A count that is
  /// sometimes too generous puts the label's own truncation back in charge, which is the
  /// unbalanced quote this function was written to prevent. So width is the input, and it
  /// is the same number the constraint is built from.
  ///
  /// `within` is the room for the words, and a non-positive number means the width is not
  /// known yet — before the first layout — in which case nothing is cut and `layOutBar`
  /// asks again once it is. A real keyboard is never a few points wide, so there is no
  /// state where that reads as a genuine measurement.
  static func previewLabel(for preview: String, within width: CGFloat) -> String {
    // One line, so anything that would wrap is folded to a space first: a newline inside an
    // attributed string draws as a box in a single-line label.
    let folded = preview.split(whereSeparator: \.isNewline).joined(separator: " ")
    let whole = quoted(folded)
    guard width > 0, self.width(of: whole) > width else { return whole }
    // The longest prefix that fits, found by halving rather than by walking, because a
    // clipboard can be a whole document and each step costs a text measurement.
    let characters = Array(folded)
    var fits = 0
    var tooMany = characters.count
    while tooMany - fits > 1 {
      let mid = (fits + tooMany) / 2
      if self.width(of: elided(characters, to: mid)) <= width {
        fits = mid
      } else {
        tooMany = mid
      }
    }
    return elided(characters, to: fits)
  }

  /// The word, then the text in the curly quotes.
  private static func quoted(_ text: String) -> String {
    "Paste \u{201C}\(text)\u{201D}"
  }

  /// The first `count` characters, with the ellipsis inside the quotes because it is part
  /// of what was quoted. Trailing spaces come off first, so the cut does not read as a
  /// gap.
  private static func elided(_ characters: [Character], to count: Int) -> String {
    let kept = String(characters.prefix(count)).trimmingCharacters(in: .whitespaces)
    return quoted(kept + "\u{2026}")
  }

  /// How wide a run of the label's own text draws.
  private static func width(of text: String) -> CGFloat {
    (text as NSString).size(withAttributes: [.font: pasteLabelFont]).width
  }

  /// The face the offer is set in, named once so that the measurement above and the label
  /// itself cannot drift apart.
  static let pasteLabelFont = UIFont.systemFont(ofSize: 17)

  /// What the glyph and the thin space after it take, which is room the words do not get.
  /// The image is the same size whatever it is tinted, so this is measured untinted.
  static let pasteGlyphRunWidth: CGFloat = {
    let line = NSMutableAttributedString()
    let attachment = NSTextAttachment()
    attachment.image = UIImage(systemName: "doc.on.clipboard")
    line.append(NSAttributedString(attachment: attachment))
    line.append(
      NSAttributedString(string: "\u{2009}", attributes: [.font: pasteLabelFont]))
    return line.size().width
  }()

  private func updateBar() {
    // A transcribing (or starting/stopping/failed) dictation takes the whole strip above
    // everything, then a notice, then the words or an offer. This is the one place the precedence
    // lives, so "the strip carries one thing at a time" stays true. The mic-open state is the one
    // dictation state that does not take the strip: it is a small trailing mark that overlays
    // whatever the strip is otherwise showing (the words, usually), so the bubbles stay in use
    // (SPEC.md A.93).
    let showingDictation = dictation.showsDictation
    configureDictationBar()
    dictationBar.isHidden = !showingDictation
    micMark.isHidden = !dictation.canTurnOffMicrophone
    micMark.draw(dictation)
    // The return key's dictation badge tracks the live state, not only whether the trial is on: it
    // marks that a hold starts a dictation, and switches to the hold-to-end mark while one is live
    // (SPEC.md A.93). Set here so it follows `dictation` without a full key rebuild.
    cap(for: Self.dictationHoldRole)?.badge.image = dictationBadgeImage()

    let isCovered = isStripCovered
    let showingNotice = !showingDictation && !isCovered && barNotice != nil
    noticeLabel.text = barNotice
    noticeLabel.isHidden = !showingNotice

    let offeringPaste =
      !showingDictation && !showingNotice && !isCovered && barContent.isOfferingPaste
    pasteControl.isHidden = !offeringPaste
    pasteLabel.isHidden = !offeringPaste
    updatePasteLabel()
    // The rules exist to separate three words from each other, so they go with the words.
    // An empty stock bar keeps them because it is still a bar of words with none in it;
    // a strip carrying one offer is not.
    // A selection's strip is the third shape: one offer, two end rules, and none of the
    // three slots. The slots are emptied rather than hidden so that `bubbleText` cannot
    // answer for a point while the strip is not about them.
    let replacing: String?
    if showingDictation || showingNotice || isCovered { replacing = nil }
    else if case .replacement(let text) = barContent { replacing = text }
    else { replacing = nil }
    replacementLabel.text = replacing
    replacementLabel.isHidden = replacing == nil
    for rule in endRules { rule.isHidden = replacing == nil }

    // The words are emptied while a notice or the dictation strip is up, so the strip draws only
    // that and `bubbleText` cannot resolve a point to a slot that is not on screen — the same
    // reason the replacement shape empties them.
    let bar = showingDictation || showingNotice || isCovered ? .empty : candidates
    let taken = !offeringPaste && bar.isCorrecting
    for divider in dividers {
      divider.isHidden =
        showingDictation || showingNotice || isCovered || offeringPaste || replacing != nil
    }

    // The left slot carries the literal in quotes, the way stock marks "this is
    // exactly what you typed" as distinct from "this is a word".
    let titles = [
      bar.literal.isEmpty ? "" : "\u{201C}\(bar.literal)\u{201D}",
      bar.primary ?? "",
      bar.secondary ?? "",
    ]
    for (label, title) in zip(bubbleLabels, titles) {
      label.text = title
    }
    // The word the space will take is set in `takenFont` at the primary label colour and
    // the other slots stay regular and dimmer; the colour is the one stock puts in its pill
    // (A.86), and the weight is what replaced the pill here.
    for (slot, label) in zip(BubbleSlot.allCases, bubbleLabels) {
      let isTaken = taken && slot == .primary
      label.font = isTaken ? Self.takenFont : Self.barFont
      label.textColor = isTaken ? Self.takenTextColor : Self.barTextColor
    }
  }

  /// Draws the dictation strip for the state that takes it, or leaves it blank. Every word is the
  /// model's: the summary is `dictationSummary`, the controls are `pauseControl` and `primaryAction`
  /// (SPEC.md A.112), so the strip names what the voice keyboard and the app name.
  ///
  /// **Only a dictation being typed is loud.** It is the recording red, the one colour iOS's own
  /// indicator and every record button use (the red and orange banners were two
  /// flavours of one alarm that could not be told apart). Every other state is the bar's own grey. The
  /// microphone held with no dictation does not take the strip at all — it is the small trailing
  /// mic mark — so it sets nothing here. AGENTS.md on the audience; SPEC.md A.93 on legibility.
  private func configureDictationBar() {
    let recording = dictation.isRecording
    dictationBar.backgroundColor =
      recording ? Self.dictationTranscribingColor.withAlphaComponent(0.12) : .clear
    dictationLabel.textColor = recording ? Self.dictationTranscribingColor : Self.barTextColor
    dictationLabel.text = dictation.dictationSummary

    let pause = dictation.pauseControl
    dictationPauseLabel.text = pause?.title
    dictationPauseLabel.accessibilityLabel = pause?.title
    dictationPauseLabel.textColor = .tintColor
    dictationPauseLabel.isHidden = pause == nil

    let primary = stripPrimaryAction
    dictationPrimaryLabel.text = primary?.shortTitle
    dictationPrimaryLabel.accessibilityLabel = primary?.title
    dictationPrimaryLabel.textColor = primary == .stop ? .systemRed : .tintColor
    dictationPrimaryLabel.isHidden = primary == nil
  }

  /// The strip's main control: Stop, or Dismiss on a failure. Never Start — a strip with no
  /// dictation is the words — so `primaryAction`'s `.start` is nothing here.
  private var stripPrimaryAction: DictationStatus.Action? {
    guard dictation.showsDictation, let action = dictation.primaryAction, action != .start else {
      return nil
    }
    return action
  }

  /// Where the dictation strip's summary and controls are, in this view's coordinates: laid out from
  /// the trailing edge, the mic mark's region first when it is drawn, then the main control, then
  /// Pause or Resume, and the summary takes what is left. Pure over the status and the strip's frame,
  /// and the only place the strip's geometry is decided: `layoutSubviews` draws it and `target(at:)`
  /// resolves taps with it.
  private func dictationStripLayout() -> (summary: CGRect, pause: CGRect?, primary: CGRect?) {
    let bar = barStack.frame
    var trailing =
      bar.maxX - (dictation.canTurnOffMicrophone ? Self.micMarkHitWidth : Self.endRuleInset)
    func control(_ title: String?) -> CGRect? {
      guard let title else { return nil }
      let width =
        (title as NSString).size(withAttributes: [.font: Self.dictationFont]).width.rounded(.up)
        + 2 * Self.dictationControlPadding
      trailing -= width
      return CGRect(x: trailing, y: bar.minY, width: width, height: bar.height)
    }
    let primary = control(stripPrimaryAction?.shortTitle)
    let pause = control(dictation.pauseControl?.title)
    let leading = bar.minX + Self.endRuleInset
    let summary = CGRect(
      x: leading, y: bar.minY, width: max(0, trailing - leading), height: bar.height)
    return (summary, pause, primary)
  }

  /// Whether the middle slot is drawn as the one a boundary takes, so a test can assert
  /// the emphasis rather than the intent.
  var isEmphasisingPrimaryForTesting: Bool { bubbleLabels[1].font == Self.takenFont }

  /// Whether the two rules are drawn; they go with the words.
  var areDividersDrawnForTesting: Bool { dividers.allSatisfy { !$0.isHidden } }

  /// The offer drawn for a selection, or nothing when the strip is not about one.
  var replacementTitleForTesting: String? {
    replacementLabel.isHidden ? nil : replacementLabel.text
  }

  /// The dictation notice drawn across the strip, or nothing when there is none. Reads what is
  /// on screen rather than the stored string, so a test asserts what a person would see.
  var dictationNoticeForTesting: String? {
    noticeLabel.isHidden ? nil : noticeLabel.text
  }

  /// What the live-dictation strip is drawing, read off the view rather than the stored state so
  /// a test asserts what a person sees: the text, or `nil` when the strip is not up.
  var dictationBarTextForTesting: String? {
    dictationBar.isHidden ? nil : dictationLabel.text
  }

  /// The strip's controls as a person reads them, leading to trailing: Pause or Resume, then Stop or
  /// Dismiss. Empty when the strip is not up or the state has none.
  var dictationControlsForTesting: [String] {
    guard !dictationBar.isHidden else { return [] }
    return [dictationPauseLabel, dictationPrimaryLabel].compactMap { $0.isHidden ? nil : $0.text }
  }

  /// The centre of a strip control, by its title, for a test to tap; nil when it is not drawn.
  func dictationControlCentreForTesting(_ title: String) -> CGPoint? {
    let strip = dictationStripLayout()
    let pairs: [(String?, CGRect?)] = [
      (dictation.pauseControl?.title, strip.pause), (stripPrimaryAction?.shortTitle, strip.primary),
    ]
    guard let frame = pairs.first(where: { $0.0 == title })?.1 else { return nil }
    return CGPoint(x: frame.midX, y: frame.midY)
  }

  /// Whether the strip is drawn in the recording (transcribing) colour, which is what separates
  /// transcribing from starting at a glance. A test asserts the states differ by more than words.
  var dictationBarIsRecordingColorForTesting: Bool {
    dictationLabel.textColor == Self.dictationTranscribingColor
  }

  /// Whether the small trailing mic mark is drawn — the microphone-held state (SPEC.md A.93). A test
  /// asserts this state is the small mark beside the bubbles rather than a banner taking the strip.
  var micMarkShownForTesting: Bool { !micMark.isHidden }

  /// Acts on whatever the strip resolves a point to, as a lifted finger there would.
  func tapStripForTesting(at point: CGPoint) {
    guard let target = target(at: point) else { return }
    act(on: target, at: point)
  }

  /// Which bar slot a point in the strip means, or nothing at all.
  ///
  /// Exposed because it is the invariant `BarContent` exists for and there is no other way
  /// to see it: under a paste offer every point in the strip has to mean nothing this view
  /// would act on, and `hitTest` cannot show that — the button reports no size until the
  /// system has drawn it, so a synchronous test finds an empty frame whatever is true.
  func bubbleSlotForTesting(at point: CGPoint) -> BubbleSlot? {
    guard case .bubble(let slot) = target(at: point) else { return nil }
    return slot
  }

  /// Whether the paste button is on screen rather than merely chosen.
  var isOfferingPasteForTesting: Bool { !pasteControl.isHidden }

  /// The three bubble titles as drawn. Exposed so a test can assert what the keyboard
  /// actually shows rather than what the controller computed, which are different claims.
  var bubbleTitlesForTesting: [String] {
    bubbleLabels.map { $0.text ?? "" }
  }

  /// What is drawn on the return and space caps, for the same reason: "the field asked
  /// for Search" and "the key says Search" are two claims and only the second is visible.
  var returnKeyTitleForTesting: String { capTitle(for: .newline) }
  var spaceBarTitleForTesting: String { capTitle(for: .space) }
  var returnKeyHasGlyphForTesting: Bool { cap(for: .newline)?.glyph.image != nil }

  /// The fill on the return cap, so a test can assert the blue rather than the intent.
  var returnKeyFillForTesting: KeyCap.Fill? { cap(for: .newline)?.fill }

  /// The image actually loaded onto the shift cap. A `UIImage(systemName:)` that names a
  /// symbol this SDK does not have returns nil and draws an empty key, which is the way
  /// a wrong glyph name fails — silently, and only on a screen.
  var shiftGlyphForTesting: UIImage? { cap(for: .shift)?.glyph.image }

  /// What the bottom row actually has on it, left to right, as the text on each cap.
  ///
  /// It reads the view's own geometry rather than the controller's on purpose: "the
  /// controller built a URL row" and "a URL row is on screen" are two claims, and the
  /// second is the one A.39's defect made false. A cap that draws a glyph rather than
  /// text answers `""`, which is enough to count the row and place the ones that do.
  var bottomRowTitlesForTesting: [String] {
    guard let geometry else { return [] }
    return
      geometry.keys
      .filter { $0.id.row == 3 }
      .sorted { $0.frame.minX < $1.frame.minX }
      .map { (keyViews[$0.id] as? KeyCap)?.text ?? "" }
  }

  /// What a cap draws and how big it draws it, which are one answer and not two.
  ///
  /// Asked by role rather than by letter, because the size rule is about the cap's text and
  /// not about letters: a digit on the numbers plane and an `@` a field adds to the bottom
  /// row are the same question as `q`.
  func capForTesting(_ role: KeyRole) -> (text: String, pointSize: CGFloat)? {
    guard let cap = cap(for: role), let text = cap.text else { return nil }
    return (text, cap.pointSizeForTesting)
  }

  /// Delivers a touch-down on a key without a `UITouch`, so a test can hold a key.
  func beginHoldForTesting(on role: KeyRole) {
    guard let key = geometry?.keys.first(where: { $0.role == role }) else { return }
    if key.role == .delete { startDeleteRepeat(for: key) }
  }

  func endHoldForTesting() { stopDeleteRepeat() }

  /// Drives the space bar's trackpad without a `UITouch`, the way `beginHoldForTesting`
  /// drives the delete repeat.
  ///
  /// **The finger's identity is this view's own**, which is the one `ObjectIdentifier` a
  /// test can name and a real touch can never collide with. Everything the trackpad does
  /// is keyed on "the same finger" and a test has no way to make two `UITouch`es, so the
  /// alternative was to key it on nothing while testing — which would be testing a
  /// different mechanism from the one that ships.
  private var testingTouch: ObjectIdentifier { ObjectIdentifier(self) }

  func beginCursorHoldForTesting(at point: CGPoint) {
    guard let key = geometry?.keys.first(where: { $0.role == .space }) else { return }
    beginHold(on: key, touch: testingTouch, at: point)
  }

  func moveCursorTouchForTesting(to point: CGPoint) {
    moveHold(touch: testingTouch, to: point)
  }

  /// Drives a dictation hold on the return key through the real timing path (begin, then the
  /// caller waits for it to arm), the way the cursor hold's test does — as opposed to
  /// `fireDictationHoldForTesting`, which lands, arms and lifts in one call and so cannot see
  /// what a drift before the arm does.
  func beginDictationHoldForTesting(at point: CGPoint? = nil) {
    guard let key = geometry?.keys.first(where: { $0.role == Self.dictationHoldRole }) else {
      return
    }
    beginHold(on: key, touch: testingTouch, at: point ?? key.center)
  }

  /// Moves the held finger, whatever the kind, so a test can drift it before the arm.
  func moveHeldTouchForTesting(to point: CGPoint) {
    moveHold(touch: testingTouch, to: point)
  }

  /// Whether a dictation hold has armed (its live state is present).
  var isDictationArmedForTesting: Bool {
    if case .dictation = hold?.live { return true }
    return false
  }

  @discardableResult
  func endCursorHoldForTesting() -> Bool {
    if case .swallow = endHold(for: testingTouch) { return true }
    return false
  }

  var isTrackingCursorForTesting: Bool { isTrackingCursor }

  /// Drives an alternates hold without a `UITouch`: lands on a letter key, and the caller then
  /// waits for it to arm the same way the trackpad's test does.
  func beginAlternatesHoldForTesting(on letter: Character) {
    guard let key = geometry?.keys.first(where: { $0.letter == letter }) else { return }
    beginHold(on: key, touch: testingTouch, at: key.center)
  }

  /// Slides the finger to an absolute x on the keyboard, so a test can put it over a chosen
  /// cell of the card.
  func moveAlternatesTouchForTesting(toX x: CGFloat) {
    moveHold(touch: testingTouch, to: CGPoint(x: x, y: 0))
  }

  /// Lifts the alternates hold and returns the character it committed, or `nil` if it never
  /// armed or was not an alternates hold.
  func endAlternatesHoldForTesting() -> Character? {
    if case .alternate(let character) = endHold(for: testingTouch) { return character }
    return nil
  }

  var isShowingAlternatesCardForTesting: Bool { alternatesCard != nil }

  /// The strip the card laid out, and which cell is lit, for asserting the geometry and the
  /// selection without reading pixels.
  var alternatesCardCellsForTesting: [Character]? { alternatesCard?.cellsForTesting }
  var alternatesHighlightedForTesting: Character? { alternatesCard?.highlightedCharacter }
  var alternatesCardFrameForTesting: CGRect? { alternatesCard?.frame }
  /// A cell's frame in this view's coordinates, so a test can put it beside a key's own frame.
  func alternatesCellFrameForTesting(_ index: Int) -> CGRect? {
    guard let card = alternatesCard, let local = card.cellFrameForTesting(index) else {
      return nil
    }
    return local.offsetBy(dx: card.frame.minX, dy: card.frame.minY)
  }

  /// The SF Symbol a cap draws, and whether the system actually had one under that name.
  ///
  /// Both halves, because a name that does not exist on this OS draws an empty cap and
  /// nothing else in the suite would notice: `UIImage(systemName:)` answers `nil`, the
  /// glyph view stays empty, and the cap is blank. That is the shape of the defect that
  /// shipped in 0.0.6 as blank letter keys in dark appearance.
  func capGlyphForTesting(_ role: KeyRole) -> (name: String?, isDrawn: Bool)? {
    guard let key = geometry?.keys.first(where: { $0.role == role }),
      let cap = keyViews[key.id] as? KeyCap
    else { return nil }
    return (symbolName(for: key), cap.glyph.image != nil)
  }

  /// What the caps look like right now, as the one pair of facts the trackpad changes.
  func capAppearanceForTesting(_ role: KeyRole) -> (alpha: CGFloat, contentsHidden: Bool)? {
    guard let cap = cap(for: role) else { return nil }
    return (cap.alpha, cap.contentsAreHidden)
  }

  private func cap(for role: KeyRole) -> KeyCap? {
    guard let key = geometry?.keys.first(where: { $0.role == role }) else { return nil }
    return keyViews[key.id] as? KeyCap
  }

  /// Whether the return key carries the dictation mark — the mic badge shown while dictation is
  /// enabled (SPEC.md A.93). A test asserts it appears when the trial is on and not when it is off.
  var returnKeyMarksDictationForTesting: Bool {
    cap(for: Self.dictationHoldRole)?.badge.image != nil
  }

  /// The SF Symbol the return key's dictation badge shows now, or nil — the source the cap's badge
  /// image is set from, so a test asserts the mark switches to hold-to-stop while a dictation can be
  /// stopped rather than comparing two SF Symbol images (SPEC.md A.93, A.112).
  var returnKeyDictationBadgeForTesting: String? { dictationBadgeSymbolName() }

  private func capTitle(for role: KeyRole) -> String {
    cap(for: role)?.text ?? ""
  }

  /// The word offered in a bar slot, or nothing when that slot is empty.
  private func bubbleText(_ slot: BubbleSlot) -> String? {
    guard let text = candidates.text(for: slot), !text.isEmpty else { return nil }
    return text
  }

  // MARK: - Touches

  private func setUpPreview() {
    // Asked for and not granted. A keyboard extension's drawing is cut at its input
    // view's edge by the process that composites it, not by any view in the chain — every
    // ancestor up to `_UIHostedWindow` reports `clipsToBounds` false and the preview is
    // sliced flat anyway. This stays because it is the truthful statement of intent and
    // costs nothing; `previewFrame(above:)` deals with the answer.
    clipsToBounds = false
  }

  /// A preview for this finger, reused if one is going spare.
  private func preview(for touch: UITouch) -> KeyPreview {
    let id = ObjectIdentifier(touch)
    if let existing = previews[id] { return existing }
    let view = sparePreviews.popLast() ?? KeyPreview()
    previews[id] = view
    addSubview(view)
    bringSubviewToFront(view)
    return view
  }

  /// Takes this finger's preview off the screen and keeps it for the next one.
  private func dismissPreview(for touch: UITouch) {
    dismissPreview(ObjectIdentifier(touch))
  }

  /// The same, by the finger's identifier, so that `armHold` can take the teardrop away when
  /// the alternates card replaces it and a `UITouch` is not in reach.
  private func dismissPreview(_ id: ObjectIdentifier) {
    guard let view = previews.removeValue(forKey: id) else { return }
    view.removeFromSuperview()
    sparePreviews.append(view)
  }

  /// Where the preview goes for a key: stock's teardrop, pushed into view when it has to be.
  ///
  /// The rectangle runs from the top of the bulb down to the bottom of the cap, because
  /// the stem joins the two and the whole shape is drawn inside it. Its width is the
  /// bulb's, which overhangs the cap on both sides. `KeyPreview` draws the bulb, the stem
  /// and the letter from these bounds and the cap height it is given.
  ///
  /// **Rows 1 to 3 get stock's geometry exactly; row 0 cannot have it.** Stock's bulb
  /// rises 207px above a 135px cap, and above row 0 this keyboard owns only the 104px of
  /// its suggestion bar — a keyboard extension's drawing is cut at its input view's edge
  /// by the compositor, so the rest is simply not drawn. It was cut on a phone on
  /// 2026-09-05, and on 2026-09-06 the cause was established rather than inferred: every
  /// ancestor up to `_UIHostedWindow` reports `clipsToBounds` false and the preview is
  /// sliced flat all the same.
  ///
  /// Asking for a taller input view so the room is ours was tried and reverted the same
  /// day. The rows do stay where they were, but iOS extends the visible plate with the
  /// input view, so the keyboard stood 34pt taller than stock with an empty band above
  /// the bar — the shape of the defect reported that morning. SPEC.md A.19.
  ///
  /// So row 0's preview rises as far as there is room and no further. **The whole frame
  /// used to be pushed down instead**, which kept the shape's proportions and moved its
  /// foot off the key it belongs to: on the top row it hung a third of a cap below its own
  /// letter, into the row beneath. A preview is anchored to its key at the bottom and free
  /// at the top, so the top is what gives.
  ///
  /// It still ends up over the suggestion bar. It is opaque and in front, so it covers the
  /// part of a word it sits on and leaves the rest legible. **It used to hide the whole
  /// slot underneath it, and that was the flicker** — a suggestion blinking out and back
  /// once per top-row keystroke, reported 2026-09-05 and visible in `IMG_8416` as a blank
  /// middle cell in the one frame captured mid-press. Covering part of a word for the
  /// length of a press is the smaller wrong.
  /// Not private so `PreviewGeometryTests` can assert the two things that were wrong here
  /// in 0.0.7: that the preview ends on its own key, and that it never starts above the
  /// keyboard's own top edge.
  ///
  /// **The outermost columns are the same problem lying down.** The bulb is two thirds
  /// wider than its key, so a bulb centred over `q` reaches 16px past the keyboard's own
  /// left margin at 402pt and is sliced flat by the input view's edge exactly as the top
  /// row's was. Stock's is not: pressed on `q` at 402pt its bulb's left edge sits on the
  /// cap's left edge and the whole shape leans right. So the frame is held inside the span
  /// the keys occupy, and the taper — drawn to the key rather than to the frame — leans
  /// with it. Measured on an iPhone 17 Pro simulator, 2026-09-06. SPEC.md A.23.
  func previewFrame(above key: Key) -> CGRect {
    let cap = key.frame
    let shape = metrics.previewShape(over: cap.size)
    let width = shape.bulbWidth
    let top = max(0, cap.minY - shape.rise)
    let margin = metrics.sideMargin
    // `max` after `min`, so that a keyboard too narrow to hold a bulb between its margins
    // lands on the left margin rather than outside both of them.
    let left = min(max(cap.midX - width / 2, margin), bounds.width - margin - width)
    return CGRect(
      x: max(margin, left), y: top, width: width, height: cap.maxY - top)
  }

  /// The sizes the keyboard on screen was laid out with, for the code that runs because a
  /// key was touched. A key exists only on a geometry, so there is always one to ask; the
  /// bar and the layout pass, which can run before `configure`, read `geometry` themselves.
  private var metrics: KeyboardMetrics {
    guard let geometry else {
      preconditionFailure("a key was touched on a keyboard that has no geometry")
    }
    return geometry.metrics
  }

  /// What a point on this keyboard means. Every touch resolves to exactly one of these,
  /// once, and everything the touch does follows from it.
  private enum Target {
    case key(Key)
    case bubble(BubbleSlot)
    /// The whole strip, while it is one offer to replace the selection.
    case replacement(String)
    /// The strip's Stop, or Dismiss on a failure (`DictationClient.stopDictation` does both).
    case dictationStop
    /// The strip's Pause (`true`) or Resume (`false`).
    case dictationPause(Bool)
    case turnOffMicrophone

    /// When this target acts. A bubble is a lift-off target for the same reason a letter
    /// is: the finger is still free to slide off it and pick another. The dictation stop is
    /// lift-off too, so a finger that lands on the strip and slides up into the keys does not
    /// stop a dictation it did not mean to.
    var resolution: KeyResolution {
      switch self {
      case .key(let key): return key.role.resolution
      case .bubble, .replacement, .dictationStop, .dictationPause, .turnOffMicrophone: return .liftOff
      }
    }
  }

  /// Which target each finger still owing an action is holding, so that several can be
  /// down at once and each is released as the thing it pressed.
  ///
  /// **Being here is what it means for a touch not to have acted yet.** A finger on a
  /// touch-down target acts as it lands and is never recorded, so there is nothing left
  /// for the lift to find and no second action to suppress. That is the whole guard: not
  /// a flag beside the target that could disagree with it, but the target's own absence.
  /// It matters most for the key that made this necessary — a plane switch rebuilds every
  /// cap, so the key under a lifting finger is no longer the key it went down on.
  private var held: [ObjectIdentifier: Target] = [:]

  /// The key each finger lit, whether or not it still owes an action. The emoji key acts as it lands
  /// and is on screen again, the same cap, when the panel closes.
  private var pressed: [ObjectIdentifier: Key] = [:]

  /// The finger the delete repeat belongs to, so that lifting a different finger does not
  /// stop it and lifting this one does.
  private var deleteRepeatTouch: ObjectIdentifier?

  /// **The whole keyboard is one touch target, and this is why.**
  ///
  /// UIKit was not delivering touches that landed in the gaps between caps. Measured on a
  /// simulator on 2026-09-06 with a probe in `touchesBegan`: taps across the q/w boundary
  /// at x = 40, 42, 44 and 46 points produced two `began` events, at 40 and at 46, and
  /// nothing at all at 42 and 44 — which is exactly the 6pt the drawn caps leave between
  /// them. Nine such gaps per row, plus the gaps between rows. Reported the same morning
  /// as "dead zones where tapping doesn't trigger a key ... Every tap should trigger a key
  /// press", and it produced no character, no preview and no highlight, because all three
  /// hang off a touch that never arrived.
  ///
  /// The resolution was never the problem: `KeyboardGeometry.hitTest` assigns every
  /// coordinate in the keyboard to a key, and `everyPointOnTheKeyboardResolvesToAKey`
  /// sweeps every point at 1pt spacing to prove it. The problem was that UIKit decided
  /// which view should hear about the touch before any of that ran.
  ///
  /// So this view stops asking. It claims every point inside its own bounds, and no cap,
  /// spacer, label, stack view or anything added to it later can take one — which is the
  /// difference between a keyboard that currently has no dead zones and one that cannot
  /// have them. The globe is the single exception and it is a real one: the keyboard list
  /// is only reachable through `handleInputModeList(from:with:)`, which wants the touch
  /// event UIKit hands a `UIControl`, so that control keeps the touches over its own cap.
  ///
  /// **This override is necessary and it is not sufficient**, which cost a whole build to
  /// learn: 0.0.6 shipped with it and the gaps were still dead. A keyboard extension's
  /// view is drawn in this process and composited by another one, and that other process
  /// decides which touches are worth forwarding before any code here runs. It decides by
  /// what was drawn. A region this view leaves fully transparent is not a region a finger
  /// can reach, so the override was answering a question it was never asked. `touchableFill`
  /// is the other half of the fix; neither half works alone.
  override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
    guard bounds.contains(point) else { return nil }
    if let view = emojiHit(at: point, with: event) { return view }
    if inputModeControl.isUserInteractionEnabled, inputModeControl.frame.contains(point) {
      return inputModeControl
    }
    // The second exception, and a real one for the same reason the globe is. A paste
    // without an alert is a paste iOS attributes to a tap on a control it supplied, so
    // the touch has to reach that control as UIKit delivers it — resolving the point here
    // and calling something would be exactly the synthesised intent iOS declines to
    // honour. Hit-tested through rather than returned, because the control draws its own
    // subviews and one of them is what takes the touch.
    if !pasteControl.isHidden, pasteControl.frame.contains(point) {
      return pasteControl.hitTest(convert(point, to: pasteControl), with: event)
        ?? pasteControl
    }
    return self
  }

  /// The one place a coordinate becomes a meaning.
  ///
  /// Nothing else in this view is allowed to ask whether a point is inside a rectangle.
  /// That is the invariant behind this rule: a tap cannot resolve to a key and also fail to
  /// light it or preview it, because the resolution happens once and the lighting, the
  /// preview and the insertion are all downstream of the same answer.
  private func target(at point: CGPoint) -> Target? {
    guard let geometry else { return nil }
    if point.y < geometry.metrics.stripHeight {
      // The mic mark is the microphone's, whatever the strip carries. A dictation owns the rest of
      // the strip: its labelled controls act, and its summary is words, not a control.
      if dictation.canTurnOffMicrophone, point.x >= bounds.width - Self.micMarkHitWidth {
        return .turnOffMicrophone
      }
      if dictation.showsDictation {
        let strip = dictationStripLayout()
        if let primary = strip.primary, point.x >= primary.minX, point.x < primary.maxX {
          return .dictationStop
        }
        if let pause = strip.pause, let control = dictation.pauseControl,
          point.x >= pause.minX, point.x < pause.maxX
        {
          return .dictationPause(control.pauses)
        }
        return nil
      }
      // A point in the strip is a bubble only while the strip is offering words. Under a
      // paste offer the strip belongs to `pasteControl`, which takes its own touches
      // through `hitTest`, and nothing here is entitled to a second opinion about it.
      // While a notice is up the strip is a message, not something to tap, so it means
      // nothing this view acts on.
      if barNotice != nil { return nil }
      if case .replacement(let text) = barContent { return .replacement(text) }
      guard case .candidates = barContent else { return nil }
      // Clamped rather than optional: the strip is exactly three bubbles wide, so a
      // point inside it always means one of them, and the ends catch a touch on the last
      // pixel of the right-hand bubble.
      let index = min(BubbleSlot.allCases.count - 1, max(0, Int(point.x / (bounds.width / 3))))
      return .bubble(BubbleSlot(rawValue: index) ?? .literal)
    }
    return geometry.hitTest(point).map(Target.key)
  }

  /// **Every finger gets a target. This view used to answer only the first one.**
  ///
  /// `isMultipleTouchEnabled` defaults to false, and UIKit's documented behaviour for a
  /// view with it off is to deliver the first touch of a multi-touch sequence and ignore
  /// every other touch entirely — they are never reported, in any phase. Typing at speed
  /// is a multi-touch sequence almost continuously: the next finger lands before the last
  /// one lifts. So at speed this keyboard silently discarded taps, and the faster the
  /// typing the more it discarded.
  ///
  /// The evidence was two sentences typed fast on a phone. Letters and spaces were missing
  /// from what arrived: taps that were never delivered. What is left is a mangled literal,
  /// and the corrector then rewrites it into other real words, so the dropped taps and the
  /// bad corrections seen the night before are one defect and not two. The second, faster
  /// sample lost much more than the first, which is what loss rising with typing speed looks
  /// like; two samples is an observation and not a measurement.
  override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
    // A touch on the emoji panel comes up the responder chain to here when nothing on the panel
    // wants it, and the keys it would land on are not the ones being looked at.
    for touch in touches where touch.view === self {
      guard let target = target(at: touch.location(in: self)) else { continue }
      press(target, touch: touch)
      if case .key(let key) = target {
        beginSwipe(on: key, touch: ObjectIdentifier(touch), at: touch.location(in: self))
        beginHold(on: key, touch: ObjectIdentifier(touch), at: touch.location(in: self))
      }
      switch target.resolution {
      case .touchDown: act(on: target, at: touch.location(in: self))
      case .liftOff: held[ObjectIdentifier(touch)] = target
      }
    }
  }

  /// A stroke and an armed hold read a finger's travel; every other press is decided where it
  /// lands and where it lifts.
  override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
    for touch in touches {
      // The coalesced touches are the ones the screen sampled between frames, and a quick stroke's
      // corners are in them.
      for sample in event?.coalescedTouches(for: touch) ?? [touch] {
        moveSwipe(touch: ObjectIdentifier(touch), to: sample.location(in: self))
      }
      moveHold(touch: ObjectIdentifier(touch), to: touch.location(in: self))
    }
  }

  override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
    for touch in touches {
      // A hold that armed swallows the lift: a space bar that became a trackpad is no longer a
      // space bar, and a return key that fired the dictation is not a newline in the field the
      // person is about to dictate into. An alternates hold commits its settled character. A
      // hold that never armed is an ordinary press and still types its key.
      let outcome = endHold(for: ObjectIdentifier(touch))
      // `release` un-presses whatever this finger held and says whether it still owed an
      // action — a finger whose key acted as it landed owes nothing. It runs whatever the
      // outcome, because the cap has to come back up either way.
      let owed = release(touch)
      if let stroke = endSwipe(
        for: ObjectIdentifier(touch), at: touch.location(in: self)), onStroke?(stroke) == true
      {
        continue
      }
      switch outcome {
      case .swallow:
        continue
      case .alternate(let character):
        onAlternate?(character)
      case .type:
        // The finger hit-tests afresh, because one that slides between keys means the one it
        // comes up over.
        guard owed != nil else { continue }
        guard let target = target(at: touch.location(in: self)) else { continue }
        act(on: target, at: touch.location(in: self))
      }
    }
  }

  // MARK: - Swiping

  /// Begins following a finger that may be about to swipe. Only the first finger down: with
  /// another already on the keys this is fast typing, and a drifting fingertip is not a stroke.
  private func beginSwipe(on key: Key, touch: ObjectIdentifier, at point: CGPoint) {
    if let swipe, !swipe.isLive { self.swipe = nil }
    guard swipe == nil, held.isEmpty, key.letter != nil, readsStrokes, isSwipeEnabled()
    else { return }
    swipe = Swipe(touch: touch, stroke: Stroke(startingAt: point))
  }

  private func moveSwipe(touch: ObjectIdentifier, to point: CGPoint) {
    guard var swipe, swipe.touch == touch, let geometry, let origin = swipe.stroke.points.first
    else { return }
    swipe.stroke.move(to: point)
    defer { self.swipe = swipe }
    if !swipe.isLive {
      guard let landed = geometry.hitTest(origin) else { return }
      let travel = hypot(
        (point.x - origin.x) / (landed.frame.width + geometry.columnGap),
        (point.y - origin.y) / geometry.rowPitch)
      guard travel >= Stroke.minimumTravel else { return }
      swipe.isLive = true
      endHold(for: touch)
      dismissPreview(touch)
      setFill(Self.restingFill(for: landed, appearance: returnAppearance), on: landed)
      swipeTrail.frame = bounds
      addSubview(swipeTrail)
    }
    swipeTrail.draw(swipe.stroke.points)
  }

  /// Stops following this finger, and hands back its stroke if it was drawing one.
  private func endSwipe(for touch: ObjectIdentifier, at point: CGPoint) -> Stroke? {
    guard var swipe, swipe.touch == touch else { return nil }
    self.swipe = nil
    guard swipe.isLive else { return nil }
    swipe.stroke.move(to: point)
    swipeTrail.fade()
    return swipe.stroke
  }

  /// Drives a whole stroke without a `UITouch`, the way the hold's testing hooks do.
  func swipeForTesting(through points: [CGPoint]) -> Bool {
    let touch = ObjectIdentifier(self)
    guard let first = points.first, let last = points.last,
      case .key(let key)? = target(at: first)
    else { return false }
    beginSwipe(on: key, touch: touch, at: first)
    beginHold(on: key, touch: touch, at: first)
    for point in points.dropFirst() { moveSwipe(touch: touch, to: point) }
    endHold(for: touch)
    guard let stroke = endSwipe(for: touch, at: last) else { return false }
    return onStroke?(stroke) ?? false
  }

  // MARK: - The hold

  /// What a hold on `key` produces, or `nil` for a key that has no hold. **This is the one place
  /// a key becomes an outcome**, so the touch handlers never name a role and a new kind of hold
  /// is a case added here rather than a second machine beside this one.
  private func holdKind(for key: Key) -> Hold.Kind? {
    if case .space = key.role { return .cursor }
    if key.role == Self.dictationHoldRole, holdDictates {
      return .dictation
    }
    // A letter key with alternates, under the case it is currently drawing: `s` and `S` are
    // different offers, and the one to reach is the one on the cap. The eight letters with no
    // alternates fall through to `nil` and stay ordinary keys.
    if let letter = key.letter {
      let drawn = isShifted ? Character(String(letter).uppercased()) : letter
      if let offer = KeyAlternates.offer(for: drawn) { return .alternates(offer, key) }
    }
    return nil
  }

  /// Begins the hold when a finger lands on a key that has one.
  ///
  /// One at a time: a second finger while one is already held would give two anchors for one
  /// outcome, and stock has no such thing either.
  private func beginHold(on key: Key, touch: ObjectIdentifier, at point: CGPoint) {
    guard hold == nil, let kind = holdKind(for: key) else { return }
    hold = Hold(touch: touch, origin: point, kind: kind, timer: nil, live: nil)
    hold?.timer = schedule(after: cursorHoldDelay, repeats: false) { [weak self] in
      self?.armHold()
    }
  }

  /// The delay has elapsed, so the held key's outcome begins. The cursor becomes a trackpad and
  /// the caps fade; the dictation fires once and is done. Each kind sets its own `live`, whose
  /// presence is what tells the lift the hold has taken.
  private func armHold() {
    guard var hold, hold.live == nil else { return }
    hold.timer = nil
    switch hold.kind {
    case .cursor:
      hold.live = .cursor(CursorTrackpad(startingAt: hold.origin.x, at: now(), gain: cursorGain()))
      self.hold = hold
      // The space bar is lit while a finger is on it, and a trackpad is not a pressed key.
      for key in geometry?.keys ?? [] {
        setFill(Self.restingFill(for: key, appearance: returnAppearance), on: key)
      }
      setCursorTrackingAppearance(true)
    case .dictation:
      hold.live = .dictation
      self.hold = hold
      onDictationHold?()
    case .alternates(let offer, let key):
      hold.live = .alternates
      self.hold = hold
      swipe = nil
      presentAlternatesCard(offer, over: key, touch: hold.touch)
    }
  }

  /// The finger moved. Before the hold arms, drifting past the slop cancels it — a finger that
  /// wanders was never holding still, and the key goes back to being an ordinary press. After it
  /// arms, the live outcome reads the movement: the trackpad moves the caret; the dictation has
  /// already meant what it means and lets the finger go where it likes.
  ///
  /// The trackpad's arithmetic — the leftover fraction of a character, and how the finger's
  /// speed changes the gain — is `CursorTrackpad`, where it can be tested without a touch.
  private func moveHold(touch: ObjectIdentifier, to point: CGPoint) {
    guard var hold, hold.touch == touch else { return }
    guard let live = hold.live else {
      // Before the hold arms, only the cursor kind cancels on drift — see
      // `Hold.Kind.cancelsOnPreArmDrift` for why a wobble must not abort the others.
      if hold.kind.cancelsOnPreArmDrift,
        abs(point.x - hold.origin.x) > cursorHoldSlop
          || abs(point.y - hold.origin.y) > cursorHoldSlop
      {
        hold.timer?.invalidate()
        self.hold = nil
      }
      return
    }
    switch live {
    case .cursor(var trackpad):
      let characters = trackpad.move(to: point.x, at: now())
      hold.live = .cursor(trackpad)
      self.hold = hold
      if characters != 0 { onCursorMove?(characters) }
    case .dictation:
      break
    case .alternates:
      // The finger slides along the strip and the highlight follows it. The card reads the
      // finger's x against its own cells, because it is the one that laid them out; the lift
      // then commits whichever cell is lit.
      alternatesCard?.highlight(atX: point.x)
    }
  }

  /// The clock the trackpad's speed is measured against.
  ///
  /// `CACurrentMediaTime` rather than a `Date`: it is monotonic, so a clock change part
  /// way through a drag cannot make the finger look infinitely fast. A property so a test
  /// can hand it a clock it controls, the same way it can shorten the hold delay.
  var now: () -> TimeInterval = { CACurrentMediaTime() }

  /// The curve a drag is measured against, read at the moment a finger arms the trackpad.
  ///
  /// **Read per drag rather than per load**, because the point of making it settable is
  /// that somebody can move a slider in the container app and feel the difference on the
  /// next drag. A keyboard extension is not reloaded when the app writes, so a value
  /// captured at load would be the one from whenever iOS last decided to start this
  /// process. A `UserDefaults` read is cheap and this happens once per hold.
  ///
  /// A property so a test can hand it a curve without a shared container, the same
  /// arrangement as the clock above.
  var cursorGain: () -> CursorGain = { SharedSettings.cursorGain }

  /// What a lifting finger's hold leaves for the lift to do. **`endHold` tears the hold down
  /// and reports this; it does not act on it**, because the tear-down is the same on a lift and
  /// a cancel and the acting is not — a cancelled long-press dismisses its card and commits
  /// nothing. So `touchesEnded` reads this and `touchesCancelled` throws it away.
  private enum LiftOutcome {
    /// The hold never armed: an ordinary press, so the lift types the key it comes up over.
    case type
    /// An armed hold whose work is already done — the trackpad moved the caret as it went, the
    /// dictation fired when it armed — so the lift is swallowed and nothing more happens.
    case swallow
    /// An armed alternates hold, whose outcome is chosen at the lift: commit this character.
    case alternate(Character)
  }

  /// Ends this finger's hold and says what the lift should do. An armed cursor has stopped
  /// being a space bar and an armed dictation is not a newline, so both swallow the lift; an
  /// armed alternates hold hands back the character its card settled on; a hold that never
  /// armed is an ordinary press and still types its key.
  @discardableResult
  private func endHold(for touch: ObjectIdentifier) -> LiftOutcome {
    guard let hold, hold.touch == touch else { return .type }
    hold.timer?.invalidate()
    self.hold = nil
    guard let live = hold.live else { return .type }
    switch live {
    case .cursor:
      setCursorTrackingAppearance(false)
      return .swallow
    case .dictation:
      return .swallow
    case .alternates:
      // Read the character before the card goes, and dismiss the card whether or not there is
      // one to read. A card with no highlighted cell is not a state it can be in, so the
      // fallback is only here to keep the type total.
      let character = alternatesCard?.highlightedCharacter
      dismissAlternatesCard()
      return character.map(LiftOutcome.alternate) ?? .swallow
    }
  }

  // MARK: - The alternates card

  /// Puts the card up over the held key and takes down the teardrop it replaces, the way stock
  /// swaps the key preview for the strip at half a second. The base cell begins highlighted, so
  /// a hold released without moving types the base letter.
  private func presentAlternatesCard(
    _ offer: KeyAlternates.Offer, over key: Key, touch: ObjectIdentifier,
  ) {
    dismissPreview(touch)
    let card = AlternatesCard()
    card.configure(alternatesLayout(for: offer, over: key))
    addSubview(card)
    bringSubviewToFront(card)
    alternatesCard = card
  }

  /// Takes the card down. Idempotent, so the lift and a cancel can both call it.
  private func dismissAlternatesCard() {
    alternatesCard?.removeFromSuperview()
    alternatesCard = nil
  }

  /// Where the card sits and what it draws, for a hold on `key`.
  ///
  /// **Everything the geometry decides is here** — the cell width, whether the cells have to
  /// narrow to stay on screen, where the base cell lands — so the card view only draws what it
  /// is handed and the two cannot each reason about the layout and disagree. SPEC.md A.72.
  ///
  /// The cell is the cap's own width plus a constant, which reproduces both measured widths
  /// exactly; only its width changes with the phone. The base cell is centred on the cap and
  /// the card grows outward to the offer's preferred side, filling one side then the other,
  /// which is `KeyAlternates.strip`'s job. When the strip wants more room than the margins
  /// leave, stock does not truncate: it spans the card the full width and narrows every cell,
  /// giving up the base cell's centring — so this does the same rather than dropping a glyph.
  private func alternatesLayout(
    for offer: KeyAlternates.Offer, over key: Key,
  ) -> AlternatesCard.Layout {
    let cap = key.frame
    let margin = metrics.sideMargin
    let padding = StockMetrics.alternatesCardPadding
    let cellHeight = StockMetrics.alternatesCellHeight
    let idealCell = cap.width + StockMetrics.alternatesCellWidthOverCap
    let count = offer.all.count
    let alternatesCount = offer.alternates.count

    // How many ideal cells fit between the base cell — centred on the cap — and each margin.
    // The base is not counted; these are the rooms `strip` fills on each side.
    let leftEdgeOfBase = cap.midX - idealCell / 2
    let rightEdgeOfBase = cap.midX + idealCell / 2
    let leadingRoom = max(0, Int((leftEdgeOfBase - margin - padding) / idealCell))
    let trailingRoom = max(0, Int((bounds.width - margin - padding - rightEdgeOfBase) / idealCell))

    let cellWidth: CGFloat
    let cardWidth: CGFloat
    let cardLeft: CGFloat
    let strip: (cells: [Character], baseIndex: Int)
    if alternatesCount <= leadingRoom + trailingRoom {
      // It fits: full-width cells, base cell centred on the cap.
      strip = KeyAlternates.strip(
        offer, cellsLeadingOfKey: leadingRoom, cellsTrailingOfKey: trailingRoom)
      cellWidth = idealCell
      cardWidth = CGFloat(count) * cellWidth + 2 * padding
      let centredLeft = leftEdgeOfBase - CGFloat(strip.baseIndex) * cellWidth - padding
      // Clamped so rounding, or a phone too narrow to centre it, keeps the card inside the
      // margins rather than off one edge.
      cardLeft = min(max(centredLeft, margin), bounds.width - margin - cardWidth)
    } else {
      // It does not: the card spans the margins and every cell narrows. All alternates go to
      // the preferred side, so the base sits at the end the strip opens away from — `a`, which
      // opens trailing, ends up leftmost, as A.72 measured.
      cardWidth = bounds.width - 2 * margin
      cellWidth = (cardWidth - 2 * padding) / CGFloat(count)
      cardLeft = margin
      let allLeading = offer.opens == .leading
      strip = KeyAlternates.strip(
        offer,
        cellsLeadingOfKey: allLeading ? alternatesCount : 0,
        cellsTrailingOfKey: allLeading ? 0 : alternatesCount)
    }

    let cardHeight = cellHeight + 2 * padding
    let cardBottom = cap.minY - StockMetrics.alternatesCardGapAboveCap
    // On the top row the gap-above-the-cap would put the card's top above the keyboard's own top
    // edge, and a host clips everything a keyboard extension draws above that edge — the same "no
    // room above the keyboard to rise into" the key preview clamps for. Left unclamped the card lost
    // its upper half off the top (the `o` accents came back cut in two on a device, 2026-09-18).
    // Clamping the top to 0 keeps the whole card inside the view: on a row with room it changes
    // nothing, and on the top row the card sits as high as it can, over the row, rather than off it.
    let cardTop = max(0, cardBottom - cardHeight)
    return AlternatesCard.Layout(
      frame: CGRect(
        x: cardLeft, y: cardTop, width: cardWidth, height: cardHeight),
      cells: strip.cells,
      baseIndex: strip.baseIndex,
      cellWidth: cellWidth,
      cellHeight: cellHeight,
      padding: padding,
      cornerRadius: StockMetrics.alternatesCardCornerRadius,
      letterPointSize: StockMetrics.alternatesLetterPointSize,
    )
  }

  /// Delivers a hold on the trigger key without a `UITouch`, the way the cursor hold's testing
  /// entry does: lands, arms, lifts.
  func fireDictationHoldForTesting() {
    guard let key = geometry?.keys.first(where: { $0.role == Self.dictationHoldRole }) else {
      return
    }
    beginHold(on: key, touch: testingTouch, at: key.center)
    armHold()
    endHold(for: testingTouch)
  }

  /// Fades the caps and takes their glyphs away, or puts them back.
  ///
  /// **Measured as one number in both appearances, which is why it is an alpha and not two
  /// colours.** Stock, 402pt simulator, 2026-09-06: a cap goes `#FFFFFF` to `#F1F3F6` over
  /// a `#E2E4E8` plate in light and `#3D3D3D` to `#2E2E2E` over `#171717` in dark. Both
  /// are the cap composited over the plate at 0.6, to within two values of 255 on every
  /// channel — so the caps are not recoloured, they are faded, and the plate showing
  /// through is what does it. SPEC.md Appendix A.40.
  private func setCursorTrackingAppearance(_ tracking: Bool) {
    for key in geometry?.keys ?? [] {
      guard let cap = keyViews[key.id] as? KeyCap else { continue }
      cap.alpha = tracking ? StockMetrics.cursorTrackingCapAlpha : 1
      cap.contentsAreHidden = tracking
    }
  }

  /// What a resolved target does, in one place, so that a touch-down key and a lift-off
  /// key differ in *when* this is called and in nothing else.
  private func act(on target: Target, at point: CGPoint) {
    switch target {
    case .key(let key):
      // The point is passed on untouched. Rounding it to the key here would throw away
      // the only signal the matcher runs on.
      onKey?(key, point)
    case .bubble(let slot):
      if let text = bubbleText(slot) { onBubble?(slot, text) }
    case .replacement(let text):
      onReplacement?(text)
    case .dictationStop:
      onDictationStop?()
    case .dictationPause(let pauses):
      onDictationPause?(pauses)
    case .turnOffMicrophone:
      onTurnOffMicrophone?()
    }
  }

  override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
    for touch in touches {
      endHold(for: ObjectIdentifier(touch))
      _ = endSwipe(for: ObjectIdentifier(touch), at: touch.location(in: self))
      release(touch)
    }
    if held.isEmpty {
      // A cancellation can arrive for a touch this view never recorded, so the whole
      // plate is put back rather than only the keys it remembers holding down.
      for key in geometry?.keys ?? [] {
        setFill(Self.restingFill(for: key, appearance: returnAppearance), on: key)
      }
    }
  }

  /// Everything a finger going down does, in one place.
  ///
  /// **The buzz is here and not in `touchesBegan`**, for the same reason the preview and
  /// the highlight are: this runs on `target(at:)`'s answer, so a tap cannot buzz and
  /// resolve to nothing, or resolve to a key and stay silent. A bubble does not buzz — the
  /// guard below is the whole of that decision, and stock's behaviour on a suggestion was
  /// not measured, so this follows the keys rather than guessing at the strip.
  private func press(_ target: Target, touch: UITouch) {
    guard case .key(let key) = target else { return }
    feedback.keyWentDown()
    setFill(.color(Self.pressedKeyColor), on: key)
    pressed[ObjectIdentifier(touch)] = key
    if key.role == .delete, deleteRepeatTouch == nil {
      deleteRepeatTouch = ObjectIdentifier(touch)
      startDeleteRepeat(for: key)
    }
    guard let letter = key.letter else { return }
    let view = preview(for: touch)
    view.show(
      String(isShifted ? Character(String(letter).uppercased()) : letter),
      in: previewFrame(above: key),
      over: key.frame,
      metrics: metrics)
  }

  /// Repeats the delete while the key is held. The point reported is the key's own
  /// centre: a repeat is not a strike anybody aimed, and the matcher does not read the
  /// point for a command key anyway.
  private func startDeleteRepeat(for key: Key) {
    deleteRepeat.start { [weak self] in self?.onKey?(key, key.center) }
  }

  /// Schedules on the common run-loop modes rather than the default one.
  ///
  /// `Timer.scheduledTimer` puts a timer in `.default` only, so a run loop that has
  /// switched to tracking stops delivering it. A held key is exactly when that can
  /// happen, and a delete that stops repeating the moment something starts tracking is
  /// the kind of bug that only shows up on a device.
  ///
  /// A `Task` with `Task.sleep` was tried instead and never ran a single tick under the
  /// test host, while the timer does. Whatever the reason, a run loop is what actually
  /// delivers here, so this stays on one.
  private func schedule(
    after interval: TimeInterval, repeats: Bool, _ body: @escaping @MainActor () -> Void,
  ) -> Timer {
    let timer = Timer(timeInterval: interval, repeats: repeats) { _ in
      MainActor.assumeIsolated(body)
    }
    RunLoop.main.add(timer, forMode: .common)
    return timer
  }

  private func stopDeleteRepeat() { deleteRepeat.stop() }

  /// Un-presses whatever this finger was holding and gives up its delete repeat, and
  /// hands back what it was holding. The key released is the one the finger went *down*
  /// on, which is not always the one it comes up over: a finger that slides between keys
  /// leaves the first one lit otherwise.
  ///
  /// The return value is the answer to "did this finger still owe an action" — `nil` for
  /// one whose key already acted as it landed, and for one this view never recorded.
  @discardableResult
  private func release(_ touch: UITouch) -> Target? {
    let id = ObjectIdentifier(touch)
    dismissPreview(for: touch)
    let target = held.removeValue(forKey: id)
    if let key = pressed.removeValue(forKey: id) {
      setFill(Self.restingFill(for: key, appearance: returnAppearance), on: key)
    }
    if deleteRepeatTouch == id {
      deleteRepeatTouch = nil
      stopDeleteRepeat()
    }
    return target
  }

  // MARK: - The palette

  /// Every colour the keyboard draws with, as dynamic colours, so it follows the system
  /// appearance the way the stock keyboard does.
  ///
  /// **There are only three cap colours, and which key it is does not choose between
  /// them.** Every cap on the stock keyboard — letters, shift, delete, `123`, the space
  /// bar — is the same fill; the only cap that differs is the return key, and only when
  /// the field asked it to carry an action word, which stock fills with a fixed blue.
  ///
  /// This replaced a `letterKeyColor` / `commandKeyColor` pair carrying the older iOS
  /// arrangement, where command keys were a visibly darker grey on a light plate. iOS 26
  /// does not do that in either appearance, and the pair was drawing shift, delete, `123`
  /// and return in `#ABB3BD` against stock's white. The pair is gone rather than set to
  /// equal values, because two names for one colour is an invitation to re-diverge them.
  ///
  /// Sampled 2026-09-05 from the stock keyboard and this one photographed in the same
  /// `xcrun simctl io screenshot` on an iPhone 17 Pro simulator, which is what makes the
  /// comparison worth anything: a colour read out of one capture pipeline and rendered
  /// back through another is not a measurement of a difference. Same capture, both
  /// keyboards, brightest pixel in a 9×9 box on a flat part of the cap:
  ///
  ///                     stock       KeyBored 0.0.3 (as shipped)
  ///     plate  dark     #1B1B1D     #1F1F1F
  ///     cap    dark     #404041     #434343
  ///     plate  light    #DFE0E6     #D1D6DB
  ///     cap    light    #FFFFFF     #FFFFFF   (letters and space only)
  ///     command light   #FFFFFF     #ABB3BD
  ///     return  both    #007AFF     — no action fill at all
  ///
  /// The dark values here supersede a set read out of a screenshot taken earlier
  /// the same day, which put the plate at `#1E1E1E` and the caps at `#434343`. Those are
  /// not wrong about that phone; they are a stock keyboard measured through a different
  /// pipeline from the one this keyboard is rendered through, and the three-point offset
  /// between the two sets is exactly the size of that difference. Rendering our own
  /// `#434343` and reading `#434343` back out of the simulator is what says the simulator
  /// capture is faithful, so the simulator pair is the one that can be compared.
  ///
  /// Every value here is now measured, including the pressed state, which this comment
  /// used to call unmeasurable because a static screenshot cannot show a key being held.
  /// A scripted one can: see `pressedKeyColor` below and SPEC.md Appendix A.12. Stock does
  /// lighten a cap on press in dark and darken one in light, and both are measurements.
  /// What the keyboard fills its own plate with so that the plate can be touched.
  ///
  /// This is one colour with one job, and the job is not colour. A keyboard extension
  /// draws in its own process and is composited by another one, and that other process
  /// decides which touches to forward on the strength of what was drawn: a region left
  /// fully transparent is never offered to this process at all, so no amount of hit
  /// testing here can reach it. `hitTest(_:with:)` claiming every point and this fill
  /// covering every point are the same statement made to the two halves of the system,
  /// and the keyboard is only whole when both are made.
  ///
  /// Measured on the simulator, 2026-09-06, taps at x = 30, 34, 38, 40, 42, 44, 46, 50
  /// across the q/w boundary with a probe on the first line of `hitTest`:
  ///
  ///     no fill        six of eight arrive; 42 and 44 never call `hitTest` at all
  ///     `.clear`       six of eight; alpha 0 is the same as no fill
  ///     alpha 1/255    eight of eight, `hitTest` and `touchesBegan` both
  ///
  /// So the alpha is the smallest an eight-bit framebuffer can hold that is not
  /// transparent, which is the whole of the reasoning behind the number: any larger value
  /// would be paint, and this keyboard deliberately does not paint its plate. iOS already
  /// draws the material behind it, that material is the correct colour to within nothing
  /// on both backdrops and in both appearances, and painting a constant over it is the
  /// mistake `KeyboardViewController.clearThePlate` exists to undo. SPEC.md Appendix A.11
  /// for that measurement; the black is arbitrary and only the alpha is load-bearing.
  static let touchableFill = UIColor(white: 0, alpha: 1.0 / 255.0)

  static let plateColor = dynamic(
    light: UIColor(red: 0.875, green: 0.878, blue: 0.902, alpha: 1),
    dark: UIColor(red: 0.106, green: 0.106, blue: 0.114, alpha: 1),
  )
  /// What the paste control is filled with: the host keyboard backdrop it most often sits
  /// on, rather than this project's own plate.
  ///
  /// **A `UIPasteControl` always paints a fill and cannot be made to disappear** — A.59
  /// measured that hiding it costs the silent paste — so the nearest thing to no container
  /// is a container the colour of what is behind it. What is behind it is the *host's*
  /// keyboard backdrop, because the extension paints its own plate `.clear`.
  ///
  /// **This is a decision about which host it disappears in, not a fix.** Measured in
  /// Messages on 2026-09-08, one scan across the strip in each appearance: the backdrop is
  /// `#E1E3E7` light and `#171717` dark, where `plateColor` — which the control used until
  /// now — is `#DFE0E6` and `#1B1B1D`. A.11 has the same `#171717` under Contacts and
  /// Settings, and Safari at `#1B1B1D`. So this matches three hosts and shows faintly in
  /// Safari; a rectangle visible there is this choice and not a regression.
  ///
  /// Its own constant rather than `plateColor` because the two answer different questions.
  /// `plateColor` is what this project paints when it has to paint something, and the
  /// container app draws it; this is a colour borrowed from somebody else's keyboard.
  static let pasteControlFill = dynamic(
    light: UIColor(red: 0.882, green: 0.890, blue: 0.906, alpha: 1),
    dark: UIColor(red: 0.090, green: 0.090, blue: 0.090, alpha: 1),
  )

  /// One cap colour, kept for the places where there is nothing underneath to wash over:
  /// the key preview, which floats above the keyboard and over the host's own content, and
  /// the contrast assertions, which need a colour rather than a material. It is what
  /// `capMaterial` below composites to over stock's Safari-host plate, so the two agree
  /// wherever they can both be applied.
  static let capColor = dynamic(
    light: .white,
    dark: UIColor(red: 0.251, green: 0.251, blue: 0.255, alpha: 1),
  )

  /// What a cap is actually painted with: a material in dark, and plain white in light.
  ///
  /// `capColor` above is one colour, and stock's cap is not one colour — it is a wash over
  /// the keyboard material, so it moves when the host's content behind the keyboard moves,
  /// exactly as the plate does (SPEC.md Appendix A.11). Measured on 2026-09-06 in dark
  /// appearance, this keyboard and stock in the same field minutes apart, identity checked
  /// from the globe's list each time:
  ///
  ///     host                       plate      stock cap
  ///     Safari, the start page     #1B1B1D    #404041
  ///     Contacts, the list         #171717    #3D3D3D
  ///     Settings, the list         #171717    #3D3D3D
  ///
  /// One wash over the plate fits all six channels of those two distinct states, and it is
  /// over-determined rather than fitted: solving `cap = a·C + (1-a)·plate` on the red and
  /// green channels alone gives `a = 0.25` and `C = 175`, and that pair then predicts both
  /// blue values exactly (`0.25·175 + 0.75·29 = 65`, `0.25·175 + 0.75·23 = 61`). So the
  /// dark cap is a quarter of `#AFAFAF` laid over whatever is underneath.
  ///
  /// **Light stays opaque white**, which is not a shortcut: stock's light cap reads
  /// `#FFFFFF` over both light plates measured, white is the ceiling, and there is no
  /// signal in a saturated channel to fit a wash to. Ours is byte-equal to stock there
  /// already (A.6) and a wash could only move it off.
  ///
  /// The container app draws this over its own painted `plateColor`, which is stock's
  /// Safari-host plate, so it composites to `#404041` there — the same pixels it drew
  /// before this existed.
  ///
  /// **Light is no longer this colour on a resting cap; it is `KeyCap.material`.** Stock's
  /// light cap turned out not to be opaque white either — over a red page it reads
  /// `(255, 224, 226)` on a plate of `(255, 146, 150)`, and over five backdrops no colour
  /// with an alpha reproduces it, because it tracks the backdrop's luminance rather than
  /// a channel (SPEC.md A.90). The decision was to use the material effect with the least
  /// transparency that is not none for the keys. So a resting light cap is the chrome material, the most
  /// opaque of the system materials. It reads `(255, 245, 246)` over that red page and
  /// `(247, 249, 249)` over black, against stock's `(255, 224, 226)` and `(234, 235, 237)`:
  /// brighter than stock by about 15 on both, and moving with the backdrop as white never
  /// did. The white here stays for the key preview, which floats over the host's content,
  /// and for the contrast assertions.
  static let capMaterial = dynamic(
    light: .white,
    dark: UIColor(white: 175 / 255, alpha: 0.25),
  )

  /// The return key when the field asked for a word — `Go`, `Search`, `Send`. Fixed
  /// rather than dynamic: stock draws `#007AFF` in both appearances, measured in both.
  /// It is `systemBlue`'s light value, and stock does not switch to the dark one.
  static let actionKeyColor = UIColor(red: 0, green: 0.478, blue: 1, alpha: 1)

  /// The same key with nothing yet to submit, which stock greys out rather than hiding.
  ///
  /// Measured 2026-09-06 on the stock keyboard in a freshly presented Contacts search
  /// field, before any key was struck (SPEC.md Appendix A.13):
  ///
  ///                    fill        glyph      over a plate of
  ///     dark           #747474     #818181    #171717
  ///     light          #C0C2C5     #ADAEB1    #E1E3E6
  ///
  /// The glyph is nineteen units lighter than its cap in dark and nineteen darker in
  /// light — about 1.1:1 either way, which is not a legibility failure to be fixed but the
  /// whole point of a disabled control. `everyCapIsLegibleInBothAppearances` exempts this
  /// pair and says why.
  ///
  /// Opaque, like `pressedKeyColor` and for the same reason: one backdrop per appearance
  /// was measured, which cannot determine a wash. The plate each was read over is recorded
  /// above so the fit can be finished later without re-measuring.
  static let dimmedActionKeyColor = dynamic(
    light: UIColor(red: 192 / 255, green: 194 / 255, blue: 197 / 255, alpha: 1),
    dark: UIColor(white: 116 / 255, alpha: 1),
  )

  static let dimmedActionKeyTextColor = dynamic(
    light: UIColor(red: 173 / 255, green: 174 / 255, blue: 177 / 255, alpha: 1),
    dark: UIColor(white: 129 / 255, alpha: 1),
  )

  /// A cap while a finger is on it. **Both values are now measured**, and both were wrong.
  ///
  /// The comment here used to say a static screenshot cannot show a key being held, so the
  /// dark value was chosen and the light one sampled from an unheld capture. A screenshot
  /// can show it: post the mouse-down, wait, screenshot, then post the mouse-up — the hold
  /// is the interval you control (SPEC.md Appendix A.9). Measured 2026-09-06 on the stock
  /// keyboard, delete held with text in the field so the press actually took, sampled at
  /// four corners of the cap and flat across all of them:
  ///
  ///                    stock       what this drew
  ///     dark           #7D7D7D     #6B6B6B    (18 units too dark)
  ///     light          #C5C5C9     #D9DEE3    (20 units too light, and blue where
  ///                                            stock is very nearly neutral)
  ///
  /// Held opaque rather than washed like `capMaterial`. One backdrop was measured per
  /// appearance, which cannot determine a wash — but it can rule one out: with the
  /// resting wash's own `a = 0.25`, matching `#7D7D7D` over a `#171717` plate would need
  /// `C = 431`, and there is no such colour. So the pressed cap is **not** the resting
  /// wash, and what it is instead is not established.
  ///
  /// The dark value was read over a `#171717` plate and the light one over `#E2E4E8`.
  /// If it turns out to be a wash after all, those are the plates these constants are
  /// exact over.
  static let pressedKeyColor = dynamic(
    light: UIColor(red: 197 / 255, green: 197 / 255, blue: 201 / 255, alpha: 1),
    dark: UIColor(white: 125 / 255, alpha: 1),
  )

  /// The disc behind the emoji panel's lit symbol, and behind an emoji being pressed: `#C6CACF` on a
  /// `#E2E4E8` plate in light, sampled off stock. The dark one is chosen, not sampled.
  static let emojiTabHighlightColor = dynamic(
    light: UIColor(red: 0xC6 / 255, green: 0xCA / 255, blue: 0xCF / 255, alpha: 1),
    dark: UIColor(white: 0.32, alpha: 1),
  )

  /// The card of skin tones. Chosen, not sampled.
  static let emojiCardColor = dynamic(light: .white, dark: UIColor(white: 0.26, alpha: 1))

  /// The glyph on a cap, and the text in the candidate bar. Explicit rather than
  /// inherited: an inherited text colour is what made the letters disappear.
  static let keyTextColor = dynamic(light: .black, dark: .white)

  /// The blue behind the highlighted cell of the alternates card, a different value in each
  /// appearance — the property A.72 measured to differ, `#0088FF`
  /// in light and `#0091FF` in dark. Fixed rather than washed: one backdrop was measured per
  /// appearance, which cannot determine a wash. SPEC.md A.72.
  static let alternatesHighlightColor = dynamic(
    light: UIColor(red: 0, green: 0x88 / 255, blue: 1, alpha: 1),
    dark: UIColor(red: 0, green: 0x91 / 255, blue: 1, alpha: 1),
  )

  /// The bar is dimmer than the caps, and that is a measurement rather than a taste.
  /// Sampled from a stock keyboard beside this one on a phone, 2026-09-05: the
  /// bar's text peaks at `#ABABAB` where a cap glyph peaks at white. Ours was drawing the
  /// bar at full glyph weight, which is what made three candidates read as a sentence.
  ///
  /// The light value is chosen, not sampled — there is no light-mode stock reference — and
  /// it is a dark grey rather than the equivalent dimming, because dimming it to the same
  /// degree fails the 4.5:1 contrast the tests require against the light plate.
  static let barTextColor = dynamic(
    light: UIColor(white: 0.25, alpha: 1),
    dark: UIColor(white: 0.671, alpha: 1),
  )

  /// The rule between two bar slots. `#323234`, read out of an empty Contacts search field
  /// on a stock keyboard in dark appearance, where the two rules stand at x 399-401 and
  /// 801-803 in a 1206px capture. Light reads `#B8B8B8`, at x 400-402 in the same field,
  /// running y 1659-1730 - 72 rows, the same height as dark. SPEC.md A.4 has both.
  static let barDividerColor = dynamic(
    light: UIColor(white: 184 / 255, alpha: 1),
    dark: UIColor(red: 50 / 255, green: 50 / 255, blue: 52 / 255, alpha: 1),
  )

  /// The text of the word a boundary takes. Stock's stems read `(44, 46, 49)` in its pill
  /// against `(54, 56, 59)` outside it in light, and `(255, 255, 255)` against `(172, 172,
  /// 172)` in dark: the taken word at the primary label colour, the offers dimmer. A.86.
  /// The pill itself is gone (`takenFont`); the colour it lifted the word to stays.
  static let takenTextColor = dynamic(
    light: UIColor(white: 0.18, alpha: 1),
    dark: UIColor(white: 1, alpha: 1),
  )

  private static func dynamic(light: UIColor, dark: UIColor) -> UIColor {
    UIColor { traits in traits.userInterfaceStyle == .dark ? dark : light }
  }

  /// The background a cap of this key should have when it is not pressed. The return key
  /// is the only cap whose colour depends on anything.
  static func restingFill(for key: Key, appearance: ReturnKeyAppearance = .plain) -> KeyCap.Fill {
    guard key.role == .newline else { return .resting }
    switch appearance {
    case .plain: return .resting
    case .action: return .color(actionKeyColor)
    case .dimmedAction: return .color(dimmedActionKeyColor)
    }
  }

  /// What a cap draws its glyph in. White on the action return key in both appearances,
  /// because that cap is blue in both; and barely distinguishable from its own cap when
  /// that key is dimmed, because that is what stock draws.
  static func foregroundColor(
    for key: Key, appearance: ReturnKeyAppearance = .plain
  ) -> UIColor {
    guard key.role == .newline else { return keyTextColor }
    switch appearance {
    case .plain: return keyTextColor
    case .action: return .white
    case .dimmedAction: return dimmedActionKeyTextColor
    }
  }
}

/// One key cap. A view rather than a button so that the touch handling stays in one
/// place and every touch reports its position, which a `UIControl` action would not.
/// The bubble that rises from a key while a finger is on it.
///
/// It is a shape rather than a rounded label, because stock's is a teardrop: a bulb above
/// the key joined to it by a narrower stem, so the two read as one object rather than as
/// a rectangle floating over another rectangle. The proportions are measured and live in
/// `StockMetrics.preview…InCaps`; this draws them.
///
/// One of these belongs to one finger. See `KeyboardView.previews` for why that is the
/// unit, which is a story about a bug that was holding another bug up.
final class KeyPreview: UIView {
  private let label = UILabel()
  private let shape = CAShapeLayer()
  /// The key this preview belongs to, in the preview's own coordinates.
  ///
  /// Not a width and a height, which is what it used to be, because those two numbers can
  /// only say where the key is if the preview is centred over it — and on the outermost
  /// columns it is not. Carrying the rectangle makes an off-centre preview expressible and
  /// a wrongly-placed foot not.
  private var cap: CGRect = .zero

  /// The sizes of the keyboard this preview rose from: its outline and its letter's size are
  /// the posture's, and stock's landscape preview is not portrait's scaled. SPEC.md A.95.
  /// `nil` until the first `show`, and a preview that has never been shown draws nothing.
  private var metrics: KeyboardMetrics?

  override init(frame: CGRect) {
    super.init(frame: frame)
    isUserInteractionEnabled = false
    backgroundColor = .clear
    shape.fillColor = KeyboardView.capColor.cgColor
    layer.addSublayer(shape)
    label.textAlignment = .center
    label.textColor = KeyboardView.keyTextColor
    addSubview(label)
  }

  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  /// The face and size the letter is presently drawn in, so that a test can say the preview
  /// and the cap it rose from are set in the same one. Read after `show(_:in:over:)`; the
  /// font is chosen during layout rather than when the text is set.
  var letterFontForTesting: UIFont? { label.font }

  /// Puts this preview over a key, with the letter that key is currently drawing.
  ///
  /// The key's own rectangle comes in rather than being derived from the frame, because the
  /// frame is clamped on the top row and at both outer columns, and the shape has to keep
  /// its proportions and find its foot when it is.
  func show(_ text: String, in frame: CGRect, over cap: CGRect, metrics: KeyboardMetrics) {
    self.cap = cap.offsetBy(dx: -frame.minX, dy: -frame.minY)
    self.metrics = metrics
    label.text = text
    self.frame = frame
    setNeedsLayout()
    layoutIfNeeded()
    isHidden = false
  }

  /// The whole outline, in one path: a bulb with soft shoulders whose sides draw in to
  /// meet the cap it belongs to.
  ///
  /// Drawn by hand rather than assembled out of rounded rectangles because stock's is not
  /// two shapes. A bulb plus a parallel stem leaves a step where they meet and is 14px too
  /// wide per side by the time it reaches the cap; see `StockMetrics.previewTaperTopInCaps`
  /// for what was measured and what is approximated.
  private func teardrop(_ outline: PreviewShape) -> UIBezierPath {
    let capTop = bounds.maxY - cap.height
    let taperTop = capTop - outline.taperTop
    let taperBottom = capTop + outline.taperBottom
    let pull = outline.pull
    let capLeft = cap.minX
    let capRight = cap.maxX
    // The shoulders cannot be rounder than the straight part of the side is long, which
    // is what would happen if a phone ever gave the preview less room than it wants.
    let shoulder = min(
      StockMetrics.previewBulbCornerRadius, (taperTop - bounds.minY) / 2, bounds.width / 2)
    let foot = min(StockMetrics.capCornerRadius, cap.width / 2)

    let path = UIBezierPath()
    path.move(to: CGPoint(x: bounds.minX, y: bounds.minY + shoulder))
    path.addArc(
      withCenter: CGPoint(x: bounds.minX + shoulder, y: bounds.minY + shoulder),
      radius: shoulder, startAngle: .pi, endAngle: .pi * 1.5, clockwise: true)
    path.addLine(to: CGPoint(x: bounds.maxX - shoulder, y: bounds.minY))
    path.addArc(
      withCenter: CGPoint(x: bounds.maxX - shoulder, y: bounds.minY + shoulder),
      radius: shoulder, startAngle: .pi * 1.5, endAngle: 0, clockwise: true)
    path.addLine(to: CGPoint(x: bounds.maxX, y: taperTop))
    path.addCurve(
      to: CGPoint(x: capRight, y: taperBottom),
      controlPoint1: CGPoint(x: bounds.maxX, y: taperTop + pull),
      controlPoint2: CGPoint(x: capRight, y: taperBottom - pull))
    // The bottom of the preview lies over the cap, so it ends the shape the cap does.
    path.addLine(to: CGPoint(x: capRight, y: bounds.maxY - foot))
    path.addArc(
      withCenter: CGPoint(x: capRight - foot, y: bounds.maxY - foot),
      radius: foot, startAngle: 0, endAngle: .pi * 0.5, clockwise: true)
    path.addLine(to: CGPoint(x: capLeft + foot, y: bounds.maxY))
    path.addArc(
      withCenter: CGPoint(x: capLeft + foot, y: bounds.maxY - foot),
      radius: foot, startAngle: .pi * 0.5, endAngle: .pi, clockwise: true)
    path.addLine(to: CGPoint(x: capLeft, y: taperBottom))
    path.addCurve(
      to: CGPoint(x: bounds.minX, y: taperTop),
      controlPoint1: CGPoint(x: capLeft, y: taperBottom - pull),
      controlPoint2: CGPoint(x: bounds.minX, y: taperTop + pull))
    path.close()
    return path
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    guard let metrics else { return }
    let outline = metrics.previewShape(over: cap.size)
    shape.path = teardrop(outline).cgPath
    shape.fillColor = KeyboardView.capColor.resolvedColor(with: traitCollection).cgColor

    // The letter is drawn at stock's size, half again the size of the one on the cap, and
    // centred in a box whose bottom edge is fixed **relative to the cap** and whose top
    // edge is the top of the bulb. See `StockMetrics.previewLetterBoxInCaps` for where the
    // measurement came from.
    //
    // **The anchor is the cap and not the bulb's top, because the bulb's top moves.** On
    // the top row there is no room above the keyboard to rise into, so `previewFrame`
    // clamps the bulb short — and a box of fixed height measured down from a top that has
    // dropped puts the letter that much lower over the cap, which is to say further under
    // the finger. For the rows where the popup bubble is shorter, the letter has to be
    // top-justified, or it stays obscured by the finger. Anchoring the box to the cap does exactly that: the box loses whatever the
    // bulb lost, and the letter rises with the shape instead of staying put in it.
    //
    // **It is one expression and not a special case for the top row**, and on a bulb with
    // its full rise it reduces exactly to the old one — `desired` comes out at
    // `inkInBox` and the frame lands at y = 0. The clamp only ever does anything when the
    // bulb has been shortened.
    //
    // **The arithmetic is on ink, because the measurement was.** SPEC.md section 8.2: a
    // label lays out a line box and the glyph sits inside it off-centre, so a number read
    // off a screenshot has to be applied to the glyph and not to the frame. `inkInBox` is
    // where the ink lands inside the measured box — the line box centred in it, then down
    // from its top by the part of the ascent the capital does not use — and the frame is
    // then placed so the ink arrives where it is wanted.
    let text = label.text ?? ""
    let font = KeyTypeface.font(ofSize: metrics.previewLetterPointSize(for: text))
    label.font = font
    label.textColor = KeyboardView.keyTextColor.resolvedColor(with: traitCollection)

    // **How tall the ink is depends on which letter it is**, and `capHeight` is only right
    // for a capital. Centring a capital's box and then drawing a minuscule in it put the
    // top row's `e` 7.5pt lower than its `E` — under the finger, which is the thing this
    // clamp exists to prevent. So the box comes from the glyph the label is about to draw.
    let ink = Self.inkBox(of: text, in: font)
    let box = outline.letterBox
    let inkInBox = (box - font.lineHeight) / 2 + font.ascender - ink.aboveBaseline
    // Where the ink goes if the bulb has all its room: a fixed height above the cap.
    let desired =
      (bounds.maxY - cap.height) - (outline.rise - inkInBox)
    // And where it goes when it does not: centred in the room the bulb actually has above
    // the cap. `max` rather than `min`, because a larger y is further down — the measured
    // position wins whenever the bulb can hold it, and the clipped one is pushed back down
    // only as far as it must be to sit inside the shape.
    //
    // Measured at 402pt: the top row's bulb has 34.7pt above the cap against 65.9pt on the
    // rows below it, and a capital at this size is 26.6pt of ink, so the letter lands 4.0pt
    // below the bulb's top there and 21.0pt below it everywhere else. Before this it landed
    // 21.0 below on every row, which on the clipped one left it 15.3pt above the cap
    // instead of 44.9pt — under the finger, which is what was reported.
    let roomAboveCap = bounds.maxY - cap.height
    let inkTop = max((roomAboveCap - ink.height) / 2, desired)
    label.frame = CGRect(x: 0, y: inkTop - inkInBox, width: bounds.width, height: box)
  }

  /// What the drawn letter actually puts on the screen: how far its ink reaches above the
  /// baseline, and how tall it is.
  ///
  /// Asked of the font rather than approximated, because no single metric is right for
  /// every letter — `E` reaches the cap height, `e` only the x-height, `d` has an ascender
  /// and `y` a descender. A rule written in terms of `capHeight` centres a capital and
  /// leaves everything else low by the difference.
  ///
  /// **This changes only the clipped rows.** On a bulb with all its room the layout below
  /// reduces to `roomAboveCap - rise`, in which this cancels out; it is the clamp, which
  /// centres the ink in the room there is, that has to know how tall the ink is.
  static func inkBox(of text: String, in font: UIFont) -> (aboveBaseline: CGFloat, height: CGFloat) {
    var characters = Array(text.utf16)
    guard !characters.isEmpty else { return (font.capHeight, font.capHeight) }
    var glyphs = [CGGlyph](repeating: 0, count: characters.count)
    guard CTFontGetGlyphsForCharacters(font, &characters, &glyphs, characters.count) else {
      return (font.capHeight, font.capHeight)
    }
    let rect = CTFontGetBoundingRectsForGlyphs(font, .horizontal, &glyphs, nil, glyphs.count)
    guard !rect.isNull, rect.height > 0 else { return (font.capHeight, font.capHeight) }
    return (rect.maxY, rect.height)
  }
}

/// The long-press alternates card: a rounded row of cells, one per character the held key
/// offers, with one cell highlighted.
///
/// **It draws a finished `Layout` and computes none of its own geometry.** Where the cells go,
/// how wide they are, and where the card sits are facts about the keyboard's own geometry, and
/// `KeyboardView.alternatesLayout` is the one place that knows them; a card that recomputed any
/// of it could disagree with the view that placed it. This view's job is the drawing that A.72
/// measured: the gradient in dark, the flat white in light, the blue highlight, the corner, and
/// no shadow. SPEC.md A.72.
final class AlternatesCard: UIView {
  /// Everything the card draws, computed by `KeyboardView.alternatesLayout`.
  struct Layout {
    /// The card's frame in the keyboard view's coordinates.
    let frame: CGRect
    /// The characters in screen order, the base among them.
    let cells: [Character]
    /// Which cell is the base: lit until the finger moves, and typed if it never does.
    let baseIndex: Int
    let cellWidth: CGFloat
    let cellHeight: CGFloat
    let padding: CGFloat
    let cornerRadius: CGFloat
    let letterPointSize: CGFloat
  }

  private var layout: Layout?
  private var labels: [UILabel] = []
  private var highlightedIndex = 0

  /// The card's own fill, a layer rather than `backgroundColor` because dark is a gradient.
  private let background = CAGradientLayer()
  /// The lit cell.
  private let highlight = CALayer()

  override init(frame: CGRect) {
    super.init(frame: frame)
    isUserInteractionEnabled = false
    backgroundColor = .clear
    background.startPoint = CGPoint(x: 0.5, y: 0)
    background.endPoint = CGPoint(x: 0.5, y: 1)
    background.cornerCurve = .continuous
    layer.addSublayer(background)
    highlight.cornerCurve = .continuous
    layer.addSublayer(highlight)
  }

  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  /// Lays the cells out and lights the base one.
  func configure(_ layout: Layout) {
    self.layout = layout
    highlightedIndex = layout.baseIndex
    frame = layout.frame

    labels.forEach { $0.removeFromSuperview() }
    labels = layout.cells.map { character in
      let label = UILabel()
      label.textAlignment = .center
      label.text = String(character)
      label.font = KeyTypeface.font(ofSize: layout.letterPointSize)
      addSubview(label)
      return label
    }
    setNeedsLayout()
    layoutIfNeeded()
  }

  /// Lights whichever cell the finger's x — in the keyboard view's coordinates — falls in,
  /// clamped to the ends so a finger past the last cell still lights it.
  func highlight(atX x: CGFloat) {
    guard let layout else { return }
    let withinCard = x - frame.minX - layout.padding
    let index = Int((withinCard / layout.cellWidth).rounded(.down))
    let clamped = min(max(index, 0), layout.cells.count - 1)
    guard clamped != highlightedIndex else { return }
    highlightedIndex = clamped
    setNeedsLayout()
  }

  /// The character the lit cell types.
  var highlightedCharacter: Character? {
    layout.map { $0.cells[highlightedIndex] }
  }

  var cellsForTesting: [Character] { layout?.cells ?? [] }
  func cellFrameForTesting(_ index: Int) -> CGRect? {
    guard let layout, labels.indices.contains(index) else { return nil }
    return cellFrame(index, layout)
  }

  private func cellFrame(_ index: Int, _ layout: Layout) -> CGRect {
    CGRect(
      x: layout.padding + CGFloat(index) * layout.cellWidth,
      y: layout.padding,
      width: layout.cellWidth,
      height: layout.cellHeight,
    )
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    guard let layout else { return }
    // The layers do not animate their frame with a bounds change; a card is placed once and
    // does not resize, so the implicit animation would only ever be wrong.
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    background.frame = bounds
    background.cornerRadius = layout.cornerRadius
    background.colors = Self.cardColors(dark: traitCollection.userInterfaceStyle == .dark)
    highlight.frame = cellFrame(highlightedIndex, layout)
    highlight.cornerRadius = layout.cornerRadius
    highlight.backgroundColor =
      KeyboardView.alternatesHighlightColor.resolvedColor(with: traitCollection).cgColor
    CATransaction.commit()

    let letterColor = KeyboardView.keyTextColor.resolvedColor(with: traitCollection)
    for (index, label) in labels.enumerated() {
      label.frame = cellFrame(index, layout)
      // The lit cell's letter is white on the blue in both appearances. A.72 measured the
      // card's letters but not this one, so it is stock's behaviour applied rather than a
      // measurement; a device pass can correct it.
      label.textColor = index == highlightedIndex ? .white : letterColor
    }
  }

  /// The card's fill. Light is flat white; dark is the measured top-to-bottom ramp, which a
  /// flat grey does not reproduce. SPEC.md A.72.
  private static func cardColors(dark: Bool) -> [CGColor] {
    guard dark else { return [UIColor.white.cgColor, UIColor.white.cgColor] }
    return [
      UIColor(white: 0x45 / 255, alpha: 1).cgColor,
      UIColor(white: 0x56 / 255, alpha: 1).cgColor,
      UIColor(white: 0x53 / 255, alpha: 1).cgColor,
    ]
  }
}

final class KeyCap: UIView {
  private let label = UILabel()

  /// What the cap is painted with.
  ///
  /// `.resting` is the cap as stock draws it when nothing is happening to it, and it is
  /// two different things in the two appearances: in light, the chrome material, the
  /// least transparent of the system materials, as decided on 2026-09-10
  /// (`KeyboardView.capMaterial` records the measurement behind it);
  /// in dark, the wash `KeyboardView.capMaterial` fits to stock within a unit on four
  /// backdrops (SPEC.md A.11, A.90), which a material would move off. `.color` is
  /// everything else a cap can be: pressed, the blue action return, the dimmed one.
  ///
  /// One property rather than `backgroundColor` and a separate material, so that a cap
  /// showing the material under a pressed colour, or a colour under the material, is not
  /// a state this can be in.
  enum Fill: Equatable {
    case resting
    case color(UIColor)
  }

  var fill: Fill = .resting {
    didSet { applyFill() }
  }

  /// The light resting cap. `.systemChromeMaterialLight` rather than the appearance-
  /// following `.systemChromeMaterial` because only light uses it; dark is the wash.
  private let material = UIVisualEffectView(
    effect: UIBlurEffect(style: .systemChromeMaterialLight))

  private func applyFill() {
    switch fill {
    case .resting:
      let dark = traitCollection.userInterfaceStyle == .dark
      material.isHidden = dark
      backgroundColor = dark ? KeyboardView.capMaterial : .clear
    case .color(let color):
      material.isHidden = true
      backgroundColor = color
    }
  }

  /// What this cap draws, and the only way to set it.
  ///
  /// Not the label, because **the point size follows the text**: stock sets a capital
  /// smaller than a minuscule, so a cap whose letter changes has to change size with it.
  /// Two call sites assign a cap's letter — building the keyboard, and the shift key
  /// changing every letter at once — and when the size was a constant chosen at build
  /// time the second one silently kept the first one's. Going through here means a cap
  /// whose letter and whose size disagree is not a state this can be in.
  var text: String? {
    get { label.text }
    set {
      label.text = newValue
      label.font = KeyTypeface.font(
        for: newValue ?? "", ofSize: metrics.capTextPointSize(for: newValue ?? ""))
      // The font decides where the label's frame goes, so changing the text relaid it out.
      // The cap's own bounds have not moved, so nothing else would ask for this.
      setNeedsLayout()
    }
  }

  /// The colour of the text, which the cap's role and the keyboard's appearance decide.
  var textColor: UIColor? {
    get { label.textColor }
    set { label.textColor = newValue }
  }

  var pointSizeForTesting: CGFloat { label.font.pointSize }

  /// Empties the cap without emptying it of its shape, which is what stock's space-bar
  /// trackpad does to every key at once.
  ///
  /// One property rather than three calls at the trackpad's two edges, because the cap is
  /// the only thing that knows what it is currently drawing: the space bar has a mark and
  /// no letter, a command key has a glyph and no letter, and a letter key is the other way
  /// round. Hiding all three here means a cap that comes back from the trackpad missing
  /// its glyph is not a state this can be in.
  var contentsAreHidden: Bool = false {
    didSet {
      label.isHidden = contentsAreHidden
      glyph.isHidden = contentsAreHidden
      mark.isHidden = contentsAreHidden
      badge.isHidden = contentsAreHidden
      // `layoutSubviews` owns whether the mark fits, and unhiding here would override it
      // for a space bar too narrow to carry one.
      setNeedsLayout()
    }
  }

  /// Command keys that stock draws as a glyph rather than a word — shift, delete, return
  /// and the globe — draw an SF Symbol here instead of text in `label`. A symbol rather
  /// than the nearest Unicode character because the weight is the point: stock's shift is
  /// a heavier outlined arrow than `⇧` renders at any size, which is visible in a
  /// side-by-side and was one of the differences noticed in it.
  let glyph = UIImageView()

  /// The faint corner mark, which only the space bar has. Stock puts a single letter
  /// there; this keyboard puts its name and version instead. It is
  /// its own label rather than `label` with a different alignment because the space bar's
  /// `label` is empty on purpose — stock's space bar is blank — and one label cannot be
  /// both blank in the middle and lettered in the corner.
  let mark = UILabel()

  /// The small corner glyph, which only the return key has, and only while dictation is enabled: a
  /// mic mark saying the key doubles as hold-to-dictate (SPEC.md A.93). Its own
  /// image view rather than the primary `glyph`, because the return key already draws its own glyph
  /// (the return arrow, or a word) and this is a mark beside it, not the thing the key is. Hidden
  /// unless it is given an image.
  let badge = UIImageView()

  /// The keyboard this cap belongs to, which sets the size of what it draws and where the
  /// letter's baseline sits. A cap is rebuilt with its keyboard, so it never changes.
  private let metrics: KeyboardMetrics

  init(frame: CGRect, metrics: KeyboardMetrics) {
    self.metrics = metrics
    super.init(frame: frame)
    layer.cornerRadius = StockMetrics.capCornerRadius
    // Stated rather than inherited: on iOS 26.5 a fresh layer does not answer `.circular`
    // here, and circular is the curve the radius was measured against (SPEC.md A.90).
    layer.cornerCurve = .circular
    // **No shadow, and the way to tell one from an edge is whether it goes darker than
    // the plate.** This cap used to carry `shadowOpacity` 0.3 at a 1pt offset with radius
    // 0, and it was removed. Stock draws none: scanned down a column through a
    // cap's bottom edge on an iPhone 17 Pro at 402pt, stock goes white `#FFFFFF` to one
    // blend pixel `#F0F1F4` to plate `#E2E3E7` in light, and `#3D3D3D` to `#282828` to
    // plate `#171717` in dark — every value between the cap and the plate, which is what
    // antialiasing a rounded corner looks like. Ours put three pixels of `#9D9EA1` under
    // a `#E1E3E6` plate in light and `#151515` under a `#171717` plate in dark, both
    // *below* the plate, which no edge can produce and only a shadow can. SPEC.md A.28.
    isUserInteractionEnabled = false
    // The material is the bottom of the stack and clips to the cap's own corner; the cap
    // itself does not clip, so the preview and the alternates card can rise out of it.
    material.frame = bounds
    material.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    material.layer.cornerRadius = StockMetrics.capCornerRadius
    material.layer.cornerCurve = .circular
    material.clipsToBounds = true
    material.isUserInteractionEnabled = false
    addSubview(material)
    applyFill()
    registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (cap: Self, _) in
      cap.applyFill()
    }
    label.textAlignment = .center
    // No autoresizing mask: `layoutSubviews` places this by its baseline rather than by
    // its frame, and a mask would fight it on every bounds change.
    addSubview(label)
    glyph.contentMode = .center
    glyph.frame = bounds
    glyph.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    addSubview(glyph)
    mark.textAlignment = .right
    mark.font = .systemFont(ofSize: StockMetrics.spaceMarkPointSize)
    addSubview(mark)
    badge.contentMode = .center
    addSubview(badge)
  }

  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func layoutSubviews() {
    super.layoutSubviews()
    layOutLabel()

    // The mark sits in the bottom-right corner at stock's inset, and the inset is to the
    // *baseline*, not to the bottom of the line box. Measuring to the line box put it
    // 10px high — the descender — which is the same mistake the key preview's letter made
    // and for the same reason: a label's frame is not where its ink is.
    let size = mark.sizeThatFits(bounds.size)
    let font = mark.font ?? .systemFont(ofSize: StockMetrics.spaceMarkPointSize)
    // **The mark is drawn only when it fits.** A field can make the space bar much
    // narrower than the standard one — an email field's is 278px against 574 — and this
    // mark is ours rather than something stock draws, so it is a courtesy and not a
    // requirement. Right-aligned at a fixed inset it simply started left of the cap and
    // spilled onto the plate, because a cap does not clip. A truncated version number
    // would be worse than none. SPEC.md Appendix A.39.
    mark.isHidden = contentsAreHidden || size.width > bounds.width - 2 * StockMetrics.spaceMarkInset
    mark.frame = CGRect(
      x: bounds.maxX - StockMetrics.spaceMarkInset - size.width,
      y: bounds.maxY - StockMetrics.spaceMarkInset - font.ascender,
      width: size.width,
      height: font.lineHeight)

    // The dictation badge sits in the top-trailing corner, small, out of the way of the primary
    // glyph or word the return key draws in its centre (SPEC.md A.93). It draws its glyph centred in
    // a small square, so the corner inset is to the square rather than to the ink.
    badge.isHidden = contentsAreHidden
    let badgeSide: CGFloat = 18
    badge.frame = CGRect(
      x: bounds.maxX - StockMetrics.spaceMarkInset - badgeSide,
      y: StockMetrics.spaceMarkInset,
      width: badgeSide,
      height: badgeSide)
  }

  /// Puts the letter's baseline where stock puts it, rather than centring a line box.
  ///
  /// **A label centres its line box, and a line box is not where the ink is** — SPEC.md
  /// section 8.2, the same mistake the key preview's letter and the space bar's mark each
  /// made once. Filling the cap with the label put the baseline wherever the font's ascent
  /// and descent happened to leave it, which is a different place for every point size; so
  /// the moment A.32 gave capitals and minuscules their own sizes, the two states sat at
  /// two different heights and both of them below stock — 4px and 7px, on every row.
  ///
  /// Stock's baseline is `KeyboardMetrics.capBaselineBelowCenter` under the cap's centre, and
  /// asking for it directly is what makes the placement independent of the size rather
  /// than a consequence of it.
  private func layOutLabel() {
    let font = label.font ?? KeyTypeface.font(ofSize: metrics.capTextPointSize(for: ""))
    // **The frame is exactly one line tall**, which is what makes this exact rather than
    // nearly right. A label given a taller frame centres its line inside it, and where
    // that centring puts the baseline is the label's business and not a number this can
    // compute — the arithmetic for it looks obvious, and got the capital 3px high while
    // the minuscule landed on stock exactly. At `lineHeight` there is nothing to centre
    // and the baseline is `ascender` below the top, the same placement the space bar's
    // mark uses a few lines up.
    let baseline = bounds.midY + metrics.capBaselineBelowCenter
    label.frame = CGRect(
      x: 0, y: baseline - font.ascender, width: bounds.width, height: font.lineHeight)
  }
}
