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
  TEST_RUNNER_PATIENCE=3 TEST_RUNNER_SHOTS_DIR="$PWD/out/shots" xcodebuild test "${common[@]}" "$@" \
    -test-timeouts-enabled YES -default-test-execution-time-allowance 300 -maximum-test-execution-time-allowance 300 2>&1 |
    grep --line-buffered -vE "CHHaptic|hapticpattern|ProcessSuspension|canOpenURL: failed|DownloadFailed" | tee -a out/full.log | # The simulator can't vibrate, and has few apps, and says so each time.
    grep --line-buffered -E "error:|Test Case.*(passed|failed)|Executed|TEST (SUCCEEDED|FAILED)|PocketDesk input error|^Site:|^Speed:"
}

# Now and then the Macs hang long enough for iOS to kill WebKit's processes, so tests that failed run once more. The log shows both.
run_twice() {
  local before=$(wc -l < out/full.log 2>/dev/null || echo 0) again=() t
  run "$@" && return
  for t in $(tail -n +$((before + 1)) out/full.log | grep -oE "Test Case '-\[[^]]+\]' failed" | sed -E "s/.*-\[([A-Za-z]+)\.([A-Za-z]+) ([A-Za-z0-9_]+)\].*/\1\/\2\/\3/" | sort -u); do
    again+=("-only-testing:$t")
  done
  [ ${#again[@]} -gt 0 ] && [ ${#again[@]} -le 4 ] || return 1
  echo "ok: some tests failed and run again: ${again[*]}" | tee -a out/full.log
  run "${again[@]}"
}

for part in "$@"; do
  case $part in
    web) run_twice -only-testing:PocketDeskTests/WebInputTests || result=1 ;;
    tests)
      # The app may see the simulated phone's sample photos, contacts and calendar without anyone there to allow it.
      xcodebuild build "${common[@]}" 2>&1 | tee -a out/full.log | grep --line-buffered -E "error:|BUILD" || result=1
      id=$(xcrun simctl list devices available | grep -F "$phone (" | tail -1 | grep -oE "[0-9A-F-]{36}")
      xcrun simctl boot "$id" 2>/dev/null
      xcrun simctl bootstatus "$id" -b > /dev/null
      xcrun simctl install "$id" DerivedData/Build/Products/Debug-iphonesimulator/PocketDesk.app
      xcrun simctl addmedia "$id" docs/desktop.png
      for what in photos contacts calendar; do xcrun simctl privacy "$id" grant $what app.pocketdesk.PocketDesk || echo "error: could not allow $what" | tee -a out/full.log; done
      # simctl notes this in an old form, which iOS takes for "not asked yet" where photos are concerned.
      xcrun simctl shutdown "$id"
      sqlite3 ~/Library/Developer/CoreSimulator/Devices/"$id"/data/Library/TCC/TCC.db "update access set auth_version = 2 where service = 'kTCCServicePhotos'"
      xcrun simctl boot "$id"; xcrun simctl bootstatus "$id" -b > /dev/null
      run_twice -skip-testing:PocketDeskTests/WebInputTests -skip-testing:PocketDeskTests/SiteTests || result=1 ;;
    sites) run -only-testing:PocketDeskTests/SiteTests || true ;;
    monitor)
      if xcodebuild build "${common[@]}" 2>&1 | tee -a out/full.log | grep --line-buffered -E "error:|BUILD"; then
        bash .github/monitor-check.sh "$phone" 2>&1 | tee -a out/full.log || result=1
      else result=1; fi ;;
  esac
done
exit $result
