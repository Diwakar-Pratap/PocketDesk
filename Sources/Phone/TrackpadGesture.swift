import CoreGraphics
import Foundation

/// Turns finger movement into pointer actions. Holds no UIKit state, so the rules can be tested on their own.
///
/// One finger moves, tap clicks. Tap then drag, or hold then drag, drags. Two fingers scroll, a two-finger tap
/// right-clicks. Three fingers swipe.
final class TrackpadGesture {
    enum Action: Equatable {
        case move(CGFloat, CGFloat)
        case press, release, click, rightClick, middleClick
        case scroll(CGFloat, CGFloat)
        case fling(CGFloat, CGFloat)
        case swipe(Direction)
        case stopFling
    }
    enum Direction { case left, right, up, down }

    var speed: CGFloat = 1
    var natural = true
    var emit: (Action) -> Void = { _ in }

    private struct Finger { var start: CGPoint, last: CGPoint }
    private var fingers: [Int: Finger] = [:]
    private var most = 0
    private var began: TimeInterval = 0
    private var moved = false
    /// How far a single finger has been from where it landed. Fingers roll a little when they tap.
    private var far: CGFloat = 0
    private var pace: CGFloat = 0
    private var dragging = false
    private var swiped = false
    private var lastTap: TimeInterval = -10
    private var tapThenTouch = false
    private var lastTime: TimeInterval = 0
    private var velocity = CGVector.zero

    static let slop: CGFloat = 7
    /// A single finger starts moving the pointer sooner than that, or small movements would feel stuck.
    static let start: CGFloat = 3.8
    static let tapTime: TimeInterval = 0.24
    static let holdTime: TimeInterval = 0.38
    static let doubleTime: TimeInterval = 0.28

    var isDragging: Bool { dragging }

    /// Slow movement is precise; fast movement covers the screen.
    static func gain(_ pointsPerSecond: CGFloat) -> CGFloat { 0.9 + min(pow(pointsPerSecond / 520, 1.15), 3.4) }

    func began(_ id: Int, _ p: CGPoint, _ t: TimeInterval) {
        if fingers.isEmpty {
            emit(.stopFling)
            most = 0
            moved = false
            far = 0
            pace = 0
            swiped = false
            began = t
            velocity = .zero
            tapThenTouch = t - lastTap < TrackpadGesture.doubleTime
        }
        fingers[id] = Finger(start: p, last: p)
        most = max(most, fingers.count)
        lastTime = t
        // Another finger landing re-anchors everything, so it can't look like movement.
        if fingers.count > 1 { for k in fingers.keys { fingers[k]!.start = fingers[k]!.last } }
    }

    func moved(_ changes: [(id: Int, point: CGPoint)], _ t: TimeInterval) {
        var sum = CGVector.zero, n: CGFloat = 0
        for c in changes {
            guard let f = fingers[c.id] else { continue }
            sum.dx += c.point.x - f.last.x
            sum.dy += c.point.y - f.last.y
            n += 1
            fingers[c.id]!.last = c.point
        }
        guard n > 0 else { return }
        far = fingers.values.reduce(far) { max($0, hypot($1.last.x - $1.start.x, $1.last.y - $1.start.y)) }
        if !moved {
            guard far > (most == 1 && !tapThenTouch ? TrackpadGesture.start : TrackpadGesture.slop) else { return }
            moved = true
            if most == 1, tapThenTouch, !dragging { dragging = true; emit(.press) }
            lastTime = t
            return
        }
        let dt = max(t - lastTime, 1.0 / 240)
        lastTime = t
        if fingers.count == 1, most == 1 || dragging {
            let d = CGVector(dx: sum.dx, dy: sum.dy)
            // Averaged, because the speed between two reports is uneven even when the finger isn't.
            let now = hypot(d.dx, d.dy) / CGFloat(dt)
            pace = pace == 0 ? now : pace * 0.6 + now * 0.4
            let g = TrackpadGesture.gain(pace) * speed
            emit(.move(d.dx * g, d.dy * g))
        } else if most == 2, fingers.count == 2 {
            // Both fingers report separately; averaging keeps scrolling at finger speed.
            let s: CGFloat = natural ? -1 : 1
            let d = CGVector(dx: sum.dx / 2 * s * 1.6, dy: sum.dy / 2 * s * 1.6)
            velocity.dx = velocity.dx * 0.7 + d.dx / CGFloat(dt) * 0.3
            velocity.dy = velocity.dy * 0.7 + d.dy / CGFloat(dt) * 0.3
            emit(.scroll(d.dx, d.dy))
        } else if most == 3, !swiped {
            let f = fingers.values
            let dx = f.reduce(0) { $0 + $1.last.x - $1.start.x } / CGFloat(f.count), dy = f.reduce(0) { $0 + $1.last.y - $1.start.y } / CGFloat(f.count)
            if max(abs(dx), abs(dy)) > 45 {
                swiped = true
                emit(.swipe(abs(dx) > abs(dy) ? (dx > 0 ? .right : .left) : (dy > 0 ? .down : .up)))
            }
        }
    }

    /// Called a moment after a touch starts. A still finger picks up whatever is under the pointer.
    func held(_ t: TimeInterval) -> Bool {
        guard fingers.count == 1, most == 1, far <= TrackpadGesture.slop, !dragging, t - began >= TrackpadGesture.holdTime - 0.02 else { return false }
        dragging = true
        emit(.press)
        return true
    }

    func ended(_ ids: [Int], _ t: TimeInterval) {
        let scrolling = most == 2 && moved && fingers.count == 2
        for i in ids { fingers[i] = nil }
        if scrolling, t - lastTime < 0.06, hypot(velocity.dx, velocity.dy) > 120 { emit(.fling(velocity.dx, velocity.dy)) }
        guard fingers.isEmpty else { return }
        let tap = (!moved || (most == 1 && far <= TrackpadGesture.slop)) && t - began < TrackpadGesture.tapTime
        if dragging {
            dragging = false
            emit(.release)
        } else if tap {
            if most == 1 { lastTap = t; emit(.click); return }
            if most == 2 { emit(.rightClick) }
            if most == 3 { emit(.middleClick) }
        }
        lastTap = -10
    }

    func cancel() {
        fingers = [:]
        moved = false
        lastTap = -10
        if dragging { dragging = false; emit(.release) }
    }
}
