import UIKit

/// The whole desktop: wallpaper, icons, windows, taskbar and pointer. One instance lives for as long as the app
/// does and moves between the monitor and the phone's preview, so windows survive unplugging the cable.
final class DesktopView: UIView {
    static let shared = DesktopView(frame: CGRect(x: 0, y: 0, width: 1600, height: 900))
    /// False while `shared` is still being created, when parts of it must not ask for it yet.
    private(set) static var isReady = false

    private let wallpaper = WallpaperView()
    private let iconLayer = UIView()
    /// Lets clicks through between the windows, or the icons behind it would never get any.
    private let windowLayer = PassthroughView()
    private let snapPreview = UIView()
    private(set) lazy var taskbar = Taskbar()
    private let overlay = PassthroughView()
    private let cursorView = CursorView()

    /// Back to front.
    private(set) var windows: [WindowView] = []
    private(set) weak var active: WindowView?
    private(set) var pointerLocation = CGPoint(x: 800, y: 420)
    private var hovered: PointerTarget?
    private var captured: PointerTarget?
    private var pressedButton: PointerButton?
    private var recheckQueued = false
    private var lastDown: (time: TimeInterval, at: CGPoint, button: PointerButton, count: Int) = (0, .zero, .left, 0)
    private weak var keyTarget: KeyTarget?
    private(set) var startMenu: StartMenu?
    /// Kept for the next time, because making it takes a while.
    private var readyMenu: StartMenu?
    private let dim = UIView()
    private var overview: OverviewView?
    private var restored = false
    private var saveTimer: Timer?

    /// Called when the desktop wants the phone's keyboard shown or hidden.
    var onKeyboardWanted: ((Bool) -> Void)?
    /// Called after every key.
    var onKey: (() -> Void)?
    /// Called by the taskbar's keyboard button.
    var onKeyboardToggle: () -> Void = {}
    /// True while fingers are used straight on the desktop. They need no pointer, but more room at the edges of windows.
    var byTouch = false { didSet { if byTouch != oldValue { cursorView.isHidden = byTouch } } }

    private override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        backgroundColor = .black
        for v in [wallpaper, iconLayer, dim, windowLayer, snapPreview, taskbar, overlay, cursorView] as [UIView] { addSubview(v) }
        dim.backgroundColor = .black
        dim.alpha = 0
        dim.isUserInteractionEnabled = false
        snapPreview.isUserInteractionEnabled = false
        snapPreview.isHidden = true
        snapPreview.layer.cornerRadius = 10
        snapPreview.layer.borderWidth = 1.5
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(prefsChanged(_:)), name: .prefsChanged, object: nil)
        nc.addObserver(self, selector: #selector(appsChanged), name: .appsChanged, object: nil)
        restyle()
        placeCursor()
        DesktopView.isReady = true
    }
    required init?(coder: NSCoder) { fatalError() }

    // MARK: Layout

    var workArea: CGRect { CGRect(x: 0, y: 0, width: bounds.width, height: bounds.height - taskbar.barHeight) }

    /// Fits the desktop to a screen. Windows keep their relative place, so nothing is left off-screen.
    func resize(to size: CGSize, autoScale: CGFloat) {
        guard size.width > 100, size.height > 100 else { return }
        let old = bounds.size
        let scaleChanged = Theme.autoScale != autoScale
        guard old != size || scaleChanged else { return }
        Theme.autoScale = autoScale
        bounds = CGRect(origin: .zero, size: size)
        for w in windows { w.desktopResized(from: old, to: size) }
        pointerLocation = CGPoint(x: pointerLocation.x * size.width / max(old.width, 1), y: pointerLocation.y * size.height / max(old.height, 1))
        closeTransient()
        if scaleChanged { restyle() }
        setNeedsLayout()
        layoutIfNeeded()
        placeCursor()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        wallpaper.frame = bounds
        windowLayer.frame = bounds
        dim.frame = bounds
        overlay.frame = bounds
        taskbar.frame = CGRect(x: 0, y: bounds.height - taskbar.barHeight, width: bounds.width, height: taskbar.barHeight)
        iconLayer.frame = workArea
        // Only when there is more or less room. This also runs whenever a menu appears, and would stop windows in mid-movement.
        guard laidOut != [bounds.size, workArea.size] else { return }
        laidOut = [bounds.size, workArea.size]
        for w in windows { w.applyState() }
        buildIcons()
    }
    private var laidOut: [CGSize] = []

    @objc private func prefsChanged(_ n: Notification) {
        guard Thread.isMainThread else { return }
        switch n.object as? String {
        case "uiScale", "dark", "accent", "wallpaper", "clock24", "pinned": restyle()
        default: break
        }
    }

    @objc private func appsChanged() {
        taskbar.rebuild(fresh: true)
        readyMenu = nil
        buildIcons()
        for w in windows { w.refreshIcon() }
    }

    private func restyle() {
        overrideUserInterfaceStyle = Theme.dark ? .dark : .light
        wallpaper.reload()
        snapPreview.backgroundColor = Theme.accent.withAlphaComponent(0.22)
        snapPreview.layer.borderColor = Theme.accent.cgColor
        cursorView.rebuild()
        readyMenu = nil
        taskbar.rebuild(fresh: true)
        for w in windows { w.restyle() }
        setNeedsLayout()
        layoutIfNeeded()
        buildIcons()
        placeCursor()
    }

    private func buildIcons() {
        iconLayer.subviews.forEach { $0.removeFromSuperview() }
        let ids = ["files", "photos", "browser", "contacts", "calendar", "notes"] + AppCatalog.shared.custom.map(\.id)
        let w = px(96), h = px(98), m = px(14)
        let perColumn = max(1, Int((bounds.height - taskbar.barHeight - m * 2) / h))
        for (i, app) in ids.compactMap({ AppCatalog.shared.app($0) }).enumerated() {
            let v = DesktopIcon(app: app)
            v.frame = CGRect(x: m + CGFloat(i / perColumn) * w, y: m + CGFloat(i % perColumn) * h, width: w, height: h)
            iconLayer.addSubview(v)
        }
    }

    fileprivate func select(_ icon: DesktopIcon?) {
        for case let v as DesktopIcon in iconLayer.subviews { v.selected = v === icon }
    }

    // MARK: Pointer

    private func placeCursor() {
        pointerLocation.x = min(max(pointerLocation.x, 0), bounds.width - 1)
        pointerLocation.y = min(max(pointerLocation.y, 0), bounds.height - 1)
        cursorView.place(at: pointerLocation)
    }

    private func target(at p: CGPoint) -> PointerTarget? {
        var v = hitTest(p, with: nil)
        while let x = v {
            if let t = x as? PointerTarget { return t }
            v = x.superview
        }
        return nil
    }

    func movePointer(by d: CGVector, mods: KeyMods = []) {
        movePointer(to: CGPoint(x: pointerLocation.x + d.dx, y: pointerLocation.y + d.dy), mods: mods)
    }

    func movePointer(to p: CGPoint, mods: KeyMods = []) {
        pointerLocation = p
        placeCursor()
        var e = PointerEvent(phase: .move, location: pointerLocation, mods: mods)
        if let captured {
            e.pressed = true
            e.button = pressedButton ?? .left
            captured.pointer(e)
            return
        }
        let t = target(at: pointerLocation)
        if t !== hovered {
            hovered?.pointer(PointerEvent(phase: .exit, location: pointerLocation))
            hovered = t
        }
        t?.pointer(e)
        if let t { cursorView.kind = t.cursor(at: e.local(in: t)) } else { cursorView.kind = .arrow }
    }

    func setCursor(_ kind: CursorKind, from t: PointerTarget) { if hovered === t { cursorView.kind = kind } }

    /// What lies under the pointer can change while it rests, for example when a window closes.
    private func recheckPointer() {
        // A finger that has gone points at nothing.
        guard !recheckQueued, !byTouch else { return }
        recheckQueued = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.recheckQueued = false
            if self.captured == nil { self.movePointer(to: self.pointerLocation) }
        }
    }

    func button(_ b: PointerButton, down: Bool, mods: KeyMods = []) {
        if down {
            guard pressedButton == nil else { return }
            let now = CACurrentMediaTime()
            let near = hypot(lastDown.at.x - pointerLocation.x, lastDown.at.y - pointerLocation.y) < 8
            let count = now - lastDown.time < 0.45 && near && lastDown.button == b ? lastDown.count + 1 : 1
            lastDown = (now, pointerLocation, b, count)
            pressedButton = b
            let t = target(at: pointerLocation)
            activateWindow(under: t)
            if !(t is Taskbar), !(t is StartMenu), !isInside(t, startMenu), !isInside(t, taskbar) { closeStart() }
            if t == nil { select(nil); if overlay.subviews.isEmpty { setKeyTarget(nil) } }
            captured = t
            t?.pointer(PointerEvent(phase: .down, location: pointerLocation, button: b, clicks: count, mods: mods, pressed: true))
        } else {
            guard pressedButton == b else { return }
            pressedButton = nil
            let t = captured
            captured = nil
            t?.pointer(PointerEvent(phase: .up, location: pointerLocation, button: b, clicks: lastDown.count, mods: mods))
            if t == nil, b == .right { desktopMenu() }
            movePointer(to: pointerLocation, mods: mods)
        }
    }

    func click(_ b: PointerButton = .left, mods: KeyMods = []) {
        button(b, down: true, mods: mods)
        button(b, down: false, mods: mods)
    }

    /// After a touch, nothing on the desktop itself should stay lit. Pages keep it, as they may have a menu open there.
    func endTouch() {
        guard byTouch, captured == nil, let h = hovered, !(h is WebPane) else { return }
        hovered = nil
        h.pointer(PointerEvent(phase: .exit, location: pointerLocation))
    }

    /// Whether a finger sliding from here takes hold of a window, by its title bar or an edge.
    func grabs(at p: CGPoint) -> Bool {
        guard let w = target(at: p) as? WindowView else { return false }
        return w.grabs(at: w.convert(p, from: self))
    }

    /// Three fingers.
    func swiped(_ d: TrackpadGesture.Direction) {
        switch d {
        case .up: toggleOverview()
        case .down: if let a = active, a.isFullscreen, !a.isMinimized { a.content.leaveFullscreen() } else { showDesktop() }
        case .left: cycleWindows(back: false)
        case .right: cycleWindows(back: true)
        }
    }

    func scroll(_ d: CGVector, mods: KeyMods = []) {
        target(at: pointerLocation)?.pointer(PointerEvent(phase: .scroll, location: pointerLocation, delta: d, mods: mods))
    }

    private func isInside(_ t: PointerTarget?, _ parent: UIView?) -> Bool {
        guard let t, let parent else { return false }
        return t.isDescendant(of: parent)
    }

    private func activateWindow(under t: PointerTarget?) {
        var v: UIView? = t
        while let x = v {
            if let w = x as? WindowView { if w !== active { activate(w) }; return }
            v = x.superview
        }
    }

    // MARK: Keys

    func setKeyTarget(_ t: KeyTarget?) {
        if keyTarget !== t {
            keyTarget?.focusChanged(false)
            keyTarget = t
            t?.focusChanged(true)
        }
        refreshKeyboard()
    }

    func isKeyTarget(_ t: KeyTarget) -> Bool { keyTarget === t }
    /// Finds the text cursor, if there is one.
    func findCaret(_ found: @escaping (CGRect?) -> Void) { if let keyTarget { keyTarget.findCaret(found) } else { found(nil) } }
    func refreshKeyboard() { onKeyboardWanted?(keyTarget?.wantsKeyboard ?? false) }

    func key(_ k: KeyStroke) {
        defer { onKey?() }
        if let menu = overlay.subviews.last as? DeskMenu { _ = menu.handleKey(k); return }
        if let dialog = overlay.subviews.last as? DeskDialog {
            if let f = dialog.field, keyTarget === f, f.handleKey(k) { return }
            _ = dialog.handleKey(k)
            return
        }
        if shortcut(k) { return }
        if overview != nil { if k.key == "Escape" { toggleOverview() }; return }
        if let startMenu, startMenu.handleKey(k) { return }
        if let keyTarget, keyTarget.handleKey(k) { return }
        if let active {
            if active.isFullscreen, k.key == "Escape" { active.content.leaveFullscreen(); return }
            _ = active.content.handleKey(k)
        }
    }

    private func shortcut(_ k: KeyStroke) -> Bool {
        let alt = k.mods.contains(.alt)
        switch k.key {
        case "Tab" where alt: cycleWindows(back: k.mods.contains(.shift)); return true
        case "F4" where alt: active?.requestClose(); return true
        case "Escape" where k.mods.command: toggleStart(); return true
        case "ArrowLeft" where alt && k.mods.command: active?.snap(.left); return true
        case "ArrowRight" where alt && k.mods.command: active?.snap(.right); return true
        case "ArrowUp" where alt && k.mods.command: active?.snap(.max); return true
        case "ArrowDown" where alt && k.mods.command:
            if let a = active { if a.state == .normal { minimize(a) } else { a.snap(.normal) } }
            return true
        case "d" where alt && k.mods.command, "D" where alt && k.mods.command: showDesktop(); return true
        default: return false
        }
    }

    // MARK: Windows

    /// Focuses the app if it is already open, else opens it.
    @discardableResult
    func open(_ app: DeskApp) -> WindowView? {
        closeStart()
        if app.kind == .phone { PhoneApps.launch(app); return nil }
        if let w = windows.last(where: { $0.app.id == app.id }) {
            activate(w)
            return w
        }
        return openNew(app)
    }

    @discardableResult
    func open(id: String) -> WindowView? { AppCatalog.shared.app(id).flatMap { open($0) } }

    @discardableResult
    func openNew(_ app: DeskApp, urls: [URL] = []) -> WindowView {
        let content: WindowContent
        switch app.kind {
        case .browser: content = BrowserContent(urls: urls)
        case .builtin: content = BuiltinContent(app: app)
        case .web: content = WebAppContent(app: app, url: urls.first ?? app.url.flatMap { URL(string: $0) })
        case .viewer, .phone: content = WebAppContent(app: app, url: urls.first)
        }
        return openWindow(app, content, size: app.preferredSize)
    }

    @discardableResult
    func openWindow(_ app: DeskApp, _ content: WindowContent, size want: CGSize) -> WindowView {
        let w = WindowView(app: app, content: content)
        let area = workArea
        let size = CGSize(width: min(px(want.width), area.width * 0.94), height: min(px(want.height), area.height * 0.94))
        let step = CGFloat(windows.count % 7) * px(26)
        let origin = CGPoint(x: min((area.width - size.width) / 2 + step, area.width - size.width),
                             y: min((area.height - size.height) * 0.35 + step, area.height - size.height))
        w.normalFrame = CGRect(origin: CGPoint(x: max(0, origin.x), y: max(0, origin.y)), size: size)
        windows.append(w)
        windowLayer.addSubview(w)
        w.applyState()
        w.layoutIfNeeded()
        w.popIn()
        activate(w)
        return w
    }

    private func iconPlace(_ w: WindowView) -> CGRect? { taskbar.iconFrame(w.app.id).map { taskbar.convert($0, to: windowLayer) } }

    func openInBrowser(_ url: URL) {
        if let w = windows.last(where: { $0.app.kind == .browser }), let b = w.content as? BrowserContent {
            b.addTab(url)
            activate(w)
        } else if let app = AppCatalog.shared.app("browser") {
            openNew(app, urls: [url])
        }
    }

    func openFile(_ url: URL) {
        let kind = FileStore.kind(url)
        if kind != "text", FileStore.shared.isLinked(url) {
            // From a folder elsewhere on the phone, perhaps still in iCloud. A copy is shown, once it has arrived.
            FileStore.shared.fetch(url) { [weak self] copy in
                if let copy { self?.openFile(copy) } else { self?.toast("That file could not be opened") }
            }
            return
        }
        if kind == "text", let w = open(id: "editor"), let c = w.content as? BuiltinContent {
            c.send("open", ["path": FileStore.shared.relative(url)])
            return
        }
        let symbol = ["image": "photo.fill", "video": "film.fill", "audio": "music.note", "pdf": "doc.richtext.fill"][kind] ?? "doc.fill"
        openNew(DeskApp(id: "viewer", name: url.lastPathComponent, kind: .viewer, url: nil, symbol: symbol, color: "#64748B"), urls: [url])
    }

    func activate(_ w: WindowView) {
        guard windows.contains(where: { $0 === w }) else { return }
        if w.isMinimized { w.isMinimized = false; w.applyState(); w.popIn(from: iconPlace(w)) }
        if active !== w {
            active?.isActive = false
            active = w
            w.isActive = true
        }
        windows.removeAll { $0 === w }
        windows.append(w)
        windowLayer.bringSubviewToFront(w)
        w.content.takeFocus()
        stateChanged()
    }

    func minimize(_ w: WindowView) {
        sink(w)
        focusTop()
    }

    /// Puts a window away. It shrinks into the taskbar, but clicks go past it at once.
    private func sink(_ w: WindowView) {
        guard !w.isMinimized else { return }
        w.isMinimized = true
        guard !Motion.reduced, let place = iconPlace(w) else { w.applyState(); return }
        w.isUserInteractionEnabled = false
        Motion.ease(0.26, { w.transform = Motion.cover(w.frame, place); w.alpha = 0 }, done: {
            // It may be back already.
            if w.isMinimized { w.applyState(); w.alpha = 1 }
        })
    }

    func close(_ w: WindowView) {
        w.content.willClose()
        windows.removeAll { $0 === w }
        if hovered?.isDescendant(of: w) == true { hovered = nil }
        if captured?.isDescendant(of: w) == true { captured = nil }
        w.isUserInteractionEnabled = false
        Motion.ease(0.16, {
            w.alpha = 0
            if !Motion.reduced { w.transform = CGAffineTransform(scaleX: 0.94, y: 0.94) }
        }, done: { w.removeFromSuperview() })
        if active === w { active = nil }
        focusTop()
    }

    private func focusTop() {
        if let top = windows.last(where: { !$0.isMinimized }) { activate(top) } else {
            active?.isActive = false
            active = nil
            setKeyTarget(nil)
            stateChanged()
        }
    }

    func showDesktop() {
        let visible = windows.filter { !$0.isMinimized }
        if visible.isEmpty {
            for w in windows { w.isMinimized = false; w.applyState(); w.popIn(from: iconPlace(w)) }
        } else { visible.forEach(sink) }
        focusTop()
    }

    func cycleWindows(back: Bool) {
        guard windows.count > 1 else { windows.first.map(activate); return }
        if back { activate(windows[0]) } else {
            // Send the front window to the back so repeated presses walk through all of them.
            let front = windows.removeLast()
            windows.insert(front, at: 0)
            windowLayer.sendSubviewToBack(front)
            windows.last.map(activate)
        }
    }

    /// Taskbar click: opens, focuses, or minimises when it is already in front.
    func taskbarTapped(_ app: DeskApp) {
        let mine = windows.filter { $0.app.id == app.id }
        if mine.isEmpty { open(app) } else if let a = active, mine.contains(where: { $0 === a }), !a.isMinimized {
            if mine.count > 1 { mine.first.map(activate) } else { minimize(a) }
        } else { mine.last.map(activate) }
    }

    func stateChanged() {
        taskbar.isHidden = active?.isFullscreen == true && active?.isMinimized == false
        taskbar.rebuild()
        recheckPointer()
        saveTimer?.invalidate()
        saveTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.saveSession() }
        }
    }

    func showSnapPreview(_ frame: CGRect?) {
        if let frame {
            if snapPreview.isHidden { snapPreview.frame = frame.insetBy(dx: 40, dy: 40); snapPreview.isHidden = false }
            Motion.spring(0.28) { self.snapPreview.frame = frame.insetBy(dx: px(5), dy: px(5)) }
        } else { snapPreview.isHidden = true }
    }

    // MARK: Start menu, overview, menus

    func toggleStart() {
        if startMenu != nil { closeStart(); return }
        if overview != nil { toggleOverview() }
        let m = readyMenu ?? StartMenu()
        readyMenu = m
        m.prepare()
        m.isUserInteractionEnabled = true
        m.transform = .identity
        let size = CGSize(width: min(px(640), bounds.width - px(20)), height: min(px(620), workArea.height - px(20)))
        m.frame = CGRect(x: (bounds.width - size.width) / 2, y: workArea.maxY - size.height - px(10), width: size.width, height: size.height)
        insertSubview(m, belowSubview: overlay)
        startMenu = m
        m.alpha = 0
        if !Motion.reduced { m.transform = CGAffineTransform(translationX: 0, y: px(28)).scaledBy(x: 0.97, y: 0.97) }
        Motion.ease(0.12) { m.alpha = 1 }
        Motion.spring(0.3) { m.transform = .identity }
        m.search.focus()
        taskbar.rebuild()
        recheckPointer()
    }

    func closeStart() {
        guard let m = startMenu else { return }
        startMenu = nil
        if let h = hovered, h.isDescendant(of: m) { h.pointer(PointerEvent(phase: .exit, location: pointerLocation)); hovered = nil }
        m.isUserInteractionEnabled = false
        Motion.ease(0.13, { m.alpha = 0; if !Motion.reduced { m.transform = CGAffineTransform(translationX: 0, y: px(14)) } }, done: { if self.startMenu !== m { m.removeFromSuperview() } })
        active?.content.takeFocus()
        if active == nil { setKeyTarget(nil) }
        taskbar.rebuild()
        recheckPointer()
    }

    func toggleOverview() {
        if let o = overview {
            overview = nil
            hovered = nil
            o.isUserInteractionEnabled = false
            Motion.ease(0.3) { self.dim.alpha = 0 }
            o.leave()
            recheckPointer()
            return
        }
        closeStart()
        let o = OverviewView(frame: bounds, windows: windows.reversed())
        insertSubview(o, belowSubview: overlay)
        overview = o
        Motion.ease(0.3) { self.dim.alpha = 0.6 }
        o.arrive()
        recheckPointer()
    }

    func showMenu(_ items: [DeskMenuItem], at p: CGPoint, minWidth: CGFloat = 0) {
        overlay.subviews.compactMap { $0 as? DeskMenu }.forEach { $0.close() }
        guard !items.isEmpty else { return }
        let m = DeskMenu(items: items, at: p, minWidth: minWidth, in: bounds)
        overlay.addSubview(m)
        m.arrive()
    }

    private weak var keyBeforeDialog: AnyObject?

    func dialog(_ title: String, _ message: String = "", buttons: [String] = ["OK"], input: String? = nil,
                placeholder: String = "", secure: Bool = false, done: @escaping (Int, String) -> Void = { _, _ in }) {
        closeStart()
        if keyBeforeDialog == nil { keyBeforeDialog = keyTarget }
        let d = DeskDialog(title: title, message: message, buttons: buttons, input: input, placeholder: placeholder,
                           secure: secure, in: bounds, onDone: done)
        overlay.addSubview(d)
        d.alpha = 0
        Motion.ease(0.14) { d.alpha = 1 }
        setKeyTarget(d.field ?? d)
        d.field?.selectAll()
    }

    var isAsking: Bool { overlay.subviews.contains { $0 is DeskDialog } }

    func dialogClosed() {
        if let next = overlay.subviews.last(where: { $0 is DeskDialog }) as? DeskDialog {
            setKeyTarget(next.field ?? next)
            return
        }
        setKeyTarget(keyBeforeDialog as? KeyTarget)
        keyBeforeDialog = nil
    }

    /// Menus only. A dialog has a caller waiting for its answer, so it is answered with its cancel button.
    private func closeTransient() {
        closeStart()
        if overview != nil { toggleOverview() }
        for v in overlay.subviews {
            (v as? DeskMenu)?.close()
            (v as? DeskDialog)?.finish(0)
        }
    }

    func toast(_ text: String) {
        let l = PaddedLabel()
        l.text = text
        l.font = Theme.font(13.5, .medium)
        l.textColor = Theme.text
        l.backgroundColor = Theme.panel
        l.layer.cornerRadius = px(9)
        l.layer.borderWidth = 1
        l.layer.borderColor = Theme.line.cgColor
        l.clipsToBounds = true
        l.isUserInteractionEnabled = false
        let s = l.sizeThatFits(CGSize(width: px(420), height: 100))
        l.frame = CGRect(x: bounds.width - s.width - px(16), y: workArea.maxY - s.height - px(16), width: s.width, height: s.height)
        insertSubview(l, belowSubview: cursorView)
        if !Motion.reduced { l.transform = CGAffineTransform(translationX: 0, y: px(20)) }
        Motion.spring { l.transform = .identity }
        UIView.animate(withDuration: 0.3, delay: 3.2, options: [], animations: { l.alpha = 0 }, completion: { _ in l.removeFromSuperview() })
    }

    private func desktopMenu() {
        showMenu([
            DeskMenuItem("Next wallpaper", "photo") {
                Prefs.shared.wallpaper = (Prefs.shared.wallpaper + 1) % Theme.wallpapers.count
            },
            DeskMenuItem(Theme.dark ? "Light theme" : "Dark theme", Theme.dark ? "sun.max" : "moon") { Prefs.shared.dark.toggle() },
            .separator,
            DeskMenuItem("Add a web app…", "plus.app") { DesktopView.shared.addWebApp() },
            DeskMenuItem("Settings", "gearshape") { DesktopView.shared.open(id: "settings") },
        ], at: pointerLocation)
    }

    func addWebApp(url: String = "", name: String = "") {
        dialog("Add a web app", "Type the website's address. It opens in its own window and gets an icon.",
               buttons: ["Cancel", "Add"], input: url, placeholder: "example.com") { [weak self] i, text in
            guard i == 1 else { return }
            if let app = AppCatalog.shared.add(name: name, url: text) { self?.toast("\(app.name) added") }
            else { self?.toast("That doesn't look like a web address") }
        }
    }

    // MARK: Session

    private struct Saved: Codable {
        var app: String, urls: [String], frame: [Double], state: String, minimized: Bool
    }

    func saveSession() {
        guard restored else { return }
        let b = bounds.size
        let list = windows.filter { $0.app.kind != .viewer }.map { w in
            Saved(app: w.app.id, urls: w.content.sessionURLs,
                  frame: [w.normalFrame.minX / b.width, w.normalFrame.minY / b.height, w.normalFrame.width / b.width, w.normalFrame.height / b.height].map(Double.init),
                  state: w.state.rawValue, minimized: w.isMinimized)
        }
        UserDefaults.standard.set(try? JSONEncoder().encode(list), forKey: "session")
    }

    func restoreSession() {
        guard !restored else { return }
        restored = true
        guard Prefs.shared.restoreSession, let data = UserDefaults.standard.data(forKey: "session"),
              let list = try? JSONDecoder().decode([Saved].self, from: data) else { return }
        for s in list.suffix(8) {
            guard let app = AppCatalog.shared.app(s.app), s.frame.count == 4 else { continue }
            let urls = s.urls.compactMap { URL(string: $0) }.filter { ["http", "https"].contains($0.scheme ?? "") }
            let w = openNew(app, urls: urls)
            w.normalFrame = CGRect(x: s.frame[0] * bounds.width, y: s.frame[1] * bounds.height,
                                   width: s.frame[2] * bounds.width, height: s.frame[3] * bounds.height)
            w.state = WindowView.State(rawValue: s.state) ?? .normal
            w.isMinimized = s.minimized
            w.applyState()
        }
        focusTop()
    }

    /// For tests: closes everything without animation.
    func reset() {
        closeTransient()
        for w in windows { w.content.willClose(); w.removeFromSuperview() }
        windows = []
        active = nil
        hovered = nil
        captured = nil
        pressedButton = nil
        lastDown.time = 0
        setKeyTarget(nil)
        stateChanged()
    }
}

/// Lets clicks through wherever it has no content.
final class PassthroughView: UIView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let v = super.hitTest(point, with: event)
        return v === self ? nil : v
    }
}

final class PaddedLabel: UILabel {
    override func drawText(in rect: CGRect) { super.drawText(in: rect.insetBy(dx: px(14), dy: px(10))) }
    override func sizeThatFits(_ size: CGSize) -> CGSize {
        let s = super.sizeThatFits(CGSize(width: size.width - px(28), height: size.height))
        return CGSize(width: ceil(s.width) + px(28), height: ceil(s.height) + px(20))
    }
}

final class DesktopIcon: UIView, PointerTarget {
    let app: DeskApp
    private let image = UIImageView()
    private let label = UILabel()
    var selected = false { didSet { paint() } }
    private var hovering = false { didSet { paint() } }

    init(app: DeskApp) {
        self.app = app
        super.init(frame: .zero)
        layer.cornerRadius = px(8)
        image.image = IconStore.shared.icon(for: app, size: px(46))
        label.text = app.name
        label.font = Theme.font(12, .medium)
        label.textColor = .white
        label.textAlignment = .center
        label.layer.shadowOpacity = 0.7
        label.layer.shadowRadius = 2
        label.layer.shadowOffset = CGSize(width: 0, height: 1)
        addSubview(image)
        addSubview(label)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let s = px(46)
        image.frame = CGRect(x: (bounds.width - s) / 2, y: px(12), width: s, height: s)
        label.frame = CGRect(x: px(4), y: px(64), width: bounds.width - px(8), height: px(20))
    }

    private func paint() { backgroundColor = UIColor(white: 1, alpha: selected ? 0.24 : hovering ? 0.12 : 0) }

    func pointer(_ e: PointerEvent) {
        switch e.phase {
        case .move: hovering = true
        case .exit: hovering = false
        case .down: DesktopView.shared.select(self)
        case .up:
            // Phones open an app with a single tap.
            if e.button == .left, e.clicks == 2 || (DesktopView.shared.byTouch && e.clicks == 1) { DesktopView.shared.open(app) }
            if e.button == .right { DesktopView.shared.showMenu(appMenu(app), at: e.location) }
        case .scroll: break
        }
    }
}

/// The right-click menu for an app, wherever its icon appears.
@MainActor func appMenu(_ app: DeskApp) -> [DeskMenuItem] {
    let desk = DesktopView.shared
    let pinned = Prefs.shared.pinned.contains(app.id)
    var items = [DeskMenuItem("Open", "arrow.up.forward.app") { desk.open(app) }]
    if app.kind != .builtin, app.kind != .phone { items.append(DeskMenuItem("New window", "macwindow.badge.plus") { desk.closeStart(); desk.openNew(app) }) }
    items.append(DeskMenuItem(pinned ? "Unpin from taskbar" : "Pin to taskbar", pinned ? "pin.slash" : "pin") {
        if pinned { Prefs.shared.pinned.removeAll { $0 == app.id } } else { Prefs.shared.pinned.append(app.id) }
    })
    if app.custom {
        items.append(DeskMenuItem("Remove app", "trash") {
            desk.dialog("Remove \(app.name)?", "Its icon goes away. The website itself isn't affected.", buttons: ["Cancel", "Remove"]) { i, _ in
                if i == 1 { AppCatalog.shared.remove(app.id) }
            }
        })
    }
    let open = desk.windows.filter { $0.app.id == app.id }
    if !open.isEmpty {
        items.append(.separator)
        items.append(DeskMenuItem(open.count > 1 ? "Close all windows" : "Close window", "xmark") { open.forEach { $0.requestClose() } })
    }
    return items
}
