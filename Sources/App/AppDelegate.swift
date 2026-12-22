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
    private weak var host: DesktopHostView?
    var connected: Bool { host != nil }

    func attach(_ h: DesktopHostView) {
        host = h
        h.take()
        NotificationCenter.default.post(name: Displays.changed, object: nil)
    }

    func detach(_ h: DesktopHostView) {
        guard host === h else { return }
        host = nil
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
    private var asked: UIScreenMode?
    #if DEBUG
    private var said = ""
    #endif

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let s = scene as? UIWindowScene else { return }
        // TVs often crop the edges, which would hide the taskbar.
        s.screen.overscanCompensation = .scale
        let w = UIWindow(windowScene: s)
        let c = UIViewController()
        c.view = host
        host.backgroundColor = .black
        w.rootViewController = c
        // Shown without becoming the key window: typing has to stay with the phone.
        w.isHidden = false
        window = w
        Displays.shared.attach(host)
        fit()
        // iOS doesn't reliably say when a monitor changes its size, so this looks.
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.fit() } }
    }

    /// A monitor can start at a small size. This asks for the monitor's own size, and follows whatever it ends up at.
    private func fit() {
        guard let w = window, let screen = w.windowScene?.screen else { return }
        #if DEBUG
        let sizes = screen.availableModes.map { "\(Int($0.size.width))x\(Int($0.size.height))" }.joined(separator: " ")
        let now = "window \(w.frame.size), screen \(screen.bounds.size) at \(screen.scale), mode \(screen.currentMode?.size ?? .zero), "
            + "preferred \(screen.preferredMode?.size ?? .zero), all \(sizes)"
        if now != said { said = now; print("Monitor size: \(now)") }
        #endif
        if let best = screen.preferredMode, best != asked, best.size != screen.currentMode?.size {
            asked = best
            screen.currentMode = best
        }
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
