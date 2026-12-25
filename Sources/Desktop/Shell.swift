import UIKit
import Network

/// Bottom bar: Start, pinned and running apps, network, battery and clock.
final class Taskbar: UIView, PointerTarget {
    private let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemThinMaterial))
    private let tint = UIView()
    private let start = DeskButton()
    private var apps: [TaskButton] = []
    private let clock = UILabel()
    private let date = UILabel()
    private let status = UILabel()
    private let battery = UIImageView()
    private let network = UIImageView()
    private var overview: DeskButton?
    private(set) var keyboard: DeskButton?
    /// With a monitor the phone shows nothing but the trackpad, so its keyboard is called from here.
    var hasKeyboardButton = false { didSet { keyboard?.isHidden = !hasKeyboardButton; setNeedsLayout() } }
    private var timer: Timer?
    private let monitor = NWPathMonitor()
    private var path: NWPath?
    var barHeight: CGFloat { px(52) }

    init() {
        super.init(frame: .zero)
        blur.isUserInteractionEnabled = false
        tint.isUserInteractionEnabled = false
        for v in [blur, tint, clock, date, status, battery, network] as [UIView] { addSubview(v) }
        UIDevice.current.isBatteryMonitoringEnabled = true
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        monitor.pathUpdateHandler = { [weak self] p in
            DispatchQueue.main.async { self?.path = p; self?.tick() }
        }
        monitor.start(queue: .global(qos: .utility))
    }
    required init?(coder: NSCoder) { fatalError() }

    func pointer(_ e: PointerEvent) {
        if e.phase == .up, e.button == .right {
            DesktopView.shared.showMenu([
                DeskMenuItem("Show desktop", "menubar.dock.rectangle") { DesktopView.shared.showDesktop() },
                DeskMenuItem("All windows", "rectangle.3.group") { DesktopView.shared.toggleOverview() },
                DeskMenuItem("Settings", "gearshape") { DesktopView.shared.open(id: "settings") },
            ], at: e.location)
        }
    }

    /// What the current buttons were made for. While that stays the same they are only updated, which is far less work.
    private var made: [String] = []

    func iconFrame(_ id: String) -> CGRect? { apps.first { $0.id == id }.map { $0.frame.insetBy(dx: px(7), dy: px(7)) } }

    func rebuild(fresh: Bool = false) {
        let windows = DesktopView.isReady ? DesktopView.shared.windows : []
        var ids = Prefs.shared.pinned.filter { AppCatalog.shared.app($0) != nil }
        let pins = ids.count
        var extra: [String: DeskApp] = [:]
        for w in windows where !ids.contains(w.app.id) {
            ids.append(w.app.id)
            extra[w.app.id] = w.app
        }
        ids = Array(ids.prefix(pins)) + ids.dropFirst(pins).sorted()
        let front = DesktopView.isReady ? DesktopView.shared.active.flatMap { $0.isMinimized ? nil : $0.app.id } : nil
        let count = { (id: String) in windows.filter { $0.app.id == id }.count }
        start.isOn = DesktopView.isReady && DesktopView.shared.startMenu != nil
        if !fresh, ids == made {
            for b in apps { b.show(running: count(b.id), front: b.id == front) }
            start.icon.tintColor = Theme.accent
            return
        }
        made = ids
        tint.backgroundColor = Theme.bar
        start.removeFromSuperview()
        start.setSymbol("square.grid.2x2.fill", 19)
        start.icon.tintColor = Theme.accent
        start.onClick = { DesktopView.shared.toggleStart() }
        addSubview(start)
        overview?.removeFromSuperview()
        let o = DeskButton(symbol: "rectangle.3.group", size: 16) { DesktopView.shared.toggleOverview() }
        addSubview(o)
        overview = o
        keyboard?.removeFromSuperview()
        let k = DeskButton(symbol: "keyboard", size: 14) { DesktopView.shared.onKeyboardToggle() }
        k.isHidden = !hasKeyboardButton
        addSubview(k)
        keyboard = k

        apps.forEach { $0.removeFromSuperview() }
        apps = []
        for id in ids {
            guard let app = AppCatalog.shared.app(id) ?? extra[id] else { continue }
            let b = TaskButton(app: app, running: count(id), front: id == front)
            addSubview(b)
            apps.append(b)
        }
        for l in [clock, date, status] { l.textColor = Theme.text; l.textAlignment = .right }
        clock.font = .monospacedDigitSystemFont(ofSize: px(13), weight: .medium)
        date.font = Theme.font(11.5)
        date.textColor = Theme.subtext
        status.font = Theme.font(12)
        battery.tintColor = Theme.text
        network.tintColor = Theme.text
        battery.contentMode = .center
        network.contentMode = .center
        tick()
        setNeedsLayout()
    }

    func titlesChanged() {}
    private static let format = DateFormatter()

    private func tick() {
        let now = Date()
        let f = Taskbar.format
        f.dateFormat = Prefs.shared.clock24 ? "HH:mm" : "h:mm a"
        clock.text = f.string(from: now)
        f.dateFormat = "EEE d MMM"
        date.text = f.string(from: now)
        let level = UIDevice.current.batteryLevel
        let charging = [.charging, .full].contains(UIDevice.current.batteryState)
        status.text = level < 0 ? "" : "\(Int((level * 100).rounded()))%"
        let conf = UIImage.SymbolConfiguration(pointSize: px(14), weight: .regular)
        let sym = level < 0 ? nil : charging ? "battery.100.bolt" : level > 0.8 ? "battery.100" : level > 0.55 ? "battery.75" : level > 0.3 ? "battery.50" : level > 0.1 ? "battery.25" : "battery.0"
        battery.image = sym.flatMap { UIImage(systemName: $0, withConfiguration: conf) }
        let net = path?.status != .satisfied ? "wifi.slash" : path?.usesInterfaceType(.wifi) == true ? "wifi"
            : path?.usesInterfaceType(.cellular) == true ? "antenna.radiowaves.left.and.right" : "network"
        network.image = UIImage(systemName: net, withConfiguration: conf)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        blur.frame = bounds
        tint.frame = bounds
        let s = px(42), y = (bounds.height - s) / 2, gap = px(4)
        let count = CGFloat(apps.count + 2)
        let total = count * s + (count - 1) * gap
        let trayLeft = bounds.width - px(hasKeyboardButton ? 280 : 250)
        var x = max(px(8), min((bounds.width - total) / 2, trayLeft - total))
        for v in [start as UIView, overview].compactMap({ $0 }) + apps {
            v.frame = CGRect(x: x, y: y, width: s, height: s)
            x += s + gap
        }
        let r = bounds.width - px(16)
        clock.frame = CGRect(x: r - px(90), y: px(8), width: px(90), height: px(18))
        date.frame = CGRect(x: r - px(90), y: px(27), width: px(90), height: px(16))
        battery.frame = CGRect(x: r - px(130), y: 0, width: px(30), height: bounds.height)
        status.frame = CGRect(x: r - px(174), y: 0, width: px(40), height: bounds.height)
        network.frame = CGRect(x: r - px(204), y: 0, width: px(26), height: bounds.height)
        keyboard?.frame = CGRect(x: r - px(250), y: y, width: s, height: s)
    }
}

private final class TaskButton: DeskButton {
    private let mark = UIView()
    let id: String
    private var running = 0
    private var front = false

    init(app: DeskApp, running: Int, front: Bool) {
        id = app.id
        super.init()
        icon.image = IconStore.shared.icon(for: app, size: px(28))
        mark.layer.cornerRadius = px(1.5)
        mark.isUserInteractionEnabled = false
        show(running: running, front: front, atOnce: true)
        addSubview(mark)
        onClick = { DesktopView.shared.closeStart(); DesktopView.shared.taskbarTapped(app) }
        onRightClick = { DesktopView.shared.showMenu(appMenu(app), at: $0) }
        onMiddleClick = { if app.kind != .viewer, app.kind != .phone { DesktopView.shared.openNew(app) } }
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(running n: Int, front f: Bool, atOnce: Bool = false) {
        guard atOnce || n != running || f != front else { return }
        running = n
        front = f
        isOn = f
        let change = {
            self.mark.backgroundColor = f ? Theme.accent : Theme.subtext
            self.mark.alpha = n == 0 ? 0 : 1
            self.setNeedsLayout()
            if !atOnce { self.layoutIfNeeded() }
        }
        if atOnce { change() } else { Motion.spring(0.28) { change() } }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = front ? px(16) : running > 1 ? px(10) : px(5)
        mark.frame = CGRect(x: (bounds.width - w) / 2, y: bounds.height - px(3), width: w, height: px(3))
    }
}

/// App grid with search.
final class StartMenu: UIView, PointerTarget {
    let search = DeskTextField()
    private let scroller = UIView()
    private var tiles: [(StartTile, DeskApp)] = []
    private let footer = UIView()
    private var addButton: DeskButton!
    private var settingsButton: DeskButton!
    private let hint = UILabel()
    private var offset: CGFloat = 0
    private var contentHeight: CGFloat = 0
    private var selected = 0
    private var query = ""
    private let phoneTitle = UILabel()
    private var hereCount = 0

    init() {
        super.init(frame: .zero)
        backgroundColor = Theme.panel
        layer.cornerRadius = px(14)
        layer.borderWidth = 1
        layer.borderColor = Theme.line.cgColor
        layer.shadowOpacity = 0.4
        layer.shadowRadius = px(24)
        layer.cornerCurve = .continuous
        search.placeholder = "Search apps or the web"
        search.onChange = { [weak self] in self?.filter($0) }
        search.onSubmit = { [weak self] _ in self?.launch() }
        scroller.clipsToBounds = true
        phoneTitle.text = "On this iPhone: opens on the phone, and the monitor mirrors it"
        phoneTitle.font = Theme.font(12, .medium)
        phoneTitle.textColor = Theme.subtext
        scroller.addSubview(phoneTitle)
        addButton = DeskButton(symbol: "plus.app", title: "Add web app", size: 13) { DesktopView.shared.closeStart(); DesktopView.shared.addWebApp() }
        settingsButton = DeskButton(symbol: "gearshape", title: "Settings", size: 13) { DesktopView.shared.open(id: "settings") }
        hint.font = Theme.font(13)
        hint.textColor = Theme.subtext
        for v in [search, scroller, footer, hint] as [UIView] { addSubview(v) }
        footer.addSubview(addButton)
        footer.addSubview(settingsButton)
        filter("")
    }
    required init?(coder: NSCoder) { fatalError() }

    private func filter(_ q: String) {
        query = q.trimmingCharacters(in: .whitespaces)
        tiles.forEach { $0.0.removeFromSuperview() }
        let fits = { (a: DeskApp) in self.query.isEmpty || a.name.localizedCaseInsensitiveContains(self.query) }
        let here = AppCatalog.shared.all.filter(fits), there = PhoneApps.installed.filter(fits)
        let apps = here + there
        hereCount = here.count
        phoneTitle.isHidden = there.isEmpty
        tiles = apps.map { app in
            let t = StartTile(app: app)
            scroller.addSubview(t)
            return (t, app)
        }
        selected = 0
        offset = 0
        hint.text = apps.isEmpty ? "No app called “\(query)”. Press Enter to search the web." : ""
        mark()
        setNeedsLayout()
    }

    /// Back to how it looks when opened.
    func prepare() {
        if !search.text.isEmpty { search.setText("") }
        if !query.isEmpty { filter("") }
        offset = 0
        scroller.bounds.origin.y = 0
    }

    private func mark() { for (i, t) in tiles.enumerated() { t.0.isOn = !query.isEmpty && i == selected } }

    private func launch() {
        if tiles.indices.contains(selected), !query.isEmpty { DesktopView.shared.open(tiles[selected].1); return }
        guard let url = Prefs.shared.resolve(query) else { return }
        DesktopView.shared.closeStart()
        DesktopView.shared.openInBrowser(url)
    }

    private var columns: Int { max(3, Int(scroller.bounds.width / px(98))) }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: layer.cornerRadius).cgPath
        let p = px(20)
        search.frame = CGRect(x: p, y: p, width: bounds.width - p * 2, height: px(40))
        let fh = px(50)
        footer.frame = CGRect(x: 0, y: bounds.height - fh, width: bounds.width, height: fh)
        let s = settingsButton.sizeThatFits(bounds.size), a = addButton.sizeThatFits(bounds.size)
        settingsButton.frame = CGRect(x: bounds.width - s.width - px(12), y: px(8), width: s.width, height: px(34))
        addButton.frame = CGRect(x: px(12), y: px(8), width: a.width, height: px(34))
        let top = search.frame.maxY + px(14)
        scroller.frame = CGRect(x: p, y: top, width: bounds.width - p * 2, height: footer.frame.minY - top)
        hint.frame = CGRect(x: p, y: top + px(10), width: bounds.width - p * 2, height: px(24))
        let c = columns, w = scroller.bounds.width / CGFloat(c), h = px(100)
        let hereHeight = CGFloat((hereCount + c - 1) / c) * h, title = phoneTitle.isHidden ? 0 : px(34)
        phoneTitle.frame = CGRect(x: px(6), y: hereHeight, width: scroller.bounds.width - px(12), height: title)
        for (i, t) in tiles.enumerated() {
            let n = i < hereCount ? i : i - hereCount, top = i < hereCount ? 0 : hereHeight + title
            t.0.frame = CGRect(x: CGFloat(n % c) * w, y: top + CGFloat(n / c) * h, width: w, height: h).insetBy(dx: px(3), dy: px(3))
        }
        contentHeight = hereHeight + title + CGFloat((tiles.count - hereCount + c - 1) / c) * h
        scroller.bounds.origin.y = offset
    }

    func scroll(_ dy: CGFloat) {
        offset = min(max(0, offset + dy), max(0, contentHeight - scroller.bounds.height))
        scroller.bounds.origin.y = offset
    }

    func pointer(_ e: PointerEvent) { if e.phase == .scroll { scroll(e.delta.dy) } }

    func handleKey(_ k: KeyStroke) -> Bool {
        switch k.key {
        case "Escape": DesktopView.shared.closeStart(); return true
        case "ArrowDown", "ArrowUp", "ArrowLeft" where !query.isEmpty, "ArrowRight" where !query.isEmpty:
            guard !tiles.isEmpty else { return true }
            let d = ["ArrowDown": columns, "ArrowUp": -columns, "ArrowLeft": -1, "ArrowRight": 1][k.key] ?? 0
            selected = min(max(selected + d, 0), tiles.count - 1)
            mark()
            return true
        default: return search.handleKey(k)
        }
    }
}

private final class StartTile: DeskButton {
    init(app: DeskApp) {
        super.init(title: app.name, size: 12)
        icon.image = IconStore.shared.icon(for: app, size: px(46))
        label.textAlignment = .center
        onClick = { DesktopView.shared.open(app) }
        onRightClick = { DesktopView.shared.showMenu(appMenu(app), at: $0) }
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let s = px(46)
        icon.frame = CGRect(x: (bounds.width - s) / 2, y: px(12), width: s, height: s)
        label.frame = CGRect(x: px(4), y: px(64), width: bounds.width - px(8), height: px(18))
    }

    override func pointer(_ e: PointerEvent) {
        if e.phase == .scroll { DesktopView.shared.startMenu?.scroll(e.delta.dy) } else { super.pointer(e) }
    }
}

/// Every open window side by side.
final class OverviewView: UIView, PointerTarget {
    init(frame: CGRect, windows: [WindowView]) {
        super.init(frame: frame)
        if windows.isEmpty {
            let l = UILabel(frame: bounds)
            l.text = "No open windows"
            l.textAlignment = .center
            l.textColor = .white
            l.font = Theme.font(18)
            addSubview(l)
            return
        }
        let cols = Int(ceil(Double(windows.count).squareRoot())), rows = (windows.count + cols - 1) / cols
        let area = bounds.insetBy(dx: px(50), dy: px(40))
        let cell = CGSize(width: area.width / CGFloat(cols), height: area.height / CGFloat(rows))
        for (i, w) in windows.enumerated() {
            let c = CGRect(x: area.minX + CGFloat(i % cols) * cell.width, y: area.minY + CGFloat(i / cols) * cell.height,
                           width: cell.width, height: cell.height).insetBy(dx: px(16), dy: px(16))
            addSubview(OverviewTile(window: w, cell: c))
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    private var tiles: [OverviewTile] { subviews.compactMap { $0 as? OverviewTile } }

    /// The windows themselves shrink into their places, so they stay live. The tiles only lie on top, for the captions and clicks.
    func arrive() {
        tiles.forEach { $0.alpha = 0 }
        Motion.spring(0.42) { self.tiles.forEach { $0.alpha = 1; $0.gather() } }
    }

    func leave() {
        Motion.ease(0.12, { self.alpha = 0 }, done: { self.removeFromSuperview() })
        Motion.spring(0.34, 1) { self.tiles.forEach { $0.release() } }
    }

    func pointer(_ e: PointerEvent) { if e.phase == .up { DesktopView.shared.toggleOverview() } }
}

private final class OverviewTile: UIView, PointerTarget {
    private weak var window_: WindowView?
    private let frameView = UIView()

    init(window: WindowView, cell: CGRect) {
        window_ = window
        super.init(frame: cell)
        let below = px(28), size = window.bounds.size
        let k = min(1, min(cell.width / max(size.width, 1), (cell.height - below) / max(size.height, 1)))
        let w = size.width * k, h = size.height * k
        frameView.frame = CGRect(x: (cell.width - w) / 2, y: (cell.height - below - h) / 2, width: w, height: h)
        frameView.layer.cornerRadius = px(8)
        frameView.clipsToBounds = true
        if window.isMinimized {
            frameView.backgroundColor = Theme.window
            let i = UIImageView(image: IconStore.shared.icon(for: window.app, size: px(72)))
            i.frame = frameView.bounds
            i.contentMode = .center
            frameView.addSubview(i)
        }
        addSubview(frameView)
        let l = UILabel(frame: CGRect(x: 0, y: frameView.frame.maxY + px(4), width: cell.width, height: px(22)))
        l.text = window.content.windowTitle
        l.textColor = .white
        l.textAlignment = .center
        l.font = Theme.font(13, .medium)
        addSubview(l)
    }
    required init?(coder: NSCoder) { fatalError() }

    func gather() {
        guard let w = window_, !w.isMinimized else { return }
        let home = CGRect(x: w.center.x - w.bounds.width / 2, y: w.center.y - w.bounds.height / 2, width: w.bounds.width, height: w.bounds.height)
        w.transform = Motion.cover(home, frameView.frame.offsetBy(dx: frame.minX, dy: frame.minY))
    }

    func release() { if let w = window_, !w.isMinimized { w.transform = .identity } }

    func pointer(_ e: PointerEvent) {
        switch e.phase {
        case .move:
            frameView.layer.borderWidth = px(3)
            frameView.layer.borderColor = Theme.accent.cgColor
        case .exit: frameView.layer.borderWidth = 0
        case .up:
            guard let w = window_ else { return }
            if e.button == .left {
                DesktopView.shared.activate(w)
                DesktopView.shared.toggleOverview()
            } else if e.button == .middle {
                DesktopView.shared.toggleOverview()
                w.requestClose()
            }
        default: break
        }
    }
}

final class CursorView: UIView {
    var kind: CursorKind = .arrow { didSet { if kind != oldValue { show() } } }
    private let shape = CAShapeLayer()
    private var hot = CGPoint.zero
    private var at = CGPoint.zero

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        layer.addSublayer(shape)
        layer.shadowOpacity = 0.4
        layer.shadowRadius = 2
        layer.shadowOffset = CGSize(width: 0, height: 1)
        shape.lineJoin = .round
        show()
    }
    required init?(coder: NSCoder) { fatalError() }

    func rebuild() { show() }

    func place(at p: CGPoint) {
        at = p
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.position = CGPoint(x: p.x - hot.x, y: p.y - hot.y)
        CATransaction.commit()
    }

    private func show() {
        let k = Theme.scale * 1.15
        let path = UIBezierPath()
        hot = .zero
        func poly(_ pts: [(CGFloat, CGFloat)]) {
            path.move(to: CGPoint(x: pts[0].0, y: pts[0].1))
            pts.dropFirst().forEach { path.addLine(to: CGPoint(x: $0.0, y: $0.1)) }
            path.close()
        }
        func doubleArrow(_ angle: CGFloat) {
            poly([(-9, 0), (-4, -5), (-4, -1.6), (4, -1.6), (4, -5), (9, 0), (4, 5), (4, 1.6), (-4, 1.6), (-4, 5)])
            path.apply(CGAffineTransform(rotationAngle: angle))
        }
        switch kind {
        case .arrow: poly([(0, 0), (0, 17), (4, 13.2), (6.8, 19.4), (9.6, 18.2), (6.9, 12.2), (12.2, 12)])
        case .hand:
            poly([(0, 0), (2.4, 0), (2.8, 7), (5, 6.6), (7.2, 7.4), (9.2, 8.2), (10.6, 9.6), (10.4, 14), (8.8, 19), (1.4, 19), (-4.4, 11.8), (-3.2, 10.2), (-0.2, 12)])
            path.apply(CGAffineTransform(translationX: -1, y: 0))
        case .text:
            poly([(-3.4, -9), (3.4, -9), (3.4, -7.6), (0.8, -7.6), (0.8, 7.6), (3.4, 7.6), (3.4, 9), (-3.4, 9), (-3.4, 7.6), (-0.8, 7.6), (-0.8, -7.6), (-3.4, -7.6)])
        case .resizeH: doubleArrow(0)
        case .resizeV: doubleArrow(.pi / 2)
        case .resizeNWSE: doubleArrow(.pi / 4)
        case .resizeNESW: doubleArrow(-.pi / 4)
        case .move: doubleArrow(0); let v = UIBezierPath(cgPath: path.cgPath); v.apply(CGAffineTransform(rotationAngle: .pi / 2)); path.append(v)
        }
        path.apply(CGAffineTransform(scaleX: k, y: k))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shape.path = path.cgPath
        shape.fillColor = UIColor.white.cgColor
        shape.strokeColor = UIColor.black.cgColor
        shape.lineWidth = 1.2 * k
        CATransaction.commit()
        place(at: at)
    }
}
