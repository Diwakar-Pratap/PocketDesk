import UIKit

@MainActor protocol WindowContent: UIView {
    var windowTitle: String { get }
    /// Shown inside the title bar, such as browser tabs.
    var titleAccessory: UIView? { get }
    var sessionURLs: [String] { get }
    var host: WindowView? { get set }
    func takeFocus()
    func handleKey(_ k: KeyStroke) -> Bool
    func leaveFullscreen()
    func restyle()
    /// Calls back with true when it is fine to close.
    func confirmClose(_ done: @escaping (Bool) -> Void)
    func willClose()
}

extension WindowContent {
    var titleAccessory: UIView? { nil }
    var sessionURLs: [String] { [] }
    func leaveFullscreen() { host?.isFullscreen = false }
    func confirmClose(_ done: @escaping (Bool) -> Void) { done(true) }
    func willClose() {}
}

final class WindowView: UIView, PointerTarget {
    enum State: String { case normal, max, left, right, topLeft, topRight, bottomLeft, bottomRight }
    private struct Edge: OptionSet {
        let rawValue: Int
        static let left = Edge(rawValue: 1), right = Edge(rawValue: 2), top = Edge(rawValue: 4), bottom = Edge(rawValue: 8)
    }

    let app: DeskApp
    let content: WindowContent
    var normalFrame: CGRect = .zero
    var state: State = .normal
    var isMinimized = false
    var isFullscreen = false {
        didSet {
            guard isFullscreen != oldValue else { return }
            applyState()
            DesktopView.shared.stateChanged()
            if isFullscreen { DesktopView.shared.toast("To leave full screen, press Escape or swipe down with three fingers") }
        }
    }
    var isActive = false { didSet { paint() } }

    private let body = UIView()
    private let bar = UIView()
    private let icon = UIImageView()
    private let title = UILabel()
    private var minButton: DeskButton!
    private var maxButton: DeskButton!
    private var closeButton: DeskButton!
    private enum Drag { case none, move(offset: CGPoint, start: CGPoint, active: Bool), resize(Edge, start: CGPoint, frame: CGRect) }
    private var drag = Drag.none
    private var snapTarget: State?
    private var margin: CGFloat { px(6) }
    private var barHeight: CGFloat { px(38) }
    private var minSize: CGSize { CGSize(width: px(300), height: px(220)) }

    init(app: DeskApp, content: WindowContent) {
        self.app = app
        self.content = content
        super.init(frame: .zero)
        content.host = self
        body.clipsToBounds = true
        body.layer.cornerCurve = .continuous
        addSubview(body)
        body.addSubview(content)
        body.addSubview(bar)
        bar.addSubview(icon)
        bar.addSubview(title)
        if let a = content.titleAccessory { bar.addSubview(a) }
        layer.shadowColor = UIColor.black.cgColor
        restyle()
    }
    required init?(coder: NSCoder) { fatalError() }

    func restyle() {
        for b in [minButton, maxButton, closeButton] { b?.removeFromSuperview() }
        minButton = DeskButton(symbol: "minus", size: 12) { [weak self] in self.map { DesktopView.shared.minimize($0) } }
        maxButton = DeskButton(symbol: "square", size: 11) { [weak self] in self?.toggleMax() }
        closeButton = DeskButton(symbol: "xmark", size: 12) { [weak self] in self?.requestClose() }
        closeButton.hoverColor = UIColor(hex: "#D93A35")
        for b in [minButton!, maxButton!, closeButton!] { b.layer.cornerRadius = 0; bar.addSubview(b) }
        title.font = Theme.font(13, .medium)
        refreshIcon()
        content.restyle()
        paint()
        setNeedsLayout()
    }

    func refreshIcon() { icon.image = IconStore.shared.icon(for: app, size: px(18)) }

    func titleChanged() {
        title.text = content.windowTitle
        DesktopView.shared.taskbar.titlesChanged()
    }

    private func paint() {
        body.backgroundColor = Theme.window
        bar.backgroundColor = isActive ? Theme.chrome : Theme.chromeIdle
        title.textColor = isActive ? Theme.text : Theme.subtext
        title.text = content.windowTitle
        layer.shadowOpacity = isActive ? 0.42 : 0.22
        layer.shadowRadius = isActive ? px(22) : px(12)
        layer.shadowOffset = CGSize(width: 0, height: isActive ? px(10) : px(4))
        body.layer.borderWidth = isFullscreen ? 0 : 1
        body.layer.borderColor = Theme.line.cgColor
    }

    // MARK: Placement

    static func frame(_ s: State, in a: CGRect) -> CGRect {
        let w = a.width / 2, h = a.height / 2
        switch s {
        case .normal, .max: return a
        case .left: return CGRect(x: a.minX, y: a.minY, width: w, height: a.height)
        case .right: return CGRect(x: a.minX + w, y: a.minY, width: w, height: a.height)
        case .topLeft: return CGRect(x: a.minX, y: a.minY, width: w, height: h)
        case .topRight: return CGRect(x: a.minX + w, y: a.minY, width: w, height: h)
        case .bottomLeft: return CGRect(x: a.minX, y: a.minY + h, width: w, height: h)
        case .bottomRight: return CGRect(x: a.minX + w, y: a.minY + h, width: w, height: h)
        }
    }

    func applyState() {
        let desk = DesktopView.shared
        isHidden = isMinimized
        isUserInteractionEnabled = !isMinimized
        if state == .normal { normalFrame = clamped(normalFrame) }
        let f = isFullscreen ? desk.bounds : state == .normal ? normalFrame : WindowView.frame(state, in: desk.workArea)
        transform = .identity
        frame = f
        body.layer.cornerRadius = state == .normal && !isFullscreen ? px(10) : 0
        paint()
        setNeedsLayout()
    }

    /// Moves the window without touching what is in it. Whole points, or its text would look blurred.
    private func slide() {
        normalFrame = clamped(normalFrame)
        normalFrame.origin = CGPoint(x: normalFrame.minX.rounded(), y: normalFrame.minY.rounded())
        center = CGPoint(x: normalFrame.midX, y: normalFrame.midY)
    }

    /// Keeps enough of the title bar on screen to grab.
    private func clamped(_ f: CGRect) -> CGRect {
        let a = DesktopView.shared.workArea
        var r = f
        r.size.width = min(max(r.width, min(minSize.width, a.width)), a.width)
        r.size.height = min(max(r.height, min(minSize.height, a.height)), a.height)
        r.origin.x = min(max(r.minX, px(120) - r.width), a.width - px(120))
        r.origin.y = min(max(r.minY, 0), a.height - barHeight)
        return r
    }

    func desktopResized(from old: CGSize, to new: CGSize) {
        guard old.width > 0, old.height > 0 else { return }
        let sx = new.width / old.width, sy = new.height / old.height
        normalFrame = CGRect(x: normalFrame.minX * sx, y: normalFrame.minY * sy, width: normalFrame.width * sx, height: normalFrame.height * sy)
    }

    func snap(_ s: State) {
        state = s
        Motion.spring {
            self.applyState()
            self.layoutIfNeeded()
        }
        DesktopView.shared.stateChanged()
    }

    func toggleMax() { snap(state == .max ? .normal : .max) }

    /// Grows out of its taskbar icon, or a little from its own middle.
    func popIn(from icon: CGRect? = nil) {
        alpha = 0
        if !Motion.reduced { transform = icon.map { Motion.cover(frame, $0) } ?? CGAffineTransform(scaleX: 0.92, y: 0.92) }
        Motion.ease(icon == nil ? 0.12 : 0.2) { self.alpha = 1 }
        Motion.spring(icon == nil ? 0.3 : 0.38) { self.transform = .identity }
    }

    func requestClose() {
        content.confirmClose { [weak self] ok in
            if ok, let self { DesktopView.shared.close(self) }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        body.frame = bounds
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: body.layer.cornerRadius).cgPath
        bar.isHidden = isFullscreen
        let h = isFullscreen ? 0 : barHeight
        bar.frame = CGRect(x: 0, y: 0, width: bounds.width, height: barHeight)
        content.frame = CGRect(x: 0, y: h, width: bounds.width, height: max(0, bounds.height - h))
        let bw = px(44)
        for (i, b) in [closeButton!, maxButton!, minButton!].enumerated() {
            b.frame = CGRect(x: bounds.width - bw * CGFloat(i + 1), y: 0, width: bw, height: barHeight)
        }
        let s = px(18)
        icon.frame = CGRect(x: px(12), y: (barHeight - s) / 2, width: s, height: s)
        let left = icon.frame.maxX + px(9), right = bounds.width - bw * 3 - px(8)
        if let a = content.titleAccessory {
            a.frame = CGRect(x: left, y: 0, width: max(0, right - left - px(36)), height: barHeight)
            title.isHidden = true
        } else {
            title.frame = CGRect(x: left, y: 0, width: max(0, right - left), height: barHeight)
        }
    }

    // MARK: Dragging

    private func edges(at p: CGPoint) -> Edge {
        guard state == .normal, !isFullscreen else { return [] }
        var e: Edge = []
        let corner = px(14)
        if p.x < margin { e.insert(.left) }
        if p.x > bounds.width - margin { e.insert(.right) }
        if p.y < margin * 0.7 { e.insert(.top) }
        if p.y > bounds.height - margin { e.insert(.bottom) }
        if !e.isEmpty {
            if p.x < corner { e.insert(.left) }
            if p.x > bounds.width - corner { e.insert(.right) }
            if p.y < corner, !e.contains(.bottom) { e.insert(.top) }
            if p.y > bounds.height - corner { e.insert(.bottom) }
        }
        return e
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        let grow = state == .normal && !isFullscreen ? -px(DesktopView.shared.byTouch ? 14 : 4) : 0
        return bounds.insetBy(dx: grow, dy: grow).contains(point)
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !isHidden, isUserInteractionEnabled, self.point(inside: point, with: event) else { return nil }
        if !edges(at: point).isEmpty { return self }
        return super.hitTest(point, with: event) ?? self
    }

    func grabs(at p: CGPoint) -> Bool { !edges(at: p).isEmpty || (p.y < barHeight && !isFullscreen) }

    func cursor(at p: CGPoint) -> CursorKind {
        let e = edges(at: p)
        switch e {
        case []: return .arrow
        case .left, .right: return .resizeH
        case .top, .bottom: return .resizeV
        case [.left, .top], [.right, .bottom]: return .resizeNWSE
        default: return .resizeNESW
        }
    }

    func pointer(_ e: PointerEvent) {
        let desk = DesktopView.shared
        let p = e.local(in: self)
        switch e.phase {
        case .down where e.button == .left:
            let edge = edges(at: p)
            if !edge.isEmpty { drag = .resize(edge, start: e.location, frame: normalFrame) }
            else if p.y < barHeight, !isFullscreen { drag = .move(offset: p, start: e.location, active: false) }
        case .move where e.pressed:
            switch drag {
            case .none: break
            case let .resize(edge, start, f):
                let dx = e.location.x - start.x, dy = e.location.y - start.y
                var r = f
                if edge.contains(.left) { let d = min(dx, f.width - minSize.width); r.origin.x += d; r.size.width -= d }
                if edge.contains(.right) { r.size.width = max(minSize.width, f.width + dx) }
                if edge.contains(.top) { let d = min(max(dy, -f.minY), f.height - minSize.height); r.origin.y += d; r.size.height -= d }
                if edge.contains(.bottom) { r.size.height = max(minSize.height, f.height + dy) }
                normalFrame = r
                applyState()
            case .move(var offset, let start, var moving):
                var wasSnapped = false
                if !moving {
                    guard hypot(e.location.x - start.x, e.location.y - start.y) > 4 else { return }
                    moving = true
                    if state != .normal {
                        wasSnapped = true
                        // Pulling a maximised or snapped window off keeps the pointer at the same spot along the title bar.
                        offset.x = normalFrame.width * (offset.x / max(bounds.width, 1))
                        state = .normal
                    }
                }
                drag = .move(offset: offset, start: start, active: true)
                normalFrame.origin = CGPoint(x: e.location.x - offset.x, y: e.location.y - offset.y)
                if wasSnapped { Motion.spring { self.applyState(); self.layoutIfNeeded() } } else { slide() }
                let s = snapZone(e.location)
                if s != snapTarget {
                    snapTarget = s
                    desk.showSnapPreview(s.map { WindowView.frame($0, in: desk.workArea) })
                }
            }
        case .up:
            if case .move(_, _, let moving) = drag {
                if moving {
                    if let s = snapTarget {
                        // Restoring later should not put it back under the screen edge it was dragged into.
                        normalFrame.origin = CGPoint(x: (desk.workArea.width - normalFrame.width) / 2, y: (desk.workArea.height - normalFrame.height) * 0.35)
                        snap(s)
                    }
                } else if e.clicks == 2 { toggleMax() }
            }
            drag = .none
            snapTarget = nil
            desk.showSnapPreview(nil)
            desk.stateChanged()
            if e.button == .right, p.y < barHeight { windowMenu(at: e.location) }
        default: break
        }
    }

    private func snapZone(_ p: CGPoint) -> State? {
        let b = DesktopView.shared.bounds, edge: CGFloat = 3, corner = px(90)
        if p.x <= edge { return p.y < corner ? .topLeft : p.y > b.height - corner ? .bottomLeft : .left }
        if p.x >= b.width - edge - 1 { return p.y < corner ? .topRight : p.y > b.height - corner ? .bottomRight : .right }
        return p.y <= edge ? .max : nil
    }

    private func windowMenu(at p: CGPoint) {
        DesktopView.shared.showMenu([
            DeskMenuItem("Minimise", "minus") { [weak self] in self.map { DesktopView.shared.minimize($0) } },
            DeskMenuItem(state == .max ? "Restore" : "Maximise", "square") { [weak self] in self?.toggleMax() },
            .separator,
            DeskMenuItem("Snap left", "rectangle.lefthalf.filled") { [weak self] in self?.snap(.left) },
            DeskMenuItem("Snap right", "rectangle.righthalf.filled") { [weak self] in self?.snap(.right) },
            .separator,
            DeskMenuItem("Close", "xmark") { [weak self] in self?.requestClose() },
        ], at: p)
    }
}
