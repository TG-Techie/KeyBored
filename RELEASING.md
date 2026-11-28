<!-- Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com> -->
<!-- Licensed under the MIT License. See LICENSE at the repository root. -->
<!-- This file is permitted to be edited by AI models and agents. -->

# Releasing KeyBored

Everything needed to take a fresh clone to a TestFlight build, written for the person
doing the App Store Connect work themselves.

**What is verified.** Every command below was run on the build machine, and its output is
quoted or described where it matters. As of 2026-09-05 the whole path has been walked once,
end to end: both App IDs registered, store provisioning profiles issued, a distribution
certificate issued, an App Store Connect app record created, and version 0.0.1 build 1
uploaded and accepted for processing. No agreement was presented at any step of that run,
including archive, export, record creation and upload. That is one observed run on an account
whose agreements were already in order, not a claim that none is ever presented.

## What the project emits

Read out of an actual archive with `plutil`, not from `project.yml`:

    app         com.tg-techie.app.keybored
    extension   com.tg-techie.app.keybored.keyboard
    products    BoreKey.app, and BoreKey.appex inside its PlugIns
    display     BoreKey  (CFBundleDisplayName and CFBundleName, from PRODUCT_DISPLAY_NAME)
    version     0.0.2    (CFBundleShortVersionString, MARKETING_VERSION)
    build       1        (CURRENT_PROJECT_VERSION)
    minimum iOS 26.0

The products are named BoreKey too, and that is not cosmetic. `CFBundleName` cannot be
set from an Info.plist. With `GENERATE_INFOPLIST_FILE` on, Xcode writes
`CFBundleName = $(PRODUCT_NAME)` over whatever the hand-written plist says, and there is
no `INFOPLIST_KEY_CFBundleName` to stop it. Builds 0.0.1 through 0.0.5 all shipped
`CFBundleName = KeyBored` for that reason, which is why `PRODUCT_NAME` is now
`$(PRODUCT_DISPLAY_NAME)` for both bundle targets. `PRODUCT_MODULE_NAME` is pinned
beside each one, because the Swift module is not a brand: it is what `@testable import
KeyBored` names, and the project is KeyBored. Read the archived `Info.plist` to check
any of this, never the one in the tree.

The identifiers say KeyBored and the app says BoreKey, on purpose. `KeyBored` was already
taken as an App Store name; a bundle identifier is a separate namespace and is permanent
once a record exists, so it was left alone. The display name is written once, as
`PRODUCT_DISPLAY_NAME` in `project.yml`, and reaches both bundles through
`INFOPLIST_KEY_CFBundleDisplayName`.

The extension's identifier is the app's with `.keyboard` appended, and it has to stay that
way: iOS requires an app extension's bundle identifier to be a child of its containing
app's, and a pair that does not nest is rejected rather than warned about. Both identifiers
are set in `project.yml`. Change them there and regenerate, never in Xcode's UI, or the
next `xcodegen generate` silently reverts the change.

## The repository side

Verified on macOS 26.5 with Xcode 26.5 (17F42) and xcodegen 2.45.4, 2026-09-05.

`KeyBored.xcodeproj` is tracked, so a clone opens in Xcode with no tooling installed. You
only need `xcodegen` (`brew install xcodegen`) if you add, move or rename files, in which
case run `xcodegen generate` rather than editing the `pbxproj`.

**`project.yml` is the source of truth and the `pbxproj` is output.** An edit made to the
generated project, in Xcode's inspector or by hand, survives until the next
`xcodegen generate` and is then gone, with no warning and no conflict. So a build setting
that has to persist goes in `project.yml`, and the symptom of getting this wrong is a
setting that worked yesterday and does not today.

    git clone https://github.com/TG-Techie/KeyBored.git
    cd KeyBored

    # Builds and tests with no signing identity and no Apple account at all.
    xcodebuild -scheme KeyBored \
      -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
    xcodebuild -scheme KeyBored \
      -destination 'platform=iOS Simulator,name=iPhone 17 Pro' test

40 tests, all passing as of 2026-09-05.

### Signing

No `DEVELOPMENT_TEAM` is tracked, deliberately: a signing identity belongs to whoever is
building, not to the repository, and a public repo should not carry one. `Signing.xcconfig`
is wired into both configurations and does nothing but `#include? "Local.xcconfig"`. The `?`
makes it optional, which is why a stranger can clone and build without an account.

Create `Local.xcconfig` at the repository root. It is gitignored, so it will not follow you
into a commit:

    DEVELOPMENT_TEAM = YOURTEAMID

Or supply it per invocation and leave no file behind:

    xcodebuild ... DEVELOPMENT_TEAM=YOURTEAMID

Either works. The file is less to remember if you will archive more than once.

### Before any of it: exercise the transcription pipeline

**Run the Whisper pipeline test on the simulator and read its output. This is a required
pre-archive step for any build that touches dictation.** It feeds synthesized speech through
the real model and the same objects a live dictation uses, and asserts the field text is clean:

    xcodebuild -scheme KeyBored -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
      test -only-testing:'KeyBoredTests/WhisperPipelineTests'

It exists because 0.0.62 shipped a regression that leaked Whisper's special and timestamp
tokens into the field (`<|startoftranscript|><|en|>…<|0.00|>`), and no build log, unit test
or screenshot caught it for three releases. The test reproduces that leak on the current tree
and passes once it is fixed, so a build does not ship until the pipeline has been exercised
with real audio on this machine. The reasoning and the `-skip-testing` inner-loop command are
in `AGENTS.md`.

### Before any of it: type with it

**Type a sentence into another app with this build and read the result back. Do it in dark
appearance and in light.** This is a required step, not a suggestion, and it goes before the
archive because everything after the archive is expensive to redo.

Two defects reached TestFlight that no build log, no unit test and no screenshot of the
keyboard by itself could have caught:

- The letter keys rendered blank in dark appearance. `KeyCap.label` inherited `.label`,
  which is white, on caps that were hard-coded white. Every test passed; the keyboard was
  legible in the container app, which was light.
- Typing inserted nothing at all into a host app. `KeyboardController` held its
  `TextDocument` weakly, and both hosts construct their adapter inline, so it was gone the
  instant `init` returned. Forty tests passed, because every one of them held its fake
  document in a local for the length of the test, an ownership no real host has.

The recipe, on a booted simulator whose id is in `$D`:

    xcodebuild -scheme KeyBored -destination "platform=iOS Simulator,id=$D" \
      -derivedDataPath build/sim CODE_SIGNING_ALLOWED=NO build
    xcrun simctl install "$D" build/sim/Build/Products/Debug-iphonesimulator/BoreKey.app

Add the keyboard once per simulator. It does not appear on its own:

    xcrun simctl spawn "$D" defaults write .GlobalPreferences AppleKeyboards \
      -array en_US@sw=QWERTY com.tg-techie.app.keybored.keyboard
    xcrun simctl spawn "$D" launchctl stop com.apple.SpringBoard

Then open a host with a text field, such as Contacts' search field or Safari's address bar,
and focus it. **Switching to BoreKey is the step that wastes the time if you improvise it.**
Hold the globe in the strip iOS draws below the plate, screenshot the list, measure the
BoreKey row out of that screenshot, and tap it:

    swiftc -O -o tap tools/tap.swift
    HOLD=1200 tools/keys.sh globe
    xcrun simctl io "$D" screenshot list.png
    ./tap <x> <y>          # the BoreKey row, in the Mac's screen points

The list's rows move. When it carries the three keyboard-size buttons along the bottom, every
row above them sits higher, and a tap computed from a list captured without that row lands on
the size buttons and does nothing at all.

**If the row taps and the stock keyboard stays, look for a crash before you look at the tap.**
A keyboard extension that dies in `viewDidAppear` is indistinguishable from a globe key that
does not work. iOS falls back to the stock keyboard silently, with no alert, and the extension's
own log still shows it loading. In one earlier case this cost six rounds of re-measuring the
globe for what turned out to be a main-actor assertion inside a lexicon completion (SPEC.md
Appendix A.52). The crash reports are on the **Mac**, not in the simulator:

    ls -lt ~/Library/Logs/DiagnosticReports/BoreKey-*.ips | head -3

Then type and read the field:

    tools/keys.sh t h e space c a t
    xcrun simctl ui "$D" appearance dark     # and again with: light
    xcrun simctl io "$D" screenshot shot.png

**Check which keyboard you are looking at before you believe the shot.** Stock and BoreKey are
now close enough that neither the palette, the layout, the bar's rules, nor the globe and
dictation strip below the plate, which iOS draws for a custom keyboard as well as for its own,
will tell them apart. What does: the extension's own log line, or a marker drawn in the input
view for one throwaway build. SPEC.md A.9 has the account of a measurement that was taken
on the stock keyboard and reported as ours.

Compare against a screenshot of the stock keyboard. A build log is not evidence of any of
this, and neither is a passing test.

**`CODE_SIGNING_ALLOWED=NO` strips every entitlement, and nothing says so.** The recipe above
uses it because a simulator build does not need an identity. But the product it makes has no
entitlements at all, not even the simulated ones a signed simulator build gets. Anything that
depends on one silently does not work, and `UserDefaults(suiteName:)` is the worst case: with
no app-group entitlement the call still returns a usable object, backed by a fallback private
to each process. So the container app writes a setting, reads it back, and behaves exactly as
though the app group worked, while the keyboard extension in another process sees nothing.
Measured 2026-09-07: three drags under a curve the app had been set to, all three moving the
caret at the shipped rate.

**So a build made this way cannot verify anything about the app group.** Build it the way a
product is built and install that instead:

    xcodebuild -scheme KeyBored -destination "platform=iOS Simulator,id=$D" \
      -derivedDataPath build/simsigned DEVELOPMENT_TEAM=YOURTEAMID build

`codesign -d --entitlements` on the result still prints an empty dict, which is not the check
to use. The simulator carries entitlements beside the signature rather than inside it, so what
proves they were applied is a `-Simulated.xcent` in the target's intermediates. A.46 recorded
that mechanism, and 0.0.21 was the first change that depended on it.

**This has bitten three times, so treat it as a process defect and not as bad luck.** Before
0.0.21 the cursor sliders shipped moving nothing. Later the same trap produced three drags at
the shipped rate under a curve the app had been set to. And the haptics switch appeared to
persist across an app relaunch while nothing crossed to the extension (`SPEC.md` A.51). Every
occurrence looks identical from the app's side, because the app is not the half that fails.

**The check is where the plist is, and it takes one command.** A suite that reached the app
group is written under `Containers/Shared/AppGroup`; a suite that fell back to the process is
written under the app's own `Containers/Data/Application`. Set the setting in the app, then:

    find ~/Library/Developer/CoreSimulator/Devices/$D/data/Containers \
      -name 'group.com.tg-techie.app.keybored.plist'

**A hit under `Data/Application` means the entitlement is not there, and nothing you observed
about that setting crossed processes.** It is faster than reasoning about the build flags, and
it answers the question that matters, which is not "was the entitlement applied" but "did the
value go where both processes can see it".

### The preflight

Between the archive and the export, run it against the built product:

    tools/preflight.sh build/KeyBored-<version>.xcarchive/Products/Applications/BoreKey.app

It exits non-zero and names what is wrong. **Every assertion reads the `.app` rather than the
source**, which is the point: each failure it checks for got past a green build, and several got
past a full passing test suite, because what was wrong was what the build emitted, while the
source said the right thing throughout. The checks are the version stamp against `project.yml`,
the version and build not already spent, the icon and its `Assets.car`, the orientations, the
compliance key, the extension's display name, a clean tree, and the absence of agent-session
trailers in commit messages.

### The archive

    xcodebuild -scheme KeyBored -destination 'generic/platform=iOS' \
      -archivePath build/KeyBored-<version>.xcarchive archive

**That is the whole release archive command: no extra flag, and nothing chained in front of
it.** The store profiles installed for 0.0.47 cover signing, so the plain command signs and
archives without stopping. Two omissions are deliberate, and each one is a failure mode if
added:

- **No `-allowProvisioningUpdates`.** The flag writes to the developer account (below), so it
  is a one-time setup step, not part of a release, and a command that carries it is one anyone
  might copy and run without knowing what it does.
- **No `rm -rf`, `mkdir` or `&&` ahead of it.** A combined command runs as one unit, so a
  destructive step in front of the `xcodebuild` takes the archive down with it if it fails or
  is refused. Give each release its own `build/KeyBored-<version>.xcarchive`, so the previous
  one is never in the way. If a stale archive is worth removing, remove it in its own
  command, so each command does one thing.

**The flag is an account write, run once when the account was set up.**
`-allowProvisioningUpdates` is what first registered the identifiers and issued the profiles.
It writes to the developer account, which is why it is a deliberate one-time step and not part
of a release. On an account where the identifiers are not registered, the plain command fails
in a useful way, naming exactly what is missing:

    error: No profiles for 'com.tg-techie.app.keybored' were found …
    ** ARCHIVE FAILED **

The fix is to run the flagged command once, knowingly, at a terminal where its prompts can be
answered by the account holder:

    xcodebuild -scheme KeyBored -destination 'generic/platform=iOS' \
      -archivePath build/KeyBored-<version>.xcarchive archive -allowProvisioningUpdates

One quirk seen the first time it ran: it registered the identifier and issued the profile, then
failed with `Build input file cannot be found: …/<uuid>.mobileprovision` because the profile was
not on disk yet. Running it again succeeded, and that is not a problem with the project.

**A run that registers nothing is indistinguishable from one that registers everything, by its
exit code.** In one case the same command was run twice, minutes apart, and both printed
`** ARCHIVE SUCCEEDED **` and exited 0. The first registered nothing at all, because the
capability it was meant to register was not yet in the project. The second registered an app
group and attached it to both App IDs. **So report what the run did, never that it succeeded,
and read it off the product rather than the log:**

    codesign -d --entitlements - --xml build/<archive>/Products/Applications/BoreKey.app \
      | plutil -p -
    codesign -d --entitlements - --xml \
      build/<archive>/Products/Applications/BoreKey.app/PlugIns/BoreKey.appex | plutil -p -

The profiles corroborate it as a second instrument. The run that registered nothing signed with
`iOS Team Provisioning Profile: *`, the wildcard. The run that registered the group signed with
`iOS Team Provisioning Profile: <app id>` and `<extension id>`, one per identifier, because a
capability has to live in the profile.

**An archive is signed for development.** Distribution signing happens at export, so an archive
reporting `Signing Identity: "Apple Development: …"` is correct and not a mistake.

### The export

    xcodebuild -exportArchive -archivePath build/KeyBored-<version>.xcarchive \
      -exportOptionsPlist ExportOptions.plist -exportPath out

with an options plist of:

    method          app-store-connect      (this is the Xcode 15+ name for app-store)
    destination     export                 (or upload, see below)
    teamID          YOURTEAMID
    signingStyle    automatic
    uploadSymbols   true

Write that plist somewhere outside the repository, because it carries a team id. For example,
`~/.config/keybored/ExportOptions-upload.plist` is stable across sessions and inside no
repository; the absolute path in the command is the price, and it is a small one.

**Outside means outside, not gitignored.** An ignored file is one `git add -f`, one glob edit or
one `git add -A` away from a team id in a public repository's permanent history, and that history
is the part nobody can fix afterwards. `.gitignore` does list the export-options names, and that
entry is a guard against the mistake rather than a place to keep the file.

**To check that the id has not leaked, never type the id.** Extract it into a shell variable and
grep with the variable, so it reaches neither your terminal history nor a message:

    TEAM=$(plutil -extract teamID raw ~/.config/keybored/ExportOptions-upload.plist)
    git grep -qI -- "$TEAM" && echo LEAK || echo clean
    git log --format='%B' | grep -q -- "$TEAM" && echo LEAK || echo clean
    unset TEAM

The second line covers the tracked tree, and the third covers commit messages, which is the half
that a working-tree grep misses and the half that cannot be undone without a force push.

**Two checks on this page print the id whatever you do, and that is not a leak.** Reading
entitlements off an archive prints `application-identifier`, which begins with the team id, and
`codesign -dvvv` prints the signing identity, which is the developer's name with the id in
brackets after it. Both are checks this document tells you to run. So "never type the id" is
shorthand for the rule and not the whole of it: **what matters is that the id does not reach a
file, a commit or a message.** Seeing it in your own terminal on the way past is expected;
pasting the output of either command into a report is the thing to avoid.

Export before you upload. It separates two failures that otherwise arrive as one: whether the
build can be signed for distribution, and whether it can reach App Store Connect. Check what
actually signed it by asking the artefact rather than the keychain:

    codesign -dvvv Payload/BoreKey.app
    Authority=Apple Distribution: …

`security find-identity` reports the default keychain search list, which is not the same set.
Xcode 26 keeps managed distribution certificates outside it, so that command can show nothing
while a perfectly good certificate is in use.

**Adding a capability takes two provisioning updates, not one, and the second one is easy to
miss.** Development profiles and store profiles are different sets. When an app group was
registered and the development profiles were regenerated with it, the archive succeeded and
`codesign -d --entitlements` read the group correctly off both the app and the appex. Nothing had
asked the store profiles to regenerate, because nothing uses them until an export does, and the
export failed:

    error: exportArchive Provisioning profile "iOS Team Store Provisioning Profile:
    com.tg-techie.app.keybored.keyboard" doesn't include the App Groups capability.
    ** EXPORT FAILED **

**So "the entitlement is in the signed product" is true and does not predict the export.** Both
checks are worth making, and neither substitutes for the other. Expect adding a capability to
need two provisioning updates. The fix is the same flag as the archive's, with the same warning
attached: it writes to the developer account, so the account holder runs it.

**Read the text, never the exit code.** `xcodebuild ... | tail` exits 0 while printing
`EXPORT FAILED`, because the exit code belongs to `tail` rather than to `xcodebuild`. That is
the same silent-success shape as the archive that registered nothing. Redirect to a file and
read it, or check `${PIPESTATUS[0]}`, and in either case grep the output for
`** EXPORT SUCCEEDED **` rather than trusting `$?`.

### The app icon

`KeyBored/AppIcon.icon` is an Icon Composer document: a directory of flat SVG layers plus
`icon.json`. It is added to the project as an explicit file reference rather than by folder
scan, because a folder scan would take it in as a group and `actool` would never see it.

Verify it in the built product rather than in the build log, because a missing icon does not
produce a warning:

    ls build/KeyBored-<version>.xcarchive/Products/Applications/BoreKey.app
    Assets.car   AppIcon60x60@2x.png   AppIcon76x76@2x~ipad.png

    plutil -p …/BoreKey.app/Info.plist | grep CFBundleIconName
    "CFBundleIconName" => "AppIcon"

App Store Connect rejects an upload from an app with no icon, so this has to be true before the
first upload rather than fixed in a later build.

## The account side: App Store Connect

**Observed 2026-09-05.** This section records a run that reached processing, not the documented
flow. Where a step was not exercised, it says so.

1. **Two identifiers**, in Certificates, Identifiers & Profiles, both of type App ID:
   `com.tg-techie.app.keybored` and `com.tg-techie.app.keybored.keyboard`. Neither needs a
   capability enabled at this stage; see the note on entitlements below.
   `-allowProvisioningUpdates` registers these for you, which is what happened in the observed run.

2. **One app record** in App Store Connect, for the app identifier only. The extension does not get
   its own record; it ships inside the app. Without the record, an upload fails with
   `error: exportArchive Error Downloading App Information`, whose real cause appears only in the
   verbose distribution log as `DistributionAppRecordProviderError.missingApp(bundleId: …)`.

   **Xcode's Organizer creates the record itself.** Window ▸ Organizer ▸ Distribute App ▸ App Store
   Connect. When the bundle id has no record, it offers a New App form (name, SKU, primary language)
   and posts it. That is how the record was made in the observed run. `xcodebuild` cannot do it: no
   `-exportOptionsPlist` key or flag exposes it, and an upload without a record dies at the fetch
   step above. So the routes are Organizer, the App Store Connect web UI, or the API with a key.

   The **app name must be unique across the whole App Store**, and the bundle id is a separate
   namespace, so the two need not match. In the observed run the first name tried was rejected with
   `ENTITY_ERROR.ATTRIBUTE.INVALID.DUPLICATE.DIFFERENT_ACCOUNT`, and the record was created under a
   different name.

   Two traps on that screen make the UI disagree with what was actually sent. Setting the name
   through the accessibility API rather than typing it updates the field and the accessibility value
   while Xcode keeps the old string, so a screenshot shows the new name and the request carries the
   old one. And immediately after a successful create, Organizer re-fetches the app list, gets
   `missingApp` for the record it has just made, and shows
   `IDEDistribution.DistributionAppRecordProviderError error 0`. That is a propagation lag reported as
   a failure. **Read the outgoing request and its status in `IDEDistributionAppStoreConnect.log`
   rather than believing the sheet.** The log path is printed in the first line of the distribution
   output.

3. **Agreements.** Apple raises whatever license, tax and banking agreements the account has
   outstanding. The account holder reads and accepts them. A release never accepts one on anyone's
   behalf.

4. **Upload**, once the record exists:

       tools/upload.sh 0.0.26

   or, when more than one archive of that version exists in `build/`, name the one you mean:

       tools/upload.sh 0.0.26 build/KeyBored-0.0.26-07170c9.xcarchive

   It prints what it is about to send, sends it, and exits non-zero unless the output carries both
   `Upload succeeded.` and `** EXPORT SUCCEEDED **`. Processing then takes Apple's own time;
   TestFlight shows the build when it finishes.

   **The script does the upload and nothing else**: not the archive, not the export, not the version
   bump, not the tests. Those are the steps above, and they stay separate commands. "Send this to
   Apple" should mean the same thing every time it runs, and a script that also built the artefact
   would not. The command is nearly identical from release to release, which is why it lives in a
   script at all.

   **What it refuses to do**, each guard standing for a way this has nearly gone wrong:

   - Run without a version in `N.N.N` form, or against an archive that is not there.
   - Send an archive whose `CFBundleShortVersionString` is not the version named, read from both
     `BoreKey.app` and the `BoreKey.appex` inside it. Apple rejects a mismatched pair after the upload
     rather than before it, and a re-archive of the same version is how the wrong artefact gets picked.
   - Send against an options plist whose `destination` is not `upload`, read out of the file rather
     than inferred from its name.
   - Write into an export directory that already exists. It deletes nothing, ever.

   **The one-line command it runs is below, unchanged, so that anyone without the script can still do
   this by hand.** It is the export from the export section, run against a second options plist whose
   `destination` is `upload` rather than `export`. Two files rather than one edited in place means
   "export it and look at it" and "send it to Apple" are different commands, and neither can be run by
   accident while meaning the other. Organizer does the same thing with a UI; the command line is easier
   to read afterwards.

       xcodebuild -exportArchive -archivePath build/KeyBored-<version>.xcarchive \
         -exportOptionsPlist ~/.config/keybored/ExportOptions-upload.plist \
         -exportPath out-upload-0.0.25

   **That is the whole command, and the shape is deliberate.** It was once five things in one call (a
   directory delete, a `cd`, a log redirect, and a `grep` to read the log back). Chained like that, a
   delete ran in the same breath as an upload, and one refusal covered all five at once. Split, each
   command does one thing and is visible on its own. A stale export directory is avoided by exporting to
   a versioned path that does not exist yet, which is what the version in `out-upload-0.0.25` is for.
   `.gitignore` carries `out-*/`, because an exported ipa embeds the provisioning profile and the profile
   carries the team id. A narrower glob once missed a differently named export directory, which left a
   signed ipa untracked, so the glob has to cover every export name the scripts can produce. Read the two
   success lines off the terminal. A log file is not needed for that, and the pipeline should not be
   hiding the text.

   **`-allowProvisioningUpdates` is deliberately not here, and that is a rule rather than a preference.**
   The flag writes to the developer account: it registers identifiers and issues profiles. It would, for
   example, register an app group during an archive without the account holder deciding that, which is
   the account holder's decision and not the build's. Routine uploads have not needed it; several builds
   went up without it. Where a genuinely new identifier or capability
   has to be registered, that is the moment to run the flag knowingly, on the account holder's say-so,
   exactly as the archive section above says.

   **Orientations are checked at upload and nowhere else.** The first upload attempt was rejected outright:

       Invalid bundle. No orientations were specified in the com.tg-techie.app.keybored
       bundle. To support iPad multitasking, specify the "UIInterfaceOrientationPortrait,
       UIInterfaceOrientationPortraitUpsideDown, UIInterfaceOrientationLandscapeLeft,
       UIInterfaceOrientationLandscapeRight" orientations for the
       UISupportedInterfaceOrientations Info.plist key.
       code = 90474

   `KeyBored/Info.plist` now declares all four. Nothing local catches this: the app builds, runs and
   archives without the key. It is the same shape as the missing icon, a manifest key that only App
   Store Connect validates, so check both in the built product before an upload rather than after.

5. **Internal testing** needs no review. External testing needs Beta App Review, and a custom keyboard
   draws attention to what it does with keystrokes. `PRIVACY.md` answers that in the terms a reviewer
   asks it, and every claim in it names the command that checks it.

### What to Test: written at every upload

**Every build carries a filled-in "What to Test" in App Store Connect.** It is a step of the release,
not a courtesy. The upload is not finished while the field is empty, and a build with a blank field
leaves the person installing it to guess.

Write the things to try, phrased as actions a person takes on a phone, and name the field or the plane
where it matters, since half the defects here appear in one place and nowhere else. It is not a
changelog and not a commit list. A reader should be able to read a line, do it, and know whether it
worked.

The example from 0.0.16, for its shape and size:

    Type "isnthere" then a space and check it goes in as "is there".
    Type "together" then a space and check it stays one word.
    Look at where the letter sits inside each key cap and inside the preview bubble that
    pops up while you hold a key, on the top row and on the middle row.

**It is cliff notes of what changed since the last uploaded build**: a few short lines, each one a
difference the person installing the build can go and find.

**It is entered at its own upload, never saved up for several builds.** Writing it in one sitting for
a run of builds leaves each build's entry to be reconstructed from memory. So the text is written before
the upload, to `build/what-to-test-<version>.txt`. `tools/upload.sh` refuses to send without it, and it
prints the text again once the upload succeeds. The upload is reported only with the text saved in App
Store Connect and read back in full. If it cannot be saved, the report of that upload says why.

The field is editable after the upload, so a build already up can have one written for it, and 0.0.16's
was back-filled that way.

### Entitlements: one app group, and Full Access is not requested

`RequestsOpenAccess` is `false` in `KeyBoredKeyboard/Info.plist`. There is one app group,
`group.com.tg-techie.app.keybored`, declared in `KeyBored/KeyBored.entitlements` and
`KeyBoredKeyboard/KeyBoredKeyboard.entitlements`, and registered against both App IDs. **What crosses
it is the cursor gain and nothing else**: five numbers, written by the app's front page and read by the
keyboard. `PRIVACY.md` says so in terms a reader can check against `Shared/SharedSettings.swift`, which
is the only file that opens it. A change that puts anything else through it is a change to what the app
tells its users.

Because a capability has to live in the profile, the identifiers do not sign with the wildcard
`iOS Team Provisioning Profile: *` once the group is registered. Read the entitlements off the built
products rather than off the log; the archive section above has the two commands and the reason.

**Do not write a sentence about what iOS prevents a keyboard from doing without Full Access.** Two claims
of that kind were tested and found false here: Appendix A.41 read the pasteboard from an extension with
`RequestsOpenAccess` false, and A.46 shared a container with the host app on a simulator with the same flag
false. `PRIVACY.md` therefore makes no claim of that kind, and any new sentence about it needs its own
measurement, with its conditions recorded in `SPEC.md`.

## After the upload

Bump `MARKETING_VERSION` in `project.yml`. It is set once under `settings.base` and applies to all three
targets. Then run `xcodegen generate`. App Store Connect refuses a second upload with a version and build
pair it has already seen, and it is easier to bump before archiving than to re-cut. `CURRENT_PROJECT_VERSION`
is the build number and only has to increase within one marketing version, so a new version can start
again at 1.
