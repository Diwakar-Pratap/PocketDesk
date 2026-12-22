import UIKit

/// The phone's screen as a trackpad.
final class TrackpadView: UIView {
    private let gesture = TrackpadGesture()
    private var ids: [ObjectIdentifier: Int] = [:]
    private var nextID = 0
    private var holdTimer: Timer?
    private var link: CADisplayLink?
    private var fling = CGVector.zero
    private var flingTime: CFTimeInterval = 0
    private let tap = UIImpactFeedbackGenerator(style: .light)
    private let thud = UIImpactFeedbackGenerator(style: .medium)
    var mods: () -> KeyMods = { [] }
    var used: () -> Void = {}
    /// Set while a real mouse is moving, whose clicks iOS also reports as touches.
    var ignoreUntil: TimeInterval = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        backgroundColor = UIColor(white: 0.09, alpha: 1)
        layer.cornerRadius = 22
        layer.cornerCurve = .continuous
        layer.borderWidth = 1
        layer.borderColor = UIColor(white: 1, alpha: 0.09).cgColor
        isAccessibilityElement = true
        accessibilityLabel = "Trackpad"
        accessibilityTraits = .allowsDirectInteraction
        gesture.emit = { [weak self] in self?.perform($0) }
    }
    required init?(coder: NSCoder) { fatalError() }

    private func perform(_ a: TrackpadGesture.Action) {
        let desk = DesktopView.shared
        let vibrate = Prefs.shared.haptics
        switch a {
        case let .move(x, y): desk.movePointer(by: CGVector(dx: x, dy: y), mods: mods())
        case .press: if vibrate { thud.impactOccurred() }; desk.button(.left, down: true, mods: mods())
        case .release: desk.button(.left, down: false, mods: mods()); used()
        case .click: if vibrate { tap.impactOccurred() }; desk.click(.left, mods: mods()); used()
        case .rightClick: if vibrate { thud.impactOccurred() }; desk.click(.right, mods: mods()); used()
        case .middleClick: if vibrate { thud.impactOccurred() }; desk.click(.middle, mods: mods()); used()
        case let .scroll(x, y): desk.scroll(CGVector(dx: x, dy: y), mods: mods())
        case let .fling(x, y): startFling(CGVector(dx: x, dy: y))
        case .stopFling: stopFling()
        case let .swipe(d):
            if vibrate { tap.impactOccurred() }
            switch d {
            case .up: desk.toggleOverview()
            case .down: desk.showDesktop()
            case .left: desk.cycleWindows(back: false)
            case .right: desk.cycleWindows(back: true)
            }
        }
    }

    private func startFling(_ v: CGVector) {
        stopFling()
        fling = v
        let l = CADisplayLink(target: self, selector: #selector(step))
        l.add(to: .main, forMode: .common)
        link = l
        flingTime = CACurrentMediaTime()
    }

    private func stopFling() { link?.invalidate(); link = nil }

    @objc private func step(_ l: CADisplayLink) {
        let now = CACurrentMediaTime(), dt = min(now - flingTime, 0.05)
        flingTime = now
        DesktopView.shared.scroll(CGVector(dx: fling.dx * dt, dy: fling.dy * dt))
        let k = CGFloat(pow(0.09, dt))
        fling = CGVector(dx: fling.dx * k, dy: fling.dy * k)
        if hypot(fling.dx, fling.dy) < 25 { stopFling() }
    }

    // MARK: Touches

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard CACurrentMediaTime() > ignoreUntil else { return }
        gesture.speed = CGFloat(Prefs.shared.pointerSpeed) * max(0.7, DesktopView.shared.bounds.width / 1600)
        gesture.natural = Prefs.shared.naturalScroll
        for t in touches {
            nextID += 1
            ids[ObjectIdentifier(t)] = nextID
            gesture.began(nextID, t.location(in: self), t.timestamp)
        }
        holdTimer?.invalidate()
        holdTimer = Timer.scheduledTimer(withTimeInterval: TrackpadGesture.holdTime, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { _ = self?.gesture.held(ProcessInfo.processInfo.systemUptime) }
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

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        touches.forEach { ids[ObjectIdentifier($0)] = nil }
        holdTimer?.invalidate()
        gesture.cancel()
    }
}
