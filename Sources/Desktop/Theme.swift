import UIKit

/// Chrome sizes go through px() so text stays sharp at every scale, instead of stretching a finished picture.
@MainActor func px(_ v: CGFloat) -> CGFloat { (v * Theme.scale).rounded() }

enum Theme {
    /// Set from the monitor's height, so a 4K screen at 1x doesn't get tiny controls.
    @MainActor static var autoScale: CGFloat = 1
    @MainActor static var scale: CGFloat { CGFloat(Prefs.shared.uiScale) * autoScale }

    static var dark: Bool { Prefs.shared.dark }
    static var accent: UIColor { UIColor(hex: Prefs.shared.accent) ?? .systemBlue }
    static var text: UIColor { dark ? UIColor(white: 0.95, alpha: 1) : UIColor(white: 0.1, alpha: 1) }
    static var subtext: UIColor { dark ? UIColor(white: 0.68, alpha: 1) : UIColor(white: 0.38, alpha: 1) }
    static var window: UIColor { UIColor(hex: dark ? "#1E2025" : "#F7F8FA")! }
    static var chrome: UIColor { UIColor(hex: dark ? "#2A2D34" : "#E8EAEF")! }
    static var chromeIdle: UIColor { UIColor(hex: dark ? "#24262C" : "#F0F1F4")! }
    static var field: UIColor { UIColor(hex: dark ? "#17191D" : "#FFFFFF")! }
    static var line: UIColor { dark ? UIColor(white: 1, alpha: 0.1) : UIColor(white: 0, alpha: 0.12) }
    static var hover: UIColor { dark ? UIColor(white: 1, alpha: 0.1) : UIColor(white: 0, alpha: 0.07) }
    static var press: UIColor { dark ? UIColor(white: 1, alpha: 0.18) : UIColor(white: 0, alpha: 0.13) }
    static var panel: UIColor { UIColor(hex: dark ? "#25282F" : "#FAFBFC")!.withAlphaComponent(0.97) }
    static var bar: UIColor { UIColor(hex: dark ? "#15171B" : "#EEF0F4")!.withAlphaComponent(0.88) }

    @MainActor static func font(_ size: CGFloat, _ weight: UIFont.Weight = .regular) -> UIFont { .systemFont(ofSize: px(size), weight: weight) }

    static let wallpapers: [[String]] = [
        ["#0B1F3A", "#1F5F8B", "#F0A36B"],
        ["#101820", "#22403A", "#7FB069"],
        ["#2B1B3D", "#7B3F6E", "#F2A07B"],
        ["#0E1116", "#1B222C", "#2C3846"],
        ["#DCE8F2", "#A9C6DC", "#6E9CC0"],
        ["#3A0F12", "#8C2F27", "#E9B872"],
    ]
}

extension UIColor {
    convenience init?(hex: String) {
        let h = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard h.count == 6, let v = UInt32(h, radix: 16) else { return nil }
        self.init(red: CGFloat((v >> 16) & 255) / 255, green: CGFloat((v >> 8) & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
    }

    func mixed(_ other: UIColor, _ t: CGFloat) -> UIColor {
        var (r1, g1, b1, a1): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        var (r2, g2, b2, a2): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        other.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        return UIColor(red: r1 + (r2 - r1) * t, green: g1 + (g2 - g1) * t, blue: b1 + (b2 - b1) * t, alpha: a1)
    }
}

final class WallpaperView: UIView {
    override class var layerClass: AnyClass { CAGradientLayer.self }

    override init(frame: CGRect) {
        super.init(frame: frame)
        reload()
    }
    required init?(coder: NSCoder) { fatalError() }

    func reload() {
        guard let g = layer as? CAGradientLayer else { return }
        let set = Theme.wallpapers[min(max(Prefs.shared.wallpaper, 0), Theme.wallpapers.count - 1)]
        g.colors = set.compactMap { UIColor(hex: $0)?.cgColor }
        g.locations = [0, 0.62, 1]
        g.startPoint = CGPoint(x: 0.2, y: 0)
        g.endPoint = CGPoint(x: 0.8, y: 1)
    }
}
