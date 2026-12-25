import UIKit

extension Notification.Name {
    static let prefsChanged = Notification.Name("PocketDesk.prefsChanged")
    static let appsChanged = Notification.Name("PocketDesk.appsChanged")
    static let filesChanged = Notification.Name("PocketDesk.filesChanged")
}

@propertyWrapper
struct Stored<T> {
    let key: String
    let fallback: T

    init(wrappedValue: T, _ key: String) {
        self.key = key
        self.fallback = wrappedValue
    }

    var wrappedValue: T {
        get { UserDefaults.standard.object(forKey: key) as? T ?? fallback }
        nonmutating set {
            UserDefaults.standard.set(newValue, forKey: key)
            NotificationCenter.default.post(name: .prefsChanged, object: key)
        }
    }
}

/// User settings. Everything here is stored on the device only.
final class Prefs {
    static let shared = Prefs()
    private init() {}

    @Stored("uiScale") var uiScale: Double = 1.0
    @Stored("dark") var dark: Bool = true
    @Stored("accent") var accent: String = "#4C8DFF"
    @Stored("wallpaper") var wallpaper: Int = 0
    @Stored("pointerSpeed") var pointerSpeed: Double = 1.0
    @Stored("naturalScroll") var naturalScroll: Bool = true
    @Stored("haptics") var haptics: Bool = true
    @Stored("dimPhone") var dimPhone: Bool = true
    @Stored("clock24") var clock24: Bool = false
    @Stored("searchEngine") var searchEngine: String = "google"
    @Stored("restoreSession") var restoreSession: Bool = true
    @Stored("checkUpdates") var checkUpdates: Bool = true
    @Stored("pinned") var pinned: [String] = ["files", "photos", "browser", "notes", "web.youtube", "web.gmail", "web.docs", "settings"]

    /// Settings the Settings app is allowed to change, with a validity check for each.
    private static let editable: [String: (Any) -> Any?] = [
        "uiScale": { ($0 as? NSNumber).map { min(max($0.doubleValue, 0.75), 2.5) } },
        "dark": { $0 as? Bool },
        "accent": { v in (v as? String).flatMap { UIColor(hex: $0) == nil ? nil : $0 } },
        "wallpaper": { ($0 as? NSNumber).map { min(max($0.intValue, 0), Theme.wallpapers.count - 1) } },
        "pointerSpeed": { ($0 as? NSNumber).map { min(max($0.doubleValue, 0.3), 3.0) } },
        "naturalScroll": { $0 as? Bool },
        "haptics": { $0 as? Bool },
        "dimPhone": { $0 as? Bool },
        "clock24": { $0 as? Bool },
        "searchEngine": { v in (v as? String).flatMap { Prefs.searchEngines[$0] == nil ? nil : $0 } },
        "restoreSession": { $0 as? Bool },
        "checkUpdates": { $0 as? Bool },
    ]

    static let searchEngines: [String: String] = [
        "google": "https://www.google.com/search?q=",
        "duckduckgo": "https://duckduckgo.com/?q=",
        "bing": "https://www.bing.com/search?q=",
    ]

    func snapshot() -> [String: Any] {
        ["uiScale": uiScale, "dark": dark, "accent": accent, "wallpaper": wallpaper,
         "pointerSpeed": pointerSpeed, "naturalScroll": naturalScroll, "haptics": haptics, "dimPhone": dimPhone,
         "clock24": clock24, "searchEngine": searchEngine, "restoreSession": restoreSession, "checkUpdates": checkUpdates]
    }

    @discardableResult
    func set(_ key: String, _ value: Any) -> Bool {
        guard let check = Prefs.editable[key], let clean = check(value) else { return false }
        UserDefaults.standard.set(clean, forKey: key)
        NotificationCenter.default.post(name: .prefsChanged, object: key)
        return true
    }

    func searchURL(_ query: String) -> URL? {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=#?")
        let base = Prefs.searchEngines[searchEngine] ?? Prefs.searchEngines["google"]!
        return URL(string: base + (query.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""))
    }

    /// Turns whatever was typed in the address bar into a URL: an address if it looks like one, else a search.
    func resolve(_ typed: String) -> URL? {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let lower = text.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") { return URL(string: text) }
        if !text.contains(" ") {
            let host = lower.split(whereSeparator: { "/?#".contains($0) }).first.map(String.init) ?? lower
            let bare = host.split(separator: ":").first.map(String.init) ?? host
            let isIP = bare.range(of: #"^\d{1,3}(\.\d{1,3}){3}$"#, options: .regularExpression) != nil
            if isIP || bare == "localhost" || bare.hasSuffix(".local") { return URL(string: "http://" + text) }
            if bare.range(of: #"^[a-z0-9-]+(\.[a-z0-9-]+)*\.[a-z]{2,}$"#, options: .regularExpression) != nil {
                return URL(string: "https://" + text)
            }
        }
        return searchURL(text)
    }
}
