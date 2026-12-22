#!/bin/bash
# Plugs a simulated monitor into a simulated iPhone, uses the desktop from the phone and takes pictures:
# monitor-check.sh <phone name> [<app> <name for its pictures>]
phone=$1
APP=${2:-DerivedData/Build/Products/Debug-iphonesimulator/PocketDesk.app}
name=${3:-check}
ID=$(xcrun simctl list devices available | grep -F "$phone (" | tail -1 | grep -oE '[0-9A-F]{8}(-[0-9A-F]{4}){3}-[0-9A-F]{12}')
mkdir -p out/shots
log=$(mktemp)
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
  sleep 8
}

# Picks another menu entry: choose <menu> [<submenu>] <entry>
choose() {
  osascript - "$@" <<'SCRIPT' > /dev/null || echo "Monitor: could not choose $*"
on run argv
  tell application "Simulator" to activate
  tell application "System Events" to tell process "Simulator"
    set m to menu 1 of menu bar item (item 1 of argv) of menu bar 1
    if (count of argv) is 3 then set m to menu 1 of menu item (item 2 of argv) of m
    click menu item (item -1 of argv) of m
  end tell
end run
SCRIPT
  sleep 3
}

phone_window() {
  osascript - "$phone" <<'SCRIPT'
on run {phone}
  tell application "System Events" to tell process "Simulator"
    set w to first window whose name contains phone and name does not contain "xternal"
    perform action "AXRaise" of w
    return (position of w) & (size of w)
  end tell
end run
SCRIPT
}

# Touches the phone: finger <x> <y> [<dx> <dy>], in points on its screen.
# The phone's window has a title bar on top and an equally wide frame on its other three sides.
finger() {
  local x y w h side
  IFS=', ' read -r x y w h < <(phone_window)
  echo "Monitor: touching the phone at $*; its window is at $x,$y and $w × $h"
  side=$(( (w - wide) / 2 ))
  "$TMPDIR/mouse" $(( x + side + $1 )) $(( y + h - side - tall + $2 )) $3 $4
  sleep 2
}
# After half a minute without a touch the phone is dark, and the next touch would only light it up.
light() { finger 200 560 4 4; }
press() { osascript -e "tell application \"System Events\" to $1"; sleep "${2:-1}"; }
picture() { xcrun simctl io "$ID" screenshot --display=external "out/shots/$name-$1.png" 2>/dev/null || echo "Monitor: no external screen for $1"; }
phone_picture() { xcrun simctl io "$ID" screenshot "out/shots/$name-$1.png" 2>/dev/null; }

xcrun simctl boot "$ID" 2>/dev/null
xcrun simctl bootstatus "$ID" -b > /dev/null
open -a Simulator --args -CurrentDeviceUDID "$ID"
sleep 12
echo "Monitor: $name, built with $(plutil -extract DTSDKName raw "$APP/Info.plist"), on $(xcrun simctl list devices | grep -B99 "$ID" | grep -- '^--' | tail -1)"
monitor 1920
xcrun simctl install "$ID" "$APP"
xcrun simctl launch --console-pty "$ID" app.pocketdesk.PocketDesk > "$log" 2>&1 < /dev/null &
sleep 10
picture monitor
phone_picture phone
wide=$(( $(sips -g pixelWidth "out/shots/$name-phone.png" | awk '/pixelWidth/ {print $2}') / 3 ))
tall=$(( $(sips -g pixelHeight "out/shots/$name-phone.png" | awk '/pixelHeight/ {print $2}') / 3 ))
echo "Monitor: the phone's screen is $wide × $tall"
low=$(( tall - 66 )) # The row of buttons
finger 200 560 -70 60 # Slides across the trackpad.
phone_picture phone
picture slide
light
finger 45 $low # Start
picture start
screencapture -x "out/shots/$name-mac.png"
press 'keystroke "notes"'
press 'key code 36' 40 # The web engine's very first start takes half a minute on these Macs.
press 'keystroke "Typed on a keyboard"' 3
picture typed
light
choose Device "Rotate Left"
phone_picture landscape
choose Device "Rotate Right"
choose I/O Keyboard "Connect Hardware Keyboard" # Takes the keyboard away, so the phone has to show its own.
light
finger $(( wide - 45 )) $low # Keyboard
phone_picture keyboard
choose Device "Rotate Left"
phone_picture landscape-keyboard
choose Device "Rotate Right"
choose I/O Keyboard "Connect Hardware Keyboard"
monitor Disabled
phone_picture unplugged
monitor 3840
picture 4k
light
finger 45 $low
picture 4k-start
phone_picture 4k-phone
for size in "1920.0, 1080.0" "3840.0, 2160.0"; do
  grep -q "^Monitor size: window ($size)" "$log" && echo "Monitor: the desktop filled $size" || echo "Monitor: WRONG, the desktop never filled $size"
done
grep -E "^Monitor|error" "$log" | cut -c1-300 | head -40
monitor Disabled
xcrun simctl terminate "$ID" app.pocketdesk.PocketDesk 2>/dev/null
exit 0
