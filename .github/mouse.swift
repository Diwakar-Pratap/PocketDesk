// Works the Mac's mouse, which is a finger for the simulated phone: mouse <x> <y> taps, mouse <x> <y> 2 taps twice,
// mouse <x> <y> <dx> <dy> slides, and mouse <x> <y> <dx> <dy> <steps> slides more slowly.
import CoreGraphics
import Foundation

let n = CommandLine.arguments.dropFirst().compactMap(Double.init)
func post(_ type: CGEventType, _ x: Double, _ y: Double, wait: Double = 0.016) {
    CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: CGPoint(x: x, y: y), mouseButton: .left)?.post(tap: .cghidEventTap)
    Thread.sleep(forTimeInterval: wait)
}
post(.mouseMoved, n[0], n[1], wait: 0.2)
if n.count == 3 {
    post(.leftMouseDown, n[0], n[1], wait: 0.05)
    post(.leftMouseUp, n[0], n[1], wait: 0.09)
}
post(.leftMouseDown, n[0], n[1], wait: 0.06)
if n.count > 3 {
    let steps = n.count > 4 ? n[4] : 40
    for i in 1...Int(steps) { post(.leftMouseDragged, n[0] + n[2] * Double(i) / steps, n[1] + n[3] * Double(i) / steps) }
    post(.leftMouseUp, n[0] + n[2], n[1] + n[3], wait: 0.3)
} else { post(.leftMouseUp, n[0], n[1], wait: 0.3) }
