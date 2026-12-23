import UIKit

/// Apps installed on this iPhone. iOS shows no app inside another one, so these open on the phone, and the monitor then mirrors it.
@MainActor enum PhoneApps {
    /// iOS only tells an app about other apps it names in advance, 50 at most. The same names are in project.yml.
    static let known: [DeskApp] = [
        app("Messages", "sms:", "message.fill", "#34B84F"), app("Mail", "message://", "envelope.fill", "#2F8DF5"),
        app("Photos", "photos-redirect://", "photo.on.rectangle.angled", "#E8618C"), app("Music", "music://", "music.note", "#F0435C"),
        app("Maps", "maps://", "map.fill", "#3FA66B"), app("Calendar", "calshow://", "calendar", "#E5493D"),
        app("Reminders", "x-apple-reminderkit://", "checklist", "#5B6472"), app("Notes", "mobilenotes://", "note.text", "#E0A100"),
        app("App Store", "itms-apps://", "bag.fill", "#2F7DF5"), app("Shortcuts", "shortcuts://", "square.stack.3d.up.fill", "#7A5AF0"),
        app("WhatsApp", "whatsapp://", "phone.bubble.fill", "#25A65B"), app("Instagram", "instagram://", "camera.fill", "#C13584"),
        app("YouTube", "youtube://", "play.rectangle.fill", "#E0352B"), app("Facebook", "fb://", "person.2.fill", "#2D68C4"),
        app("Messenger", "fb-messenger://", "bolt.fill", "#6A5BF0"), app("Telegram", "tg://", "paperplane.fill", "#2D9FD8"),
        app("Snapchat", "snapchat://", "bubble.left.fill", "#C9B400"), app("X", "twitter://", "", "#2B2F36"),
        app("Spotify", "spotify://", "music.note.list", "#1DA851"), app("Netflix", "nflx://", "film.fill", "#B8232B"),
        app("Gmail", "googlegmail://", "envelope.fill", "#D54B3D"), app("Google Maps", "comgooglemaps://", "mappin.and.ellipse", "#3B9E5A"),
        app("Google Drive", "googledrive://", "externaldrive.fill", "#E5A50A"), app("Google Photos", "googlephotos://", "photo.stack.fill", "#4A7FE0"),
        app("Chrome", "googlechrome://", "globe", "#3B78E7"), app("LinkedIn", "linkedin://", "briefcase.fill", "#2A6CB5"),
        app("Reddit", "reddit://", "bubble.left.and.bubble.right.fill", "#E2562A"), app("Discord", "discord://", "gamecontroller.fill", "#5865C8"),
        app("Slack", "slack://", "number", "#6B2C6E"), app("Teams", "msteams://", "person.3.fill", "#5B5FC0"),
        app("Zoom", "zoomus://", "video.fill", "#2F7DF5"), app("Outlook", "ms-outlook://", "envelope.badge.fill", "#2A6CB5"),
        app("Signal", "sgnl://", "bubble.left.fill", "#3A76F0"), app("Pinterest", "pinterest://", "pin.fill", "#C2242C"),
        app("TikTok", "snssdk1233://", "music.quarternote.3", "#22262C"), app("Uber", "uber://", "car.fill", "#2B2F36"),
        app("Google Pay", "tez://", "indianrupeesign.circle.fill", "#4A7FE0"), app("PhonePe", "phonepe://", "indianrupeesign.circle.fill", "#6739B0"),
        app("Paytm", "paytmmp://", "indianrupeesign.circle.fill", "#1E7FC0"), app("Flipkart", "flipkart://", "cart.fill", "#2D6CDF"),
        app("Swiggy", "swiggy://", "fork.knife", "#EC7A1C"), app("Zomato", "zomato://", "fork.knife", "#CB2A3A"),
    ]
    private static func app(_ name: String, _ url: String, _ symbol: String, _ color: String) -> DeskApp {
        DeskApp(id: "phone." + (url.split(separator: ":").first.map(String.init) ?? url), name: name, kind: .phone, url: url, symbol: symbol, color: color)
    }

    private(set) static var installed: [DeskApp] = []

    /// Apps come and go while PocketDesk is in the background.
    static func refresh() {
        let now = known.filter { $0.url.flatMap { URL(string: $0) }.map(UIApplication.shared.canOpenURL) ?? false }
        guard now != installed else { return }
        installed = now
        NotificationCenter.default.post(name: .appsChanged, object: nil)
    }

    static func launch(_ app: DeskApp) {
        guard let url = app.url.flatMap({ URL(string: $0) }) else { return }
        open(url, app.name)
    }

    /// Opens something in another app. The first time, it says what will happen to the monitor.
    static func open(_ url: URL, _ name: String) {
        let desk = DesktopView.shared
        desk.closeStart()
        let go = {
            UIApplication.shared.open(url) { ok in if !ok { desk.toast("\(name) could not be opened") } }
        }
        guard Displays.shared.connected, !UserDefaults.standard.bool(forKey: "phoneAppsExplained") else { go(); return }
        desk.dialog("\(name) opens on your phone", "iOS doesn't allow it in a window. The monitor mirrors your phone while you use it. To come back to the desktop, tap “PocketDesk” in the top left corner of the phone, or open PocketDesk again.",
                    buttons: ["Cancel", "Open"]) { i, _ in
            guard i == 1 else { return }
            UserDefaults.standard.set(true, forKey: "phoneAppsExplained")
            go()
        }
    }
}
