#!/bin/bash
# Tests the app on a simulated iPhone: test.sh <phone name> <part>...
# Parts: web (input inside web pages), tests (everything else that has a right answer), sites (tries real websites and never fails),
# monitor (plugs in a simulated monitor and takes pictures).
set -o pipefail
phone=$1; shift
mkdir -p out/shots
common=(-project PocketDesk.xcodeproj -scheme PocketDesk -destination "platform=iOS Simulator,name=$phone" -derivedDataPath DerivedData
  # Signed for the simulator only. An unsigned app gets no keychain, which some websites need for their encryption.
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM=)
result=0

# A Mac that has only just started may not know its simulated iPhones yet.
for i in {1..30}; do
  xcrun simctl list devices available 2>/dev/null | grep -qF "$phone (" && break
  echo "Waiting for the simulated $phone"
  sleep 10
done

run() {
  # GitHub's Macs can be slow, so the tests wait up to three times as long for things to happen.
  # Now and then they also hang long enough for iOS to kill WebKit's processes, so a failed test gets a second try. The log shows both.
  TEST_RUNNER_PATIENCE=3 TEST_RUNNER_SHOTS_DIR="$PWD/out/shots" xcodebuild test "${common[@]}" "$@" \
    -retry-tests-on-failure -test-iterations 2 \
    -test-timeouts-enabled YES -default-test-execution-time-allowance 300 -maximum-test-execution-time-allowance 300 2>&1 |
    grep --line-buffered -vE "CHHaptic|hapticpattern|ProcessSuspension" | tee -a out/full.log | # The simulator can't vibrate and says so at every tap.
    grep --line-buffered -E "error:|Test Case.*(passed|failed)|Executed|TEST (SUCCEEDED|FAILED)|PocketDesk input error|^Site:"
}

for part in "$@"; do
  case $part in
    web) run -only-testing:PocketDeskTests/WebInputTests || result=1 ;;
    tests) run -skip-testing:PocketDeskTests/WebInputTests -skip-testing:PocketDeskTests/SiteTests || result=1 ;;
    sites) run -only-testing:PocketDeskTests/SiteTests || true ;;
    monitor)
      if xcodebuild build "${common[@]}" 2>&1 | tee -a out/full.log | grep --line-buffered -E "error:|BUILD"; then
        bash .github/monitor-check.sh "$phone" 2>&1 | tee -a out/full.log || result=1
      else result=1; fi ;;
  esac
done
exit $result
