import WebKit
import XCTest
@testable import PanuraPlayer

/// The script in the engine it runs in, on answers shaped like YouTube's.
@MainActor
final class YouTubeAdTests: XCTestCase {
    private struct NotLoaded: Error {}

    private static let shorts = """
    {"entries": [
      {"command": {"reelWatchEndpoint": {"videoId": "a"}}},
      {"command": {"reelWatchEndpoint": {"videoId": "advert", "adClientParams": {"isAd": true}}}},
      {"command": {"reelWatchEndpoint": {"videoId": "b", "adClientParams": {"isAd": false}}}}
    ]}
    """
    private static let video = """
    {"videoDetails": {"videoId": "a"}, "adPlacements": [1], "adSlots": [1], "playerAds": [1]}
    """

    private func page(_ address: String, blocking: Bool = true) async throws -> WKWebView {
        let configuration = WKWebViewConfiguration()
        if blocking { YouTubeAdScript.add(to: configuration.userContentController) }
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 300), configuration: configuration)
        web.loadHTMLString(
            "<script>var ytInitialPlayerResponse = \(Self.video);</script><p id=done>",
            baseURL: URL(string: address)
        )
        for _ in 0..<300 {
            if (try? await web.evaluateJavaScript("!!document.getElementById('done')")) as? Bool == true {
                return web
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        throw NotLoaded()
    }

    private func run(_ body: String, in web: WKWebView) async throws -> String? {
        try await web.callAsyncJavaScript(
            body, arguments: ["shorts": Self.shorts, "video": Self.video], contentWorld: .page
        ) as? String
    }

    private let names = ".entries.map(e => e.command.reelWatchEndpoint.videoId).join()"

    func testAdvertsLeaveTheShorts() async throws {
        let web = try await page("https://m.youtube.com/shorts/a")
        let parsed = try await run("return JSON.parse(shorts)\(names)", in: web)
        XCTAssertEqual(parsed, "a,b")
        let fetched = try await run("return (await new Response(shorts).json())\(names)", in: web)
        XCTAssertEqual(fetched, "a,b")
        let nested = try await run(
            "return JSON.parse('{\"reelWatchSequenceResponse\":' + shorts + '}').reelWatchSequenceResponse\(names)",
            in: web
        )
        XCTAssertEqual(nested, "a,b")
    }

    func testBreaksLeaveTheVideo() async throws {
        let web = try await page("https://www.youtube.com/watch?v=a")
        let first = try await run("return Object.keys(window.ytInitialPlayerResponse).join()", in: web)
        XCTAssertEqual(first, "videoDetails")
        let next = try await run("return Object.keys(JSON.parse(video)).join()", in: web)
        XCTAssertEqual(next, "videoDetails")
        let several = try await run(
            "return Object.keys(JSON.parse('[{\"playerResponse\":' + video + '}]')[0].playerResponse).join()",
            in: web
        )
        XCTAssertEqual(several, "videoDetails")
    }

    func testOtherSitesAreLeftAlone() async throws {
        for address in ["https://example.com/", "https://notyoutube.com/"] {
            let web = try await page(address)
            let parsed = try await run("return JSON.parse(shorts)\(names)", in: web)
            XCTAssertEqual(parsed, "a,advert,b", address)
        }
    }

    func testItGoesWithTheSwitch() async throws {
        let controller = WKUserContentController()
        controller.addUserScript(
            WKUserScript(source: "1", injectionTime: .atDocumentStart, forMainFrameOnly: true)
        )
        YouTubeAdScript.add(to: controller)
        YouTubeAdScript.add(to: controller)
        XCTAssertEqual(controller.userScripts.count, 2)
        YouTubeAdScript.remove(from: controller)
        XCTAssertEqual(controller.userScripts.map(\.source), ["1"])
    }
}
