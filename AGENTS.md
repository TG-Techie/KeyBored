# AGENTS

Notes for anyone, human or agent, working on KeyBored.

## What KeyBored is

**The project is KeyBored; the app is BoreKey.** The repository, the targets and the bundle
identifiers are KeyBored. BoreKey is the only name a person sees: the app on the home screen, and
the keyboard in Settings and on the globe key. It is written once, as `PRODUCT_DISPLAY_NAME` in
`project.yml`, and read back off the bundle by `Branding` in `Shared/Branding.swift`, never as a
literal in an Info.plist or a view.

The built products are named for it too (`BoreKey.app`, and `BoreKey.appex` inside its `PlugIns`),
because `CFBundleName` can only be set through `PRODUCT_NAME`. The Swift modules are not:
`PRODUCT_MODULE_NAME` is pinned to the target names, so `@testable import KeyBored` stays true.
`TEST_HOST` names the product and so is written out in `project.yml`; left to xcodegen's default
it points at a `KeyBored.app` that does not exist, and the symptom is not a build error but the
whole test suite quietly declining to run.

An iOS custom keyboard that looks and measures like the stock iOS keyboard but predicts
mechanistically rather than with a model. It scores each word in its dictionary by how far your
taps landed from where that word's letters are, using the constellation method Ken Kocienda
describes in *Creative Selection*. Three bubbles sit above the keys: the left is exactly what you
typed, the middle is the prediction, the right is the runner-up.

`PRIVACY.md` states what the keyboard does with your keystrokes and gives the commands to verify
each claim. **If a change would make any line of it untrue, that is the change to think hardest
about.**

**Read `SPEC.md` before changing anything.** It carries the domain model, the algorithm, the
measured stock geometry, the tuning constants and the reasoning behind each. Section 8 names the
invariants, and tests cite them by identifier.

**What counts as a bug.** A feature or attribute the stock iOS keyboard has and BoreKey lacks is a
bug, not a feature request. Measure stock yourself before working one: a report is authoritative
that something is wrong, not about what stock does.

## Building and testing

    xcodegen generate
    xcodebuild -scheme KeyBored \
      -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
    xcodebuild -scheme KeyBored -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
      test -skip-testing:'KeyBoredTests/WhisperPipelineTests' \
           -skip-testing:'KeyBoredTests/ParakeetPipelineTests'

**The two pipeline suites are skipped in the inner loop and run before a release.**
`WhisperPipelineTests` and `ParakeetPipelineTests` feed synthesized speech through the real Whisper
and Parakeet models: a model download and a CoreML load each. They are not gated in code, because
`.enabled(if:)` reads the simulator process environment, which xcodebuild does not let the command
line reach. The release runs them explicitly, as the pre-archive gate in `RELEASING.md`:

    xcodebuild -scheme KeyBored -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
      test -only-testing:'KeyBoredTests/WhisperPipelineTests' \
           -only-testing:'KeyBoredTests/ParakeetPipelineTests'

`project.yml` is the source of truth for the project structure and `KeyBored.xcodeproj` is
generated from it, so run `xcodegen generate` after adding or moving files rather than editing the
`pbxproj`.

**Instruments that report success while measuring nothing.** Each of these has cost real time, and
they are one failure: the tell is a count of zero, or identical results, where the thing being
measured is plainly there. Check the count and the spread before the verdict.

- **A `-only-testing:` filter that matches nothing runs zero tests and prints
  `** TEST SUCCEEDED **`.** swift-testing names a free function with its parentheses, so the
  identifier is `KeyBoredTests/someTest()`. Read the `Test run with N tests` line, not the verdict.
- **`grep` without `-a` finds nothing in the simulator runtime**, because many of its files carry
  bytes `grep` treats as binary. Use `grep -a`.
- **`CTFontCreateWithName` refuses a dot-prefixed system font name** (`.SFCompact-Regular`) and
  substitutes Times New Roman, announcing it only in a log line. Load the face through
  `CTFontManagerCreateFontDescriptorsFromURL` and the file on disk, as `tools/facematch.swift` does.
- **A test bundle is built outside the stamping phase**, so `BuildInfo.commit` is `nil` in every
  test. Anything about the stamped value has to be read off a build.
- **Two test runs cannot share a simulator.** Every checkout builds the same bundle identifiers, so
  a second run installs over the first and the two interleave without an error.
- **The test host can be left suspended**, and the run reports it as "The test runner hung before
  establishing connection". `sample` on the host shows it stopped at `_dyld_start`: xcodebuild
  launches it suspended and the resume never arrives. `tools/xctest-resume.sh` runs xcodebuild and
  sends the host `SIGCONT`. Seen with Xcode 26.5 on macOS 27.2.

**A test that renders reads the device's state**, and every piece of that state it depends on is
stated in the test rather than inherited from whoever used the simulator last: appearance
(`xcrun simctl ui <device> appearance`) and the pasteboard (tests of the bubbles pass an explicit
`StubClipboard(hasText: false)`). A value a prior process persisted into the app's
`UserDefaults.standard` cannot be made to read absent in-process on the simulator, because
`removeObject` does not evict cfprefsd's cached copy for a synchronous read; so a default is tested
through a pure function from the stored optional to the effective value, and the store wiring by a
round trip.

**Before measuring a system behaviour, look for the file it is configured from.** Apple's Keyboard
settings strings, the faces stock's keys are set in, and which letters offer long-press alternates
are all on disk in the simulator runtime, readable with `plutil -p`. The interface is the
expensive, lossy view of a file that states the answer. When there is nothing to find, say what you
looked at and go measure.

**Before believing any reading off a device, check that this keyboard is the one on screen.** The
host switches back to stock on its own, and the two are alike in a screenshot. The tell is the space
bar: BoreKey's carries the app's name and version, stock's the language indicator. The globe cycles
only the last two keyboards; long-press it for the list.

**An offline fit reads about a pixel small.** Rasterising a glyph off-device to fit a point size
(`tools/facematch.swift`) has twice landed about a pixel under what the device draws, with the whole
set moving together. An offline fit is where a live step starts and never where it ends.

**Verification happens in a host app, not in the container app.** The container app paints its own
opaque plate and runs in its own process; an extension does neither. A number read there is a
number about the container app.

## Signing and releasing

`RELEASING.md` is the full procedure. The project tracks no `DEVELOPMENT_TEAM`: a signing identity
belongs to whoever is building. To sign, create a gitignored `Local.xcconfig` at the repository
root (`Signing.xcconfig` includes it optionally):

    DEVELOPMENT_TEAM = YOURTEAMID

A green build is not evidence the app installs, and an app that installs is not a keyboard that
types. Run the tests, and then type with it on a simulator in both appearances before any upload.

## Layout

    KeyBored/            container app
    KeyBoredKeyboard/    the keyboard extension
    VoiceKeyboard/       the voice keyboard extension (SPEC.md A.99)
    KeyboardExtensionShared/  plumbing both keyboard extensions compile, and nothing else
    LiveActivity/        the Live Activity extension
    Shared/              geometry, lexicon and matcher, compiled into every target
    Shared/Resources/    the bundled word list and its provenance
    KeyBoredTests/       swift-testing unit tests
    Vendor/              vendored dependencies, see DEPENDENCIES.md

`Shared/` compiles into the app, the extensions and the test bundle, which is why anything in it
that loads a resource uses `Bundle(for:)` rather than `Bundle.main`.

## Nothing machine-specific is committed

**No commit carries information that belongs to one machine or to a private record**: home or
temporary paths, host names, accounts, device and simulator ids, signing ids, session links, message
ids, quotations of private messages, or details of the build machine. Commit messages included.

**A hook enforces it.** Turn the hooks on once per clone:

    git config core.hooksPath .githooks

`.githooks/pre-commit` runs `.githooks/private-info-check` over every line a commit adds, and
`.githooks/commit-msg` runs it over the message (after stripping any agent-session trailer). Patterns
that would publish something by being listed go in `.git/info/private-patterns`, which git does not
track.

## Changes to the keyboard are architectural, never patches

Every change to the keyboard is made so that the finished code reads as though it had been written
correctly from the beginning. The test is whether the defect is still *expressible* afterwards.
Adding a second check beside the first, so that the two now agree, leaves the disagreement possible;
the fix is to arrange the code so that only one of them exists.

The worked example: taps landing in the 6pt gaps between key caps did nothing (no character, no
preview, no highlight), because UIKit chose which view heard a touch before the keyboard's own
resolution ran. What went in was a single touch layer: `KeyboardView.hitTest(_:with:)` claims every
point in its bounds, `target(at:)` is the only code that turns a coordinate into a meaning, and the
insertion, the preview and the highlight are all driven from that one answer.

That fix was necessary and not sufficient. A keyboard extension draws in its own process and is
composited by another, and the compositing process decides which touches to forward by what was
drawn. The gaps were transparent, so the override was answering a question it was never asked.
`KeyboardView.touchableFill` is the same claim made to the other process. Measured: with no fill,
six of eight taps across the q/w boundary arrived; with `.clear`, six of eight; with alpha 1/255,
eight of eight, and the plate reads the same colour either way.

## Business logic is separated from presentation

**The app's business logic lives on the model, never in the views that draw it. A view maps a model
value to a subview and never decides what the value is.** Every string-from-state, action-from-state
and branch on a domain enum is a property or method on an `@Observable` model, and a view reads it.
This is not a directive to build a separate view-model layer: `AppSettings` and `DictationRecorder`
are `@Observable` and shared through `.environment`, and keeping the logic on them is the whole of
it. That separation is what lets two roots, `ContentView` (a single list) and `TabbedRootView` (four
tabs), be thin arrangements of the same section blocks over the same models.

## Nothing unverifiable goes in PRIVACY.md

Every sentence in `PRIVACY.md` is either checkable by the reader against this repository's source,
or is a measurement recorded in `SPEC.md` with the conditions it was taken under. A sentence that is
neither does not go in, however true it seems. A claim awaiting a measurement is out of the file,
not marked pending in it. The honest document is weaker than the reassuring one, and that is the
correct outcome.

## Who the app's text is written for

The audience for every string a person sees is the public: a technical reader who needs enough
context to know what a control does. A footer explains the controls above it, is at most two lines
(`FooterLengthTests` enforces it), and lives in `SettingsFooter`. Apple's Human Interface Guidelines
on writing, settings and toggles, and the Apple Style Guide, decide wording; cite the one that
decided a change. Control labels are title-style and footers are sentences.

### The documents that decide a string

- **HIG, Writing** (`https://developer.apple.com/design/human-interface-guidelines/writing`). On a
  settings footer: "Describe what it does when turned on, and people can infer the opposite." On
  buttons: "it's almost always best to use a verb." On length: "If you can use fewer words, do so."
  On capitals: choose a style for each element type and use it consistently. On "we": "Avoid using
  we altogether."
- **HIG, Settings** (`https://developer.apple.com/design/human-interface-guidelines/settings`):
  "Minimize the number of settings you offer."
- **HIG, Toggles** (`https://developer.apple.com/design/human-interface-guidelines/toggles`): a
  switch in a list row needs no label of its own, because the row gives the context.
- **Apple Style Guide** (`https://support.apple.com/guide/applestyleguide/welcome/web`): "turn on",
  not "enable"; "tap", never "tap on"; lowercase "settings" unless it names the app.
- **A route through Settings on iPhone** (`https://support.apple.com/en-us/102420`) is written as a
  sentence with "then" ("Go to Settings, then tap Privacy & Security"), not with arrows.

iOS's own Keyboard settings rows are title-style ("Auto-Capitalization", "Slide to Type"), read off
`KeyboardSettings.framework/en.lproj/Keyboard~iphone.strings` in the simulator runtime. An option
label is a name, not a sentence, so it takes no comma and no article: "On with preview".

## Coding conventions

- Idiomatic Swift 6, with `SWIFT_STRICT_CONCURRENCY: complete`.
- Friendly, explanatory comments, kept current with the code. A comment that contradicts the code
  is worse than no comment.
- Two-space indentation.
- Trailing comma after the final item when parameters or arguments span multiple lines.
- When an external resource informs a file, put its URL in a `References:` comment block at the top.
- Do not reform code that the requested change does not touch. Spelling fixes are always fine.

## Working standards

- **Record the measurement, not the conclusion.** Where a number came from a measurement, the
  measurement is written down beside it, with its conditions.
- **A claim gets a measurement, not a re-reading.** `SPEC.md` section 5.3 claims the search has no
  data-dependent blowup (invariant I11); there is a test asserting the latency rather than a
  paragraph reasserting the claim.
- **Never assume your conclusions are correct.** A conclusion is true over the region you
  exercised, and nowhere else until you exercise it. State the boundary with the claim.
- **A shared setup line is a shared blind spot.** When a convenience appears in every fixture in a
  group, the state it removes is the state nothing is testing. `SPEC.md` section 8.1 has the account.
