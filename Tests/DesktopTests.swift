import XCTest
import WebKit
@testable import PocketDesk

/// Drives the real desktop inside the running app, through the same calls the trackpad and keyboard make.
@MainActor class DeskCase: XCTestCase {
    let desk = DesktopView.shared

    override func setUp() async throws {
        continueAfterFailure = false
        desk.reset()
        Prefs.shared.dark = true
        if !DeskCase.warm {
            DeskCase.warm = true
            pane = (desk.open(id: "notes")?.content as? BuiltinContent)?.pane
            try await until("the web engine", 60) { (try? await value("document.readyState")) == "complete" }
            desk.reset()
        }
        try await pause(0.05)
    }
    override func tearDown() async throws { desk.reset() }

    /// Starting the web engine for the first time can take a slow Mac over a minute, which says nothing about the app.
    private static var warm = false

    func pause(_ s: Double) async throws { try await Task.sleep(nanoseconds: UInt64(s * 1e9)) }

    private let patience = Double(ProcessInfo.processInfo.environment["PATIENCE"] ?? "") ?? 1

    /// A time limit for asking again and again. GitHub's Macs sometimes stand still for many seconds, so one round counts as half a
    /// second at most. Otherwise the time could be up when the first, outdated answer arrives.
    struct Wait {
        private var left: Double, last = Date()
        init(_ seconds: Double) { left = seconds }
        mutating func goesOn() -> Bool {
            let now = Date()
            left -= min(now.timeIntervalSince(last), 0.5)
            last = now
            return left > 0
        }
    }

    func until(_ what: String, _ seconds: Double = 8, _ test: () async throws -> Bool) async throws {
        var wait = Wait(seconds * patience)
        while wait.goesOn() {
            if try await test() { return }
            try await pause(0.05)
        }
        XCTFail("Timed out waiting for: \(what)")
    }

    func click(_ p: CGPoint, _ b: PointerButton = .left, times: Int = 1, mods: KeyMods = []) {
        desk.movePointer(to: p, mods: mods)
        for _ in 0..<times { desk.click(b, mods: mods) }
    }

    func drag(_ a: CGPoint, _ b: CGPoint, steps: Int = 8) async throws {
        desk.movePointer(to: a)
        desk.button(.left, down: true)
        for i in 1...steps {
            let k = CGFloat(i) / CGFloat(steps)
            desk.movePointer(to: CGPoint(x: a.x + (b.x - a.x) * k, y: a.y + (b.y - a.y) * k))
            try await pause(0.02)
        }
        desk.button(.left, down: false)
    }

    func type(_ s: String) { for c in s { desk.key(.typed(String(c))) } }

    // MARK: Web pages

    var pane: WebPane!

    func js(_ s: String) async throws -> Any? {
        try await withCheckedThrowingContinuation { (k: CheckedContinuation<Any?, Error>) in
            pane.web.evaluateJavaScript(s, in: nil, in: .page) { r in
                switch r {
                case .success(let v): k.resume(returning: v)
                case .failure(let e): k.resume(throwing: e)
                }
            }
        }
    }

    func value(_ s: String) async throws -> String { try await js("String(\(s))") as? String ?? "nil" }

    func check(_ expr: String, _ want: String, _ why: String = "", line: UInt = #line) async throws {
        let got = try await value(expr)
        XCTAssertEqual(got, want, why, line: line)
    }

    func at(_ selector: String, _ fx: Double = 0.5, _ fy: Double = 0.5) async throws -> CGPoint {
        let s = try await value("(()=>{const r=document.querySelector('\(selector)').getBoundingClientRect(),v=visualViewport;return [(r.left+r.width*\(fx)-v.offsetLeft)/v.width,(r.top+r.height*\(fy)-v.offsetTop)/v.height].join()})()")
        let n = s.split(separator: ",").compactMap { Double($0) }
        XCTAssertEqual(n.count, 2, s)
        return pane.convert(CGPoint(x: n[0] * pane.bounds.width, y: n[1] * pane.bounds.height), to: desk)
    }

    func settle(_ want: String, _ expr: String, line: UInt = #line) async throws {
        var wait = Wait(5 * patience)
        var got = ""
        while wait.goesOn() {
            got = try await value(expr)
            if got == want { return }
            try await pause(0.05)
        }
        let focus = try await value("document.activeElement && document.activeElement.localName + '#' + document.activeElement.id")
        XCTFail("\(expr) should become \"\(want)\" but stays \"\(got)\". Focus is on \(focus).", line: line)
    }

    func shot(_ name: String, of view: UIView? = nil) async throws {
        try await pause(0.6)
        let f = UIGraphicsImageRendererFormat(), v = view ?? desk
        f.scale = view == nil ? 1 : 2
        let img = UIGraphicsImageRenderer(size: v.bounds.size, format: f).image { _ in
            v.drawHierarchy(in: v.bounds, afterScreenUpdates: true)
        }
        let a = XCTAttachment(image: img)
        a.name = name
        a.lifetime = .keepAlways
        add(a)
        if let dir = ProcessInfo.processInfo.environment["SHOTS_DIR"] {
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try img.pngData()?.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
        }
    }
}

final class WindowTests: DeskCase {
    func testOpenMoveSnapAndClose() async throws {
        let w = try XCTUnwrap(desk.open(id: "calculator"))
        try await pause(0.3)
        let start = w.frame
        try await drag(CGPoint(x: start.midX, y: start.minY + 18), CGPoint(x: start.midX + 150, y: start.minY + 78))
        XCTAssertEqual(w.frame.minX, start.minX + 150, accuracy: 1)
        XCTAssertEqual(w.frame.minY, start.minY + 60, accuracy: 1)

        try await drag(CGPoint(x: w.frame.midX, y: w.frame.minY + 18), CGPoint(x: 0, y: 400))
        try await pause(0.3)
        XCTAssertEqual(w.state, .left)
        XCTAssertEqual(w.frame, CGRect(x: 0, y: 0, width: 800, height: desk.workArea.height))

        try await drag(CGPoint(x: 400, y: 18), CGPoint(x: 700, y: 300))
        XCTAssertEqual(w.state, .normal)
        XCTAssertEqual(w.frame.size, start.size)
        XCTAssertTrue(w.frame.contains(desk.pointerLocation), "the window should still be under the pointer")

        desk.click(times2: true)
        try await pause(0.3)
        XCTAssertEqual(w.state, .max)
        desk.key(.named("F4", .alt))
        try await pause(0.3)
        XCTAssertTrue(desk.windows.isEmpty)
    }

    func testResizeFromCornerKeepsTheOppositeCorner() async throws {
        let w = try XCTUnwrap(desk.open(id: "notes"))
        try await pause(0.3)
        let f = w.frame
        try await drag(CGPoint(x: f.minX + 2, y: f.minY + 2), CGPoint(x: f.minX + 62, y: f.minY + 42))
        XCTAssertEqual(w.frame.maxX, f.maxX, accuracy: 1)
        XCTAssertEqual(w.frame.maxY, f.maxY, accuracy: 1)
        XCTAssertEqual(w.frame.width, f.width - 60, accuracy: 1)
        try await drag(CGPoint(x: w.frame.maxX - 2, y: w.frame.maxY - 2), CGPoint(x: w.frame.minX, y: w.frame.minY))
        XCTAssertGreaterThanOrEqual(w.frame.width, 300)
        XCTAssertGreaterThanOrEqual(w.frame.height, 220)
    }

    func testWindowOrderAndAltTab() async throws {
        let a = try XCTUnwrap(desk.open(id: "calculator")), b = try XCTUnwrap(desk.open(id: "notes")), c = try XCTUnwrap(desk.open(id: "files"))
        XCTAssertTrue(desk.active === c)
        desk.key(.named("Tab", .alt)); XCTAssertTrue(desk.active === b)
        desk.key(.named("Tab", .alt)); XCTAssertTrue(desk.active === a)
        desk.key(.named("Tab", .alt)); XCTAssertTrue(desk.active === c)
        XCTAssertTrue(desk.open(id: "notes") === b, "opening an app that is running should bring it back")
        XCTAssertEqual(desk.windows.count, 3)
        desk.minimize(b)
        XCTAssertTrue(b.isMinimized)
        XCTAssertFalse(desk.active === b)
        desk.showDesktop()
        XCTAssertNil(desk.active)
        desk.showDesktop()
        XCTAssertNotNil(desk.active)
    }

    func testStartMenuSearchOpensAnApp() async throws {
        desk.key(.named("Escape", .ctrl))
        XCTAssertNotNil(desk.startMenu)
        try await pause(0.3)
        try await shot("start-menu")
        type("calc")
        desk.key(.named("Enter"))
        XCTAssertNil(desk.startMenu)
        XCTAssertEqual(desk.active?.app.id, "calculator")
    }

    func testChangingMonitorsKeepsWindowsReachable() async throws {
        let w = try XCTUnwrap(desk.open(id: "notes"))
        w.normalFrame.origin = CGPoint(x: 1450, y: 780)
        w.applyState()
        let host = try XCTUnwrap(desk.superview as? DesktopHostView)
        defer { host.logical = CGSize(width: 1600, height: 900); host.setNeedsLayout(); host.layoutIfNeeded() }
        for size in [CGSize(width: 1280, height: 720), CGSize(width: 3440, height: 1440), CGSize(width: 1024, height: 768)] {
            host.logical = size
            host.setNeedsLayout()
            host.layoutIfNeeded()
            XCTAssertEqual(desk.bounds.size, size)
            let seen = w.frame.intersection(desk.workArea)
            XCTAssertGreaterThan(seen.width, 60)
            XCTAssertGreaterThan(seen.height, 20)
            XCTAssertTrue(desk.bounds.contains(desk.pointerLocation))
        }
    }

    /// iOS 27 can hand over one monitor twice: on its own, and because the app asked.
    func testAMonitorOfferedTwiceShowsOneDesktop() async throws {
        let displays = Displays.shared, asking = displays.stopAsking
        let first = DesktopHostView(frame: CGRect(x: 0, y: 0, width: 1920, height: 1080)), second = DesktopHostView(frame: first.frame)
        var stopped = 0
        displays.stopAsking = { stopped += 1 }
        defer { displays.stopAsking = asking }
        displays.attach(first, .main)
        XCTAssertTrue(desk.superview === first)
        XCTAssertEqual(stopped, 0)
        displays.attach(second, .main)
        try await until("the app to stop asking") { stopped == 1 }
        displays.detach(second)
        XCTAssertTrue(desk.superview === first, "The desktop has to move to the screen that stays")
        XCTAssertTrue(displays.connected)
        displays.detach(first)
        XCTAssertFalse(displays.connected)
        try await until("the desktop on the phone") { desk.bounds.size == CGSize(width: 1600, height: 900) }
    }

    func testDoubleClickingAnIconOpensIt() async throws {
        func find(_ v: UIView) -> DesktopIcon? { (v as? DesktopIcon).flatMap { $0.app.id == "contacts" ? $0 : nil } ?? v.subviews.lazy.compactMap(find).first }
        let icon = try XCTUnwrap(find(desk)), p = icon.convert(CGPoint(x: icon.bounds.midX, y: icon.bounds.midY), to: desk)
        click(p)
        XCTAssertTrue(icon.selected)
        XCTAssertTrue(desk.windows.isEmpty)
        try await pause(0.6)
        click(p, times: 2)
        XCTAssertEqual(desk.active?.app.id, "contacts")
        click(p, .right)
        try await until("the icon's menu") { desk.subviews.contains { $0.subviews.contains { $0 is DeskMenu } } }
    }

    func testMinimiseRestoreAndOverview() async throws {
        let w = try XCTUnwrap(desk.open(id: "calculator")), other = try XCTUnwrap(desk.open(id: "notes"))
        pane = (other.content as? BuiltinContent)?.pane
        try await until("Notes to be drawn", 20) { try await value("document.readyState") == "complete" }
        try await pause(1.5)
        let f = w.frame
        desk.minimize(w)
        try await pause(0.5)
        XCTAssertTrue(w.isHidden)
        desk.activate(w)
        try await pause(0.6)
        XCTAssertFalse(w.isHidden)
        XCTAssertEqual(w.frame, f)
        desk.toggleOverview()
        try await pause(0.6)
        try await shot("overview")
        XCTAssertNotEqual(w.transform, .identity, "windows should shrink into their places")
        desk.toast("A message must not disturb them")
        try await pause(0.2)
        XCTAssertNotEqual(w.transform, .identity)
        let tile = try XCTUnwrap(desk.subviews.compactMap { $0 as? OverviewView }.first?.subviews.first)
        desk.movePointer(to: CGPoint(x: tile.frame.midX, y: tile.frame.midY))
        desk.click()
        try await pause(0.8)
        XCTAssertTrue(desk.active === w, "the first tile is the window in front")
        XCTAssertEqual(w.frame, f)
        XCTAssertEqual(other.transform, .identity)
        XCTAssertFalse(desk.subviews.contains { $0 is OverviewView })
    }

    /// Apple's Maps and Messages are on every simulated iPhone.
    func testAppsOnThePhoneAreListed() async throws {
        PhoneApps.refresh()
        let names = PhoneApps.installed.map(\.name)
        XCTAssertTrue(names.contains("Maps"), "found \(names)")
        XCTAssertFalse(names.contains("Netflix"))
        desk.toggleStart()
        try await shot("start-menu")
        desk.closeStart()
    }

    func testDialogGetsTheKeyboardAndGivesItBack() async throws {
        desk.open(id: "browser")
        try await pause(0.2)
        type("abc")
        var answer: (Int, String)?
        desk.dialog("Name", buttons: ["Cancel", "OK"], input: "old") { answer = ($0, $1) }
        type("new")
        desk.key(.named("Enter"))
        XCTAssertEqual(answer?.0, 1)
        XCTAssertEqual(answer?.1, "new")
        desk.dialog("Sure?", buttons: ["No", "Yes"]) { i, _ in answer = (i, "") }
        desk.key(.named("Escape"))
        XCTAssertEqual(answer?.0, 0)
    }
}

/// Real WebKit pages, driven only through the desktop pointer and keyboard.
/// What the phone itself shows.
final class PhoneScreenTests: DeskCase {
    private var phone: ControlViewController {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.windows.first?.rootViewController as? ControlViewController }.first!
    }
    private func all<T: UIView>(_ type: T.Type, in v: UIView) -> [T] { v.subviews.flatMap { [$0 as? T].compactMap { $0 } + all(type, in: $0) } }
    private func seen(_ v: UIView) -> Bool { sequence(first: v, next: \.superview).allSatisfy { !$0.isHidden && $0.alpha > 0 } }

    func testWithAMonitorThePhoneIsOnlyATrackpad() async throws {
        let pad = try XCTUnwrap(all(TrackpadView.self, in: phone.view).first), keys = try XCTUnwrap(all(KeyCaptureView.self, in: phone.view).first)
        XCTAssertFalse(all(UIButton.self, in: phone.view).filter(seen).isEmpty)
        try await shot("phone-alone", of: phone.view)
        let fullButton = try XCTUnwrap(all(UIButton.self, in: phone.view).filter(seen).first { $0.configuration?.attributedTitle.map { String($0.characters) } == "Full screen" })
        let spot = fullButton.convert(CGPoint(x: fullButton.bounds.midX, y: fullButton.bounds.midY), to: phone.view)
        XCTAssertTrue(phone.view.hitTest(spot, with: nil)?.isDescendant(of: fullButton) == true, "a tap at \(spot) reaches \(String(describing: phone.view.hitTest(spot, with: nil)))")
        let monitor = DesktopHostView(frame: CGRect(x: 0, y: 0, width: 1920, height: 1080))
        Displays.shared.attach(monitor, .main)
        defer { Displays.shared.detach(monitor) }
        try await until("the trackpad to fill the phone") { pad.frame == self.phone.view.bounds }
        XCTAssertEqual(all(UIButton.self, in: phone.view).filter(seen).map { $0.accessibilityLabel ?? "?" }, [])
        XCTAssertTrue(phone.prefersStatusBarHidden)
        try await shot("phone-monitor", of: phone.view)

        // The keyboard is called from the monitor.
        let button = try XCTUnwrap(desk.taskbar.keyboard)
        XCTAssertFalse(button.isHidden)
        click(button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: desk))
        XCTAssertTrue(keys.showsKeyboard)
        try await pause(1)
        try await shot("phone-monitor-keyboard", of: phone.view)
        XCTAssertGreaterThan(pad.frame.height, 150)
        click(button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: desk))
        XCTAssertFalse(keys.showsKeyboard)
        try await until("the whole trackpad again") { pad.frame == self.phone.view.bounds }

        phone.setFull(true)
        XCTAssertFalse(phone.isFull, "the desktop is on the monitor")
        Displays.shared.detach(monitor)
        try await until("the small desktop") { desk.bounds.size == CGSize(width: 1600, height: 900) && desk.window != nil }
        try await until("the smaller trackpad") { pad.frame.height < self.phone.view.bounds.height * 0.7 }
        XCTAssertEqual(desk.taskbar.keyboard?.isHidden, true)
    }

    func testTheDesktopFillsThePhoneAndIsUsedWithFingers() async throws {
        let vc = phone, touch = vc.full.touch, g = touch.gesture
        vc.setFull(true)
        defer { vc.setFull(false) }
        try await until("the phone to turn") { vc.view.bounds.width > vc.view.bounds.height && desk.superview === vc.full.host }
        try await pause(0.5)
        XCTAssertGreaterThan(vc.full.host.frame.width, vc.view.bounds.width * 0.8)
        XCTAssertEqual(vc.full.host.frame.height, vc.view.bounds.height, accuracy: 25)
        XCTAssertEqual(desk.bounds.height, 600, accuracy: 20)
        var time = 0.0, finger = 0
        /// A place on the desktop, as the finger finds it.
        func on(_ p: CGPoint) -> CGPoint { touch.convert(p, from: desk) }
        func middle(_ v: UIView) -> CGPoint { v.convert(CGPoint(x: v.bounds.midX, y: v.bounds.midY), to: desk) }
        func touchAt(_ p: CGPoint, hold: Bool = false, slide: CGVector? = nil) async throws {
            desk.byTouch = true
            time += 2; finger += 1
            g.began(finger, on(p), time)
            if hold { g.held(time + 0.5) }
            if let d = slide {
                for i in 1...12 {
                    g.moved([(finger, CGPoint(x: on(p).x + d.dx * CGFloat(i) / 12, y: on(p).y + d.dy * CGFloat(i) / 12))], time + 0.5 + Double(i) * 0.02)
                    try await pause(0.02)
                }
            }
            g.ended([finger], time + (hold || slide != nil ? 1.2 : 0.1))
            try await pause(0.05)
        }
        for i in all(DesktopIcon.self, in: desk) { XCTAssertTrue(desk.workArea.contains(i.convert(i.bounds, to: desk)), "\(i.app.name) is out of reach") }
        // One tap opens an app.
        try await touchAt(middle(try XCTUnwrap(all(DesktopIcon.self, in: desk).first { $0.app.id == "notes" })))
        let w = try XCTUnwrap(desk.active)
        XCTAssertEqual(w.app.id, "notes")
        pane = (w.content as? BuiltinContent)?.pane
        try await until("the app") { try await value("!!document.querySelector('#text')") == "true" }
        try await pause(0.6)
        XCTAssertTrue(desk.bounds.contains(w.frame))
        try await shot("phone-full", of: vc.view)

        // Sliding on the title bar moves the window, by as much as the finger moved.
        let k = desk.bounds.height / desk.frame.height, before = w.frame
        try await touchAt(CGPoint(x: before.midX, y: before.minY + 18), slide: CGVector(dx: 30, dy: 12))
        XCTAssertEqual(w.frame.minX, before.minX + 30 * k, accuracy: 3)
        XCTAssertEqual(w.frame.minY, before.minY + 12 * k, accuracy: 3)

        // Holding opens the menu, and a tap elsewhere closes it.
        try await touchAt(CGPoint(x: desk.bounds.width - 20, y: 20), hold: true)
        try await until("the desktop's menu") { !all(DeskMenu.self, in: desk).isEmpty }
        try await touchAt(CGPoint(x: desk.bounds.width - 20, y: desk.workArea.maxY - 20))
        try await until("the menu to close") { all(DeskMenu.self, in: desk).isEmpty }

        // Where text goes stays above the keyboard.
        vc.setKeyboard(false)
        try await touchAt(try await at("#text", 0.5, 0.9))
        try await until("the keyboard to be wanted") { pane.wantsKeyboard }
        vc.setKeyboard(true)
        try await pause(1.2)
        type("Written on the phone")
        try await settle("Written on the phone", "document.querySelector('#text').value")
        try await shot("phone-full-keyboard", of: vc.view)
        // The text cursor is in the first line, although the finger was near the last. Later lines may not go behind the keyboard either.
        func line() async -> CGRect? {
            let r: CGRect? = await withCheckedContinuation { c in desk.findCaret { c.resume(returning: $0) } }
            return r.map { self.desk.convert($0, to: vc.view) }
        }
        func inView() async -> Bool { await line().map { $0.minY >= 0 && $0.maxY <= vc.full.room } ?? false }
        XCTAssertLessThan(vc.full.room, vc.view.bounds.height - 40)
        try await until("the line being typed to be in view") { await inView() }
        for _ in 0..<9 { type("\n"); try await pause(0.05) }
        type("The last line")
        try await until("the last line") { try await value("document.querySelector('#text').value.endsWith('The last line')") == "true" }
        try await until("the last line to be in view") { await inView() }
        try await shot("phone-full-typing", of: vc.view)
        vc.setKeyboard(false)

        // A connected monitor takes the desktop, and the phone becomes the trackpad.
        let monitor = DesktopHostView(frame: CGRect(x: 0, y: 0, width: 1920, height: 1080))
        Displays.shared.attach(monitor, .main)
        XCTAssertFalse(vc.isFull)
        XCTAssertTrue(desk.superview === monitor)
        Displays.shared.detach(monitor)
        try await until("the phone upright again") { vc.view.bounds.height > vc.view.bounds.width }
        XCTAssertEqual(desk.bounds.size, CGSize(width: 1600, height: 900))
    }

    func testAFingerScrollsAPage() async throws {
        let vc = phone, touch = vc.full.touch
        vc.setFull(true)
        defer { vc.setFull(false) }
        try await until("the phone to turn") { desk.superview === vc.full.host }
        pane = (desk.open(id: "settings")?.content as? BuiltinContent)?.pane
        try await until("the app") { try await value("!!document.querySelector('.sw')") == "true" }
        try await pause(0.6)
        desk.byTouch = true
        let p = touch.convert(CGPoint(x: desk.active!.frame.midX, y: desk.active!.frame.midY + 60), from: desk)
        let moved = "[...document.querySelectorAll('*'), document.scrollingElement].reduce((a, e) => Math.max(a, e.scrollTop), 0)"
        try await check(moved, "0")
        touch.gesture.began(1, p, 0)
        for i in 1...15 { touch.gesture.moved([(1, CGPoint(x: p.x, y: p.y - CGFloat(i) * 6))], Double(i) * 0.02); try await pause(0.02) }
        touch.gesture.ended([1], 2)
        try await until("the page to follow the finger") { (Double(try await value(moved)) ?? 0) > 40 }
    }
}

final class WebInputTests: DeskCase {
    private func page(_ body: String, viewport: String? = "width=device-width", size: CGSize = CGSize(width: 900, height: 640)) async throws {
        let app = DeskApp(id: "viewer", name: "Test", kind: .viewer, url: nil, symbol: "doc", color: "#64748B")
        let c = WebAppContent(app: app, url: nil)
        desk.openWindow(app, c, size: size)
        pane = c.pane
        let meta = viewport.map { "<meta name='viewport' content='\($0)'>" } ?? ""
        pane.web.loadHTMLString("<!doctype html>\(meta)<style>body{margin:20px;font:16px sans-serif}</style><body>\(body)<script>window.log=[];window.loaded=1</script>",
                                baseURL: URL(string: "https://pocketdesk.test/"))
        // WebKit alone can take half a minute to start on GitHub's Macs.
        try await until("the page to load", 25) { try await js("window.loaded === 1") as? Bool == true }
        try await pause(0.35)
    }

    func testClickReachesTheRightElement() async throws {
        try await page("<button id=a onclick='log.push(\"a\")'>A</button> <button id=b onclick='log.push(\"b\"+event.detail)'>B</button><input type=checkbox id=c>")
        click(try await at("#b"))
        try await settle("b1", "log")
        click(try await at("#c"))
        try await settle("true", "document.querySelector('#c').checked")
    }

    func testClickOnAPageWithoutAMobileViewport() async throws {
        try await page("<div style='width:1500px;height:10px'></div><button id=a style='margin-left:300px;margin-top:200px' onclick='log.push(1)'>A</button>", viewport: nil)
        click(try await at("#a"))
        try await settle("1", "log")
    }

    func testMouseEventsArriveInOrder() async throws {
        try await page("<div id=a style='width:200px;height:100px;background:#ccc'></div>")
        _ = try await js("for (const t of ['pointerdown','mousedown','pointerup','mouseup','click','mouseenter']) document.querySelector('#a').addEventListener(t, e => log.push(e.type)); 1")
        click(try await at("#a"))
        try await settle("mouseenter,pointerdown,mousedown,pointerup,mouseup,click", "log")
    }

    func testTypingEditingAndSubmitting() async throws {
        try await page("<form onsubmit='log.push(\"sent:\"+q.value);return false'><input id=q size=40></form>")
        _ = try await js("q.addEventListener('focus', () => log.push('focus')); 1")
        click(try await at("#q"))
        try await settle("focus", "log")
        try await until("the keyboard to be wanted") { pane.wantsKeyboard }
        type("hello wrld")
        try await settle("hello wrld", "q.value")
        for _ in 0..<3 { desk.key(.named("ArrowLeft")) }
        type("o")
        try await settle("hello world", "q.value")
        desk.key(.named("End")); desk.key(.named("Backspace"))
        try await settle("hello worl", "q.value")
        desk.key(.named("Enter"))
        try await settle("focus,sent:hello worl", "log")
        desk.key(.named("a", .ctrl)); type("x")
        try await settle("x", "q.value")
    }

    func testFastTypingKeepsItsOrder() async throws {
        try await page("<textarea id=q rows=6 cols=60></textarea>")
        click(try await at("#q"))
        let s = "The quick brown fox jumps over 13 lazy dogs; again & again."
        type(s)
        desk.key(.named("Enter"))
        type("two")
        try await settle(s + "\ntwo", "q.value")
    }

    func testClickingInsideTextPlacesTheCaret() async throws {
        try await page("<input id=q style='font:20px monospace;padding:4px;width:400px;border:1px solid' value='abcdefghij'>")
        let mid = try await js("(()=>{const c=document.createElement('canvas').getContext('2d');c.font=getComputedStyle(q).font;return (5+c.measureText('abcd').width)/q.getBoundingClientRect().width})()") as? Double
        click(try await at("#q", try XCTUnwrap(mid)))
        try await settle("4", "q.selectionStart")
        type("-")
        try await settle("abcd-efghij", "q.value")
    }

    func testDragSelectsText() async throws {
        try await page("<p id=p style='width:500px'>Some text that can be selected by dragging across it.</p>")
        let a = try await at("#p", 0.005), b = try await at("#p", 0.6)
        try await drag(a, b)
        try await until("a selection") { try await value("String(getSelection()).length > 10") == "true" }
        let s = try await value("String(getSelection())")
        XCTAssertTrue(s.hasPrefix("Some text"), s)
    }

    func testDoubleClickSelectsAWord() async throws {
        try await page("<p id=p style='display:inline-block'>Hello</p>")
        click(try await at("#p"), times: 2)
        try await settle("Hello", "getSelection()")
    }

    func testRichTextEditor() async throws {
        try await page("<div id=e contenteditable style='height:120px;border:1px solid'></div>")
        click(try await at("#e", 0.1, 0.2))
        type("one"); desk.key(.named("Enter")); type("two"); desk.key(.named("Backspace"))
        try await settle("one\ntw", "e.innerText.trim().replace(/\\n+/g,'\\n')")
    }

    func testFrameFromAnotherSite() async throws {
        let say = "parent.postMessage", all = "&quot;*&quot;"
        let frame = """
        <body style='margin:0'><div style='position:absolute;width:90px;height:40px;background:#eee' onmouseenter='\(say)(&quot;in&quot;,\(all))' onmouseleave='\(say)(&quot;out&quot;,\(all))'></div>
        <button style='position:absolute;left:100px;top:50px;width:120px;height:40px' onclick='\(say)(&quot;clicked&quot;,\(all))'>B</button>
        <input style='position:absolute;left:100px;top:120px;width:200px;height:30px' oninput='\(say)(&quot;typed:&quot;+this.value,\(all))'>
        <select style='position:absolute;left:350px;top:50px;width:80px;height:30px' onchange='\(say)(&quot;chose:&quot;+this.value,\(all))'><option>x<option>y</select></body>
        """
        try await page("<div style='height:40px'></div><iframe id=f sandbox='allow-scripts' style='width:500px;height:220px;border:3px solid' srcdoc=\"\(frame)\"></iframe>")
        _ = try await js("addEventListener('message', e => { if (typeof e.data === 'string') log.push(e.data) }); 1")
        try await pause(0.4)
        func spot(_ x: Double, _ y: Double) async throws -> CGPoint { try await at("#f", (x + 3) / 506, (y + 3) / 226) }

        click(try await spot(160, 70))
        try await settle("clicked", "log")
        click(try await spot(200, 135))
        try await until("the keyboard to be wanted") { pane.wantsKeyboard }
        type("abc")
        try await settle("typed:abc", "log.at(-1)")
        click(try await spot(390, 65))
        try await pause(0.4)
        for _ in 0..<2 { desk.key(.named("ArrowDown")) }
        desk.key(.named("Enter"))
        try await settle("chose:y", "log.at(-1)")
        desk.movePointer(to: try await spot(40, 20))
        try await settle("in", "log.at(-1)")
        desk.movePointer(to: pane.convert(CGPoint(x: 60, y: 30), to: desk))
        try await settle("out", "log.at(-1)")
    }

    func testAPageCannotFakeClicksInAFrame() async throws {
        try await page("<iframe id=f sandbox='allow-scripts' srcdoc=\"<button onclick='parent.postMessage(1,&quot;*&quot;)'>pay</button>\"></iframe>")
        _ = try await js("addEventListener('message', () => log.push('hit')); document.querySelector('#f').contentWindow.postMessage({ __pd: 'guess', t: 'down', nx: 0.1, ny: 0.1 }, '*'); 1")
        try await pause(0.5)
        try await check("log.length", "0")
        try await check("typeof window.__pd", "undefined", "pages must not see the input script")
        try await check("!!(window.webkit.messageHandlers.desk || window.webkit.messageHandlers.pdInput)", "false")
    }

    func testDropdown() async throws {
        try await page("<select id=s onchange='log.push(this.value)'><option>red<option>green<option>blue</select>")
        click(try await at("#s"))
        try await pause(0.4)
        try await shot("dropdown")
        for _ in 0..<3 { desk.key(.named("ArrowDown")) }
        desk.key(.named("Enter"))
        try await settle("blue", "log")
    }

    func testSliderDrag() async throws {
        try await page("<input type=range id=r min=0 max=100 value=0 style='width:400px' onchange='log.push(1)'>")
        try await drag(try await at("#r", 0.03), try await at("#r", 0.75))
        try await until("the slider to move") { Double(try await value("r.value")) ?? 0 > 65 }
        try await settle("1", "log.length")
    }

    func testScrollingThePageAndAnInnerList() async throws {
        try await page("<div id=l style='height:150px;overflow:auto;border:1px solid'><div style='height:900px'>list</div></div><div style='height:3000px'>page</div>")
        desk.movePointer(to: try await at("#l"))
        for _ in 0..<5 { desk.scroll(CGVector(dx: 0, dy: 40)); try await pause(0.03) }
        try await until("the list to scroll") { Double(try await value("l.scrollTop")) ?? 0 > 150 }
        try await check("scrollY", "0")
        desk.movePointer(to: pane.convert(CGPoint(x: 300, y: 500), to: desk))
        for _ in 0..<5 { desk.scroll(CGVector(dx: 0, dy: 60)); try await pause(0.03) }
        try await until("the page to scroll") { Double(try await value("scrollY")) ?? 0 > 200 }
    }

    /// After the first step the app moves the page, or a box in it, by itself. The page has to notice all the same.
    func testScrollingGoesOnWithoutAskingThePage() async throws {
        try await page("<div id=l style='height:150px;overflow:auto;border:1px solid'><div style='height:9000px'>list</div></div><div style='height:9000px'>page</div>")
        for (what, spot, expr) in [("list", try await at("#l"), "l.scrollTop"), ("page", pane.convert(CGPoint(x: 300, y: 500), to: desk), "scrollY")] {
            desk.movePointer(to: spot)
            let before = pane.glides
            var sent = 0.0
            for _ in 0..<200 where sent < 600 || pane.glides < before + 11 { desk.scroll(CGVector(dx: 0, dy: 20)); sent += 20; try await pause(0.02) }
            try await until("the \(what) to arrive where it was sent") { abs((Double(try await value(expr)) ?? 0) - sent) < 3 }
            XCTAssertGreaterThan(pane.glides, before + 10, "the \(what) should have been moved directly")
        }
    }

    func testAPageThatHandlesTheWheelKeepsIt() async throws {
        try await page("<div style='height:9000px'>map</div><script>addEventListener('wheel', e => { e.preventDefault(); log.push(e.deltaY) }, { passive: false })</script>")
        desk.movePointer(to: pane.convert(CGPoint(x: 300, y: 300), to: desk))
        for _ in 0..<5 { desk.scroll(CGVector(dx: 0, dy: 20)); try await pause(0.05) }
        try await settle("100", "log.reduce((a, b) => a + b, 0)")
        try await check("scrollY", "0")
        XCTAssertEqual(pane.glides, 0)
    }

    func testCopyAndRightClickMenu() async throws {
        try await page("<p id=p style='display:inline-block'>Copythis</p>")
        click(try await at("#p"), times: 2)
        try await settle("Copythis", "getSelection()")
        UIPasteboard.general.string = ""
        desk.key(.named("c", .ctrl))
        try await until("the clipboard") { UIPasteboard.general.string == "Copythis" }
    }

    func testHoverStylesEvenWhenTheyNeedAMouse() async throws {
        try await page("<style>#m{display:none} @media (hover: hover) { #n:hover #m{display:block} }</style><div id=n style='width:200px;padding:20px;background:#eee'>Menu<div id=m>Item</div></div>")
        try await check("[matchMedia('(hover: hover)').matches, matchMedia('(pointer: coarse)').matches, navigator.maxTouchPoints]", "true,false,0")
        desk.movePointer(to: try await at("#n"))
        try await settle("block", "getComputedStyle(m).display")
        desk.movePointer(to: pane.convert(CGPoint(x: 600, y: 500), to: desk))
        try await settle("none", "getComputedStyle(m).display")
    }

    func testAFocusedFieldLooksFocusedAndTypingStaysWithThePhone() async throws {
        try await page("<style>#q:focus{color:rgb(1,2,3)}</style><input id=q>")
        func find(_ v: UIView) -> KeyCaptureView? { v as? KeyCaptureView ?? v.subviews.lazy.compactMap(find).first }
        let keys = try XCTUnwrap(desk.window.flatMap(find))
        click(try await at("#q"))
        try await settle("rgb(1, 2, 3)", "getComputedStyle(q).color")
        try await pause(0.5)
        func holder(_ v: UIView) -> UIView? { v.isFirstResponder ? v : v.subviews.lazy.compactMap(holder).first }
        XCTAssertTrue(keys.isFirstResponder, "typing went to \(desk.window.flatMap(holder).map { String(describing: Swift.type(of: $0)) } ?? "nothing")")
        try await settle("INPUT", "document.activeElement.tagName")
        desk.open(id: "calculator")
        XCTAssertFalse(desk.isKeyTarget(pane))
    }

    func testPagesAreLaidOutAtTheWindowsWidth() async throws {
        for viewport in [nil, "width=500", "width=1120", "width=device-width,initial-scale=2"] {
            desk.reset()
            try await page("<div>text</div>", viewport: viewport, size: CGSize(width: 1300, height: 700))
            try await check("[innerWidth, document.documentElement.clientWidth, visualViewport.scale].join()",
                            "\(Int(pane.bounds.width)),\(Int(pane.bounds.width)),1", viewport ?? "no viewport")
        }
    }

    func testMagnifiedPagesStillFitTheWindow() async throws {
        // As on a 4K monitor, or with a larger size chosen in Settings.
        try await page("<button id=a style='float:right' onclick='log.push(1)'>A</button><select id=s style='margin:200px 0 0 150px'><option>red<option>green</select>",
                       size: CGSize(width: 1200, height: 700))
        for k in [2, 0.8, 1.5, 1] as [CGFloat] {
            pane.setZoom(k)
            let want = Double(pane.bounds.width / k)
            try await until("the page to fit at \(k)") { abs((Double(try await value("innerWidth")) ?? 0) - want) < 2 }
            try await until("the layout to fit at \(k)") { abs((Double(try await value("document.documentElement.scrollWidth")) ?? 0) - want) < 2 }
            _ = try await js("log.length = 0")
            click(try await at("#a"))
            try await settle("1", "log")
        }
        pane.setZoom(2)
        try await until("the page to fit") { (Double(try await value("innerWidth")) ?? 0) < Double(pane.bounds.width) / 2 + 2 }
        let corner = try await at("#s", 0, 1)
        click(try await at("#s"))
        func menu(_ v: UIView) -> DeskMenu? { v as? DeskMenu ?? v.subviews.lazy.compactMap(menu).first }
        try await until("the dropdown") { menu(desk) != nil }
        let panel = try XCTUnwrap(menu(desk)?.subviews.first), frame = panel.convert(panel.bounds, to: desk)
        XCTAssertEqual(frame.minX, corner.x, accuracy: 12)
        XCTAssertEqual(frame.minY, corner.y, accuracy: 12)
    }

    func testTextKeepsTheSizeItWasGiven() async throws {
        let text = String(repeating: "Phones enlarge text in wide columns. ", count: 12)
        try await page("<p id=a style='width:840px'>\(text)</p><p id=b style='width:840px;-webkit-text-size-adjust:none'>\(text)</p>")
        let height = try await value("b.offsetHeight")
        try await check("a.offsetHeight", height)
    }

    func testFullscreenFillsTheMonitorAndEscapeLeaves() async throws {
        try await page("<div id=v style='width:300px;height:200px;background:#369'><button id=b onclick='v.requestFullscreen()'>Full</button></div>")
        let w = try XCTUnwrap(desk.active)
        click(try await at("#b"))
        try await until("full screen") { w.isFullscreen }
        XCTAssertEqual(w.frame, desk.bounds)
        try await until("the element to fill the page") { try await value("Math.abs(v.getBoundingClientRect().width - innerWidth) < 2") == "true" }
        desk.key(.named("Escape"))
        try await until("leaving full screen") { !w.isFullscreen }
        try await settle("null", "document.fullscreenElement")
    }

    func testAlertAndLinkInNewTab() async throws {
        try await page("<button id=a onclick='log.push(confirm(\"ok?\"))'>A</button> <a id=l target=_blank href='https://pocketdesk.test/2'>link</a>")
        click(try await at("#a"))
        try await pause(0.5)
        desk.key(.named("Enter"))
        try await settle("true", "log")
        click(try await at("#l"))
        try await until("a browser window") { desk.windows.contains { $0.app.id == "browser" } }
    }
}

final class BuiltinAppTests: DeskCase {
    private func run(_ w: WindowView, _ s: String) async throws -> String {
        let p = (w.content as! BuiltinContent).pane
        return try await withCheckedThrowingContinuation { k in
            p.web.evaluateJavaScript("String(\(s))", in: nil, in: .page) { r in
                switch r {
                case .success(let v): k.resume(returning: v as? String ?? "")
                case .failure(let e): k.resume(throwing: e)
                }
            }
        }
    }

    private func open(_ id: String, ready: String) async throws -> WindowView {
        let w = try XCTUnwrap(desk.open(id: id))
        try await until("\(id) to start", 15) { (try? await run(w, ready)) == "true" }
        return w
    }

    func testCalculatorByKeyboard() async throws {
        let w = try await open("calculator", ready: "!!document.documentElement.dataset.theme")
        type("12*3")
        desk.key(.named("Enter"))
        try await until("the result") { try await run(w, "document.querySelector('#val').textContent") == "36" }
    }

    func testTypingStraightAfterOpeningAnAppIsKept() async throws {
        UserDefaults.standard.removeObject(forKey: "app.notes.notes")
        desk.toggleStart()
        type("notes")
        desk.key(.named("Enter"))
        type("Typed at once")
        let w = try XCTUnwrap(desk.active)
        XCTAssertEqual(w.app.id, "notes")
        var got: String?
        var wait = Wait(60)
        while got != "Typed at once", wait.goesOn() {
            try await pause(0.1)
            got = try? await run(w, "document.querySelector('#text').value")
        }
        XCTAssertEqual(got, "Typed at once")
    }

    func testNotesAreKept() async throws {
        UserDefaults.standard.removeObject(forKey: "app.notes.notes")
        var w = try await open("notes", ready: "!!document.documentElement.dataset.theme")
        type("Shopping list")
        try await until("the note") { try await run(w, "document.querySelector('.note b')?.textContent") == "Shopping list" }
        try await pause(0.6)
        desk.close(w)
        try await pause(0.3)
        w = try await open("notes", ready: "document.querySelectorAll('.note').length === 1")
        let kept = try await run(w, "document.querySelector('#text').value")
        XCTAssertEqual(kept, "Shopping list")
    }

    func testFilesOpensTextInTheEditor() async throws {
        let store = FileStore.shared
        for i in try store.list("") { try? store.delete(i["path"] as! String) }
        _ = try store.writeText("hello.txt", "from a file", isNew: true)
        try store.makeFolder("Holiday photos", in: "")
        let w = try await open("files", ready: "document.querySelectorAll('.row').length === 3")
        try await shot("files")
        desk.key(.named("ArrowDown")); desk.key(.named("ArrowDown")); desk.key(.named("Enter"))
        try await until("the editor", 15) {
            guard let e = desk.windows.first(where: { $0.app.id == "editor" }) else { return false }
            return (try? await run(e, "document.querySelector('#text').value")) == "from a file"
        }
        _ = w
    }

    func testThePhonesPhotosContactsAndCalendar() async throws {
        pane = (desk.open(id: "photos")?.content as? BuiltinContent)?.pane
        var seen = ""
        for _ in 0..<100 where seen.first != "1" {
            try await pause(0.2)
            seen = try await value("(() => { const i = document.querySelector('.pic img'); if (!window.desk || typeof choose !== 'function') return '0, not started'; return [i && i.naturalWidth > 10 ? 1 : 0, i && i.src, i && i.complete, items.length, total, loading, grid.innerText.slice(0, 200)].join() })()")
        }
        XCTAssertEqual(seen.first, "1", "no photo was drawn: \(seen)")
        click(try await at(".pic"))
        try await until("the large photo", 20) { (Double(try await value("big.naturalWidth")) ?? 0) > 400 }
        try await shot("photos")
        click(try await at("#save"))
        try await until("the copy in Files", 20) { try FileStore.shared.list("").contains { $0["kind"] as? String == "image" } }
        for f in try FileStore.shared.list("") where f["kind"] as? String == "image" { try FileStore.shared.delete(f["path"] as! String) }

        pane = (desk.open(id: "contacts")?.content as? BuiltinContent)?.pane
        try await until("a contact", 20) { (Double(try await value("document.querySelectorAll('.one').length")) ?? 0) > 1 }
        click(try await at(".one"))
        try await until("the contact's details") { try await value("document.querySelectorAll('.way').length") != "0" }
        try await shot("contacts")

        pane = (desk.open(id: "calendar")?.content as? BuiltinContent)?.pane
        try await until("the calendar", 20) { try await value("document.querySelectorAll('.day').length") != "0" }
        try await pause(0.5)
        try await check("problem", "")
        click(try await at("#title"))
        try await until("the keyboard to be wanted") { pane.wantsKeyboard }
        type("PocketDesk test")
        try await settle("PocketDesk test", "document.querySelector('#title').value")
        desk.key(.named("Enter"))
        try await until("the new event", 10) { try await value("list.innerText").contains("PocketDesk test") }
        try await shot("calendar")
    }

    func testAFolderFromElsewhereOnThePhone() async throws {
        let away = FileManager.default.temporaryDirectory.appendingPathComponent("Work-\(UUID().uuidString.prefix(4))")
        try FileManager.default.createDirectory(at: away, withIntermediateDirectories: true)
        try Data("hello".utf8).write(to: away.appendingPathComponent("a.txt"))
        let files = FileStore.shared, name = try files.link(away)
        XCTAssertEqual(try files.list(name).first?["path"] as? String, name + "/a.txt")
        XCTAssertEqual(try files.readText(name + "/a.txt"), "hello")
        XCTAssertThrowsError(try files.resolve(name + "/../x"))
        XCTAssertThrowsError(try files.delete(name))
        files.unlink(name)
        XCTAssertTrue(FileManager.default.fileExists(atPath: away.appendingPathComponent("a.txt").path))
        XCTAssertFalse(try files.list("").contains { $0["path"] as? String == name })
    }

    func testSettingsChangeTheDesktop() async throws {
        let w = try await open("settings", ready: "!!document.querySelector('.sw')")
        try await shot("settings")
        _ = try await run(w, "document.querySelector('[aria-label=\"Dark theme\"]').click()")
        try await until("the light theme") { !Prefs.shared.dark }
        try await until("the app to follow") { try await run(w, "document.documentElement.dataset.theme") == "light" }
        try await shot("settings-light")
    }

    func testTellsAboutAnUpdateOnce() async throws {
        func says(_ text: String, _ v: UIView) -> Bool { (v as? UILabel)?.text == text || v.subviews.contains { says(text, $0) } }
        let updates = Updates.shared
        UserDefaults.standard.removeObject(forKey: "updateOffered")
        defer { updates.state = .idle; UserDefaults.standard.removeObject(forKey: "updateOffered") }
        let w = try await open("settings", ready: "!!document.querySelector('.sw')")
        updates.state = .available(Release(version: "1.0.99", build: 99, file: try XCTUnwrap(URL(string: Updates.home + "/releases/download/build-99/PocketDesk.ipa")),
                                           news: "• The first thing that is new, told in a sentence.\n• The second one."))
        updates.offer()
        XCTAssertTrue(says("PocketDesk 1.0.99 is available", desk))
        try await shot("update-offer")
        // Nothing on the simulated phone can install it, so it says what is needed.
        desk.key(.named("Enter"))
        try await until("the explanation") { says("Updates need SideStore", self.desk) }
        try await shot("update-help")
        desk.key(.named("Escape"))
        try await until("the dialog to close") { !self.desk.isAsking }
        updates.offer()
        XCTAssertFalse(desk.isAsking)
        try await until("Settings to show it") { try await run(w, "document.body.textContent.includes('PocketDesk 1.0.99 is available')") == "true" }
        _ = try await run(w, "(document.querySelector('[aria-label=\"Look for updates by itself\"]').scrollIntoView({ block: 'center' }), 1)")
        try await shot("update-settings")
    }

    func testBuiltinAppsRefuseToLoadWebsites() async throws {
        let w = try await open("notes", ready: "!!document.documentElement.dataset.theme")
        _ = try await run(w, "(location.href = 'https://pocketdesk.test/', 1)")
        try await pause(0.8)
        XCTAssertEqual((w.content as! BuiltinContent).pane.web.url?.isFileURL, true)
    }

    func testDesktopPicture() async throws {
        let c = try XCTUnwrap(desk.open(id: "calculator")), n = try XCTUnwrap(desk.open(id: "notes")), b = try XCTUnwrap(desk.open(id: "browser"))
        b.normalFrame = CGRect(x: 130, y: 50, width: 860, height: 560); b.applyState()
        n.normalFrame = CGRect(x: 700, y: 210, width: 820, height: 560); n.applyState()
        c.normalFrame = CGRect(x: 250, y: 330, width: 330, height: 480); c.applyState()
        desk.activate(n)
        try await pause(2.5)
        try await shot("desktop")
        desk.toggleOverview()
        try await shot("overview")
        desk.toggleOverview()
    }
}

private extension DesktopView {
    func click(times2: Bool) { click(); click() }
}
