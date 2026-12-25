import XCTest
@testable import PocketDesk

final class UpdateTests: XCTestCase {
    private func source(_ versions: String) -> Data { Data(#"{"name": "PocketDesk", "apps": [{"name": "PocketDesk", "versions": [\#(versions)]}], "news": []}"#.utf8) }
    private func entry(_ build: String, file: String = Updates.home + "/releases/download/build-20/PocketDesk.ipa", iOS: String = "17.0") -> String {
        #"{"version": "1.0.\#(build)", "buildVersion": "\#(build)", "downloadURL": "\#(file)", "localizedDescription": "• New", "size": 5, "minOSVersion": "\#(iOS)"}"#
    }

    func testReadsTheNewestVersion() throws {
        let r = try XCTUnwrap(Release(source: source(entry("20") + "," + entry("19")), iOS: "26.5"))
        XCTAssertEqual(r.version, "1.0.20")
        XCTAssertEqual(r.build, 20)
        XCTAssertEqual(r.news, "• New")
    }

    func testSkipsVersionsForANewerIOS() {
        XCTAssertEqual(Release(source: source(entry("20", iOS: "26.10") + "," + entry("19", iOS: "17.0")), iOS: "26.9")?.build, 19)
        XCTAssertNil(Release(source: source(entry("20", iOS: "27.0")), iOS: "26.5"))
    }

    func testIgnoresFilesFromElsewhereAndRubbish() {
        for file in ["https://example.com/PocketDesk.ipa", "http://github.com/Diwakar-Pratap/PocketDesk/releases/download/a.ipa", Updates.home + ".example.com/releases/download/a.ipa"] {
            XCTAssertNil(Release(source: source(entry("20", file: file)), iOS: "26.5"), file)
        }
        XCTAssertNil(Release(source: Data("Not Found".utf8), iOS: "26.5"))
        XCTAssertNil(Release(source: source(""), iOS: "26.5"))
    }

    @MainActor func testHandsTheFileToTheInstaller() throws {
        let file = try XCTUnwrap(URL(string: Updates.home + "/releases/download/build-20/PocketDesk.ipa"))
        let link = try XCTUnwrap(Updates.Installer.SideStore.link(file))
        XCTAssertEqual(link.scheme, "sidestore")
        XCTAssertEqual(link.host, "install")
        XCTAssertEqual(URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "url" }?.value, file.absoluteString)
    }
}

final class TrackpadGestureTests: XCTestCase {
    private var g = TrackpadGesture()
    private var out: [TrackpadGesture.Action] = []

    override func setUp() {
        g = TrackpadGesture()
        out = []
        g.emit = { [unowned self] a in if a != .stopFling { self.out.append(a) } }
    }

    private func drag(_ id: Int, from: CGPoint, by d: CGVector, steps: Int = 6, at t: TimeInterval) {
        for i in 1...steps {
            let k = CGFloat(i) / CGFloat(steps)
            g.moved([(id, CGPoint(x: from.x + d.dx * k, y: from.y + d.dy * k))], t + Double(i) * 0.016)
        }
    }

    func testTapClicks() {
        g.began(1, .zero, 0); g.ended([1], 0.1)
        XCTAssertEqual(out, [.click])
    }

    func testSlidingMovesWithoutClicking() {
        g.began(1, .zero, 0)
        drag(1, from: .zero, by: CGVector(dx: 90, dy: 0), at: 0)
        g.ended([1], 0.2)
        XCTAssertFalse(out.isEmpty)
        XCTAssertTrue(out.allSatisfy { if case .move(let x, let y) = $0 { return x > 0 && y == 0 } else { return false } })
    }

    func testWobblyTapStillClicks() {
        g.began(1, .zero, 0)
        g.moved([(1, CGPoint(x: 3, y: 2))], 0.03)
        g.ended([1], 0.1)
        XCTAssertEqual(out, [.click])
    }

    func testTapThenDragHoldsTheButton() {
        g.began(1, .zero, 0); g.ended([1], 0.1)
        g.began(2, .zero, 0.2)
        drag(2, from: .zero, by: CGVector(dx: 60, dy: 0), at: 0.2)
        g.ended([2], 0.5)
        XCTAssertEqual(out.first, .click)
        XCTAssertEqual(out[1], .press)
        XCTAssertEqual(out.last, .release)
    }

    func testDoubleTapClicksTwice() {
        g.began(1, .zero, 0); g.ended([1], 0.08)
        g.began(2, .zero, 0.18); g.ended([2], 0.26)
        XCTAssertEqual(out, [.click, .click])
    }

    func testHoldThenDrag() {
        g.began(1, .zero, 0)
        XCTAssertTrue(g.held(0.38))
        drag(1, from: .zero, by: CGVector(dx: 40, dy: 0), at: 0.4)
        g.ended([1], 0.7)
        XCTAssertEqual(out.first, .press)
        XCTAssertEqual(out.last, .release)
        XCTAssertFalse(out.contains(.click))
    }

    func testHoldDoesNothingOnceMoving() {
        g.began(1, .zero, 0)
        drag(1, from: .zero, by: CGVector(dx: 40, dy: 0), at: 0)
        XCTAssertFalse(g.held(0.38))
    }

    func testTwoFingerTapRightClicks() {
        g.began(1, .zero, 0); g.began(2, CGPoint(x: 60, y: 0), 0.02)
        g.ended([1], 0.1); g.ended([2], 0.12)
        XCTAssertEqual(out, [.rightClick])
    }

    func testTwoFingersScrollAndNeverMoveThePointer() {
        g.natural = true
        g.began(1, .zero, 0); g.began(2, CGPoint(x: 60, y: 0), 0)
        for i in 1...10 {
            let y = CGFloat(i * -6)
            g.moved([(1, CGPoint(x: 0, y: y)), (2, CGPoint(x: 60, y: y))], Double(i) * 0.016)
        }
        g.ended([1], 0.165); g.ended([2], 0.17)
        let scrolls = out.filter { if case .scroll(_, let y) = $0 { return y > 0 } else { return false } }
        XCTAssertGreaterThan(scrolls.count, 5, "fingers moving up should scroll the page down")
        XCTAssertFalse(out.contains { if case .move = $0 { return true } else { return false } })
        XCTAssertTrue(out.contains { if case .fling = $0 { return true } else { return false } })
    }

    func testLiftingOneOfTwoFingersDoesNotMoveThePointer() {
        g.began(1, .zero, 0); g.began(2, CGPoint(x: 60, y: 0), 0)
        g.moved([(1, CGPoint(x: 0, y: 20)), (2, CGPoint(x: 60, y: 20))], 0.02)
        g.ended([1], 0.05)
        drag(2, from: CGPoint(x: 60, y: 20), by: CGVector(dx: 0, dy: 60), at: 0.06)
        XCTAssertFalse(out.contains { if case .move = $0 { return true } else { return false } })
    }

    func testThreeFingerSwipeFiresOnce() {
        for i in 1...3 { g.began(i, CGPoint(x: i * 40, y: 200), 0) }
        for s in 1...12 { g.moved((1...3).map { (id: $0, point: CGPoint(x: $0 * 40, y: 200 - s * 10)) }, Double(s) * 0.016) }
        g.ended([1, 2, 3], 0.3)
        XCTAssertEqual(out, [.swipe(.up)])
    }

    func testCancelReleasesAHeldButton() {
        g.began(1, .zero, 0)
        _ = g.held(0.4)
        g.cancel()
        XCTAssertEqual(out, [.press, .release])
    }

    func testASmallSlideMovesThePointer() {
        g.began(1, .zero, 0)
        for i in 1...30 { g.moved([(1, CGPoint(x: Double(i) * 0.3, y: 0))], Double(i) * 0.016) }
        XCTAssertTrue(out.contains { if case .move = $0 { return true } else { return false } })
        g.ended([1], 0.5)
        XCTAssertFalse(out.contains(.click))
    }

    @MainActor func testMovementIsSpreadButNothingIsLost() {
        var left = CGVector(dx: 100, dy: -40), sum = CGVector.zero, n = 0
        while left != .zero, n < 60 {
            let d = InputPacer.take(&left, 1.0 / 60, 0.007)
            sum.dx += d.dx; sum.dy += d.dy; n += 1
        }
        XCTAssertEqual(sum.dx, 100, accuracy: 0.001)
        XCTAssertEqual(sum.dy, -40, accuracy: 0.001)
        XCTAssertLessThan(n, 6, "the pointer must not trail behind")
    }

    func testSlowMovementIsFinerThanFast() {
        XCTAssertLessThan(TrackpadGesture.gain(20), 1)
        XCTAssertGreaterThan(TrackpadGesture.gain(1500), 2.5)
    }
}

final class TouchGestureTests: XCTestCase {
    private var g = TouchGesture()
    private var out: [TouchGesture.Action] = []

    override func setUp() {
        g = TouchGesture()
        out = []
        g.emit = { [unowned self] a in if a != .stopFling { self.out.append(a) } }
    }

    private let a = CGPoint(x: 100, y: 100)
    private func slide(_ id: Int, by d: CGVector, at t: TimeInterval) {
        for i in 1...10 { g.moved([(id, CGPoint(x: a.x + d.dx * CGFloat(i) / 10, y: a.y + d.dy * CGFloat(i) / 10))], t + Double(i) * 0.016) }
    }

    func testATapClicksWhereTheFingerIs() {
        g.began(1, a, 0); g.moved([(1, CGPoint(x: 103, y: 98))], 0.05); g.ended([1], 0.1)
        XCTAssertEqual(out, [.point(a), .click])
    }

    func testASecondTapNearbyCountsAsTheSamePlace() {
        g.began(1, a, 0); g.ended([1], 0.08)
        g.began(2, CGPoint(x: 112, y: 91), 0.2); g.ended([2], 0.28)
        XCTAssertEqual(out, [.point(a), .click, .point(a), .click])
        g.began(3, CGPoint(x: 112, y: 91), 1.5)
        XCTAssertEqual(out.last, .point(CGPoint(x: 112, y: 91)))
    }

    func testSlidingScrollsWithTheFinger() {
        g.began(1, a, 0); slide(1, by: CGVector(dx: 0, dy: -100), at: 0); g.ended([1], 0.17)
        var y: CGFloat = 0, flung = false
        for x in out.dropFirst() {
            switch x {
            case let .scroll(_, d): y += d
            case let .fling(_, v): flung = v > 0
            default: XCTFail("\(x)")
            }
        }
        XCTAssertEqual(y, 90, accuracy: 1)
        XCTAssertTrue(flung)
    }

    func testATitleBarFollowsTheFinger() {
        g.grabs = { _ in true }
        g.began(1, a, 0); slide(1, by: CGVector(dx: 50, dy: 20), at: 0); g.ended([1], 0.3)
        XCTAssertEqual(Array(out.prefix(2)), [.point(a), .press])
        XCTAssertEqual(Array(out.suffix(2)), [.point(CGPoint(x: 150, y: 120)), .release])
    }

    func testHoldingOpensTheMenuOrStartsADrag() {
        g.began(1, a, 0); g.held(0.42); g.ended([1], 0.7)
        XCTAssertEqual(out, [.point(a), .ready, .rightClick])
        out = []
        g.began(2, a, 2); g.held(2.42); slide(2, by: CGVector(dx: 40, dy: 0), at: 2.5); g.ended([2], 2.9)
        XCTAssertEqual(Array(out.prefix(3)), [.point(a), .ready, .press])
        XCTAssertEqual(out.last, .release)
    }

    func testTwoAndThreeFingers() {
        let b = CGPoint(x: 160, y: 100), c = CGPoint(x: 220, y: 100)
        g.began(1, a, 0); g.began(2, b, 0.02); g.held(0.42); g.ended([1], 0.1); g.ended([2], 0.12)
        XCTAssertEqual(out, [.point(a), .rightClick])
        out = []
        g.began(3, a, 1); g.began(4, b, 1.01); g.began(5, c, 1.02)
        for i in 1...10 {
            let y = 100 - CGFloat(i) * 8
            g.moved([(3, CGPoint(x: a.x, y: y)), (4, CGPoint(x: b.x, y: y)), (5, CGPoint(x: c.x, y: y))], 1.02 + Double(i) * 0.016)
        }
        g.ended([3, 4, 5], 1.3)
        XCTAssertEqual(out, [.point(a), .swipe(.up)])
    }

    func testCancelLetsGo() {
        g.grabs = { _ in true }
        g.began(1, a, 0); slide(1, by: CGVector(dx: 50, dy: 0), at: 0); g.cancel()
        XCTAssertEqual(out.last, .release)
    }
}

final class AddressTests: XCTestCase {
    func testWhatIsTypedInTheAddressBar() {
        Prefs.shared.searchEngine = "google"
        let p = Prefs.shared
        XCTAssertEqual(p.resolve("example.com")?.absoluteString, "https://example.com")
        XCTAssertEqual(p.resolve("sub.example.co.in/a?b=1")?.absoluteString, "https://sub.example.co.in/a?b=1")
        XCTAssertEqual(p.resolve("192.168.1.5:8080")?.absoluteString, "http://192.168.1.5:8080")
        XCTAssertEqual(p.resolve("localhost:3000/x")?.absoluteString, "http://localhost:3000/x")
        XCTAssertEqual(p.resolve("https://a.b/c")?.absoluteString, "https://a.b/c")
        XCTAssertEqual(p.resolve("best c++ & rust?")?.absoluteString, "https://www.google.com/search?q=best%20c%2B%2B%20%26%20rust%3F")
        XCTAssertEqual(p.resolve("weather")?.host, "www.google.com")
        XCTAssertEqual(p.resolve("3.14")?.host, "www.google.com")
        XCTAssertNil(p.resolve("   "))
    }

    func testOnlyWebAddressesBecomeApps() {
        for bad in ["javascript:alert(1)", "file:///etc/passwd", "javascript://x/%0aalert(1)", ""] {
            XCTAssertNil(AppCatalog.shared.add(name: "x", url: bad), bad)
        }
        let app = AppCatalog.shared.add(name: " ", url: "example.org/path")
        XCTAssertEqual(app?.name, "example.org")
        XCTAssertEqual(app?.url, "https://example.org/path")
        app.map { AppCatalog.shared.remove($0.id) }
        XCTAssertFalse(AppCatalog.shared.custom.contains { $0.id == app?.id })
    }

    func testSettingsRejectBadValues() {
        XCTAssertFalse(Prefs.shared.set("accent", "url(x)"))
        XCTAssertFalse(Prefs.shared.set("pinned", ["x"]))
        XCTAssertFalse(Prefs.shared.set("searchEngine", "nope"))
        XCTAssertTrue(Prefs.shared.set("uiScale", 99))
        XCTAssertEqual(Prefs.shared.uiScale, 2.5)
        Prefs.shared.uiScale = 1
    }
}

final class FileStoreTests: XCTestCase {
    private var store: FileStore!
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        store = FileStore(root: dir.appendingPathComponent("root"))
        try Data("secret".utf8).write(to: dir.appendingPathComponent("outside.txt"))
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    func testCannotLeaveTheFolder() throws {
        for p in ["../outside.txt", "a/../../outside.txt", "/../outside.txt", "../root-other/x"] {
            XCTAssertThrowsError(try store.readText(p), p)
            XCTAssertThrowsError(try store.writeText(p, "x", isNew: false), p)
        }
        try FileManager.default.createSymbolicLink(at: store.root.appendingPathComponent("link"), withDestinationURL: dir)
        XCTAssertThrowsError(try store.readText("link/outside.txt"))
        XCTAssertThrowsError(try store.writeText("link/new.txt", "x", isNew: true))
        XCTAssertThrowsError(try store.delete(""))
        XCTAssertThrowsError(try store.rename("link", to: "../x"))
    }

    func testNewFilesNeverReplaceExistingOnes() throws {
        XCTAssertEqual(try store.writeText("a.txt", "one", isNew: true), "a.txt")
        XCTAssertEqual(try store.writeText("a.txt", "two", isNew: true), "a 2.txt")
        XCTAssertEqual(try store.readText("a.txt"), "one")
        XCTAssertEqual(try store.writeText("a.txt", "three", isNew: false), "a.txt")
        XCTAssertEqual(try store.readText("a.txt"), "three")
    }

    func testFoldersFirstThenByName() throws {
        for n in ["b10.txt", "b2.txt", "A.txt"] { _ = try store.writeText(n, "", isNew: true) }
        try store.makeFolder("zoo", in: "")
        XCTAssertEqual(try store.list("").compactMap { $0["name"] as? String }, ["zoo", "A.txt", "b2.txt", "b10.txt"])
        try store.rename("zoo", to: "ark")
        _ = try store.writeText("ark/in.txt", "x", isNew: true)
        XCTAssertEqual(try store.list("ark").first?["path"] as? String, "ark/in.txt")
        try store.delete("ark")
        XCTAssertEqual(try store.list("").count, 3)
    }

    func testBinaryFilesAreNotOpenedAsText() throws {
        try Data([0xFF, 0xFE, 0x00, 0xD8]).write(to: store.root.appendingPathComponent("x.txt"))
        XCTAssertThrowsError(try store.readText("x.txt"))
    }
}
