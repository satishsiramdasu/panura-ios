import WebKit
import XCTest
@testable import PanuraPlayer

/// Which pages history keeps, and under what name. Android's `PageHistoryTest`.
@MainActor
final class PageHistoryTests: XCTestCase {
    func testOnePageIsOnePageUnderAnyOfItsAddresses() {
        for (one, other) in [
            ("https://m.youtube.com/watch?v=abc", "https://www.youtube.com/watch?v=abc&ra=m"),
            ("https://m.youtube.com/watch?v=abc", "https://m.youtube.com/watch?si=x&v=abc&pp=yz"),
            ("https://panura.app/demo", "https://panura.app/demo/"),
            ("http://example.com", "https://www.Example.com/"),
            ("https://example.com/film", "https://example.com/film?utm_source=mail&fbclid=1"),
            ("https://en.wikipedia.org/wiki/Mars", "https://en.wikipedia.org/wiki/Mars#Moons"),
        ] {
            XCTAssertEqual(PageHistory.key(one), PageHistory.key(other), one)
        }
    }

    func testDifferentPagesStayApart() {
        for (one, other) in [
            ("https://m.youtube.com/watch?v=abc", "https://m.youtube.com/watch?v=abd"),
            ("https://m.youtube.com/watch?v=abc", "https://m.youtube.com/watch?v=ABC"),
            ("https://example.com/list?page=1", "https://example.com/list?page=2"),
            ("https://example.com/#/films", "https://example.com/#/series"),
            ("https://example.com/a", "https://example.com/b"),
            ("https://news.example.com/", "https://example.com/"),
        ] {
            XCTAssertNotEqual(PageHistory.key(one), PageHistory.key(other), one)
        }
    }

    func testRowsSavedTwiceBecomeOneAndAddressesPassedThroughGo() {
        let now = Date()
        func row(_ url: String, _ title: String, _ ago: Double, visits: Int = 1) -> SiteEntry {
            SiteEntry(url: url, title: title, visits: visits, lastVisit: now.addingTimeInterval(-ago))
        }
        let rows = PageHistory.rows([
            row("https://m.youtube.com/watch?v=abc&ra=m", "A film", 100, visits: 2),
            row("https://m.youtube.com/watch?v=abc", "m.youtube.com", 90),
            row("https://go.example/1", "go.example", 502),
            row("https://film.example/", "Film", 500),
            row("https://www.nameless.example/a", "www.nameless.example", 900),
        ])
        XCTAssertEqual(rows.map(\.title), ["A film", "Film", "www.nameless.example"])
        XCTAssertEqual(rows.first?.url, "https://m.youtube.com/watch?v=abc")
        XCTAssertEqual(rows.first?.visits, 3)
    }

    // MARK: when a page is written down

    /// A browser and a clock, both by hand.
    @MainActor private final class Browsing {
        private(set) var written: [String] = []
        private var page: OpenPage?
        private var now = 0.0
        private var due: [(at: Double, then: @MainActor () -> Void)] = []
        private lazy var log = PageLog(
            later: { [unowned self] seconds, then in due.append((now + seconds, then)) },
            open: { [unowned self] in page },
            write: { [unowned self] in written.append("\($0.url.path) \($0.title)") }
        )

        func shows(_ path: String, _ title: String) {
            page = OpenPage(url: URL(string: "https://a.example\(path)")!, title: title)
            log.stirred()
        }

        func loads(_ path: String, _ title: String) {
            shows(path, title)
            log.loaded()
        }

        func wait(_ seconds: Double) {
            let until = now + seconds
            while let i = due.indices.min(by: { due[$0].at < due[$1].at }), due[i].at <= until {
                let next = due.remove(at: i)
                now = next.at
                next.then()
            }
            now = until
        }
    }

    func testAPageIsWrittenOnceItHasItsName() {
        let browsing = Browsing()
        browsing.loads("/go", "")
        browsing.wait(1.5)
        browsing.loads("/a", "")
        browsing.wait(1)
        browsing.shows("/a", "A")
        browsing.wait(1)
        browsing.shows("/a", "A")
        browsing.wait(3)
        XCTAssertEqual(browsing.written, ["/a A"])
    }

    func testAPageThatStaysWithoutANameIsWritten() {
        let browsing = Browsing()
        browsing.loads("/a", "")
        browsing.wait(3)
        XCTAssertEqual(browsing.written, ["/a "])
        browsing.shows("/a", "A")
        browsing.wait(3)
        XCTAssertEqual(browsing.written, ["/a ", "/a A"])
    }

    func testAPageSwappedInPlaceDoesNotKeepTheLastOnesName() {
        let browsing = Browsing()
        browsing.loads("/1", "One")
        browsing.wait(3)
        browsing.shows("/2", "One")
        browsing.wait(1)
        browsing.shows("/2", "Two")
        browsing.wait(3)
        // Named before its address changes.
        browsing.shows("/2", "Three")
        browsing.shows("/3", "Three")
        browsing.wait(3)
        // One name for all of a site's pages.
        browsing.shows("/4", "Three")
        browsing.wait(3)
        XCTAssertEqual(browsing.written, ["/1 One", "/2 ", "/2 Two", "/3 Three", "/4 ", "/4 Three"])
    }

    // MARK: in the browser

    private nonisolated static func answer(_ request: StandInServer.Request) -> StandInServer.Reply {
        func reply(_ body: String) -> StandInServer.Reply {
            .init(headers: ["Content-Type": "text/html", "Cache-Control": "no-store"], body: Data(body.utf8))
        }
        switch request.path {
        case "/go": return .init(status: 302, headers: ["Location": "/film", "Cache-Control": "no-store"])
        case "/hop": return reply("<script>location.replace('/last')</script>")
        case "/slow":
            Thread.sleep(forTimeInterval: 4)
            return reply("<title>Slow</title>")
        default: return reply("<title>\(request.path.dropFirst().prefix { $0 != "?" })</title><p>Page")
        }
    }

    func testTheBrowserKeepsThePagesThatOpened() async throws {
        let server = try StandInServer(Self.answer)
        let site = try await server.start().absoluteString.trimmingCharacters(in: ["/"])
        let store = BrowsingStore.shared
        let model = BrowserModel(), coordinator = WebViewContainer.Coordinator(model: model)
        let web = WKWebView(
            frame: CGRect(x: 0, y: 0, width: 390, height: 300),
            configuration: WebViewContainer.makeConfiguration(handler: coordinator)
        )
        web.navigationDelegate = coordinator
        coordinator.observe(web)
        model.attach(web)
        var kept: [String] {
            store.recentlyVisited.filter { $0.url.hasPrefix(site) }.map { "\($0.url.dropFirst(site.count)) \($0.title)" }
        }
        defer {
            for row in store.recentlyVisited where row.url.hasPrefix(site) { store.removeHistory(url: row.url) }
            server.stop()
        }
        func expect(_ rows: [String], line: UInt = #line) async {
            for _ in 0..<300 where kept != rows { try? await Task.sleep(nanoseconds: 100_000_000) }
            // And it stays that way.
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            XCTAssertEqual(kept, rows, line: line)
        }

        model.load("\(site)/go")
        await expect(["/film film"])

        // The next one is asked for and has not come; the page renames itself meanwhile.
        _ = try await web.evaluateJavaScript("setTimeout(() => document.title = 'Renamed', 1500); location.href = '/slow'; 0")
        await expect(["/slow Slow", "/film Renamed"])

        // Swapped in place, then given an address of the site's own liking.
        _ = try await web.evaluateJavaScript("history.pushState({}, '', '/next'); setTimeout(() => document.title = 'Next', 900); 0")
        await expect(["/next Next", "/slow Slow", "/film Renamed"])
        _ = try await web.evaluateJavaScript("history.replaceState({}, '', '/next?utm_source=x'); 0")
        await expect(["/next?utm_source=x Next", "/slow Slow", "/film Renamed"])

        model.load("\(site)/hop")
        await expect(["/last last", "/next?utm_source=x Next", "/slow Slow", "/film Renamed"])

        // Nobody answers there.
        model.load("http://127.0.0.1:9/gone")
        for _ in 0..<300 where web.title?.isEmpty != false || web.title == "last" {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        try await Task.sleep(nanoseconds: 2_000_000_000)
        XCTAssertFalse(store.recentlyVisited.contains { $0.url.contains(":9/gone") })
        XCTAssertFalse(store.hostVisits.contains { MostVisited.isFailedTitle($0.label) && $0.host == "127.0.0.1" })
    }
}
