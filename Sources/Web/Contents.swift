import UIKit
import WebKit

/// One website in its own window, without browser controls. Also shows files.
final class WebAppContent: UIView, WindowContent, WebPaneOwner {
    weak var host: WindowView?
    private let app: DeskApp
    let pane: WebPane
    var windowTitle: String {
        let t = pane.web.title ?? ""
        return app.kind == .viewer || t.isEmpty || t == app.name ? app.name : "\(t) · \(app.name)"
    }
    var sessionURLs: [String] { app.kind == .web ? [pane.web.url?.absoluteString].compactMap { $0 } : [] }

    init(app: DeskApp, url: URL?, adopting child: WebPane? = nil) {
        self.app = app
        pane = child ?? WebPane(configuration: WebEngine.configuration())
        super.init(frame: .zero)
        pane.owner = self
        addSubview(pane)
        if let url { pane.load(url) }
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() { super.layoutSubviews(); pane.frame = bounds }
    func takeFocus() { DesktopView.shared.setKeyTarget(pane) }
    func handleKey(_ k: KeyStroke) -> Bool { pane.handleKey(k) }
    func restyle() { pane.restyle() }
    func leaveFullscreen() { pane.exitFullscreen(); host?.isFullscreen = false }
    func willClose() { pane.close() }

    func paneChanged(_ p: WebPane) {
        host?.titleChanged()
        guard app.kind == .web, !p.web.isLoading, let page = p.web.url?.host,
              let home = app.url.flatMap({ URL(string: $0)?.host }), page == home else { return }
        p.send(["t": "icon"]) { [app] r in
            if let s = r["icon"] as? String, let u = URL(string: s) { IconStore.shared.fetch(u, for: app.id) }
        }
    }
    func pane(_ p: WebPane, open url: URL) { DesktopView.shared.openInBrowser(url) }
    func pane(_ p: WebPane, adopt child: WebPane, popup: CGSize?) { WebAppContent.place(child, popup: popup, from: host) }
    func paneClosed(_ p: WebPane) { host.map { DesktopView.shared.close($0) } }
    func pane(_ p: WebPane, fullscreen on: Bool) { host?.isFullscreen = on }
    func pane(_ p: WebPane, shortcut k: KeyStroke) -> Bool {
        if k.mods.command, k.key.lowercased() == "w" { host?.requestClose(); return true }
        return false
    }

    /// Sign-in popups get a small window of their own; anything else becomes a browser tab.
    static func place(_ child: WebPane, popup: CGSize?, from: WindowView?) {
        let desk = DesktopView.shared
        if popup == nil {
            if let w = desk.windows.last(where: { $0.app.kind == .browser }), let b = w.content as? BrowserContent {
                b.adopt(child)
                desk.activate(w)
                return
            }
            if let app = AppCatalog.shared.app("browser"), let b = desk.openNew(app).content as? BrowserContent {
                b.adopt(child, replacing: true)
                return
            }
        }
        let app = DeskApp(id: "popup", name: from?.app.name ?? "Popup", kind: .viewer, url: nil, symbol: "macwindow", color: "#64748B")
        desk.openWindow(app, WebAppContent(app: app, url: nil, adopting: child), size: popup ?? CGSize(width: 560, height: 680))
    }
}

/// The browser: tabs, address bar and pages.
final class BrowserContent: UIView, WindowContent, WebPaneOwner {
    private final class Tab {
        let pane: WebPane
        var blank: Bool
        init(_ p: WebPane, blank: Bool) { pane = p; self.blank = blank }
    }

    weak var host: WindowView?
    private var tabs: [Tab] = []
    private var current = 0
    private let strip = TabStrip()
    private let toolbar = UIView()
    private let address = DeskTextField()
    private let progress = UIView()
    private let area = UIView()
    private let newTab = NewTabView()
    private var back: DeskButton!
    private var forward: DeskButton!
    private var reload: DeskButton!
    private var more: DeskButton!

    var titleAccessory: UIView? { strip }
    var windowTitle: String { tab.map(title) ?? "Browser" }
    var sessionURLs: [String] { tabs.compactMap { $0.blank ? nil : $0.pane.web.url?.absoluteString } }
    var currentPane: WebPane? { tab?.pane }
    var tabCount: Int { tabs.count }
    private var tab: Tab? { tabs.indices.contains(current) ? tabs[current] : nil }

    init(urls: [URL]) {
        super.init(frame: .zero)
        for v in [area, toolbar] { addSubview(v) }
        area.addSubview(newTab)
        address.placeholder = "Search or type an address"
        address.selectAllOnFocus = true
        address.onSubmit = { [weak self] in self?.go($0) }
        address.onCancel = { [weak self] in self?.showAddress(); self?.takeFocus() }
        address.onOtherKey = { [weak self] k in self?.shortcut(k) ?? false }
        progress.isUserInteractionEnabled = false
        newTab.onPick = { [weak self] in self?.load($0) }
        strip.onSelect = { [weak self] in self?.select($0) }
        strip.onClose = { [weak self] in self?.closeTab($0) }
        strip.onNew = { [weak self] in self?.addTab(nil) }
        restyle()
        if urls.isEmpty { addTab(nil) } else { urls.prefix(12).forEach { addTab($0) } }
    }
    required init?(coder: NSCoder) { fatalError() }

    func restyle() {
        for b in [back, forward, reload, more] { b?.removeFromSuperview() }
        toolbar.backgroundColor = Theme.chromeIdle
        back = DeskButton(symbol: "chevron.left", size: 14) { [weak self] in self?.tab?.pane.web.goBack() }
        forward = DeskButton(symbol: "chevron.right", size: 14) { [weak self] in self?.tab?.pane.web.goForward() }
        reload = DeskButton(symbol: "arrow.clockwise", size: 14) { [weak self] in
            guard let p = self?.tab?.pane else { return }
            if p.web.isLoading { p.web.stopLoading() } else { p.reload() }
        }
        more = DeskButton(symbol: "ellipsis", size: 14) { [weak self] in self?.menu() }
        for v in [back!, forward!, reload!, address, more!, progress] as [UIView] { toolbar.addSubview(v) }
        address.refresh()
        progress.backgroundColor = Theme.accent
        strip.restyle()
        tabs.forEach { $0.pane.restyle() }
        newTab.rebuild()
        refresh()
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let h = px(46), s = px(34), y = (h - s) / 2
        toolbar.frame = CGRect(x: 0, y: 0, width: bounds.width, height: h)
        var x = px(8)
        for b in [back!, forward!, reload!] { b.frame = CGRect(x: x, y: y, width: s, height: s); x += s + px(2) }
        more.frame = CGRect(x: bounds.width - s - px(8), y: y, width: s, height: s)
        address.frame = CGRect(x: x + px(6), y: y, width: max(px(60), more.frame.minX - x - px(12)), height: s)
        area.frame = CGRect(x: 0, y: h, width: bounds.width, height: max(0, bounds.height - h))
        if host?.isFullscreen == true { toolbar.isHidden = true; area.frame = bounds } else { toolbar.isHidden = false }
        tabs.forEach { $0.pane.frame = area.bounds }
        newTab.frame = area.bounds
        layoutProgress()
    }

    private func layoutProgress() {
        let p = CGFloat(tab?.pane.web.estimatedProgress ?? 0), on = tab?.pane.web.isLoading == true && tab?.blank == false
        progress.isHidden = !on
        progress.frame = CGRect(x: 0, y: px(46) - px(2), width: bounds.width * p, height: px(2))
    }

    private func title(_ t: Tab) -> String {
        if t.blank { return "New tab" }
        let s = t.pane.web.title ?? ""
        return s.isEmpty ? t.pane.web.url?.host ?? "Loading…" : s
    }

    private func refresh() {
        guard back != nil else { return }
        strip.set(tabs.map(title), current: current)
        back.isEnabled = tab?.pane.web.canGoBack ?? false
        forward.isEnabled = tab?.pane.web.canGoForward ?? false
        reload.setSymbol(tab?.pane.web.isLoading == true ? "xmark" : "arrow.clockwise", 14)
        reload.setNeedsLayout()
        if !address.hasKeys { showAddress() }
        newTab.isHidden = tab?.blank != true
        layoutProgress()
        host?.titleChanged()
    }

    private func showAddress() {
        address.setText(tab?.blank == false ? tab?.pane.web.url?.absoluteString ?? "" : "")
    }

    // MARK: Tabs

    func addTab(_ url: URL?) {
        let p = WebPane(configuration: WebEngine.configuration())
        insert(Tab(p, blank: url == nil))
        if let url { p.load(url) }
        takeFocus()
    }

    func adopt(_ child: WebPane, replacing: Bool = false) {
        insert(Tab(child, blank: false))
        if replacing, tabs.count > 1, tabs[0].blank { closeTab(0) }
        takeFocus()
    }

    private func insert(_ t: Tab) {
        t.pane.owner = self
        area.addSubview(t.pane)
        t.pane.frame = area.bounds
        let i = tabs.isEmpty ? 0 : current + 1
        tabs.insert(t, at: i)
        select(i)
    }

    private func select(_ i: Int) {
        guard tabs.indices.contains(i) else { return }
        current = i
        for (n, t) in tabs.enumerated() { t.pane.isHidden = n != i || t.blank }
        showAddress()
        refresh()
        if host != nil { takeFocus() }
    }

    private func closeTab(_ i: Int) {
        guard tabs.indices.contains(i) else { return }
        let t = tabs.remove(at: i)
        t.pane.close()
        t.pane.removeFromSuperview()
        if tabs.isEmpty { host.map { DesktopView.shared.close($0) }; return }
        select(min(i < current ? current - 1 : current, tabs.count - 1))
    }

    private func go(_ text: String) {
        guard let u = Prefs.shared.resolve(text) else { return }
        load(u)
    }

    private func load(_ url: URL) {
        guard let t = tab else { return }
        t.blank = false
        t.pane.isHidden = false
        t.pane.load(url)
        DesktopView.shared.setKeyTarget(t.pane)
        refresh()
    }

    func takeFocus() {
        guard let t = tab, host != nil, DesktopView.shared.active === host else { return }
        if t.blank { address.focus() } else if !address.hasKeys { DesktopView.shared.setKeyTarget(t.pane) }
    }

    func handleKey(_ k: KeyStroke) -> Bool { shortcut(k) || (tab?.pane.handleKey(k) ?? false) }

    private func shortcut(_ k: KeyStroke) -> Bool {
        guard k.mods.command else { return false }
        switch k.key.lowercased() {
        case "t": addTab(nil); return true
        case "w": closeTab(current); return true
        case "l": address.focus(); address.selectAll(); return true
        case "n": AppCatalog.shared.app("browser").map { _ = DesktopView.shared.openNew($0) }; return true
        case "tab":
            let n = tabs.count
            select((current + (k.mods.contains(.shift) ? n - 1 : 1)) % n)
            return true
        case "1", "2", "3", "4", "5", "6", "7", "8": select(Int(k.key)! - 1); return true
        case "9": select(tabs.count - 1); return true
        default: return false
        }
    }

    private func menu() {
        guard let t = tab else { return }
        let url = t.blank ? nil : t.pane.web.url
        let f = more.superview!.convert(more.frame, to: DesktopView.shared)
        DesktopView.shared.showMenu([
            DeskMenuItem("New tab", "plus") { [weak self] in self?.addTab(nil) },
            DeskMenuItem("New window", "macwindow.badge.plus") { AppCatalog.shared.app("browser").map { _ = DesktopView.shared.openNew($0) } },
            .separator,
            DeskMenuItem("Install this site as an app", "plus.app", enabled: url != nil) { [weak self] in
                guard let self, let url else { return }
                DesktopView.shared.dialog("Install as an app", "It opens in its own window and gets an icon.", buttons: ["Cancel", "Install"],
                                          input: self.title(t), placeholder: "Name") { i, name in
                    if i == 1, let app = AppCatalog.shared.add(name: name, url: url.absoluteString) { DesktopView.shared.toast("\(app.name) added") }
                }
            },
            DeskMenuItem("Copy address", "link", enabled: url != nil) { UIPasteboard.general.string = url?.absoluteString },
            .separator,
            DeskMenuItem("Zoom in", "plus.magnifyingglass") { t.pane.setZoom(t.pane.zoom * 1.1) },
            DeskMenuItem("Zoom out", "minus.magnifyingglass") { t.pane.setZoom(t.pane.zoom / 1.1) },
            DeskMenuItem("Actual size", "1.magnifyingglass") { t.pane.setZoom(1) },
        ], at: CGPoint(x: f.maxX - px(230), y: f.maxY + px(4)))
    }

    func willClose() { tabs.forEach { $0.pane.close() } }
    func leaveFullscreen() { tab?.pane.exitFullscreen(); host?.isFullscreen = false }

    // MARK: WebPaneOwner

    func paneChanged(_ p: WebPane) { refresh() }
    func pane(_ p: WebPane, open url: URL) { addTab(url) }
    func pane(_ p: WebPane, adopt child: WebPane, popup: CGSize?) {
        if popup == nil { adopt(child) } else { WebAppContent.place(child, popup: popup, from: host) }
    }
    func paneClosed(_ p: WebPane) { if let i = tabs.firstIndex(where: { $0.pane === p }) { closeTab(i) } }
    func pane(_ p: WebPane, fullscreen on: Bool) {
        guard p === tab?.pane, let host, host.isFullscreen != on else { return }
        host.isFullscreen = on
        setNeedsLayout()
    }
    func pane(_ p: WebPane, shortcut k: KeyStroke) -> Bool { shortcut(k) }
}

private final class TabStrip: UIView {
    var onSelect: ((Int) -> Void)?
    var onClose: ((Int) -> Void)?
    var onNew: (() -> Void)?
    private var buttons: [TabButton] = []
    private var plus: DeskButton?

    func set(_ titles: [String], current: Int) {
        while buttons.count > titles.count { buttons.removeLast().removeFromSuperview() }
        while buttons.count < titles.count {
            let i = buttons.count
            let b = TabButton()
            b.onClick = { [weak self] in self?.onSelect?(i) }
            b.onMiddleClick = { [weak self] in self?.onClose?(i) }
            b.close.onClick = { [weak self] in self?.onClose?(i) }
            buttons.append(b)
            addSubview(b)
        }
        for (i, b) in buttons.enumerated() {
            b.label.text = titles[i]
            b.label.font = Theme.font(12.5)
            b.front = i == current
        }
        if plus == nil {
            let p = DeskButton(symbol: "plus", size: 13) { [weak self] in self?.onNew?() }
            addSubview(p)
            plus = p
        }
        setNeedsLayout()
    }

    /// Drops every button, so the next `set` makes them in the current colours and size.
    func restyle() {
        for b in buttons { b.removeFromSuperview() }
        buttons = []
        plus?.removeFromSuperview()
        plus = nil
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let room = bounds.width - px(36), w = min(px(210), max(px(50), room / CGFloat(max(buttons.count, 1))))
        for (i, b) in buttons.enumerated() { b.frame = CGRect(x: CGFloat(i) * w, y: px(5), width: w - px(3), height: bounds.height - px(5)) }
        plus?.frame = CGRect(x: CGFloat(buttons.count) * w + px(2), y: px(6), width: px(28), height: px(28))
    }

    /// Empty space drags the window.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let v = super.hitTest(point, with: event)
        return v === self ? superview : v
    }
}

private final class TabButton: DeskButton {
    let close = DeskButton(symbol: "xmark", size: 9)
    var front = false { didSet { paint() } }

    init() {
        super.init()
        centered = false
        layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        addSubview(close)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func paint() {
        super.paint()
        if front { backgroundColor = Theme.chromeIdle }
        label.textColor = front ? Theme.text : Theme.subtext
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let s = px(20)
        close.frame = CGRect(x: bounds.width - s - px(5), y: (bounds.height - s) / 2, width: s, height: s)
        close.isHidden = bounds.width < px(70) && !front
        label.frame = CGRect(x: px(10), y: 0, width: max(0, close.frame.minX - px(14)), height: bounds.height)
    }
}

/// What a blank tab shows.
private final class NewTabView: UIView {
    var onPick: ((URL) -> Void)?
    private var buttons: [DeskButton] = []

    init() { super.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError() }

    func rebuild() {
        backgroundColor = Theme.window
        buttons.forEach { $0.removeFromSuperview() }
        buttons = AppCatalog.shared.all.filter { $0.kind == .web }.prefix(18).map { app in
            let b = SiteTile(app)
            b.onClick = { [weak self] in app.url.flatMap { URL(string: $0) }.map { self?.onPick?($0) } }
            addSubview(b)
            return b
        }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = px(116), h = px(104), cols = max(1, min(6, Int((bounds.width - px(40)) / w)))
        let left = (bounds.width - CGFloat(cols) * w) / 2, top = max(px(20), bounds.height * 0.16)
        for (i, b) in buttons.enumerated() {
            b.frame = CGRect(x: left + CGFloat(i % cols) * w, y: top + CGFloat(i / cols) * h, width: w - px(8), height: h - px(8))
            b.isHidden = b.frame.maxY > bounds.height
        }
    }
}

private final class SiteTile: DeskButton {
    init(_ app: DeskApp) {
        super.init(title: app.name, size: 12)
        icon.image = IconStore.shared.icon(for: app, size: px(40))
        label.textAlignment = .center
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layoutSubviews() {
        super.layoutSubviews()
        let s = px(40)
        icon.frame = CGRect(x: (bounds.width - s) / 2, y: px(14), width: s, height: s)
        label.frame = CGRect(x: px(4), y: px(62), width: bounds.width - px(8), height: px(18))
    }
}
