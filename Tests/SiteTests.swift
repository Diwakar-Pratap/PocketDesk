import XCTest
@testable import PocketDesk

/// Uses a few real websites the way a person would and takes pictures to look at. It never fails a build: sites change.
final class SiteTests: DeskCase {
    private func wait(_ seconds: Double, _ test: () async -> Bool) async throws -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if await test() { return true }
            try await pause(0.2)
        }
        return false
    }

    private func visit(_ address: String) async throws {
        desk.key(.named("l", .ctrl))
        type(address)
        desk.key(.named("Enter"))
        try await pause(1)
        let web = pane.web
        _ = try await wait(20) { !web.isLoading }
        try await pause(2)
    }

    private func report(_ name: String, _ ok: Bool) { print("Site: \(name): \(ok ? "works" : "did NOT work")") }

    /// Clicks the first of these that is on the page.
    private func press(_ selectors: String) async throws -> Bool {
        guard try await value("!!document.querySelector('\(selectors)')") == "true" else { return false }
        click(try await at(selectors))
        return true
    }

    func testRealSites() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SHOTS_DIR"] != nil, "Only when pictures are wanted")
        executionTimeAllowance = 180
        let w = try XCTUnwrap(desk.open(id: "browser"))
        w.snap(.max)
        try await pause(0.4)
        pane = try XCTUnwrap((w.content as? BrowserContent)?.currentPane)
        do {
            try await visit("en.wikipedia.org")
            if try await press("#searchInput,input[name=search]") {
                type("Samsung DeX")
                let list = try await wait(6) { ((try? await self.value("document.querySelectorAll(\".cdx-menu-item,.suggestions-result\").length")) ?? "0") != "0" }
                report("Wikipedia suggestions", list)
                try await shot("site-wikipedia-search")
                desk.key(.named("Enter"))
                report("Wikipedia search", try await wait(12) { self.pane.web.url?.absoluteString.contains("Samsung_DeX") == true })
            } else { report("Wikipedia search box", false) }
            try await shot("site-wikipedia")

            try await visit("www.youtube.com/results?search_query=big+buck+bunny")
            try await shot("site-youtube")
            if try await press("input[name=search_query],input#search") {
                desk.key(.named("a", .ctrl))
                type("sintel trailer")
                desk.key(.named("Enter"))
                report("YouTube search", try await wait(10) { self.pane.web.url?.absoluteString.contains("sintel") == true })
                try await pause(3)
            } else { report("YouTube search box", false) }
            try await visit("www.youtube.com/watch?v=aqz-KE-bpKQ")
            _ = try await wait(12) { ((try? await self.value("(document.querySelector(\"video\")||{}).currentTime > 1")) ?? "") == "true" }
            report("YouTube plays", try await value("(document.querySelector(\"video\")||{}).currentTime > 1") == "true")
            desk.key(.named("f"))
            report("YouTube full screen", try await wait(4) { w.isFullscreen })
            try await shot("site-youtube-full")
            desk.key(.named("Escape"))
            report("YouTube leaves full screen", try await wait(4) { !w.isFullscreen })

            try await visit("web.whatsapp.com")
            try await pause(5)
            try await shot("site-whatsapp")
        } catch { print("Site: stopped early:", error) }
    }
}
