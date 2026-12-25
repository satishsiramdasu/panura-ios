import WebKit
import XCTest
@testable import PanuraPlayer

/// What is switched for one site is switched for that one alone, in the browser's
/// own web view. One server under two names plays the two sites: `localhost` has
/// settings of its own, `127.0.0.1` has none.
@MainActor
final class SiteSwitchTests: XCTestCase {
    private var server: StandInServer!
    private var plain: URL!
    private var own: URL!

    override func setUp() async throws {
        server = try StandInServer(Self.answer)
        plain = try await server.start()
        own = URL(string: "http://localhost:\(plain.port!)")!
        SiteSettings.shared.reset(host: "127.0.0.1")
        SiteSettings.shared.reset(host: "localhost")
    }

    override func tearDown() async throws {
        SiteSettings.shared.reset(host: "127.0.0.1")
        SiteSettings.shared.reset(host: "localhost")
        server.stop()
    }

    /// Every page has an advert and says which browser asked for it.
    private nonisolated static func answer(_ request: StandInServer.Request) -> StandInServer.Reply {
        func reply(_ body: String, _ type: String = "text/html") -> StandInServer.Reply {
            .init(headers: ["Content-Type": type, "Cache-Control": "no-store"], body: Data(body.utf8))
        }
        let host = request.headers["host"] ?? "", agent = request.headers["user-agent"] ?? ""
        let port = host.split(separator: ":").last ?? ""
        let isOwn = host.hasPrefix("localhost"), isDesktop = agent.contains("Macintosh")
        let other = "http://\(isOwn ? "127.0.0.1" : "localhost"):\(port)"
        switch request.path {
        case "/advert.js":
            return reply("window.advert = 1", "text/javascript")
        case "/slow":
            Thread.sleep(forTimeInterval: 3)
            return reply("<p id=done>\(agent)</p>")
        case "/moved":
            return .init(status: 302, headers: ["Location": other + "/", "Cache-Control": "no-store"])
        // The one is for phones and the other for desktops, and each says so.
        case "/bounce" where isOwn == isDesktop:
            return .init(status: 302, headers: ["Location": other + "/bounce", "Cache-Control": "no-store"])
        case "/hop" where isOwn == isDesktop:
            return reply("<script>location.replace('\(other)/hop')</script>")
        default:
            return reply("""
            <script src=/advert.js></script><div class="mobile-promo x">Get it</div><p id=done>\(agent)</p>
            """)
        }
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

        /// The page goes there itself, which the app hears of only as it happens.
        func send(to url: String) async {
            _ = try? await web.evaluateJavaScript("location.href = '\(url)'; 0")
        }

        var hidesYouTubeAdverts: Bool {
            web.configuration.userContentController.userScripts.contains { $0.source == YouTubeAdScript.source }
        }
    }

    private func makeBrowser() async throws -> Browser {
        let list = await ContentBlocker.compileJSON(
            identifier: "test-site-switch",
            json: #"[{"trigger": {"url-filter": "advert\\.js"}, "action": {"type": "block"}}]"#
        )
        return Browser(rules: try XCTUnwrap(list))
    }

    private struct Page: Equatable {
        var advert = false
        /// What the site was asked for, and what the page finds itself in.
        var desktop = false
        var saysDesktop = false
    }

    private struct NotLoaded: Error {}

    private func page(on site: URL, in browser: Browser) async throws -> Page {
        let ask = """
        (() => {
          const done = document.getElementById('done');
          if (document.readyState != 'complete' || !done) return '';
          return [location.host, !!window.advert, done.textContent, navigator.userAgent].join('|');
        })()
        """
        for _ in 0..<600 {
            let said = (try? await browser.web.evaluateJavaScript(ask) as? String)?.components(separatedBy: "|") ?? []
            if said.count == 4, said[0] == "\(site.host!):\(site.port!)" {
                return Page(
                    advert: said[1] == "true",
                    desktop: said[2].contains("Macintosh"), saysDesktop: said[3].contains("Macintosh")
                )
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTFail("\(site) did not load")
        throw NotLoaded()
    }

    /// Brave's "Get Brave Browser", with `localhost` for Brave.
    func testABannerIsHiddenOnItsOwnSiteOnly() async throws {
        let real = await ContentBlocker.clutterList
        XCTAssertNotNil(real)
        let list = await ContentBlocker.compileJSON(
            identifier: "test-clutter",
            json: ContentBlocker.hiding([(site: "localhost", selector: ".mobile-promo")])
        )
        let browser = Browser(rules: try XCTUnwrap(list))
        let ask = "getComputedStyle(document.querySelector('.mobile-promo')).display"
        for (site, expected) in [(own!, "none"), (plain!, "block")] {
            browser.model.load(site.absoluteString)
            _ = try await page(on: site, in: browser)
            let display = try await browser.web.evaluateJavaScript(ask) as? String
            XCTAssertEqual(display, expected, "\(site)")
        }
    }

    func testAdvertsAreHiddenSiteBySite() async throws {
        SiteSettings.shared.set(.adBlock, host: "localhost", to: false)
        let browser = try await makeBrowser()
        browser.model.load(plain.absoluteString)
        var shown = try await page(on: plain, in: browser)
        XCTAssertFalse(shown.advert)
        XCTAssertTrue(browser.hidesYouTubeAdverts)

        await browser.send(to: "\(own!)")
        shown = try await page(on: own, in: browser)
        XCTAssertTrue(shown.advert)
        XCTAssertFalse(browser.hidesYouTubeAdverts)

        await browser.send(to: "\(plain!)/next")
        shown = try await page(on: plain, in: browser)
        XCTAssertFalse(shown.advert)
        XCTAssertTrue(browser.hidesYouTubeAdverts)

        browser.web.go(to: try XCTUnwrap(browser.web.backForwardList.backItem))
        shown = try await page(on: own, in: browser)
        XCTAssertTrue(shown.advert)
        XCTAssertFalse(browser.model.blocking)
    }

    func testDesktopPagesAreAskedForSiteBySite() async throws {
        SiteSettings.shared.set(.desktop, host: "localhost", to: true)
        let phone = Page(), desktop = Page(desktop: true, saysDesktop: true)
        let browser = try await makeBrowser()
        browser.model.load(plain.absoluteString)
        var shown = try await page(on: plain, in: browser)
        XCTAssertEqual(shown, phone)

        await browser.send(to: "\(own!)")
        shown = try await page(on: own, in: browser)
        XCTAssertEqual(shown, desktop)

        await browser.send(to: "\(plain!)/next")
        shown = try await page(on: plain, in: browser)
        XCTAssertEqual(shown, phone)

        browser.web.go(to: try XCTUnwrap(browser.web.backForwardList.backItem))
        shown = try await page(on: own, in: browser)
        XCTAssertEqual(shown, desktop)

        // Sent on before any page arrives, as a short link does.
        browser.model.load("\(own!)/moved")
        shown = try await page(on: plain, in: browser)
        XCTAssertEqual(shown, phone)
        browser.model.load("\(plain!)/moved")
        shown = try await page(on: own, in: browser)
        XCTAssertEqual(shown, desktop)
    }

    func testALinkTappedWhileAPageOpensIsFollowed() async throws {
        SiteSettings.shared.set(.desktop, host: "localhost", to: true)
        let browser = try await makeBrowser()
        browser.model.load(plain.absoluteString)
        _ = try await page(on: plain, in: browser)
        await browser.send(to: "\(plain!)/slow")
        try await Task.sleep(nanoseconds: 700_000_000)
        _ = try? await browser.web.evaluateJavaScript(
            "const a = document.createElement('a'); a.href = '\(own!)/'; document.body.append(a); a.click(); 0"
        )
        let shown = try await page(on: own, in: browser)
        XCTAssertEqual(shown, Page(desktop: true, saysDesktop: true))
    }

    func testTwoSitesThatSendEachOtherOnStop() async throws {
        SiteSettings.shared.set(.desktop, host: "localhost", to: true)
        for path in ["bounce", "hop"] {
            let browser = try await makeBrowser()
            browser.model.load("\(own!)/\(path)")
            let shown = try await page(on: plain, in: browser)
            XCTAssertTrue(shown.desktop, path)
            // For this once: asked for again, it is itself.
            _ = try? await browser.web.evaluateJavaScript("document.getElementById('done').remove(); 0")
            browser.model.load("\(plain!)/again")
            let after = try await page(on: plain, in: browser)
            XCTAssertFalse(after.desktop, path)
        }
    }

    func testTheyHoldAfterStartingAgain() async throws {
        SiteSettings.shared.set(.adBlock, host: "localhost", to: false)
        SiteSettings.shared.set(.desktop, host: "localhost", to: true)
        let browser = try await makeBrowser()
        browser.model.prepare(for: own)
        browser.web.load(URLRequest(url: own))
        let shown = try await page(on: own, in: browser)
        XCTAssertEqual(shown, Page(advert: true, desktop: true, saysDesktop: true))
    }

    func testFlippingOneReloadsThePage() async throws {
        let browser = try await makeBrowser()
        browser.model.load(plain.absoluteString)
        var shown = try await page(on: plain, in: browser)
        XCTAssertEqual(shown, Page())
        // More often than two sites may send each other on.
        for on in [true, false, true, false, true, false] {
            _ = try? await browser.web.evaluateJavaScript("document.getElementById('done').remove(); 0")
            SiteSettings.shared.set(.adBlock, host: "127.0.0.1", to: !on)
            SiteSettings.shared.set(.desktop, host: "127.0.0.1", to: on)
            browser.model.reload()
            shown = try await page(on: plain, in: browser)
            XCTAssertEqual(shown, Page(advert: on, desktop: on, saysDesktop: on))
        }
    }

    func testYouTubesAddressDoesNotHoldTheDesktopPage() {
        let expected: [(String, String?)] = [
            ("https://www.youtube.com/?app=desktop", "https://www.youtube.com/"),
            ("https://m.youtube.com/watch?app=desktop&v=a%2Bb", "https://m.youtube.com/watch?v=a%2Bb"),
            ("https://www.youtube.com/watch?v=a", nil), ("https://www.youtube.com/", nil),
            ("https://example.com/?app=desktop", nil),
        ]
        for (address, bare) in expected {
            XCTAssertEqual(BrowserModel.withoutKind(URL(string: address)!)?.absoluteString, bare, address)
        }
    }

    func testAPhoneTwinIsTheSameSite() {
        for (address, site) in [
            ("https://m.youtube.com/watch?v=a", "youtube.com"), ("https://www.youtube.com/", "youtube.com"),
            ("https://en.m.wikipedia.org/wiki/A", "en.wikipedia.org"), ("https://mobile.example.co.uk", "example.co.uk"),
            ("https://music.youtube.com", "music.youtube.com"), ("https://m.co", "m.co"),
            ("https://www.mobile.de", "mobile.de"), ("http://192.168.1.5:8080", "192.168.1.5"),
            ("http://localhost", "localhost"),
        ] {
            XCTAssertEqual(SiteSettings.key(for: URL(string: address)), site, address)
        }
        XCTAssertNil(SiteSettings.key(for: URL(string: "about:blank")))
    }
}
