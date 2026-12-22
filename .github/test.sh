#!/bin/bash
# Runs every test on a simulated iPhone: test.sh <phone name>
set -o pipefail
mkdir -p out/shots
# GitHub's Macs can be slow, so the tests wait up to three times as long for things to happen.
TEST_RUNNER_PATIENCE=3 TEST_RUNNER_SHOTS_DIR="$PWD/out/shots" xcodebuild test -project PocketDesk.xcodeproj -scheme PocketDesk -destination "platform=iOS Simulator,name=$1" \
  -derivedDataPath DerivedData -test-timeouts-enabled YES -default-test-execution-time-allowance 60 -maximum-test-execution-time-allowance 180 CODE_SIGNING_ALLOWED=NO 2>&1 | tee -a out/full.log |
  grep -E "error:|Test Case.*(passed|failed)|Executed|TEST (SUCCEEDED|FAILED)|PocketDesk input error|^Site:"
