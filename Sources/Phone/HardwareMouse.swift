import UIKit
import GameController

/// A Bluetooth or USB mouse. iOS gives it a pointer on the phone's own screen, so its raw movement is read instead.
@MainActor final class HardwareMouse {
    static let shared = HardwareMouse()
    var onChange: () -> Void = {}
    var onPress: () -> Void = {}
    var mods: () -> KeyMods = { [] }
    var connected: Bool { !GCMouse.mice().isEmpty }
    private var held: Set<PointerButton> = []
    private var lastButton: TimeInterval = 0
    /// Each click also taps the phone, wherever iOS's own pointer happens to be. Taps made while this is true don't count.
    var isClicking: Bool { !held.isEmpty || CACurrentMediaTime() - lastButton < 0.4 }

    func start() {
        let nc = NotificationCenter.default
        nc.addObserver(forName: .GCMouseDidConnect, object: nil, queue: .main) { [weak self] n in
            let m = n.object as? GCMouse
            MainActor.assumeIsolated { m.map { self?.attach($0) }; self?.onChange() }
        }
        nc.addObserver(forName: .GCMouseDidDisconnect, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.held = []; self?.onChange() }
        }
        for n in [Notification.Name.GCKeyboardDidConnect, .GCKeyboardDidDisconnect] {
            nc.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.onChange() } }
        }
        GCMouse.mice().forEach(attach)
    }

    private func attach(_ mouse: GCMouse) {
        guard let input = mouse.mouseInput else { return }
        mouse.handlerQueue = .main
        input.mouseMovedHandler = { [weak self] _, dx, dy in
            MainActor.assumeIsolated {
                guard let self else { return }
                let v = CGFloat(hypot(dx, dy)), k = CGFloat(Prefs.shared.pointerSpeed) * (1 + min(v / 18, 1.6))
                DesktopView.shared.byTouch = false
                InputPacer.shared.move(by: CGVector(dx: CGFloat(dx) * k, dy: -CGFloat(dy) * k), mods: self.mods())
            }
        }
        let press: (PointerButton) -> GCControllerButtonValueChangedHandler = { b in
            { [weak self] _, _, down in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.lastButton = CACurrentMediaTime()
                    if down { self.held.insert(b); self.onPress() } else { self.held.remove(b) }
                    DesktopView.shared.byTouch = false
                    InputPacer.shared.flush()
                    DesktopView.shared.button(b, down: down, mods: self.mods())
                }
            }
        }
        input.leftButton.pressedChangedHandler = press(.left)
        input.rightButton?.pressedChangedHandler = press(.right)
        input.middleButton?.pressedChangedHandler = press(.middle)
        input.scroll.valueChangedHandler = { [weak self] _, x, y in
            MainActor.assumeIsolated {
                let s: CGFloat = Prefs.shared.naturalScroll ? -1 : 1
                InputPacer.shared.scroll(by: CGVector(dx: CGFloat(x) * 12 * s, dy: CGFloat(y) * 12 * s), mods: self?.mods() ?? [], wheel: true)
            }
        }
    }
}
