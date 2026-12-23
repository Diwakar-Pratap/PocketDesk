import UIKit

/// Movement of windows and menus.
@MainActor enum Motion {
    /// People who turn on Reduce Motion get fades instead of things flying about.
    static var reduced: Bool { UIAccessibility.isReduceMotionEnabled }

    static func spring(_ time: TimeInterval = 0.34, _ damping: CGFloat = 0.88, _ change: @escaping () -> Void, done: @escaping () -> Void = {}) {
        UIView.animate(withDuration: time, delay: 0, usingSpringWithDamping: damping, initialSpringVelocity: 0,
                       options: [.allowUserInteraction, .beginFromCurrentState], animations: change) { _ in done() }
    }

    static func ease(_ time: TimeInterval = 0.2, _ change: @escaping () -> Void, done: @escaping () -> Void = {}) {
        UIView.animate(withDuration: time, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState, .curveEaseOut], animations: change) { _ in done() }
    }

    /// The transform that makes something at `from` look as if it were at `to`.
    static func cover(_ from: CGRect, _ to: CGRect) -> CGAffineTransform {
        guard from.width > 0, from.height > 0 else { return .identity }
        return CGAffineTransform(translationX: to.midX - from.midX, y: to.midY - from.midY)
            .scaledBy(x: max(to.width / from.width, 0.01), y: max(to.height / from.height, 0.01))
    }
}

/// Hands movement to the desktop once per picture of the screen that shows it. Fingers and mice report at their own pace, which
/// never matches the monitor's. Passed on directly, some pictures would get two steps and others none, which looks like stutter.
@MainActor final class InputPacer: NSObject {
    static let shared = InputPacer()
    private var link: CADisplayLink?
    private weak var screen: UIScreen?
    private var last: CFTimeInterval = 0
    private var quiet = 0

    private var move = CGVector.zero
    private var wheel = CGVector.zero
    private var fling = CGVector.zero
    private var mods: KeyMods = []
    /// Seconds over which scrolling is spread. A mouse wheel moves in jumps and needs more than a finger.
    private var spread = 0.012

    func move(by d: CGVector, mods m: KeyMods) {
        move.dx += d.dx; move.dy += d.dy
        mods = m
        start()
    }

    func scroll(by d: CGVector, mods m: KeyMods, wheel isWheel: Bool = false) {
        wheel.dx += d.dx; wheel.dy += d.dy
        mods = m
        spread = isWheel ? 0.05 : 0.012
        start()
    }

    func fling(_ v: CGVector) { fling = v; start() }

    func stopFling() { fling = .zero; if spread < 0.03 { wheel = .zero } }

    /// Before a click, so that it lands where the pointer was sent.
    func flush() {
        guard move != .zero else { return }
        let m = move
        move = .zero
        DesktopView.shared.movePointer(by: m, mods: mods)
    }

    private func start() {
        quiet = 0
        let now = DesktopView.shared.window?.windowScene?.screen ?? UIScreen.main
        if link != nil, screen === now { return }
        link?.invalidate()
        screen = now
        let l = now.displayLink(withTarget: self, selector: #selector(step)) ?? CADisplayLink(target: self, selector: #selector(step))
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        l.add(to: .main, forMode: .common)
        link = l
        last = CACurrentMediaTime()
    }

    @objc private func step(_ l: CADisplayLink) {
        let now = CACurrentMediaTime()
        advance(min(max(now - last, 0.001), 0.05))
        last = now
    }

    /// One picture's worth of movement.
    func advance(_ dt: Double) {
        let m = InputPacer.take(&move, dt, 0.007), s = InputPacer.take(&wheel, dt, spread)
        var scroll = s
        if fling != .zero {
            // The same slowing down as iOS's own scrolling: 0.998 for each millisecond.
            let k = CGFloat(pow(0.998, dt * 1000)), way = CGFloat((1 - Double(k)) / (-log(0.998) * 1000))
            scroll.dx += fling.dx * way; scroll.dy += fling.dy * way
            fling = CGVector(dx: fling.dx * k, dy: fling.dy * k)
            if hypot(fling.dx, fling.dy) < 8 { fling = .zero }
        }
        let desk = DesktopView.shared
        if m != .zero { desk.movePointer(by: m, mods: mods) }
        if scroll != .zero { desk.scroll(scroll, mods: mods) }
        quiet = m == .zero && scroll == .zero ? quiet + 1 : 0
        if quiet > 20 { link?.invalidate(); link = nil }
    }

    /// Takes most of what is waiting, so the rest evens out the next picture.
    static func take(_ v: inout CGVector, _ dt: Double, _ spread: Double) -> CGVector {
        guard v != .zero else { return .zero }
        let k = CGFloat(1 - exp(-dt / spread))
        let part = CGVector(dx: v.dx * k, dy: v.dy * k)
        if hypot(v.dx - part.dx, v.dy - part.dy) < 0.4 { let all = v; v = .zero; return all }
        v = CGVector(dx: v.dx - part.dx, dy: v.dy - part.dy)
        return part
    }
}
