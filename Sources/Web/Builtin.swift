import UIKit
import WebKit

/// Notes, Files, Text Editor, Calculator and Settings: small pages shipped inside the app.
final class BuiltinContent: UIView, WindowContent, WebPaneOwner {
    weak var host: WindowView?
    let app: DeskApp
    let pane: WebPane
    private var pending: [(String, [String: Any])] = []
    private var ready = false
    var dirty = false
    private var subtitle = ""
    var windowTitle: String { subtitle.isEmpty ? app.name : "\(subtitle) · \(app.name)" }

    init(app: DeskApp) {
        self.app = app
        pane = WebPane(configuration: WebEngine.configuration(builtin: true))
        super.init(frame: .zero)
        pane.isBuiltin = true
        pane.isStarting = true
        pane.owner = self
        addSubview(pane)
        if let u = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "apps/\(app.id)") { pane.load(u) }
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(filesChanged), name: .filesChanged, object: nil)
        nc.addObserver(self, selector: #selector(appsChanged), name: .appsChanged, object: nil)
        nc.addObserver(self, selector: #selector(prefsChanged), name: .prefsChanged, object: nil)
        nc.addObserver(self, selector: #selector(updatesChanged), name: .updatesChanged, object: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc private func filesChanged() { send("files", [:]) }
    @objc private func appsChanged() { send("apps", [:]) }
    @objc private func prefsChanged() { send("prefs", Prefs.shared.snapshot()) }
    @objc private func updatesChanged() { send("updates", Updates.shared.snapshot()) }

    override func layoutSubviews() { super.layoutSubviews(); pane.frame = bounds }
    func takeFocus() { DesktopView.shared.setKeyTarget(pane) }
    func handleKey(_ k: KeyStroke) -> Bool { pane.handleKey(k) }
    func restyle() { pane.restyle() }
    func willClose() {
        NotificationCenter.default.removeObserver(self)
        pane.web.configuration.userContentController.removeAllScriptMessageHandlers()
        pane.close()
    }

    func confirmClose(_ done: @escaping (Bool) -> Void) {
        guard dirty else { done(true); return }
        DesktopView.shared.dialog("Close without saving?", "Your changes to this file will be lost.", buttons: ["Cancel", "Close"]) { i, _ in done(i == 1) }
    }

    func setTitle(_ s: String) { subtitle = s; host?.titleChanged() }

    /// Sends an event to the page once it has said it is ready.
    func send(_ name: String, _ data: [String: Any]) {
        guard ready else {
            if name == "open" { pending.append((name, data)) }
            return
        }
        pane.web.callAsyncJavaScript("desk.emit(name, data)", arguments: ["name": name, "data": data], in: nil, in: .page) { _ in }
    }

    func becameReady() {
        ready = true
        pending.forEach { send($0.0, $0.1) }
        pending = []
    }

    func paneChanged(_ p: WebPane) {}
    func pane(_ p: WebPane, open url: URL) { DesktopView.shared.openInBrowser(url) }
    func pane(_ p: WebPane, adopt child: WebPane, popup: CGSize?) {}
    func paneClosed(_ p: WebPane) {}
    func pane(_ p: WebPane, fullscreen on: Bool) {}
    func pane(_ p: WebPane, shortcut k: KeyStroke) -> Bool {
        if k.mods.command, k.key.lowercased() == "w" { host?.requestClose(); return true }
        return false
    }
}

/// What built-in apps may ask for. Websites never get this channel.
final class BuiltinBridge: NSObject, WKScriptMessageHandlerWithReply {
    static let shared = BuiltinBridge()
    private struct Oops: LocalizedError { let errorDescription: String? }

    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage, replyHandler: @escaping (Any?, String?) -> Void) {
        guard m.frameInfo.isMainFrame, let pane = (m.webView as? DeskWebView)?.pane, pane.isBuiltin, let owner = pane.owner as? BuiltinContent,
              m.frameInfo.request.url?.isFileURL == true || pane.web.url?.isFileURL == true,
              let body = m.body as? [String: Any], let method = body["method"] as? String else { replyHandler(nil, "Not allowed"); return }
        let a = body["args"] as? [String: Any] ?? [:]
        do {
            if PhoneData.shared.handle(method, a, replyHandler) { return }
            if try !later(method, a, owner, replyHandler) { replyHandler(try now(method, a, owner) ?? NSNull(), nil) }
        } catch { replyHandler(nil, error.localizedDescription) }
    }

    private func str(_ a: [String: Any], _ k: String) throws -> String {
        guard let s = a[k] as? String else { throw Oops(errorDescription: "Missing \(k)") }
        return s
    }

    /// Requests that wait for the person. Returns false if the method isn't one of them.
    private func later(_ method: String, _ a: [String: Any], _ owner: BuiltinContent, _ reply: @escaping (Any?, String?) -> Void) throws -> Bool {
        let desk = DesktopView.shared
        switch method {
        case "ui.confirm":
            desk.dialog(try str(a, "title"), a["message"] as? String ?? "", buttons: ["Cancel", a["ok"] as? String ?? "OK"]) { i, _ in reply(i == 1, nil) }
        case "ui.prompt":
            desk.dialog(try str(a, "title"), a["message"] as? String ?? "", buttons: ["Cancel", a["ok"] as? String ?? "OK"], input: a["value"] as? String ?? "") { i, t in
                reply(i == 1 ? t as Any : NSNull(), nil)
            }
        case "files.link":
            desk.toast("Choose a folder on your phone")
            PhoneUI.shared.pickFolder { urls in
                guard let u = urls.first else { reply(NSNull(), nil); return }
                do { reply(try FileStore.shared.link(u), nil) } catch { reply(nil, error.localizedDescription) }
            }
        case "files.import", "files.importPhotos":
            let folder = try str(a, "path")
            _ = try FileStore.shared.resolve(folder)
            desk.toast(method == "files.import" ? "Choose files on your phone" : "Choose photos on your phone")
            let take: ([URL]) -> Void = { urls in
                var failed = 0
                for u in urls { do { try FileStore.shared.importCopy(of: u, into: folder) } catch { failed += 1 } }
                if failed > 0 { desk.toast("\(failed) of \(urls.count) could not be copied") }
                reply(urls.count - failed, nil)
            }
            if method == "files.import" { PhoneUI.shared.pickFiles(multiple: true, done: take) } else { PhoneUI.shared.pickPhotos(done: take) }
        default: return false
        }
        return true
    }

    private func now(_ method: String, _ a: [String: Any], _ owner: BuiltinContent) throws -> Any? {
        let files = FileStore.shared, desk = DesktopView.shared
        switch method {
        case "ready":
            DispatchQueue.main.async { owner.becameReady() }
            return Prefs.shared.snapshot()
        case "started": owner.pane.isStarting = false
        case "title": owner.setTitle(a["text"] as? String ?? "")
        case "dirty": owner.dirty = a["on"] as? Bool ?? false
        case "toast": desk.toast(try str(a, "text"))
        case "store.get": return UserDefaults.standard.string(forKey: "app.\(owner.app.id).\(try str(a, "key"))")
        case "store.set": UserDefaults.standard.set(try str(a, "value"), forKey: "app.\(owner.app.id).\(try str(a, "key"))")
        case "copy": UIPasteboard.general.string = try str(a, "text")
        case "prefs.set":
            guard Prefs.shared.set(try str(a, "key"), a["value"] ?? NSNull()) else { throw Oops(errorDescription: "That setting can't be changed to that value.") }
        case "wallpapers": return Theme.wallpapers
        case "files.list": return try files.list(try str(a, "path"))
        case "files.mkdir": try files.makeFolder(try str(a, "name"), in: try str(a, "path"))
        case "files.rename": try files.rename(try str(a, "path"), to: try str(a, "name"))
        case "files.delete": try files.delete(try str(a, "path"))
        case "files.read": return try files.readText(try str(a, "path"))
        case "files.write": return try files.writeText(try str(a, "path"), try str(a, "text"), isNew: a["isNew"] as? Bool ?? false)
        case "files.unlink": files.unlink(try str(a, "path"))
        case "files.open": desk.openFile(try files.existing(try str(a, "path")))
        case "files.share": PhoneUI.shared.share([try files.existing(try str(a, "path"))]); desk.toast("Sharing options are on your phone")
        case "apps.list": return AppCatalog.shared.custom.map { ["id": $0.id, "name": $0.name, "url": $0.url ?? ""] }
        case "apps.add":
            guard AppCatalog.shared.add(name: a["name"] as? String ?? "", url: try str(a, "url")) != nil else { throw Oops(errorDescription: "That doesn't look like a web address.") }
        case "apps.remove": AppCatalog.shared.remove(try str(a, "id"))
        case "clearWeb":
            WKWebsiteDataStore.default().removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) { desk.toast("Website data cleared") }
        case "updates": return Updates.shared.snapshot()
        case "updates.check": Updates.shared.check()
        case "updates.install": Updates.shared.install()
        case "info":
            let b = desk.bounds.size
            return ["screen": "\(Int(b.width)) × \(Int(b.height))", "monitor": Displays.shared.connected,
                    "version": Updates.shared.version, "ios": UIDevice.current.systemVersion]
        default: throw Oops(errorDescription: "Unknown request: \(method)")
        }
        return nil
    }
}
