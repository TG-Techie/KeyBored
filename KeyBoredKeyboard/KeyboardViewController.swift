// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.
//
// References:
//   SPEC.md section 4 for the geometry, PRIVACY.md for what this does with keystrokes.

import UIKit

/// The keyboard extension's principal class, named by `NSExtensionPrincipalClass` in
/// this target's `Info.plist`.
///
/// It is deliberately thin. Everything about what typing *means* — what a space commits,
/// what delete undoes, when a word ends — lives in `KeyboardController` in `Shared/`,
/// where it can be tested and read without installing a keyboard. This file is the
/// plumbing between UIKit and that: a view, a text destination, and a size.
final class KeyboardViewController: UIInputViewController {
  private var keyboardView: KeyboardView!
  private var controller: KeyboardController!

  /// The keyboard's half of the dictation trial: asks the app to listen, types what it
  /// hears, asks it to stop. Which key does that is `KeyboardView`'s; what happens in the
  /// app is `DictationRecorder`'s; this owns neither. SPEC.md A.91.
  private var dictation: DictationClient!

  /// Held so it can be activated once the view is in a window. See `viewDidAppear`.
  private lazy var heightConstraint: NSLayoutConstraint = {
    let constraint = view.heightAnchor.constraint(
      equalToConstant: controller.geometry.metrics.declaredHeight)
    constraint.priority = .required - 1
    return constraint
  }()

  /// Both heights are re-set on every layout pass, because the height stock draws is not
  /// the same on every phone, nor the same way up: see `KeyboardMetrics`.
  private lazy var keyboardViewHeight = keyboardView.heightAnchor.constraint(
    equalToConstant: controller.geometry.metrics.declaredHeight)


  override func viewDidLoad() {
    super.viewDidLoad()
    clearThePlate()

    let width = view.bounds.width > 0 ? view.bounds.width : UIScreen.main.bounds.width
    controller = KeyboardController(
      width: width,
      lexicon: EnglishLexicon.make(),
      document: ProxyDocument(proxy: textDocumentProxy),
      emojiMemory: EmojiMemory(storage: FileEmojiUseStorage()),
    )
    // Read straight off the shared container, before the first frame, because it is
    // already there: the phone's words were gathered on an earlier presentation or by the
    // app, and nothing about them needs asking for again. The asynchronous half below is
    // only for the case where iOS's answer differs from what is stored.
    controller.derivedWords = DerivedWords.entries()

    keyboardView = KeyboardView(frame: view.bounds)
    keyboardView.onKey = { [weak self] key, point in
      guard let self else { return }
      // The globe is the one key the controller cannot service, and it is also the one key
      // this view never sees a touch for: `wireInputModeKey` below puts
      // an invisible control over it and UIKit hands that control's events straight to
      // `handleInputModeList(from:with:)`, which does both the tap and the long-press
      // keyboard list. The guard is what keeps a stray report from reaching a controller
      // that has no answer for it.
      guard key.role != .nextKeyboard else { return }
      self.controller.handle(key, at: point)
    }
    keyboardView.wireInputModeKey(
      to: self, action: #selector(handleInputModeList(from:with:)))
    keyboardView.onBubble = { [weak self] slot, text in
      self?.controller.commitBubble(slot, text: text)
    }
    keyboardView.onReplacement = { [weak self] text in
      self?.controller.commitReplacement(text)
    }
    keyboardView.onCursorMove = { [weak self] offset in
      self?.controller.moveCursor(byCharacterOffset: offset)
    }
    keyboardView.onAlternate = { [weak self] character in
      self?.controller.insertAlternate(character)
    }
    keyboardView.onStroke = { [weak self] stroke in
      self?.controller.handle(stroke) ?? false
    }
    keyboardView.wireEmoji(to: controller)
    dictation = DictationClient(
      document: ProxyDocument(proxy: textDocumentProxy),
      store: SharedDictationStore(),
      hasFullAccess: { [weak self] in self?.hasFullAccess ?? false },
      open: { [weak self] url in self?.openContainerApp(url) },
      feedback: DictationFeedback(view: view),
    )
    dictation.onChange = { [weak self] in
      guard let self else { return }
      self.keyboardView.dictation = self.dictation.status
    }
    keyboardView.onDictationHold = { [weak self] in
      guard let self else { return }
      // A hold that cannot start says so on the strip. The only reason the keyboard can know
      // at this point is Full Access being off, because without it the hold cannot open the
      // app whose screen would otherwise say why. SPEC.md A.91.
      if let block = self.dictation.toggle() {
        self.keyboardView.showDictationNotice(for: block)
      }
    }
    keyboardView.onDictationStop = { [weak self] in self?.dictation.stopDictation() }
    keyboardView.onDictationPause = { [weak self] pauses in self?.dictation.setPaused(pauses) }
    keyboardView.onTurnOffMicrophone = { [weak self] in self?.dictation.turnOffMicrophone() }
    // What the paste button in the bar pastes into, and what makes it live at all. Both
    // lines are load-bearing: the target is where `paste(itemProviders:)` below is found,
    // and the configuration is what tells UIKit this responder can take a string — without
    // it the control draws itself permanently disabled and says nothing about why.
    // SPEC.md Appendix A.48.
    pasteConfiguration = UIPasteConfiguration(forAccepting: NSString.self)
    keyboardView.wirePasteControl(to: self)
    view.addSubview(keyboardView)

    controller.onChange = { [weak self] in self?.render() }
    controller.inputModeKey = hostInputModeKey

    // Written once per load, after the lexicon is built, because the lexicon is the
    // largest thing this extension allocates and the interesting question is what is
    // left afterwards. A simulator answers 0 MB remaining and that is not a failure —
    // it is the simulator declining to enforce a limit it does not have. Only a real
    // phone answers this one. See `MemoryBudget`.
    MemoryBudget.log("keyboard loaded")

    // An extension does not inherit the stock keyboard's metrics; it declares its own.
    // Matching them is therefore something this project does explicitly, from the
    // measurements in SPEC.md Appendix A.
    //
    // The keyboard view is pinned rather than autoresized, and given the same height, so
    // that it is exactly as tall as the keys it draws whatever the system decides to do
    // with the input view around it. With an autoresizing mask it grew to whatever the
    // input view had become, which put a plate under nothing.
    //
    // Pinned to the bottom rather than the top, which with an equal height is the same
    // layout and says the right thing: this view sits on the bottom of whatever the
    // system gives it. Where the system puts that bottom, and the pixels it keeps for
    // itself — which are not the same number on every phone — is `systemBottomInset`.
    keyboardView.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      keyboardView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      keyboardView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      keyboardView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
      keyboardViewHeight,
    ])

    followSystemAppearance()
    render()
  }

  /// Activating the height constraint is deferred until the view is in a window.
  ///
  /// Activated in `viewDidLoad` it does not survive: `self.view` still has
  /// `translatesAutoresizingMaskIntoConstraints` set, the autoresizing constraints that
  /// generates are at required priority, and a constraint one step below required loses
  /// to them. The keyboard then renders at whatever height the host leaves free — 690
  /// points against the 295 it asks for, measured in the simulator on 2026-09-05 — with
  /// the keys drawn at the top of a plate that reaches most of the way up the screen.
  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    heightConstraint.isActive = true
    // A presentation is what re-arms the dimmed return key, and this is the only notice
    // of one the extension gets. SPEC.md Appendix A.13.
    controller.didPresent()
    loadSystemLexicon()
    reportFullAccess()
    // A dictation the app is still running, or finished while no keyboard was up, is
    // taken over here: the process that started it may be gone (A.91).
    dictation.present()
  }

  /// A dismissal of a keyboard that has been typing a dictation is the person leaving that field, so
  /// the client ends it rather than let the next keyboard replay it elsewhere (A.91).
  override func viewWillDisappear(_ animated: Bool) {
    super.viewWillDisappear(animated)
    dictation.dismiss()
  }

  /// Opens the container app from inside the extension, the way both keyboards do
  /// (`KeyboardExtensionShared/KeyboardExtensionPlumbing.swift`).
  private func openContainerApp(_ url: URL) {
    openThroughResponderChain(url, from: self)
  }

  /// Tells the app what this process can see and it cannot.
  ///
  /// **`hasFullAccess` exists here and nowhere else.** It is a property of
  /// `UIInputViewController`, so the container app has no way to ask iOS the question and
  /// this write is the only route the answer has. It goes out on every presentation rather
  /// than once, because a person can change the switch in Settings while the app sits in the
  /// background and the next thing that happens is the keyboard coming up.
  ///
  /// **A failed write is silent on purpose and is not a fallback.** Apple's guide gives a
  /// keyboard without open access "read-only access to containing app's shared containers",
  /// so the write may simply not land, and the app reads that as not having heard rather
  /// than as `false`. There is nothing to report here and nowhere to report it to: this
  /// process has no screen of its own to fail loudly on, and guessing a value would be the
  /// error state wearing the clothes of a working one.
  private func reportFullAccess() {
    SharedSettings.reportOwnFullAccess(hasFullAccess)
  }

  /// Asks iOS for the supplementary lexicon, and splits it by role.
  ///
  /// **The split is by role, not by content, and nothing is discarded.** An entry whose
  /// `userInput` and `documentText` differ is an expansion — a Text Replacement shortcut —
  /// and goes to `TextReplacements`. Every other entry is a word for a keyboard to
  /// recognise, which on a phone with contacts is mostly the names in them, and goes to
  /// the `systemLexicon` word source. This keyboard used to keep the first kind and drop
  /// the second on the floor, and that was a defect.
  ///
  /// Asked once per presentation, which is the only moment the answer can change without
  /// this process being torn down and is what Apple's own documentation asks for. **There
  /// is no polling here to tune**: iOS hands the list over whether this keyboard asks or
  /// not, so the read is free and only the write is rationed.
  ///
  /// **The completion is marked `@Sendable` on purpose and the hop back is deliberate.**
  /// `UILexicon.entries` is declared main-actor isolated in the SDK, and iOS 26.5 delivers
  /// this completion off the main queue anyway, so the two cannot both be obeyed: left as
  /// the `@MainActor` closure Swift infers inside a `UIInputViewController`, it trapped in
  /// `swift_task_checkIsolatedSwift` and the extension died on every presentation, which
  /// from the outside looks exactly like a globe key that does not work. Reading the
  /// entries off the main actor is the compromise, and the `MainActor.assumeIsolated` below
  /// is where the result rejoins everything else. SPEC.md Appendix A.52. Whoever "cleans
  /// this up" gets six silent crashes back.
  private func loadSystemLexicon() {
    requestSupplementaryLexicon { @Sendable lexicon in
      let supplementary = SupplementaryLexicon(
        pairs: lexicon.entries.map {
          (userInput: $0.userInput, documentText: $0.documentText)
        })
      DispatchQueue.main.async {
        MainActor.assumeIsolated {
          self.controller.textReplacements = supplementary.replacements
          self.storeSystemLexicon(supplementary.words)
        }
      }
    }
  }

  /// Puts the recognition half where the app can show it, and predicts with it from now on.
  ///
  /// **Nothing is written when the source is switched off**, which is what makes Clear
  /// stick: emptying the list while the switch is off leaves it empty, because the next
  /// presentation has nothing to say. And nothing is written when the words match what is
  /// stored, so the app's "last changed" means last changed rather than last looked at.
  ///
  private func storeSystemLexicon(_ words: [String]) {
    guard SharedSettings.isEnabled(.systemLexicon),
      DerivedWords.replace(words, for: .systemLexicon)
    else { return }
    controller.derivedWords = DerivedWords.entries()
  }

  /// The system's only notice that the field being typed into is not what it was.
  ///
  /// It fires for the host's edits and for this keyboard's own; `documentDidChange` is
  /// what tells them apart. Without this override the keyboard cannot see the host clear
  /// a field, and goes on capitalizing — or not — according to what it last typed rather
  /// than what is on screen.
  override func textDidChange(_ textInput: UITextInput?) {
    super.textDidChange(textInput)
    followSystemAppearance()
    controller.documentDidChange()
  }

  override func viewWillLayoutSubviews() {
    super.viewWillLayoutSubviews()
    controller.inputModeKey = hostInputModeKey
    controller.resize(width: view.bounds.width, posture: Posture(traitCollection))
    render()
  }

  /// The appearance follows the system, and `keyboardAppearance` is deliberately ignored.
  ///
  /// This is the survey's one rejected proposal, and it was rejected by measurement rather
  /// than by argument. `UITextInputTraits.keyboardAppearance` looks like the field telling
  /// the keyboard which appearance to draw, and reading it instead of the trait collection
  /// looked like an obvious correction. Then, on a simulator in dark mode on 2026-09-05,
  /// Safari's address bar reported `keyboardAppearance == .light` (raw value 2) while
  /// `traitCollection.userInterfaceStyle` was `.dark` — and **the stock keyboard in that
  /// same field draws dark**, screenshotted side by side. Obeying the field turned this
  /// keyboard white inside a black app; obeying it is what stock does not do.
  ///
  /// The reading: `.light` predates dark mode, apps set it once and never revisited it, and
  /// the system stopped treating it as authoritative. So the trait collection wins, and
  /// `overrideUserInterfaceStyle` stays `.unspecified` — which is where it started, but now
  /// for a reason that was checked rather than by never having asked.
  ///
  /// **Not established:** whether a field asking for `.dark` inside a light app is honoured
  /// by stock. That is the case where the trait would carry real information, and no field
  /// that does it has been found to test against.
  private func followSystemAppearance() {
    view.overrideUserInterfaceStyle = .unspecified
    clearThePlate()
  }

  /// Lets the system's own keyboard background show, by refusing to paint over it.
  ///
  /// `UIInputViewController`'s `view` is already a `UIInputView` drawing the keyboard
  /// material, and this keyboard had been painting `KeyboardView.plateColor` on top of it
  /// — a constant over a material. That is why A.4 and A.9 recorded two different values
  /// for stock's light plate and could not decide between them: stock's plate is a blur of
  /// whatever the host has behind the keyboard, and it moves when that moves.
  ///
  /// Measured 2026-09-06 in a Contacts search field, this keyboard against stock in the
  /// same field within a minute, identity confirmed from the globe's long-press list each
  /// time. With the paint gone the two are **the same bytes** on both backdrops and in
  /// both appearances: light `#E1E3E6` over the contact list and `#E2E4E8` over the empty
  /// "No Results" state, dark `#171717` over both. The painted constant was `#DFE0E6`,
  /// which matched neither. SPEC.md Appendix A.11.
  ///
  /// `plateColor` is kept: the container app's preview draws the keyboard on an ordinary
  /// view with no material behind it, and there it is still the right colour to paint.
  private func clearThePlate() {
    view.backgroundColor = .clear
  }

  /// What the system is offering as a way off this keyboard, read fresh each time.
  ///
  /// A keyboard added or removed while the extension is loaded changes the answer, so this is
  /// computed rather than read once in `viewDidLoad`. `InputModeKey` carries the reasoning.
  private var hostInputModeKey: InputModeKey {
    InputModeKey.forHost(needsSwitchKey: needsInputModeSwitchKey)
  }

  /// The height is part of what is drawn: the emoji panel is taller than the keys, as stock's is.
  private func render() {
    let height = controller.geometry.metrics.declaredHeight + controller.heightOverTheKeys
    if heightConstraint.constant != height {
      keyboardViewHeight.constant = height
      heightConstraint.constant = height
    }
    keyboardView.apply(controller)
  }

  /// What a tap on the bar's paste button sends here.
  ///
  /// **The item providers are the whole of what arrives, and reaching for
  /// `UIPasteboard.general` instead would undo the point of the control.** iOS hands the
  /// contents over precisely because the tap was on a button it drew; a read of the
  /// general pasteboard from inside this method is still a read of the general pasteboard,
  /// and A.41 measured what that costs — a modal alert defaulting to Don't Allow Paste.
  ///
  /// Loading is asynchronous and there is no synchronous form, so the insertion is hopped
  /// back to the main actor. A provider that carries no string is dropped in silence
  /// rather than inserting a placeholder: the button only appears when `hasStrings` said
  /// there was text, so this is the clipboard changing underneath the offer, and putting
  /// something in the user's field to say so would be worse than doing nothing.
  override func paste(itemProviders: [NSItemProvider]) {
    guard
      let provider = itemProviders.first(where: { $0.canLoadObject(ofClass: NSString.self) })
    else { return }
    provider.loadObject(ofClass: NSString.self) { [weak self] object, _ in
      guard let text = object as? String, !text.isEmpty else { return }
      Task { @MainActor in self?.controller.insertPastedText(text) }
    }
  }
}
