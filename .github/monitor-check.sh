#!/bin/bash
# Plugs a simulated monitor into a simulated iPhone and takes a picture of both screens: monitor-check.sh <phone name>
APP=DerivedData/Build/Products/Debug-iphonesimulator/PocketDesk.app
ID=$(xcrun simctl list devices available | grep -F "$1 (" | tail -1 | grep -oE '[0-9A-F]{8}(-[0-9A-F]{4}){3}-[0-9A-F]{12}')
mkdir -p out/shots
xcrun simctl boot "$ID" 2>/dev/null
xcrun simctl bootstatus "$ID" -b > /dev/null
open -a Simulator --args -CurrentDeviceUDID "$ID"
sleep 12
osascript <<'SCRIPT'
tell application "Simulator" to activate
tell application "System Events" to tell process "Simulator"
  set displays to menu 1 of menu item "External Displays" of menu 1 of menu bar item "I/O" of menu bar 1
  set names to name of every menu item of displays
  repeat with n in names
    if n is not missing value and n contains "1920" then
      click menu item (n as text) of displays
      return "Monitor: chose " & n
    end if
  end repeat
  return "Monitor: no 1920 choice in " & (names as text)
end tell
SCRIPT
sleep 4
xcrun simctl install "$ID" "$APP" && xcrun simctl launch "$ID" app.pocketdesk.PocketDesk
sleep 8
xcrun simctl io "$ID" enumerate | grep -iE "port|class|display|width|height|power" | head -60
xcrun simctl io "$ID" screenshot out/shots/check-phone.png
xcrun simctl io "$ID" screenshot --display=external out/shots/check-monitor.png || echo "Monitor: no external screen to photograph"
exit 0
