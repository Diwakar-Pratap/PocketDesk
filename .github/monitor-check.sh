#!/bin/bash
# Plugs a simulated monitor into a simulated iPhone, uses the desktop from the phone and takes pictures:
# monitor-check.sh <phone name> [<app> <name for its pictures>]
# Touches and keys go through the Simulator program, which Xcode 27 no longer has. There this only checks that the desktop appears.
phone=$1
APP=${2:-DerivedData/Build/Products/Debug-iphonesimulator/PocketDesk.app}
name=${3:-check}
ID=$(xcrun simctl list devices available | grep -F "$phone (" | tail -1 | grep -oE '[0-9A-F]{8}(-[0-9A-F]{4}){3}-[0-9A-F]{12}')
SIMULATOR="$(xcode-select -p)/Applications/Simulator.app"
log=$(mktemp)
result=0
mkdir -p out/shots

picture() { xcrun simctl io "$ID" screenshot --display=external "out/shots/$name-$1.png" 2>/dev/null || echo "Monitor: no external screen for $1"; }
phone_picture() { xcrun simctl io "$ID" screenshot "out/shots/$name-$1.png" 2>/dev/null; }

# Waits until the app says something: expect <text> <what it means>
expect() {
  for _ in {1..120}; do
    if grep -qF "$1" "$log"; then echo "Monitor: $2"; return; fi
    sleep 1
  done
  echo "Monitor: WRONG, not true: $2"; grep "^Monitor" "$log" | cut -c1-300 | tail -6; result=1
}

start_app() {
  xcrun simctl terminate "$ID" app.pocketdesk.PocketDesk 2>/dev/null
  : > "$log"
  xcrun simctl launch --console-pty "$ID" app.pocketdesk.PocketDesk >> "$log" 2>&1 < /dev/null &
  expect "Phone ready" "the app has started"
}

# Connects a monitor, or takes it away: monitor <width>x<height>, monitor off
monitor() {
  local try
  for try in 1 2 3; do
    # A simulated screen starts out powered, and iOS only notices a change.
    xcrun simctl io "$ID" screenConfig --display=external power off
    sleep 3
    [ "$1" = off ] && return
    : > "$log"
    xcrun simctl io "$ID" screenConfig --display=external power on
    sleep 4 # Sent any sooner, the size can get lost.
    # The simulator remembers the size. Being told once more is what makes it drop the monitor.
    [ $try = 1 ] && xcrun simctl io "$ID" screenConfig --display=external geometry "$1"
    sleep 10
    [ -n "$(screen)" ] && break
    echo "Monitor: NOTE, the simulator dropped its monitor, so it is connected again"
  done
  filled "$1"
}
# The size of the monitor iOS sees, or nothing when it sees none.
screen() { tr -d '\r' < "$log" | grep "^Screens: " | tail -1 | cut -d' ' -f3; }
# The desktop has to fill the screen iOS reports. The simulator often keeps that at 720x480 whatever it is told, also for an app that
# has only just started and never touches the screen's settings. That is not the app's doing, so it is only mentioned.
filled() {
  local size="${1/x/ × }" last
  for _ in {1..40}; do grep -qF "Monitor size: $size, screen $size " "$log" && break; sleep 1; done
  last=$(tr -d '\r' < "$log" | grep "^Monitor size:" | tail -1)
  # The monitor can also have gone again since then.
  if [ "$(tr -d '\r' < "$log" | grep "^Monitors:" | tail -1)" = "Monitors: 0" ]; then
    echo "Monitor: WRONG, the monitor is black. iOS sees this monitor: $(screen)"; result=1
  elif [[ $last =~ ^Monitor\ size:\ (.*),\ screen\ (.*)\ at\  ]] && [ "${BASH_REMATCH[1]}" = "${BASH_REMATCH[2]}" ]; then
    echo "Monitor: the desktop fills the screen, ${BASH_REMATCH[1]}"
    [ "${BASH_REMATCH[1]}" = "$size" ] || echo "Monitor: NOTE, the simulator was told $size but iOS reports ${BASH_REMATCH[1]}"
  else
    echo "Monitor: WRONG, the desktop does not fill the screen: ${last:-no monitor arrived}"; result=1
  fi
  sleep 3
}

# Picks a menu entry in the Simulator: choose <menu> [<submenu>] <entry>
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
  tell application "Simulator" to activate
  tell application "System Events" to tell process "Simulator"
    set w to first window whose name contains phone and name does not contain "xternal"
    perform action "AXRaise" of w
    return (position of w) & (size of w)
  end tell
end run
SCRIPT
}

# Touches the phone: finger <x> <y> [<see mouse.swift>], in points on its screen.
finger() {
  local x y w h
  IFS=', ' read -r x y w h < <(phone_window)
  "$TMPDIR/mouse" $(echo "$map $x $y $*" | awk '{ printf "%.1f %.1f", $5 + $1 + $7 * $2, $6 + $3 + $8 * $4
    if (NF == 9) printf " %s", $9; if (NF > 9) printf " %.1f %.1f %s", $9 * $2, $10 * $4, $11 }')
  sleep 2
}
# Finds out where in its window the phone's screen is, and how large: touches it in two places and reads what the app felt.
measure() {
  local x y w h a b felt
  : "${TMPDIR:=/tmp}"; swiftc -o "$TMPDIR/mouse" .github/mouse.swift
  # The first ones can get lost while the Simulator is still opening its window.
  for _ in {1..12}; do
    IFS=', ' read -r x y w h < <(phone_window)
    a="$(( x + w / 2 - 60 )) $(( y + h * 55 / 100 ))"; b="$(( x + w / 2 + 60 )) $(( y + h * 70 / 100 ))"
    "$TMPDIR/mouse" $a; sleep 3
    grep -q "^Touch: " "$log" && break
  done
  "$TMPDIR/mouse" $a; sleep 2; "$TMPDIR/mouse" $b; sleep 2
  felt=$(tr -d '\r' < "$log" | grep "^Touch: " | tail -2 | cut -d' ' -f2,3 | tr '\n' ' ')
  map=$(echo "$a $b $x $y $felt" | awk 'NF == 10 && $9 != $7 && $10 != $8 { s = ($3 - $1) / ($9 - $7); t = ($4 - $2) / ($10 - $8); print $1 - $5 - s * $7, s, $2 - $6 - t * $8, t }')
  if [ -n "$map" ]; then echo "Monitor: touches reach the phone, screen in its window: $map"; else echo "Monitor: WRONG, touches don't reach the phone: $felt"; map="19 1 46 1"; result=1; fi
}
# After half a minute without a touch the phone is dark, and the next touch would only light it up.
light() { finger 200 560 4 4; }
press() { osascript -e "tell application \"System Events\" to $1"; sleep "${2:-1}"; }

# Types into the app and makes sure that it arrives: typing <text>
typing() {
  press "keystroke \"$1\"" 2
  for _ in {1..30}; do
    if tr -d '\r' < "$log" | grep "^Key: " | tail -1 | grep -qF "\"${1: -1}\""; then echo "Monitor: typing '$1' arrives"; return; fi
    sleep 1
  done
  echo "Monitor: WRONG, typing '$1' doesn't arrive. The last keys: $(tr -d '\r' < "$log" | grep "^Key: " | tail -5 | tr '\n' ' ')"; result=1
}

# Without a monitor: opens Notes with the phone's Start button and the keyboard, then shows the desktop over the whole phone.
alone() {
  measure
  finger 46 807
  typing notes
  press 'key code 36' 45 # Return. The web engine's very first start takes half a minute on these Macs.
  phone_picture notes
  finger 332 86
  expect "Full screen: true, 600 high" "the desktop fills the phone"
  phone_picture full
}

use_it() {
  finger 200 560 -70 60 # Slides across the trackpad.
  picture slide
  light
  typing "Typed on a keyboard"
  sleep 3
  picture typed
  screencapture -x "out/shots/$name-mac.png"
  press 'key code 53 using control down' 3 # Ctrl+Escape opens the Start menu, and closes it.
  picture start
  press 'key code 53' 2
  echo "Monitor: NOTE, keys for the Start menu: $(tr -d '\r' < "$log" | grep "^Key: Escape" | tr '\n' ' ')"
  light
  choose Device "Rotate Left"
  phone_picture landscape
  choose Device "Rotate Right"
  choose I/O Keyboard "Connect Hardware Keyboard" # Takes the keyboard away, so the phone has to show its own.
  light
  finger 200 300 # A click, in case that brings the keyboard.
  phone_picture keyboard
  choose Device "Rotate Left"
  phone_picture landscape-keyboard
  choose Device "Rotate Right"
  choose I/O Keyboard "Connect Hardware Keyboard"
}

whole() {
  result=0
  xcrun simctl boot "$ID" 2>/dev/null
  xcrun simctl bootstatus "$ID" -b > /dev/null
  [ -d "$SIMULATOR" ] && open -a "$SIMULATOR" --args -CurrentDeviceUDID "$ID"
  echo "Monitor: $name, built with $(plutil -extract DTSDKName raw "$APP/Info.plist"), on $(xcrun simctl list devices | grep -B99 "$ID" | grep -- '^--' | tail -1)"
  xcrun simctl install "$ID" "$APP"
  start_app
  phone_picture alone
  [ -d "$SIMULATOR" ] && alone
  monitor 1920x1080
  picture 1080p
  phone_picture phone
  [ -d "$SIMULATOR" ] && use_it
  monitor off
  phone_picture unplugged
  monitor 3840x2160
  picture 4k
  start_app # Now with the monitor already connected.
  filled 3840x2160
  picture 4k-restart
  phone_picture 4k-phone
  monitor off
  xcrun simctl terminate "$ID" app.pocketdesk.PocketDesk 2>/dev/null
  sleep 2
  phone_picture home # Shows the app's icon.
}

# How a simulated screen behaves depends on how the simulator happened to start, so a bad start gets a second one.
whole
if [ $result != 0 ]; then
  echo "Monitor: starting the simulator again for a second try"
  xcrun simctl shutdown "$ID"
  sleep 5
  whole
fi
exit $result
