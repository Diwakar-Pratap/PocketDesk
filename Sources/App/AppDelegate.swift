import UIKit
import AVFoundation

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        // Without this, videos on the monitor go silent when the phone's silent switch is on.
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        try? FileManager.default.removeItem(at: PhoneData.temporaryFolder)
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
    var askAgain: () -> Void = {}
    private var missing = 0
    private var asked = 0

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

    /// Called every few seconds. A monitor that changes its size while it starts goes away for a moment, and iOS doesn't always hand
    /// it back. Then there is a screen without a desktop, so the app asks for it.
    func look() {
        let there = UIScreen.screens.count > 1, front = UIApplication.shared.applicationState == .active
        #if DEBUG
        let now = "\(UIScreen.screens.map { "\(Int($0.bounds.width))x\(Int($0.bounds.height))" }), \(monitors.count) shown, scenes \(UIApplication.shared.connectedScenes.map { "\($0.session.role.rawValue.suffix(24)) \($0.activationState.rawValue)" })"
        if now != said { said = now; print("Scene: screens \(now)") }
        #endif
        guard there, front, monitors.isEmpty else { missing = 0; if !there { asked = 0 }; return }
        missing += 1
        guard missing >= 2, asked < 5 else { return }
        missing = 0
        asked += 1
        askAgain()
        #if DEBUG
        print("Scene: asking for the monitor that is there, \(asked)")
        #endif
        UIApplication.shared.activateSceneSession(for: UISceneSessionActivationRequest(role: .windowExternalDisplayNonInteractive)) { e in
            #if DEBUG
            print("Scene: refused, \(e)")
            #endif
        }
    }
    #if DEBUG
    private var said = ""
    #endif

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
        #if DEBUG
        if let t = event.allTouches?.first, event.type == .touches, t.phase == .began { print("Touch: \(t.location(in: nil)) on \(t.view.map { String(describing: type(of: $0)) } ?? "nothing")") }
        #endif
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
    func sceneWillEnterForeground(_ scene: UIScene) { endTrip(); PhoneApps.refresh() }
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
    #if DEBUG
    private var said = ""
    #endif

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let s = scene as? UIWindowScene else { return }
        // iOS picks the monitor's size, and by default also shrinks the picture for TVs that crop the edges.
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

    /// Follows whatever size the monitor ends up at.
    private func fit() {
        guard let w = window, let screen = w.windowScene?.screen else { return }
        #if DEBUG // The monitor check reads this.
        let text: (CGSize?) -> String = { "\(Int($0?.width ?? 0)) × \(Int($0?.height ?? 0))" }
        let now = "\(text(w.frame.size)), screen \(text(screen.bounds.size)) at \(screen.scale), mode \(text(screen.currentMode?.size)), "
            + "preferred \(text(screen.preferredMode?.size)), all \(screen.availableModes.map { text($0.size) })"
        if now != said { said = now; print("Monitor size: \(now)") }
        #endif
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
