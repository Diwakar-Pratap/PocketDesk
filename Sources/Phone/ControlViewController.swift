import UIKit
import GameController

/// Holds the desktop and fits it to whatever space it is given.
final class DesktopHostView: UIView {
    /// Nil uses the view's own size, for a real monitor.
    var logical: CGSize?
    /// The phone's own screen, used with the fingers: things are drawn at about two thirds, so that a window has room and can still be read.
    var fingers = false

    func take() {
        let d = DesktopView.shared
        if d.superview !== self { addSubview(d) }
        setNeedsLayout()
        layoutIfNeeded()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let d = DesktopView.shared
        guard d.superview === self, bounds.width > 1, bounds.height > 1 else { return }
        let small = min(1, bounds.height / 600)
        let size = fingers ? CGSize(width: (bounds.width / small).rounded(), height: (bounds.height / small).rounded()) : logical ?? bounds.size
        // A 4K monitor reports 2160 points; at that size 1x controls would be tiny.
        d.transform = .identity
        d.resize(to: size, autoScale: logical == nil && !fingers ? max(1, size.height / 1080) : 1)
        let k = min(bounds.width / size.width, bounds.height / size.height)
        d.transform = CGAffineTransform(scaleX: k, y: k)
        d.center = CGPoint(x: bounds.midX, y: bounds.midY)
    }
}

/// What the phone shows. With a monitor that is the trackpad and nothing else. Without one there is also a small live desktop, which can
/// fill the whole screen.
final class ControlViewController: UIViewController {
    private let status = UILabel()
    private let detail = UILabel()
    private let dot = UIView()
    private let preview = DesktopHostView()
    private let pad = TrackpadView()
    private let hint = UILabel()
    private let keys = KeyCaptureView()
    private let bar = UIStackView()
    private let accessory = KeyRow()
    /// Where the space above the keyboard and its row of keys ends.
    private let floor = UILayoutGuide()
    private var floorDrop: NSLayoutConstraint!
    private var keyboardButton: UIButton!
    private let enlarge = UIButton()
    private var enlargeButton: UIButton!
    private(set) var full = FullScreenView()
    private(set) var isFull = false
    private var displayRegistration: AnyObject?
    /// The trackpad's constraints without a monitor and with one.
    private var part: [NSLayoutConstraint] = [], whole: [NSLayoutConstraint] = []
    private let shade = Shade()
    private var lastTouch: TimeInterval = 0

    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }
    override var prefersStatusBarHidden: Bool { shade.isDark || isFull || Displays.shared.connected }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
    override var prefersPointerLocked: Bool { true }
    /// Sideways, the small desktop shown without a monitor would leave no room for the trackpad.
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        UIDevice.current.userInterfaceIdiom == .pad ? .all : isFull ? .landscape : Displays.shared.connected ? .allButUpsideDown : .portrait
    }
    /// The first swipe from an edge belongs to the trackpad, not to iOS.
    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge { .all }

    override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .dark
        view.backgroundColor = .black
        PhoneUI.shared.presenter = self
        build()

        accessory.onKey = { [weak self] in self?.keys.send($0) }
        accessory.onMod = { [weak self] in self?.keys.sticky.formSymmetricDifference($0) }
        accessory.onHide = { [weak self] in self?.setKeyboard(false) }
        keys.stickyChanged = { [weak self] in self?.accessory.show($0) }
        view.addSubview(keys)

        let mods: () -> KeyMods = { [weak self] in self.map { $0.keys.sticky.union($0.keys.pointerMods) } ?? [] }
        pad.mods = mods
        full.touch.mods = mods
        full.onLeave = { [weak self] in self?.setFull(false) }
        full.onKeyboard = { [weak self] in self?.toggleKeyboard() }
        DesktopView.shared.onKeyboardToggle = { [weak self] in self?.toggleKeyboard() }
        pad.used = { [weak self] in
            guard let self else { return }
            if !self.keys.sticky.isEmpty { self.keys.sticky = [] }
            self.takeTyping()
            UIView.animate(withDuration: 0.4) { self.hint.alpha = 0 }
        }
        full.touch.used = pad.used
        HardwareMouse.shared.mods = mods
        HardwareMouse.shared.onPress = { [weak self] in
            self?.pad.drop()
            self?.full.touch.drop()
            self?.takeTyping()
        }
        HardwareMouse.shared.onChange = { [weak self] in
            self?.refresh()
            // The on-screen keyboard is needed again once a real one is gone.
            DesktopView.shared.refreshKeyboard()
        }
        HardwareMouse.shared.start()
        DesktopView.shared.onKeyboardWanted = { [weak self] want in
            // With a real keyboard attached the on-screen one would only cover the trackpad.
            self?.setKeyboard(want && GCKeyboard.coalesced == nil)
        }
        DesktopView.shared.onKey = { [weak self] in self?.full.typed() }
        NotificationCenter.default.addObserver(self, selector: #selector(displaysChanged), name: Displays.changed, object: nil)
        Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in MainActor.assumeIsolated {
            self?.updateShade()
            #if DEBUG // The monitor check reads this.
            print("Screens:", UIScreen.screens.map { "\(Int($0.bounds.width))x\(Int($0.bounds.height))" }.joined(separator: " "))
            #endif
        } }
        registerMonitor()
        displaysChanged()
        DesktopView.shared.restoreSession()
        Updates.shared.start()
    }

    /// From iOS 27 an app has to ask for the monitor like this. Earlier versions use Info.plist.
    /// Both calls are public. They are made by name so that Xcode 26, which doesn't know them, can build the app too.
    private func registerMonitor() {
        let make = NSSelectorFromString("externalNonInteractiveSceneAccessoryWithConfiguration:")
        let register = NSSelectorFromString("registerSceneAccessory:")
        guard let type = NSClassFromString("UISceneAccessory") as? NSObject.Type, type.responds(to: make), responds(to: register) else { return }
        let c = UISceneConfiguration(name: nil, sessionRole: .windowExternalDisplayNonInteractive)
        c.delegateClass = MonitorSceneDelegate.self
        guard let accessory = type.perform(make, with: c)?.takeUnretainedValue() else { return }
        displayRegistration = perform(register, with: accessory)?.takeUnretainedValue()
        Displays.shared.stopAsking = { [weak self] in
            guard let self, let r = self.displayRegistration else { return }
            self.displayRegistration = nil
            _ = self.perform(NSSelectorFromString("unregisterSceneAccessory:"), with: r)
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        takeTyping()
        #if DEBUG // The monitor check waits for this.
        print("Phone ready")
        #endif
    }

    /// Something else on the phone, such as a file picker, may have had the keyboard last.
    private func takeTyping() {
        if !keys.isFirstResponder, presentedViewController == nil { keys.becomeFirstResponder() }
    }

    private func build() {
        status.font = .systemFont(ofSize: 17, weight: .semibold)
        status.textColor = .white
        detail.font = .systemFont(ofSize: 13)
        detail.textColor = UIColor(white: 0.62, alpha: 1)
        detail.numberOfLines = 2
        dot.layer.cornerRadius = 4.5
        hint.numberOfLines = 0
        hint.textAlignment = .center
        hint.font = .systemFont(ofSize: 14)
        hint.textColor = UIColor(white: 0.5, alpha: 1)
        hint.isUserInteractionEnabled = false
        preview.logical = CGSize(width: 1600, height: 900)
        preview.layer.cornerRadius = 10
        preview.clipsToBounds = true
        preview.isUserInteractionEnabled = false

        bar.distribution = .fillEqually
        bar.spacing = 8
        let start = tool("square.grid.2x2.fill", "Start") { DesktopView.shared.toggleStart() }
        let all = tool("rectangle.3.group", "Windows") { DesktopView.shared.toggleOverview() }
        let esc = tool("escape", "Escape") { [weak self] in self?.keys.send(.named("Escape")) }
        let right = tool("cursorarrow.click.2", "Right click") { DesktopView.shared.click(.right) }
        keyboardButton = tool("keyboard", "Keyboard") { [weak self] in self?.toggleKeyboard() }
        for b in [start, all, esc, right, keyboardButton!] { bar.addArrangedSubview(b) }

        var wide = UIButton.Configuration.filled()
        wide.image = UIImage(systemName: "arrow.up.left.and.arrow.down.right", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold))
        wide.imagePadding = 6
        wide.attributedTitle = AttributedString("Full screen", attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 14, weight: .semibold)]))
        wide.baseBackgroundColor = Theme.accent
        wide.baseForegroundColor = .white
        wide.cornerStyle = .capsule
        wide.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 13, bottom: 8, trailing: 14)
        enlargeButton = phoneButton(wide) { [weak self] in self?.setFull(true) }
        enlargeButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        enlargeButton.setContentHuggingPriority(.required, for: .horizontal)
        // Touching the small desktop itself does the same.
        enlarge.addAction(UIAction { [weak self] _ in if !HardwareMouse.shared.isClicking { self?.setFull(true) } }, for: .touchUpInside)
        enlarge.accessibilityLabel = "Show the desktop full screen"

        for v in [dot, status, enlargeButton, detail, preview, enlarge, pad, hint, bar] as [UIView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(v)
        }
        shade.pad = pad
        shade.frame = view.bounds
        shade.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(shade)
        full.frame = view.bounds
        full.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(full)
        view.keyboardLayoutGuide.usesBottomSafeArea = false
        // The row belongs to this screen and not to the keyboard. As its inputAccessoryView it would leave a gap behind when the keyboard goes.
        accessory.translatesAutoresizingMaskIntoConstraints = false
        accessory.isHidden = true
        view.addSubview(accessory)
        view.addLayoutGuide(floor)
        floorDrop = floor.topAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor)
        let g = view.safeAreaLayoutGuide
        let barBottom = bar.bottomAnchor.constraint(equalTo: g.bottomAnchor, constant: -8)
        barBottom.priority = .defaultHigh
        NSLayoutConstraint.activate([
            dot.leadingAnchor.constraint(equalTo: g.leadingAnchor, constant: 18),
            dot.centerYAnchor.constraint(equalTo: status.centerYAnchor),
            dot.widthAnchor.constraint(equalToConstant: 9), dot.heightAnchor.constraint(equalToConstant: 9),
            status.leadingAnchor.constraint(equalTo: dot.trailingAnchor, constant: 10),
            status.trailingAnchor.constraint(equalTo: enlargeButton.leadingAnchor, constant: -10),
            status.topAnchor.constraint(equalTo: g.topAnchor, constant: 14),
            enlargeButton.trailingAnchor.constraint(equalTo: g.trailingAnchor, constant: -12),
            enlargeButton.centerYAnchor.constraint(equalTo: status.centerYAnchor),
            detail.leadingAnchor.constraint(equalTo: g.leadingAnchor, constant: 18),
            detail.trailingAnchor.constraint(equalTo: g.trailingAnchor, constant: -16),
            detail.topAnchor.constraint(equalTo: status.bottomAnchor, constant: 9),
            preview.topAnchor.constraint(equalTo: detail.bottomAnchor, constant: 10),
            preview.centerXAnchor.constraint(equalTo: g.centerXAnchor),
            preview.widthAnchor.constraint(lessThanOrEqualTo: g.widthAnchor, constant: -20),
            preview.heightAnchor.constraint(lessThanOrEqualTo: g.heightAnchor, multiplier: 0.52),
            preview.widthAnchor.constraint(equalTo: preview.heightAnchor, multiplier: 16.0 / 9).with(.init(950)),
            preview.widthAnchor.constraint(equalTo: g.widthAnchor, constant: -20).with(.init(800)),
            enlarge.topAnchor.constraint(equalTo: preview.topAnchor), enlarge.bottomAnchor.constraint(equalTo: preview.bottomAnchor),
            enlarge.leadingAnchor.constraint(equalTo: preview.leadingAnchor), enlarge.trailingAnchor.constraint(equalTo: preview.trailingAnchor),
            hint.centerXAnchor.constraint(equalTo: pad.centerXAnchor), hint.centerYAnchor.constraint(equalTo: pad.centerYAnchor),
            hint.widthAnchor.constraint(lessThanOrEqualTo: pad.widthAnchor, constant: -24),
            bar.leadingAnchor.constraint(equalTo: g.leadingAnchor, constant: 10),
            bar.trailingAnchor.constraint(equalTo: g.trailingAnchor, constant: -10),
            bar.heightAnchor.constraint(equalToConstant: 48),
            barBottom,
            floorDrop,
            accessory.leadingAnchor.constraint(equalTo: view.leadingAnchor), accessory.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            accessory.topAnchor.constraint(equalTo: floor.topAnchor), accessory.heightAnchor.constraint(equalToConstant: KeyRow.height),
            bar.bottomAnchor.constraint(lessThanOrEqualTo: floor.topAnchor, constant: -8),
        ])
        part = [pad.topAnchor.constraint(equalTo: preview.bottomAnchor, constant: 10), pad.bottomAnchor.constraint(equalTo: bar.topAnchor, constant: -10),
                pad.leadingAnchor.constraint(equalTo: g.leadingAnchor, constant: 10), pad.trailingAnchor.constraint(equalTo: g.trailingAnchor, constant: -10)]
        whole = [pad.topAnchor.constraint(equalTo: view.topAnchor), pad.bottomAnchor.constraint(equalTo: floor.topAnchor),
                 pad.leadingAnchor.constraint(equalTo: view.leadingAnchor), pad.trailingAnchor.constraint(equalTo: view.trailingAnchor)]
        NSLayoutConstraint.activate(part)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        hint.isHidden = pad.bounds.height < hint.bounds.height + 20
    }

    private func tool(_ symbol: String, _ name: String, _ action: @escaping () -> Void) -> UIButton {
        var c = UIButton.Configuration.filled()
        c.image = UIImage(systemName: symbol) ?? UIImage(systemName: "circle")
        c.baseBackgroundColor = UIColor(white: 0.16, alpha: 1)
        c.baseForegroundColor = .white
        c.cornerStyle = .large
        let b = phoneButton(c, action)
        b.accessibilityLabel = name
        return b
    }

    /// Any touch lights the phone up again.
    func wake() {
        lastTouch = CACurrentMediaTime()
        updateShade()
    }

    /// The phone can't lock while a monitor is connected, so it goes dark when it isn't touched. That saves its battery and screen.
    private func updateShade() {
        let dark = Displays.shared.connected && Prefs.shared.dimPhone && CACurrentMediaTime() - lastTouch > 30
            && !keys.showsKeyboard && presentedViewController == nil
        guard shade.isDark != dark else { return }
        shade.isDark = dark
        setNeedsStatusBarAppearanceUpdate()
    }

    func setKeyboard(_ on: Bool) {
        guard on != keys.showsKeyboard else { return }
        accessory.isHidden = !on
        floorDrop.constant = on ? -KeyRow.height : 0
        full.row = on ? KeyRow.height : 0
        keys.showsKeyboard = on
        updateShade()
        for b in [keyboardButton, full.keyboardButton] { b?.configuration?.baseBackgroundColor = on ? Theme.accent : UIColor(white: 0.16, alpha: 1) }
    }

    private func toggleKeyboard() { setKeyboard(!keys.showsKeyboard) }

    /// The desktop over the whole phone, or back to the small one with the trackpad.
    func setFull(_ want: Bool) {
        let on = want && !Displays.shared.connected
        guard on != isFull else { return }
        isFull = on
        setKeyboard(false)
        pad.drop()
        full.show(on)
        if !on, !Displays.shared.connected { preview.take() }
        setNeedsUpdateOfSupportedInterfaceOrientations()
        setNeedsStatusBarAppearanceUpdate()
        #if DEBUG // The monitor check reads this.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { print("Full screen: \(self.isFull), \(Int(DesktopView.shared.bounds.height)) high") }
        #endif
        if on, !UserDefaults.standard.bool(forKey: "toldAboutTouch") {
            UserDefaults.standard.set(true, forKey: "toldAboutTouch")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { DesktopView.shared.toast("Tap to click, slide to scroll, hold for a menu") }
        }
    }

    @objc private func displaysChanged() {
        let on = Displays.shared.connected
        UIApplication.shared.isIdleTimerDisabled = on
        if on { setFull(false) }
        for v in [dot, status, detail, preview, enlarge, enlargeButton, bar] as [UIView] { v.isHidden = on }
        NSLayoutConstraint.deactivate(on ? part : whole)
        NSLayoutConstraint.activate(on ? whole : part)
        if on != pad.isWhole {
            pad.isWhole = on
            hint.alpha = 1
        }
        DesktopView.shared.taskbar.hasKeyboardButton = on
        if !on, !isFull { preview.take() }
        setNeedsStatusBarAppearanceUpdate()
        setNeedsUpdateOfSupportedInterfaceOrientations()
        wake()
        refresh()
    }

    private func refresh() {
        let on = Displays.shared.connected
        dot.backgroundColor = UIColor(white: 0.4, alpha: 1)
        status.text = "No monitor"
        hint.text = "Slide to move, tap to click\nTwo fingers scroll, two-finger tap right-clicks\nHold, then slide, to drag\nThree fingers up shows all windows"
            + (on ? "\n\nThe keyboard opens when you click where you can type,\nor with its button on the monitor's taskbar.\nKeep PocketDesk open." : "")
        var gear: [String] = []
        if HardwareMouse.shared.connected { gear.append("mouse") }
        if GCKeyboard.coalesced != nil { gear.append("keyboard") }
        let extra = gear.isEmpty ? "" : " Using your \(gear.joined(separator: " and "))."
        detail.text = "Plug in a USB-C display, or use Screen Mirroring to a TV. You can also use the desktop right here.\(extra)"
    }
}

/// Black over the whole phone. The trackpad keeps working underneath; a touch anywhere else only wakes the phone.
private final class Shade: UIView {
    weak var pad: UIView?
    var isDark = false {
        didSet { UIView.animate(withDuration: isDark ? 1.2 : 0.15, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState]) { self.alpha = self.isDark ? 1 : 0 } }
    }

    init() {
        super.init(frame: .zero)
        backgroundColor = .black
        alpha = 0
        isAccessibilityElement = false
    }
    required init?(coder: NSCoder) { fatalError() }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        isDark && !(pad.map { $0.bounds.contains(convert(point, to: $0)) } ?? false)
    }
}

@MainActor func phoneButton(_ c: UIButton.Configuration, _ action: @escaping () -> Void) -> UIButton {
    UIButton(configuration: c, primaryAction: UIAction { _ in if !HardwareMouse.shared.isClicking { action() } })
}

private extension NSLayoutConstraint {
    func with(_ p: UILayoutPriority) -> NSLayoutConstraint { priority = p; return self }
}

/// Keys the iPhone keyboard doesn't have. Ctrl and Alt stay on for the next key.
private final class KeyRow: UIView {
    var onKey: (KeyStroke) -> Void = { _ in }
    var onMod: (KeyMods) -> Void = { _ in }
    var onHide: () -> Void = {}
    private var modButtons: [(KeyMods, UIButton)] = []
    static let height: CGFloat = 46

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 320, height: KeyRow.height))
        backgroundColor = UIColor(white: 0.11, alpha: 1)
        let s = UIStackView()
        s.distribution = .fillEqually
        s.spacing = 5
        s.translatesAutoresizingMaskIntoConstraints = false
        addSubview(s)
        // Sideways, the camera would cover the first or last key.
        NSLayoutConstraint.activate([
            s.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor, constant: 6),
            s.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor, constant: -6),
            s.topAnchor.constraint(equalTo: topAnchor, constant: 5),
            s.heightAnchor.constraint(equalToConstant: 36),
        ])
        s.addArrangedSubview(key("esc") { [weak self] in self?.onKey(.named("Escape")) })
        s.addArrangedSubview(key("tab") { [weak self] in self?.onKey(.named("Tab")) })
        for (m, t) in [(KeyMods.ctrl, "ctrl"), (.alt, "alt")] {
            let b = key(t) { [weak self] in self?.onMod(m) }
            modButtons.append((m, b))
            s.addArrangedSubview(b)
        }
        for (t, k) in [("←", "ArrowLeft"), ("↑", "ArrowUp"), ("↓", "ArrowDown"), ("→", "ArrowRight")] {
            s.addArrangedSubview(key(t) { [weak self] in self?.onKey(.named(k)) })
        }
        let hide = key("") { [weak self] in self?.onHide() }
        hide.configuration?.image = UIImage(systemName: "keyboard.chevron.compact.down")
        hide.accessibilityLabel = "Hide keyboard"
        s.addArrangedSubview(hide)
    }
    required init?(coder: NSCoder) { fatalError() }

    private func key(_ title: String, _ action: @escaping () -> Void) -> UIButton {
        var c = UIButton.Configuration.filled()
        c.attributedTitle = title.isEmpty ? nil : AttributedString(title, attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 14, weight: .medium)]))
        c.baseBackgroundColor = UIColor(white: 0.24, alpha: 1)
        c.baseForegroundColor = .white
        c.contentInsets = .zero
        return phoneButton(c, action)
    }

    func show(_ m: KeyMods) {
        for (k, b) in modButtons { b.configuration?.baseBackgroundColor = m.contains(k) ? Theme.accent : UIColor(white: 0.24, alpha: 1) }
    }
}
