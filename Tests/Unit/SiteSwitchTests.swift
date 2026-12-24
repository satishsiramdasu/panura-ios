import WebKit
import XCTest
@testable import PanuraPlayer

/// "Hide distractions" turned off for one site is off for that one alone, in the
/// browser's own web view. One server under two names plays the two sites.
@MainActor
final class SiteSwitchTests: XCTestCase {
    private var server: StandInServer!
    private var blocked: URL!
    private var spared: URL!

    override func setUp() async throws {
        server = try StandInServer { request in
            let advert = request.path == "/advert.js"
            return .init(
                headers: ["Content-Type": advert ? "text/javascript" : "text/html", "Cache-Control": "no-store"],
                body: Data((advert ? "window.advert = 1" : "<script src=/advert.js></script><p id=done>").utf8)
            )
        }
        blocked = try await server.start()
        spared = URL(string: "http://localhost:\(blocked.port!)")!
        SiteSettings.shared.reset(host: "127.0.0.1")
        SiteSettings.shared.set(.adBlock, host: "localhost", to: false)
    }

    override func tearDown() async throws {
        SiteSettings.shared.reset(host: "localhost")
        server.stop()
    }

    @MainActor private struct Browser {
        let model = BrowserModel()
        let coordinator: WebViewContainer.Coordinator
        let web: WKWebView

        init(rules: WKContentRuleList) {
            coordinator = WebViewContainer.Coordinator(model: model)
            web = WKWebView(
                frame: CGRect(x: 0, y: 0, width: 390, height: 300),
                configuration: WebViewContainer.makeConfiguration(handler: coordinator)
            )
            web.navigationDelegate = coordinator
            model.attach(web)
            model.rules = [rules]
        }
    }

    private func makeBrowser() async throws -> Browser {
        let list = await ContentBlocker.compileJSON(
            identifier: "test-site-switch",
            json: #"[{"trigger": {"url-filter": "advert\\.js"}, "action": {"type": "block"}}]"#
        )
        return Browser(rules: try XCTUnwrap(list))
    }

    /// Waits for the page at `site`, then says whether its advert ran.
    private func advertRan(on site: URL, in browser: Browser) async throws -> Bool {
        let ask = "location.host + (document.readyState == 'complete' && document.getElementById('done') ? ' ' + !!window.advert : '')"
        let host = "\(site.host!):\(site.port!)"
        for _ in 0..<600 {
            let said = try? await browser.web.evaluateJavaScript(ask) as? String
            if said == "\(host) true" { return true }
            if said == "\(host) false" { return false }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTFail("\(site) did not load")
        return false
    }

    private func hidesYouTubeAdverts(_ browser: Browser) -> Bool {
        browser.web.configuration.userContentController.userScripts.contains { $0.source == YouTubeAdScript.source }
    }

    func testTheSwitchIsForOneSite() async throws {
        let browser = try await makeBrowser()
        browser.model.load(blocked.absoluteString)
        var ran = try await advertRan(on: blocked, in: browser)
        XCTAssertFalse(ran)
        XCTAssertTrue(hidesYouTubeAdverts(browser))

        // The page goes there itself, which the app hears of only as it happens.
        _ = try? await browser.web.evaluateJavaScript("location.href = '\(spared!)'; 0")
        ran = try await advertRan(on: spared, in: browser)
        XCTAssertTrue(ran)
        XCTAssertFalse(hidesYouTubeAdverts(browser))

        _ = try? await browser.web.evaluateJavaScript("location.href = '\(blocked!)/next'; 0")
        ran = try await advertRan(on: blocked, in: browser)
        XCTAssertFalse(ran)
        XCTAssertTrue(hidesYouTubeAdverts(browser))

        browser.web.go(to: try XCTUnwrap(browser.web.backForwardList.backItem))
        ran = try await advertRan(on: spared, in: browser)
        XCTAssertTrue(ran)
        XCTAssertFalse(browser.model.blocking)
    }

    func testItIsStillOffAfterStartingAgain() async throws {
        let browser = try await makeBrowser()
        browser.model.prepare(for: spared)
        browser.web.load(URLRequest(url: spared))
        let ran = try await advertRan(on: spared, in: browser)
        XCTAssertTrue(ran)
    }

    func testFlippingItReloadsThePage() async throws {
        let browser = try await makeBrowser()
        browser.model.load(blocked.absoluteString)
        var ran = try await advertRan(on: blocked, in: browser)
        XCTAssertFalse(ran)
        for (on, expected) in [(false, true), (true, false)] {
            _ = try? await browser.web.evaluateJavaScript("document.getElementById('done').remove(); 0")
            SiteSettings.shared.set(.adBlock, host: "127.0.0.1", to: on)
            browser.model.reload()
            ran = try await advertRan(on: blocked, in: browser)
            XCTAssertEqual(ran, expected)
        }
    }
}
