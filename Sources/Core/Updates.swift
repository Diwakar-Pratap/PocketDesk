import UIKit

extension Notification.Name {
    static let updatesChanged = Notification.Name("PocketDesk.updatesChanged")
}

/// A published version of PocketDesk.
struct Release: Equatable {
    var version: String, build: Int, file: URL, news: String

    private struct Source: Decodable { var apps: [App] }
    private struct App: Decodable { var versions: [Version] }
    private struct Version: Decodable {
        var version: String, buildVersion: String, downloadURL: URL, localizedDescription: String?, minOSVersion: String?
    }

    init(version: String, build: Int, file: URL, news: String) {
        self.version = version
        self.build = build
        self.file = file
        self.news = news
    }

    /// Finds the newest version for this iOS in the file that belongs to every release. SideStore and AltStore read the same file.
    init?(source: Data, iOS: String) {
        guard let app = (try? JSONDecoder().decode(Source.self, from: source))?.apps.first,
              let v = app.versions.first(where: { ($0.minOSVersion ?? "0").compare(iOS, options: .numeric) != .orderedDescending }),
              let build = Int(v.buildVersion), v.downloadURL.absoluteString.hasPrefix(Updates.home + "/releases/download/") else { return nil }
        self.init(version: v.version, build: build, file: v.downloadURL, news: v.localizedDescription ?? "")
    }
}

/// Looks for newer versions. iOS lets no app replace itself, so installing is left to SideStore or AltStore, which can do it on the phone.
@MainActor final class Updates {
    static let shared = Updates()
    nonisolated static let home = "https://github.com/Diwakar-Pratap/PocketDesk"
    private static let source = URL(string: home + "/releases/latest/download/source.json")!
    private static let help = URL(string: home + "#updates")!

    enum State: Equatable { case idle, checking, current, available(Release), failed(String) }
    var state = State.idle { didSet { if state != oldValue { NotificationCenter.default.post(name: .updatesChanged, object: nil) } } }

    enum Installer: String, CaseIterable {
        case SideStore = "sidestore", AltStore = "altstore"
        /// The link that makes it download and install a file.
        func link(_ file: URL) -> URL? {
            var c = URLComponents()
            c.scheme = rawValue
            c.host = "install"
            c.queryItems = [URLQueryItem(name: "url", value: file.absoluteString)]
            return c.url
        }
        @MainActor static var here: Installer? {
            allCases.first { URL(string: $0.rawValue + "://").map(UIApplication.shared.canOpenURL) ?? false }
        }
    }

    let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
    let build = Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") ?? 0
    private var checked: TimeInterval = 0
    private var timer: Timer?

    /// For the Settings app.
    func snapshot() -> [String: Any] {
        var s: [String: Any] = ["version": version]
        switch state {
        case .idle: s["state"] = "idle"
        case .checking: s["state"] = "checking"
        case .current: s["state"] = "current"
        case let .available(r): s["state"] = "available"; s["next"] = r.version; s["news"] = r.news
        case let .failed(why): s["state"] = "failed"; s["error"] = why
        }
        return s
    }

    /// Looks when the app starts and about once a day after that.
    func start() {
        guard build > 1 else { return } // Not a published version.
        NotificationCenter.default.addObserver(self, selector: #selector(look), name: UIApplication.didBecomeActiveNotification, object: nil)
        timer = Timer.scheduledTimer(withTimeInterval: 1800, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.look() } }
        look()
    }

    @objc private func look() {
        guard Prefs.shared.checkUpdates, UIApplication.shared.applicationState == .active else { return }
        if case .available = state { offer(); return }
        if checked == 0 || ProcessInfo.processInfo.systemUptime - checked > 72_000 { check() }
    }

    func check() {
        guard state != .checking else { return }
        state = .checking
        Task {
            do {
                let ask = URLRequest(url: Updates.source, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
                let (data, answer) = try await URLSession.shared.data(for: ask)
                guard (answer as? HTTPURLResponse)?.statusCode == 200, let r = Release(source: data, iOS: UIDevice.current.systemVersion) else {
                    throw URLError(.badServerResponse)
                }
                checked = ProcessInfo.processInfo.systemUptime
                state = r.build > build ? .available(r) : .current
                offer()
            } catch { state = .failed(error.localizedDescription) }
        }
    }

    /// Tells about each new version once. After that it stays in Settings.
    func offer() {
        let desk = DesktopView.shared
        guard Prefs.shared.checkUpdates, case let .available(r) = state, UserDefaults.standard.string(forKey: "updateOffered") != r.version, !desk.isAsking else { return }
        UserDefaults.standard.set(r.version, forKey: "updateOffered")
        desk.dialog("PocketDesk \(r.version) is available", r.news, buttons: ["Later", "Update"]) { [weak self] i, _ in if i == 1 { self?.install() } }
    }

    func install() {
        guard case let .available(r) = state else { return }
        let desk = DesktopView.shared
        guard let with = Installer.here, let link = with.link(r.file) else {
            desk.dialog("Updates need SideStore", "iOS doesn't let an app replace itself. SideStore is a free app that installs updates on the phone, without a computer. You set it up once.",
                        buttons: ["Cancel", "Show me how"]) { i, _ in if i == 1 { desk.openInBrowser(Updates.help) } }
            return
        }
        let unsaved = desk.windows.filter { ($0.content as? BuiltinContent)?.dirty ?? false }.map(\.app.name)
        let warning = unsaved.isEmpty ? "" : " Unsaved changes in \(ListFormatter.localizedString(byJoining: unsaved)) will be lost."
        desk.dialog("Install \(r.version)?", "Connect LocalDevVPN first. \(with) then opens on your phone and installs the update, and PocketDesk closes.\(warning)", buttons: ["Cancel", "Install"]) { i, _ in
            guard i == 1 else { return }
            UIApplication.shared.open(link) { ok in if !ok { desk.toast("\(with) could not be opened") } }
        }
    }
}
