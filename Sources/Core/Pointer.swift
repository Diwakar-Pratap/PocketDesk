import UIKit

enum PointerButton: Int { case left = 0, middle = 1, right = 2 }
enum PointerPhase { case move, down, up, scroll, exit }

struct KeyMods: OptionSet, Hashable {
    let rawValue: Int
    static let shift = KeyMods(rawValue: 1)
    static let ctrl = KeyMods(rawValue: 2)
    static let alt = KeyMods(rawValue: 4)
    static let cmd = KeyMods(rawValue: 8)
    /// Ctrl and Cmd both act as the shortcut key, so Mac and PC habits work.
    var command: Bool { contains(.ctrl) || contains(.cmd) }
}

struct PointerEvent {
    var phase: PointerPhase
    /// In the desktop's own coordinates.
    var location: CGPoint
    var button: PointerButton = .left
    var clicks = 1
    var delta: CGVector = .zero
    var mods: KeyMods = []
    var pressed = false

    @MainActor func local(in view: UIView) -> CGPoint { view.convert(location, from: DesktopView.shared) }
}

enum CursorKind: String { case arrow, hand, text, resizeH, resizeV, resizeNWSE, resizeNESW, move }

/// The monitor never delivers touches to an app, so views on the desktop get their input through this instead.
@MainActor protocol PointerTarget: UIView {
    func pointer(_ e: PointerEvent)
    func cursor(at local: CGPoint) -> CursorKind
}

extension PointerTarget {
    func cursor(at local: CGPoint) -> CursorKind { .arrow }
}

/// One key press, named the way the web names keys ("a", "Enter", "ArrowLeft").
struct KeyStroke: Equatable {
    var key: String
    var text: String?
    var mods: KeyMods = []

    static func typed(_ s: String) -> KeyStroke {
        s == "\n" ? KeyStroke(key: "Enter") : s == "\t" ? KeyStroke(key: "Tab") : KeyStroke(key: s.count == 1 ? s : "Unidentified", text: s)
    }
    static func named(_ k: String, _ m: KeyMods = []) -> KeyStroke { KeyStroke(key: k, text: nil, mods: m) }
}

@MainActor protocol KeyTarget: AnyObject {
    /// Returns true when the key was used.
    func handleKey(_ k: KeyStroke) -> Bool
    var wantsKeyboard: Bool { get }
    func focusChanged(_ focused: Bool)
    /// Finds the text cursor, in the desktop's coordinates.
    func findCaret(_ found: @escaping (CGRect?) -> Void)
}
extension KeyTarget {
    func findCaret(_ found: @escaping (CGRect?) -> Void) { found(nil) }
}
