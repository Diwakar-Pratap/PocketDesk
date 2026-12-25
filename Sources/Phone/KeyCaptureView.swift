import UIKit
import GameController

/// Receives all typing, from the on-screen keyboard or a connected one, and passes it to the desktop.
final class KeyCaptureView: UIView, UIKeyInput {
    var sticky: KeyMods = [] { didSet { stickyChanged(sticky) } }
    var stickyChanged: (KeyMods) -> Void = { _ in }
    /// Whether the on-screen keyboard is up. Typing on a connected keyboard works either way.
    var showsKeyboard = false {
        didSet {
            guard showsKeyboard != oldValue else { return }
            reloadInputViews()
            if !isFirstResponder { becomeFirstResponder() }
        }
    }
    private var repeatTimer: Timer?
    private let blank = UIView(frame: .zero)

    override var canBecomeFirstResponder: Bool { true }
    override var inputView: UIView? { showsKeyboard ? nil : blank }

    // UITextInputTraits: the text belongs to a page on the monitor, so nothing here should correct it.
    var autocorrectionType: UITextAutocorrectionType = .no
    var autocapitalizationType: UITextAutocapitalizationType = .none
    var spellCheckingType: UITextSpellCheckingType = .no
    var smartQuotesType: UITextSmartQuotesType = .no
    var smartDashesType: UITextSmartDashesType = .no
    var smartInsertDeleteType: UITextSmartInsertDeleteType = .no
    var keyboardAppearance: UIKeyboardAppearance = .dark
    var keyboardType: UIKeyboardType = .default

    var hasText: Bool { true }
    func insertText(_ text: String) {
        #if DEBUG // The monitor check reads this.
        print("Key: \(text.debugDescription)")
        #endif
        if !isStrayTap { send(.typed(text)) }
    }
    func deleteBackward() { if !isStrayTap { send(.named("Backspace")) } }
    private var isStrayTap: Bool { showsKeyboard && HardwareMouse.shared.isClicking }

    func send(_ k: KeyStroke) {
        var k = k
        k.mods.formUnion(sticky)
        if !sticky.isEmpty { sticky = [] }
        DesktopView.shared.key(k)
    }

    // MARK: Connected keyboards

    private static let names: [UIKeyboardHIDUsage: String] = [
        .keyboardEscape: "Escape", .keyboardTab: "Tab", .keyboardLeftArrow: "ArrowLeft", .keyboardRightArrow: "ArrowRight",
        .keyboardUpArrow: "ArrowUp", .keyboardDownArrow: "ArrowDown", .keyboardHome: "Home", .keyboardEnd: "End",
        .keyboardPageUp: "PageUp", .keyboardPageDown: "PageDown", .keyboardDeleteForward: "Delete",
        .keyboardF1: "F1", .keyboardF2: "F2", .keyboardF3: "F3", .keyboardF4: "F4", .keyboardF5: "F5", .keyboardF6: "F6",
        .keyboardF7: "F7", .keyboardF8: "F8", .keyboardF9: "F9", .keyboardF10: "F10", .keyboardF11: "F11", .keyboardF12: "F12",
    ]

    static func mods(_ f: UIKeyModifierFlags) -> KeyMods {
        var m: KeyMods = []
        if f.contains(.shift) { m.insert(.shift) }
        if f.contains(.control) { m.insert(.ctrl) }
        if f.contains(.alternate) { m.insert(.alt) }
        if f.contains(.command) { m.insert(.cmd) }
        return m
    }

    private func stroke(_ key: UIKey) -> KeyStroke? {
        let m = KeyCaptureView.mods(key.modifierFlags)
        if let n = KeyCaptureView.names[key.keyCode] { return .named(n, m) }
        // With Ctrl, Cmd or Alt held iOS sends no text, so the key itself is used.
        guard m.command || m.contains(.alt) else { return nil }
        switch key.keyCode {
        case .keyboardReturnOrEnter, .keypadEnter: return .named("Enter", m)
        case .keyboardDeleteOrBackspace: return .named("Backspace", m)
        default: break
        }
        if m.contains(.alt), !m.command {
            // Alt types accented letters on many layouts; let those through as text.
            return key.characters != key.charactersIgnoringModifiers && !key.characters.isEmpty ? nil : .named(key.charactersIgnoringModifiers, m)
        }
        let c = key.charactersIgnoringModifiers
        return c.isEmpty ? nil : .named(c, m)
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var rest = Set<UIPress>()
        for p in presses {
            guard let key = p.key else { rest.insert(p); continue }
            // Remembered for clicks (Ctrl-click). Letters already carry their own modifiers.
            pointerMods = KeyCaptureView.mods(key.modifierFlags)
            if let k = stroke(key) {
                #if DEBUG // The monitor check reads this.
                print("Key: \(k.key) \(k.mods.rawValue)")
                #endif
                DesktopView.shared.key(k)
                startRepeat(k)
            } else { rest.insert(p) }
        }
        if !rest.isEmpty { super.pressesBegan(rest, with: event) }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        repeatTimer?.invalidate()
        pointerMods = presses.first?.key.map { KeyCaptureView.mods($0.modifierFlags) } ?? []
        super.pressesEnded(presses, with: event)
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        repeatTimer?.invalidate()
        pointerMods = []
        super.pressesCancelled(presses, with: event)
    }

    private(set) var pointerMods: KeyMods = []

    private func startRepeat(_ k: KeyStroke) {
        repeatTimer?.invalidate()
        guard k.key.hasPrefix("Arrow") || k.key == "Delete" || k.key.hasPrefix("Page"), !(k.mods.contains(.alt) && k.mods.command) else { return }
        repeatTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.repeatTimer = Timer.scheduledTimer(withTimeInterval: 0.04, repeats: true) { _ in
                    MainActor.assumeIsolated { DesktopView.shared.key(k) }
                }
            }
        }
    }
}
