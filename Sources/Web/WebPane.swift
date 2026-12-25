import UIKit
import WebKit

@MainActor enum WebEngine {
    static let world = WKContentWorld.world(name: "PocketDeskInput")
    static let bridge = WebBridge()

    private static func script(_ name: String, _ world: WKContentWorld, allFrames: Bool = true) -> WKUserScript {
        let url = Bundle.main.url(forResource: name, withExtension: "js")!
        // The app is broken without these, so a missing file should be loud.
        let source = try! String(contentsOf: url, encoding: .utf8)
        return WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: !allFrames, in: world)
    }

    static func configuration(builtin: Bool = false) -> WKWebViewConfiguration {
        let c = WKWebViewConfiguration()
        c.allowsInlineMediaPlayback = true
        c.mediaTypesRequiringUserActionForPlayback = []
        // Otherwise iOS may pull a video out of its window and play it across the whole monitor.
        c.allowsAirPlayForMediaPlayback = false
        c.allowsPictureInPictureMediaPlayback = false
        c.defaultWebpagePreferences.preferredContentMode = .desktop
        c.preferences.javaScriptCanOpenWindowsAutomatically = true
        let major = UIDevice.current.systemVersion.split(separator: ".").first ?? "18"
        c.applicationNameForUserAgent = "Version/\(major).0 Safari/605.1.15"
        let u = c.userContentController
        if #unavailable(iOS 18.4) {
            u.addUserScript(WKUserScript(source: "window.__pdNoUpload = true", injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page))
        }
        u.addUserScript(script("page", .page))
        u.addUserScript(script("input", world))
        u.add(bridge, contentWorld: world, name: "pdInput")
        u.add(bridge, contentWorld: .page, name: "pdPage")
        if builtin {
            c.setURLSchemeHandler(PhotoPictures.shared, forURLScheme: PhotoPictures.scheme)
            u.addScriptMessageHandler(BuiltinBridge.shared, contentWorld: .page, name: "desk")
        }
        return c
    }
}

final class DeskWebView: WKWebView {
    weak var pane: WebPane?
    // Typing always arrives through the phone. If a page took it over, taking it back would also clear the page's own focus.
    override var canBecomeFirstResponder: Bool { false }
    @discardableResult override func becomeFirstResponder() -> Bool { false }
}

final class WebBridge: NSObject, WKScriptMessageHandler {
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        guard let pane = (m.webView as? DeskWebView)?.pane, let body = m.body as? [String: Any] else { return }
        if m.name == "pdInput", let code = body["claim"] as? String, let id = body["id"] as? String {
            pane.claimed(code, by: WebPane.Frame(id: id, info: m.frameInfo))
        }
        guard m.name == "pdPage" else { return }
        if m.frameInfo.isMainFrame, let on = body["fullscreen"] as? Bool { pane.owner?.pane(pane, fullscreen: on) }
        if body["upload"] != nil { DesktopView.shared.toast("Uploading files to websites needs iOS 18.4 or later") }
    }
}

@MainActor protocol WebPaneOwner: AnyObject {
    func paneChanged(_ p: WebPane)
    func pane(_ p: WebPane, open url: URL)
    func pane(_ p: WebPane, adopt child: WebPane, popup: CGSize?)
    func paneClosed(_ p: WebPane)
    func pane(_ p: WebPane, fullscreen on: Bool)
    func pane(_ p: WebPane, shortcut k: KeyStroke) -> Bool
}

/// A web page on the desktop. Turns pointer and key events into input for the page, one at a time and in order.
final class WebPane: UIView, PointerTarget, KeyTarget {
    typealias Reply = [String: Any]
    /// A frame inside the page. The id is new for every page the frame loads.
    struct Frame { let id: String, info: WKFrameInfo }
    private struct Item { var event: [String: Any]; var done: ((Reply) -> Void)? }

    let web: DeskWebView
    weak var owner: WebPaneOwner?
    private(set) var editable = false
    private(set) var zoom: CGFloat = 1
    private var queue: [Item] = []
    private var busy = false
    private var ticket = 0
    private var claims: [String: Frame] = [:]
    private var claimOrder: [String] = []
    private var waiting: [String: (Frame?) -> Void] = [:]
    /// The frames under the pointer, and those of the last click. Outermost first.
    private var hovered: [Frame] = []
    private var clicked: [Frame] = []
    /// Where the last click landed, so a dropdown's answer goes back to the frame that has the dropdown.
    private var answerFrame: WKFrameInfo?
    private var observers: [NSKeyValueObservation] = []
    private var errorView: UIView?
    private var failedURL: URL?
    var isBuiltin = false
    /// While a built-in app starts, typing waits for it.
    var isStarting = false { didSet { pump() } }
    var wantsKeyboard: Bool { editable }
    func findCaret(_ found: @escaping (CGRect?) -> Void) {
        guard editable else { found(nil); return }
        send(["t": "caret"]) { [weak self] r in
            guard let self, let c = r["caret"] as? [Double], c.count == 2 else { found(nil); return }
            let top = min(max(c[0], 0), 1) * self.bounds.height, end = min(max(c[1], 0), 1) * self.bounds.height
            found(self.convert(CGRect(x: 0, y: top, width: 1, height: end - top), to: DesktopView.shared))
        }
    }

    init(configuration: WKWebViewConfiguration) {
        web = DeskWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600), configuration: configuration)
        super.init(frame: web.frame)
        web.pane = self
        web.isUserInteractionEnabled = false
        web.navigationDelegate = self
        web.uiDelegate = self
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.scrollView.showsHorizontalScrollIndicator = false
        web.allowsLinkPreview = false
        #if DEBUG
        web.isInspectable = true
        #endif
        addSubview(web)
        let changed: () -> Void = { [weak self] in
            MainActor.assumeIsolated { if let self { self.owner?.paneChanged(self) } }
        }
        observers = [
            web.observe(\.title) { _, _ in changed() },
            web.observe(\.url) { _, _ in changed() },
            web.observe(\.isLoading) { _, _ in changed() },
            web.observe(\.estimatedProgress) { _, _ in changed() },
        ]
        restyle()
    }
    required init?(coder: NSCoder) { fatalError() }

    /// How much larger than normal the page is shown.
    private var magnification: CGFloat { min(max(Theme.scale * zoom, 0.25), 5) }

    func restyle() {
        // Phones lay a page out at the width it asks for, or 980 points, and then magnify it. Computers ignore that and use the
        // window's width. There is no public way to choose this; if iOS drops this one, pages only look bigger.
        // pageZoom is no substitute: it magnifies a page without laying it out narrower, so its right side ends up outside the window.
        let viewport = NSSelectorFromString("_overrideViewportWithArguments:")
        if web.responds(to: viewport) { web.perform(viewport, with: ["initial-scale": "\(Double(magnification))"]) }
        else { web.pageZoom = magnification }
        web.overrideUserInterfaceStyle = Theme.dark ? .dark : .light
        web.underPageBackgroundColor = Theme.window
        backgroundColor = Theme.window
    }

    func setZoom(_ z: CGFloat) {
        zoom = min(max(z, 0.4), 3)
        restyle()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        web.frame = bounds
        errorView?.frame = bounds
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !isHidden, bounds.contains(point) else { return nil }
        if let errorView, let v = errorView.hitTest(point, with: event), v is DeskButton { return v }
        return self
    }

    func load(_ url: URL) {
        clearError()
        if url.isFileURL { web.loadFileURL(url, allowingReadAccessTo: isBuiltin ? url.deletingLastPathComponent().deletingLastPathComponent() : url) }
        else { web.load(URLRequest(url: url)) }
    }

    func reload() {
        if let u = failedURL { load(u) } else { web.reload() }
    }

    func close() {
        observers = []
        web.stopLoading()
        web.navigationDelegate = nil
        web.uiDelegate = nil
        web.loadHTMLString("", baseURL: nil)
        queue = []
        waiting.values.forEach { $0(nil) }
        waiting = [:]
    }

    // MARK: Sending input

    func send(_ event: [String: Any], done: ((Reply) -> Void)? = nil) {
        let t = event["t"] as? String
        if isStarting, ["move", "leave", "down", "up", "scroll"].contains(t) { return } // Nothing to point at yet.
        if done == nil, let last = queue.last, last.done == nil, last.event["t"] as? String == t {
            // While the page is busy, keep only the newest position and add up scrolling, so input never lags behind.
            if t == "move" { queue[queue.count - 1].event = event; return }
            if t == "scroll" {
                var e = event
                for k in ["dx", "dy"] { e[k] = (last.event[k] as? Double ?? 0) + (event[k] as? Double ?? 0) }
                queue[queue.count - 1].event = e
                return
            }
        }
        queue.append(Item(event: event, done: done))
        pump()
    }

    private func pump() {
        guard !busy, !isStarting, !queue.isEmpty else { return }
        busy = true
        ticket += 1
        let mine = ticket, item = queue.removeFirst()
        let finish: (Reply, Bool) -> Void = { [weak self] r, real in
            guard let self, self.ticket == mine, self.busy else { return }
            self.busy = false
            if real { self.handle(r, for: item.event) }
            item.done?(r)
            self.pump()
        }
        // A page stuck in a long task must not freeze its window for good.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { finish([:], false) }
        run(item.event, in: []) { finish($0, true) }
    }

    private func call(_ event: [String: Any], in frame: WKFrameInfo?, done: @escaping (Reply) -> Void = { _ in }) {
        web.callAsyncJavaScript("return window.__pd ? window.__pd.run(e) : '{}'", arguments: ["e": event], in: frame, in: WebEngine.world) { result in
            MainActor.assumeIsolated {
                guard case .success(let value) = result, let s = value as? String,
                      let r = (try? JSONSerialization.jsonObject(with: Data(s.utf8))) as? Reply else { done([:]); return }
                #if DEBUG
                if let e = r["error"] { print("PocketDesk input error:", e, event) }
                #endif
                done(r)
            }
        }
    }

    /// Runs an event in the page, following it into frames from other sites. `path` is the frames entered so far.
    private func run(_ event: [String: Any], in path: [Frame], done: @escaping (Reply) -> Void) {
        call(event, in: path.last?.info) { [weak self] r in
            guard let self else { return }
            guard let code = r["frame"] as? String, path.count < 6 else {
                self.track(event, path)
                done(r)
                return
            }
            var next = event
            if let nx = r["nx"], let ny = r["ny"] { next["nx"] = nx; next["ny"] = ny }
            self.awaitClaim(code) { frame in
                guard let frame else { done([:]); return }
                self.run(next, in: path + [frame], done: done)
            }
        }
    }

    /// A frame can't tell when the pointer or the caret has gone somewhere else, so it is told from here.
    private func track(_ event: [String: Any], _ path: [Frame]) {
        func left(_ old: [Frame], _ message: String) {
            for f in old where !path.contains(where: { $0.id == f.id }) { call(["t": message], in: f.info) }
        }
        switch event["t"] as? String {
        case "move", "leave": left(hovered, "leave"); hovered = path
        case "down": left(clicked, "away"); clicked = path
        case "up": answerFrame = path.last?.info
        default: break
        }
    }

    func claimed(_ code: String, by frame: Frame) {
        if let w = waiting.removeValue(forKey: code) { w(frame); return }
        claims[code] = frame
        claimOrder.append(code)
        if claimOrder.count > 16 { claims[claimOrder.removeFirst()] = nil }
    }

    private func awaitClaim(_ code: String, _ done: @escaping (Frame?) -> Void) {
        if let f = claims.removeValue(forKey: code) { done(f); return }
        waiting[code] = done
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            self?.waiting.removeValue(forKey: code)?(nil)
        }
    }

    private func place(_ e: PointerEvent) -> [String: Any] {
        let p = e.local(in: self)
        return ["nx": Double(p.x / max(bounds.width, 1)), "ny": Double(p.y / max(bounds.height, 1)), "m": e.mods.rawValue]
    }

    func pointer(_ e: PointerEvent) {
        var m = place(e)
        switch e.phase {
        case .move: m["t"] = "move"; send(m)
        case .exit: send(["t": "leave"])
        case .down:
            DesktopView.shared.setKeyTarget(self)
            m["t"] = "down"; m["b"] = e.button.rawValue; m["n"] = min(e.clicks, 3)
            send(m)
        case .up:
            m["t"] = "up"; m["b"] = e.button.rawValue; m["n"] = min(e.clicks, 3)
            send(m)
        case .scroll:
            if e.mods.command {
                if abs(e.delta.dy) > 2 { setZoom(zoom * (e.delta.dy > 0 ? 0.97 : 1.03)) }
                return
            }
            if glide(e) { return }
            m["t"] = "scroll"
            m["dx"] = Double(e.delta.dx / magnification)
            m["dy"] = Double(e.delta.dy / magnification)
            send(m)
        }
    }

    // MARK: Smooth scrolling

    /// What the page last scrolled. As long as the pointer stays where it is, it is moved directly, which iOS does without waiting
    /// for the page. A page that handles the wheel itself, such as a map, never gets here.
    private struct Glide {
        weak var view: UIScrollView?
        var at: CGPoint, last: TimeInterval
        /// The page's own last step takes a moment to reach the screen, and would undo anything done before that. Until the view
        /// has got here, movement is held back.
        var expect: CGPoint?
        var held = CGVector.zero
        let since: TimeInterval
    }
    private var gliding: Glide?
    private(set) var glides = 0
    private var settle: DispatchWorkItem?

    private func glide(_ e: PointerEvent) -> Bool {
        guard let g = gliding, let v = g.view, v.window != nil else { gliding = nil; return false }
        let now = CACurrentMediaTime()
        guard g.expect != nil || now - g.last < 0.35, hypot(g.at.x - e.location.x, g.at.y - e.location.y) < 3 else { gliding = nil; return false }
        gliding?.last = now
        gliding?.held.dx += e.delta.dx
        gliding?.held.dy += e.delta.dy
        moveHeld()
        // Something else lies under the pointer afterwards.
        settle?.cancel()
        var m = place(e)
        m["t"] = "move"
        let w = DispatchWorkItem { [weak self] in self?.send(m) }
        settle = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: w)
        return true
    }

    private func moveHeld() {
        guard let g = gliding, let v = g.view else { return }
        if let x = g.expect, hypot(v.contentOffset.x - x.x, v.contentOffset.y - x.y) > 1.5 {
            guard CACurrentMediaTime() - g.since > 0.25 else { return }
            // It went somewhere else after all. The page gets to do this step.
            gliding = nil
            guard g.held != .zero else { return }
            var m = place(PointerEvent(phase: .scroll, location: g.at))
            m["t"] = "scroll"
            m["dx"] = Double(g.held.dx / magnification)
            m["dy"] = Double(g.held.dy / magnification)
            send(m)
            return
        }
        gliding?.expect = nil
        gliding?.held = .zero
        guard g.held != .zero else { return }
        // A box inside the page counts in the page's own, unmagnified points.
        let k = v === web.scrollView ? 1 : max(v.convert(CGRect(x: 0, y: 0, width: 100, height: 100), to: self).width / 100, 0.01)
        let i = v.adjustedContentInset
        var o = v.contentOffset
        let maxX = v.contentSize.width - v.bounds.width + i.right, maxY = v.contentSize.height - v.bounds.height + i.bottom
        if maxX > -i.left + 1 { o.x = min(max(o.x + g.held.dx / k, -i.left), maxX) }
        if maxY > -i.top + 1 { o.y = min(max(o.y + g.held.dy / k, -i.top), maxY) }
        if o != v.contentOffset { v.setContentOffset(o, animated: false) }
        glides += 1
    }

    /// Looks again shortly, in case no more movement comes.
    private func watchHeld() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.008) { [weak self] in
            guard let self, self.gliding?.expect != nil else { return }
            self.moveHeld()
            self.watchHeld()
        }
    }

    private func startGliding(_ r: Reply, at p: CGPoint) {
        guard let what = r["scrolled"] as? String, let to = r["at"] as? [Double], to.count == 2 else { return }
        var found: UIScrollView?
        if what == "page" { found = web.scrollView } else if let b = r["box"] as? [Double], b.count == 7, b[6] > 0 {
            // iOS gives each scrolling box a view of its own. It is recognised by its place and by the size of its contents.
            let s = web.bounds.width / CGFloat(b[6])
            let want = CGRect(x: CGFloat(b[0]) * s, y: CGFloat(b[1]) * s, width: CGFloat(b[2]) * s, height: CGFloat(b[3]) * s)
            func look(_ v: UIView) {
                for c in v.subviews {
                    if let c = c as? UIScrollView {
                        let f = c.convert(c.bounds, to: web), k = f.width / max(c.bounds.width, 1)
                        if abs(f.minX - want.minX) < 4, abs(f.minY - want.minY) < 4, abs(f.width - want.width) < 4, abs(f.height - want.height) < 4,
                           abs(c.contentSize.height * k - CGFloat(b[5]) * s) < 6 { found = c }
                    }
                    look(c)
                }
            }
            look(web.scrollView)
        }
        guard let found else { return }
        // A step that is still waiting for the page is taken over. If more than that is waiting, the next answer will do.
        var held = CGVector.zero
        let waiting = queue.filter { $0.event["t"] as? String == "scroll" }.count
        if waiting > 0 {
            guard waiting == 1, let e = queue.last?.event, e["t"] as? String == "scroll" else { return }
            queue.removeLast()
            held = CGVector(dx: CGFloat(e["dx"] as? Double ?? 0) * magnification, dy: CGFloat(e["dy"] as? Double ?? 0) * magnification)
        }
        let z = found === web.scrollView ? found.zoomScale : 1, now = CACurrentMediaTime()
        gliding = Glide(view: found, at: p, last: now, expect: CGPoint(x: CGFloat(to[0]) * z, y: CGFloat(to[1]) * z), held: held, since: now)
        moveHeld()
        watchHeld()
    }

    private var shape = CursorKind.arrow
    func cursor(at local: CGPoint) -> CursorKind { shape }

    func focusChanged(_ focused: Bool) { send(["t": focused ? "state" : "away"]) }

    func handleKey(_ k: KeyStroke) -> Bool {
        if owner?.pane(self, shortcut: k) == true { return true }
        if k.mods.command {
            switch k.key {
            case "=", "+": setZoom(zoom * 1.1); return true
            case "-": setZoom(zoom / 1.1); return true
            case "0": setZoom(1); return true
            case "r", "R": reload(); return true
            default: break
            }
        }
        if k.mods.contains(.alt) {
            if k.key == "ArrowLeft" { web.goBack(); return true }
            if k.key == "ArrowRight" { web.goForward(); return true }
        }
        var e: [String: Any] = ["t": "key", "key": k.key, "m": k.mods.rawValue]
        if let t = k.text, !k.mods.command { e["text"] = t }
        send(e)
        return true
    }

    // MARK: Answers from the page

    private func handle(_ r: Reply, for event: [String: Any]) {
        let desk = DesktopView.shared
        if event["t"] as? String == "scroll" { startGliding(r, at: desk.pointerLocation) }
        if let c = (r["cursor"] as? String).flatMap(CursorKind.init(rawValue:)) {
            shape = c
            desk.setCursor(c, from: self)
        }
        if let e = r["editable"] as? Bool, e != editable || event["t"] as? String == "down" {
            editable = e
            if desk.isKeyTarget(self) { desk.refreshKeyboard() }
        }
        if let s = r["openNew"] as? String, let u = URL(string: s) { owner?.pane(self, open: u) }
        if let s = r["copy"] as? String { UIPasteboard.general.string = s }
        if r["wantPaste"] != nil { pasteText() }
        if r["unused"] != nil, event["key"] as? String == "Escape", (superviewWindow?.isFullscreen ?? false) { exitFullscreen() }
        if let list = r["select"] as? [[String: Any]] {
            let z = magnification, p = desk.pointerLocation
            let at = CGPoint(x: p.x + CGFloat(r["dx"] as? Double ?? 0) * z, y: p.y + CGFloat(r["dy"] as? Double ?? 0) * z)
            desk.showMenu(list.map { o in
                DeskMenuItem(o["t"] as? String ?? "", enabled: !(o["d"] as? Bool ?? false), checked: o["s"] as? Bool ?? false) { [weak self] in
                    self?.reply(["t": "pick", "i": o["n"] as? Int ?? 0])
                }
            }, at: at, minWidth: CGFloat(r["w"] as? Double ?? 0) * z)
        }
        if let kind = r["ask"] as? String {
            let hint = ["date": "YYYY-MM-DD", "time": "HH:MM", "datetime-local": "YYYY-MM-DDTHH:MM", "month": "YYYY-MM", "week": "YYYY-W01", "color": "#RRGGBB"][kind] ?? ""
            desk.dialog("Enter a \(kind == "datetime-local" ? "date and time" : kind)", "Format: \(hint)", buttons: ["Cancel", "OK"],
                        input: r["value"] as? String ?? "", placeholder: hint) { [weak self] i, text in
                if i == 1 { self?.reply(["t": "pick", "value": text]) }
            }
        }
        if let m = r["menu"] as? [String: Any] { contextMenu(m) }
    }

    /// Answers go to the frame that asked. Going through the queue would send them to wherever the pointer is now.
    private func reply(_ event: [String: Any]) { call(event, in: answerFrame) }

    func pasteText() {
        guard let s = UIPasteboard.general.string, !s.isEmpty else { return }
        send(["t": "paste", "text": s])
    }

    func exitFullscreen() { send(["t": "exitFullscreen"]) }

    private var superviewWindow: WindowView? {
        var v = superview
        while let x = v { if let w = x as? WindowView { return w }; v = x.superview }
        return nil
    }

    private func contextMenu(_ m: [String: Any]) {
        let link = m["link"] as? String ?? "", image = m["image"] as? String ?? "", text = m["text"] as? String ?? ""
        let edit = m["editable"] as? Bool ?? false
        var items: [DeskMenuItem] = []
        if let u = URL(string: link), !link.isEmpty {
            items.append(DeskMenuItem("Open link in new tab", "plus.square.on.square") { [weak self] in self.map { $0.owner?.pane($0, open: u) } })
            items.append(DeskMenuItem("Copy link", "link") { UIPasteboard.general.string = link })
        }
        if let u = URL(string: image), !image.isEmpty {
            items.append(DeskMenuItem("Save image to Files", "square.and.arrow.down") { [weak self] in self?.download(u) })
            items.append(DeskMenuItem("Copy image address", "photo") { UIPasteboard.general.string = image })
        }
        if !items.isEmpty { items.append(.separator) }
        if edit { items.append(DeskMenuItem("Cut", "scissors", enabled: !text.isEmpty) { [weak self] in self?.send(["t": "key", "key": "x", "m": KeyMods.ctrl.rawValue]) }) }
        if edit || !text.isEmpty { items.append(DeskMenuItem("Copy", "doc.on.doc", enabled: !text.isEmpty) { UIPasteboard.general.string = text }) }
        if edit { items.append(DeskMenuItem("Paste", "clipboard") { [weak self] in self?.pasteText() }) }
        if !text.isEmpty, !isBuiltin, let u = Prefs.shared.searchURL(String(text.prefix(200))) {
            items.append(DeskMenuItem("Search the web for this", "magnifyingglass") { [weak self] in self.map { $0.owner?.pane($0, open: u) } })
        }
        items.append(DeskMenuItem("Select all", "selection.pin.in.out") { [weak self] in self?.send(["t": "key", "key": "a", "m": KeyMods.ctrl.rawValue]) })
        if !isBuiltin {
            items.append(.separator)
            items.append(DeskMenuItem("Back", "chevron.left", enabled: web.canGoBack) { [weak self] in self?.web.goBack() })
            items.append(DeskMenuItem("Forward", "chevron.right", enabled: web.canGoForward) { [weak self] in self?.web.goForward() })
            items.append(DeskMenuItem("Reload", "arrow.clockwise") { [weak self] in self?.reload() })
        }
        DesktopView.shared.showMenu(items, at: DesktopView.shared.pointerLocation)
    }

    private func download(_ url: URL) {
        web.startDownload(using: URLRequest(url: url)) { [weak self] d in
            MainActor.assumeIsolated { d.delegate = self }
        }
    }

    private var targets: [ObjectIdentifier: URL] = [:]

    // MARK: Errors

    private func clearError() {
        errorView?.removeFromSuperview()
        errorView = nil
        failedURL = nil
    }

    private func showError(_ message: String, url: URL?) {
        clearError()
        failedURL = url
        let v = UIView(frame: bounds)
        v.backgroundColor = Theme.window
        let l = UILabel()
        l.numberOfLines = 0
        l.textAlignment = .center
        l.textColor = Theme.text
        l.font = Theme.font(15)
        l.text = "This page didn't open.\n\(message)"
        l.frame = CGRect(x: bounds.midX - px(240), y: bounds.midY - px(80), width: px(480), height: px(80))
        l.autoresizingMask = [.flexibleLeftMargin, .flexibleRightMargin, .flexibleTopMargin, .flexibleBottomMargin]
        let b = DeskButton(title: "Try again", size: 14) { [weak self] in self?.reload() }
        b.filled = true
        b.frame = CGRect(x: bounds.midX - px(60), y: bounds.midY + px(12), width: px(120), height: px(36))
        b.autoresizingMask = l.autoresizingMask
        v.addSubview(l)
        v.addSubview(b)
        addSubview(v)
        errorView = v
    }

    /// Navigations that iOS would hand to an installed app (say, a YouTube link) stay in their window. Switching apps
    /// would take the desktop off the monitor. The value has no public name; if iOS drops it, links open as usual.
    private static let stayHere = WKNavigationActionPolicy(rawValue: WKNavigationActionPolicy.allow.rawValue + 2) ?? .allow
}

extension WebPane: WKNavigationDelegate, WKDownloadDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url, let scheme = url.scheme?.lowercased() else { decisionHandler(.cancel); return }
        if isBuiltin {
            // Built-in apps can reach files and settings, so nothing from the web may ever load in their place.
            let inside = url.isFileURL && url.standardizedFileURL.path.hasPrefix(Bundle.main.bundleURL.standardizedFileURL.path)
            decisionHandler(inside || url.absoluteString == "about:blank" ? .allow : .cancel)
            if ["http", "https"].contains(scheme) { DesktopView.shared.openInBrowser(url) }
            return
        }
        if action.shouldPerformDownload { decisionHandler(.download); return }
        switch scheme {
        case "http", "https": decisionHandler(WebPane.stayHere)
        case "about", "blob", "data", "javascript": decisionHandler(.allow)
        case "file": decisionHandler(web.url?.isFileURL ?? true ? .allow : .cancel)
        default:
            decisionHandler(.cancel)
            if action.targetFrame?.isMainFrame ?? true { DesktopView.shared.toast("That link opens another app on the phone, so it was blocked") }
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        let header = (response.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition")?.lowercased() ?? ""
        decisionHandler(!response.canShowMIMEType || header.hasPrefix("attachment") ? .download : .allow)
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) { download.delegate = self }
    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) { download.delegate = self }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        if failedURL != nil { clearError() }
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        hovered = []
        clicked = []
        answerFrame = nil
        editable = false
        owner?.pane(self, fullscreen: false)
        if DesktopView.shared.isKeyTarget(self) { DesktopView.shared.refreshKeyboard() }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        focusChanged(DesktopView.shared.isKeyTarget(self))
        owner?.paneChanged(self)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let e = error as NSError
        // Cancelled, or turned into a download: not failures.
        if e.code == NSURLErrorCancelled || (e.domain == "WebKitErrorDomain" && e.code == 102) { return }
        showError(e.localizedDescription, url: e.userInfo[NSURLErrorFailingURLErrorKey] as? URL ?? web.url)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        busy = false
        ticket += 1
        queue = []
        isStarting = isBuiltin
        web.reload()
    }

    func webView(_ webView: WKWebView, didReceive challenge: URLAuthenticationChallenge,
                 completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let space = challenge.protectionSpace
        guard [NSURLAuthenticationMethodHTTPBasic, NSURLAuthenticationMethodHTTPDigest].contains(space.authenticationMethod),
              challenge.previousFailureCount < 3 else { completionHandler(.performDefaultHandling, nil); return }
        let desk = DesktopView.shared
        desk.dialog("Sign in to \(space.host)", "User name", buttons: ["Cancel", "Next"], input: "") { i, user in
            guard i == 1 else { completionHandler(.cancelAuthenticationChallenge, nil); return }
            desk.dialog("Sign in to \(space.host)", "Password for \(user)", buttons: ["Cancel", "Sign in"], input: "", secure: true) { i, pass in
                guard i == 1 else { completionHandler(.cancelAuthenticationChallenge, nil); return }
                completionHandler(.useCredential, URLCredential(user: user, password: pass, persistence: .forSession))
            }
        }
    }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String,
                  completionHandler: @escaping (URL?) -> Void) {
        let dest = try? FileStore.shared.downloadTarget(suggestedFilename)
        targets[ObjectIdentifier(download)] = dest
        if let dest { DesktopView.shared.toast("Downloading \(dest.lastPathComponent)") }
        completionHandler(dest)
    }

    func downloadDidFinish(_ download: WKDownload) {
        let url = targets.removeValue(forKey: ObjectIdentifier(download))
        FileStore.shared.changed()
        DesktopView.shared.toast("Saved \(url?.lastPathComponent ?? "file") to Files, in Downloads")
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        targets[ObjectIdentifier(download)] = nil
        DesktopView.shared.toast("Download failed: \(error.localizedDescription)")
    }
}

extension WebPane: WKUIDelegate {
    private var site: String { web.url?.host ?? "This page" }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction,
                 windowFeatures f: WKWindowFeatures) -> WKWebView? {
        guard let owner, !isBuiltin else {
            if let u = action.request.url, ["http", "https"].contains(u.scheme ?? "") { DesktopView.shared.openInBrowser(u) }
            return nil
        }
        let child = WebPane(configuration: configuration)
        var popup: CGSize?
        if let w = f.width?.doubleValue, let h = f.height?.doubleValue, w > 50, h > 50 { popup = CGSize(width: w, height: h) }
        owner.pane(self, adopt: child, popup: popup)
        return child.web
    }

    func webViewDidClose(_ webView: WKWebView) { owner?.paneClosed(self) }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        DesktopView.shared.dialog(site, message) { _, _ in completionHandler() }
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        DesktopView.shared.dialog(site, message, buttons: ["Cancel", "OK"]) { i, _ in completionHandler(i == 1) }
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        DesktopView.shared.dialog(site, prompt, buttons: ["Cancel", "OK"], input: defaultText ?? "") { i, t in completionHandler(i == 1 ? t : nil) }
    }

    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo,
                 type: WKMediaCaptureType, decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        let what = type == .camera ? "camera" : type == .microphone ? "microphone" : "camera and microphone"
        DesktopView.shared.dialog("Allow \(origin.host) to use your \(what)?", "It uses the phone's \(what). iOS may also ask on the phone.",
                                  buttons: ["Don't allow", "Allow"]) { i, _ in decisionHandler(i == 1 ? .grant : .deny) }
    }

    @available(iOS 18.4, *)
    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping ([URL]?) -> Void) {
        DesktopView.shared.toast("Choose the file on your phone")
        PhoneUI.shared.pickFiles(multiple: parameters.allowsMultipleSelection) { completionHandler($0.isEmpty ? nil : $0) }
    }
}
