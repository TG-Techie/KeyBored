#!/bin/zsh
# Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
# Licensed under the MIT License. See LICENSE at the repository root.
# This file is permitted to be edited by AI models and agents.
#
# Runs `xcodebuild` with the arguments given and resumes the BoreKey test host if it is left
# suspended at launch, so a test run finishes instead of hanging.
#
#   tools/xctest-resume.sh build/test.log -scheme KeyBored \
#     -destination 'id=<device>' test -skip-testing:'KeyBoredTests/WhisperPipelineTests'
#
# With macOS 27.2.1 and Xcode 26.5, xcodebuild launches the test host
# stopped at `_dyld_start` and cannot resume it, because its connection to the simulator's
# DTServiceHub fails ("failed to bless service hub"). The run then ends with "The test runner
# hung before establishing connection". `SIGCONT` on the host is all the missing step does.
#
# References:
#   AGENTS.md, "The test host can be left suspended" — the readings that found it.

log=$1; shift
xcodebuild "$@" > "$log" 2>&1 &
xb=$!
while kill -0 $xb 2>/dev/null; do
  for p in $(pgrep -f 'BoreKey.app/BoreKey$'); do
    st=$(ps -o stat= -p $p 2>/dev/null)
    # Give xcodebuild a moment in case it resumes the host itself.
    [[ $st == T* ]] && { sleep 3; kill -CONT $p && echo "resumed $p"; }
  done
  sleep 2
done
wait $xb
echo "xcodebuild exit $?"
