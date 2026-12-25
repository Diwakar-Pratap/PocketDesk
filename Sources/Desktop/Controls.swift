import UIKit

/// Text or icon button driven by the desktop pointer.
class DeskButton: UIView, PointerTarget {
    let icon = UIImageView()
    let label = UILabel()
    var onClick: (() -> Void)?
    var onRightClick: ((CGPoint) -> Void)?
    var onMiddleClick: (() -> Void)?
    var isOn = false { didSet { paint() } }
    var isEnabled = true { didSet { alpha = isEnabled ? 1 : 0.35 } }
    var filled = false { didSet { paint() } }
    var hoverColor: UIColor? { didSet { paint() } }
    var padding: CGFloat = 10
    var gap: CGFloat = 8
    var centered = true
    private var hovering = false { didSet { if hovering != oldValue { paint() } } }
    private var pressing = false { didSet { if pressing != oldValue { paint() } } }

    init(symbol: String? = nil, title: String? = nil, size: CGFloat = 14, onClick: (() -> Void)? = nil) {
        super.init(frame: .zero)
        self.onClick = onClick
        layer.cornerRadius = px(6)
        layer.cornerCurve = .continuous
        icon.contentMode = .center
        if let symbol { setSymbol(symbol, size) }
        label.text = title
        label.font = Theme.font(size)
        label.lineBreakMode = .byTruncatingTail
        addSubview(icon)
        addSubview(label)
        paint()
    }
    required init?(coder: NSCoder) { fatalError() }

    func setSymbol(_ name: String, _ size: CGFloat) {
        icon.image = UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: px(size), weight: .medium))
    }

    func paint() {
        backgroundColor = filled ? (pressing ? Theme.accent.mixed(.black, 0.2) : hovering ? Theme.accent.mixed(.white, 0.12) : Theme.accent)
            : pressing ? Theme.press : hovering ? (hoverColor ?? Theme.hover) : isOn ? Theme.hover : .clear
        let fg: UIColor = filled || (hovering && hoverColor != nil) ? .white : Theme.text
        label.textColor = fg
        icon.tintColor = fg
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        let i = icon.image?.size ?? .zero
        let t = (label.text ?? "").isEmpty ? .zero : label.sizeThatFits(size)
        let g = i.width > 0 && t.width > 0 ? px(gap) : 0
        return CGSize(width: ceil(i.width + g + t.width + px(padding) * 2), height: px(32))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let i = icon.image?.size ?? .zero
        let hasText = !(label.text ?? "").isEmpty
        let g = i.width > 0 && hasText ? px(gap) : 0
        let room = max(0, bounds.width - i.width - g - (hasText ? px(padding) * 2 : 0))
        let t = hasText ? min(room, ceil(label.sizeThatFits(bounds.size).width)) : 0
        let total = i.width + g + t
        let x = centered ? (bounds.width - total) / 2 : px(padding)
        icon.frame = CGRect(x: x, y: (bounds.height - i.height) / 2, width: i.width, height: i.height)
        label.frame = CGRect(x: x + i.width + g, y: 0, width: t, height: bounds.height)
    }

    func pointer(_ e: PointerEvent) {
        guard isEnabled else { return }
        let inside = bounds.contains(e.local(in: self))
        switch e.phase {
        case .move: hovering = inside
        case .exit: hovering = false; pressing = false
        case .down: if e.button == .left { pressing = true }
        case .up:
            let was = pressing
            pressing = false
            guard inside else { return }
            switch e.button {
            case .left: if was { onClick?() }
            case .right: onRightClick?(e.location)
            case .middle: onMiddleClick?()
            }
        case .scroll: break
        }
    }

    func cursor(at local: CGPoint) -> CursorKind { .arrow }
}

/// Single-line text field. UIKit's own would put a keyboard and caret on a screen nobody can touch.
final class DeskTextField: UIView, PointerTarget, KeyTarget {
    var text = "" { didSet { if text != oldValue { caret = min(caret, text.count); anchor = min(anchor, text.count); refresh() } } }
    var placeholder = "" { didSet { refresh() } }
    var secure = false
    var selectAllOnFocus = false
    var onChange: ((String) -> Void)?
    var onSubmit: ((String) -> Void)?
    var onCancel: (() -> Void)?
    var onOtherKey: ((KeyStroke) -> Bool)?
    private(set) var hasKeys = false

    private let clip = UIView()
    private let label = UILabel()
    private let caretView = UIView()
    private let highlight = UIView()
    private var caret = 0
    private var anchor = 0
    private var scrollX: CGFloat = 0
    var wantsKeyboard: Bool { true }
    func findCaret(_ found: @escaping (CGRect?) -> Void) { found(convert(bounds, to: DesktopView.shared)) }

    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.borderWidth = 1
        clip.clipsToBounds = true
        clip.isUserInteractionEnabled = false
        addSubview(clip)
        clip.addSubview(highlight)
        clip.addSubview(label)
        clip.addSubview(caretView)
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }

    private var shown: String { secure ? String(repeating: "•", count: text.count) : text }
    private var selection: Range<Int> { min(caret, anchor)..<max(caret, anchor) }

    func setText(_ t: String) {
        text = t
        caret = t.count
        anchor = caret
        refresh()
    }
    func selectAll() { anchor = 0; caret = text.count; refresh() }

    func focus() { DesktopView.shared.setKeyTarget(self) }

    func focusChanged(_ on: Bool) {
        hasKeys = on
        if on, selectAllOnFocus { selectAll() }
        if !on { anchor = caret }
        caretView.layer.removeAllAnimations()
        if on {
            let blink = CAKeyframeAnimation(keyPath: "opacity")
            blink.values = [1, 1, 0, 0]
            blink.keyTimes = [0, 0.5, 0.55, 1]
            blink.duration = 1.1
            blink.repeatCount = .infinity
            caretView.layer.add(blink, forKey: "blink")
        }
        refresh()
    }

    private func width(_ n: Int) -> CGFloat {
        (String(shown.prefix(n)) as NSString).size(withAttributes: [.font: label.font as Any]).width
    }

    func refresh() {
        layer.cornerRadius = px(7)
        label.font = Theme.font(14)
        backgroundColor = Theme.field
        layer.borderColor = (hasKeys ? Theme.accent : Theme.line).cgColor
        let empty = text.isEmpty
        label.text = empty ? placeholder : shown
        label.textColor = empty ? Theme.subtext : Theme.text
        caretView.backgroundColor = Theme.accent
        highlight.backgroundColor = Theme.accent.withAlphaComponent(0.35)
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        clip.frame = bounds.insetBy(dx: px(10), dy: 0)
        let x = width(caret), w = clip.bounds.width, total = width(text.count)
        if !hasKeys { scrollX = 0 } else {
            if x - scrollX > w - 2 { scrollX = x - w + 2 }
            if x < scrollX { scrollX = x }
            scrollX = max(0, min(scrollX, max(0, total + 2 - w)))
        }
        let lw = max(ceil(label.sizeThatFits(CGSize(width: 1e5, height: 100)).width), 1)
        label.lineBreakMode = hasKeys ? .byClipping : .byTruncatingTail
        label.frame = CGRect(x: -scrollX, y: 0, width: hasKeys ? lw : min(lw, w), height: bounds.height)
        let h = px(18)
        caretView.frame = CGRect(x: x - scrollX, y: (bounds.height - h) / 2, width: max(1.5, px(1.5)), height: h)
        caretView.isHidden = !hasKeys || !selection.isEmpty
        highlight.isHidden = !hasKeys || selection.isEmpty
        let a = width(selection.lowerBound)
        highlight.frame = CGRect(x: a - scrollX, y: (bounds.height - h) / 2, width: width(selection.upperBound) - a, height: h)
    }

    private func index(at x: CGFloat) -> Int {
        let target = x - clip.frame.minX + scrollX
        var best = 0, dist = CGFloat.infinity
        for i in 0...text.count {
            let d = abs(width(i) - target)
            if d < dist { dist = d; best = i } else { break }
        }
        return best
    }

    func pointer(_ e: PointerEvent) {
        let p = e.local(in: self)
        switch e.phase {
        case .down where e.button == .left:
            let was = hasKeys
            focus()
            if !was && selectAllOnFocus { return }
            if e.clicks >= 2 { selectAll(); return }
            caret = index(at: p.x)
            if !e.mods.contains(.shift) { anchor = caret }
            refresh()
        case .move where e.pressed && hasKeys:
            caret = index(at: p.x)
            refresh()
        case .up where e.button == .right:
            focus()
            DesktopView.shared.showMenu([
                DeskMenuItem("Cut", "scissors", enabled: !selection.isEmpty && !secure) { [weak self] in _ = self?.handleKey(.named("x", .ctrl)) },
                DeskMenuItem("Copy", "doc.on.doc", enabled: !selection.isEmpty && !secure) { [weak self] in _ = self?.handleKey(.named("c", .ctrl)) },
                DeskMenuItem("Paste", "clipboard") { [weak self] in _ = self?.handleKey(.named("v", .ctrl)) },
                DeskMenuItem("Select all", "selection.pin.in.out") { [weak self] in self?.selectAll() },
            ], at: e.location)
        default: break
        }
    }

    func cursor(at local: CGPoint) -> CursorKind { .text }

    private func replace(_ range: Range<Int>, _ s: String) {
        var chars = Array(text)
        chars.replaceSubrange(range, with: Array(s))
        let at = range.lowerBound + s.count
        text = String(chars)
        caret = min(at, text.count)
        anchor = caret
        refresh()
        onChange?(text)
    }

    func handleKey(_ k: KeyStroke) -> Bool {
        if k.mods.command {
            let picked = String(Array(text)[selection])
            switch k.key.lowercased() {
            case "a": selectAll(); return true
            case "c": if !picked.isEmpty, !secure { UIPasteboard.general.string = picked }; return true
            case "x": if !picked.isEmpty, !secure { UIPasteboard.general.string = picked; replace(selection, "") }; return true
            case "v":
                if let s = UIPasteboard.general.string { replace(selection, s.replacingOccurrences(of: "\n", with: " ")) }
                return true
            case "backspace": replace(0..<caret, ""); return true
            default: return onOtherKey?(k) ?? false
            }
        }
        let shift = k.mods.contains(.shift)
        switch k.key {
        case "Enter": onSubmit?(text); return true
        case "Escape": onCancel?(); return onCancel != nil
        case "Backspace":
            if !selection.isEmpty { replace(selection, "") } else if caret > 0 { replace(caret - 1..<caret, "") }
            return true
        case "Delete":
            if !selection.isEmpty { replace(selection, "") } else if caret < text.count { replace(caret..<caret + 1, "") }
            return true
        case "ArrowLeft": move(!shift && !selection.isEmpty ? selection.lowerBound : caret - 1, shift); return true
        case "ArrowRight": move(!shift && !selection.isEmpty ? selection.upperBound : caret + 1, shift); return true
        case "Home": move(0, shift); return true
        case "End": move(text.count, shift); return true
        default:
            if onOtherKey?(k) == true { return true }
            guard let t = k.text, !k.mods.contains(.alt) || t.count == 1 else { return false }
            replace(selection, t)
            return true
        }
    }

    private func move(_ to: Int, _ extend: Bool) {
        caret = min(max(to, 0), text.count)
        if !extend { anchor = caret }
        refresh()
    }
}

struct DeskMenuItem {
    var title: String
    var symbol: String?
    var enabled = true
    var checked = false
    var action: () -> Void
    var isSeparator = false

    init(_ title: String, _ symbol: String? = nil, enabled: Bool = true, checked: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.enabled = enabled
        self.checked = checked
        self.action = action
    }
    static var separator: DeskMenuItem {
        var i = DeskMenuItem("", action: {})
        i.isSeparator = true
        return i
    }
}

/// Context menus and dropdown lists. Covers the desktop so a click anywhere else closes it.
final class DeskMenu: UIView, PointerTarget, KeyTarget {
    private let panel = UIView()
    private let scroller = UIView()
    private var rows: [(DeskButton, DeskMenuItem)] = []
    private var contentHeight: CGFloat = 0
    private var offset: CGFloat = 0
    private var selected = -1
    var onClose: (() -> Void)?
    var wantsKeyboard: Bool { false }

    init(items: [DeskMenuItem], at p: CGPoint, minWidth: CGFloat, in bounds: CGRect) {
        super.init(frame: bounds)
        panel.backgroundColor = Theme.panel
        panel.layer.cornerRadius = px(9)
        panel.layer.borderWidth = 1
        panel.layer.borderColor = Theme.line.cgColor
        panel.layer.shadowOpacity = 0.35
        panel.layer.shadowRadius = px(14)
        panel.layer.shadowOffset = CGSize(width: 0, height: px(6))
        scroller.clipsToBounds = true
        addSubview(panel)
        panel.addSubview(scroller)

        let anySymbol = items.contains { $0.symbol != nil || $0.checked }
        var width = max(minWidth, px(180))
        for i in items where !i.isSeparator {
            let w = (i.title as NSString).size(withAttributes: [.font: Theme.font(13)]).width
            width = max(width, min(w + px(anySymbol ? 64 : 40), px(420)))
        }
        var y: CGFloat = 0
        for i in items {
            if i.isSeparator {
                let l = UIView(frame: CGRect(x: px(8), y: y + px(4), width: width - px(16), height: 1))
                l.backgroundColor = Theme.line
                scroller.addSubview(l)
                y += px(9)
                continue
            }
            let b = DeskButton(symbol: i.checked ? "checkmark" : i.symbol ?? (anySymbol ? "circle.fill" : nil), title: i.title, size: 13)
            if anySymbol, i.symbol == nil, !i.checked { b.icon.alpha = 0 }
            b.centered = false
            b.isEnabled = i.enabled
            b.frame = CGRect(x: 0, y: y, width: width, height: px(30))
            b.onClick = { [weak self] in
                self?.close()
                i.action()
            }
            scroller.addSubview(b)
            rows.append((b, i))
            y += px(30)
        }
        contentHeight = y
        let pad = px(5)
        let h = min(y + pad * 2, bounds.height - px(24))
        let w = width + pad * 2
        var o = p
        if o.x + w > bounds.width - px(6) { o.x = max(px(6), bounds.width - w - px(6)) }
        if o.y + h > bounds.height - px(6) { o.y = p.y - h > px(6) ? p.y - h : max(px(6), bounds.height - h - px(6)) }
        panel.frame = CGRect(origin: o, size: CGSize(width: w, height: h))
        panel.layer.shadowPath = UIBezierPath(roundedRect: panel.bounds, cornerRadius: panel.layer.cornerRadius).cgPath
        scroller.frame = panel.bounds.insetBy(dx: pad, dy: pad)
    }
    required init?(coder: NSCoder) { fatalError() }

    func focusChanged(_ focused: Bool) {}

    func arrive() {
        panel.alpha = 0
        if !Motion.reduced { panel.transform = CGAffineTransform(translationX: 0, y: -px(6)).scaledBy(x: 0.97, y: 0.97) }
        Motion.spring(0.2) { self.panel.alpha = 1; self.panel.transform = .identity }
    }

    func close() {
        guard superview != nil else { return }
        removeFromSuperview()
        onClose?()
    }

    func pointer(_ e: PointerEvent) {
        let inside = panel.frame.contains(e.local(in: self))
        if e.phase == .down, !inside { close() }
        if e.phase == .scroll { scroll(e.delta.dy) }
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard let v = super.hitTest(point, with: event) else { return nil }
        return v is DeskButton ? v : self
    }

    private func scroll(_ dy: CGFloat) {
        offset = min(max(0, offset + dy), max(0, contentHeight - scroller.bounds.height))
        scroller.bounds.origin.y = offset
    }

    func handleKey(_ k: KeyStroke) -> Bool {
        switch k.key {
        case "Escape": close()
        case "ArrowDown": step(1)
        case "ArrowUp": step(-1)
        case "Enter": if rows.indices.contains(selected) { rows[selected].0.onClick?() }
        default: break
        }
        return true
    }

    private func step(_ d: Int) {
        guard rows.contains(where: { $0.1.enabled }) else { return }
        if rows.indices.contains(selected) { rows[selected].0.isOn = false }
        repeat { selected = (selected + d + rows.count + (selected < 0 && d < 0 ? 1 : 0)) % rows.count } while !rows[selected].1.enabled
        let r = rows[selected].0
        r.isOn = true
        if r.frame.maxY > offset + scroller.bounds.height { scroll(r.frame.maxY - offset - scroller.bounds.height) }
        if r.frame.minY < offset { scroll(r.frame.minY - offset) }
    }
}

/// Modal question on the desktop.
final class DeskDialog: UIView, PointerTarget, KeyTarget {
    private let panel = UIView()
    private let titleLabel = UILabel()
    private let body = UILabel()
    private var buttons: [DeskButton] = []
    private(set) var field: DeskTextField?
    private let onDone: (Int, String) -> Void
    private var finished = false
    private let cancelIndex: Int
    var wantsKeyboard: Bool { false }

    /// The last button is the main one. Escape picks the first.
    init(title: String, message: String, buttons names: [String], input: String?, placeholder: String, secure: Bool,
         in bounds: CGRect, onDone: @escaping (Int, String) -> Void) {
        self.onDone = onDone
        cancelIndex = 0
        super.init(frame: bounds)
        backgroundColor = UIColor(white: 0, alpha: 0.35)
        panel.backgroundColor = Theme.panel
        panel.layer.cornerRadius = px(12)
        panel.layer.borderWidth = 1
        panel.layer.borderColor = Theme.line.cgColor
        addSubview(panel)

        let w = px(420), pad = px(20)
        titleLabel.text = title
        titleLabel.font = Theme.font(16, .semibold)
        titleLabel.textColor = Theme.text
        titleLabel.numberOfLines = 2
        body.text = message
        body.font = Theme.font(13.5)
        body.textColor = Theme.subtext
        body.numberOfLines = 12
        var y = pad
        for l in [titleLabel, body] where !(l.text ?? "").isEmpty {
            let h = ceil(l.sizeThatFits(CGSize(width: w - pad * 2, height: px(300))).height)
            l.frame = CGRect(x: pad, y: y, width: w - pad * 2, height: h)
            panel.addSubview(l)
            y += h + px(10)
        }
        if let input {
            let f = DeskTextField(frame: CGRect(x: pad, y: y, width: w - pad * 2, height: px(36)))
            f.secure = secure
            f.placeholder = placeholder
            f.setText(input)
            f.onSubmit = { [weak self] _ in self?.finish(names.count - 1) }
            f.onCancel = { [weak self] in self?.finish(0) }
            panel.addSubview(f)
            field = f
            y += px(46)
        }
        y += px(8)
        var x = w - pad
        for (i, n) in names.enumerated().reversed() {
            let b = DeskButton(title: n, size: 13.5) { [weak self] in self?.finish(i) }
            b.filled = i == names.count - 1
            b.padding = 16
            if !b.filled { b.layer.borderWidth = 1; b.layer.borderColor = Theme.line.cgColor }
            let bw = max(b.sizeThatFits(CGSize(width: w, height: 40)).width, px(84))
            x -= bw
            b.frame = CGRect(x: x, y: y, width: bw, height: px(34))
            x -= px(8)
            panel.addSubview(b)
            buttons.append(b)
        }
        y += px(34) + pad
        panel.frame = CGRect(x: (bounds.width - w) / 2, y: max(px(10), (bounds.height - y) * 0.4), width: w, height: y)
    }
    required init?(coder: NSCoder) { fatalError() }

    func focusChanged(_ focused: Bool) {}

    func finish(_ i: Int) {
        guard !finished else { return }
        finished = true
        let t = field?.text ?? ""
        removeFromSuperview()
        DesktopView.shared.dialogClosed()
        onDone(i, t)
    }

    func pointer(_ e: PointerEvent) {}

    func handleKey(_ k: KeyStroke) -> Bool {
        if k.key == "Escape" { finish(cancelIndex) }
        if k.key == "Enter" { finish(buttons.count - 1) }
        return true
    }
}
