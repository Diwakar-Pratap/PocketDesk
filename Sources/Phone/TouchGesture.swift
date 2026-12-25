import CoreGraphics
import Foundation

/// Fingers straight on the desktop, for when it fills the phone's own screen. Holds no UIKit state, like TrackpadGesture.
///
/// A tap clicks where the finger is. Sliding scrolls, or moves a window by its title bar. Hold and let go right-clicks; hold, then
/// slide, drags. Two fingers scroll too, and a two-finger tap right-clicks. Three fingers swipe.
final class TouchGesture {
    enum Action: Equatable {
        /// The pointer goes to a place on the phone's screen.
        case point(CGPoint)
        case press, release, click, rightClick
        /// Something can be dragged now, or let go of for its menu.
        case ready
        case scroll(CGFloat, CGFloat)
        case fling(CGFloat, CGFloat)
        case swipe(TrackpadGesture.Direction)
        case stopFling
    }

    var emit: (Action) -> Void = { _ in }
    /// Whether what lies here moves with a finger, instead of being scrolled.
    var grabs: (CGPoint) -> Bool = { _ in false }

    private enum Mode { case still, armed, drag, scroll, done }
    private var mode = Mode.still
    private var fingers: [(id: Int, at: CGPoint)] = []
    private var most = 0
    private var landed = CGPoint.zero
    /// The middle of all fingers: where it was when the last one landed, and where it is now.
    private var from = CGPoint.zero, middle = CGPoint.zero
    private var lastTime: TimeInterval = 0
    private var began: TimeInterval = 0
    private var velocity = CGVector.zero
    private var lastTap: (at: CGPoint, time: TimeInterval) = (.zero, -10)

    static let slop: CGFloat = 8
    static let holdTime: TimeInterval = 0.42
    /// Fingers never land twice on the same spot, but a double-click has to.
    static let near: CGFloat = 26

    private func mean() -> CGPoint {
        let n = CGFloat(max(fingers.count, 1))
        return CGPoint(x: fingers.reduce(0) { $0 + $1.at.x } / n, y: fingers.reduce(0) { $0 + $1.at.y } / n)
    }

    func began(_ id: Int, _ p: CGPoint, _ t: TimeInterval) {
        if fingers.isEmpty {
            emit(.stopFling)
            mode = .still
            most = 0
            velocity = .zero
            began = t
            landed = t - lastTap.time < 0.35 && hypot(p.x - lastTap.at.x, p.y - lastTap.at.y) < TouchGesture.near ? lastTap.at : p
            emit(.point(landed))
        }
        fingers.append((id, p))
        most = max(most, fingers.count)
        if mode == .armed { mode = .still }
        middle = mean()
        if mode != .drag { from = middle }
        lastTime = t
    }

    func moved(_ changes: [(id: Int, point: CGPoint)], _ t: TimeInterval) {
        for c in changes { if let i = fingers.firstIndex(where: { $0.id == c.id }) { fingers[i].at = c.point } }
        guard let first = fingers.first else { return }
        let now = mean(), d = CGVector(dx: now.x - middle.x, dy: now.y - middle.y), far = hypot(now.x - from.x, now.y - from.y)
        if mode == .still || mode == .armed {
            guard far > TouchGesture.slop else { return }
            if most == 1, mode == .armed || grabs(landed) {
                mode = .drag
                emit(.press)
            } else { mode = most > 2 ? .done : .scroll }
            // What it took to notice the movement would otherwise come as a jump.
            if mode == .scroll { middle = now; lastTime = t; return }
        }
        let dt = CGFloat(max(t - lastTime, 1.0 / 240))
        middle = now
        lastTime = t
        switch mode {
        case .drag: emit(.point(CGPoint(x: landed.x + first.at.x - from.x, y: landed.y + first.at.y - from.y)))
        case .scroll:
            if most > 2 { mode = .done; return }
            velocity = CGVector(dx: velocity.dx * 0.7 - d.dx / dt * 0.3, dy: velocity.dy * 0.7 - d.dy / dt * 0.3)
            emit(.scroll(-d.dx, -d.dy))
        case .done where most == 3 && fingers.count == 3 && far > 45:
            let dx = now.x - from.x, dy = now.y - from.y
            most = 4
            emit(.swipe(abs(dx) > abs(dy) ? (dx > 0 ? .right : .left) : (dy > 0 ? .down : .up)))
        default: break
        }
    }

    /// Called a moment after a finger lands.
    func held(_ t: TimeInterval) {
        guard mode == .still, fingers.count == 1, most == 1, t - began >= TouchGesture.holdTime - 0.02 else { return }
        mode = .armed
        emit(.ready)
    }

    func ended(_ ids: [Int], _ t: TimeInterval) {
        let wasFirst = fingers.first.map { ids.contains($0.id) } ?? false
        fingers.removeAll { ids.contains($0.id) }
        if mode == .drag, wasFirst {
            mode = .done
            emit(.release)
        }
        guard fingers.isEmpty else {
            middle = mean()
            if mode == .scroll { from = middle }
            return
        }
        switch mode {
        case .still where most == 1:
            lastTap = (landed, t)
            emit(.click)
        case .still where most == 2 && t - began < 0.35: emit(.rightClick)
        case .armed: emit(.rightClick)
        case .scroll where t - lastTime < 0.06 && hypot(velocity.dx, velocity.dy) > 120: emit(.fling(velocity.dx, velocity.dy))
        default: break
        }
        mode = .done
    }

    func cancel() {
        fingers = []
        if mode == .drag { emit(.release) }
        mode = .done
    }
}
