import UIKit
import AVFoundation

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        // Without this, videos on the monitor go silent when the phone's silent switch is on.
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        return true
    }

    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let monitor = session.role != .windowApplication
        let c = UISceneConfiguration(name: monitor ? "Monitor" : "Phone", sessionRole: session.role)
        c.delegateClass = monitor ? MonitorSceneDelegate.self : PhoneSceneDelegate.self
        return c
    }
}

/// Which screen currently shows the desktop.
@MainActor final class Displays {
    static let shared = Displays()
    static let changed = Notification.Name("PocketDesk.displaysChanged")
    /// Connected monitors. The last one shows the desktop.
    private var monitors: [(host: DesktopHostView, screen: UIScreen)] = []
    var connected: Bool { !monitors.isEmpty }
    /// Withdraws the app's own request for a monitor.
    var stopAsking: () -> Void = {}

    func attach(_ h: DesktopHostView, _ screen: UIScreen) {
        let twice = monitors.contains { $0.screen === screen }
        monitors.append((h, screen))
        show()
        // iOS 27 wants apps to ask for the monitor, but still hands it to those built with an older Xcode without being asked.
        // Should both happen, one monitor has two screens, and the one that was asked for goes. That waits until it has connected.
        if twice { DispatchQueue.main.async { self.stopAsking() } }
    }

    func detach(_ h: DesktopHostView) {
        monitors.removeAll { $0.host === h }
        show()
    }

    private func show() {
        monitors.last?.host.take()
        #if DEBUG
        print("Monitors: \(monitors.count)")
        #endif
        NotificationCenter.default.post(name: Displays.changed, object: nil)
    }
}

private final class PhoneWindow: UIWindow {
    var onTouch: () -> Void = {}

    override func sendEvent(_ event: UIEvent) {
        super.sendEvent(event)
        if event.type == .touches, !HardwareMouse.shared.isClicking { onTouch() }
    }
}

final class PhoneSceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let s = scene as? UIWindowScene else { return }
        let w = PhoneWindow(windowScene: s), c = ControlViewController()
        w.onTouch = { [weak c] in c?.wake() }
        w.rootViewController = c
        w.makeKeyAndVisible()
        window = w
    }

    func sceneWillResignActive(_ scene: UIScene) { DesktopView.shared.saveSession() }

    // Asks iOS for the half minute it allows, so that a quick trip to another app, say to confirm a sign-in, is less likely to
    // interrupt a page.
    private var trip = UIBackgroundTaskIdentifier.invalid
    func sceneDidEnterBackground(_ scene: UIScene) {
        endTrip()
        trip = UIApplication.shared.beginBackgroundTask { [weak self] in self?.endTrip() }
    }
    func sceneWillEnterForeground(_ scene: UIScene) { endTrip() }
    private func endTrip() {
        guard trip != .invalid else { return }
        UIApplication.shared.endBackgroundTask(trip)
        trip = .invalid
    }
}

final class MonitorSceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private let host = DesktopHostView()
    private var timer: Timer?
    private var asked = CGSize.zero, tries = 0
    #if DEBUG
    private var said = ""
    #endif

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let s = scene as? UIWindowScene else { return }
        // TVs often crop the edges, which would hide the taskbar.
        s.screen.overscanCompensation = .scale
        useBestSize(of: s.screen)
        let w = UIWindow(windowScene: s)
        let c = UIViewController()
        c.view = host
        host.backgroundColor = .black
        w.rootViewController = c
        // Shown without becoming the key window: typing has to stay with the phone.
        w.isHidden = false
        window = w
        Displays.shared.attach(host, s.screen)
        fit()
        // iOS doesn't reliably say when a monitor changes its size, so this looks.
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.fit() } }
    }

    /// iOS starts a monitor at a common size, not at its best one, and may even call a small fallback size its preferred one.
    private func useBestSize(of screen: UIScreen) {
        var mode = screen.preferredMode
        if (mode?.size.height ?? 0) <= 480 { mode = screen.availableModes.max { $0.size.height < $1.size.height } }
        guard let best = mode, best.size != screen.currentMode?.size else { return }
        if asked != best.size { asked = best.size; tries = 0 }
        guard tries < 3 else { return }
        tries += 1
        screen.currentMode = best
    }

    /// Follows whatever size the monitor ends up at.
    private func fit() {
        guard let w = window, let screen = w.windowScene?.screen else { return }
        #if DEBUG // The monitor check reads this.
        let text: (CGSize?) -> String = { "\(Int($0?.width ?? 0)) × \(Int($0?.height ?? 0))" }
        let now = "\(text(w.frame.size)), screen \(text(screen.bounds.size)) at \(screen.scale), mode \(text(screen.currentMode?.size)), "
            + "preferred \(text(screen.preferredMode?.size)), all \(screen.availableModes.map { text($0.size) })"
        if now != said { said = now; print("Monitor size: \(now)") }
        #endif
        useBestSize(of: screen)
        let full = screen.bounds
        guard w.frame != full else { return }
        w.frame = full
        w.layoutIfNeeded()
        NotificationCenter.default.post(name: Displays.changed, object: nil)
    }

    func sceneDidDisconnect(_ scene: UIScene) {
        timer?.invalidate()
        Displays.shared.detach(host)
        window = nil
    }
}
