import XCTest
@testable import PocketDesk

/// Uses real websites the way a person would, says what worked and takes pictures to look at.
/// It never fails a build: sites change, and some block the addresses of GitHub's Macs.
final class SiteTests: DeskCase {
    private var window: WindowView!

    override func setUp() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SHOTS_DIR"] != nil, "Only when pictures are wanted")
        executionTimeAllowance = 300
        try await super.setUp()
        window = try XCTUnwrap(desk.open(id: "browser"))
        window.snap(.max)
        try await pause(0.4)
        pane = try XCTUnwrap((window.content as? BrowserContent)?.currentPane)
    }

    /// Waits until this is true in the page. The Macs can take most of a minute for a big site.
    private func wait(_ expr: String, _ seconds: Double = 60) async throws -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if (try? await value("!!(\(expr))")) == "true" { return true }
            try await pause(0.3)
        }
        return false
    }

    private func visit(_ address: String, until ready: String) async throws -> Bool {
        desk.key(.named("l", .ctrl))
        type(address)
        desk.key(.named("Enter"))
        try await pause(1)
        let ok = try await wait("document.readyState == \"complete\" && (\(ready))")
        try await pause(2)
        return ok
    }

    private func report(_ name: String, _ ok: Bool) { print("Site: \(name): \(ok ? "works" : "did NOT work")") }

    func testUpdates() async throws {
        Updates.shared.check()
        for _ in 0..<60 where Updates.shared.state == .checking { try await pause(0.5) }
        if case let .available(r) = Updates.shared.state { report("Update check, which found \(r.version),", true) } else { report("Update check", false) }
        Updates.shared.state = .idle
    }

    func testWikipedia() async throws {
        report("Wikipedia opens", try await visit("en.wikipedia.org", until: "document.querySelector(\"input[name=search]\")"))
        click(try await at("input[name=search]"))
        type("Samsung DeX")
        report("Wikipedia suggests while typing", try await wait("document.querySelector(\".cdx-menu-item,.suggestions-result\")", 20))
        try await shot("site-wikipedia-search")
        desk.key(.named("Enter"))
        report("Wikipedia finds the article", try await wait("location.href.includes(\"Samsung_DeX\")", 40))
        try await pause(3)
        try await shot("site-wikipedia")
    }

    func testYouTube() async throws {
        let box = "input[name=search_query],input#search"
        report("YouTube opens", try await visit("www.youtube.com", until: "document.querySelector(\"\(box)\") && document.querySelector(\"ytd-masthead\")"))
        try await pause(5)
        click(try await at(box))
        type("big buck bunny")
        try await shot("site-youtube")
        desk.key(.named("Enter"))
        report("YouTube searches", try await wait("location.href.includes(\"search_query=big\") && document.querySelector(\"ytd-video-renderer\")"))
        let list = "[...document.querySelectorAll(\".ytSearchboxComponentSuggestionsContainer\")].some(e => e.offsetHeight)"
        report("YouTube closes its suggestions", try await wait("!\(list)", 40))
        try await pause(3)
        try await shot("site-youtube-results")
    }

    func testWhatsApp() async throws {
        report("WhatsApp shows its sign-in code", try await visit("web.whatsapp.com", until: "document.querySelector(\"canvas\")"))
        try await shot("site-whatsapp")
    }

    /// A plain video with the browser's own controls. Bad for the app: a video that jumps to the phone or doesn't start.
    func testVideo() async throws {
        let app = DeskApp(id: "viewer", name: "Video", kind: .viewer, url: nil, symbol: "film", color: "#64748B")
        let content = WebAppContent(app: app, url: nil)
        window = desk.openWindow(app, content, size: CGSize(width: 1200, height: 760))
        pane = content.pane
        pane.web.loadHTMLString("""
            <meta charset=utf-8><body style="margin:0;background:#222"><video id=v controls width=1000 height=562 src="https://media.w3.org/2010/05/sintel/trailer.mp4"></video>
            <br><button id=f onclick="v.requestFullscreen()" style="font-size:30px">Full screen</button>
            """, baseURL: URL(string: "https://www.w3.org"))
        report("Video loads", try await wait("window.v && v.readyState > 0"))
        click(try await at("#v"))
        report("Video plays when clicked", try await wait("v.currentTime > 1.5", 40))
        click(try await at("#f"))
        report("Video fills the monitor", try await wait("document.fullscreenElement == v && v.getBoundingClientRect().width == innerWidth", 10) && window.isFullscreen)
        try await shot("site-video-full")
        desk.key(.named("Escape"))
        report("Escape leaves full screen", try await wait("!document.fullscreenElement", 10) && !window.isFullscreen)
        let before = Double(try await value("v.currentTime")) ?? 0
        report("Video keeps playing", try await wait("v.currentTime > \(before + 0.5)", 20))
    }
}
