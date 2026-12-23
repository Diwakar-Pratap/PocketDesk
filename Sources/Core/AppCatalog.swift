import UIKit

struct DeskApp: Codable, Equatable {
    enum Kind: String, Codable { case builtin, browser, web, viewer, phone }
    var id: String
    var name: String
    var kind: Kind
    var url: String?
    var symbol: String
    var color: String
    var custom = false

    var preferredSize: CGSize {
        switch id {
        case "calculator": return CGSize(width: 340, height: 520)
        case "settings": return CGSize(width: 820, height: 620)
        case "calendar": return CGSize(width: 1040, height: 700)
        case "photos": return CGSize(width: 1080, height: 720)
        case "notes", "files", "editor", "contacts": return CGSize(width: 920, height: 620)
        default: return CGSize(width: 1180, height: 760)
        }
    }
}

final class AppCatalog {
    static let shared = AppCatalog()

    static let builtins: [DeskApp] = [
        DeskApp(id: "browser", name: "Browser", kind: .browser, symbol: "globe", color: "#3478F6"),
        DeskApp(id: "files", name: "Files", kind: .builtin, symbol: "folder.fill", color: "#2AA5F5"),
        DeskApp(id: "photos", name: "Photos", kind: .builtin, symbol: "photo.on.rectangle.angled", color: "#E8618C"),
        DeskApp(id: "contacts", name: "Contacts", kind: .builtin, symbol: "person.crop.circle.fill", color: "#7D8695"),
        DeskApp(id: "calendar", name: "Calendar", kind: .builtin, symbol: "calendar", color: "#E5493D"),
        DeskApp(id: "notes", name: "Notes", kind: .builtin, symbol: "note.text", color: "#F2A900"),
        DeskApp(id: "editor", name: "Text Editor", kind: .builtin, symbol: "doc.plaintext.fill", color: "#7A6FF0"),
        DeskApp(id: "calculator", name: "Calculator", kind: .builtin, symbol: "plus.forwardslash.minus", color: "#5B6472"),
        DeskApp(id: "settings", name: "Settings", kind: .builtin, symbol: "gearshape.fill", color: "#6B7280"),
    ]

    static let webApps: [DeskApp] = [
        web("youtube", "YouTube", "https://www.youtube.com", "play.rectangle.fill", "#E0352B"),
        web("gmail", "Gmail", "https://mail.google.com", "envelope.fill", "#D54B3D"),
        web("docs", "Google Docs", "https://docs.google.com/document/u/0/", "doc.text.fill", "#3B78E7"),
        web("sheets", "Google Sheets", "https://docs.google.com/spreadsheets/u/0/", "tablecells.fill", "#1E9E5A"),
        web("drive", "Google Drive", "https://drive.google.com", "externaldrive.fill", "#E5A50A"),
        web("office", "Microsoft 365", "https://www.office.com", "square.grid.2x2.fill", "#D2552A"),
        web("whatsapp", "WhatsApp", "https://web.whatsapp.com", "message.fill", "#25A65B"),
        web("telegram", "Telegram", "https://web.telegram.org", "paperplane.fill", "#2D9FD8"),
        web("claude", "Claude", "https://claude.ai", "sparkles", "#C96442"),
        web("spotify", "Spotify", "https://open.spotify.com", "music.note", "#1DA851"),
        web("linkedin", "LinkedIn", "https://www.linkedin.com", "person.2.fill", "#2A6CB5"),
        web("github", "GitHub", "https://github.com", "chevron.left.forwardslash.chevron.right", "#4B5563"),
    ]

    private static func web(_ id: String, _ name: String, _ url: String, _ symbol: String, _ color: String) -> DeskApp {
        DeskApp(id: "web." + id, name: name, kind: .web, url: url, symbol: symbol, color: color)
    }

    private let key = "customApps"
    private(set) var custom: [DeskApp] = []

    private init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let apps = try? JSONDecoder().decode([DeskApp].self, from: data) { custom = apps }
    }

    var all: [DeskApp] { AppCatalog.builtins + AppCatalog.webApps + custom }
    @MainActor func app(_ id: String) -> DeskApp? { all.first { $0.id == id } ?? PhoneApps.installed.first { $0.id == id } }

    @discardableResult
    func add(name: String, url: String) -> DeskApp? {
        guard let resolved = URL(string: url.contains("://") ? url : "https://" + url),
              let scheme = resolved.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = resolved.host, !host.isEmpty else { return nil }
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let palette = ["#3478F6", "#8B5CF6", "#DB2777", "#0D9488", "#EA580C", "#65A30D"]
        let hash = host.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        let app = DeskApp(id: "custom." + UUID().uuidString.prefix(8).lowercased(), name: clean.isEmpty ? host : clean,
                          kind: .web, url: resolved.absoluteString, symbol: "", color: palette[hash % palette.count], custom: true)
        custom.append(app)
        save()
        return app
    }

    func remove(_ id: String) {
        custom.removeAll { $0.id == id }
        Prefs.shared.pinned.removeAll { $0 == id }
        IconStore.shared.remove(id)
        save()
    }

    private func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(custom), forKey: key)
        NotificationCenter.default.post(name: .appsChanged, object: nil)
    }
}

/// Icons that web apps publish for themselves, cached after the first launch. A drawn tile stands in until then.
final class IconStore {
    static let shared = IconStore()
    private var memory: [String: UIImage] = [:]
    private var inFlight = Set<String>()
    private let dir: URL = {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("icons")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    func icon(for app: DeskApp, size: CGFloat) -> UIImage {
        let key = "\(app.id)|\(app.name)|\(app.symbol)|\(size)"
        if let d = drawn[key] { return d }
        let img = app.kind == .web ? siteIcon(app.id).map { rounded($0, size) } ?? tile(app, size) : tile(app, size)
        drawn[key] = img
        return img
    }
    /// Finished pictures, because the same few are asked for all the time.
    private var drawn: [String: UIImage] = [:]

    private func siteIcon(_ id: String) -> UIImage? {
        if let m = memory[id] { return m }
        guard let data = try? Data(contentsOf: dir.appendingPathComponent(id)), let img = UIImage(data: data) else { return nil }
        memory[id] = img
        return img
    }

    func remove(_ id: String) {
        memory[id] = nil
        drawn = [:]
        try? FileManager.default.removeItem(at: dir.appendingPathComponent(id))
    }

    func fetch(_ url: URL, for id: String) {
        guard siteIcon(id) == nil, !inFlight.contains(id), url.scheme == "https" else { return }
        inFlight.insert(id)
        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.inFlight.remove(id)
                guard let data, data.count < 2_000_000, let img = UIImage(data: data), img.size.width * img.scale >= 48 else { return }
                self.memory[id] = img
                self.drawn = [:]
                try? data.write(to: self.dir.appendingPathComponent(id))
                NotificationCenter.default.post(name: .appsChanged, object: nil)
            }
        }.resume()
    }

    private func rounded(_ img: UIImage, _ size: CGFloat) -> UIImage {
        let r = CGRect(x: 0, y: 0, width: size, height: size)
        return renderer(size).image { _ in
            UIBezierPath(roundedRect: r, cornerRadius: size * 0.23).addClip()
            UIColor.white.setFill()
            UIRectFill(r)
            img.draw(in: r)
        }
    }

    private func renderer(_ size: CGFloat) -> UIGraphicsImageRenderer {
        let f = UIGraphicsImageRendererFormat()
        f.scale = 2
        f.opaque = false
        return UIGraphicsImageRenderer(size: CGSize(width: size, height: size), format: f)
    }

    private func tile(_ app: DeskApp, _ size: CGFloat) -> UIImage {
        let base = UIColor(hex: app.color) ?? .systemBlue
        return renderer(size).image { ctx in
            let r = CGRect(x: 0, y: 0, width: size, height: size)
            UIBezierPath(roundedRect: r, cornerRadius: size * 0.23).addClip()
            let colors = [base.mixed(.white, 0.18).cgColor, base.mixed(.black, 0.08).cgColor] as CFArray
            if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                ctx.cgContext.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: size), options: [])
            }
            let conf = UIImage.SymbolConfiguration(pointSize: size * 0.46, weight: .semibold)
            if !app.symbol.isEmpty, let s = UIImage(systemName: app.symbol, withConfiguration: conf)?
                .withTintColor(.white, renderingMode: .alwaysOriginal) {
                let k = min(1, size * 0.64 / max(s.size.width, s.size.height))
                let w = s.size.width * k, h = s.size.height * k
                s.draw(in: CGRect(x: (size - w) / 2, y: (size - h) / 2, width: w, height: h))
                // Tells an app on the phone from a website of the same name.
                if app.kind == .phone, let p = UIImage(systemName: "iphone", withConfiguration: UIImage.SymbolConfiguration(pointSize: size * 0.2, weight: .bold))?
                    .withTintColor(.white, renderingMode: .alwaysOriginal) {
                    p.draw(at: CGPoint(x: size * 0.93 - p.size.width, y: size * 0.93 - p.size.height))
                }
            } else {
                let str = NSAttributedString(string: String(app.name.prefix(1)).uppercased(), attributes: [
                    .font: UIFont.systemFont(ofSize: size * 0.5, weight: .bold), .foregroundColor: UIColor.white])
                let b = str.size()
                str.draw(at: CGPoint(x: (size - b.width) / 2, y: (size - b.height) / 2))
            }
        }
    }
}
