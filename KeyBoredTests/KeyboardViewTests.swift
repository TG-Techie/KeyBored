// Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
// Licensed under the MIT License. See LICENSE at the repository root.
// This file is permitted to be edited by AI models and agents.

import CoreGraphics
import Testing
import UIKit

@testable import KeyBored

@MainActor
private final class Sink: TextDocument {
  private var contents = DocumentContents()

  var text: String {
    get { contents.text }
    set { contents.replaceAll(with: newValue) }
  }

  var textBeforeInput: String? { contents.before }
  var traits: DocumentTraits = .unspecified

  func insertText(_ text: String) { contents.insert(text) }
  func deleteBackward() { contents.deleteBackward() }
  func moveCursor(byCharacterOffset offset: Int) {
    contents.moveCursor(byCharacterOffset: offset)
  }
}

/// The bar is the only surface where a prediction is visible, so "the controller computed
/// the right three strings" is not the same claim as "the keyboard showed them". These
/// test the second one.
@MainActor
@Test func theViewDrawsTheThreeBubbles() {
  let controller = KeyboardController(
    width: 402, lexicon: EnglishLexicon.make(), document: Sink())
  let view = KeyboardView(frame: CGRect(x: 0, y: 0, width: 402, height: StockMetrics.totalHeight(forWidth: 402)))
  // An empty clipboard, said rather than assumed. Until 2026-09-08 the paste offer was
  // latched away by the first keystroke, so a test that typed could not see the strip carry
  // anything else and these passed whatever the device's pasteboard held. `BarRule` rule 5
  // removed the latch, and both of these then failed on a simulator that happened to have
  // text copied on it. The bubbles are what is under test; the clipboard is a condition of
  // it and now says so.
  view.barRule = BarRule(clipboard: StubClipboard(hasText: false))
  view.apply(controller)

  // Clear the initial auto-shift: these are about how the bar is quoted, not how it is
  // cased. Casing across a commit has its own tests in KeyboardControllerTests.
  let shift = controller.geometry.keys.first { $0.role == .shift }!
  controller.handle(shift, at: shift.center)
  for character in "dont" {
    let key = controller.geometry.key(for: character)!
    controller.handle(key, at: key.center)
  }
  view.apply(controller)

  let titles = view.bubbleTitlesForTesting
  #expect(titles.count == 3)
  // The literal is quoted and the predictions are not: the quotes are how the strip
  // distinguishes "what you typed" from "a word I know". See SPEC.md section 6.1.
  #expect(titles[0] == "\u{201C}dont\u{201D}")
  #expect(titles[1] == "don't")
  #expect(!titles[2].isEmpty)
}

/// Before the first tap all three slots are empty, deliberately. See SPEC.md section 6.1:
/// every slot is a function of the taps, and under a flat prior there is no likelier word
/// to offer, so a pre-filled bar would be an arbitrary three dressed as a prediction.
@MainActor
@Test func theBarIsEmptyBeforeTheFirstTap() {
  let controller = KeyboardController(
    width: 402, lexicon: EnglishLexicon.make(), document: Sink())
  let view = KeyboardView(frame: CGRect(x: 0, y: 0, width: 402, height: StockMetrics.totalHeight(forWidth: 402)))
  view.apply(controller)
  #expect(view.bubbleTitlesForTesting == ["", "", ""])
}

/// The strip above the keys is reserved whether or not there is anything in it, so the
/// rows never shift under the user's fingers when a prediction appears or goes away.
@MainActor
@Test func theStripIsReservedEvenWhenTheBarIsEmpty() {
  let geometry = KeyboardGeometry(width: 402)
  let topRow = geometry.key(for: "q")!
  #expect(topRow.frame.minY == StockMetrics.suggestionBarHeight)
  #expect(StockMetrics.suggestionBarHeight > 30)
}

/// Renders the keyboard with the bar populated and writes it out, so that "the bubbles
/// are visible" can be checked by looking rather than by reading this file. The image
/// lands in the test host's Documents directory; `xcrun simctl get_app_container` finds it.
@MainActor
@Test func renderThePopulatedKeyboard() throws {
  let width: CGFloat = 402
  let controller = KeyboardController(
    width: width, lexicon: EnglishLexicon.make(), document: Sink())
  let view = KeyboardView(frame: CGRect(x: 0, y: 0, width: width, height: StockMetrics.totalHeight(forWidth: width)))
  view.backgroundColor = KeyboardView.plateColor
  view.apply(controller)
  for character in "dont" {
    let key = controller.geometry.key(for: character)!
    controller.handle(key, at: key.center)
  }
  view.apply(controller)
  view.layoutIfNeeded()

  let image = UIGraphicsImageRenderer(bounds: view.bounds).image { _ in
    view.drawHierarchy(in: view.bounds, afterScreenUpdates: true)
  }
  let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
  try image.pngData()!.write(to: directory.appendingPathComponent("keyboard-populated.png"))
}

/// The quotes around the left bubble are presentation and must never reach the text
/// field. Drawn quoted, committed bare — a decoration that could be typed would be a
/// defect rather than a style.
@MainActor
@Test func theLiteralIsDrawnQuotedAndCommittedBare() {
  let document = Sink()
  let controller = KeyboardController(
    width: 402, lexicon: EnglishLexicon.make(), document: document)
  let view = KeyboardView(frame: CGRect(x: 0, y: 0, width: 402, height: StockMetrics.totalHeight(forWidth: 402)))
  // See the note in `theViewDrawsTheThreeBubbles`: since rule 5 an empty clipboard is a
  // condition of any test that reads the bubbles, so it is stated rather than inherited.
  view.barRule = BarRule(clipboard: StubClipboard(hasText: false))
  view.apply(controller)
  let shift = controller.geometry.keys.first { $0.role == .shift }!
  controller.handle(shift, at: shift.center)
  for character in "dont" {
    let key = controller.geometry.key(for: character)!
    controller.handle(key, at: key.center)
  }
  view.apply(controller)

  #expect(view.bubbleTitlesForTesting[0] == "\u{201C}dont\u{201D}")
  controller.commitBubble(.literal, text: controller.bar.literal)
  #expect(document.text == "dont ")
}

/// The three shift states draw three different glyphs, and all three resolve to an image.
///
/// `UIImage(systemName:)` returns nil for a name this SDK does not carry, and a nil image
/// draws an empty cap rather than raising anything — so a mistyped or since-renamed symbol
/// is invisible until somebody looks at a phone. `capslock.fill` in particular was added
/// for the latched state on 2026-09-05 and had never been drawn before.
@MainActor
@Test func eachShiftStateDrawsItsOwnGlyph() {
  let geometry = KeyboardGeometry(width: 402, plane: .letters)
  let view = KeyboardView(
    frame: CGRect(x: 0, y: 0, width: 402, height: StockMetrics.totalHeight(forWidth: 402)))

  var images: [UIImage] = []
  for state in [ShiftState.off, .oneShot, .locked] {
    view.configure(geometry: geometry, shift: state)
    let image = view.shiftGlyphForTesting
    #expect(image != nil, "no glyph for \(state)")
    if let image { images.append(image) }
  }
  #expect(images.count == 3)
  // Three states, three distinct drawings: the latched key must not look like the
  // one-shot key, which is the whole reason the state exists as more than a flag.
  #expect(images[0] !== images[1])
  #expect(images[1] !== images[2])
}

/// Holding delete keeps deleting. SPEC.md section 10 records that it does not accelerate
/// into whole words the way stock does.
@MainActor
@Test func holdingDeleteRepeatsIt() async throws {
  let geometry = KeyboardGeometry(width: 402, plane: .letters)
  let view = KeyboardView(
    frame: CGRect(x: 0, y: 0, width: 402, height: StockMetrics.totalHeight(forWidth: 402)))
  view.configure(geometry: geometry, shift: .off)

  var deletes = 0
  view.onKey = { key, _ in if key.role == .delete { deletes += 1 } }

  // Shortened forty-fold. At stock's real 0.4s and 0.1s this test would spend most of a
  // second measuring how loaded the machine is; what it is here to check is that holding
  // repeats at all, that it waits first, and that letting go stops it.
  view.deleteRepeat.delay = 0.01
  view.deleteRepeat.interval = 0.01

  view.beginHoldForTesting(on: .delete)
  #expect(deletes == 0, "the repeat must wait, or an ordinary tap deletes twice")

  // Waits for three deletes rather than for a fixed stretch of time. A fixed 400ms wait
  // asked how many times a 0.01s timer fires on a loaded machine, and on a machine running
  // two builds and a simulator the answer was two — a real flake, and a measurement of the
  // load rather than of the keyboard. The deadline is generous because it is only there so
  // that a keyboard that does not repeat at all fails instead of hanging.
  let deadline = Date().addingTimeInterval(5)
  while deletes < 3, Date() < deadline {
    try await Task.sleep(for: .milliseconds(10))
  }
  view.endHoldForTesting()
  let held = deletes
  #expect(held >= 3, "\(held) deletes while holding a 0.01s repeat for up to five seconds")

  try await Task.sleep(for: .milliseconds(200))
  #expect(deletes == held, "the repeat kept going after the key was released")
}

/// Renders the latched keyboard so the caps-lock key can be looked at.
///
/// The three shift states have unit tests and the glyphs have one, but neither of those is
/// a picture, and a picture is what says the latched key does not look like the one-shot
/// key. It writes into the simulator's Documents directory beside `keyboard-populated.png`.
///
/// This used to say that driving a real tap at the shift key from a script was impossible.
/// It is not — `tools/keys.sh shift shift` latches caps lock on a running keyboard, and
/// SPEC.md A.9 has the capture. This render is kept anyway: it costs nothing, needs no
/// simulator in a particular state, and fails in CI where a screenshot cannot.
@MainActor
@Test func renderTheLatchedKeyboard() throws {
  let width: CGFloat = 402
  let geometry = KeyboardGeometry(width: width, plane: .letters)
  let view = KeyboardView(
    frame: CGRect(x: 0, y: 0, width: width, height: StockMetrics.totalHeight(forWidth: width)))
  view.backgroundColor = KeyboardView.plateColor
  view.configure(geometry: geometry, shift: .locked)
  view.layoutIfNeeded()

  let image = UIGraphicsImageRenderer(bounds: view.bounds).image { _ in
    view.drawHierarchy(in: view.bounds, afterScreenUpdates: true)
  }
  let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
  try image.pngData()!.write(to: directory.appendingPathComponent("keyboard-capslock.png"))
}

/// **Exactly three keys act as the finger lands, and they are the plane keys.**
///
/// Stated as the whole set rather than as "the plane key resolves on touch-down", because
/// the risk this change carried was never that the plane key would fail to move — it was
/// that the class around it would move with it. Shift, delete, the globe and the return
/// key each have their own argument and none of them was measured, so this fails if any
/// of them is quietly enrolled.
///
/// The caps are named by their labels, which is what a person pressing them sees: `123`
/// on the letters plane, `ABC` and `#+=` on the other two.
@Test func onlyThePlaneKeysActOnTouchDown() {
  var earlyByPlane: [Plane: [String]] = [:]
  for plane in [Plane.letters, .numbers, .symbols] {
    let geometry = KeyboardGeometry(width: 402, plane: plane, inputModeKey: .globe)
    earlyByPlane[plane] = geometry.keys
      .filter { $0.role.resolution == .touchDown }
      .sorted { $0.frame.minX < $1.frame.minX }
      .map { key -> String in
        guard case .plane(let next) = key.role else { return String(describing: key.role) }
        return next == .letters ? "ABC" : (next == .numbers ? "123" : "#+=")
      }
  }
  #expect(earlyByPlane[.letters] == ["123"], "letters plane: \(earlyByPlane[.letters] ?? [])")
  #expect(
    earlyByPlane[.numbers] == ["#+=", "ABC"], "numbers plane: \(earlyByPlane[.numbers] ?? [])")
  #expect(
    earlyByPlane[.symbols] == ["123", "ABC"], "symbols plane: \(earlyByPlane[.symbols] ?? [])")
}

/// A capital is not the same size as a minuscule, and the shift key has to carry the size
/// across with the letter. SPEC.md A.32.
///
/// The half of this that failed in shipped code is the second half. Building the keyboard
/// chose a font once and `setShift` then rewrote every letter's text without touching it,
/// so whichever state the keyboard was built in had the right size and the other one did
/// not. A test that only asked the freshly-built keyboard for its sizes would have passed
/// against that code, which is why this one shifts.
@MainActor
@Test func aCapitalIsDrawnSmallerThanAMinuscule() {
  let geometry = KeyboardGeometry(width: 402, plane: .letters)
  let view = KeyboardView(
    frame: CGRect(x: 0, y: 0, width: 402, height: StockMetrics.totalHeight(forWidth: 402)))
  view.configure(geometry: geometry, shift: .off)

  let lower = view.capForTesting(.letter("q"))
  #expect(lower?.text == "q")
  #expect(lower?.pointSize == StockMetrics.capTextPointSize(for: "q"))

  view.setShift(.oneShot)
  let upper = view.capForTesting(.letter("q"))
  #expect(upper?.text == "Q")
  #expect(upper?.pointSize == StockMetrics.capTextPointSize(for: "Q"))

  // And the direction, so that swapping the two constants is a failure and not a rename.
  #expect(StockMetrics.capTextPointSize(for: "Q") < StockMetrics.capTextPointSize(for: "q"))

  // `123`, `ABC` and the return word are titles rather than glyphs and keep stock's 18pt.
  #expect(StockMetrics.capTextPointSize(for: "123") == StockMetrics.keyTitlePointSize)
  #expect(StockMetrics.capTextPointSize(for: "ABC") == StockMetrics.keyTitlePointSize)
}

/// **A digit is a character on a cap, not a title, and stock sets it at the capital's
/// size.** Shipped through 0.0.19 at the title's 18pt, which measured 17% under stock
/// across every glyph on the numbers plane while `ABC` on the same plane measured exactly
/// right — so a test that only asked about the plane-switch keys would have passed against
/// the defect. SPEC.md A.42.
///
/// It asks the built keyboard rather than the function alone, because the size travels to
/// the cap through `KeyCap.text` and a cap that draws the right character at the wrong size
/// is the failure this is for.
@MainActor
@Test func theNumbersPlaneIsSetAtTheCapitalsSize() {
  let geometry = KeyboardGeometry(width: 402, plane: .numbers)
  let view = KeyboardView(
    frame: CGRect(x: 0, y: 0, width: 402, height: StockMetrics.totalHeight(forWidth: 402)))
  view.configure(geometry: geometry, shift: .off)

  let capital = StockMetrics.capTextPointSize(for: "E")
  for character: Character in ["1", "0", "$", "(", "@", "?", "!"] {
    let cap = view.capForTesting(.letter(character))
    #expect(cap?.text == String(character))
    #expect(cap?.pointSize == capital, "\(character) is set at \(cap?.pointSize ?? 0)")
  }

  // The plane switches on the same plane are titles and stay at 18pt, which is the control
  // that says this was never a global scale error.
  #expect(view.capForTesting(.plane(.letters))?.pointSize == StockMetrics.keyTitlePointSize)
  #expect(view.capForTesting(.plane(.symbols))?.pointSize == StockMetrics.keyTitlePointSize)
}

/// The caps a field adds to the bottom row are single characters too, and stock sets its
/// email-row `@` on the letters plane at the same 53px as its numbers-plane `@`. One rule
/// covers both, and this is the half of it that lives on the letters plane. SPEC.md A.42.
@MainActor
@Test func aFieldsOwnKeysAreSetAtTheCapitalsSize() {
  let geometry = KeyboardGeometry(width: 402, plane: .letters, bottomRow: .emailAddress)
  let view = KeyboardView(
    frame: CGRect(x: 0, y: 0, width: 402, height: StockMetrics.totalHeight(forWidth: 402)))
  view.configure(geometry: geometry, shift: .off)

  #expect(view.capForTesting(.literal("@"))?.pointSize == StockMetrics.capTextPointSize(for: "E"))
  #expect(view.capForTesting(.literal("."))?.pointSize == StockMetrics.capTextPointSize(for: "E"))
}

// MARK: - The space bar's trackpad

/// Builds a keyboard whose space-bar hold arms almost at once, and hands back the space
/// key so a test can put a finger on it.
///
/// The delay is shortened for the same reason the delete repeat's is: at stock's real 0.5s
/// these tests would spend most of a second each measuring how loaded the machine is, and
/// what they are here to check is what happens on either side of the threshold rather than
/// where the threshold is. `StockMetrics.cursorHoldDelay` is where the measured value is
/// asserted.
@MainActor
private func trackpad() -> (KeyboardView, Key) {
  let geometry = KeyboardGeometry(width: 402, plane: .letters)
  let view = KeyboardView(
    frame: CGRect(x: 0, y: 0, width: 402, height: StockMetrics.totalHeight(forWidth: 402)))
  view.configure(geometry: geometry, shift: .off)
  view.cursorHoldDelay = 0.01
  return (view, geometry.keys.first { $0.role == .space }!)
}

/// Waits for the hold to arm, or gives up. Generous, because it exists so that a keyboard
/// whose trackpad never arms fails rather than hangs.
@MainActor
private func waitForTrackpad(_ view: KeyboardView) async throws {
  let deadline = Date().addingTimeInterval(5)
  while !view.isTrackingCursorForTesting, Date() < deadline {
    try await Task.sleep(for: .milliseconds(5))
  }
}

/// Holding the space bar makes it a trackpad, and the whole plate says so.
///
/// The appearance is half of what stock does and it is the half a user sees first, so it
/// is asserted on a key that is not the space bar: every cap fades, not the held one.
@MainActor
@Test func holdingTheSpaceBarFadesTheKeysAndEmptiesThem() async throws {
  let (view, space) = trackpad()

  #expect(view.capAppearanceForTesting(.letter("q"))?.alpha == 1)
  #expect(view.capAppearanceForTesting(.letter("q"))?.contentsHidden == false)

  view.beginCursorHoldForTesting(at: space.center)
  #expect(!view.isTrackingCursorForTesting, "the trackpad armed before the hold elapsed")

  try await waitForTrackpad(view)
  #expect(view.isTrackingCursorForTesting)
  let held = view.capAppearanceForTesting(.letter("q"))
  // Compared with a tolerance because `UIView.alpha` is `CGFloat` over a `Float`, so 0.6
  // comes back as 0.60000002 and an exact comparison is testing the storage.
  #expect(abs((held?.alpha ?? 0) - StockMetrics.cursorTrackingCapAlpha) < 0.001)
  #expect(held?.contentsHidden == true)

  view.endCursorHoldForTesting()
  let lifted = view.capAppearanceForTesting(.letter("q"))
  #expect(lifted?.alpha == 1, "the keys did not come back when the finger lifted")
  #expect(lifted?.contentsHidden == false)
}

/// The caret moves by whole characters and the leftover fraction is kept.
///
/// **The remainder is the point.** Two drags of two thirds of a character each have to
/// move the caret once between them; an implementation that rounds each move to where the
/// finger is throws the fraction away every time and crawls. So this drags in thirds.
@MainActor
@Test func draggingOnTheTrackpadMovesTheCaretByWholeCharacters() async throws {
  let (view, space) = trackpad()
  var moves: [Int] = []
  view.onCursorMove = { moves.append($0) }
  var clock: TimeInterval = 0
  view.now = { clock }

  view.beginCursorHoldForTesting(at: space.center)
  try await waitForTrackpad(view)
  #expect(moves.isEmpty, "arming the trackpad moved the caret on its own")

  // At the slow end of the gain, where a character is a fixed number of points and the
  // remainder is the only thing under test. `clock` is stepped by a whole second between
  // samples so the finger is unambiguously slow; the gain itself is tested separately.
  let step = CursorGain.standard.slowPointsPerCharacter
  for third in 1...3 {
    clock += 1
    view.moveCursorTouchForTesting(
      to: CGPoint(x: space.center.x + step * CGFloat(third) / 3, y: space.center.y))
  }
  #expect(moves == [1], "a character's worth of travel in thirds moved the caret \(moves)")

  // And back the other way, past the character just emitted and one more.
  clock += 1
  view.moveCursorTouchForTesting(
    to: CGPoint(x: space.center.x - step, y: space.center.y))
  #expect(moves == [1, -2], "dragging back moved the caret \(moves)")
}

/// A live trackpad swallows the lift; a hold that never armed does not.
///
/// This asserts the answer `touchesEnded` acts on rather than reaching through a
/// `UITouch`, because a test cannot make one. What it therefore does not cover is the
/// wiring in `touchesEnded` itself.
@MainActor
@Test func aTrackpadDragDoesNotAlsoTypeASpace() async throws {
  let (view, space) = trackpad()

  view.beginCursorHoldForTesting(at: space.center)
  #expect(
    view.endCursorHoldForTesting() == false,
    "a press too short to arm the trackpad must still type its space")

  view.beginCursorHoldForTesting(at: space.center)
  try await waitForTrackpad(view)
  #expect(
    view.endCursorHoldForTesting() == true,
    "lifting off a live trackpad would have typed a space")
}

/// A finger that wanders before the hold elapses was never holding still.
@MainActor
@Test func aFingerThatSlidesOffTheSpaceBarNeverBecomesATrackpad() async throws {
  let (view, space) = trackpad()
  var moves: [Int] = []
  view.onCursorMove = { moves.append($0) }

  view.beginCursorHoldForTesting(at: space.center)
  view.moveCursorTouchForTesting(
    to: CGPoint(x: space.center.x + view.cursorHoldSlop + 1, y: space.center.y))

  // Long enough that a trackpad which was going to arm would have.
  try await Task.sleep(for: .milliseconds(100))
  #expect(!view.isTrackingCursorForTesting, "a wandering finger armed the trackpad")
  #expect(moves.isEmpty)
  #expect(
    view.endCursorHoldForTesting() == false,
    "the cancelled hold swallowed the space it should have typed")
  #expect(view.capAppearanceForTesting(.letter("q"))?.contentsHidden == false)
}

/// The cap beside `123` draws the glyph the system asked for, and the system actually has
/// one under that name.
///
/// Stock's row on iOS 26 is `123`, a smiling face, the space bar and return, with the
/// globe in the strip iOS draws below a keyboard rather than in the row — measured on an
/// iPhone 17 Pro simulator, iOS 26.5, 2026-09-06. SPEC.md Appendix A.45.
@MainActor
@Test func theCapBesideTheNumbersKeyDrawsWhatTheSystemAskedFor() {
  func view(_ inputModeKey: InputModeKey?) -> KeyboardView {
    let width: CGFloat = 402
    let view = KeyboardView(
      frame: CGRect(
        x: 0, y: 0, width: width, height: StockMetrics.totalHeight(forWidth: width)))
    view.configure(
      geometry: KeyboardGeometry(width: width, plane: .letters, inputModeKey: inputModeKey),
      shift: .off,
    )
    return view
  }

  #expect(view(.emoji).capGlyphForTesting(.emoji)?.name == "smiley")
  #expect(view(.globe).capGlyphForTesting(.nextKeyboard)?.name == "globe")

  // Both names have to resolve on the OS running the test. A misspelling draws a blank
  // cap and every assertion about layout above still passes.
  #expect(view(.emoji).capGlyphForTesting(.emoji)?.isDrawn == true)
  #expect(view(.globe).capGlyphForTesting(.nextKeyboard)?.isDrawn == true)

  // And with no cap at all there is nothing to ask about, rather than a hidden one.
  #expect(view(nil).capGlyphForTesting(.nextKeyboard) == nil)
  #expect(view(nil).capGlyphForTesting(.emoji) == nil)
}

/// The gain changes with how fast the finger is going: quick to cover distance, and slow for
/// precision.
///
/// **There is nothing to check this against.** Stock reaches the same feeling by putting
/// the caret at the text position under the finger, which no extension can do, so these
/// assert the shape the constants describe rather than a fidelity to anything.
@Test func theTrackpadTravelsFurtherWhenTheFingerIsMovingFaster() {
  let slow = CursorGain.standard.pointsPerCharacter(atSpeed: 0)
  let fast = CursorGain.standard.pointsPerCharacter(atSpeed: 10_000)
  #expect(slow == CursorGain.standard.slowPointsPerCharacter)
  #expect(fast == CursorGain.standard.fastPointsPerCharacter)
  #expect(fast < slow, "a faster finger has to cover more text per point, not less")

  // Monotonic in between, so there is no speed at which going faster moves you less.
  var previous = slow
  for speed in stride(from: CGFloat(0), through: 1200, by: 50) {
    let step = CursorGain.standard.pointsPerCharacter(atSpeed: speed)
    #expect(step <= previous, "points per character rose at \(speed) pt/s")
    previous = step
  }

  // And the ends are flat rather than extrapolating: a finger slower than slow does not
  // get finer than the precise value, and a flick does not divide by ever less.
  #expect(CursorGain.standard.pointsPerCharacter(atSpeed: -50) == slow)
  #expect(CursorGain.standard.pointsPerCharacter(atSpeed: 1_000_000) == fast)
}

/// The same drag, taken slowly and taken quickly, does not move the caret the same
/// distance — and the quick one moves it further.
@Test func thesSameTravelMovesFurtherWhenItIsFlicked() {
  func characters(overSeconds seconds: TimeInterval, points: CGFloat) -> Int {
    // Ten samples, evenly spaced, which is roughly what a real drag delivers.
    var trackpad = CursorTrackpad(startingAt: 0, at: 0, gain: .standard)
    var total = 0
    for sample in 1...10 {
      let fraction = CGFloat(sample) / 10
      total += trackpad.move(to: points * fraction, at: seconds * Double(fraction))
    }
    return total
  }

  let deliberate = characters(overSeconds: 3, points: 180)
  let flicked = characters(overSeconds: 0.2, points: 180)
  #expect(deliberate == 20, "a slow 180pt drag should be 180/9 characters, got \(deliberate)")
  #expect(
    flicked > deliberate * 2,
    "a flick of the same distance moved \(flicked) against \(deliberate)")
}

/// Two samples carrying the same timestamp neither divide by zero nor lose the movement.
@Test func aSampleWithNoTimeSinceTheLastOneStillMovesTheCaret() {
  var trackpad = CursorTrackpad(startingAt: 0, at: 5, gain: .standard)
  #expect(trackpad.move(to: CursorGain.standard.slowPointsPerCharacter, at: 5) == 1)
}

/// **The emphasis is the decision drawn.** The middle word is set in `takenFont` exactly
/// when the boundary will replace the word, because both read `CandidateBar.takes`; the
/// two rules stay either way. `hrllo` corrects and is emphasised; `hello` stands and is
/// not. SPEC.md I12 and section 6.1.
@MainActor
@Test func theViewEmphasisesTheSlotTheBoundaryTakes() {
  let controller = KeyboardController(
    width: 402, lexicon: EnglishLexicon.make(), document: Sink(), autocorrection: { .standard })
  let view = KeyboardView(frame: CGRect(x: 0, y: 0, width: 402, height: StockMetrics.totalHeight(forWidth: 402)))
  view.barRule = BarRule(clipboard: StubClipboard(hasText: false))
  view.apply(controller)
  let shift = controller.geometry.keys.first { $0.role == .shift }!
  controller.handle(shift, at: shift.center)

  for character in "hrllo" {
    let key = controller.geometry.key(for: character)!
    controller.handle(key, at: key.center)
  }
  view.apply(controller)
  #expect(controller.bar.takes == .primary)
  #expect(view.bubbleTitlesForTesting[1] == "hello")
  #expect(view.isEmphasisingPrimaryForTesting)
  #expect(view.areDividersDrawnForTesting)

  let space = controller.geometry.keys.first { $0.role == .space }!
  controller.handle(space, at: space.center)
  for character in "hello" {
    let key = controller.geometry.key(for: character)!
    controller.handle(key, at: key.center)
  }
  view.apply(controller)
  #expect(controller.bar.takes == .literal)
  #expect(!view.isEmphasisingPrimaryForTesting)
  #expect(view.areDividersDrawnForTesting)
}
