import XCTest
@testable import PocketDesk

/// How long the main thread is busy with things that happen many times a second. Prints times rather than judging them, because
/// GitHub's Macs vary a lot; compare two runs made at the same time.
final class SpeedTests: DeskCase {
    private func time(_ what: String, _ n: Int, _ step: (Int) -> Void) {
        CATransaction.flush()
        var all: [Double] = []
        for i in 0..<n {
            let t = CACurrentMediaTime()
            step(i)
            desk.layoutIfNeeded()
            CATransaction.flush()
            all.append((CACurrentMediaTime() - t) * 1000)
        }
        all.sort()
        print(String(format: "Speed: %@: usually %.2f ms, slowest tenth from %.2f ms", what, all[n / 2], all[n * 9 / 10]))
    }

    func testBusyTimes() async throws {
        for id in ["files", "calculator", "settings", "notes"] { desk.open(id: id) }
        try await pause(3)
        let w = try XCTUnwrap(desk.active)
        let p = CGPoint(x: w.frame.midX, y: w.frame.minY + 18)
        desk.movePointer(to: p)
        desk.button(.left, down: true)
        time("moving a window", 200) { i in desk.movePointer(to: CGPoint(x: p.x + CGFloat(i % 100) * 2 + 6, y: p.y + CGFloat(i % 50) + 6)) }
        desk.button(.left, down: false)
        time("switching windows", 40) { _ in desk.activate(desk.windows[0]) }
        time("opening the Start menu", 20) { _ in desk.toggleStart(); desk.layoutIfNeeded(); desk.toggleStart() }
        try await pause(0.5)
    }

    func testScrollDelay() async throws {
        let app = DeskApp(id: "viewer", name: "Test", kind: .viewer, url: nil, symbol: "doc", color: "#64748B")
        let c = WebAppContent(app: app, url: nil)
        desk.openWindow(app, c, size: CGSize(width: 900, height: 640))
        pane = c.pane
        pane.web.loadHTMLString("<body style='height:90000px;margin:0;background:linear-gradient(red,blue)'>", baseURL: URL(string: "https://example.com"))
        try await until("the page", 20) { (try? await value("document.body && document.body.scrollHeight > 80000")) == "true" }
        desk.movePointer(to: pane.convert(CGPoint(x: 300, y: 300), to: desk))
        try await pause(1)
        var all: [Double] = []
        for _ in 0..<60 {
            let y = pane.web.scrollView.contentOffset.y, t = CACurrentMediaTime()
            desk.scroll(CGVector(dx: 0, dy: 20))
            while pane.web.scrollView.contentOffset.y == y, CACurrentMediaTime() - t < 2 { try await Task.sleep(nanoseconds: 200_000) }
            all.append((CACurrentMediaTime() - t) * 1000)
        }
        all.sort()
        print(String(format: "Speed: a page following a scroll: usually after %.1f ms, slowest tenth from %.1f ms", all[30], all[54]))
    }
}
