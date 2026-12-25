import UIKit

/// The desktop over the phone's whole screen, held sideways and used with the fingers. For when there is no monitor.
final class FullScreenView: UIView {
    let host = DesktopHostView()
    let touch = TouchView()
    private let buttons = UIStackView()
    private(set) var keyboardButton: UIButton!
    var onLeave: () -> Void = {}
    var onKeyboard: () -> Void = {}
    /// How much of the bottom the keyboard hides, and the row of keys above it.
    private var keyboard: CGFloat = 0
    var row: CGFloat = 0 { didSet { if row != oldValue { setNeedsLayout() } } }
    private var covered: CGFloat { keyboard + row }
    /// What the keyboard and its keys leave free.
    var room: CGFloat { bounds.height - covered }
    /// Where the text cursor was found last. Without one, the place last touched counts.
    private var caret: CGRect?
    private var asked: TimeInterval = 0
    private var askAgain = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        clipsToBounds = true
        isHidden = true
        host.fingers = true
        host.clipsToBounds = true
        host.isUserInteractionEnabled = false
        let leave = button("arrow.down.right.and.arrow.up.left", "Leave full screen") { [weak self] in self?.onLeave() }
        keyboardButton = button("keyboard", "Keyboard") { [weak self] in self?.onKeyboard() }
        buttons.axis = .vertical
        buttons.spacing = 12
        buttons.distribution = .fillEqually
        for b in [leave, keyboardButton!] { buttons.addArrangedSubview(b) }
        for v in [host, touch, buttons] as [UIView] { addSubview(v) }
        touch.onPlace = { [weak self] in self?.follow() }
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardMoves), name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    private func button(_ symbol: String, _ name: String, _ action: @escaping () -> Void) -> UIButton {
        var c = UIButton.Configuration.filled()
        c.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .medium))
        c.baseBackgroundColor = UIColor(white: 0.16, alpha: 1)
        c.baseForegroundColor = .white
        c.cornerStyle = .large
        c.contentInsets = .zero
        let b = phoneButton(c, action)
        b.accessibilityLabel = name
        return b
    }

    func show(_ on: Bool) {
        isHidden = !on
        DesktopView.shared.byTouch = false
        touch.drop()
        guard on else { return }
        setNeedsLayout()
        // Usually the phone has turned by then. If iOS refuses, the desktop still has to appear.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in self?.take() }
    }

    private func take() {
        if !isHidden, DesktopView.shared.superview !== host, !Displays.shared.connected { host.take() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let safe = safeAreaInsets, strip: CGFloat = 54
        // The camera is on one side. The buttons go to the other, which the round corners make useless for the desktop anyway.
        let right = window?.windowScene?.interfaceOrientation != .landscapeLeft
        let a = right ? safe.left : max(safe.left, strip), z = right ? max(safe.right, strip) : safe.right
        let area = CGRect(x: a, y: safe.top, width: max(bounds.width - a - z, 1), height: max(bounds.height - safe.top, 1))
        // Not the frame, because the desktop may be pushed up by the keyboard.
        host.bounds = CGRect(origin: .zero, size: area.size)
        host.center = CGPoint(x: area.midX, y: area.midY)
        touch.frame = area
        let s = CGSize(width: 44, height: 44 * 2 + 12)
        buttons.frame = CGRect(x: right ? bounds.width - z + (z - s.width) / 2 : (a - s.width) / 2, y: max(4, (room - s.height) / 2), width: s.width, height: s.height)
        // While the phone is still turning, the desktop would be squeezed into an upright screen and its windows with it.
        if bounds.width > bounds.height || traitCollection.userInterfaceIdiom == .pad { take() }
        reveal()
    }

    @objc private func keyboardMoves(_ n: Notification) {
        guard let end = n.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect, let w = window else { return }
        let f = convert(end, from: w.screen.coordinateSpace)
        keyboard = f.minY < bounds.maxY && f.maxY > bounds.midY ? bounds.maxY - max(f.minY, 0) : 0
        guard !isHidden else { return }
        setNeedsLayout()
        UIView.animate(withDuration: n.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double ?? 0.25) { self.layoutIfNeeded() }
        typed()
    }

    /// A key may have moved the text cursor behind the keyboard.
    func typed() { if !isHidden, covered > 0 { follow() } }

    /// Finds the text cursor and keeps it in view. A page answers a little later, and one that hangs or was closed never does.
    private func follow() {
        let now = CACurrentMediaTime()
        guard now - asked > 1 else { askAgain = true; return }
        asked = now
        DesktopView.shared.findCaret { [weak self] found in
            guard let self, self.asked == now else { return }
            self.asked = 0
            self.caret = found
            UIView.animate(withDuration: 0.2, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) { self.reveal() }
            if self.askAgain { self.askAgain = false; self.follow() }
        }
    }

    /// Pushes the desktop up so that the text cursor stays above the keyboard.
    private func reveal() {
        let desk = DesktopView.shared
        var up: CGFloat = 0
        if covered > 0, desk.superview === host, desk.bounds.height > 0 {
            let at = (caret?.midY ?? desk.pointerLocation.y) * host.bounds.height / desk.bounds.height
            up = min(covered, max(0, at - (host.bounds.height - covered) * 0.45))
        }
        host.transform = CGAffineTransform(translationX: 0, y: -up)
    }
}

/// Turns touches on the full-screen desktop into clicks, scrolling and dragging.
final class TouchView: UIView {
    let gesture = TouchGesture()
    private var ids: [ObjectIdentifier: Int] = [:]
    private var nextID = 0
    private var holdTimer: Timer?
    private let tap = UIImpactFeedbackGenerator(style: .light)
    private let thud = UIImpactFeedbackGenerator(style: .medium)
    var mods: () -> KeyMods = { [] }
    var used: () -> Void = {}
    /// Called after a click, when the part that matters may have changed.
    var onPlace: () -> Void = {}

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        isAccessibilityElement = true
        accessibilityLabel = "Desktop"
        accessibilityTraits = .allowsDirectInteraction
        gesture.emit = { [weak self] in self?.perform($0) }
        gesture.grabs = { [weak self] p in self.map { DesktopView.shared.grabs(at: $0.place(p)) } ?? false }
    }
    required init?(coder: NSCoder) { fatalError() }

    private func place(_ p: CGPoint) -> CGPoint { DesktopView.shared.convert(p, from: self) }
    /// How many of the desktop's points one of the phone's covers.
    private var ratio: CGFloat { DesktopView.shared.bounds.height / max(DesktopView.shared.frame.height, 1) }

    private func perform(_ a: TouchGesture.Action) {
        let desk = DesktopView.shared, pacer = InputPacer.shared, vibrate = Prefs.shared.haptics
        pacer.flush()
        switch a {
        case let .point(p): desk.movePointer(to: place(p), mods: mods())
        case .press: desk.button(.left, down: true, mods: mods())
        case .release: desk.button(.left, down: false, mods: mods()); after()
        case .click: if vibrate { tap.impactOccurred() }; desk.click(.left, mods: mods()); after()
        case .rightClick: desk.click(.right, mods: mods()); after()
        case .ready: if vibrate { thud.impactOccurred() }
        case let .scroll(x, y): pacer.scroll(by: CGVector(dx: x * ratio, dy: y * ratio), mods: mods())
        case let .fling(x, y): pacer.fling(CGVector(dx: x * ratio, dy: y * ratio))
        case .stopFling: pacer.stopFling()
        case let .swipe(d): if vibrate { tap.impactOccurred() }; desk.swiped(d)
        }
    }

    private func after() {
        DesktopView.shared.endTouch()
        used()
        onPlace()
    }

    /// Forgets the touches in progress.
    func drop() {
        ids = [:]
        holdTimer?.invalidate()
        gesture.cancel()
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard !HardwareMouse.shared.isClicking else { return }
        DesktopView.shared.byTouch = true
        for t in touches {
            nextID += 1
            ids[ObjectIdentifier(t)] = nextID
            gesture.began(nextID, t.location(in: self), t.timestamp)
        }
        holdTimer?.invalidate()
        holdTimer = Timer.scheduledTimer(withTimeInterval: TouchGesture.holdTime, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.gesture.held(ProcessInfo.processInfo.systemUptime) }
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        let c = touches.compactMap { t in ids[ObjectIdentifier(t)].map { (id: $0, point: t.location(in: self)) } }
        if let t = touches.first, !c.isEmpty { gesture.moved(c, t.timestamp) }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        let gone = touches.compactMap { ids.removeValue(forKey: ObjectIdentifier($0)) }
        if let t = touches.first, !gone.isEmpty { gesture.ended(gone, t.timestamp) }
        if ids.isEmpty { holdTimer?.invalidate() }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { drop() }
}
