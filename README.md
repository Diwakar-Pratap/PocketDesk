# PocketDesk

Plug an iPhone into a monitor and get a desktop: windows, a taskbar, a Start menu and a mouse pointer. The phone becomes the trackpad and keyboard. It is the same idea as Samsung DeX, as far as iOS allows.

![The PocketDesk desktop](docs/desktop.png)

## What it can and can't do

**It can't run your other iPhone apps in windows.** On Android, DeX is part of the system. On an iPhone, Apple doesn't let one app show another, so PocketDesk can't do that part. Instead:

- **Your phone's content is on the desktop:** photos and videos, contacts, calendar, and any folder from the Files app or iCloud Drive. iOS asks for your permission the first time.
- **Your installed apps are in the Start menu**, under "On this iPhone", if they are among the 42 PocketDesk knows. They open on the phone, and the monitor mirrors it. Tap "PocketDesk" in the phone's top left corner to come back to the desktop.
- **Websites and built-in apps** run in windows.

What you get on the monitor:

- Windows you can move, resize, minimise and snap to the sides or corners, plus an all-windows view and Alt+Tab
- A browser with tabs that loads desktop versions of sites
- Web apps in their own windows: YouTube, Gmail, Google Docs, WhatsApp, Microsoft 365 and more. Any website can be added.
- Photos, Contacts, Calendar, Files, Notes, Text Editor, Calculator and Settings
- Your phone as trackpad and keyboard, or a Bluetooth or USB keyboard and mouse

Limits that come from iOS:

- PocketDesk must stay open on the phone. If you switch apps or lock the phone, the monitor goes back to mirroring it.
- Protected video, such as Netflix, may refuse to play.
- Some sites only accept real touches or clicks and may ignore parts of PocketDesk's input. Complex editors are the most likely.
- Choosing a file to upload to a website needs iOS 18.4 or later. You pick the file on the phone.
- WhatsApp shows a code to scan, but the phone can't scan its own monitor. Choose "Log in with phone number" there instead, note the code, and enter it in WhatsApp on the phone.

## What you need

- iOS 17 or later
- An iPhone that sends video over USB-C: iPhone 15 or later, except the 16e, 17e and Air. Those can use Screen Mirroring to an Apple TV or AirPlay TV.
- A USB-C monitor, or a USB-C to HDMI or DisplayPort adapter or hub. A hub with power keeps the phone charged.

## Install it from Windows

You need [Sideloadly](https://sideloadly.io) and the versions of iTunes and iCloud from Apple's website, not the Microsoft Store. Sideloadly's page links to them.

1. Download `PocketDesk.ipa` from this repository's **Releases** page.
2. Connect the iPhone to the PC with a cable and tap **Trust** on the phone.
3. Open Sideloadly, drop in the `.ipa`, enter your Apple Account and press **Start**.
4. On the iPhone, go to **Settings > General > VPN & Device Management**, tap your account and tap **Trust**.
5. Turn on **Settings > Privacy & Security > Developer Mode** if iOS asks for it. The phone restarts.

With a free Apple Account the app stops opening after 7 days until it is installed again. Sideloadly can renew it automatically. A paid developer account makes that a year.

To get updates on the phone without the PC, use SideStore instead, as described next.

## Updates

PocketDesk looks for a new version when it starts and about once a day, and tells you when there is one. You can also look in **Settings > Updates** on the desktop.

iOS lets no app replace itself, so another app has to do the installing. [SideStore](https://sidestore.io) is free and does it on the phone, over Wi-Fi. It also renews the 7 days. You need the PC once to set it up, and [SideStore's own guide](https://docs.sidestore.io/docs/installation/prerequisites) shows each step:

1. On the iPhone, install **LocalDevVPN** from the App Store and connect it. SideStore needs it whenever it installs something.
2. On the PC, install iTunes and [iloader](https://github.com/nab138/iloader). Connect the iPhone with a cable, sign in with your Apple Account in iloader and choose **Install SideStore**.
3. On the iPhone, trust your account and turn on Developer Mode as in steps 4 and 5 above. Then open SideStore, sign in with the same Apple Account, go to **My Apps** and tap **7 DAYS** next to SideStore.
4. In SideStore, go to **Sources**, add this address and install PocketDesk from it:

   ```
   https://github.com/Diwakar-Pratap/PocketDesk/releases/latest/download/source.json
   ```

From then on, connect LocalDevVPN and press **Update** in PocketDesk or in SideStore.

- If PocketDesk is on the phone twice after this, the old one still has your notes and settings. Copy what you need before you delete it.
- With a free Apple Account, iOS allows three apps installed this way. SideStore is one of them.
- AltStore Classic can use the same address.

## Use it

### With a monitor

Open PocketDesk, then plug in the monitor. The phone's whole screen becomes the trackpad.

| On the trackpad | Does |
| --- | --- |
| Slide one finger | Moves the pointer |
| Tap / two-finger tap | Click / right-click |
| Hold, then slide | Drags |
| Slide two fingers | Scrolls |
| Swipe three fingers up / down | All windows / show the desktop |
| Swipe three fingers left or right | Switches window |

The keyboard opens when you click where you can type, or with the keyboard button on the monitor's taskbar. You can also hold the phone sideways for a wider trackpad.

While a monitor is connected, the phone's screen goes black after 30 seconds without a touch, to save its battery. The trackpad still works in the dark, and a touch lights the phone up again. You can turn this off in Settings on the desktop.

If the phone still shows the small desktop, iOS hasn't recognised the monitor. Unplug it and plug it in again.

### Without a monitor

The phone shows a small live desktop with the trackpad below it. Tap **Full screen**, or the small desktop itself, to use it over the whole phone, held sideways:

| On the full-screen desktop | Does |
| --- | --- |
| Tap | Clicks there |
| Slide one finger | Scrolls, or moves a window by its title bar |
| Hold and let go | Right-click |
| Hold, then slide | Drags |
| Swipe three fingers up / down | All windows / show the desktop |

The two buttons beside the desktop leave full screen and open the keyboard. If you plug in a monitor, the desktop moves there.

### Keyboard and mouse

Keyboard shortcuts are listed in PocketDesk's Settings. For a Bluetooth or USB mouse, turn on **Settings > Accessibility > Touch > AssistiveTouch**.

## Privacy

There is no account, server or tracking. To find updates, PocketDesk reads a file on GitHub about once a day. You can turn that off in Settings. Notes, files and settings stay on the phone, and so do your photos, contacts and calendar. Websites work as they would in any browser.

## Build it

Every push to `main` is tested and built by [GitHub Actions](.github/workflows/build.yml), so no Mac is needed. On a Mac with Xcode 26 or later: `brew install xcodegen && xcodegen && open PocketDesk.xcodeproj`.

`python dev/preview.py` shows the built-in apps in a normal browser at `http://localhost:8799`. `/dev/input-test.html` on the same address checks the script that types and clicks inside web pages.

| Folder | Contents |
| --- | --- |
| `Sources/Desktop` | Desktop, windows, taskbar, pointer |
| `Sources/Web` | Browser, web apps, and the link to the built-in apps |
| `Sources/Phone` | Trackpad, keyboard, mouse, file pickers, and the phone's photos, contacts, calendar and apps |
| `Resources/input.js` | Recreates mouse and keyboard input inside web pages |
| `Resources/page.js` | Stands in for browser features that need a real touch, such as full screen |
| `Resources/apps` | The built-in apps |
