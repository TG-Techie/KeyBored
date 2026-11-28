#!/bin/bash
# Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
# Licensed under the MIT License. See LICENSE at the repository root.
# This file is permitted to be edited by AI models and agents.
#
# Send an already-built archive to App Store Connect. Nothing else.
#
#   tools/upload.sh 0.0.26
#   tools/upload.sh 0.0.26 build/KeyBored-0.0.26-07170c9.xcarchive
#
# It does not archive, it does not export for inspection, it does not bump a version and it
# does not run the tests. Those are separate commands in RELEASING.md and they stay separate:
# the thing being approved here is "send this to Apple", and a script that also built the
# thing would mean something different every time it was run.
#
# It deletes nothing. The export directory is versioned so that a stale one is a message to
# read rather than something to remove, and a delete has no business in the same breath as an
# upload. RELEASING.md records the day that lesson was learned.
#
# References:
#   RELEASING.md, "The account side", step 4 — the one-line xcodebuild call this wraps, kept visible there so
#   that somebody without this script can still do it by hand.

set -euo pipefail

readonly OPTIONS_PLIST="$HOME/.config/keybored/ExportOptions-upload.plist"

die() {
  printf 'upload.sh: %s\n' "$1" >&2
  exit 1
}

# MARK: - What we were asked to send

case $# in
  1 | 2) ;;
  *) die "usage: tools/upload.sh <version> [archive-path]" ;;
esac

readonly VERSION="$1"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "version '$VERSION' is not N.N.N"

# The default is the name RELEASING.md archives to. The override exists because a re-archive
# of the same version has to go somewhere else — on 2026-09-07 two archives of 0.0.26 sat in
# build/ at once, one of them superseded, and the version check below cannot tell them apart
# because the version is the thing they agree on. Naming the archive is how you say which.
if [[ $# -eq 2 ]]; then
  readonly ARCHIVE="$2"
else
  readonly ARCHIVE="build/KeyBored-$VERSION.xcarchive"
fi

readonly APP="$ARCHIVE/Products/Applications/BoreKey.app"
readonly APPEX="$APP/PlugIns/BoreKey.appex"

[[ -d "$ARCHIVE" ]] || die "no archive at $ARCHIVE"
[[ -d "$APP" ]] || die "$ARCHIVE has no BoreKey.app in it"
[[ -d "$APPEX" ]] || die "$ARCHIVE has an app with no keyboard in it"
[[ -f "$OPTIONS_PLIST" ]] || die "no upload options at $OPTIONS_PLIST; RELEASING.md says what goes in it"

# MARK: - What to Test is written before the build goes, not saved up for later
#
# What to Test is written once per upload, not batched across several builds in one sitting. So the text has to exist before
# anything is sent, and it is printed again once the upload succeeds, to be saved in App Store
# Connect for this build. RELEASING.md, "What to Test", has the rest.

readonly WHAT_TO_TEST="build/what-to-test-$VERSION.txt"
[[ -s "$WHAT_TO_TEST" ]] ||
  die "no What to Test at $WHAT_TO_TEST. Write it before uploading; RELEASING.md, \"What to Test\", says what goes in it."

# MARK: - Refuse to send something other than what was named
#
# The failure this prevents is uploading yesterday's artefact after a re-archive. Both halves
# of the bundle are read, because the app and the extension are versioned independently in
# principle and Apple rejects a mismatch after the upload rather than before it.

plist_value() {
  plutil -extract "$2" raw -o - -- "$1/Info.plist" 2>/dev/null || echo ""
}

readonly APP_VERSION="$(plist_value "$APP" CFBundleShortVersionString)"
readonly APPEX_VERSION="$(plist_value "$APPEX" CFBundleShortVersionString)"
readonly BUILD_NUMBER="$(plist_value "$APP" CFBundleVersion)"
readonly COMMIT="$(plist_value "$APP" GitCommit)"

[[ "$APP_VERSION" == "$VERSION" ]] ||
  die "$ARCHIVE is version '$APP_VERSION', not '$VERSION'"
[[ "$APPEX_VERSION" == "$VERSION" ]] ||
  die "the keyboard in $ARCHIVE is version '$APPEX_VERSION', not '$VERSION'"

# The destination is the whole difference between this command and the export beside it, and
# it lives in a file outside the repository, so read it rather than trusting the filename.
readonly DESTINATION="$(plutil -extract destination raw -o - -- "$OPTIONS_PLIST" 2>/dev/null || echo "")"
[[ "$DESTINATION" == "upload" ]] ||
  die "$OPTIONS_PLIST has destination '$DESTINATION'; this script only sends"

readonly EXPORT_PATH="out-upload-$VERSION"
[[ ! -e "$EXPORT_PATH" ]] ||
  die "$EXPORT_PATH already exists. Move it aside yourself; this script does not delete."

# MARK: - Say what is about to go, before it goes
#
# The team id is deliberately absent from everything above and below. xcodebuild prints it
# itself, which RELEASING.md records as a known non-leak, but nothing here adds to that.

readonly LOG="build/upload-$VERSION-$(date +%Y%m%d-%H%M%S).log"
mkdir -p build

cat <<EOF
Sending to App Store Connect:
  archive  $ARCHIVE
  version  $VERSION ($BUILD_NUMBER)
  commit   ${COMMIT:-unstamped}
  export   $EXPORT_PATH
  log      $LOG
EOF

# MARK: - Send it, and read the result off the text
#
# `xcodebuild | anything` exits 0 while printing EXPORT FAILED, so the exit status is not the
# answer and the pipeline's own status is not either. Both sentences have to be present: the
# export can succeed as a packaging step and the upload still not have happened.

set +e
xcodebuild -exportArchive \
  -archivePath "$ARCHIVE" \
  -exportOptionsPlist "$OPTIONS_PLIST" \
  -exportPath "$EXPORT_PATH" 2>&1 | tee "$LOG"
readonly XCODEBUILD_STATUS="${PIPESTATUS[0]}"
set -e

if [[ "$XCODEBUILD_STATUS" -ne 0 ]]; then
  die "xcodebuild exited $XCODEBUILD_STATUS. The whole log is above and in $LOG."
fi

grep -qF '** EXPORT SUCCEEDED **' "$LOG" ||
  die "no '** EXPORT SUCCEEDED **' in the output. The whole log is above and in $LOG."
grep -qF 'Upload succeeded.' "$LOG" ||
  die "the export succeeded and nothing was uploaded. The whole log is above and in $LOG."

printf '\nUploaded %s (%s) from %s. Apple processes it on its own time; TestFlight shows it when it finishes.\n' \
  "$VERSION" "$BUILD_NUMBER" "$ARCHIVE"

printf '\nWhat to Test for %s, from %s. Save it in App Store Connect for this build now and read it\nback in full; the upload is not finished until that is done:\n\n' "$VERSION" "$WHAT_TO_TEST"
cat "$WHAT_TO_TEST"
