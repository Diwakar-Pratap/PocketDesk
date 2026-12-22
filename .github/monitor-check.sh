#!/bin/bash
# Plugs a simulated monitor into a simulated iPhone, uses the desktop from the phone and takes pictures: monitor-check.sh <phone name>
phone=$1
APP=DerivedData/Build/Products/Debug-iphonesimulator/PocketDesk.app
ID=$(xcrun simctl list devices available | grep -F "$phone (" | tail -1 | grep -oE '[0-9A-F]{8}(-[0-9A-F]{4}){3}-[0-9A-F]{12}')
mkdir -p out/shots
: "${TMPDIR:=/tmp}"; swiftc -o "$TMPDIR/mouse" .github/mouse.swift

# Picks an entry of Simulator's I/O > External Displays menu.
monitor() {
  osascript - "$1" <<'SCRIPT'
on run {wanted}
  tell application "Simulator" to activate
  tell application "System Events" to tell process "Simulator"
    set displays to menu 1 of menu item "External Displays" of menu 1 of menu bar item "I/O" of menu bar 1
    set names to name of every menu item of displays
    repeat with n in names
      if n is not missing value and n contains wanted then
        click menu item (n as text) of displays
        return "Monitor: chose " & n
      end if
    end repeat
    return "Monitor: no " & wanted & " choice in " & (names as text)
  end tell
end run
SCRIPT
  sleep 6
}

# The middle of something on the phone's screen, by its accessibility name.
where() {
  osascript - "$phone" "$1" <<'SCRIPT'
on run {phone, wanted}
  tell application "System Events" to tell process "Simulator"
    repeat with w in windows
      if name of w contains phone and name of w does not contain "xternal" then
        perform action "AXRaise" of w
        repeat with e in (entire contents of w)
          try
            if description of e is wanted then
              set {x, y} to position of e
              set {a, b} to size of e
              return ((x + a / 2) as integer as text) & " " & ((y + b / 2) as integer as text)
            end if
          end try
        end repeat
      end if
    end repeat
  end tell
  return ""
end run
SCRIPT
}

finger() { # finger <what is touched> [<dx> <dy>]
  local p; p=$(where "$1")
  echo "Monitor: the phone's \"$1\" is at ${p:-an unknown place}"
  [ -n "$p" ] && "$TMPDIR/mouse" touch $p $2 $3
  sleep 2
}
press() { osascript -e "tell application \"System Events\" to $1"; sleep "${2:-1}"; }
picture() { xcrun simctl io "$ID" screenshot --display=external "out/shots/check-$1.png" 2>/dev/null || echo "Monitor: no external screen for $1"; }
phone_picture() { xcrun simctl io "$ID" screenshot "out/shots/check-$1.png" 2>/dev/null; }

xcrun simctl boot "$ID" 2>/dev/null
xcrun simctl bootstatus "$ID" -b > /dev/null
open -a Simulator --args -CurrentDeviceUDID "$ID"
sleep 12
monitor 1920
xcrun simctl install "$ID" "$APP" && xcrun simctl launch "$ID" app.pocketdesk.PocketDesk
sleep 8
osascript -e 'tell application "System Events" to tell process "Simulator" to get {name, position, size} of windows'
picture monitor
phone_picture phone
finger Start
picture start
press 'keystroke "notes"'
press 'key code 36' 5
press 'keystroke "Typed on a keyboard"' 2
picture typed
finger Trackpad -70 60
picture slide
finger Trackpad
picture tap
monitor Disabled
phone_picture unplugged
monitor 3840
picture 4k
exit 0
