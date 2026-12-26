import WebKit
import XCTest
@testable import PanuraPlayer

/// What the browser in the app has open when nobody has opened anything, and what
/// is left of a page that was closed.
@MainActor
final class BrowserPageTests: XCTestCase {
    /// The one on the screen, not one of those that look at embeds out of sight.
    private func browser() throws -> WKWebView {
        func find(_ view: UIView) -> WKWebView? {
            if let web = view as? WKWebView, web.bounds.width > 200 { return web }
            for child in view.subviews { if let web = find(child) { return web } }
            return nil
        }
        let root = try XCTUnwrap(AppWindow.current?.rootViewController?.view)
        return try XCTUnwrap(find(root), "no browser in the app")
    }

    private func until(_ what: String, line: UInt = #line, _ met: () throws -> Bool) async throws {
        for _ in 0..<300 {
            if try met() { return }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTFail(what, line: line)
    }

    /// Named after its address.
    private nonisolated static func page(_ request: StandInServer.Request) -> StandInServer.Reply {
        .init(
            headers: ["Content-Type": "text/html", "Cache-Control": "no-store"],
            body: Data("<title>\(request.path.dropFirst())</title><p>Page".utf8)
        )
    }

    func testNothingOpensByItselfAndAClosedPageLeavesNothing() async throws {
        let shell = Shell.shared, session = BrowserSession.shared, store = BrowsingStore.shared
        let server = try StandInServer(Self.page)
        let site = try await server.start().absoluteString.trimmingCharacters(in: ["/"])
        defer {
            for row in store.recentlyVisited where row.url.hasPrefix(site) { store.removeHistory(url: row.url) }
            shell.open(.home)
            server.stop()
        }

        // Whatever a test before this one left open.
        session.closePage()
        try await Task.sleep(nanoseconds: 3_000_000_000)
        XCTAssertNil(try browser().url, "a page nobody asked for")
        XCTAssertFalse(session.hasPage)

        shell.browse("\(site)/one")
        try await until("the first page never came") { try browser().title == "one" }
        XCTAssertEqual(shell.section, .web)
        XCTAssertTrue(session.hasPage)
        XCTAssertFalse(try browser().canGoBack, "something was under the first page")

        // Closed from its own bar, with a page over it: that one stays.
        let old = try browser()
        shell.open(.settings(nil))
        session.closePage()
        XCTAssertEqual(shell.section, .home)
        XCTAssertNotNil(shell.settings)
        shell.closeSettings()
        try await until("the closed page's web view is still there") { try browser() !== old }
        try await Task.sleep(nanoseconds: 2_000_000_000)
        XCTAssertNil(try browser().url)
        XCTAssertNil(session.lastURL, "the closed page came back")

        shell.browse("\(site)/two")
        try await until("the second page never came") { try browser().title == "two" }
        XCTAssertFalse(try browser().canGoBack, "Back leads to the closed page")

        // Private browsing ends with its page.
        session.setPrivateMode(true, keepingPage: true)
        try await until("the kept page never came") { try browser().title == "two" && session.privateMode }
        XCTAssertEqual(shell.section, .web)
        session.setPrivateMode(false)
        XCTAssertEqual(shell.section, .home)
        try await Task.sleep(nanoseconds: 2_000_000_000)
        XCTAssertNil(try browser().url)
        XCTAssertNil(session.lastURL)
    }
}
